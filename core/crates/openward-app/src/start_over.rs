//! Starting again with an empty vault. What there is goes, whole, to a folder
//! of its own in the data directory: nothing is opened, changed or deleted.
//!
//! It is asked for while the app runs and done the next time it opens, before
//! anything holds these files: until then the vault, its recordings and the
//! sessions being kept have them open.

use std::{
    fs, io,
    path::{Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use crate::{App, protected, vault};

/// Holds the name of the folder to set the vault aside in.
const REQUEST: &str = "start-over";
const PREVIOUS: &str = "previous-";

/// A vault that was set aside. It opens as any other data directory.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Previous {
    pub name: String,
    pub path: PathBuf,
    /// When it was asked for, in seconds since 1970.
    pub at: u64,
}

/// What belongs to one vault: its keys open these files and no others. The
/// settings of the app and the lock stay.
fn files() -> impl Iterator<Item = String> {
    ["logs"]
        .into_iter()
        .map(str::to_owned)
        .chain(protected::document_files())
        .chain(["-journal", "-wal", "-shm", ""].map(|suffix| format!("vault.db{suffix}")))
}

fn at(name: &str) -> Option<u64> {
    let digits = name.strip_prefix(PREVIOUS)?;
    (digits.len() <= 20 && digits.bytes().all(|b| b.is_ascii_digit()))
        .then(|| digits.parse().ok())
        .flatten()
}
fn there(path: &Path) -> io::Result<bool> {
    match fs::symlink_metadata(path) {
        Ok(_) => Ok(true),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(e),
    }
}
fn sync(dir: &Path) -> io::Result<()> {
    #[cfg(unix)]
    fs::File::open(dir)?.sync_all()?;
    #[cfg(not(unix))]
    let _ = dir;
    Ok(())
}
fn requested(data: &Path) -> io::Result<Option<String>> {
    match fs::read(data.join(REQUEST)) {
        Ok(name) => Ok(Some(String::from_utf8(name).unwrap_or_default())),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e),
    }
}
fn withdraw(data: &Path) -> io::Result<()> {
    match fs::remove_file(data.join(REQUEST)) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
        _ => sync(data),
    }
}

/// Every file to the folder it is set aside in. What is there already stops
/// it, and is never replaced.
fn set_aside(data: &Path, aside: &Path) -> io::Result<()> {
    for name in files() {
        let (from, to) = (data.join(&name), aside.join(&name));
        if !there(&from)? {
            continue;
        }
        if there(&to)? {
            return Err(io::Error::new(
                io::ErrorKind::AlreadyExists,
                format!("{name} is in both folders"),
            ));
        }
        fs::rename(from, to)?;
    }
    sync(aside)?;
    sync(data)
}
/// The way back. What is in both places never left the first.
fn put_back(data: &Path, aside: &Path) -> io::Result<()> {
    for name in files() {
        let (from, to) = (aside.join(&name), data.join(&name));
        if there(&from)? && !there(&to)? {
            fs::rename(from, to)?;
        }
    }
    // Only if nothing else was in it.
    let _ = fs::remove_dir(aside);
    sync(data)
}

/// Does what was asked for, if it was. An interruption goes on the next time;
/// a failure puts everything back, so the vault opens as it was.
pub(crate) fn apply(data: &Path) -> vault::Result<()> {
    let Some(name) = requested(data)? else {
        return Ok(());
    };
    if at(&name).is_none() {
        // Not ours: it must neither name a path nor keep the app closed.
        return Ok(withdraw(data)?);
    }
    let _held = vault::hold(&data.join("vault.db"))?;
    let aside = data.join(name);
    let moved = private_dir(&aside).and_then(|()| set_aside(data, &aside));
    if let Err(error) = moved {
        put_back(data, &aside)?;
        withdraw(data)?;
        return Err(error.into());
    }
    Ok(withdraw(data)?)
}
fn private_dir(path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    let made = {
        use std::os::unix::fs::DirBuilderExt;
        fs::DirBuilder::new().mode(0o700).create(path)
    };
    #[cfg(not(unix))]
    let made = fs::create_dir(path);
    match made {
        // Interrupted before.
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
            if fs::symlink_metadata(path)?.is_dir() {
                Ok(())
            } else {
                Err(e)
            }
        }
        done => done,
    }
}

impl App {
    /// The next time the app opens, it does so with an empty vault, and this
    /// one is set aside.
    pub fn start_over(&self) -> vault::Result<()> {
        // Held, so that it is not locked half way.
        let gate = self.security().gate();
        let _access = gate.read()?;
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or(Duration::ZERO)
            .as_secs();
        let mut file = tempfile::NamedTempFile::new_in(&self.data_dir)?;
        io::Write::write_all(&mut file, format!("{PREVIOUS}{now}").as_bytes())?;
        file.as_file().sync_all()?;
        file.into_temp_path()
            .persist(self.data_dir.join(REQUEST))
            .map_err(|e| e.error)?;
        Ok(sync(&self.data_dir)?)
    }
    pub fn starts_over(&self) -> bool {
        matches!(requested(&self.data_dir), Ok(Some(name)) if at(&name).is_some())
    }
    pub fn cancel_start_over(&self) -> vault::Result<()> {
        Ok(withdraw(&self.data_dir)?)
    }
    /// The vaults that were set aside, the last one first.
    pub fn previous_vaults(&self) -> Vec<Previous> {
        let mut out: Vec<_> = fs::read_dir(&self.data_dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|entry| entry.file_type().is_ok_and(|t| t.is_dir()))
            .filter_map(|entry| {
                let name = entry.file_name().into_string().ok()?;
                Some(Previous {
                    at: at(&name)?,
                    path: entry.path(),
                    name,
                })
            })
            .collect();
        out.sort_by_key(|p| std::cmp::Reverse(p.at));
        out
    }
    /// Deletes one of [`Self::previous_vaults`] for good.
    pub fn delete_previous_vault(&self, name: &str) -> vault::Result<()> {
        let gate = self.security().gate();
        let _access = gate.read()?;
        let previous = self
            .previous_vaults()
            .into_iter()
            .find(|p| p.name == name)
            .ok_or(vault::Error::Invalid("no such vault was set aside"))?;
        fs::remove_dir_all(previous.path)?;
        Ok(sync(&self.data_dir)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        Local,
        vault::{
            Vault,
            proto::{Data, Host},
        },
    };
    use openward_crypto::{password::KdfParams, unlock::RecoveryKit};
    use zeroize::Zeroizing;

    const PASSWORD: &[u8] = b"Public start over password";

    fn open(data: &Path) -> anyhow::Result<App> {
        App::open_as(
            data,
            Local {
                home: data.into(),
                user: "fixture".into(),
                ssh_dir: data.join("ssh"),
                system_ssh_dir: data.join("system"),
                agent: None,
            },
        )
    }
    /// A data directory with a host, a document and the app's settings.
    fn used(data: &Path) -> App {
        fs::create_dir(data).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(data, fs::Permissions::from_mode(0o700)).unwrap();
        }
        let path = data.join("vault.db");
        let mut vault = Vault::open(&path).unwrap();
        vault
            .create(Data::Host(Host {
                label: "before".into(),
                address: "before.invalid".into(),
                ..Default::default()
            }))
            .unwrap();
        drop(vault);
        drop(
            Vault::migrate_with_recovery(
                &path,
                PASSWORD,
                KdfParams::new(65536, 1).unwrap(),
                &RecoveryKit::from_secret(Zeroizing::new([42; 32])),
            )
            .unwrap(),
        );
        fs::write(data.join("settings.json"), "{}").unwrap();
        let app = open(data).unwrap();
        app.security().unlock(PASSWORD).unwrap();
        app.protected()
            .write_document("history", r#"["ls"]"#)
            .unwrap();
        app
    }
    fn is_before(app: &App) {
        app.security().unlock(PASSWORD).unwrap();
        assert_eq!(app.vault().hosts()[0].1.label, "before");
        assert!(app.protected().set_aside().is_empty());
        assert_eq!(
            app.protected()
                .document("history")
                .unwrap()
                .unwrap()
                .as_str(),
            r#"["ls"]"#
        );
    }

    #[test]
    fn the_vault_is_set_aside_whole_and_the_next_one_is_empty() {
        let dir = tempfile::tempdir().unwrap();
        let data = dir.path().join("data");
        let app = used(&data);
        app.start_over().unwrap();
        assert!(app.starts_over());
        // Nothing yet, and it can be called off.
        assert_eq!(app.vault().hosts().len(), 1);
        app.cancel_start_over().unwrap();
        assert!(!app.starts_over());
        drop(app);
        let app = open(&data).unwrap();
        is_before(&app);
        assert!(app.previous_vaults().is_empty());
        app.start_over().unwrap();
        // Another OpenWard cannot do it while this one has it open.
        assert!(open(&data).is_err());
        assert!(app.starts_over());
        drop(app);

        let app = open(&data).unwrap();
        assert!(!app.starts_over());
        assert_eq!(
            app.security().status().phase,
            crate::security::Phase::Legacy
        );
        assert!(app.vault().hosts().is_empty());
        assert!(app.protected().document("history").unwrap().is_none());
        assert!(data.join("settings.json").exists());
        let previous = app.previous_vaults();
        assert_eq!(previous.len(), 1);
        drop(app);

        // What was set aside is a data directory like any other.
        let before = open(&previous[0].path).unwrap();
        is_before(&before);
        drop(before);
        let app = open(&data).unwrap();
        assert!(app.delete_previous_vault("../data").is_err());
        assert!(app.delete_previous_vault("logs").is_err());
        app.delete_previous_vault(&previous[0].name).unwrap();
        assert!(app.previous_vaults().is_empty());
        assert!(!previous[0].path.exists());
        assert!(data.join("vault.db").exists());
    }

    #[test]
    fn an_interruption_goes_on_and_a_failure_puts_everything_back() {
        let dir = tempfile::tempdir().unwrap();
        let data = dir.path().join("data");
        let app = used(&data);
        app.start_over().unwrap();
        drop(app);
        let name = requested(&data).unwrap().unwrap();
        let aside = data.join(&name);

        // Something is in the way of the last file to move.
        fs::create_dir(&aside).unwrap();
        fs::write(aside.join("vault.db"), "in the way").unwrap();
        assert!(open(&data).is_err());
        assert!(!data.join(REQUEST).exists());
        assert_eq!(fs::read(aside.join("vault.db")).unwrap(), b"in the way");
        fs::remove_dir_all(&aside).unwrap();
        let app = open(&data).unwrap();
        is_before(&app);
        app.start_over().unwrap();
        drop(app);

        // The power went half way.
        let aside = data.join(requested(&data).unwrap().unwrap());
        fs::create_dir(&aside).unwrap();
        fs::rename(data.join("history.json"), aside.join("history.json")).unwrap();
        let app = open(&data).unwrap();
        assert!(app.vault().hosts().is_empty());
        drop(app);
        is_before(&open(&aside).unwrap());
    }

    #[test]
    fn a_request_that_is_not_ours_moves_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let data = dir.path().join("data");
        drop(used(&data));
        for name in ["", "../outside", "previous-", "previous-1/../../outside"] {
            fs::write(data.join(REQUEST), name).unwrap();
            is_before(&open(&data).unwrap());
            assert!(!data.join(REQUEST).exists());
        }
        assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 1);
    }
}
