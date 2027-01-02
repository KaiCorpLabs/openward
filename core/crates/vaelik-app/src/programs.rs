//! Importing from other programs (Termius, PuTTY, MobaXterm, Tabby,
//! SecureCRT): what [`vaelik_import`] read, as vault items.
//!
//! Everything goes into one top-level group named after the program, with
//! the program's own folders inside. Items keep the program's id
//! (`imported`), so a second import leaves what came before alone, with
//! the user's changes, and brings only what is new. What came incomplete,
//! because part of it could not be read, is marked: a later import that
//! reads it whole fills in what is still missing, and replaces nothing.
//!
//! Keys the other program keeps inside itself never enter the vault: the
//! same key is looked for in `~/.ssh` (by its public half), or written
//! there when the user asks, readable only by them. Passwords are never
//! imported.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use vaelik_import::bundle::{self, Bundle, JumpRef, KeyRef, Names, Program, Warning, WarningKind};
use vaelik_ssh::keyfile::{self, decode_secret_key};
use vaelik_ssh::russh::keys::HashAlg;
use vaelik_ssh::russh::keys::ssh_key::PublicKey;
use vaelik_vault::Vault;
use vaelik_vault::proto::{
    Data, ForwardKind, Group, Host, Identity, Imported, ItemId, Jump, KnownHost, PortForward,
    Route, Settings, Snippet, UseIdentity,
};
use zeroize::Zeroizing;

use crate::App;
use crate::keys::algorithm;
use crate::local::Local;
use crate::private_file::{self, For};

/// The top-level group's own `imported.id`.
const TOP: &str = "*";

/// What was read from a program, held between the preview and the import.
#[derive(Clone, Debug)]
pub struct Read {
    pub program: Program,
    pub bundle: Bundle,
    pub keys: Vec<KeyMatch>,
}

/// A key kept inside the other program, and what this computer has.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KeyMatch {
    pub id: String,
    pub label: String,
    /// `Ed25519`, `RSA 3072`…, when the key could be read.
    pub algorithm: Option<String>,
    pub fingerprint: Option<String>,
    /// The same key in `~/.ssh`, as `~/.ssh/…`.
    pub found: Option<String>,
    /// Where it would be saved, as `~/.ssh/…`: a name not taken yet.
    pub save_as: String,
    /// Hosts and identities that use it.
    pub used_by: usize,
    /// Behind a passphrase; if not, whoever has the file has the key.
    pub encrypted: bool,
}

/// Reads what `bundle` refers to on this computer: its stored keys.
pub fn read(program: Program, bundle: Bundle, local: &Local) -> Read {
    let mine = ssh_dir_keys(&local.ssh_dir);
    let mut taken = HashSet::new();
    let mut used_by: HashMap<&str, usize> = HashMap::new();
    for keys in bundle
        .hosts
        .iter()
        .map(|h| &h.keys)
        .chain(bundle.identities.iter().map(|i| &i.keys))
        .chain(bundle.groups.iter().map(|g| &g.keys))
    {
        for (n, k) in keys.iter().enumerate() {
            if let KeyRef::Stored(id) = k
                && !keys[..n].contains(k)
            {
                *used_by.entry(id).or_default() += 1;
            }
        }
    }
    let keys = bundle
        .keys
        .iter()
        .map(|k| {
            let public = public_key(&k.private_key, k.passphrase.as_ref().map(|p| p.as_str()));
            let found = public.as_ref().and_then(|p| {
                mine.iter()
                    .find(|(_, q)| q.key_data() == p.key_data())
                    .map(|(path, _)| tilde(local, path))
            });
            KeyMatch {
                id: k.id.clone(),
                label: k.label.clone(),
                algorithm: public.as_ref().map(|p| algorithm(p.key_data())),
                fingerprint: public
                    .as_ref()
                    .map(|p| p.fingerprint(HashAlg::Sha256).to_string()),
                found,
                save_as: tilde(
                    local,
                    &free_name(&local.ssh_dir, program, &k.label, &mut taken),
                ),
                used_by: used_by.get(k.id.as_str()).copied().unwrap_or(0),
                encrypted: crate::keychain::is_encrypted(&k.private_key),
            }
        })
        .collect();
    Read {
        program,
        bundle,
        keys,
    }
}

/// The public half of a key in any format the other program kept:
/// OpenSSH (readable without the passphrase), PEM, PKCS#8 or PuTTY's.
fn public_key(private: &str, passphrase: Option<&str>) -> Option<PublicKey> {
    if let Ok(k) = keyfile::from_openssh(private) {
        return Some(k.public_key().clone());
    }
    decode_secret_key(private, passphrase)
        .ok()
        .map(|k| k.public_key().clone())
}

/// The public keys in `~/.ssh`, by the private key's path: from each
/// `.pub`, or from OpenSSH private keys without one.
fn ssh_dir_keys(dir: &Path) -> Vec<(PathBuf, PublicKey)> {
    let mut out = Vec::new();
    let Ok(entries) = fs::read_dir(dir) else {
        return out;
    };
    let mut files: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    files.sort();
    for f in &files {
        let small = fs::metadata(f).is_ok_and(|m| m.is_file() && m.len() < 64 * 1024);
        if !small {
            continue;
        }
        let name = f.file_name().unwrap_or_default().to_string_lossy();
        if let Some(stem) = name.strip_suffix(".pub") {
            if name.ends_with("-cert.pub") {
                continue;
            }
            if let Ok(k) = PublicKey::read_openssh_file(f) {
                out.push((f.with_file_name(stem), k));
            }
        } else if !files
            .iter()
            .any(|g| g.file_name() == Some(format!("{name}.pub").as_ref()))
            && let Ok(text) = fs::read_to_string(f)
            && text.starts_with("-----BEGIN OPENSSH PRIVATE KEY-----")
            && let Ok(k) = keyfile::from_openssh(&text)
        {
            out.push((f.clone(), k.public_key().clone()));
        }
    }
    out
}

/// `~/.ssh/<program>-<label>`, made safe for a file name and not taken.
fn free_name(dir: &Path, program: Program, label: &str, taken: &mut HashSet<PathBuf>) -> PathBuf {
    let safe: String = label
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c.to_ascii_lowercase()
            } else {
                '-'
            }
        })
        .collect();
    let safe = safe.trim_matches('-');
    let base = if safe.is_empty() {
        program.id().to_owned()
    } else {
        format!("{}-{safe}", program.id())
    };
    let mut n = 1;
    loop {
        let name = if n == 1 {
            base.clone()
        } else {
            format!("{base}-{n}")
        };
        let path = dir.join(&name);
        let pub_path = dir.join(format!("{name}.pub"));
        if !path.exists() && !pub_path.exists() && taken.insert(path.clone()) {
            return path;
        }
        n += 1;
    }
}

fn tilde(local: &Local, path: &Path) -> String {
    match path.strip_prefix(&local.home) {
        Ok(rest) => format!("~/{}", rest.to_string_lossy().replace('\\', "/")),
        Err(_) => path.to_string_lossy().into_owned(),
    }
}

/// One group or host of the preview, in the program's order.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PreviewItem {
    pub id: String,
    pub is_group: bool,
    pub label: String,
    /// `user@address`, for hosts.
    pub address: String,
    pub parent: Option<String>,
    /// Imported before: it stays as it is.
    pub existing: bool,
    /// Why it cannot come (`telnet`…).
    pub unsupported: Option<String>,
    /// Labels it jumps through.
    pub jumps: Vec<String>,
    /// Of those that are in this list, their ids, in the same order: two
    /// hosts can have one label.
    pub jump_ids: Vec<String>,
    /// New tunnels it would bring.
    pub tunnels: usize,
    pub tags: Vec<String>,
    /// Part of it could not be read this time.
    pub incomplete: bool,
    /// A host that came incomplete and has now been read whole: importing
    /// it again fills in what it lacks.
    pub completes: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Preview {
    pub program: Program,
    /// The top-level group an earlier import made, by its name now.
    pub group: Option<String>,
    pub items: Vec<PreviewItem>,
    /// Named identities, and how many are new.
    pub identities: usize,
    pub new_identities: usize,
    pub new_tunnels: usize,
    pub new_snippets: usize,
    pub new_known_hosts: usize,
    pub known_hosts: Vec<KnownHostPreview>,
    pub keys: Vec<KeyMatch>,
    pub warnings: Vec<Warning>,
    pub passwords: usize,
    pub passphrases: usize,
}

/// An exact trust entry, identified by its position in the retained read,
/// not an id controlled by the source file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KnownHostPreview {
    pub id: String,
    pub line: String,
    pub fingerprint: String,
}

/// The items of one kind in the vault, by what their program calls them.
#[derive(Default)]
struct Index {
    own: HashMap<String, ItemId>,
    /// By [`Names::local`], for what is read without a name of its own.
    local: HashMap<String, ItemId>,
}

impl Index {
    /// `found` if what was read has the item under its own name: then
    /// whatever has its number on this computer now is another one. Of two
    /// items with one name, the first.
    fn add(&mut self, names: Names, id: ItemId, found: bool) {
        self.own.entry(names.own.to_owned()).or_insert(id);
        if let Some(local) = names.local.filter(|_| !found) {
            self.local.entry(local.to_owned()).or_insert(id);
        }
    }

    fn get(&self, names: Names) -> Option<ItemId> {
        let other = || match names.local {
            // One that came before it had a name of its own.
            Some(local) => self.own.get(local),
            None => self.local.get(names.own),
        };
        self.own.get(names.own).or_else(other).copied()
    }
}

/// Items of `program` already in the vault, by type and program id.
struct Existing {
    program: Program,
    groups: Index,
    hosts: Index,
    identities: Index,
    snippets: Index,
    /// As [`tunnel_id`] makes them.
    tunnels: Index,
    known: HashSet<(String, String)>,
    known_ids: Index,
    /// The hosts, groups and identities that came incomplete.
    incomplete: HashSet<ItemId>,
    /// Of those, the ones whose group could not be read.
    unplaced: HashSet<ItemId>,
    top: Option<ItemId>,
}

impl Existing {
    fn new(vault: &Vault, read: &Read) -> Self {
        let program = read.program;
        let b = &read.bundle;
        fn mine(i: &Option<Imported>, program: Program) -> Option<&str> {
            let i = i.as_ref().filter(|i| i.from == program.id())?;
            Some(&i.id)
        }
        // The names of what was read, of each kind.
        fn own<'a>(ids: impl Iterator<Item = &'a String>, program: Program) -> HashSet<&'a str> {
            ids.map(|id| bundle::names(program, id).own).collect()
        }
        let index = |index: &mut Index, read: &HashSet<&str>, id, i: &Option<Imported>| {
            if let Some(name) = mine(i, program) {
                let names = bundle::names(program, name);
                index.add(names, id, read.contains(names.own));
            }
        };
        let mut incomplete = HashSet::new();
        let mut unplaced = HashSet::new();
        let mut note = |id: ItemId, i: &Option<Imported>| {
            let Some(i) = i.as_ref().filter(|i| i.from == program.id()) else {
                return;
            };
            if i.incomplete() {
                incomplete.insert(id);
            }
            if i.unplaced() {
                unplaced.insert(id);
            }
        };
        let mut top = None;
        let mut groups = Index::default();
        let read_groups = own(b.groups.iter().map(|g| &g.id), program);
        for (id, g) in vault.groups() {
            if mine(&g.imported, program) == Some(TOP) {
                top = Some(id);
                continue;
            }
            note(id, &g.imported);
            index(&mut groups, &read_groups, id, &g.imported);
        }
        let mut hosts = Index::default();
        let read_hosts = own(b.hosts.iter().map(|h| &h.id), program);
        for (id, h) in vault.hosts() {
            note(id, &h.imported);
            index(&mut hosts, &read_hosts, id, &h.imported);
        }
        let mut identities = Index::default();
        let read_identities = own(b.identities.iter().map(|i| &i.id), program);
        for (id, i) in vault.identities() {
            note(id, &i.imported);
            index(&mut identities, &read_identities, id, &i.imported);
        }
        let mut snippets = Index::default();
        let read_snippets = own(b.snippets.iter().map(|s| &s.id), program);
        for (id, s) in vault.snippets() {
            index(&mut snippets, &read_snippets, id, &s.imported);
        }
        // A tunnel's id has its host's inside.
        let mut tunnels = Index::default();
        for (id, f) in vault.port_forwards() {
            let Some(name) = mine(&f.imported, program) else {
                continue;
            };
            let mut parts = name.rsplitn(3, '#');
            let (port, kind, host) = (parts.next(), parts.next(), parts.next());
            let (Some(port), Some(kind), Some(host)) = (port, kind, host) else {
                tunnels.add(bundle::names(program, name), id, false);
                continue;
            };
            let host = bundle::names(program, host);
            let of = |host: &str| format!("{host}#{kind}#{port}");
            let (own, local) = (of(host.own), host.local.map(of));
            let names = Names {
                own: &own,
                local: local.as_deref(),
            };
            tunnels.add(names, id, read_hosts.contains(host.own));
        }
        let mut known = HashSet::new();
        let mut known_ids = Index::default();
        let read_known = own(b.known_hosts.iter().map(|k| &k.id), program);
        for (id, k) in vault.known_hosts() {
            if k.usable_for_connections() {
                known.insert((k.hosts.clone(), k.key.clone()));
                index(&mut known_ids, &read_known, id, &k.imported);
            }
        }
        Self {
            program,
            groups,
            hosts,
            identities,
            snippets,
            tunnels,
            known,
            known_ids,
            incomplete,
            unplaced,
            top,
        }
    }

    fn group(&self, id: &str) -> Option<ItemId> {
        self.groups.get(bundle::names(self.program, id))
    }

    fn identity(&self, id: &str) -> Option<ItemId> {
        self.identities.get(bundle::names(self.program, id))
    }

    /// By its id, or by the one an earlier version gave it.
    fn host(&self, h: &bundle::Host) -> Option<ItemId> {
        let known = |id: &str| self.hosts.get(bundle::names(self.program, id));
        known(&h.id).or_else(|| known(h.former.as_deref()?))
    }

    /// The host in the vault that came incomplete, if `h` is it, whole.
    fn completes(&self, h: &bundle::Host) -> Option<ItemId> {
        let id = self.host(h)?;
        (h.unsupported.is_none() && self.fills(id, h.incomplete)).then_some(id)
    }

    /// Whether an item of the vault came incomplete and this read, which is
    /// `incomplete` itself or not, has what it lacks.
    fn fills(&self, id: ItemId, incomplete: bool) -> bool {
        !incomplete && self.incomplete.contains(&id)
    }

    /// Whether a tunnel of `h` came before. By what it was then: the user
    /// may have changed its port or moved it since.
    fn tunnel(&self, h: &bundle::Host, t: &bundle::Tunnel) -> bool {
        let known = |id: &str| {
            let host = bundle::names(self.program, id);
            let own = tunnel_id(host.own, t);
            let local = host.local.map(|h| tunnel_id(h, t));
            let names = Names {
                own: &own,
                local: local.as_deref(),
            };
            self.tunnels.get(names).is_some()
        };
        known(&h.id) || h.former.as_deref().is_some_and(known)
    }

    fn snippet(&self, id: &str) -> bool {
        let names = bundle::names(self.program, id);
        self.snippets.get(names).is_some()
    }

    fn known_host(&self, k: &bundle::KnownHost) -> bool {
        let names = bundle::names(self.program, &k.id);
        self.known.contains(&(k.hosts.clone(), k.key.clone()))
            || self.known_ids.get(names).is_some()
    }
}

/// A tunnel's `imported.id`: its host's, kind and port.
fn tunnel_id(host: &str, t: &bundle::Tunnel) -> String {
    format!("{host}#{:?}#{}", t.kind, t.listen_port)
}

pub fn preview(vault: &Vault, read: &Read) -> Preview {
    let b = &read.bundle;
    let have = Existing::new(vault, read);
    let by_id: HashMap<&str, &bundle::Host> = b.hosts.iter().map(|h| (h.id.as_str(), h)).collect();
    let users: HashMap<&str, &str> = b
        .identities
        .iter()
        .filter_map(|i| Some((i.id.as_str(), i.user.as_deref()?)))
        .collect();
    // The tunnels each host that can come would bring.
    let mut tunnels: HashMap<&str, usize> = HashMap::new();
    // Of what is warned about: the rest need not be looked at again.
    let warned: HashSet<&str> = b
        .warnings
        .iter()
        .filter_map(|w| w.item.as_deref())
        .collect();
    let mut warned_tunnels = HashSet::new();
    for t in &b.tunnels {
        if let Some(h) = by_id.get(t.host.as_str())
            && h.unsupported.is_none()
            && !have.tunnel(h, t)
        {
            *tunnels.entry(&h.id).or_default() += 1;
            if warned.contains(h.id.as_str()) {
                warned_tunnels.insert((h.id.as_str(), t.name(&h.label)));
            }
        }
    }
    // What is here already was warned about when it came. Not so a tunnel
    // left out: it may be newer than its host, which still lacks it.
    let can_come = Comes {
        hosts: b
            .hosts
            .iter()
            .filter(|h| warned.contains(h.id.as_str()))
            .filter(|h| have.host(h).is_none() || have.completes(h).is_some())
            .map(|h| h.id.as_str())
            .collect(),
        groups: b
            .groups
            .iter()
            .filter(|g| {
                have.group(&g.id)
                    .is_none_or(|id| have.fills(id, g.incomplete))
            })
            .map(|g| g.id.as_str())
            .collect(),
        tunnels: warned_tunnels,
    };
    let mut items = Vec::new();
    // Groups first, parents before children, then hosts.
    for g in ordered_groups(&b.groups) {
        items.push(PreviewItem {
            id: g.id.clone(),
            is_group: true,
            label: g.name.clone(),
            address: String::new(),
            parent: g.parent.clone(),
            existing: have.group(&g.id).is_some(),
            unsupported: None,
            jumps: Vec::new(),
            jump_ids: Vec::new(),
            tunnels: 0,
            tags: Vec::new(),
            incomplete: g.incomplete,
            completes: false,
        });
    }
    for h in &b.hosts {
        let user = h.settings.user.as_deref().or_else(|| {
            let identity = h.identity.as_deref()?;
            users.get(identity).copied()
        });
        items.push(PreviewItem {
            id: h.id.clone(),
            is_group: false,
            label: h.label.clone(),
            address: match user {
                Some(u) => format!("{u}@{}", h.address),
                None => h.address.clone(),
            },
            parent: h.group.clone(),
            existing: have.host(h).is_some(),
            unsupported: h.unsupported.clone(),
            jumps: h
                .jumps
                .iter()
                .map(|j| match j {
                    JumpRef::Host(id) => by_id.get(id.as_str()).map_or(id, |h| &h.label).clone(),
                    JumpRef::Address { host, .. } => host.clone(),
                })
                .collect(),
            jump_ids: h
                .jumps
                .iter()
                .filter_map(|j| match j {
                    JumpRef::Host(id) => Some(by_id.get(id.as_str())?.id.clone()),
                    JumpRef::Address { .. } => None,
                })
                .collect(),
            tunnels: tunnels.get(h.id.as_str()).copied().unwrap_or(0),
            tags: h.tags.clone(),
            incomplete: h.incomplete,
            completes: have.completes(h).is_some(),
        });
    }
    let known_hosts: Vec<_> = b
        .known_hosts
        .iter()
        .enumerate()
        .filter(|(_, k)| !have.known_host(k))
        .filter_map(|(i, k)| {
            let known = imported_known_host(k)?;
            let fingerprint = PublicKey::from_openssh(&known.key)
                .ok()?
                .fingerprint(HashAlg::Sha256)
                .to_string();
            Some(KnownHostPreview {
                id: i.to_string(),
                line: known.to_line(),
                fingerprint,
            })
        })
        .collect();
    Preview {
        program: read.program,
        group: have
            .top
            .and_then(|id| vault.group(id).ok())
            .map(|g| g.name.clone()),
        items,
        identities: b.identities.len(),
        new_identities: b
            .identities
            .iter()
            .filter(|i| have.identity(&i.id).is_none())
            .count(),
        new_tunnels: tunnels.values().sum(),
        new_snippets: b.snippets.iter().filter(|s| !have.snippet(&s.id)).count(),
        new_known_hosts: known_hosts.len(),
        known_hosts,
        keys: read.keys.clone(),
        warnings: b
            .warnings
            .iter()
            .filter(|w| can_come.concerns(w) || w.kind == WarningKind::BrokenTunnel)
            .cloned()
            .collect(),
        passwords: b.passwords,
        passphrases: b.passphrases,
    }
}

/// Parents before their children, otherwise in the program's order.
fn ordered_groups(groups: &[bundle::Group]) -> Vec<&bundle::Group> {
    let mut out: Vec<&bundle::Group> = Vec::new();
    let mut placed: HashSet<&str> = HashSet::new();
    let ids: HashSet<&str> = groups.iter().map(|g| g.id.as_str()).collect();
    while out.len() < groups.len() {
        let before = out.len();
        for g in groups {
            if placed.contains(g.id.as_str()) {
                continue;
            }
            let ready = match &g.parent {
                Some(p) => placed.contains(p.as_str()) || !ids.contains(p.as_str()),
                None => true,
            };
            if ready {
                placed.insert(&g.id);
                out.push(g);
            }
        }
        if out.len() == before {
            // A cycle: the rest as they come.
            out.extend(groups.iter().filter(|g| !placed.contains(g.id.as_str())));
            break;
        }
    }
    out
}

/// What the user picked in the preview.
#[derive(Clone, Debug, Default)]
pub struct Choice {
    /// Hosts to bring, by the program's id; the hosts they jump through
    /// come along.
    pub hosts: Vec<String>,
    /// The top-level group's name, if it is created now.
    pub group_name: String,
    /// Stored keys to write to `~/.ssh`, by id.
    pub save_keys: Vec<String>,
    /// Individually approved positions from the retained trust preview.
    pub known_hosts: Vec<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Report {
    pub group: Option<ItemId>,
    pub hosts: usize,
    /// Hosts that had come incomplete, and are not any more.
    pub completed: usize,
    pub groups: usize,
    pub identities: usize,
    pub tunnels: usize,
    pub snippets: usize,
    pub known_hosts: usize,
    /// Imported before, left as they were.
    pub skipped: usize,
    /// Keys written to `~/.ssh`, as `~/.ssh/…`.
    pub saved_keys: Vec<String>,
    /// Those of them that others can read: the volume of `~/.ssh` does not
    /// keep permissions, or Windows would not change them.
    pub exposed_keys: Vec<String>,
    /// Hosts, groups and identities left without the key they had, by
    /// label: it was not saved, or could not be. Not those that log in
    /// with what the user has chosen in their group.
    pub without_key: Vec<String>,
    pub warnings: Vec<Warning>,
}

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error(transparent)]
    Vault(#[from] vaelik_vault::Error),
    /// One of the items is not one the vault takes: nothing came in.
    #[error("«{item}»: {error}")]
    Item {
        item: String,
        error: vaelik_vault::Error,
    },
    #[error("saving a key to {path}: {error}")]
    Key { path: String, error: std::io::Error },
}

/// Why the vault would refuse `data` by itself, in its own words: it says
/// what is wrong with a batch, not in which item. [`Bundle::normalize`]
/// leaves none of these; this names one that got past it.
fn refusal(id: ItemId, data: &Data) -> Option<(&str, &'static str)> {
    let blank = |s: &str| s.trim().is_empty();
    let jumps_itself = |s: &Settings| matches!(&s.route, Some(Route::Jump(jumps)) if jumps.contains(&Jump::Host(id)));
    match data {
        Data::Host(h) if blank(&h.label) || blank(&h.address) => {
            Some((&h.label, "a host needs a label and an address"))
        }
        Data::Host(h) if jumps_itself(&h.settings) => {
            Some((&h.label, "a host cannot jump through itself"))
        }
        Data::Group(g) if blank(&g.name) => Some((&g.name, "a group needs a name")),
        Data::Identity(i) if blank(&i.label) => Some((&i.label, "an identity needs a name")),
        Data::Snippet(s) if blank(&s.label) || blank(&s.script) => {
            Some((&s.label, "a snippet needs a name and a command"))
        }
        Data::PortForward(f) if blank(&f.label) => Some((&f.label, "a tunnel needs a name")),
        Data::PortForward(f) if f.listen_port == 0 => {
            Some((&f.label, "a tunnel needs a port to listen on"))
        }
        Data::PortForward(f)
            if f.kind != ForwardKind::Dynamic
                && (f.dest_host.as_deref().is_none_or(blank)
                    || f.dest_port.is_none_or(|p| p == 0)) =>
        {
            Some((&f.label, "a tunnel needs a destination"))
        }
        _ => None,
    }
}

pub fn apply(
    vault: &mut Vault,
    local: &Local,
    read: &Read,
    choice: &Choice,
) -> Result<Report, Error> {
    let b = &read.bundle;
    let program = read.program;
    let have = Existing::new(vault, read);
    let imported = |id: &str| Some(Imported::new(program.id(), id));
    // The same, of what may not have been read whole.
    let imported_as = |id: &str, incomplete: bool, unplaced: bool| {
        let mut i = Imported::new(program.id(), id);
        i.set_incomplete(incomplete);
        i.set_unplaced(unplaced);
        Some(i)
    };
    let mut report = Report::default();

    // The hosts picked, and the new ones they jump through, all the way.
    // One that was here before stays as it is and drags nothing along: it
    // was picked for its new tunnels, and its groups or its jumps may be
    // gone because the user deleted them. Unless it came incomplete: then
    // it may not have said what they were.
    let by_id: HashMap<&str, &bundle::Host> = b.hosts.iter().map(|h| (h.id.as_str(), h)).collect();
    let is_new = |h: &bundle::Host| have.host(h).is_none();
    let mut chosen: BTreeSet<&str> = choice
        .hosts
        .iter()
        .filter_map(|id| by_id.get(id.as_str()).map(|h| h.id.as_str()))
        .collect();
    let mut queue: Vec<&str> = chosen.iter().copied().collect();
    let lacks_route = |h: &bundle::Host| {
        have.completes(h)
            .and_then(|id| vault.host(id).ok())
            .is_some_and(|was| was.settings.route.is_none())
    };
    while let Some(id) = queue.pop() {
        if !is_new(by_id[id]) && !lacks_route(by_id[id]) {
            continue;
        }
        for j in &by_id[id].jumps {
            if let JumpRef::Host(t) = j
                && let Some(h) = by_id.get(t.as_str())
                && is_new(h)
                && chosen.insert(h.id.as_str())
            {
                queue.push(h.id.as_str());
            }
        }
    }
    chosen.retain(|id| by_id[id].unsupported.is_none());
    let new_hosts: BTreeSet<&str> = chosen
        .iter()
        .copied()
        .filter(|id| is_new(by_id[id]))
        .collect();
    // Those to fill in, with what they are now.
    let mut completed: BTreeMap<&str, (ItemId, u64, &Host)> = BTreeMap::new();
    for id in chosen.iter().copied() {
        if let Some(old) = have.completes(by_id[id])
            && let Some(item) = vault.get(old)
            && let Data::Host(was) = &item.body.data
        {
            completed.insert(id, (old, item.rev, was));
        }
    }
    // The tunnels of all of them, once each.
    let new_tunnels: Vec<(&bundle::Host, &bundle::Tunnel)> = b
        .tunnels
        .iter()
        .filter_map(|t| {
            let h = *by_id.get(t.host.as_str())?;
            (chosen.contains(h.id.as_str()) && !have.tunnel(h, t)).then_some((h, t))
        })
        .collect();

    // Keys: the same in ~/.ssh, or saved there if asked. All written
    // aside before any gets its name, and those before anything uses them:
    // one that cannot have it is told in the report, and nothing points to
    // a file that is not that key. Gone again if the vault then fails.
    let mut keys = Keys {
        names: read
            .keys
            .iter()
            .map(|m| (m.id.as_str(), m.save_as.as_str()))
            .collect(),
        ..Keys::default()
    };
    let mut staged = Vec::new();
    for m in &read.keys {
        if let Some(found) = &m.found {
            keys.paths.insert(&m.id, found.clone());
        } else if choice.save_keys.contains(&m.id)
            && let Some(stored) = b.keys.iter().find(|k| k.id == m.id)
        {
            let key = stage_key(local, &m.save_as, stored)?;
            staged.push((m, key));
        }
    }
    let mut placed_keys = Vec::new();
    // Those tried now: where, and whether something else has that name.
    let mut tried: HashMap<&str, (&str, bool)> = HashMap::new();
    for (m, key) in staged {
        let taken = match key.place() {
            Ok(key) => {
                keys.paths.insert(&m.id, key.shown.clone());
                placed_keys.push(key);
                false
            }
            Err(Error::Key { error, .. }) => error.kind() == io::ErrorKind::AlreadyExists,
            Err(e) => return Err(e),
        };
        tried.insert(&m.id, (m.save_as.as_str(), taken));
    }

    let mut items: Vec<(ItemId, Data)> = Vec::new();
    let mut changes: Vec<(ItemId, u64, Data)> = Vec::new();
    // The top-level group, reused when an earlier import made it, and made
    // when there is a host to go in it.
    let top = have.top.unwrap_or_else(ItemId::new);
    if have.top.is_none() && !new_hosts.is_empty() {
        let name = choice.group_name.trim();
        items.push((
            top,
            Data::Group(Group {
                name: if name.is_empty() {
                    program.name().to_owned()
                } else {
                    name.to_owned()
                },
                imported: imported(TOP),
                ..Group::default()
            }),
        ));
        report.groups += 1;
    }
    report.group = (have.top.is_some() || !new_hosts.is_empty()).then_some(top);

    // The groups they are in, and those in turn: the ones to make, and the
    // ones to fill in. One that is here stays where the user has it, and
    // so does a host: only what came without knowing where it went, and is
    // still where that left it, is put in its place.
    let groups_of: HashMap<&str, &bundle::Group> =
        b.groups.iter().map(|g| (g.id.as_str(), g)).collect();
    let unplaced = |id: ItemId, parent: Option<ItemId>| {
        have.unplaced.contains(&id) && parent.is_some() && parent == have.top
    };
    let mut new_groups: BTreeSet<&str> = BTreeSet::new();
    let mut filled_groups: BTreeSet<&str> = BTreeSet::new();
    for id in new_hosts.iter().chain(completed.keys()) {
        let mut placing = completed
            .get(id)
            .is_none_or(|(old, _, h)| unplaced(*old, h.group));
        let mut next = by_id[id].group.as_deref();
        while let Some(g) = next.and_then(|g| groups_of.get(g)) {
            let seen = match have.group(&g.id) {
                Some(old) if have.fills(old, g.incomplete) => {
                    placing = vault.group(old).is_ok_and(|g| unplaced(old, g.parent));
                    !filled_groups.insert(&g.id)
                }
                None if placing => !new_groups.insert(&g.id),
                _ => true,
            };
            if seen {
                break;
            }
            next = g.parent.as_deref();
        }
    }
    let comes = Comes {
        tunnels: new_tunnels
            .iter()
            .map(|(h, t)| (h.id.as_str(), t.name(&h.label)))
            .collect(),
        hosts: new_hosts.iter().chain(completed.keys()).copied().collect(),
        groups: new_groups.union(&filled_groups).copied().collect(),
    };
    let said = b.warnings.iter().filter(|w| comes.concerns(w));
    report.warnings = said.cloned().collect();
    let mut logins = Logins {
        vault,
        now: HashMap::new(),
        groups: b
            .groups
            .iter()
            .filter_map(|g| Some((have.group(&g.id)?, g)))
            .collect(),
        identities: b
            .identities
            .iter()
            .filter_map(|i| Some((have.identity(&i.id)?, i)))
            .collect(),
    };
    let mut identity_ids: HashMap<&str, ItemId> = HashMap::new();
    // The identities they use: what is only filled in needs one that is not
    // here if it has none, and none was chosen for it.
    let identities_of: HashMap<&str, &bundle::Identity> =
        b.identities.iter().map(|i| (i.id.as_str(), i)).collect();
    let mut wanted: BTreeSet<&str> = BTreeSet::new();
    let mut want = |id: &Option<String>, takes_it: bool| {
        if let Some(i) = id.as_deref().and_then(|i| identities_of.get(i))
            && (have.identity(&i.id).is_some() || takes_it)
        {
            wanted.insert(&i.id);
        }
    };
    for id in &new_hosts {
        want(&by_id[id].identity, true);
    }
    for (id, (old, _, was)) in &completed {
        let takes_it = was.settings.identity.is_none()
            && (unplaced(*old, was.group) || !logins.chosen_over(was, was.group, &keys).any());
        want(&by_id[id].identity, takes_it);
    }
    for id in &new_groups {
        want(&groups_of[id].identity, true);
    }
    for id in &filled_groups {
        let takes_it = have.group(id).is_none_or(|old| {
            vault.group(old).is_ok_and(|was| {
                was.settings.identity.is_none()
                    && (unplaced(old, was.parent) || !logins.chosen(Some(old), &keys).any())
            })
        });
        want(&groups_of[id].identity, takes_it);
    }
    for i in b
        .identities
        .iter()
        .filter(|i| wanted.contains(i.id.as_str()))
    {
        let mut settings = Settings {
            user: i.user.clone(),
            ..Settings::default()
        };
        if let Some(old) = have.identity(&i.id) {
            identity_ids.insert(&i.id, old);
            if have.fills(old, i.incomplete)
                && let Some(item) = vault.get(old)
                && let Data::Identity(was) = &item.body.data
            {
                if lacks_keys(&was.settings) && !logins.covers(old, &keys) {
                    settings.identity_files = keys.files(&i.keys, &i.label);
                }
                let filled = Identity {
                    settings: fill(&was.settings, settings, Chosen::default()),
                    imported: whole(&was.imported),
                    ..was.clone()
                };
                changes.push((old, item.rev, Data::Identity(filled)));
            }
            continue;
        }
        let id = ItemId::new();
        identity_ids.insert(&i.id, id);
        settings.identity_files = keys.files(&i.keys, &i.label);
        items.push((
            id,
            Data::Identity(Identity {
                label: i.label.clone(),
                settings,
                imported: imported_as(&i.id, i.incomplete, false),
                ..Identity::default()
            }),
        ));
        report.identities += 1;
    }
    let use_identity = |id: &Option<String>| {
        id.as_deref()
            .and_then(|i| identity_ids.get(i))
            .map(|i| UseIdentity::Id(*i))
    };

    // Groups, parents first, inside the top group.
    let mut group_ids: HashMap<&str, ItemId> = HashMap::new();
    for g in ordered_groups(&b.groups) {
        let old = have.group(&g.id);
        if let Some(old) = old {
            group_ids.insert(&g.id, old);
        }
        let filled = filled_groups.contains(g.id.as_str());
        if !filled && !new_groups.contains(g.id.as_str()) {
            continue;
        }
        let parent = g
            .parent
            .as_deref()
            .and_then(|p| group_ids.get(p).copied())
            .unwrap_or(top);
        let mut settings = g.settings.clone();
        settings.identity = use_identity(&g.identity);
        if let Some(old) = old {
            if let Some(item) = vault.get(old)
                && let Data::Group(was) = &item.body.data
            {
                // Unless the user has put that one inside this one.
                let inside = logins
                    .outwards(Some(parent))
                    .iter()
                    .any(|(id, _)| *id == old);
                let parent = if unplaced(old, was.parent) && !inside {
                    Some(parent)
                } else {
                    was.parent
                };
                let mut filled = Group {
                    parent,
                    imported: whole(&was.imported),
                    ..was.clone()
                };
                logins.now.insert(old, filled.clone());
                let chosen = logins.chosen(Some(old), &keys);
                if lacks_keys(&was.settings) && !chosen.any() {
                    settings.identity_files = keys.files(&g.keys, &g.name);
                }
                filled.settings = fill(&was.settings, settings, chosen);
                logins.now.insert(old, filled.clone());
                changes.push((old, item.rev, Data::Group(filled)));
            }
            continue;
        }
        settings.identity_files = if logins.chosen(Some(parent), &keys).any() {
            keys.of(&g.keys)
        } else {
            keys.files(&g.keys, &g.name)
        };
        let id = ItemId::new();
        group_ids.insert(&g.id, id);
        let new = Group {
            name: g.name.clone(),
            parent: Some(parent),
            settings,
            imported: imported_as(&g.id, g.incomplete, g.unplaced),
            ..Group::default()
        };
        logins.groups.insert(id, g);
        logins.now.insert(id, new.clone());
        items.push((id, Data::Group(new)));
        report.groups += 1;
    }

    // Hosts: new ids first, so jumps can point at any of them.
    let mut host_ids: HashMap<&str, ItemId> = HashMap::new();
    for h in &b.hosts {
        if let Some(old) = have.host(h) {
            host_ids.insert(&h.id, old);
        } else if chosen.contains(h.id.as_str()) {
            host_ids.insert(&h.id, ItemId::new());
        }
    }
    for h in b.hosts.iter().filter(|h| chosen.contains(h.id.as_str())) {
        let old = completed.get(h.id.as_str());
        if old.is_none() && have.host(h).is_some() {
            report.skipped += 1;
            continue;
        }
        let mut group = h
            .group
            .as_deref()
            .and_then(|g| group_ids.get(g).copied())
            .or(Some(top));
        let mut settings = h.settings.clone();
        let chosen = match old {
            Some((old, _, was)) => {
                if !unplaced(*old, was.group) {
                    group = was.group;
                }
                let chosen = logins.chosen_over(was, group, &keys);
                if lacks_keys(&was.settings) && !chosen.any() {
                    settings.identity_files = keys.files(&h.keys, &h.label);
                }
                chosen
            }
            // As the program has it, whatever its group says.
            None => {
                let chosen = logins.chosen(group, &keys);
                settings.identity_files = if chosen.any() {
                    keys.of(&h.keys)
                } else {
                    keys.files(&h.keys, &h.label)
                };
                chosen
            }
        };
        settings.identity = use_identity(&h.identity);
        if !h.jumps.is_empty() && !matches!(settings.route, Some(Route::Command(_))) {
            settings.route = Some(Route::Jump(
                h.jumps
                    .iter()
                    .map(|j| match j {
                        JumpRef::Host(t) => match host_ids.get(t.as_str()) {
                            Some(id) => Jump::Host(*id),
                            None => Jump::Address {
                                host: by_id
                                    .get(t.as_str())
                                    .map_or(t.clone(), |x| x.address.clone()),
                                user: None,
                                port: None,
                                extra: Default::default(),
                            },
                        },
                        JumpRef::Address { host, user, port } => Jump::Address {
                            host: host.clone(),
                            user: user.clone(),
                            port: *port,
                            extra: Default::default(),
                        },
                    })
                    .collect(),
            ));
        }
        if let Some((old, rev, was)) = old {
            let filled = Host {
                group,
                tags: if was.tags.is_empty() {
                    h.tags.clone()
                } else {
                    was.tags.clone()
                },
                settings: fill(&was.settings, settings, chosen),
                notes: was.notes.clone().or_else(|| h.notes.clone()),
                imported: whole(&was.imported),
                ..(*was).clone()
            };
            changes.push((*old, *rev, Data::Host(filled)));
            report.completed += 1;
            continue;
        }
        items.push((
            host_ids[h.id.as_str()],
            Data::Host(Host {
                label: h.label.clone(),
                address: h.address.clone(),
                group,
                tags: h.tags.clone(),
                settings,
                notes: h.notes.clone(),
                imported: imported_as(&h.id, h.incomplete, h.unplaced),
                ..Default::default()
            }),
        ));
        report.hosts += 1;
    }

    // What was here already and uses a key tried now: one that came
    // without it has it from here on, unless the user has given it another
    // login since, there or in a group it is in. Groups go from the outside
    // in and before the hosts, which may get it from them.
    let identities = b
        .identities
        .iter()
        .filter_map(|i| Some((have.identity(&i.id)?, &i.keys, &i.label)));
    let groups = ordered_groups(&b.groups)
        .into_iter()
        .filter_map(|g| Some((have.group(&g.id)?, &g.keys, &g.name)));
    let hosts = b
        .hosts
        .iter()
        .filter_map(|h| Some((have.host(h)?, &h.keys, &h.label)));
    for (old, uses, label) in identities.chain(groups).chain(hosts) {
        let uses_tried: Vec<_> = uses
            .iter()
            .filter_map(|k| match k {
                KeyRef::Stored(id) => Some((id, *tried.get(id.as_str())?)),
                KeyRef::Path(_) => None,
            })
            .collect();
        if uses_tried.is_empty() {
            continue;
        }
        // As it is to be, if something else of it changes now.
        let queued = changes.iter().position(|(id, _, _)| *id == old);
        let now = match queued {
            Some(n) => Some((changes[n].1, changes[n].2.clone())),
            None => vault.get(old).map(|i| (i.rev, i.body.data.clone())),
        };
        let Some((rev, mut data)) = now else {
            continue;
        };
        let (group, covers) = match &data {
            Data::Host(h) => (h.group, false),
            Data::Group(g) => (g.parent, false),
            _ => (None, logins.covers(old, &keys)),
        };
        let chosen = logins.chosen(group, &keys).any();
        let Some(settings) = settings_of(&mut data) else {
            continue;
        };
        let before = settings.identity_files.clone();
        if lacks_keys(settings) {
            let has_it = keys.of(uses).is_some_and(|f| logins.gives(group, &f));
            if chosen || covers || has_it {
                continue;
            }
            settings.identity_files = keys.files(uses, label);
        } else if let Some(paths) = &mut settings.identity_files {
            let mut lost = Vec::new();
            for (id, (path, taken)) in uses_tried {
                if taken && paths.iter().any(|p| p == path) {
                    paths.retain(|p| p != path);
                    lost.push(id);
                }
            }
            if paths.is_empty() {
                settings.identity_files = None;
            }
            if !chosen || settings.identity_files.is_some() {
                for id in lost {
                    keys.used(id, label);
                }
            }
        }
        if settings.identity_files == before {
            continue;
        }
        if let Data::Group(g) = &data {
            logins.now.insert(old, g.clone());
        }
        match queued {
            Some(n) => changes[n].2 = data,
            None => changes.push((old, rev, data)),
        }
    }

    // Tunnels of the hosts brought now or before.
    for (h, t) in new_tunnels {
        let key = tunnel_id(&h.id, t);
        let mut t = t.clone();
        for warning in t.hold_back(&h.label) {
            if !report.warnings.contains(&warning) {
                report.warnings.push(warning);
            }
        }
        let label = if t.label.trim().is_empty() {
            format!("{:?} {}", t.kind, t.listen_port)
        } else {
            t.label.clone()
        };
        items.push((
            ItemId::new(),
            Data::PortForward(PortForward {
                label,
                host: host_ids[h.id.as_str()],
                kind: t.kind,
                listen_port: t.listen_port,
                listen_address: t.listen_address.clone(),
                dest_host: t.dest_host.clone(),
                dest_port: t.dest_port,
                autostart: t.autostart,
                source: None,
                imported: imported(&key),
                extra: Default::default(),
            }),
        ));
        report.tunnels += 1;
    }

    for s in b.snippets.iter().filter(|s| !have.snippet(&s.id)) {
        items.push((
            ItemId::new(),
            Data::Snippet(Snippet {
                label: s.label.clone(),
                script: s.script.clone(),
                imported: imported(&s.id),
                ..Snippet::default()
            }),
        ));
        report.snippets += 1;
    }
    for (i, k) in b.known_hosts.iter().enumerate() {
        if !choice.known_hosts.contains(&i.to_string()) || have.known_host(k) {
            continue;
        }
        let Some(mut known) = imported_known_host(k) else {
            continue;
        };
        known.imported = imported(&k.id);
        known.approve_import();
        items.push((ItemId::new(), Data::KnownHost(known)));
        report.known_hosts += 1;
    }
    let refused = items
        .iter()
        .map(|(id, d)| (id, d))
        .chain(changes.iter().map(|(id, _, d)| (id, d)))
        .find_map(|(id, d)| refusal(*id, d));
    if let Some((item, why)) = refused {
        return Err(Error::Item {
            item: item.to_owned(),
            error: vaelik_vault::Error::Invalid(why),
        });
    }
    if !items.is_empty() || !changes.is_empty() {
        vault.create_and_update(items, changes)?;
    }
    for key in placed_keys {
        let path = key.shown.clone();
        if !key.private {
            report.exposed_keys.push(path.clone());
        }
        report.saved_keys.push(path);
        key.keep();
    }
    report.without_key = keys.without();
    Ok(report)
}

/// The keys the program had, by its id for them.
#[derive(Default)]
struct Keys<'a> {
    /// Where the ones in `~/.ssh` are.
    paths: HashMap<&'a str, String>,
    /// Where one that is not there would be saved, and was if it has been
    /// deleted since.
    names: HashMap<&'a str, &'a str>,
    /// Who uses each, by label.
    users: HashMap<String, Vec<String>>,
}

impl Keys<'_> {
    fn used(&mut self, id: &str, label: &str) {
        let users = self.users.entry(id.to_owned()).or_default();
        users.push(label.to_owned());
    }

    /// The files of `keys`.
    fn of(&self, keys: &[KeyRef]) -> Option<Vec<String>> {
        let files: Vec<String> = keys
            .iter()
            .filter_map(|k| match k {
                KeyRef::Path(p) => Some(p.clone()),
                KeyRef::Stored(id) => self.paths.get(id.as_str()).cloned(),
            })
            .collect();
        (!files.is_empty()).then_some(files)
    }

    /// The files of `keys` for `label`, which is told of if one is missing.
    fn files(&mut self, keys: &[KeyRef], label: &str) -> Option<Vec<String>> {
        for k in keys {
            if let KeyRef::Stored(id) = k {
                self.used(id, label);
            }
        }
        self.of(keys)
    }

    /// Whether `files` are what an import leaves for `keys`, and not some
    /// the user has chosen.
    fn are(&self, files: &[String], keys: &[KeyRef]) -> bool {
        let is = |file: &String, key: &KeyRef| match key {
            KeyRef::Path(p) => p == file,
            KeyRef::Stored(id) => {
                self.paths.get(id.as_str()) == Some(file)
                    || self.names.get(id.as_str()) == Some(&file.as_str())
            }
        };
        !files.is_empty() && files.iter().all(|f| keys.iter().any(|k| is(f, k)))
    }

    /// Who is left without one.
    fn without(self) -> Vec<String> {
        let gone = self
            .users
            .into_iter()
            .filter(|(id, _)| !self.paths.contains_key(id.as_str()));
        let labels: BTreeSet<String> = gone.flat_map(|(_, labels)| labels).collect();
        labels.into_iter().collect()
    }
}

/// What the groups say of how to log in to what is in them, as they are to
/// be. In the program, a host's own key goes over what its group had
/// there, and so it does here; what the user has chosen since for the
/// whole group is another matter, and an import leaves it in use.
struct Logins<'a> {
    vault: &'a Vault,
    /// The groups that come or change now.
    now: HashMap<ItemId, Group>,
    /// What the program has for each.
    groups: HashMap<ItemId, &'a bundle::Group>,
    identities: HashMap<ItemId, &'a bundle::Identity>,
}

/// What the user has chosen, in the groups something is in, to log in to it.
#[derive(Clone, Copy, Default)]
struct Chosen {
    identity: bool,
    files: bool,
}

impl Chosen {
    fn any(self) -> bool {
        self.identity || self.files
    }
}

impl Logins<'_> {
    /// `group` and those it is in, from the inside out.
    fn outwards(&self, group: Option<ItemId>) -> Vec<(ItemId, &Group)> {
        let mut chain: Vec<(ItemId, &Group)> = Vec::new();
        let mut next = group;
        while let Some(id) = next
            && !chain.iter().any(|(seen, _)| *seen == id)
            && let Some(g) = self.now.get(&id).or_else(|| self.vault.group(id).ok())
        {
            chain.push((id, g));
            next = g.parent;
        }
        chain
    }

    /// What is chosen for what is in `group`, there or further out: as the
    /// vault resolves it, the nearest identity, whose key files go over
    /// those of the groups.
    fn chosen(&self, group: Option<ItemId>, keys: &Keys) -> Chosen {
        let chain = self.outwards(group);
        let identity = chain
            .iter()
            .find_map(|(g, was)| Some((*g, was.settings.identity?)));
        if let Some((group, UseIdentity::Id(id))) = identity {
            let theirs = self.groups.get(&group).and_then(|g| g.identity.as_deref());
            let read = self
                .identities
                .get(&id)
                .filter(|i| theirs == Some(i.id.as_str()));
            match (self.vault.identity(id), read) {
                (Ok(i), Some(read)) => {
                    if let Some(files) = &i.settings.identity_files {
                        return Chosen {
                            identity: false,
                            files: !keys.are(files, &read.keys),
                        };
                    }
                }
                // One that comes now, or that was deleted, which is none.
                (Err(vaelik_vault::Error::NotFound(_)), _) => {}
                _ => {
                    return Chosen {
                        identity: true,
                        files: false,
                    };
                }
            }
        }
        Chosen {
            identity: false,
            files: self.files_chosen(&chain, keys),
        }
    }

    /// The same for a host that is here, going into `group`: its own key
    /// files, if it has some, already go over the group's.
    fn chosen_over(&self, was: &Host, group: Option<ItemId>, keys: &Keys) -> Chosen {
        let mut chosen = self.chosen(group, keys);
        chosen.files &= was.settings.identity_files.is_none();
        chosen
    }

    /// Whether the key files these groups give are the user's.
    fn files_chosen(&self, chain: &[(ItemId, &Group)], keys: &Keys) -> bool {
        chain
            .iter()
            .find_map(|(id, g)| Some((id, g.settings.identity_files.as_ref()?)))
            .is_some_and(|(id, files)| {
                !self
                    .groups
                    .get(id)
                    .is_some_and(|g| keys.are(files, &g.keys))
            })
    }

    /// Whether a key for `identity` would go over files the user chose in a
    /// group: some host that logs in with it gets them from there.
    fn covers(&self, identity: ItemId, keys: &Keys) -> bool {
        self.vault.hosts().iter().any(|(_, h)| {
            if h.settings.identity_files.is_some() {
                return false;
            }
            let chain = self.outwards(h.group);
            let uses = h
                .settings
                .identity
                .or_else(|| chain.iter().find_map(|(_, g)| g.settings.identity));
            uses == Some(UseIdentity::Id(identity)) && self.files_chosen(&chain, keys)
        })
    }

    /// Whether what is in `group` logs in with just `files` already.
    fn gives(&self, group: Option<ItemId>, files: &[String]) -> bool {
        let chain = self.outwards(group);
        let identity = chain.iter().find_map(|(_, g)| g.settings.identity);
        let theirs = chain
            .iter()
            .find_map(|(_, g)| g.settings.identity_files.as_deref());
        matches!(identity, None | Some(UseIdentity::None)) && theirs == Some(files)
    }
}

/// The settings of an item that has them.
fn settings_of(data: &mut Data) -> Option<&mut Settings> {
    match data {
        Data::Host(h) => Some(&mut h.settings),
        Data::Group(g) => Some(&mut g.settings),
        Data::Identity(i) => Some(&mut i.settings),
        _ => None,
    }
}

/// What a whole read says, under what there is: it fills in what is
/// missing, and whatever the user has set since stays, in the groups it is
/// in too.
fn fill(was: &Settings, mut read: Settings, chosen: Chosen) -> Settings {
    // Who has chosen an identity has chosen its user and its keys, which a
    // host's own would go over; and no proxy goes with a command.
    let identity = was.identity.is_some() || chosen.identity;
    if identity {
        read.user = None;
    }
    if identity || chosen.files {
        read.identity = None;
        read.identity_files = None;
    }
    if matches!(was.route, Some(Route::Command(_))) {
        read.proxy = None;
    }
    read.overlay(was, |_| {});
    read.extra = was.extra.clone();
    read
}

/// Whether [`fill`] would take the keys that were read, if no others are
/// chosen in its groups.
fn lacks_keys(was: &Settings) -> bool {
    was.identity.is_none() && was.identity_files.is_none()
}

/// The same item, no longer incomplete.
fn whole(was: &Option<Imported>) -> Option<Imported> {
    let mut i = was.clone()?;
    i.set_incomplete(false);
    i.set_unplaced(false);
    Some(i)
}

/// What an import brings now, or could bring, by the program's ids.
struct Comes<'a> {
    hosts: BTreeSet<&'a str>,
    groups: BTreeSet<&'a str>,
    /// Each with its host, by the name warnings give it.
    tunnels: HashSet<(&'a str, String)>,
}

impl Comes<'_> {
    /// Whether a warning is worth saying: about the whole file, or about
    /// something that comes now.
    fn concerns(&self, w: &Warning) -> bool {
        let Some(id) = w.item.as_deref() else {
            return true;
        };
        if self.hosts.contains(id) || self.groups.contains(id) {
            return true;
        }
        // A new tunnel of a host already here.
        matches!(
            w.kind,
            WarningKind::OpenTunnel(_) | WarningKind::TunnelAutostart
        ) && w
            .subject
            .as_ref()
            .is_some_and(|name| self.tunnels.contains(&(id, name.clone())))
    }
}

/// Shared by preview and apply, so approval binds to the exact line used.
fn imported_known_host(k: &bundle::KnownHost) -> Option<KnownHost> {
    let mut public = PublicKey::from_openssh(k.key.trim()).ok()?;
    public.set_comment("");
    let known = KnownHost {
        hosts: k.hosts.trim().to_owned(),
        key: public.to_openssh().ok()?,
        marker: k.marker,
        comment: k
            .comment
            .as_deref()
            .map(|c| {
                c.split(char::is_control)
                    .collect::<Vec<_>>()
                    .join(" ")
                    .trim()
                    .to_owned()
            })
            .filter(|c| !c.is_empty()),
        ..KnownHost::default()
    };
    known.is_well_formed().then_some(known)
}

/// A stored key written to `~/.ssh` as the other program kept it,
/// readable only by the user, with its `.pub` when it can be read. Until
/// [`place`](Self::place)d it is under a hidden temporary name, synced to
/// disk; dropped before that, it is deleted.
struct StagedKey {
    shown: String,
    /// The key, then its `.pub`.
    files: Vec<Aside>,
}

/// A key with its name in `~/.ssh`. Dropped before it is
/// [`keep`](Self::keep)t, it is deleted.
struct PlacedKey {
    shown: String,
    /// Only the user can read it.
    private: bool,
    /// The key, then its `.pub`.
    files: Vec<PathBuf>,
}

/// A file written under a name of its own, and the one it is to have.
struct Aside {
    tmp: PathBuf,
    path: PathBuf,
    who: For,
    /// It is as private as `who` asks.
    private: bool,
}

fn stage_key(local: &Local, shown: &str, key: &bundle::StoredKey) -> Result<StagedKey, Error> {
    let path = match shown.strip_prefix("~/") {
        Some(rest) => local.home.join(rest),
        None => PathBuf::from(shown),
    };
    let fail = |error| Error::Key {
        path: shown.to_owned(),
        error,
    };
    if let Some(dir) = path.parent() {
        private_file::create_dir(dir).map_err(fail)?;
    }
    let mut staged = StagedKey {
        shown: shown.to_owned(),
        files: Vec::new(),
    };
    let mut text = Zeroizing::new(key.private_key.replace("\r\n", "\n"));
    if !text.ends_with('\n') {
        text.push('\n');
    }
    let file = Aside::write(path.clone(), text.as_bytes(), For::Me).map_err(fail)?;
    staged.files.push(file);
    if let Some(public) = public_key(
        &key.private_key,
        key.passphrase.as_ref().map(|p| p.as_str()),
    ) && let Ok(line) = crate::keychain::public_key_line(&public)
    {
        let mut pub_path = path.into_os_string();
        pub_path.push(".pub");
        let pub_path = PathBuf::from(pub_path);
        // A missing `.pub` only means the type is shown later as unknown.
        let line = format!("{line}\n");
        if let Ok(file) = Aside::write(pub_path, line.as_bytes(), For::Anyone) {
            staged.files.push(file);
        }
    }
    Ok(staged)
}

impl StagedKey {
    /// Gives the files their names, never replacing one.
    fn place(mut self) -> Result<PlacedKey, Error> {
        let mut placed = PlacedKey {
            shown: self.shown.clone(),
            private: true,
            files: Vec::new(),
        };
        for (i, file) in self.files.iter().enumerate() {
            match file.put(|tmp, path| fs::hard_link(tmp, path)) {
                Ok(as_asked) => {
                    if i == 0 {
                        placed.private = as_asked;
                    }
                    placed.files.push(file.path.clone());
                }
                Err(error) if i == 0 => {
                    return Err(Error::Key {
                        path: std::mem::take(&mut self.shown),
                        error,
                    });
                }
                // Only the key itself counts; its `.pub` is a nicety.
                Err(_) => break,
            }
        }
        // The names they have now last, and so does the end of the others.
        self.clear();
        placed.sync();
        Ok(placed)
    }

    fn clear(&mut self) {
        for file in self.files.drain(..) {
            let _ = fs::remove_file(&file.tmp);
        }
    }
}

impl Drop for StagedKey {
    fn drop(&mut self) {
        self.clear();
    }
}

impl PlacedKey {
    fn keep(mut self) {
        self.files.clear();
    }

    /// Makes their names, or their end, last through a power cut.
    fn sync(&self) {
        if let Some(dir) = self.files.first().and_then(|f| f.parent()) {
            private_file::sync_dir(dir);
        }
    }
}

impl Drop for PlacedKey {
    fn drop(&mut self) {
        for file in &self.files {
            let _ = fs::remove_file(file);
        }
        self.sync();
    }
}

impl Aside {
    /// Writes `bytes` next to `path`, under a hidden name.
    fn write(path: PathBuf, bytes: &[u8], who: For) -> io::Result<Self> {
        let name = path.file_name().unwrap_or_default().to_string_lossy();
        let tmp = path.with_file_name(format!(".{name}.vaelik-{}", std::process::id()));
        let private = private_file::create(&tmp, bytes, who)?;
        Ok(Self {
            tmp,
            path,
            who,
            private,
        })
    }

    /// Gives it its name, if nothing has it: with `link`, or with a copy
    /// where there are no hard links (FAT, some network volumes), which
    /// each system says in its own way. Whether it is as private as asked.
    /// The hidden one goes with its [`StagedKey`].
    fn put(&self, link: impl Fn(&Path, &Path) -> io::Result<()>) -> io::Result<bool> {
        match link(&self.tmp, &self.path) {
            Ok(()) => Ok(self.private),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => Err(e),
            Err(_) => {
                let bytes = Zeroizing::new(fs::read(&self.tmp)?);
                private_file::create(&self.path, &bytes, self.who)
            }
        }
    }
}

impl App {
    /// Other programs' data on this computer, ready to import.
    pub fn installed_programs(&self) -> Vec<vaelik_import::detect::Found> {
        vaelik_import::detect::installed(&self.local.home)
    }

    /// Reads another program's file or folder, recognizing whose it is;
    /// Termius's data, as `termius` says.
    pub fn read_program(
        &self,
        path: &Path,
        termius: vaelik_import::detect::TermiusKey,
    ) -> Result<Read, vaelik_import::detect::Error> {
        let (program, bundle) = vaelik_import::detect::read(path, termius)?;
        Ok(read(program, bundle, &self.local))
    }

    pub fn preview_program(&self, read: &Read) -> Preview {
        preview(&self.vault(), read)
    }

    pub fn import_program(&self, read: &Read, choice: &Choice) -> Result<Report, Error> {
        apply(&mut self.vault(), &self.local, read, choice)
    }
}

#[cfg(test)]
mod tests {
    use std::io::Write as _;

    use super::*;
    use vaelik_import::bundle::{StoredKey, Tunnel};
    use vaelik_import::detect::{self, TermiusKey};
    use vaelik_ssh::russh::keys::ssh_key::private::Ed25519Keypair;
    use vaelik_ssh::russh::keys::ssh_key::{LineEnding, PrivateKey};
    use vaelik_vault::proto::ForwardKind;

    fn local(dir: &Path) -> Local {
        Local {
            home: dir.to_owned(),
            user: "ana".into(),
            ssh_dir: dir.join(".ssh"),
            system_ssh_dir: dir.join("etc-ssh"),
            agent: None,
        }
    }

    /// What is in a folder, hidden files too.
    fn names(dir: &Path) -> Vec<String> {
        let mut n: Vec<_> = fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        n.sort();
        n
    }

    /// A real key, made from a fixed seed: no private key in the sources.
    fn key(seed: u8) -> PrivateKey {
        PrivateKey::from(Ed25519Keypair::from_seed(&[seed; 32]))
    }

    fn bundle() -> Bundle {
        let k = |id: &str| KeyRef::Stored(id.into());
        Bundle {
            groups: vec![
                bundle::Group {
                    id: "g1".into(),
                    name: "Producción".into(),
                    identity: Some("i1".into()),
                    ..Default::default()
                },
                bundle::Group {
                    id: "g2".into(),
                    name: "Web".into(),
                    parent: Some("g1".into()),
                    ..Default::default()
                },
            ],
            hosts: vec![
                bundle::Host {
                    id: "h1".into(),
                    label: "bastion".into(),
                    address: "bastion.example.com".into(),
                    keys: vec![k("k2")],
                    ..Default::default()
                },
                bundle::Host {
                    id: "h2".into(),
                    label: "web-1".into(),
                    address: "web-1.example.com".into(),
                    group: Some("g2".into()),
                    jumps: vec![JumpRef::Host("h1".into())],
                    ..Default::default()
                },
                bundle::Host {
                    id: "h3".into(),
                    label: "switch".into(),
                    address: "10.0.9.2".into(),
                    unsupported: Some("telnet".into()),
                    ..Default::default()
                },
            ],
            identities: vec![bundle::Identity {
                id: "i1".into(),
                label: "deploy".into(),
                user: Some("deploy".into()),
                keys: vec![k("k1")],
                ..Default::default()
            }],
            keys: vec![
                StoredKey {
                    id: "k1".into(),
                    label: "deploy".into(),
                    private_key: key(1)
                        .to_openssh(LineEnding::LF)
                        .unwrap()
                        .to_string()
                        .into(),
                    passphrase: None,
                },
                StoredKey {
                    id: "k2".into(),
                    label: "ci runner".into(),
                    private_key: key(2)
                        .to_openssh(LineEnding::LF)
                        .unwrap()
                        .to_string()
                        .into(),
                    passphrase: None,
                },
            ],
            tunnels: vec![Tunnel {
                host: "h2".into(),
                label: "Postgres".into(),
                kind: ForwardKind::Local,
                listen_address: None,
                listen_port: 5433,
                dest_host: Some("10.0.4.21".into()),
                dest_port: Some(5432),
                autostart: false,
            }],
            snippets: vec![bundle::Snippet {
                id: "s1".into(),
                label: "Reiniciar".into(),
                script: "sudo systemctl restart nginx".into(),
            }],
            known_hosts: vec![bundle::KnownHost {
                id: "kh1".into(),
                hosts: "bastion.example.com".into(),
                key: key(3).public_key().to_openssh().unwrap(),
                marker: None,
                comment: None,
            }],
            ..Default::default()
        }
    }

    #[test]
    fn keys_found_in_ssh_saved_on_request_and_a_second_import() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        fs::create_dir(&local.ssh_dir).unwrap();
        // The deploy key is already in ~/.ssh, under another name.
        fs::write(
            local.ssh_dir.join("id_deploy.pub"),
            key(1).public_key().to_openssh().unwrap(),
        )
        .unwrap();
        fs::write(local.ssh_dir.join("id_deploy"), "private").unwrap();
        let read = read(Program::Termius, bundle(), &local);
        assert_eq!(read.keys[0].found.as_deref(), Some("~/.ssh/id_deploy"));
        assert_eq!(read.keys[0].algorithm.as_deref(), Some("Ed25519"));
        assert_eq!(read.keys[1].found, None);
        assert_eq!(read.keys[1].save_as, "~/.ssh/termius-ci-runner");
        assert_eq!(read.keys[1].used_by, 1);

        let mut vault = Vault::open_in_memory().unwrap();
        let p = preview(&vault, &read);
        let labels: Vec<(&str, bool)> = p
            .items
            .iter()
            .map(|i| (i.label.as_str(), i.is_group))
            .collect();
        assert_eq!(
            labels,
            [
                ("Producción", true),
                ("Web", true),
                ("bastion", false),
                ("web-1", false),
                ("switch", false)
            ]
        );
        assert_eq!(p.items[3].jumps, ["bastion"]);
        assert_eq!(
            (p.new_tunnels, p.new_snippets, p.new_known_hosts),
            (1, 1, 1)
        );

        // Only web-1 picked: bastion comes along, its key saved.
        let choice = Choice {
            hosts: vec!["h2".into(), "h3".into()],
            group_name: "Termius".into(),
            save_keys: vec!["k2".into()],
            known_hosts: vec!["0".into()],
        };
        let r = apply(&mut vault, &local, &read, &choice).unwrap();
        assert_eq!((r.hosts, r.groups, r.identities), (2, 3, 1));
        assert_eq!((r.tunnels, r.snippets, r.known_hosts), (1, 1, 1));
        assert_eq!(r.saved_keys, ["~/.ssh/termius-ci-runner"]);
        assert!(r.exposed_keys.is_empty());
        assert!(r.without_key.is_empty());
        let saved = local.ssh_dir.join("termius-ci-runner");
        assert!(
            fs::read_to_string(&saved)
                .unwrap()
                .starts_with("-----BEGIN OPENSSH PRIVATE KEY-----")
        );
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(
                fs::metadata(&saved).unwrap().permissions().mode() & 0o777,
                0o600
            );
        }
        assert!(local.ssh_dir.join("termius-ci-runner.pub").is_file());

        let hosts = vault.hosts();
        let web = hosts.iter().find(|(_, h)| h.label == "web-1").unwrap().1;
        let bastion = hosts.iter().find(|(_, h)| h.label == "bastion").unwrap();
        assert_eq!(
            web.settings.route,
            Some(Route::Jump(vec![Jump::Host(bastion.0)]))
        );
        assert_eq!(
            bastion.1.settings.identity_files,
            Some(vec!["~/.ssh/termius-ci-runner".to_owned()])
        );
        let web_group = vault.group(web.group.unwrap()).unwrap();
        assert_eq!(web_group.name, "Web");
        let prod = vault.group(web_group.parent.unwrap()).unwrap();
        assert!(matches!(prod.settings.identity, Some(UseIdentity::Id(_))));
        let (_, deploy) = vault.identities()[0];
        assert_eq!(
            deploy.settings.identity_files,
            Some(vec!["~/.ssh/id_deploy".to_owned()])
        );
        assert!(hosts.iter().all(|(_, h)| h.label != "switch"));

        // Again: nothing new, nothing doubled, and the key not saved twice.
        let read = super::read(Program::Termius, bundle(), &local);
        assert_eq!(
            read.keys[1].found.as_deref(),
            Some("~/.ssh/termius-ci-runner")
        );
        let p = preview(&vault, &read);
        assert!(
            p.items
                .iter()
                .filter(|i| i.label != "switch")
                .all(|i| i.existing)
        );
        let r = apply(
            &mut vault,
            &local,
            &read,
            &Choice {
                hosts: vec!["h1".into(), "h2".into()],
                ..choice
            },
        )
        .unwrap();
        assert_eq!((r.hosts, r.groups, r.skipped), (0, 0, 2));
        assert_eq!((r.tunnels, r.snippets, r.known_hosts), (0, 0, 0));
        assert_eq!(vault.hosts().len(), 2);
    }

    /// CO-1: old imported authorities must not silently remain global trust.
    #[test]
    fn legacy_imported_authorities_are_held_for_review() {
        let mut vault = Vault::open_in_memory().unwrap();
        vault
            .create(Data::KnownHost(KnownHost {
                hosts: "*".into(),
                key: key(3).public_key().to_openssh().unwrap(),
                marker: Some(vaelik_vault::proto::Marker::CertAuthority),
                imported: Some(Imported {
                    from: "termius".into(),
                    id: "ca".into(),
                    extra: Default::default(),
                }),
                ..KnownHost::default()
            }))
            .unwrap();
        assert!(vault.known_hosts_text().is_empty());
    }

    #[test]
    fn imported_trust_requires_individual_approval_not_file_controlled_ids() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut b = bundle();
        let mut ordinary = b.known_hosts[0].clone();
        ordinary.id = "duplicate".into();
        let mut authority = ordinary.clone();
        authority.hosts = "*".into();
        authority.marker = Some(vaelik_vault::proto::Marker::CertAuthority);
        b.known_hosts = vec![ordinary, authority];
        let read = read(Program::Termius, b, &local);
        let mut vault = Vault::open_in_memory().unwrap();
        let p = preview(&vault, &read);
        assert_eq!(
            p.known_hosts
                .iter()
                .map(|k| k.id.as_str())
                .collect::<Vec<_>>(),
            ["0", "1"]
        );
        assert!(p.known_hosts[1].line.starts_with("@cert-authority * "));
        let choice = Choice {
            hosts: vec!["h1".into()],
            ..Choice::default()
        };
        let report = apply(&mut vault, &local, &read, &choice).unwrap();
        assert_eq!(
            report.known_hosts, 0,
            "choosing hosts must not approve trust"
        );
        let report = apply(
            &mut vault,
            &local,
            &read,
            &Choice {
                known_hosts: vec!["0".into()],
                ..choice
            },
        )
        .unwrap();
        assert_eq!(report.known_hosts, 1);
        assert!(!vault.known_hosts_text().contains("@cert-authority"));
        assert_eq!(
            vault.known_hosts().len(),
            1,
            "a duplicate file id must not approve another entry"
        );

        // A separate explicit selection can authorize the complete CA scope.
        let mut vault = Vault::open_in_memory().unwrap();
        let report = apply(
            &mut vault,
            &local,
            &read,
            &Choice {
                known_hosts: vec!["1".into()],
                ..Choice::default()
            },
        )
        .unwrap();
        assert_eq!(report.known_hosts, 1);
        assert!(vault.known_hosts_text().starts_with("@cert-authority * "));
    }

    #[test]
    fn marker_in_the_hosts_field_cannot_become_a_hidden_authority() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let public = key(3).public_key().to_openssh().unwrap();
        let mut fields = public.split_whitespace();
        let kind = fields.next().unwrap();
        let data = fields.next().unwrap();
        let forged = KnownHost {
            hosts: "@cert-authority".into(),
            key: format!("* {kind}"),
            comment: Some(data.into()),
            ..KnownHost::default()
        };
        assert!(!forged.is_well_formed());
        let mut vault = Vault::open_in_memory().unwrap();
        assert!(vault.create(Data::KnownHost(forged)).is_err());
        let mut b = bundle();
        b.known_hosts[0].hosts = "@cert-authority".into();
        b.known_hosts[0].key = format!("* {kind}");
        b.known_hosts[0].comment = Some(data.into());
        let read = read(Program::Termius, b, &local);
        assert!(preview(&vault, &read).known_hosts.is_empty());
        let report = apply(
            &mut vault,
            &local,
            &read,
            &Choice {
                known_hosts: vec!["0".into()],
                ..Choice::default()
            },
        )
        .unwrap();
        assert_eq!(report.known_hosts, 0);
        assert!(vault.known_hosts_text().is_empty());
    }

    #[test]
    fn own_authorities_revocations_and_legacy_specific_pins_keep_working() {
        use vaelik_vault::proto::Marker;
        let public = key(3).public_key().to_openssh().unwrap();
        let imported = Some(Imported {
            from: "termius".into(),
            id: "old".into(),
            extra: Default::default(),
        });
        for (hosts, marker, source, active) in [
            ("*", Some(Marker::CertAuthority), None, true),
            ("*", Some(Marker::Revoked), imported.clone(), true),
            ("bastion.example.com", None, imported.clone(), true),
            ("*", None, imported.clone(), false),
            (
                "*.example.com",
                Some(Marker::CertAuthority),
                imported.clone(),
                false,
            ),
        ] {
            let known = KnownHost {
                hosts: hosts.into(),
                key: public.clone(),
                marker,
                imported: source,
                ..KnownHost::default()
            };
            assert_eq!(known.usable_for_connections(), active, "{hosts} {marker:?}");
        }
    }

    /// IM-1: callers can construct Read directly, without the detector.
    #[test]
    fn unfiltered_tunnels_are_saved_for_manual_start_only() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut b = bundle();
        b.tunnels = [
            ForwardKind::Local,
            ForwardKind::Remote,
            ForwardKind::Dynamic,
        ]
        .into_iter()
        .enumerate()
        .map(|(i, kind)| Tunnel {
            host: "h2".into(),
            label: format!("imported {kind:?}"),
            kind,
            listen_address: Some("0.0.0.0".into()),
            listen_port: 20000 + i as u16,
            dest_host: Some("127.0.0.1".into()),
            dest_port: Some(5432),
            autostart: true,
        })
        .collect();
        let read = read(Program::Termius, b, &local);
        let mut vault = Vault::open_in_memory().unwrap();
        let report = apply(
            &mut vault,
            &local,
            &read,
            &Choice {
                hosts: vec!["h2".into()],
                group_name: "Imported".into(),
                ..Choice::default()
            },
        )
        .unwrap();
        assert_eq!(report.tunnels, 3);
        assert_eq!(
            report
                .warnings
                .iter()
                .filter(|w| w.kind == bundle::WarningKind::TunnelAutostart)
                .count(),
            3
        );
        for (_, t) in vault.port_forwards() {
            assert!(
                !t.autostart,
                "{:?} must require the user to start it",
                t.kind
            );
            assert_eq!(t.listen_address, None);
            assert_eq!(t.dest_host.as_deref(), Some("127.0.0.1"));
            assert_eq!(t.dest_port, Some(5432));
        }
        // Explicit enablement after review remains available.
        let (id, tunnel) = vault.port_forwards()[0];
        let mut enabled = tunnel.clone();
        enabled.set_autostart(true);
        let rev = vault.get(id).unwrap().rev;
        vault.update(id, rev, Data::PortForward(enabled)).unwrap();
        assert!(vault.port_forward(id).unwrap().autostarts());
    }

    /// The vault's own words, for each thing it refuses in an item by
    /// itself: `refusal` says the same, and of which.
    #[test]
    fn a_refused_item_is_named_in_the_vaults_words() {
        let id = ItemId::new();
        let host = |label: &str, address: &str| Host {
            label: label.into(),
            address: address.into(),
            ..Host::default()
        };
        let mut itself = host("eco", "10.0.0.1");
        itself.settings.route = Some(Route::Jump(vec![Jump::Host(id)]));
        let tunnel = |label: &str, port: u16, dest: Option<&str>, dest_port: Option<u16>| {
            Data::PortForward(PortForward {
                label: label.into(),
                host: ItemId::new(),
                kind: ForwardKind::Local,
                listen_port: port,
                listen_address: None,
                dest_host: dest.map(Into::into),
                dest_port,
                autostart: false,
                source: None,
                imported: None,
                extra: Default::default(),
            })
        };
        let snippet = |label: &str, script: &str| {
            Data::Snippet(Snippet {
                label: label.into(),
                script: script.into(),
                ..Snippet::default()
            })
        };
        for (name, data) in [
            ("web", Data::Host(host("web", " "))),
            ("", Data::Host(host("", "10.0.0.1"))),
            ("eco", Data::Host(itself)),
            (
                " ",
                Data::Group(Group {
                    name: " ".into(),
                    ..Group::default()
                }),
            ),
            ("", Data::Identity(Identity::default())),
            ("nada", snippet("nada", " ")),
            ("", snippet("", "uptime")),
            ("", tunnel("", 1, Some("db"), Some(1))),
            ("t0", tunnel("t0", 0, Some("db"), Some(1))),
            ("t1", tunnel("t1", 1, None, Some(1))),
            ("t2", tunnel("t2", 1, Some(" "), Some(1))),
            ("t3", tunnel("t3", 1, Some("db"), None)),
            ("t4", tunnel("t4", 1, Some("db"), Some(0))),
        ] {
            let mut vault = Vault::open_in_memory().unwrap();
            let refused = refusal(id, &data).map(|(n, why)| (n.to_owned(), why));
            let Err(vaelik_vault::Error::Invalid(why)) = vault.create_all(vec![(id, data)]) else {
                panic!("the vault takes {name:?}");
            };
            assert_eq!(refused, Some((name.to_owned(), why)));
        }
        assert_eq!(refusal(id, &Data::Host(host("web", "10.0.0.1"))), None);
    }

    /// An item that got past the common step: the error says which, and
    /// nothing came in.
    #[test]
    fn an_import_that_fails_names_the_item_and_leaves_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut b = bundle();
        b.hosts[1].address = String::new();
        let read = read(Program::Termius, b, &local);
        let mut vault = Vault::open_in_memory().unwrap();
        let choice = Choice {
            hosts: vec!["h2".into()],
            save_keys: vec!["k2".into()],
            ..Choice::default()
        };
        let failed = apply(&mut vault, &local, &read, &choice).unwrap_err();
        assert_eq!(
            failed.to_string(),
            "«web-1»: a host needs a label and an address"
        );
        assert!(vault.hosts().is_empty() && vault.groups().is_empty());
        assert!(names(&local.ssh_dir).is_empty());
    }

    /// DT-101: one session without «Host Name» stays out; the rest come.
    #[test]
    fn one_putty_session_without_an_address_does_not_stop_the_other_39() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut reg = String::from("Windows Registry Editor Version 5.00\n");
        for n in 1..=40 {
            let address = if n == 17 {
                String::new()
            } else {
                format!("10.0.0.{n}")
            };
            reg.push_str(&format!(
                "\n[HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\web-{n}]\n\
                 \"HostName\"=\"{address}\"\n\"Protocol\"=\"ssh\"\n"
            ));
        }
        let file = dir.path().join("putty.reg");
        fs::write(&file, reg).unwrap();
        let (program, b) = detect::read(&file, TermiusKey::Unconfirmed).unwrap();
        let read = read(program, b, &local);
        let mut vault = Vault::open_in_memory().unwrap();

        let seen = preview(&vault, &read);
        let left_out: Vec<_> = seen
            .items
            .iter()
            .filter(|i| i.unsupported.is_some())
            .map(|i| i.label.as_str())
            .collect();
        assert_eq!(left_out, ["web-17"]);
        // As the preview opens: all that can come, picked.
        let hosts = seen
            .items
            .iter()
            .filter(|i| !i.is_group && i.unsupported.is_none())
            .map(|i| i.id.clone())
            .collect();
        let choice = Choice {
            hosts,
            ..Choice::default()
        };
        let report = apply(&mut vault, &local, &read, &choice).unwrap();
        assert_eq!(report.hosts, 39);
        assert_eq!(vault.hosts().len(), 39);
        assert!(vault.hosts().iter().all(|(_, h)| h.label != "web-17"));
    }

    /// A key that `ssh-key` alone refuses (ECDSA P-256 with a 31-byte
    /// scalar, from `vaelik-ssh`'s fixtures) is read, and found in
    /// `~/.ssh` without its .pub.
    #[test]
    fn an_ecdsa_key_with_a_short_scalar_is_read_and_found() {
        let fixtures = Path::new(env!("CARGO_MANIFEST_DIR")).join("../vaelik-ssh/tests/fixtures");
        let text = |name: &str| fs::read_to_string(fixtures.join(name)).unwrap();
        let public = PublicKey::from_openssh(text("ecdsa-p256-short.pub").trim()).unwrap();
        for (name, passphrase) in [
            ("ecdsa-p256-short", None),
            ("ecdsa-p256-short-aes256-gcm", Some("openward-test")),
        ] {
            let read = public_key(&text(name), passphrase);
            assert_eq!(
                read.as_ref().map(PublicKey::key_data),
                Some(public.key_data()),
                "{name}"
            );
        }
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("mine"), text("ecdsa-p256-short")).unwrap();
        let found = ssh_dir_keys(dir.path());
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].1.key_data(), public.key_data());
    }

    /// All that can come, as the preview opens.
    fn all(read: &Read) -> Choice {
        let hosts = read.bundle.hosts.iter();
        Choice {
            hosts: hosts
                .filter(|h| h.unsupported.is_none())
                .map(|h| h.id.clone())
                .collect(),
            ..Choice::default()
        }
    }

    /// Reads a file or folder as if it had been dropped on the window.
    fn read_file(path: &Path, local: &Local) -> Read {
        let (program, bundle) = detect::read(path, TermiusKey::Unconfirmed).unwrap();
        read(program, bundle, local)
    }

    /// Whether each host of the preview was already here, by its id.
    fn known(vault: &Vault, read: &Read) -> Vec<(String, bool)> {
        let items = preview(vault, read).items.into_iter();
        items
            .filter(|i| !i.is_group)
            .map(|i| (i.id, i.existing))
            .collect()
    }

    #[test]
    fn a_kitty_folder_added_later_is_a_new_host() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let sessions = dir.path().join("Sessions");
        let save = |folder: &str, address: &str| {
            fs::create_dir_all(sessions.join(folder)).unwrap();
            fs::write(
                sessions.join(folder).join("web"),
                format!("HostName\\{address}\\\nPortForwardings\\D1080\\\n"),
            )
            .unwrap();
        };
        save("Prod", "prod.example.com");
        let mut vault = Vault::open_in_memory().unwrap();
        let first = read_file(&sessions, &local);
        let report = apply(&mut vault, &local, &first, &all(&first)).unwrap();
        assert_eq!((report.hosts, report.tunnels), (1, 1));

        save("Dev", "dev.example.com");
        let second = read_file(&sessions, &local);
        assert_eq!(
            known(&vault, &second),
            [("Dev/web".into(), false), ("Prod/web".into(), true)]
        );
        assert_eq!(preview(&vault, &second).new_tunnels, 1);
        let report = apply(&mut vault, &local, &second, &all(&second)).unwrap();
        assert_eq!((report.hosts, report.tunnels), (1, 1));
        let mut addresses: Vec<_> = vault.hosts().iter().map(|(_, h)| &h.address).collect();
        addresses.sort();
        assert_eq!(addresses, ["dev.example.com", "prod.example.com"]);
    }

    /// The ids in the vaults of earlier versions, written out: whatever
    /// changes in an importer, what it brought then is not new now.
    #[test]
    fn what_earlier_versions_brought_is_still_known() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let write = |name: &str, text: &str| {
            let file = dir.path().join(name);
            fs::create_dir_all(file.parent().unwrap()).unwrap();
            fs::write(file, text).unwrap();
        };
        write(
            "putty.reg",
            "Windows Registry Editor Version 5.00\n\n\
             [HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\my%20web]\n\
             \"HostName\"=\"a.example.com\"\n\"PortForwardings\"=\"D1080=\"\n\n\
             [HKEY_CURRENT_USER\\Software\\9bis.com\\KiTTY\\Sessions\\my%20web]\n\
             \"HostName\"=\"b.example.com\"\n",
        );
        write("putty/sessions/my%20web", "HostName=a.example.com\n");
        write(
            "kitty/Sessions/Prod/web",
            "HostName\\a.example.com\\\nPortForwardings\\D1080\\\n",
        );
        write(
            "securecrt.xml",
            "<?xml version=\"1.0\"?><VanDyke><key name=\"Sessions\"><key name=\"Prod\">\
             <key name=\"web\"><string name=\"Hostname\">a.example.com</string></key>\
             <key name=\"web\"><string name=\"Hostname\">b.example.com</string></key>\
             </key></key></VanDyke>",
        );
        write(
            "securecrt/Sessions/Prod/web.ini",
            "S:\"Hostname\"=a.example.com\n",
        );
        write(
            "moba.mxtsessions",
            "[Bookmarks_1]\nSubRep=Prod\\EU\nImgNum=41\n\
             web=#109#0%a.example.com%22%ana%#x#0# #-1\n\
             web=#109#0%b.example.com%22%ana%#x#0# #-1\n",
        );
        write(
            "tabby.yaml",
            "version: 8\nprofiles:\n\
             - {id: 'ssh:custom:web:1', type: ssh, name: web, options: {host: a.example.com}}\n\
             - {id: 'ssh:custom:web:1', type: ssh, name: web, options: {host: b.example.com}}\n",
        );
        write(
            "hosts.csv",
            "Groups,Label,Hostname/IP,Port\nProd,web,a.example.com,2222\n,db,b.example.com,\n",
        );
        for (file, brought) in [
            ("putty.reg", &["my web", "my web#2"][..]),
            ("putty", &["my web"][..]),
            ("kitty", &["web"][..]),
            ("securecrt.xml", &["Prod/web", "Prod/web#2"][..]),
            ("securecrt", &["Prod/web"][..]),
            (
                "moba.mxtsessions",
                &["Prod\\EU\\web", "Prod\\EU\\web#2"][..],
            ),
            (
                "tabby.yaml",
                &["ssh:custom:web:1", "ssh:custom:web:1#2"][..],
            ),
            (
                "hosts.csv",
                &["Prod|web|a.example.com:2222", "|db|b.example.com:22"][..],
            ),
        ] {
            let read = read_file(&dir.path().join(file), &local);
            let mut vault = Vault::open_in_memory().unwrap();
            let from = |id: String| {
                Some(Imported {
                    from: read.program.id().into(),
                    id,
                    extra: Default::default(),
                })
            };
            for id in brought {
                let host = vault
                    .create(Data::Host(Host {
                        label: "renamed since".into(),
                        address: "moved.example.com".into(),
                        imported: from((*id).to_owned()),
                        ..Host::default()
                    }))
                    .unwrap();
                vault
                    .create(Data::PortForward(PortForward {
                        label: "moved since".into(),
                        host,
                        kind: ForwardKind::Dynamic,
                        listen_port: 9999,
                        listen_address: None,
                        dest_host: None,
                        dest_port: None,
                        autostart: false,
                        source: None,
                        imported: from(format!("{id}#Dynamic#1080")),
                        extra: Default::default(),
                    }))
                    .unwrap();
            }
            let seen = known(&vault, &read);
            assert_eq!(seen.len(), brought.len(), "{file}");
            assert!(seen.iter().all(|(_, known)| *known), "{file}: {seen:?}");
            assert_eq!(preview(&vault, &read).new_tunnels, 0, "{file}");
            let report = apply(&mut vault, &local, &read, &all(&read)).unwrap();
            assert_eq!((report.hosts, report.tunnels), (0, 0), "{file}");
            assert_eq!(vault.hosts().len(), brought.len(), "{file}");
        }
    }

    /// Termius numbers a tunnel's host again once it is synced.
    #[test]
    fn a_tunnel_is_known_once_its_host_syncs() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let with_id = |id: &str| {
            let mut b = bundle();
            b.hosts[1].id = id.into();
            b.tunnels[0].host = id.into();
            read(Program::Termius, b, &local)
        };
        let mut vault = Vault::open_in_memory().unwrap();
        let before = with_id("local:5");
        apply(&mut vault, &local, &before, &all(&before)).unwrap();
        assert_eq!(vault.port_forwards().len(), 1);

        let synced = with_id("id:9|local:5");
        let seen = preview(&vault, &synced);
        assert!(seen.items.iter().any(|i| i.label == "web-1" && i.existing));
        assert_eq!(seen.new_tunnels, 0);
        let report = apply(&mut vault, &local, &synced, &all(&synced)).unwrap();
        assert_eq!(report.tunnels, 0);
        assert_eq!(vault.port_forwards().len(), 1);
    }

    /// This computer's number for a host goes to another one when Termius
    /// numbers them again: its server's is what tells them apart.
    #[test]
    fn a_host_with_the_number_another_had_is_not_that_one() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        // Every kind of item, by the ids of two of each.
        let with = |ids: &[&str]| {
            let some = bundle();
            let mut b = Bundle::default();
            for id in ids {
                let tail = id.replace(['|', ':'], "-");
                b.groups.push(bundle::Group {
                    id: (*id).into(),
                    name: format!("group {tail}"),
                    ..Default::default()
                });
                b.identities.push(bundle::Identity {
                    id: (*id).into(),
                    label: format!("identity {tail}"),
                    user: Some("deploy".into()),
                    ..Default::default()
                });
                b.hosts.push(bundle::Host {
                    id: (*id).into(),
                    label: format!("host {tail}"),
                    address: format!("{tail}.example.com"),
                    group: Some((*id).into()),
                    identity: Some((*id).into()),
                    ..Default::default()
                });
                b.tunnels.push(Tunnel {
                    host: (*id).into(),
                    ..some.tunnels[0].clone()
                });
                b.snippets.push(bundle::Snippet {
                    id: (*id).into(),
                    label: format!("snippet {tail}"),
                    script: "uptime".into(),
                });
                b.known_hosts.push(bundle::KnownHost {
                    id: (*id).into(),
                    hosts: format!("{tail}.example.com"),
                    ..some.known_hosts[0].clone()
                });
            }
            read(Program::Termius, b, &local)
        };
        let everything = |read: &Read| Choice {
            known_hosts: vec!["0".into(), "1".into()],
            ..all(read)
        };
        for (before, now, new) in [
            // Synced, and numbered again.
            ("id:9|local:5", ["id:9|local:7", "id:12|local:5"], 1),
            // The other one is not synced yet.
            ("id:9|local:5", ["id:9|local:7", "local:5"], 1),
            // Before either was, or read without what the server says: the
            // number is all there is.
            ("local:5", ["local:7", "id:9|local:5"], 1),
            ("id:9|local:5", ["local:7", "local:5"], 1),
            // The one that was here is gone, and its number with another.
            ("id:9|local:5", ["id:11|local:7", "id:12|local:5"], 2),
        ] {
            let mut vault = Vault::open_in_memory().unwrap();
            let first = with(&[before]);
            apply(&mut vault, &local, &first, &everything(&first)).unwrap();
            let (was, _) = vault.hosts()[0];

            let second = with(&now);
            let seen = preview(&vault, &second);
            let hosts = seen.items.iter().filter(|i| !i.is_group);
            assert_eq!(hosts.filter(|i| !i.existing).count(), new, "{now:?}");
            let counts = (
                seen.new_identities,
                seen.new_tunnels,
                seen.new_snippets,
                seen.new_known_hosts,
            );
            assert_eq!(counts, (new, new, new, new), "{now:?}");
            let r = apply(&mut vault, &local, &second, &everything(&second)).unwrap();
            assert_eq!((r.hosts, r.groups, r.identities), (new, new, new));
            assert_eq!((r.tunnels, r.snippets, r.known_hosts), (new, new, new));
            // Each with its own, and the first one's as they were.
            let tunnels = vault.port_forwards();
            for (id, host) in vault.hosts() {
                assert_eq!(tunnels.iter().filter(|(_, t)| t.host == id).count(), 1);
                let tail = host.label.strip_prefix("host ").unwrap();
                let group = vault.group(host.group.unwrap()).unwrap();
                assert_eq!(group.name, format!("group {tail}"));
                let Some(UseIdentity::Id(i)) = host.settings.identity else {
                    panic!("{host:?}");
                };
                let label = format!("identity {tail}");
                assert!(
                    vault
                        .identities()
                        .iter()
                        .any(|(id, x)| *id == i && x.label == label)
                );
            }
            assert!(vault.hosts().iter().any(|(id, _)| *id == was));
            // And once.
            assert_eq!(preview(&vault, &second).new_tunnels, 0);
            let r = apply(&mut vault, &local, &second, &everything(&second)).unwrap();
            assert_eq!((r.hosts, r.tunnels, r.skipped), (0, 0, 2));
            assert_eq!((r.groups, r.snippets, r.known_hosts), (0, 0, 0));
        }
    }

    /// One picked host's id, and no more.
    fn only(id: &str) -> Choice {
        Choice {
            hosts: vec![id.into()],
            ..Choice::default()
        }
    }

    #[test]
    fn a_new_tunnel_of_a_host_already_here_comes_in() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut vault = Vault::open_in_memory().unwrap();
        let first = read(Program::Termius, bundle(), &local);
        apply(&mut vault, &local, &first, &all(&first)).unwrap();

        let mut b = bundle();
        b.tunnels.push(Tunnel {
            label: "Redis".into(),
            listen_port: 6379,
            ..b.tunnels[0].clone()
        });
        let second = read(Program::Termius, b, &local);
        let seen = preview(&vault, &second);
        let web = seen.items.iter().find(|i| i.id == "h2").unwrap();
        assert!(web.existing);
        assert_eq!((web.tunnels, seen.new_tunnels), (1, 1));
        let report = apply(&mut vault, &local, &second, &only("h2")).unwrap();
        assert_eq!((report.tunnels, report.hosts, report.groups), (1, 0, 0));
        assert_eq!(report.skipped, 1, "the host stays as it was");
        let (web, _) = *vault
            .hosts()
            .iter()
            .find(|(_, h)| h.label == "web-1")
            .unwrap();
        assert!(vault.port_forwards().iter().all(|(_, t)| t.host == web));

        assert_eq!(preview(&vault, &second).new_tunnels, 0);
        let report = apply(&mut vault, &local, &second, &all(&second)).unwrap();
        assert_eq!((report.tunnels, report.hosts, report.groups), (0, 0, 0));
        assert_eq!(vault.port_forwards().len(), 2);
    }

    /// The groups the user deleted, or a jump added in the program since,
    /// are not what was picked.
    #[test]
    fn a_tunnel_alone_brings_no_group_or_jump() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut vault = Vault::open_in_memory().unwrap();
        let first = read(Program::Termius, bundle(), &local);
        apply(&mut vault, &local, &first, &only("h2")).unwrap();
        // The user kept the host and its tunnel, and deleted the rest.
        let (web, _) = *vault
            .hosts()
            .iter()
            .find(|(_, h)| h.label == "web-1")
            .unwrap();
        let mut loose = vault.host(web).unwrap().clone();
        loose.settings.route = None;
        let rev = vault.get(web).unwrap().rev;
        vault.update(web, rev, Data::Host(loose)).unwrap();
        let mut gone: Vec<ItemId> = vault.groups().iter().map(|(id, _)| *id).collect();
        gone.extend(vault.identities().iter().map(|(id, _)| *id));
        gone.extend(
            vault
                .hosts()
                .iter()
                .map(|(id, _)| *id)
                .filter(|id| *id != web),
        );
        for id in gone {
            vault.delete(id).unwrap();
        }
        assert_eq!((vault.hosts().len(), vault.groups().len()), (1, 0));

        let mut b = bundle();
        b.hosts.push(bundle::Host {
            id: "h9".into(),
            label: "new gate".into(),
            address: "gate.example.com".into(),
            ..Default::default()
        });
        b.hosts[1].jumps.push(JumpRef::Host("h9".into()));
        b.tunnels[0].listen_port = 6379;
        let second = read(Program::Termius, b, &local);
        let report = apply(&mut vault, &local, &second, &only("h2")).unwrap();
        assert_eq!(report.tunnels, 1);
        assert_eq!(
            (report.hosts, report.groups, report.identities),
            (0, 0, 0),
            "{report:?}"
        );
        assert_eq!(report.group, None);
        assert_eq!((vault.hosts().len(), vault.groups().len()), (1, 0));
        assert!(vault.identities().is_empty());
        assert_eq!(vault.port_forwards().len(), 2);
    }

    /// The preview has all the warnings; the report, those of what came.
    #[test]
    fn the_report_only_speaks_of_what_came() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let about = |item: &str, kind: WarningKind| Warning::about(item, item, kind);
        let mut b = bundle();
        b.groups.push(bundle::Group {
            id: "g3".into(),
            name: "Vacío".into(),
            ..Default::default()
        });
        b.warnings = vec![
            about("h1", WarningKind::Mosh),
            about("h2", WarningKind::StartupCommand),
            about("h3", WarningKind::Mosh),
            about("g1", WarningKind::AgentForward),
            about("g3", WarningKind::AgentForward),
            Warning::named("a key", WarningKind::HostChain),
            Warning::general(WarningKind::Shared { count: 2 }),
        ];
        let first = read(Program::Termius, b.clone(), &local);
        let mut vault = Vault::open_in_memory().unwrap();
        assert_eq!(preview(&vault, &first).warnings.len(), 7);
        let general = [
            Warning::named("a key", WarningKind::HostChain),
            Warning::general(WarningKind::Shared { count: 2 }),
        ];

        // The bastion alone: not a word of the others, nor of groups.
        let report = apply(&mut vault, &local, &first, &only("h1")).unwrap();
        assert_eq!(report.warnings[0], about("h1", WarningKind::Mosh));
        assert_eq!(report.warnings[1..], general);

        // Web, whose group comes with it; the bastion was here already.
        let report = apply(&mut vault, &local, &first, &only("h2")).unwrap();
        assert_eq!(
            report.warnings[..2],
            [
                about("h2", WarningKind::StartupCommand),
                about("g1", WarningKind::AgentForward)
            ]
        );
        assert_eq!(report.warnings[2..], general);

        // Later, one new tunnel of a host that is here, held back when it
        // was read: that one is said, and not the one that came before.
        b.tunnels.push(Tunnel {
            label: "Redis".into(),
            listen_port: 6379,
            ..b.tunnels[0].clone()
        });
        let open =
            |name: &str| Warning::about("h2", name, WarningKind::OpenTunnel("0.0.0.0".into()));
        b.warnings.extend([open("Postgres"), open("Redis")]);
        let second = read(Program::Termius, b, &local);
        let report = apply(&mut vault, &local, &second, &only("h2")).unwrap();
        assert_eq!(report.tunnels, 1);
        assert_eq!(report.warnings[..2], general);
        assert_eq!(report.warnings[2..], [open("Redis")]);
    }

    /// Before importing again, what is here already is not warned about as
    /// if it were to change now.
    #[test]
    fn the_preview_warns_of_what_can_come_now() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut b = bundle();
        b.warnings = vec![
            Warning::about("h1", "bastion", WarningKind::Mosh),
            Warning::about("h2", "web", WarningKind::StartupCommand),
            Warning::about("g1", "Producción", WarningKind::AgentForward),
            Warning::general(WarningKind::Shared { count: 2 }),
        ];
        let first = read(Program::Termius, b.clone(), &local);
        let mut vault = Vault::open_in_memory().unwrap();
        assert_eq!(preview(&vault, &first).warnings, b.warnings);

        apply(&mut vault, &local, &first, &only("h1")).unwrap();
        assert_eq!(preview(&vault, &first).warnings, b.warnings[1..]);
        apply(&mut vault, &local, &first, &only("h2")).unwrap();
        assert_eq!(preview(&vault, &first).warnings, b.warnings[3..]);

        // A tunnel web did not have: of its two, only that one is said.
        b.tunnels.push(Tunnel {
            label: "Redis".into(),
            listen_port: 6379,
            ..b.tunnels[0].clone()
        });
        let open =
            |name: &str| Warning::about("h2", name, WarningKind::OpenTunnel("0.0.0.0".into()));
        b.warnings.extend([open("Postgres"), open("Redis")]);
        let again = preview(&vault, &read(Program::Termius, b.clone(), &local));
        assert_eq!(again.warnings, [b.warnings[3].clone(), open("Redis")]);

        // And one that cannot come, however long its host has been here.
        let broken = Warning::about("h2", "Mongo", WarningKind::BrokenTunnel);
        b.warnings = vec![broken.clone()];
        let again = preview(&vault, &read(Program::Termius, b, &local));
        assert_eq!(again.warnings, [broken]);
    }

    #[test]
    fn a_key_not_found_and_not_saved_is_reported() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let read = read(Program::Termius, bundle(), &local);
        let mut vault = Vault::open_in_memory().unwrap();
        let r = apply(
            &mut vault,
            &local,
            &read,
            &Choice {
                hosts: vec!["h1".into()],
                ..Choice::default()
            },
        )
        .unwrap();
        assert_eq!(r.without_key, ["bastion"]);
        assert!(!local.ssh_dir.exists());
        let (_, group) = vault.groups()[0];
        assert_eq!(group.name, "Termius");
    }
    /// SG-117: the preview knows which keys would be left in the clear.
    #[test]
    fn a_key_says_whether_it_would_be_saved_encrypted() {
        let dir = tempfile::tempdir().unwrap();
        let mut b = bundle();
        let locked = key(9).encrypt(&mut rand::rng(), "a phrase").unwrap();
        b.keys[0].private_key = locked.to_openssh(LineEnding::LF).unwrap();
        // Kept beside it by the other program; the file does not carry it.
        b.keys[0].passphrase = Some(Zeroizing::new("a phrase".into()));
        let read = read(Program::Termius, b, &local(dir.path()));
        let encrypted: Vec<_> = read.keys.iter().map(|k| k.encrypted).collect();
        assert_eq!(encrypted[..2], [true, false]);
    }

    /// A key is written aside and only takes its name at the end: dropped
    /// first (the vault failed) it leaves nothing; placed over a file that
    /// appeared meanwhile, it fails and replaces nothing.
    #[test]
    fn saved_keys_are_written_aside_and_never_replace_a_file() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let b = bundle();
        let stored = &b.keys[0];
        let staged = stage_key(&local, "~/.ssh/termius-deploy", stored).unwrap();
        assert_eq!(
            names(&local.ssh_dir).len(),
            2,
            "the key and its .pub, hidden"
        );
        assert!(names(&local.ssh_dir).iter().all(|n| n.starts_with('.')));
        drop(staged);
        assert!(names(&local.ssh_dir).is_empty());

        let staged = stage_key(&local, "~/.ssh/termius-deploy", stored).unwrap();
        fs::write(local.ssh_dir.join("termius-deploy"), "mine").unwrap();
        assert!(matches!(staged.place(), Err(Error::Key { .. })));
        assert_eq!(names(&local.ssh_dir), ["termius-deploy"]);
        assert_eq!(
            fs::read_to_string(local.ssh_dir.join("termius-deploy")).unwrap(),
            "mine"
        );

        fs::remove_file(local.ssh_dir.join("termius-deploy")).unwrap();
        let staged = stage_key(&local, "~/.ssh/termius-deploy", stored).unwrap();
        let placed = staged.place().unwrap();
        assert_eq!(placed.shown, "~/.ssh/termius-deploy");
        let both = ["termius-deploy", "termius-deploy.pub"];
        assert_eq!(names(&local.ssh_dir), both);
        // The vault failed after all.
        drop(placed);
        assert!(names(&local.ssh_dir).is_empty());

        let staged = stage_key(&local, "~/.ssh/termius-deploy", stored).unwrap();
        staged.place().unwrap().keep();
        assert_eq!(names(&local.ssh_dir), both);
    }

    /// Everything else comes in: what came has to be told, and who was
    /// left without the key. Nor does the host point to a file that is not
    /// its key: saved later under another name, it is.
    #[test]
    fn a_key_that_cannot_be_placed_does_not_lose_the_report() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let read = read(Program::Termius, bundle(), &local);
        // Made between the preview and the import.
        fs::create_dir(&local.ssh_dir).unwrap();
        fs::write(local.ssh_dir.join("termius-ci-runner"), "mine").unwrap();
        let mut vault = Vault::open_in_memory().unwrap();
        let choice = Choice {
            hosts: vec!["h1".into()],
            save_keys: vec!["k2".into()],
            ..Choice::default()
        };
        let r = apply(&mut vault, &local, &read, &choice).unwrap();
        assert_eq!(r.hosts, 1);
        assert_eq!(vault.hosts().len(), 1);
        assert_eq!(r.without_key, ["bastion"]);
        assert!(r.saved_keys.is_empty());
        assert_eq!(names(&local.ssh_dir), ["termius-ci-runner"]);
        assert_eq!(
            fs::read_to_string(local.ssh_dir.join("termius-ci-runner")).unwrap(),
            "mine"
        );
        assert_eq!(named(&vault, "bastion").settings.identity_files, None);

        let read = super::read(Program::Termius, bundle(), &local);
        assert_eq!(read.keys[1].save_as, "~/.ssh/termius-ci-runner-2");
        let r = apply(&mut vault, &local, &read, &only_key()).unwrap();
        assert_eq!(r.saved_keys, ["~/.ssh/termius-ci-runner-2"]);
        assert!(r.without_key.is_empty());
        assert_eq!(
            named(&vault, "bastion").settings.identity_files,
            Some(vec!["~/.ssh/termius-ci-runner-2".to_owned()])
        );
    }

    /// Two sessions with one label: which one is jumped through is in the
    /// id.
    #[test]
    fn the_preview_says_which_of_two_twins_is_jumped_through() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("moba.mxtsessions");
        let text = "[Bookmarks]\r\nSubRep=\r\nImgNum=42\r\n\
            gate=#109#0%a.example.com%22%ana%#x#0# #-1\r\n\
            gate=#109#0%b.example.com%22%ana%#x#0# #-1\r\n\
            web=#109#0%web.example.com%22%ana%%%%%b.example.com__PIPE__c.example.com%22__PIPE__22%ana%#x#0# #-1\r\n";
        fs::write(&file, text).unwrap();
        let read = read_file(&file, &local(dir.path()));
        let seen = preview(&Vault::open_in_memory().unwrap(), &read);
        let web = seen.items.iter().find(|i| i.label == "web").unwrap();
        assert_eq!(web.jumps, ["gate", "c.example.com"]);
        assert_eq!(web.jump_ids, ["gate#2"]);
        assert!(seen.items.iter().any(|i| i.id == "gate#2"));
    }

    /// The key `k2`, and nothing else.
    fn only_key() -> Choice {
        Choice {
            save_keys: vec!["k2".into()],
            ..Choice::default()
        }
    }

    /// A host, a group and an identity that use `k2`.
    fn all_with_one_key() -> Bundle {
        let mut b = bundle();
        let uses = vec![KeyRef::Stored("k2".into())];
        b.identities[0].keys = uses.clone();
        b.groups[0].identity = None;
        b.groups[0].keys = uses;
        b.hosts[1].identity = Some("i1".into());
        b
    }

    /// The key files of each of them, in the vault.
    fn files_of(vault: &Vault) -> [Option<Vec<String>>; 3] {
        let groups = vault.groups();
        let (_, group) = groups.iter().find(|(_, g)| g.name == "Producción").unwrap();
        [
            named(vault, "bastion").settings.identity_files,
            group.settings.identity_files.clone(),
            vault.identities()[0].1.settings.identity_files.clone(),
        ]
    }

    /// How a host logs in, its groups counted: the identity and the files.
    fn login(vault: &Vault, label: &str) -> (Option<ItemId>, Option<Vec<String>>) {
        let hosts = vault.hosts();
        let (id, _) = hosts.iter().find(|(_, h)| h.label == label).unwrap();
        let e = vault.effective(*id).unwrap();
        (e.identity, e.settings.identity_files)
    }

    fn group_named(vault: &Vault, name: &str) -> (ItemId, Group) {
        let groups = vault.groups();
        let (id, g) = groups.iter().find(|(_, g)| g.name == name).unwrap();
        (*id, (*g).clone())
    }

    /// The user sets how to log in to everything in a group: with an
    /// identity of theirs, or with a key file.
    fn log_in_with(vault: &mut Vault, group: &str, an_identity: bool) {
        let files = Some(vec!["~/.ssh/mine".to_owned()]);
        let (id, mut g) = group_named(vault, group);
        if an_identity {
            let mine = Identity {
                label: "mine".into(),
                settings: Settings {
                    user: Some("ana".into()),
                    identity_files: files,
                    ..Settings::default()
                },
                ..Identity::default()
            };
            let mine = vault.create(Data::Identity(mine)).unwrap();
            g.settings.identity = Some(UseIdentity::Id(mine));
        } else {
            g.settings.identity_files = files;
        }
        let rev = vault.get(id).unwrap().rev;
        vault.update(id, rev, Data::Group(g)).unwrap();
    }

    /// Someone who did not save a key, sees who was left without it and
    /// comes back only for the key.
    #[test]
    fn a_key_saved_later_is_given_to_what_came_without_it() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut vault = Vault::open_in_memory().unwrap();
        let read = read(Program::Termius, all_with_one_key(), &local);
        let without = Choice {
            hosts: vec!["h1".into(), "h2".into()],
            ..Choice::default()
        };
        let r = apply(&mut vault, &local, &read, &without).unwrap();
        assert_eq!(r.without_key, ["Producción", "bastion", "deploy"]);
        assert_eq!(files_of(&vault), [None, None, None]);

        let r = apply(&mut vault, &local, &read, &only_key()).unwrap();
        assert_eq!((r.hosts, r.groups, r.identities), (0, 0, 0));
        assert_eq!(r.saved_keys, ["~/.ssh/termius-ci-runner"]);
        assert!(r.without_key.is_empty());
        let path = || Some(vec!["~/.ssh/termius-ci-runner".to_owned()]);
        assert_eq!(files_of(&vault), [path(), path(), path()]);
        assert_eq!(named(&vault, "web-1").settings.identity_files, None);
    }

    /// Who has chosen another way to log in since keeps it.
    #[test]
    fn a_key_saved_later_does_not_go_over_the_users_own() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let read = read(Program::Termius, bundle(), &local);
        let mut vault = Vault::open_in_memory().unwrap();
        apply(&mut vault, &local, &read, &only("h1")).unwrap();
        let mine = Some(vec!["~/.ssh/mine".to_owned()]);
        change(&mut vault, "bastion", |h| {
            h.settings.identity_files = mine.clone();
        });
        let r = apply(&mut vault, &local, &read, &only_key()).unwrap();
        assert_eq!(r.saved_keys.len(), 1);
        assert_eq!(named(&vault, "bastion").settings.identity_files, mine);
    }

    /// One that cannot be saved on its own is told too, and what had been
    /// left pointing to where it was to go does not keep somebody else's
    /// file.
    #[test]
    fn a_key_saved_later_does_not_go_over_the_login_of_a_group() {
        let mut b = bundle();
        b.groups[0].identity = None;
        b.groups[1].keys = b.hosts[0].keys.clone();
        b.hosts[0].group = Some("g2".into());
        for group in ["Web", "Producción", "Termius"] {
            for (an_identity, placed) in
                [(true, true), (true, false), (false, true), (false, false)]
            {
                let dir = tempfile::tempdir().unwrap();
                let local = local(dir.path());
                let read = read(Program::Termius, b.clone(), &local);
                let mut vault = Vault::open_in_memory().unwrap();
                let r = apply(&mut vault, &local, &read, &only("h1")).unwrap();
                assert_eq!(r.without_key, ["Web", "bastion"]);
                log_in_with(&mut vault, group, an_identity);
                let before = (
                    named(&vault, "bastion"),
                    group_named(&vault, "Web"),
                    login(&vault, "bastion"),
                );
                assert_eq!(before.2.0.is_some(), an_identity);
                assert_eq!(before.2.1, Some(vec!["~/.ssh/mine".to_owned()]));

                if !placed {
                    fs::create_dir_all(&local.ssh_dir).unwrap();
                    fs::write(local.ssh_dir.join("termius-ci-runner"), "theirs").unwrap();
                }
                let r = apply(&mut vault, &local, &read, &only_key()).unwrap();
                assert_eq!(r.saved_keys.len(), usize::from(placed));
                assert!(r.without_key.is_empty(), "{group}: {:?}", r.without_key);
                let after = (
                    named(&vault, "bastion"),
                    group_named(&vault, "Web"),
                    login(&vault, "bastion"),
                );
                assert_eq!(after, before, "{group}");
            }
        }
    }

    /// An identity's key files go over a group's, wherever each was set.
    #[test]
    fn a_key_saved_later_for_an_identity_does_not_go_over_a_groups_files() {
        for group in ["Web", "Producción", "Termius"] {
            let dir = tempfile::tempdir().unwrap();
            let local = local(dir.path());
            let read = read(Program::Termius, bundle(), &local);
            let mut vault = Vault::open_in_memory().unwrap();
            apply(&mut vault, &local, &read, &only("h2")).unwrap();
            log_in_with(&mut vault, group, false);
            let before = login(&vault, "web-1");
            assert!(before.0.is_some());
            assert_eq!(before.1, Some(vec!["~/.ssh/mine".to_owned()]));
            let choice = Choice {
                save_keys: vec!["k1".into()],
                ..Choice::default()
            };
            let r = apply(&mut vault, &local, &read, &choice).unwrap();
            assert_eq!(r.saved_keys.len(), 1);
            assert_eq!(login(&vault, "web-1"), before, "{group}");
        }
    }

    #[test]
    fn a_key_given_to_a_group_is_inherited() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut b = bundle();
        let uses = b.hosts[0].keys.clone();
        b.hosts[0].group = Some("g2".into());
        for g in &mut b.groups {
            g.identity = None;
            g.keys = uses.clone();
        }
        // The inner one first, as a program may have them.
        b.groups.reverse();
        let read = read(Program::Termius, b, &local);
        let mut vault = Vault::open_in_memory().unwrap();
        let r = apply(&mut vault, &local, &read, &only("h1")).unwrap();
        assert_eq!(r.without_key, ["Producción", "Web", "bastion"]);
        let r = apply(&mut vault, &local, &read, &only_key()).unwrap();
        assert!(r.without_key.is_empty());
        let path = Some(vec!["~/.ssh/termius-ci-runner".to_owned()]);
        let (_, outer) = group_named(&vault, "Producción");
        assert_eq!(outer.settings.identity_files, path);
        let (_, inner) = group_named(&vault, "Web");
        assert_eq!(inner.settings.identity_files, None);
        assert_eq!(named(&vault, "bastion").settings.identity_files, None);
        assert_eq!(login(&vault, "bastion"), (None, path));
    }

    /// What the import itself put in the group is not the user's choice: in
    /// the program the host's key goes over it.
    #[test]
    fn a_key_saved_later_goes_over_what_its_group_had_in_the_program() {
        for by_identity in [true, false] {
            let dir = tempfile::tempdir().unwrap();
            let local = local(dir.path());
            let mut b = bundle();
            if !by_identity {
                b.groups[0].identity = None;
                b.groups[0].keys = b.identities[0].keys.clone();
            }
            b.hosts[0].group = Some("g2".into());
            let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
            let mut vault = Vault::open_in_memory().unwrap();
            let first = Choice {
                save_keys: vec!["k1".into()],
                ..only("h1")
            };
            let r = apply(&mut vault, &local, &of(&b), &first).unwrap();
            assert_eq!(r.without_key, ["bastion"]);
            let (identity, files) = login(&vault, "bastion");
            assert_eq!(identity.is_some(), by_identity);
            assert_eq!(files, Some(vec!["~/.ssh/termius-deploy".to_owned()]));

            apply(&mut vault, &local, &of(&b), &only_key()).unwrap();
            let own = Some(vec!["~/.ssh/termius-ci-runner".to_owned()]);
            assert_eq!(named(&vault, "bastion").settings.identity_files, own);
            assert_eq!(login(&vault, "bastion"), (identity, own));
        }
    }

    #[test]
    fn a_new_host_that_logs_in_as_its_group_does_is_not_without_a_key() {
        for an_identity in [true, false] {
            let dir = tempfile::tempdir().unwrap();
            let local = local(dir.path());
            let mut b = bundle();
            b.hosts[1].jumps = Vec::new();
            let read = read(Program::Termius, b, &local);
            let mut vault = Vault::open_in_memory().unwrap();
            apply(&mut vault, &local, &read, &only("h2")).unwrap();
            log_in_with(&mut vault, "Termius", an_identity);
            let r = apply(&mut vault, &local, &read, &only("h1")).unwrap();
            assert_eq!(r.hosts, 1);
            assert!(r.without_key.is_empty(), "{:?}", r.without_key);
        }
    }

    #[test]
    fn a_key_alone_that_cannot_be_placed_is_told() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut b = bundle();
        b.hosts[0].incomplete = true;
        let half = super::read(Program::Termius, b, &local);
        let read = super::read(Program::Termius, bundle(), &local);
        let theirs = local.ssh_dir.join("termius-ci-runner");
        let path = "~/.ssh/termius-ci-runner".to_owned();
        for (pointing, completing) in [(false, false), (true, false), (false, true), (true, true)] {
            let mut vault = Vault::open_in_memory().unwrap();
            let first = if completing { &half } else { &read };
            apply(&mut vault, &local, first, &only("h1")).unwrap();
            if pointing {
                change(&mut vault, "bastion", |h| {
                    h.settings.identity_files = Some(vec![path.clone()]);
                });
            }
            fs::create_dir_all(&local.ssh_dir).unwrap();
            fs::write(&theirs, "theirs").unwrap();
            let choice = Choice {
                hosts: if completing {
                    vec!["h1".into()]
                } else {
                    Vec::new()
                },
                ..only_key()
            };
            let r = apply(&mut vault, &local, &read, &choice).unwrap();
            assert_eq!(r.completed, usize::from(completing));
            assert!(r.saved_keys.is_empty());
            assert_eq!(r.without_key, ["bastion"]);
            assert_eq!(named(&vault, "bastion").settings.identity_files, None);
            assert_eq!(fs::read_to_string(&theirs).unwrap(), "theirs");
            fs::remove_file(&theirs).unwrap();
        }
    }

    /// What was missing and its key, at once: one change of one host.
    #[test]
    fn a_host_is_completed_and_given_its_key_at_once() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut vault = Vault::open_in_memory().unwrap();
        let mut b = bundle();
        b.hosts[0].incomplete = true;
        b.hosts[0].keys = Vec::new();
        let half = super::read(Program::Termius, b, &local);
        apply(&mut vault, &local, &half, &only("h1")).unwrap();
        let mut b = bundle();
        b.hosts[0].settings.port = Some(2222);
        let whole = super::read(Program::Termius, b, &local);
        let choice = Choice {
            hosts: vec!["h1".into()],
            ..only_key()
        };
        let r = apply(&mut vault, &local, &whole, &choice).unwrap();
        assert_eq!((r.completed, r.saved_keys.len()), (1, 1));
        let bastion = named(&vault, "bastion");
        assert_eq!(bastion.settings.port, Some(2222));
        assert_eq!(
            bastion.settings.identity_files,
            Some(vec!["~/.ssh/termius-ci-runner".to_owned()])
        );
        assert!(!bastion.imported.unwrap().incomplete());
    }

    #[test]
    fn without_hard_links_the_key_is_copied() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("termius-deploy");
        let no_links =
            |_: &Path, _: &Path| -> io::Result<()> { Err(io::ErrorKind::Unsupported.into()) };
        let staged = |bytes: &[u8]| StagedKey {
            shown: "~/.ssh/termius-deploy".into(),
            files: vec![Aside::write(path.clone(), bytes, For::Me).unwrap()],
        };
        let key = staged(b"the key");
        assert_eq!(key.files[0].put(no_links).unwrap(), key.files[0].private);
        drop(key);
        assert_eq!(names(dir.path()), ["termius-deploy"]);
        assert_eq!(fs::read(&path).unwrap(), b"the key");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(&path).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }

        // Nor does a copy replace what is there.
        let key = staged(b"another");
        assert!(key.files[0].put(no_links).is_err());
        drop(key);
        assert_eq!(names(dir.path()), ["termius-deploy"]);
        assert_eq!(fs::read(&path).unwrap(), b"the key");
    }
    /// Termius's `web`, in `Producción`, as a read that lost its config, its
    /// group's and its identity leaves them; and as they are.
    fn half_and_whole() -> (Bundle, Bundle) {
        let whole = Bundle {
            groups: vec![bundle::Group {
                id: "g1".into(),
                name: "Producción".into(),
                settings: Settings {
                    keepalive_secs: Some(30),
                    ..Settings::default()
                },
                ..Default::default()
            }],
            hosts: vec![
                bundle::Host {
                    id: "h1".into(),
                    label: "web".into(),
                    address: "web.example.com".into(),
                    group: Some("g1".into()),
                    settings: Settings {
                        user: Some("deploy".into()),
                        port: Some(2222),
                        ..Settings::default()
                    },
                    identity: Some("i1".into()),
                    tags: vec!["prod".into()],
                    ..Default::default()
                },
                bundle::Host {
                    id: "h2".into(),
                    label: "db".into(),
                    address: "db.example.com".into(),
                    ..Default::default()
                },
            ],
            identities: vec![bundle::Identity {
                id: "i1".into(),
                label: "deploy".into(),
                user: Some("deploy".into()),
                keys: vec![KeyRef::Path("~/.ssh/id_deploy".into())],
                ..Default::default()
            }],
            ..Default::default()
        };
        let mut half = whole.clone();
        half.groups[0].settings = Settings::default();
        half.groups[0].incomplete = true;
        half.hosts[0].settings = Settings::default();
        half.hosts[0].identity = None;
        half.hosts[0].tags = Vec::new();
        half.hosts[0].incomplete = true;
        half.identities = Vec::new();
        (half, whole)
    }

    /// A change of the user's to a host.
    fn change(vault: &mut Vault, label: &str, with: impl Fn(&mut Host)) {
        let (id, mut host) = {
            let hosts = vault.hosts();
            let (id, h) = hosts.iter().find(|(_, h)| h.label == label).unwrap();
            (*id, (*h).clone())
        };
        with(&mut host);
        let rev = vault.get(id).unwrap().rev;
        vault.update(id, rev, Data::Host(host)).unwrap();
    }

    fn named(vault: &Vault, label: &str) -> Host {
        let hosts = vault.hosts();
        let (_, h) = hosts.iter().find(|(_, h)| h.label == label).unwrap();
        (*h).clone()
    }

    #[test]
    fn a_host_that_came_incomplete_can_be_completed() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut vault = Vault::open_in_memory().unwrap();
        let (half, whole) = half_and_whole();
        let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
        let offered = |vault: &Vault, b: &Bundle| -> Vec<String> {
            let items = preview(vault, &of(b)).items;
            let completes = items.into_iter().filter(|i| i.completes);
            completes.map(|i| i.id).collect()
        };
        assert!(offered(&vault, &half).is_empty());
        let r = apply(&mut vault, &local, &of(&half), &all(&of(&half))).unwrap();
        assert_eq!((r.hosts, r.completed), (2, 0));
        let web = named(&vault, "web");
        assert!(web.imported.unwrap().incomplete());
        assert!(!named(&vault, "db").imported.unwrap().incomplete());

        // As lost as before: there is nothing to gain.
        assert!(offered(&vault, &half).is_empty());
        let r = apply(&mut vault, &local, &of(&half), &all(&of(&half))).unwrap();
        assert_eq!((r.hosts, r.completed, r.skipped), (0, 0, 2));

        // The user puts in what was missing, in their own way, and more.
        change(&mut vault, "web", |h| {
            h.settings.user = Some("ana".into());
            h.settings.term = Some("xterm".into());
            h.address = "10.0.0.5".into();
        });
        assert_eq!(offered(&vault, &whole), ["h1"]);
        let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
        assert_eq!((r.hosts, r.completed, r.skipped), (0, 1, 0));
        assert_eq!((r.groups, r.identities), (0, 1));
        let web = named(&vault, "web");
        assert_eq!(web.settings.port, Some(2222));
        assert_eq!(web.settings.user.as_deref(), Some("ana"));
        assert_eq!(web.settings.term.as_deref(), Some("xterm"));
        assert_eq!(web.address, "10.0.0.5");
        assert_eq!(web.tags, ["prod"]);
        assert!(!web.imported.unwrap().incomplete());
        let identity = vault.identities()[0];
        assert_eq!(web.settings.identity, Some(UseIdentity::Id(identity.0)));
        assert_eq!(identity.1.settings.user.as_deref(), Some("deploy"));
        // Its group too, which is where it takes the rest from.
        let group = vault.group(web.group.unwrap()).unwrap();
        assert_eq!(group.name, "Producción");
        assert_eq!(group.settings.keepalive_secs, Some(30));
        assert!(!group.imported.as_ref().unwrap().incomplete());

        // Once: there is nothing left to complete.
        assert!(offered(&vault, &whole).is_empty());
        let r = apply(&mut vault, &local, &of(&whole), &all(&of(&whole))).unwrap();
        assert_eq!((r.hosts, r.completed, r.skipped), (0, 0, 2));
    }

    /// Whoever has chosen how to log in keeps it, all of it.
    #[test]
    fn completing_a_host_leaves_its_login_alone() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let mut vault = Vault::open_in_memory().unwrap();
        let (half, whole) = half_and_whole();
        let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
        apply(&mut vault, &local, &of(&half), &only("h1")).unwrap();
        let mine = vault
            .create(Data::Identity(Identity {
                label: "mine".into(),
                settings: Settings {
                    user: Some("ana".into()),
                    ..Settings::default()
                },
                ..Identity::default()
            }))
            .unwrap();
        change(&mut vault, "web", |h| {
            h.settings.identity = Some(UseIdentity::Id(mine));
        });
        let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
        assert_eq!((r.completed, r.identities), (1, 0));
        let web = named(&vault, "web");
        assert_eq!(web.settings.port, Some(2222));
        assert_eq!(web.settings.identity, Some(UseIdentity::Id(mine)));
        assert_eq!(web.settings.user, None);
    }

    /// Nor what is set for the whole group: in the host, or in the group
    /// when that is what is completed.
    #[test]
    fn completing_leaves_the_login_of_a_group_alone() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        for (of_the_group, group, an_identity) in [
            (false, "Producción", true),
            (false, "Producción", false),
            (false, "Termius", true),
            (false, "Termius", false),
            (true, "Producción", true),
            (true, "Producción", false),
            (true, "Termius", true),
            (true, "Termius", false),
        ] {
            let (half, mut whole) = half_and_whole();
            if of_the_group {
                whole.groups[0].identity = whole.hosts[0].identity.take();
            }
            let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
            let mut vault = Vault::open_in_memory().unwrap();
            apply(&mut vault, &local, &of(&half), &only("h1")).unwrap();
            log_in_with(&mut vault, group, an_identity);
            let before = login(&vault, "web");
            assert_eq!(before.1, Some(vec!["~/.ssh/mine".to_owned()]));

            let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
            assert_eq!((r.completed, r.identities), (1, 0));
            assert_eq!(login(&vault, "web"), before, "{group}");
            let web = named(&vault, "web");
            assert_eq!(web.settings.port, Some(2222));
            // An identity says the user too; a file does not.
            let user = (!an_identity).then(|| "deploy".to_owned());
            assert_eq!(web.settings.user, user);
            let (_, prod) = group_named(&vault, "Producción");
            assert_eq!(prod.settings.keepalive_secs, Some(30));
        }
    }

    /// One whose group was lost is at the top; completing it puts it where
    /// the program has it, unless the user has put it somewhere else.
    #[test]
    fn a_host_that_lost_its_group_goes_into_it() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let (mut half, whole) = half_and_whole();
        half.groups = Vec::new();
        half.hosts[0].group = None;
        half.hosts[0].unplaced = true;
        let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
        for moved in [false, true] {
            let mut vault = Vault::open_in_memory().unwrap();
            apply(&mut vault, &local, &of(&half), &only("h1")).unwrap();
            let elsewhere = vault
                .create(Data::Group(Group {
                    name: "Mías".into(),
                    ..Group::default()
                }))
                .unwrap();
            if moved {
                change(&mut vault, "web", |h| h.group = Some(elsewhere));
            }
            let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
            assert_eq!((r.completed, r.groups), (1, usize::from(!moved)));
            let group = named(&vault, "web").group.unwrap();
            let name = if moved { "Mías" } else { "Producción" };
            assert_eq!(vault.group(group).unwrap().name, name);
        }
    }

    /// What came knowing where it went is where the user has left it, even
    /// if that is the top: they deleted its group.
    #[test]
    fn completing_does_not_bring_back_a_group_the_user_deleted() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
        let group = |vault: &Vault, name: &str| {
            let groups = vault.groups();
            let (id, g) = groups.iter().find(|(_, g)| g.name == name)?;
            Some((*id, g.parent))
        };
        let (mut half, mut whole) = half_and_whole();

        let mut vault = Vault::open_in_memory().unwrap();
        let r = apply(&mut vault, &local, &of(&half), &only("h1")).unwrap();
        let top = r.group;
        let (production, _) = group(&vault, "Producción").unwrap();
        vault.delete(production).unwrap();
        assert_eq!(named(&vault, "web").group, top);
        let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
        assert_eq!((r.completed, r.groups), (1, 0));
        assert_eq!(named(&vault, "web").group, top);
        assert!(group(&vault, "Producción").is_none());

        // The one its group was in.
        for b in [&mut half, &mut whole] {
            b.groups[0].parent = Some("g0".into());
            b.groups.push(bundle::Group {
                id: "g0".into(),
                name: "Empresa".into(),
                ..Default::default()
            });
        }
        let mut vault = Vault::open_in_memory().unwrap();
        let r = apply(&mut vault, &local, &of(&half), &only("h1")).unwrap();
        let top = r.group;
        let (company, _) = group(&vault, "Empresa").unwrap();
        vault.delete(company).unwrap();
        let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
        assert_eq!((r.completed, r.groups), (1, 0));
        assert!(group(&vault, "Empresa").is_none());
        let (production, parent) = group(&vault, "Producción").unwrap();
        assert_eq!(parent, top);
        assert_eq!(named(&vault, "web").group, Some(production));
    }

    /// The same for a group, which must not end up inside itself.
    #[test]
    fn a_group_that_lost_its_parent_goes_into_it() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let (mut half, mut whole) = half_and_whole();
        whole.groups.push(bundle::Group {
            id: "g0".into(),
            name: "Empresa".into(),
            ..Default::default()
        });
        whole.groups[0].parent = Some("g0".into());
        whole.hosts[1].group = Some("g0".into());
        half.groups = whole.groups.clone();
        half.groups[0].parent = None;
        half.groups[0].incomplete = true;
        half.groups[0].unplaced = true;
        half.hosts[1].group = Some("g0".into());
        let of = |b: &Bundle| read(Program::Termius, b.clone(), &local);
        for inside in [false, true] {
            let mut vault = Vault::open_in_memory().unwrap();
            apply(&mut vault, &local, &of(&half), &all(&of(&half))).unwrap();
            let group = |vault: &Vault, name: &str| {
                let groups = vault.groups();
                let (id, g) = groups.iter().find(|(_, g)| g.name == name).unwrap();
                (*id, (*g).clone())
            };
            let (production, _) = group(&vault, "Producción");
            let (company, mut g) = group(&vault, "Empresa");
            if inside {
                g.parent = Some(production);
                vault.update(company, 1, Data::Group(g)).unwrap();
            }
            let r = apply(&mut vault, &local, &of(&whole), &only("h1")).unwrap();
            assert_eq!(r.completed, 1);
            let top = r.group.unwrap();
            let parent = group(&vault, "Producción").1.parent;
            assert_eq!(parent, Some(if inside { top } else { company }));
        }
    }

    /// How long it takes is said, past the capture, and not required: it
    /// depends on who runs it.
    #[test]
    fn a_big_inventory_is_previewed_and_imported() {
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        for size in [2_000, 5_000] {
            let numbers = 0..size;
            let b = Bundle {
                groups: (0..100)
                    .map(|g| bundle::Group {
                        id: format!("g{g}"),
                        name: format!("Sede {g}"),
                        ..Default::default()
                    })
                    .collect(),
                hosts: numbers
                    .clone()
                    .map(|n| bundle::Host {
                        id: format!("id:{n}|local:{n}"),
                        label: format!("web-{n}"),
                        address: format!("web-{n}.example.com"),
                        group: Some(format!("g{}", n % 100)),
                        ..Default::default()
                    })
                    .collect(),
                tunnels: numbers
                    .map(|n| Tunnel {
                        host: format!("id:{n}|local:{n}"),
                        label: format!("SOCKS {n}"),
                        kind: ForwardKind::Dynamic,
                        listen_address: None,
                        listen_port: 1080,
                        dest_host: None,
                        dest_port: None,
                        autostart: false,
                    })
                    .collect(),
                ..Default::default()
            };
            let read = read(Program::Termius, b, &local);
            let mut vault = Vault::open_in_memory().unwrap();
            let clock = std::time::Instant::now();
            let first = preview(&vault, &read);
            let previewed = clock.elapsed();
            assert_eq!(first.new_tunnels, size);
            let report = apply(&mut vault, &local, &read, &all(&read)).unwrap();
            let applied = clock.elapsed() - previewed;
            assert_eq!((report.hosts, report.tunnels), (size, size));
            let clock = std::time::Instant::now();
            let again = preview(&vault, &read);
            let known = clock.elapsed();
            assert_eq!(again.new_tunnels, 0);
            assert!(again.items.iter().all(|i| i.existing));
            let _ = writeln!(
                io::stderr(),
                "{size} hosts: preview {previewed:?}, import {applied:?}, preview again {known:?}"
            );
        }
    }

    /// As each program writes them, the sessions of someone who imported
    /// them, added a tunnel there and imports them again.
    #[test]
    fn every_importer_brings_a_new_tunnel_the_second_time() {
        fn each(ports: &[u16], one: impl Fn(u16) -> String, between: &str) -> String {
            let all: Vec<_> = ports.iter().map(|p| one(*p)).collect();
            all.join(between)
        }
        fn reg(ports: &[u16]) -> String {
            format!(
                "Windows Registry Editor Version 5.00\r\n\r\n[HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\web]\r\n\"HostName\"=\"web.example.com\"\r\n\"PortForwardings\"=\"{}\"\r\n",
                each(ports, |p| format!("D{p}"), ",")
            )
        }
        fn kitty(ports: &[u16]) -> String {
            let ports = each(ports, |p| format!("D{p}"), ",");
            format!("HostName\\web.example.com\\\nPortForwardings\\{ports}\\\n")
        }
        fn securecrt(ports: &[u16]) -> String {
            format!(
                "S:\"Hostname\"=web.example.com\r\nS:\"Protocol Name\"=SSH2\r\nZ:\"Port Forward Table V2\"={:08x}\r\n{}",
                ports.len(),
                each(ports, |p| format!(" proxy|{p}|1|socks,|0||\r\n"), "")
            )
        }
        fn securecrt_xml(ports: &[u16]) -> String {
            format!(
                "<?xml version=\"1.0\"?><VanDyke version=\"3.0\"><key name=\"Sessions\"><key name=\"web\"><string name=\"Hostname\">web.example.com</string><array name=\"Port Forward Table V2\">{}</array></key></key></VanDyke>",
                each(
                    ports,
                    |p| format!("<string>proxy|{p}|1|socks,|0||</string>"),
                    ""
                )
            )
        }
        fn tabby(ports: &[u16]) -> String {
            format!(
                "version: 8\nprofiles:\n  - id: ssh:custom:web:1\n    type: ssh\n    name: web\n    options:\n      host: web.example.com\n      forwardedPorts: [{}]\n",
                each(ports, |p| format!("{{type: Dynamic, port: {p}}}"), ", ")
            )
        }
        /// What a program writes for a server with these tunnels.
        type Written = fn(&[u16]) -> String;
        let written: [(&str, &str, Written); 5] = [
            ("putty.reg", "", reg),
            ("kitty", "Sessions/Prod/web", kitty),
            ("securecrt", "Sessions/Prod/web.ini", securecrt),
            ("securecrt.xml", "", securecrt_xml),
            ("config.yaml", "", tabby),
        ];
        let dir = tempfile::tempdir().unwrap();
        let local = local(dir.path());
        let from_text = |name: &str, inside: &str, text: String| {
            let path = dir.path().join(name);
            let file = if inside.is_empty() {
                path.clone()
            } else {
                path.join(inside)
            };
            fs::create_dir_all(file.parent().unwrap()).unwrap();
            fs::write(file, text).unwrap();
            read_file(&path, &local)
        };
        // Termius's has no text of its own: from what its reader gives.
        let termius = |ports: &[u16]| {
            let mut b = bundle();
            b.hosts.truncate(1);
            b.snippets.clear();
            b.tunnels = ports
                .iter()
                .map(|p| Tunnel {
                    host: "h1".into(),
                    label: format!("SOCKS {p}"),
                    kind: ForwardKind::Dynamic,
                    listen_address: None,
                    listen_port: *p,
                    dest_host: None,
                    dest_port: None,
                    autostart: false,
                })
                .collect();
            read(Program::Termius, b, &local)
        };
        let mut all_reads = vec![("termius", termius(&[1111]), termius(&[1111, 2222]))];
        for (name, inside, text) in written {
            let first = from_text(name, inside, text(&[1111]));
            let second = from_text(name, inside, text(&[1111, 2222]));
            all_reads.push((name, first, second));
        }
        for (name, first, second) in all_reads {
            let mut vault = Vault::open_in_memory().unwrap();
            let r = apply(&mut vault, &local, &first, &all(&first)).unwrap();
            assert_eq!((r.hosts, r.tunnels), (1, 1), "{name}");

            let p = preview(&vault, &second);
            let host = p.items.iter().find(|i| !i.is_group).unwrap();
            assert!(host.existing, "{name}");
            assert_eq!((host.tunnels, p.new_tunnels), (1, 1), "{name}");
            let r = apply(&mut vault, &local, &second, &all(&second)).unwrap();
            assert_eq!((r.hosts, r.groups, r.tunnels), (0, 0, 1), "{name}");
            assert_eq!(vault.hosts().len(), 1, "{name}");
            let mut ports: Vec<_> = vault
                .port_forwards()
                .iter()
                .map(|(_, f)| f.listen_port)
                .collect();
            ports.sort_unstable();
            assert_eq!(ports, [1111, 2222], "{name}");

            assert_eq!(preview(&vault, &second).new_tunnels, 0, "{name}");
            let r = apply(&mut vault, &local, &second, &all(&second)).unwrap();
            assert_eq!((r.hosts, r.tunnels), (0, 0), "{name}");
        }
    }
}
