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
    pub(super) work: Mutex<HashMap<usize, tokio::sync::watch::Receiver<Option<Result<Folder>>>>>,
    /// A folder made here showed that its disk keeps no permissions.
    without_modes: AtomicBool,
}

/// A folder of the copy, ready to be written in.
#[derive(Clone, Debug)]
pub(super) struct Folder {
    /// The job made it.
    pub(super) made: bool,
    pub(super) note: Option<Note>,
}

impl Folder {
    const OURS: Self = Self {
        made: true,
        note: None,
    };

    /// One that was at `path` with `mode`. It is left as it is, and only its
    /// owner may open it: whoever could open its source has to know why the
    /// copy is closed to them.
    fn there(path: impl FnOnce() -> String, mode: Option<u32>, source: Option<u32>) -> Self {
        let private = mode.is_some_and(|m| m & 0o777 == Modes::PRIVATE);
        let open = source.is_some_and(|m| m & 0o055 != 0);
        Self {
            made: false,
            note: (private && open).then(|| Note::StillPrivate(path())),
        }
    }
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

    /// Whether folder `i` is one the job made, be it ready or not.
    pub(super) fn has_made(&self, i: usize) -> bool {
        lock(&self.made).contains_key(&i)
    }

    /// Whether the job has not asked for any folder.
    pub(super) fn is_empty(&self) -> bool {
        lock(&self.made).is_empty() && lock(&self.work).is_empty()
    }

    /// Whether the folder at `path` is one the job made, by another name.
    fn merge_local_mode(
        &self,
        local: &LocalRoot,
        path: &Path,
        source: Option<u32>,
    ) -> Result<bool> {
        let identity = local.directory_identity(path)?;
        if let Some(owned) = lock(&self.local).get(&identity)
            && let CreatedDirectory::Local { mode, .. } = owned.as_ref()
        {
            let mut mode = lock(mode);
            *mode = Some(mode.unwrap_or(0o700) & source.unwrap_or(0o700));
            return Ok(true);
        }
        Ok(false)
    }

    pub(super) async fn prepare(
        &self,
        i: usize,
        source: Entry,
        dest: DirectoryDest,
        fresh: bool,
        remote: &Remote,
        local: &LocalRoot,
    ) -> Result<Folder> {
        let owned = lock(&self.made).get(&i).cloned();
        let recorded = owned.is_some();
        let owned = if let Some(owned) = owned {
            owned
        } else {
            let created = match dest {
                DirectoryDest::Local(path) => {
                    if let Some(there) = download_existing(local, &path, OnConflict::Replace, true)?
                        .filter(Entry::is_dir)
                    {
                        // Case folding, Unicode normalization and contained
                        // directory links can name a directory this job made.
                        // Its final mode must satisfy every source merged into it.
                        let ours = self.merge_local_mode(local, &path, source.mode)?;
                        let shown = there.mode.filter(|_| !ours);
                        let path = || local.display(&path).display().to_string();
                        return Ok(Folder::there(path, shown, source.mode));
                    }
                    CreatedDirectory::Local {
                        dir: local.mkdir(&path, source.mode)?,
                        mode: Mutex::new(source.mode),
                        modified: source.modified,
                    }
                }
                DirectoryDest::Remote(path) => {
                    let there = if fresh {
                        None
                    } else {
                        remote.stat(&path).await?.filter(Entry::is_dir)
                    };
                    if let Some(there) = there {
                        let ambiguous = lock(&self.made).values().any(|owned| {
                            matches!(owned.as_ref(), CreatedDirectory::Remote { path: made, .. } if made != &path && made.to_lowercase() == path.to_lowercase())
                        });
                        if ambiguous {
                            return Err(Error::Other(format!("{path}: ambiguous directory name")));
                        }
                        return Ok(Folder::there(|| path, there.mode, source.mode));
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
                // An earlier run may have stopped between taking it away and
                // making it again: it had nothing in it.
                if recorded && remote.lstat(path).await?.is_none() {
                    remote.mkdir_private(path).await?;
                }
                let seen = remote.prepare_directory(path, *mode).await?;
                *lock(modes) = Some(seen);
            }
        }
        Ok(Folder::OURS)
    }

    /// Waits for the folders being made: once their job has stopped, no
    /// other will be.
    pub(super) async fn settled(&self) {
        let work: Vec<_> = lock(&self.work).values().cloned().collect();
        for mut folder in work {
            // An error is that nobody makes it any more.
            let _ = folder.wait_for(Option::is_some).await;
        }
    }

    /// The folders the job made and has not finished, children first.
    fn pending(&self) -> Vec<(usize, Arc<CreatedDirectory>)> {
        lock(&self.made)
            .iter()
            .rev()
            .map(|(&i, dir)| (i, Arc::clone(dir)))
            .collect()
    }

    /// Leaves the folders of a job that will not go on as open as they would
    /// have ended: nothing else will, and what is in them was copied for
    /// whoever could open their sources. Without their date, as they are not
    /// whole. What cannot be stays as it is.
    pub(super) async fn open_up(&self, remote: Option<&Remote>, local: Option<&LocalRoot>) {
        for (_, dir) in self.pending() {
            match dir.as_ref() {
                CreatedDirectory::Local { dir, mode, .. } => {
                    if let Some(local) = local {
                        let _ = dir.finish(local, *lock(mode), None);
                    }
                }
                CreatedDirectory::Remote {
                    path, mode, modes, ..
                } => {
                    let last = (*lock(modes)).and_then(|modes| modes.last(*mode));
                    if let (Some(remote), Some(last)) = (remote, last) {
                        let _ = remote.set_mode(path, last).await;
                    }
                }
            }
        }
    }

    /// Gives every folder the job made its last mode and date, children
    /// first. `note` hears what there is to know of them.
    pub(super) async fn finish(
        &self,
        remote: &Remote,
        local: Option<&LocalRoot>,
        note: impl Fn(Note),
    ) -> Result<()> {
        for (i, dir) in self.pending() {
            let (kept, path) = match dir.as_ref() {
                CreatedDirectory::Local {
                    dir,
                    mode,
                    modified,
                } => {
                    let local = local.ok_or_else(super::stopped)?;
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
    use super::*;

    #[test]
    fn a_private_folder_that_was_there_is_said_if_its_source_is_not() {
        let note = |mode, source| Folder::there(|| "/there".into(), mode, source).note;
        let said = Some(Note::StillPrivate("/there".into()));
        assert_eq!(note(Some(0o700), Some(0o755)), said);
        assert_eq!(note(Some(0o2700), Some(0o750)), said);
        assert_eq!(note(Some(0o700), Some(0o700)), None);
        assert_eq!(note(Some(0o750), Some(0o755)), None);
        assert_eq!(note(None, Some(0o755)), None);
        assert_eq!(note(Some(0o700), None), None);
    }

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
        let ours = directories.merge_local_mode(&root, Path::new("a"), Some(0o700));
        assert_eq!(ours, Ok(true));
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
        let ours = directories.merge_local_mode(&root, Path::new("preexisting"), Some(0o755));
        assert_eq!(ours, Ok(false));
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
