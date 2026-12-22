//! What did not open and was set aside when the vault was unlocked: rows
//! of the vault, local documents and session recordings
//! (spec/vault-sqlite-v2.md, spec/protected-local-v1.md).
//!
//! The rest works. These stay on disk as they are until the user asks to
//! read them again or to discard them, one by one or all.

use std::str::FromStr;

use crate::protected::Damage;
use crate::vault::proto::ItemId;
use crate::vault::{self, Error};
use crate::{App, connect::lock};

/// Something set aside.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Place {
    /// A row of the vault, by its number, and the item it is filed as.
    Row { row: i64, id: Option<ItemId> },
    /// A file of a local document (`history.json`).
    Document(String),
    /// A session's files, by its id.
    Recording(String),
    /// The recordings' folder, that could not be read whole.
    Recordings,
}

impl Place {
    /// Names it for [`App::discard_quarantine`], and nothing else.
    pub fn key(&self) -> String {
        match self {
            Self::Row { row, .. } => format!("row:{row}"),
            Self::Document(file) => format!("document:{file}"),
            Self::Recording(id) => format!("recording:{id}"),
            Self::Recordings => "recordings".into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SetAside {
    pub place: Place,
    pub damage: Damage,
}

impl App {
    /// Everything that is set aside now; the vault's rows first.
    pub fn quarantine(&self) -> vault::Result<Vec<SetAside>> {
        let gate = self.security().gate();
        let _permission = gate.read()?;
        Ok(self.set_aside())
    }

    /// With the access lease held by the caller.
    fn set_aside(&self) -> Vec<SetAside> {
        let mut found: Vec<SetAside> = lock(&self.vault)
            .set_aside()
            .iter()
            .map(|a| SetAside {
                place: Place::Row {
                    row: a.row,
                    id: a.id,
                },
                damage: match a.damage {
                    vault::Damage::Malformed => Damage::Malformed,
                    vault::Damage::Unauthenticated => Damage::Unauthenticated,
                },
            })
            .collect();
        let documents = self.protected.set_aside().into_iter();
        found.extend(documents.map(|(file, damage)| SetAside {
            place: Place::Document(file),
            damage,
        }));
        found.extend(self.logs.folder_damage().map(|damage| SetAside {
            place: Place::Recordings,
            damage,
        }));
        let recordings = self.logs.set_aside().into_iter();
        found.extend(recordings.map(|(id, damage)| SetAside {
            place: Place::Recording(id),
            damage,
        }));
        found
    }

    /// Reads it all again; what opens is back at once. Returns what is
    /// still set aside.
    pub fn retry_quarantine(&self) -> vault::Result<Vec<SetAside>> {
        let gate = self.security().gate();
        let _permission = gate.read()?;
        lock(&self.vault).retry_set_aside()?;
        self.protected.retry_set_aside();
        self.logs.retry_set_aside();
        Ok(self.set_aside())
    }

    /// Deletes for good what `keys` name, if it is still damaged when it is
    /// read once more. What cannot be deleted stays, and is the error, once
    /// the rest is gone.
    pub fn discard_quarantine(&self, keys: &[String]) -> vault::Result<Vec<SetAside>> {
        self.retry_quarantine()?;
        let gate = self.security().gate();
        let _permission = gate.read()?;
        let rows: Vec<i64> = keys
            .iter()
            .filter_map(|k| i64::from_str(k.strip_prefix("row:")?).ok())
            .collect();
        if !rows.is_empty() {
            lock(&self.vault).discard_set_aside(&rows)?;
        }
        let mut result = Ok(());
        for key in keys {
            let gone = if let Some(file) = key.strip_prefix("document:") {
                self.protected.discard_set_aside(file)
            } else if let Some(id) = key.strip_prefix("recording:") {
                self.logs.discard_set_aside(id)
            } else {
                continue;
            };
            result = result.and(gone.map(drop));
        }
        result.map_err(Error::from)?;
        Ok(self.set_aside())
    }
}

#[cfg(test)]
mod tests;
