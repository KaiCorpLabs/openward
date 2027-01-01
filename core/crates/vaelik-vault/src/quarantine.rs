//! Rows that do not open (spec/vault-sqlite-v2.md, «Rows set aside»).
//!
//! Once the header and the private metadata authenticate, the keys are the
//! right ones: a row that does not open is damage of its own, and must not
//! take the others with it. It is set aside: not decrypted, not deleted,
//! not rewritten, until the user asks to try again or to discard it.
//!
//! What it held is not known, so nothing is assumed of it. Whatever refers
//! to it fails with [`Error::SetAside`] rather than going on without it,
//! and [`Vault::host_keys_in_doubt`] says that a trusted or revoked host key
//! may be missing.

use std::collections::{HashMap, HashSet};

use vaelik_proto::{Body, Data, DecodeError, Item, ItemId, Jump, Route, Settings, UseIdentity};

use crate::{Error, Result, Vault, now_ms, store};

/// Why a row was set aside.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Damage {
    /// It is not an item as this format writes them.
    Malformed,
    /// It has the shape of one, but this vault's key did not write it, or
    /// not for that place.
    Unauthenticated,
}

/// Why a host key trusted or revoked may be missing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Doubt {
    /// Some row was set aside.
    Damage,
    /// A newer version wrote some row, and this one cannot tell what it is.
    NewerVersion,
}

/// A row set aside. Only what the database says of it: nothing it holds.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SetAside {
    /// Its number in the table: the item id may be what is damaged.
    pub row: i64,
    /// The item it is filed as, when that much can be read.
    pub id: Option<ItemId>,
    pub bytes: u64,
    pub damage: Damage,
}

/// What a row turns out to be.
enum Read {
    Item(Box<Item>),
    /// Of a type of a newer version: it stays as it is.
    Unsupported(ItemId),
    /// Authentic, but not even its type can be told.
    Unknown(ItemId),
    SetAside(SetAside),
}

/// Every row of the vault, read.
#[derive(Default)]
pub(crate) struct Index {
    pub items: HashMap<ItemId, Item>,
    /// What a newer version wrote.
    pub newer: HashSet<ItemId>,
    /// Those of them whose type cannot be told either.
    pub unknown: usize,
    pub aside: Vec<SetAside>,
}

impl Index {
    pub(crate) fn load(store: &mut store::Store) -> Result<Self> {
        let mut index = Self::default();
        for row in store.rows()? {
            index.add(read(store, row)?);
        }
        Ok(index)
    }

    fn add(&mut self, read: Read) {
        match read {
            Read::Item(item) => {
                self.items.insert(item.id, *item);
            }
            Read::Unsupported(id) => {
                self.newer.insert(id);
            }
            Read::Unknown(id) => {
                self.newer.insert(id);
                self.unknown += 1;
            }
            Read::SetAside(row) => self.aside.push(row),
        }
    }
}

/// Reads one row. An error is the vault's (locked), never the row's.
fn read(store: &mut store::Store, row: store::Row) -> Result<Read> {
    let aside = |damage| {
        Ok(Read::SetAside(SetAside {
            row: row.row,
            id: row.id,
            bytes: row.bytes,
            damage,
        }))
    };
    let (Some(id), true) = (row.id, row.filed) else {
        return aside(Damage::Malformed);
    };
    let Some(envelope) = &row.envelope else {
        return aside(Damage::Malformed);
    };
    let body = match store.body(id, envelope) {
        // Authentic: what this version cannot decode, a newer one wrote.
        Ok(Some(clear)) => match Body::from_cbor(&clear) {
            Ok(body) => body,
            Err(_) => return Ok(Read::Unknown(id)),
        },
        Ok(None) => match vaelik_proto::envelope::open(envelope) {
            Ok(body) => body,
            Err(DecodeError::Version(_)) => return Ok(Read::Unknown(id)),
            Err(DecodeError::Cbor(_)) => {
                let newer = vaelik_crypto::plaintext::legacy_body(envelope)
                    .is_ok_and(|raw| ciborium::from_reader::<AnyMap, _>(raw).is_ok());
                if newer {
                    return Ok(Read::Unknown(id));
                }
                return aside(Damage::Malformed);
            }
        },
        Err(Error::Locked) => return Err(Error::Locked),
        Err(Error::Crypto(vaelik_crypto::Error::Encoding | vaelik_crypto::Error::Limit)) => {
            return aside(Damage::Malformed);
        }
        Err(_) => return aside(Damage::Unauthenticated),
    };
    if body.data == Data::Unsupported {
        return Ok(Read::Unsupported(id));
    }
    Ok(Read::Item(Box::new(Item {
        id,
        rev: row.rev,
        body,
    })))
}

/// Any CBOR map: what every body is, whatever version wrote it.
type AnyMap = std::collections::BTreeMap<String, serde::de::IgnoredAny>;

/// The items `data` needs to exist.
pub(crate) fn references(data: &Data) -> Vec<ItemId> {
    fn of(settings: &Settings, out: &mut Vec<ItemId>) {
        if let Some(UseIdentity::Id(id)) = settings.identity {
            out.push(id);
        }
        if let Some(Route::Jump(jumps)) = &settings.route {
            out.extend(jumps.iter().filter_map(|j| match j {
                Jump::Host(id) => Some(*id),
                _ => None,
            }));
        }
    }
    let mut out = Vec::new();
    match data {
        Data::Host(h) => {
            out.extend(h.group);
            of(&h.settings, &mut out);
        }
        Data::Group(g) => {
            out.extend(g.parent);
            of(&g.settings, &mut out);
        }
        Data::PortForward(f) => out.push(f.host),
        _ => {}
    }
    out
}

impl Vault {
    /// The rows set aside, in the order they are stored.
    pub fn set_aside(&self) -> &[SetAside] {
        &self.aside
    }

    pub(crate) fn is_set_aside(&self, id: ItemId) -> bool {
        self.aside.iter().any(|a| a.id == Some(id))
    }

    /// Why some row could be a host key trusted or revoked, and cannot be
    /// read: a host that looks new may be one whose key changed.
    pub fn host_keys_in_doubt(&self) -> Option<Doubt> {
        if !self.aside.is_empty() {
            Some(Doubt::Damage)
        } else if self.unknown > 0 {
            Some(Doubt::NewerVersion)
        } else {
            None
        }
    }

    /// Reads the rows set aside again; returns how many opened.
    pub fn retry_set_aside(&mut self) -> Result<usize> {
        if self.is_locked() {
            return Err(Error::Locked);
        }
        let mut index = Index::default();
        for row in &self.aside {
            if let Some(row) = self.store.row(row.row)? {
                index.add(read(&mut self.store, row)?);
            }
        }
        let opened = index.items.len() + index.newer.len();
        self.items.extend(index.items);
        self.newer.extend(index.newer);
        self.unknown += index.unknown;
        self.aside = index.aside;
        if opened > 0 {
            self.changed();
        }
        Ok(opened)
    }

    /// Deletes for good the rows set aside that `rows` names; returns how
    /// many went. One that opens by now is kept, and read again.
    ///
    /// What was filed under a discarded item is left as if it had been
    /// deleted: hosts and groups go up to the top level and back to
    /// inheriting their identity, a host's tunnels go with it. If a row did
    /// not even say what it was, so is whatever is nowhere now: what a newer
    /// version wrote is somewhere, and only cannot be read here. A route that
    /// jumps through it stays as it is, and fails: going straight to the
    /// target instead is not for us to choose.
    pub fn discard_set_aside(&mut self, rows: &[i64]) -> Result<usize> {
        self.retry_set_aside()?;
        let gone: Vec<SetAside> = self
            .aside
            .iter()
            .filter(|a| rows.contains(&a.row))
            .cloned()
            .collect();
        if gone.is_empty() {
            return Ok(0);
        }
        let unnamed = gone.iter().any(|a| a.id.is_none());
        let lost =
            |id: ItemId| gone.iter().any(|a| a.id == Some(id)) || (unnamed && !self.taken(id));
        let now = now_ms();
        let (mut moved, mut deleted) = (Vec::new(), Vec::new());
        for item in self.items.values() {
            let mut next = item.clone();
            let settings = match &mut next.body.data {
                Data::Host(h) => {
                    h.group = h.group.filter(|g| !lost(*g));
                    &mut h.settings
                }
                Data::Group(g) => {
                    g.parent = g.parent.filter(|p| !lost(*p));
                    &mut g.settings
                }
                Data::PortForward(f) => {
                    if lost(f.host) {
                        deleted.push(item.id);
                    }
                    continue;
                }
                _ => continue,
            };
            if matches!(settings.identity, Some(UseIdentity::Id(id)) if lost(id)) {
                settings.identity = None;
            }
            if next != *item {
                next.rev += 1;
                next.body.modified = now;
                moved.push(next);
            }
        }
        let numbers: Vec<i64> = gone.iter().map(|a| a.row).collect();
        self.store.write_and_discard(&moved, &deleted, &numbers)?;
        self.aside.retain(|a| !numbers.contains(&a.row));
        // It could name what is discarded: it does not come back.
        self.last_deleted = None;
        for id in deleted {
            self.items.remove(&id);
        }
        for item in moved {
            self.items.insert(item.id, item);
        }
        self.changed();
        Ok(numbers.len())
    }
}

#[cfg(test)]
mod tests;
