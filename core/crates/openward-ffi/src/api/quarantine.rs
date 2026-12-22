//! What did not open with the vault and was set aside: which it is, and
//! what to do with it. Never what it holds.
use super::{app::OpenWard, vault::VaultError};
use openward_app::protected::Damage;
use openward_app::quarantine::{Place, SetAside};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QuarantineKind {
    /// A record of the vault: a host, a key, a trusted host key… its type
    /// is not known.
    Record,
    /// A file of the commands' history, the recent places or the tabs to
    /// open again.
    History,
    Recent,
    Tabs,
    /// A session's log, with its recording.
    Recording,
    /// The logs' folder: there may be more than the ones listed.
    Recordings,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DamageKind {
    /// Changed since it was written, or not written with this vault's key.
    Unauthenticated,
    /// A recording whose `.key` file is gone.
    MissingKey,
    Malformed,
    /// A link, a folder or too large a file where a document should be.
    Refused,
    /// It is from before the vault was encrypted, and still is in the clear.
    Unsealed,
    Unreadable,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QuarantineView {
    /// For `discard_quarantine`.
    pub key: String,
    pub kind: QuarantineKind,
    pub damage: DamageKind,
    /// How to tell it from the others: the item's or the session's id, or
    /// the file's name. Empty if not even that is known.
    pub name: String,
}

impl From<SetAside> for QuarantineView {
    fn from(a: SetAside) -> Self {
        let key = a.place.key();
        let (kind, name) = match a.place {
            Place::Row { id, .. } => (
                QuarantineKind::Record,
                id.map(|id| id.to_string()).unwrap_or_default(),
            ),
            Place::Document(file) => (
                match file.split('.').next() {
                    Some("history") => QuarantineKind::History,
                    Some("recent") => QuarantineKind::Recent,
                    _ => QuarantineKind::Tabs,
                },
                file,
            ),
            Place::Recording(id) => (QuarantineKind::Recording, id),
            Place::Recordings => (QuarantineKind::Recordings, String::new()),
        };
        Self {
            key,
            kind,
            damage: match a.damage {
                Damage::Unauthenticated => DamageKind::Unauthenticated,
                Damage::MissingKey => DamageKind::MissingKey,
                Damage::Malformed => DamageKind::Malformed,
                Damage::Refused => DamageKind::Refused,
                Damage::Unsealed => DamageKind::Unsealed,
                Damage::Unreadable => DamageKind::Unreadable,
            },
            name,
        }
    }
}

fn views(found: Vec<SetAside>) -> Vec<QuarantineView> {
    found.into_iter().map(Into::into).collect()
}

impl OpenWard {
    /// What is set aside now; it fails while the vault is locked.
    pub fn quarantine(&self) -> Result<Vec<QuarantineView>, VaultError> {
        Ok(views(self.app.quarantine()?))
    }

    /// Reads it all again. Returns what is still set aside.
    pub fn retry_quarantine(&self) -> Result<Vec<QuarantineView>, VaultError> {
        Ok(views(self.app.retry_quarantine()?))
    }

    /// Deletes for good what `keys` name, unless it opens by now. Returns
    /// what is still set aside.
    pub fn discard_quarantine(&self, keys: Vec<String>) -> Result<Vec<QuarantineView>, VaultError> {
        Ok(views(self.app.discard_quarantine(&keys)?))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_view_names_what_it_is_and_never_a_file_outside() {
        let view = |place| {
            QuarantineView::from(SetAside {
                place,
                damage: Damage::Unreadable,
            })
        };
        let row = view(Place::Row { row: 7, id: None });
        assert_eq!((row.key.as_str(), row.name.as_str()), ("row:7", ""));
        for (file, kind) in [
            ("history.json", QuarantineKind::History),
            ("recent.json.bad", QuarantineKind::Recent),
            ("ssh_sessions.json.tmp", QuarantineKind::Tabs),
        ] {
            let v = view(Place::Document(file.into()));
            assert_eq!((v.kind, v.name.as_str()), (kind, file));
        }
    }
}
