//! The local vault: items in SQLite, an in-memory index, and settings
//! inheritance (ARCHITECTURE §4).
//!
//! Legacy vaults use unencrypted envelope v0; the app offers explicit encrypted
//! activation with recovery. Encrypted formats2/3 use signed v1 envelopes;
//! format3 also protects D6 auxiliary storage from older plaintext writers.
//! See spec/vault-sqlite-v2.md and spec/protected-local-v1.md.
//!
//! Every item is loaded at open and served from memory; writes go to SQLite
//! first and then to the index.

pub mod backup;
mod device;
mod factors;
mod inherit;
mod migration;
mod quarantine;
mod recovery;
mod secrets;
mod store;
pub use quarantine::{Damage, Doubt, SetAside};
pub use recovery::{CredentialUpdate, Credentials, PasswordCost, PasswordProof};
pub use secrets::{Secret, SecretInfo, SecretKind};

use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use quarantine::{Index, references};

use vaelik_proto::{
    Body, Data, ForwardKind, Group, Host, IDENTITY_FIELDS, Identity, Item, ItemId, Jump, KnownHost,
    PortForward, Route, Settings, Snippet, UseIdentity, Workspace,
};

pub use inherit::{Effective, Origin, TELNET_PORT, defaults};
pub use vaelik_crypto::Error as CryptoError;
pub use vaelik_proto as proto;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("the vault is encrypted and must be unlocked")]
    Locked,
    #[error("cryptography: {0}")]
    Crypto(#[from] vaelik_crypto::Error),
    #[error("the encrypted vault was installed; reopen it to recover: {0}")]
    MigrationInstalled(String),
    #[error("storage: {0}")]
    Sql(#[from] rusqlite::Error),
    #[error("storage: {0}")]
    Io(#[from] std::io::Error),
    #[error("the vault was written by a newer version (format {0})")]
    NewerFormat(i64),
    /// Encrypted by 0.4 or before: the names inside what is encrypted were
    /// others, and it does not open. A copy of it in JSON does.
    #[error("encrypted by OpenWard, Vaelik's name until 0.4: export it there as JSON")]
    BeforeRename,
    /// Another Vaelik (another copy of the app, or a build of it) has it
    /// open: two at once would undo each other's changes.
    #[error("the vault is open in another Vaelik")]
    OpenElsewhere,
    #[error("item {0} not found")]
    NotFound(ItemId),
    /// Its row is there but does not open (see [`Vault::set_aside`]):
    /// nothing goes on without it.
    #[error("item {0} is damaged and was set aside")]
    SetAside(ItemId),
    #[error("item {id} is a {found}, not a {expected}")]
    WrongType {
        id: ItemId,
        expected: &'static str,
        found: &'static str,
    },
    #[error("item {id} changed since revision {expected} (now {current})")]
    Conflict {
        id: ItemId,
        expected: u64,
        current: u64,
    },
    #[error("a group cannot be inside itself")]
    Cycle,
    #[error("item {0} is used as a jump host by other hosts")]
    InUse(ItemId, Vec<ItemId>),
    #[error("{0}")]
    Refused(#[from] Refusal),
    #[error("{0}")]
    Invalid(&'static str),
}

/// What was asked cannot be done yet, and whoever asked can put it right:
/// the app says which it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum Refusal {
    #[error("choose a stronger master password (at least 12 characters)")]
    WeakPassword,
    #[error("the groups are not the ones of the recovery kit")]
    KitGroups,
    /// Cancelled, locked meanwhile or tried too often.
    #[error("the recovery kit that was prepared is gone; start again")]
    SetupExpired,
    #[error("regenerate the recovery kit before changing this older vault password")]
    KitMissing,
    #[error("close active sessions before encrypting the vault")]
    SessionsOpen,
    #[error("another change of the vault's security is in progress")]
    Busy,
    /// The system does not give the key it keeps, and why.
    #[error("{0}")]
    SystemKey(&'static str),
    #[error("not a backup of Vaelik, or a damaged one: {0}")]
    NotABackup(&'static str),
    #[error("backup changed after preview")]
    BackupChanged,
    #[error("restore requires a new empty encrypted vault")]
    NotEmpty,
}

pub type Result<T> = std::result::Result<T, Error>;

pub struct Vault {
    store: store::Store,
    items: HashMap<ItemId, Item>,
    /// What this version cannot read: a newer item type or a newer
    /// envelope. It stays in storage untouched.
    newer: HashSet<ItemId>,
    /// Those of them whose type cannot be told either.
    unknown: usize,
    /// Rows that do not open. They stay in storage untouched.
    aside: Vec<SetAside>,
    /// The last host, group, snippet or tunnel deleted, until the vault is
    /// locked.
    last_deleted: Option<Deleted>,
    /// This device's own defaults, over the built-in ones: chosen in its
    /// settings, never stored in the vault nor synced.
    device: Settings,
    /// Told after every write, while the vault is held: it only passes the
    /// word on (wakes the UI), never uses the vault.
    on_change: Option<Box<dyn Fn() + Send>>,
}

/// A host, a group, a snippet or a tunnel deleted, as it was, for
/// [`Vault::undo_delete`].
struct Deleted {
    id: ItemId,
    /// It, and a host's tunnels.
    gone: Vec<Item>,
    /// What was directly inside a group, and went up to its parent.
    moved: Vec<ItemId>,
}

/// Holds the process lock and encrypted SQLite state, with no item index or
/// decryption keys. When to lock and unlock is the app's: see `security` in
/// `vaelik-app`.
pub struct LockedVault {
    store: store::Store,
}
impl LockedVault {
    pub fn id(&self) -> ItemId {
        self.store.vault_id
    }
    pub fn unlock(mut self, password: &[u8]) -> Result<Vault> {
        self.store.unlock(password)?;
        Vault::load(self.store)
    }
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

/// Keeps every Vaelik, this one too, from opening a vault while it lives.
pub struct Held(#[allow(dead_code)] store::ProcessLock);
/// Takes the lock of the vault at `path`, whether there is one or not.
pub fn hold(path: &Path) -> Result<Held> {
    Ok(Held(store::locking(&store::literal(path)?)?))
}

impl Vault {
    pub fn open_locked(path: &Path) -> Result<LockedVault> {
        Ok(LockedVault {
            store: migration::open_locked(path)?,
        })
    }
    pub fn open_encrypted(path: &Path, password: &[u8]) -> Result<Self> {
        Self::open_locked(path)?.unlock(password)
    }
    pub fn create_encrypted(
        path: &Path,
        password: &[u8],
        params: vaelik_crypto::password::KdfParams,
    ) -> Result<Self> {
        migration::create(path, password, params)?.unlock(password)
    }
    pub fn migrate_encrypted(
        path: &Path,
        password: &[u8],
        params: vaelik_crypto::password::KdfParams,
    ) -> Result<LockedVault> {
        migration::migrate(path, password, params)
    }
    /// The choice belongs to this database. An encrypted header always takes precedence.
    pub fn plaintext_chosen(&self) -> Result<bool> {
        Ok(!self.is_encrypted()
            && self
                .store
                .metadata(store::PLAINTEXT_CHOSEN)?
                .is_some_and(|v| v.as_slice() == [1]))
    }
    pub fn choose_plaintext(&self) -> Result<()> {
        if self.is_encrypted() {
            return Err(Error::Invalid("the vault is already encrypted"));
        }
        self.store.conn.execute(
            "INSERT OR REPLACE INTO meta (key,value) VALUES (?1,x'01')",
            [store::PLAINTEXT_CHOSEN],
        )?;
        Ok(())
    }
    pub fn is_encrypted(&self) -> bool {
        self.store.header.is_some()
    }
    pub fn lock(mut self) -> Result<LockedVault> {
        self.lock_in_place()?;
        Ok(LockedVault { store: self.store })
    }
    /// App-owned session: encrypted vaults start without keys or an index.
    pub fn open_session(path: &Path) -> Result<Self> {
        match Self::open(path) {
            Ok(vault) => Ok(vault),
            Err(Error::Locked) => Ok(Self::loaded(
                Self::open_locked(path)?.store,
                Index::default(),
            )),
            Err(error) => Err(error),
        }
    }
    pub fn is_locked(&self) -> bool {
        self.is_encrypted() && self.store.keys.is_none()
    }
    /// Retains the process lock and on-change subscription, but no item index,
    /// deleted items, derived keys or vault-derived defaults. Writes still
    /// fail in Store.
    pub fn lock_in_place(&mut self) -> Result<()> {
        if !self.is_encrypted() {
            return Err(Error::Invalid("a plaintext vault cannot be locked"));
        }
        self.set_index(Index::default());
        self.device = Settings::default();
        self.store.lock_keys();
        Ok(())
    }
    pub fn unlock_in_place(&mut self, password: &[u8]) -> Result<()> {
        if !self.is_encrypted() {
            return Err(Error::Invalid("the vault is not encrypted"));
        }
        if !self.is_locked() {
            return Ok(());
        }
        let loaded = self
            .store
            .unlock(password)
            .and_then(|()| Index::load(&mut self.store));
        self.finish_unlock(loaded)
    }
    fn set_index(&mut self, index: Index) {
        self.items = index.items;
        self.newer = index.newer;
        self.unknown = index.unknown;
        self.aside = index.aside;
        self.last_deleted = None;
    }
    fn finish_unlock(&mut self, loaded: Result<Index>) -> Result<()> {
        match loaded {
            Ok(index) => {
                self.set_index(index);
                Ok(())
            }
            Err(error) => {
                self.lock_in_place()?;
                Err(error)
            }
        }
    }
    /// Opaque extension metadata remains available to future Rust readers.
    pub fn metadata_value(&self, name: &str) -> Result<Option<zeroize::Zeroizing<Vec<u8>>>> {
        self.store.metadata(name)
    }
    /// Opens the vault at `path`, creating it if needed. On Unix a new file
    /// is readable by its owner only.
    pub fn open(path: &Path) -> Result<Self> {
        Self::load(store::Store::open(path)?)
    }

    pub fn open_in_memory() -> Result<Self> {
        Self::load(store::Store::open_in_memory()?)
    }

    fn load(mut store: store::Store) -> Result<Self> {
        let index = Index::load(&mut store)?;
        Ok(Self::loaded(store, index))
    }
    fn loaded(store: store::Store, index: Index) -> Self {
        Self {
            store,
            items: index.items,
            newer: index.newer,
            unknown: index.unknown,
            aside: index.aside,
            last_deleted: None,
            device: Settings::default(),
            on_change: None,
        }
    }

    pub fn id(&self) -> ItemId {
        self.store.vault_id
    }

    /// `f` hears of every change from now on: an item created, changed or
    /// deleted, by the UI or by the core (a system learned). It is called
    /// with the vault held, so it must only pass the word on.
    pub fn on_change(&mut self, f: impl Fn() + Send + 'static) {
        self.on_change = Some(Box::new(f));
    }

    /// Writes to storage, then tells who listens.
    fn write(&mut self, items: &[Item], deleted: &[ItemId]) -> Result<()> {
        self.store.write(items, deleted)?;
        self.changed();
        Ok(())
    }

    fn changed(&self) {
        if let Some(f) = &self.on_change {
            f();
        }
    }

    /// A new item cannot take the place of one there is, whether or not it
    /// can be read.
    fn taken(&self, id: ItemId) -> bool {
        self.items.contains_key(&id) || self.newer.contains(&id) || self.is_set_aside(id)
    }

    pub fn unreadable(&self) -> usize {
        self.newer.len()
    }

    pub fn get(&self, id: ItemId) -> Option<&Item> {
        self.items.get(&id)
    }

    pub fn items(&self) -> impl Iterator<Item = &Item> {
        self.items.values()
    }

    pub fn host(&self, id: ItemId) -> Result<&Host> {
        match &self.item(id)?.body.data {
            Data::Host(h) => Ok(h),
            other => Err(wrong_type(id, "host", other)),
        }
    }

    pub fn group(&self, id: ItemId) -> Result<&Group> {
        match &self.item(id)?.body.data {
            Data::Group(g) => Ok(g),
            other => Err(wrong_type(id, "group", other)),
        }
    }

    /// Hosts sorted by label.
    pub fn hosts(&self) -> Vec<(ItemId, &Host)> {
        let mut hosts: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::Host(h) => Some((i.id, h)),
                _ => None,
            })
            .collect();
        hosts.sort_by_cached_key(|(id, h)| (h.label.to_lowercase(), *id));
        hosts
    }

    /// Groups sorted by name.
    pub fn groups(&self) -> Vec<(ItemId, &Group)> {
        let mut groups: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::Group(g) => Some((i.id, g)),
                _ => None,
            })
            .collect();
        groups.sort_by_cached_key(|(id, g)| (g.name.to_lowercase(), *id));
        groups
    }

    pub fn identity(&self, id: ItemId) -> Result<&Identity> {
        match &self.item(id)?.body.data {
            Data::Identity(i) => Ok(i),
            other => Err(wrong_type(id, "identity", other)),
        }
    }

    /// Identities sorted by label.
    pub fn identities(&self) -> Vec<(ItemId, &Identity)> {
        let mut identities: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::Identity(identity) => Some((i.id, identity)),
                _ => None,
            })
            .collect();
        identities.sort_by_cached_key(|(id, i)| (i.label.to_lowercase(), *id));
        identities
    }

    pub fn snippet(&self, id: ItemId) -> Result<&Snippet> {
        match &self.item(id)?.body.data {
            Data::Snippet(s) => Ok(s),
            other => Err(wrong_type(id, "snippet", other)),
        }
    }

    /// Snippets sorted by label.
    pub fn snippets(&self) -> Vec<(ItemId, &Snippet)> {
        let mut snippets: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::Snippet(s) => Some((i.id, s)),
                _ => None,
            })
            .collect();
        snippets.sort_by_cached_key(|(id, s)| (s.label.to_lowercase(), *id));
        snippets
    }

    pub fn workspace(&self, id: ItemId) -> Result<&Workspace> {
        match &self.item(id)?.body.data {
            Data::Workspace(w) => Ok(w),
            other => Err(wrong_type(id, "workspace", other)),
        }
    }

    /// Workspaces sorted by name.
    pub fn workspaces(&self) -> Vec<(ItemId, &Workspace)> {
        let mut workspaces: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::Workspace(w) => Some((i.id, w)),
                _ => None,
            })
            .collect();
        workspaces.sort_by_cached_key(|(id, w)| (w.name.to_lowercase(), *id));
        workspaces
    }

    /// Trusted keys with when they were trusted (ms since the epoch).
    pub fn known_hosts_with_dates(&self) -> Vec<(ItemId, &KnownHost, i64)> {
        let mut known: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::KnownHost(k) => Some((i.id, k, i.body.created)),
                _ => None,
            })
            .collect();
        known.sort_by_key(|(id, _, _)| *id);
        known
    }

    pub fn port_forward(&self, id: ItemId) -> Result<&PortForward> {
        match &self.item(id)?.body.data {
            Data::PortForward(f) => Ok(f),
            other => Err(wrong_type(id, "port_forward", other)),
        }
    }

    /// Saved tunnels sorted by label.
    pub fn port_forwards(&self) -> Vec<(ItemId, &PortForward)> {
        let mut forwards: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::PortForward(f) => Some((i.id, f)),
                _ => None,
            })
            .collect();
        forwards.sort_by_cached_key(|(id, f)| (f.label.to_lowercase(), *id));
        forwards
    }

    pub fn known_hosts(&self) -> Vec<(ItemId, &KnownHost)> {
        let mut known: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::KnownHost(k) => Some((i.id, k)),
                _ => None,
            })
            .collect();
        known.sort_by_key(|(id, _)| *id);
        known
    }

    /// Adds an item and returns its id.
    pub fn create(&mut self, data: Data) -> Result<ItemId> {
        let id = ItemId::new();
        self.create_all(vec![(id, data)])?;
        Ok(id)
    }

    /// Adds items, with ids chosen by the caller so they can refer to each
    /// other, and changes others, each from the revision its change was
    /// made from: all in one transaction, or none. Each has to hold with
    /// the others as they will be.
    pub fn create_and_update(
        &mut self,
        new: Vec<(ItemId, Data)>,
        changes: Vec<(ItemId, u64, Data)>,
    ) -> Result<()> {
        let mut incoming = HashMap::new();
        for (id, data) in &new {
            if self.taken(*id) || incoming.insert(*id, data).is_some() {
                return Err(Error::Invalid("duplicate item id"));
            }
        }
        for (changed, rev, data) in &changes {
            if incoming.insert(*changed, data).is_some() {
                return Err(Error::Invalid("duplicate item id"));
            }
            let old = self.item(*changed)?;
            if old.rev != *rev {
                return Err(Error::Conflict {
                    id: *changed,
                    expected: *rev,
                    current: old.rev,
                });
            }
            if old.body.data.kind() != data.kind() {
                return Err(Error::Invalid("cannot change item kind"));
            }
        }
        for (id, data) in &new {
            self.validate(*id, data, &incoming)?;
        }
        for (id, _, data) in &changes {
            self.validate(*id, data, &incoming)?;
        }
        let now = now_ms();
        let mut writes: Vec<Item> = new
            .into_iter()
            .map(|(id, data)| Item {
                id,
                rev: 1,
                body: Body {
                    created: now,
                    modified: now,
                    data,
                },
            })
            .collect();
        for (id, rev, data) in changes {
            writes.push(Item {
                id,
                rev: rev
                    .checked_add(1)
                    .ok_or(Error::Invalid("revision exhausted"))?,
                body: Body {
                    created: self.item(id)?.body.created,
                    modified: now,
                    data,
                },
            });
        }
        self.write(&writes, &[])?;
        for item in writes {
            self.items.insert(item.id, item);
        }
        Ok(())
    }

    /// Adds several items in one transaction, with ids chosen by the caller
    /// so they can refer to each other (an import, say). All or nothing.
    pub fn create_all(&mut self, items: Vec<(ItemId, Data)>) -> Result<()> {
        self.create_and_update(items, Vec::new())
    }

    /// Replaces several items' data, each from the revision its change was
    /// made from: all in one transaction, or none. Each has to hold with the
    /// others as they will be.
    pub fn update_all(&mut self, changes: Vec<(ItemId, u64, Data)>) -> Result<()> {
        let incoming: HashMap<ItemId, &Data> = changes.iter().map(|(id, _, d)| (*id, d)).collect();
        if incoming.len() != changes.len() {
            return Err(Error::Invalid("duplicate item id"));
        }
        for (id, rev, data) in &changes {
            let current = self.item(*id)?;
            if current.rev != *rev {
                return Err(Error::Conflict {
                    id: *id,
                    expected: *rev,
                    current: current.rev,
                });
            }
            if current.body.data.kind() != data.kind() {
                return Err(wrong_type(*id, current.body.data.kind(), data));
            }
            self.validate(*id, data, &incoming)?;
        }
        let now = now_ms();
        let mut changed = Vec::with_capacity(changes.len());
        for (id, _, data) in changes {
            let mut item = self.item(id)?.clone();
            item.rev += 1;
            item.body.modified = now;
            item.body.data = data;
            changed.push(item);
        }
        if changed.is_empty() {
            return Ok(());
        }
        self.write(&changed, &[])?;
        for item in changed {
            self.items.insert(item.id, item);
        }
        Ok(())
    }

    /// Replaces an item's data. `rev` is the revision the change was made
    /// from; if the item moved on since, nothing is written.
    pub fn update(&mut self, id: ItemId, rev: u64, data: Data) -> Result<u64> {
        let current = self.item(id)?;
        if current.rev != rev {
            return Err(Error::Conflict {
                id,
                expected: rev,
                current: current.rev,
            });
        }
        if current.body.data.kind() != data.kind() {
            return Err(wrong_type(id, current.body.data.kind(), &data));
        }
        self.validate(id, &data, &HashMap::new())?;
        let mut item = current.clone();
        item.rev += 1;
        item.body.modified = now_ms();
        item.body.data = data;
        self.write(std::slice::from_ref(&item), &[])?;
        let rev = item.rev;
        self.items.insert(id, item);
        Ok(rev)
    }

    /// Deletes an item. What was inside a deleted group moves up to that
    /// group's parent. A host that other hosts jump through cannot be
    /// deleted until they stop using it; its tunnels go with it. The hosts
    /// and groups that used a deleted identity go back to inheriting one,
    /// and a deleted SSH key is no longer one of anybody's keys. So it is for
    /// what [`Self::undo_delete`] may still bring back, too.
    pub fn delete(&mut self, id: ItemId) -> Result<()> {
        let mut moved = Vec::new();
        let mut gone = vec![id];
        match &self.item(id)?.body.data {
            Data::Group(group) => {
                let parent = group.parent;
                moved = self.changed_where(
                    |data| match data {
                        Data::Group(g) => g.parent == Some(id),
                        Data::Host(h) => h.group == Some(id),
                        _ => false,
                    },
                    |data| match data {
                        Data::Group(g) => g.parent = parent,
                        Data::Host(h) => h.group = parent,
                        _ => {}
                    },
                );
            }
            Data::Identity(_) => {
                moved = self.changed_where(
                    |data| {
                        let settings = match data {
                            Data::Group(g) => &g.settings,
                            Data::Host(h) => &h.settings,
                            _ => return false,
                        };
                        settings.identity == Some(UseIdentity::Id(id))
                    },
                    |data| match data {
                        Data::Group(g) => g.settings.identity = None,
                        Data::Host(h) => h.settings.identity = None,
                        _ => {}
                    },
                );
            }
            Data::Secret(secret) => {
                if let Some(key) = secrets::key_reference(secret.kind, id) {
                    moved = self.changed_where(
                        |data| {
                            let settings = match data {
                                Data::Group(g) => &g.settings,
                                Data::Host(h) => &h.settings,
                                Data::Identity(i) => &i.settings,
                                _ => return false,
                            };
                            let files = settings.identity_files.as_ref();
                            files.is_some_and(|files| files.contains(&key))
                        },
                        |data| {
                            let settings = match data {
                                Data::Group(g) => &mut g.settings,
                                Data::Host(h) => &mut h.settings,
                                Data::Identity(i) => &mut i.settings,
                                _ => return,
                            };
                            if let Some(files) = &mut settings.identity_files {
                                files.retain(|f| *f != key);
                                // With no other, it inherits them again.
                                if files.is_empty() {
                                    settings.identity_files = None;
                                }
                            }
                        },
                    );
                }
            }
            Data::Host(_) => {
                let users = self.jump_users(id);
                if !users.is_empty() {
                    return Err(Error::InUse(id, users));
                }
                gone.extend(
                    self.port_forwards()
                        .into_iter()
                        .filter(|(_, f)| f.host == id)
                        .map(|(fid, _)| fid),
                );
            }
            _ => {}
        }
        let (moved, kept): (Vec<Item>, Vec<Item>) = moved
            .into_iter()
            .partition(|item| self.items.contains_key(&item.id));
        self.write(&moved, &gone)?;
        let gone: Vec<Item> = gone.iter().filter_map(|g| self.items.remove(g)).collect();
        if matches!(
            gone.first().map(|item| &item.body.data),
            Some(Data::Host(_) | Data::Group(_) | Data::Snippet(_) | Data::PortForward(_))
        ) {
            self.last_deleted = Some(Deleted {
                id,
                gone,
                moved: moved.iter().map(|item| item.id).collect(),
            });
        } else if let Some(deleted) = &mut self.last_deleted {
            for item in kept {
                if let Some(old) = deleted.gone.iter_mut().find(|old| old.id == item.id) {
                    *old = item;
                }
            }
        }
        for item in moved {
            self.items.insert(item.id, item);
        }
        Ok(())
    }

    /// Brings back the host, group, snippet or tunnel `id`, if it is the last
    /// of them deleted and the vault was not locked since: with its own id,
    /// so that whatever names it finds it again, and as it was, what this
    /// version does not know included. A host comes with its tunnels. What
    /// was inside a group goes back into it, unless it was moved elsewhere
    /// meanwhile. All in one transaction, or nothing.
    pub fn undo_delete(&mut self, id: ItemId) -> Result<()> {
        if self.is_locked() {
            return Err(Error::Locked);
        }
        let Some(deleted) = self.last_deleted.as_ref().filter(|d| d.id == id) else {
            return Err(Error::NotFound(id));
        };
        if deleted.gone.iter().any(|item| self.taken(item.id)) {
            return Err(Error::Invalid("duplicate item id"));
        }
        let now = now_ms();
        let mut back = deleted.gone.clone();
        let parent = back.iter().find_map(|item| match &item.body.data {
            Data::Group(g) => Some(g.parent),
            _ => None,
        });
        if let Some(parent) = parent {
            for child in deleted.moved.iter().filter_map(|c| self.items.get(c)) {
                let mut child = child.clone();
                let place = match &mut child.body.data {
                    Data::Group(g) => &mut g.parent,
                    Data::Host(h) => &mut h.group,
                    _ => continue,
                };
                if *place == parent {
                    *place = Some(id);
                    back.push(child);
                }
            }
        }
        for item in &mut back {
            item.rev += 1;
            item.body.modified = now;
        }
        let incoming: HashMap<ItemId, &Data> =
            back.iter().map(|item| (item.id, &item.body.data)).collect();
        for item in &back {
            // It was in the vault like this. What it lacks now it lacked
            // then: no other way of losing an item keeps the undo.
            self.validate_references(item.id, &item.body.data, &incoming, |_| true)?;
        }
        self.write(&back, &[])?;
        self.last_deleted = None;
        for item in back {
            self.items.insert(item.id, item);
        }
        Ok(())
    }

    /// Changes what [`Self::undo_delete`] would bring back as `edit` says,
    /// with None for what stays as it is: for a change made to all that names
    /// something, which may be gone when it comes back. Nothing is written.
    pub fn edit_deleted(&mut self, edit: impl Fn(&Data) -> Option<Data>) {
        let deleted = self.last_deleted.iter_mut().flat_map(|d| &mut d.gone);
        for item in deleted {
            if let Some(data) = edit(&item.body.data) {
                item.body.data = data;
            }
        }
    }

    /// The items that `points` picks as `edit` leaves them, to be written.
    /// Only those are copied: they are few, and the vault may have thousands.
    /// Those that [`Self::undo_delete`] would bring back are among them.
    fn changed_where(&self, points: impl Fn(&Data) -> bool, edit: impl Fn(&mut Data)) -> Vec<Item> {
        let now = now_ms();
        let deleted = self.last_deleted.iter().flat_map(|d| &d.gone);
        self.items
            .values()
            .chain(deleted.filter(|item| !self.items.contains_key(&item.id)))
            .filter(|item| points(&item.body.data))
            .map(|item| {
                let mut item = item.clone();
                edit(&mut item.body.data);
                item.rev += 1;
                item.body.modified = now;
                item
            })
            .collect()
    }

    /// Hosts and groups whose route jumps through `host`.
    pub fn jump_users(&self, host: ItemId) -> Vec<ItemId> {
        let mut users: Vec<ItemId> = self
            .items
            .values()
            .filter(|i| {
                let settings = match &i.body.data {
                    Data::Host(h) => &h.settings,
                    Data::Group(g) => &g.settings,
                    _ => return false,
                };
                matches!(&settings.route, Some(Route::Jump(jumps))
                    if jumps.contains(&Jump::Host(host)))
            })
            .map(|i| i.id)
            .collect();
        users.sort();
        users
    }

    /// This device's defaults (`read_os_release` and `session_log` so far):
    /// they go over the built-in ones, and groups, identities and hosts
    /// over them. Their origin is [`Origin::Default`].
    pub fn set_device_defaults(&mut self, device: Settings) {
        self.device = device;
    }

    pub fn device_defaults(&self) -> &Settings {
        &self.device
    }

    /// The settings a connection to `host` uses, and where each came from.
    pub fn effective(&self, host: ItemId) -> Result<Effective> {
        let h = self.host(host)?;
        self.resolve(h.group, &h.settings)
    }

    /// What a host in `group` (or at the top level) gets before its own
    /// settings, as an editor shows it: the defaults, the groups' and the
    /// identity's. `identity` is the editor's choice, if it makes one.
    pub fn inherited(
        &self,
        group: Option<ItemId>,
        identity: Option<UseIdentity>,
    ) -> Result<Effective> {
        let own = Settings {
            identity,
            ..Settings::default()
        };
        self.resolve(group, &own)
    }

    fn resolve(&self, group: Option<ItemId>, own: &Settings) -> Result<Effective> {
        let mut chain = Vec::new();
        let mut next = group;
        while let Some(gid) = next {
            if chain.iter().any(|(id, _)| *id == gid) {
                return Err(Error::Cycle);
            }
            let g = self.group(gid)?;
            chain.push((gid, &g.settings));
            next = g.parent;
        }
        // The nearest choice wins: the host's own, then the groups' from
        // the inside out. One deleted meanwhile (another device) is none.
        let chosen = own
            .identity
            .or_else(|| chain.iter().find_map(|(_, s)| s.identity));
        let identity = match chosen {
            Some(UseIdentity::Id(iid)) => match self.identity(iid) {
                Ok(i) => Some((iid, &i.settings)),
                // Damaged is not deleted: logging in as someone else, with
                // other keys, is not what was chosen.
                Err(e @ Error::SetAside(_)) => return Err(e),
                Err(_) => None,
            },
            _ => None,
        };
        Ok(Effective::resolve(
            &self.device,
            chain.into_iter().rev(),
            identity,
            own,
        ))
    }

    /// The identity `host` ends up with and who chose it (the host, or a
    /// group), with `changes` applied over what each item sets itself.
    fn identity_choice(
        &self,
        host: ItemId,
        changes: &HashMap<ItemId, Option<UseIdentity>>,
    ) -> (Option<ItemId>, Option<Origin>) {
        let own = |id: ItemId, settings: &Settings| match changes.get(&id) {
            Some(change) => *change,
            None => settings.identity,
        };
        let Ok(h) = self.host(host) else {
            return (None, None);
        };
        let mut found = own(host, &h.settings).map(|c| (c, Origin::Host));
        let mut next = h.group;
        let mut seen = HashSet::new();
        while found.is_none()
            && let Some(gid) = next.filter(|g| seen.insert(*g))
        {
            let Ok(g) = self.group(gid) else { break };
            found = own(gid, &g.settings).map(|c| (c, Origin::Group(gid)));
            next = g.parent;
        }
        match found {
            Some((UseIdentity::Id(iid), origin)) if self.identity(iid).is_ok() => {
                (Some(iid), Some(origin))
            }
            Some((_, origin)) => (None, Some(origin)),
            None => (None, None),
        }
    }

    /// Hosts and groups that choose `identity` themselves.
    pub fn identity_choosers(&self, identity: ItemId) -> Vec<ItemId> {
        let mut users: Vec<ItemId> = self
            .items
            .values()
            .filter(|i| {
                let settings = match &i.body.data {
                    Data::Host(h) => &h.settings,
                    Data::Group(g) => &g.settings,
                    _ => return false,
                };
                settings.identity == Some(UseIdentity::Id(identity))
            })
            .map(|i| i.id)
            .collect();
        users.sort();
        users
    }

    /// Hosts that end up with `identity`, sorted by label.
    pub fn identity_hosts(&self, identity: ItemId) -> Vec<ItemId> {
        self.hosts()
            .into_iter()
            .map(|(id, _)| id)
            .filter(|&id| self.identity_choice(id, &HashMap::new()).0 == Some(identity))
            .collect()
    }

    /// What making exactly `choosers` (hosts and groups) choose `identity`
    /// would do to each host: the identity it has now and the one it would
    /// have, and who would choose that one. Hosts sorted by label.
    pub fn identity_use_preview(
        &self,
        identity: ItemId,
        choosers: &HashSet<ItemId>,
    ) -> Vec<IdentityUse> {
        let changes = self.identity_changes(identity, choosers);
        self.hosts()
            .into_iter()
            .map(|(id, _)| {
                let (before, _) = self.identity_choice(id, &HashMap::new());
                let (after, by) = self.identity_choice(id, &changes);
                IdentityUse {
                    host: id,
                    before,
                    after,
                    by,
                }
            })
            .collect()
    }

    /// Makes exactly `choosers` (hosts and groups) choose `identity`: they
    /// choose it, and those that chose it and are not in `choosers` go
    /// back to inheriting one. One write; returns how many items changed.
    pub fn use_identity(&mut self, identity: ItemId, choosers: &HashSet<ItemId>) -> Result<usize> {
        self.identity(identity)?;
        for id in choosers {
            match self.item(*id)?.body.data {
                Data::Host(_) | Data::Group(_) => {}
                ref other => return Err(wrong_type(*id, "host", other)),
            }
        }
        let now = now_ms();
        let mut changed = Vec::new();
        for (id, choice) in self.identity_changes(identity, choosers) {
            let mut item = self.item(id)?.clone();
            match &mut item.body.data {
                Data::Host(h) => h.settings.identity = choice,
                Data::Group(g) => g.settings.identity = choice,
                _ => continue,
            }
            item.rev += 1;
            item.body.modified = now;
            changed.push(item);
        }
        // Whoever listens reads its lists again.
        if changed.is_empty() {
            return Ok(0);
        }
        self.write(&changed, &[])?;
        let count = changed.len();
        for item in changed {
            self.items.insert(item.id, item);
        }
        Ok(count)
    }

    /// The `identity` setting each item would get from [`Self::use_identity`].
    fn identity_changes(
        &self,
        identity: ItemId,
        choosers: &HashSet<ItemId>,
    ) -> HashMap<ItemId, Option<UseIdentity>> {
        let mut changes = HashMap::new();
        for item in self.items.values() {
            let current = match &item.body.data {
                Data::Host(h) => h.settings.identity,
                Data::Group(g) => g.settings.identity,
                _ => continue,
            };
            let chooses = current == Some(UseIdentity::Id(identity));
            match (choosers.contains(&item.id), chooses) {
                (true, false) => {
                    changes.insert(item.id, Some(UseIdentity::Id(identity)));
                }
                (false, true) => {
                    changes.insert(item.id, None);
                }
                _ => {}
            }
        }
        changes
    }

    /// Hosts matching every word of `query` (case-insensitive) in their
    /// label, address, user, tags or group names; sorted by label.
    pub fn search(&self, query: &str) -> Vec<ItemId> {
        let words: Vec<String> = query.split_whitespace().map(str::to_lowercase).collect();
        self.hosts()
            .into_iter()
            .filter(|(_, h)| {
                let mut text = vec![h.label.to_lowercase(), h.address.to_lowercase()];
                text.extend(h.settings.user.iter().map(|u| u.to_lowercase()));
                text.extend(h.tags.iter().map(|t| t.to_lowercase()));
                let mut next = h.group;
                let mut seen = HashSet::new();
                while let Some(gid) = next.filter(|g| seen.insert(*g)) {
                    let Ok(g) = self.group(gid) else { break };
                    text.push(g.name.to_lowercase());
                    next = g.parent;
                }
                words.iter().all(|w| text.iter().any(|t| t.contains(w)))
            })
            .map(|(id, _)| id)
            .collect()
    }

    /// Every tag in use and how many hosts carry it.
    pub fn tags(&self) -> BTreeMap<String, usize> {
        let mut tags = BTreeMap::new();
        for (_, h) in self.hosts() {
            for t in &h.tags {
                *tags.entry(t.clone()).or_insert(0) += 1;
            }
        }
        tags
    }

    /// The trusted keys as `known_hosts` text, for `vaelik-ssh`.
    pub fn known_hosts_text(&self) -> String {
        let mut text = String::new();
        // One that is not a single line (written before the vault checked)
        // is left out rather than read as several.
        for (_, k) in self.known_hosts() {
            if k.usable_for_connections() {
                text.push_str(&k.to_line());
                text.push('\n');
            }
        }
        text
    }

    /// Trusts `key` (OpenSSH format) for `host:port`, replacing the keys of
    /// the same algorithm trusted for exactly that host before: what
    /// accepting a new key after TOFU, or a change, does.
    pub fn trust_host_key(&mut self, host: &str, port: u16, key: &str) -> Result<ItemId> {
        self.trust_host_key_replacing(host, port, key, &[])
    }

    /// Replaces the pin and records host-specific revocations in the same
    /// transaction. The caller resolves matching keys from every trust source.
    pub fn trust_host_key_replacing(
        &mut self,
        host: &str,
        port: u16,
        key: &str,
        revoked: &[String],
    ) -> Result<ItemId> {
        let hosts = host_spec(host, port);
        let algorithm = key.split_whitespace().next().unwrap_or_default();
        if algorithm.is_empty() || key.split_whitespace().count() < 2 {
            return Err(Error::Invalid("not an OpenSSH public key"));
        }
        let replaced: Vec<ItemId> = self
            .known_hosts()
            .into_iter()
            .filter(|(_, k)| {
                k.marker.is_none()
                    && k.hosts.eq_ignore_ascii_case(&hosts)
                    && k.key.split_whitespace().next() == Some(algorithm)
            })
            .map(|(id, _)| id)
            .collect();
        let known = KnownHost {
            hosts: hosts.clone(),
            key: key.split_whitespace().take(2).collect::<Vec<_>>().join(" "),
            ..KnownHost::default()
        };
        if !known.is_well_formed() {
            return Err(Error::Invalid("not a host name and a key"));
        }
        let mut records = vec![known];
        for old in revoked {
            let old = KnownHost {
                hosts: hosts.clone(),
                key: old.split_whitespace().take(2).collect::<Vec<_>>().join(" "),
                marker: Some(proto::Marker::Revoked),
                ..KnownHost::default()
            };
            if !old.is_well_formed() {
                return Err(Error::Invalid("not a revoked public key"));
            }
            records.push(old);
        }
        let now = now_ms();
        let items: Vec<_> = records
            .into_iter()
            .map(|known| Item {
                id: ItemId::new(),
                rev: 1,
                body: Body {
                    created: now,
                    modified: now,
                    data: Data::KnownHost(known),
                },
            })
            .collect();
        let id = items[0].id;
        self.write(&items, &replaced)?;
        for old in replaced {
            self.items.remove(&old);
        }
        for item in items {
            self.items.insert(item.id, item);
        }
        Ok(id)
    }

    fn item(&self, id: ItemId) -> Result<&Item> {
        self.items.get(&id).ok_or_else(|| self.missing(id))
    }

    fn missing(&self, id: ItemId) -> Error {
        if self.is_set_aside(id) {
            Error::SetAside(id)
        } else {
            Error::NotFound(id)
        }
    }

    /// Checks `data` as the new content of `id`, with `incoming` items
    /// about to be created alongside it. What the stored item already
    /// referred to may be gone or set aside: its other fields can still be
    /// changed. A reference that is new must exist.
    fn validate(&self, id: ItemId, data: &Data, incoming: &HashMap<ItemId, &Data>) -> Result<()> {
        let had = self
            .items
            .get(&id)
            .map(|i| references(&i.body.data))
            .unwrap_or_default();
        well_formed(data)?;
        self.validate_references(id, data, incoming, |other| had.contains(&other))
    }

    /// That `data` leaves the vault consistent: what it refers to is of the
    /// right type, no group is inside itself, nothing is over its size.
    /// `may_miss` says which items may not exist.
    fn validate_references(
        &self,
        id: ItemId,
        data: &Data,
        incoming: &HashMap<ItemId, &Data>,
        may_miss: impl Fn(ItemId) -> bool,
    ) -> Result<()> {
        let kind_of = |other: ItemId| -> Option<&'static str> {
            incoming
                .get(&other)
                .map(|d| d.kind())
                .or_else(|| self.items.get(&other).map(|i| i.body.data.kind()))
        };
        let expect = |other: ItemId, expected: &'static str| match kind_of(other) {
            None if may_miss(other) => Ok(()),
            None => Err(self.missing(other)),
            Some(found) if found != expected => Err(Error::WrongType {
                id: other,
                expected,
                found,
            }),
            Some(_) => Ok(()),
        };
        let check_identity = |settings: &Settings| -> Result<()> {
            match settings.identity {
                Some(UseIdentity::Id(identity)) => expect(identity, "identity"),
                _ => Ok(()),
            }
        };
        let check_route = |settings: &Settings| -> Result<()> {
            if let Some(Route::Jump(jumps)) = &settings.route {
                for jump in jumps {
                    if let Jump::Host(target) = jump {
                        if *target == id {
                            return Err(Error::Invalid("a host cannot jump through itself"));
                        }
                        expect(*target, "host")?;
                    }
                }
            }
            Ok(())
        };
        match data {
            Data::Host(h) => {
                if let Some(g) = h.group {
                    expect(g, "group")?;
                }
                check_identity(&h.settings)?;
                check_route(&h.settings)
            }
            Data::Group(g) => {
                // Walk up from the new parent; reaching `id` means a loop.
                let mut next = g.parent;
                let mut steps = 0;
                while let Some(parent) = next {
                    if parent == id || steps > incoming.len() + self.items.len() {
                        return Err(Error::Cycle);
                    }
                    expect(parent, "group")?;
                    next = match incoming.get(&parent) {
                        Some(Data::Group(p)) => p.parent,
                        _ => match self.items.get(&parent).map(|i| &i.body.data) {
                            Some(Data::Group(p)) => p.parent,
                            _ => None,
                        },
                    };
                    steps += 1;
                }
                check_identity(&g.settings)?;
                check_route(&g.settings)
            }
            Data::PortForward(f) => expect(f.host, "host"),
            Data::Secret(s) => {
                if !self.is_encrypted() {
                    return Err(Error::Invalid("encrypt the vault before storing secrets"));
                }
                if s.label.len() > 1024 || s.binding.len() > 8192 || s.value.len() > 1024 * 1024 {
                    return Err(Error::Invalid("invalid credential size"));
                }
                Ok(())
            }
            // The hosts of a workspace are not checked: one deleted later
            // leaves a pane that asks what to open.
            Data::Identity(_) | Data::Snippet(_) | Data::Workspace(_) | Data::KnownHost(_) => {
                Ok(())
            }
            Data::Unsupported => Err(Error::Invalid("unsupported items cannot be written")),
        }
    }
}

/// What an item needs to be written today, by itself. One that is already
/// there, or in a copy, may be from before some of these rules: it still
/// reads, and whoever uses it looks at it.
fn well_formed(data: &Data) -> Result<()> {
    let blank = |text: &str| text.trim().is_empty();
    let why = match data {
        Data::Host(h) if blank(&h.label) || blank(&h.address) => {
            "a host needs a label and an address"
        }
        Data::Group(g) if blank(&g.name) => "a group needs a name",
        Data::Identity(i) if blank(&i.label) => "an identity needs a name",
        Data::Identity(i) => {
            let mut set = Vec::new();
            Settings::default().overlay(&i.settings, |f| set.push(f));
            if set.iter().all(|f| IDENTITY_FIELDS.contains(f)) {
                return Ok(());
            }
            "an identity sets only a user, keys, certificates and an agent"
        }
        Data::Snippet(s) if blank(&s.label) || blank(&s.script) => {
            "a snippet needs a name and a command"
        }
        Data::Workspace(w) if blank(&w.name) || w.tabs.is_empty() => {
            "a workspace needs a name and a tab"
        }
        Data::KnownHost(k) if !k.is_well_formed() => {
            "a known host needs patterns and a key, on one line"
        }
        Data::PortForward(f) if blank(&f.label) => "a tunnel needs a name",
        Data::PortForward(f) if f.listen_port == 0 => "a tunnel needs a port to listen on",
        Data::PortForward(f)
            if f.kind != ForwardKind::Dynamic
                && (f.dest_host.as_deref().is_none_or(blank)
                    || f.dest_port.is_none_or(|p| p == 0)) =>
        {
            "a tunnel needs a destination"
        }
        Data::Secret(s) if s.value.is_empty() => "invalid credential size",
        _ => return Ok(()),
    };
    Err(Error::Invalid(why))
}

/// What [`Vault::identity_use_preview`] says of a host.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IdentityUse {
    pub host: ItemId,
    pub before: Option<ItemId>,
    pub after: Option<ItemId>,
    /// Who would choose `after`: the host, or one of its groups. `None`
    /// when nothing chooses.
    pub by: Option<Origin>,
}

fn wrong_type(id: ItemId, expected: &'static str, found: &Data) -> Error {
    Error::WrongType {
        id,
        expected,
        found: found.kind(),
    }
}

/// `host` or `[host]:port`, as OpenSSH writes host names.
fn host_spec(host: &str, port: u16) -> String {
    if port == 22 {
        host.to_owned()
    } else {
        format!("[{host}]:{port}")
    }
}

#[cfg(test)]
mod tests;
