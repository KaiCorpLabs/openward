//! The folders a job makes, private until all they hold is copied.

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use super::{Note, OnConflict, download_existing, lock};
use crate::entry::Entry;
use crate::modes::{Kept, Modes};
use crate::remote::Remote;
use crate::transfer_local::{LocalDirectory, LocalRoot};
use crate::{Error, Result};

/// Directory creation completes even if its waiting run is paused. Ownership
/// and final metadata survive into the next run; existing folders are never
/// enrolled for chmod. Only a completed tree can publish final permissions.
#[derive(Default)]
pub(super) struct Directories {
    made: Mutex<BTreeMap<usize, Arc<CreatedDirectory>>>,
    local: Mutex<HashMap<(u64, u64), Arc<CreatedDirectory>>>,
    pub(super) work: Mutex<HashMap<usize, tokio::sync::watch::Receiver<Option<Result<bool>>>>>,
    /// A folder made here showed that its disk keeps no permissions.
    without_modes: AtomicBool,
}

pub(super) enum CreatedDirectory {
    Local {
        dir: LocalDirectory,
        mode: Mutex<Option<u32>>,
        modified: Option<i64>,
    },
    Remote {
        path: String,
        mode: Option<u32>,
        modified: Option<i64>,
        /// Known once it is private.
        modes: Mutex<Option<Modes>>,
    },
}

pub(super) enum DirectoryDest {
    Local(PathBuf),
    Remote(String),
}

impl Directories {
    fn record(&self, i: usize, created: CreatedDirectory) -> Arc<CreatedDirectory> {
        let created = Arc::new(created);
        if let CreatedDirectory::Local { dir, .. } = created.as_ref() {
            lock(&self.local).insert(dir.identity(), Arc::clone(&created));
            if dir.without_modes() {
                self.without_modes.store(true, Ordering::Relaxed);
            }
        }
        lock(&self.made).insert(i, Arc::clone(&created));
        created
    }

    pub(super) fn without_modes(&self) -> bool {
        self.without_modes.load(Ordering::Relaxed)
    }

    fn merge_local_mode(&self, local: &LocalRoot, path: &Path, source: Option<u32>) -> Result<()> {
        let identity = local.directory_identity(path)?;
        if let Some(owned) = lock(&self.local).get(&identity)
            && let CreatedDirectory::Local { mode, .. } = owned.as_ref()
        {
            let mut mode = lock(mode);
            *mode = Some(mode.unwrap_or(0o700) & source.unwrap_or(0o700));
        }
        Ok(())
    }

    pub(super) async fn prepare(
        &self,
        i: usize,
        source: Entry,
        dest: DirectoryDest,
        fresh: bool,
        remote: &Remote,
        local: &LocalRoot,
    ) -> Result<bool> {
        let owned = lock(&self.made).get(&i).cloned();
        let owned = if let Some(owned) = owned {
            owned
        } else {
            let created = match dest {
                DirectoryDest::Local(path) => {
                    if download_existing(local, &path, OnConflict::Replace, true)?
                        .is_some_and(|e| e.is_dir())
                    {
                        // Case folding, Unicode normalization and contained
                        // directory links can name a directory this job made.
                        // Its final mode must satisfy every source merged into it.
                        self.merge_local_mode(local, &path, source.mode)?;
                        return Ok(false);
                    }
                    CreatedDirectory::Local {
                        dir: local.mkdir(&path, source.mode)?,
                        mode: Mutex::new(source.mode),
                        modified: source.modified,
                    }
                }
                DirectoryDest::Remote(path) => {
                    if !fresh && remote.stat(&path).await?.is_some_and(|e| e.is_dir()) {
                        let ambiguous = lock(&self.made).values().any(|owned| {
                            matches!(owned.as_ref(), CreatedDirectory::Remote { path: made, .. } if made != &path && made.to_lowercase() == path.to_lowercase())
                        });
                        if ambiguous {
                            return Err(Error::Other(format!("{path}: ambiguous directory name")));
                        }
                        return Ok(false);
                    }
                    remote.mkdir_private(&path).await?;
                    CreatedDirectory::Remote {
                        path,
                        mode: source.mode,
                        modified: source.modified,
                        modes: Mutex::new(None),
                    }
                }
            };
            self.record(i, created)
        };
        if let CreatedDirectory::Remote {
            path, mode, modes, ..
        } = owned.as_ref()
        {
            let ready = lock(modes).is_some();
            if !ready {
                let seen = remote.prepare_directory(path, *mode).await?;
                *lock(modes) = Some(seen);
            }
        }
        Ok(true)
    }

    /// Gives every folder the job made its last mode and date, children
    /// first. `note` hears what there is to know of them.
    pub(super) async fn finish(
        &self,
        remote: &Remote,
        local: &LocalRoot,
        note: impl Fn(Note),
    ) -> Result<()> {
        let pending: Vec<_> = lock(&self.made)
            .iter()
            .rev()
            .map(|(&i, dir)| (i, Arc::clone(dir)))
            .collect();
        for (i, dir) in pending {
            let (kept, path) = match dir.as_ref() {
                CreatedDirectory::Local {
                    dir,
                    mode,
                    modified,
                } => {
                    let kept = dir.finish(local, *lock(mode), *modified)?;
                    (kept, dir.display())
                }
                CreatedDirectory::Remote {
                    path,
                    mode,
                    modified,
                    modes,
                } => {
                    let modes = (*lock(modes)).ok_or_else(|| {
                        Error::Other(format!("{path}: directory creation is incomplete"))
                    })?;
                    let last = modes.last(*mode);
                    let kept = remote.finish_directory(path, last, *modified).await?;
                    (kept, path.clone())
                }
            };
            if kept == Kept::NotAll {
                note(Note::NotKept(path));
            }
            lock(&self.made).remove(&i);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    #[cfg(unix)]
    use super::*;

    #[cfg(unix)]
    #[test]
    fn aliases_restrict_new_directory_modes_but_do_not_rewrite_preexisting_directories() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let tmp = tempfile::tempdir().unwrap();
        let root = LocalRoot::destination(tmp.path()).unwrap();
        let directories = Directories::default();
        let created = directories.record(
            0,
            CreatedDirectory::Local {
                dir: root.mkdir(Path::new("A"), Some(0o755)).unwrap(),
                mode: Mutex::new(Some(0o755)),
                modified: None,
            },
        );
        if !tmp.path().join("a").exists() {
            symlink("A", tmp.path().join("a")).unwrap();
        }
        directories
            .merge_local_mode(&root, Path::new("a"), Some(0o700))
            .unwrap();
        if let CreatedDirectory::Local { dir, mode, .. } = created.as_ref() {
            dir.finish(&root, *lock(mode), None).unwrap();
        } else {
            unreachable!();
        }
        assert_eq!(
            std::fs::metadata(tmp.path().join("A"))
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
        std::fs::create_dir(tmp.path().join("preexisting")).unwrap();
        std::fs::set_permissions(
            tmp.path().join("preexisting"),
            std::fs::Permissions::from_mode(0o700),
        )
        .unwrap();
        directories
            .merge_local_mode(&root, Path::new("preexisting"), Some(0o755))
            .unwrap();
        assert_eq!(
            std::fs::metadata(tmp.path().join("preexisting"))
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
    }
}
