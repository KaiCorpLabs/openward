//! Changing all there is below a folder of a server: deleting it, or its
//! permissions. [`CHANGES_AT_ONCE`] things go at once, and a folder only
//! once all it holds is done.
//!
//! The first thing that goes wrong stops it, as does [`Work::cancel`]:
//! nothing more starts, and what was on its way ends.

use crate::entry::{Entry, Kind};
use crate::flight::InFlight;
use crate::remote::Remote;
use crate::{Error, Result, Work, file_name, join};

/// How many entries are deleted, or change their permissions, at once.
const CHANGES_AT_ONCE: usize = 16;

/// What is done to each thing.
#[derive(Clone, Copy)]
enum Change {
    Remove,
    Mode(Wanted),
}

/// The permissions asked for.
#[derive(Clone, Copy)]
struct Wanted {
    mode: u32,
    recursive: bool,
    preserve_special: bool,
}

impl Wanted {
    /// The mode for something of `kind` that had `had`; `top` if it is what
    /// was asked for and not something below it. Special bits belong to each
    /// object: only those of the top may be replaced. Files below keep
    /// execute only if they had it (`chmod -R` with `X`).
    fn of(&self, had: u32, kind: Kind, top: bool) -> u32 {
        let special = if top && !self.preserve_special {
            self.mode
        } else {
            had
        };
        let mode = (self.mode & 0o777) | (special & 0o7000);
        if !top && kind == Kind::File && had & 0o111 == 0 {
            mode & !0o111
        } else {
            mode
        }
    }
}

enum Step {
    /// To one of those asked for (its path), or to what `parent` holds (its
    /// name). `kind`, if a listing said it.
    Visit {
        name: String,
        kind: Option<Kind>,
        parent: Option<usize>,
    },
    /// All a folder held is done.
    Close(usize),
}

/// A folder begun, by its place in the list of them.
struct Folder {
    path: String,
    parent: Option<usize>,
    /// How many of the things it holds are not done.
    left: usize,
    modes: Option<FolderModes>,
    closed: bool,
}

/// The permissions of a folder whose tree is being changed.
#[derive(Clone, Copy)]
struct FolderModes {
    had: u32,
    /// Until all it holds is done: whoever changes it has to get in.
    open: u32,
    last: u32,
}

/// What came of a visit.
enum Visited {
    /// It is done; how many it counts for.
    Done(u64),
    /// It is a folder, and this is in it.
    Folder {
        modes: Option<FolderModes>,
        entries: Result<Vec<Entry>>,
    },
}

/// What a step gives.
enum After {
    Visit {
        path: String,
        parent: Option<usize>,
        visited: Result<Visited>,
    },
    Close(usize, Result<()>),
}

impl Remote {
    /// Removes `path`: a file, a link (not what it points to) or a
    /// directory with everything in it.
    pub async fn remove(&self, path: &str) -> Result<()> {
        self.remove_all(&[path.to_owned()], &Work::default()).await
    }

    /// Removes each of `paths`, as [`remove`](Self::remove) does. A folder
    /// that holds a name that is not text stays, with all it has: that name
    /// cannot be asked for.
    pub async fn remove_all(&self, paths: &[String], work: &Work) -> Result<()> {
        self.change(Change::Remove, paths, work).await.map(|_| ())
    }

    /// Sets the permission bits of `path`. With `recursive`, also of all it
    /// holds; files keep execute only if they had it (`chmod -R` with `X`).
    pub async fn chmod(&self, path: &str, mode: u32, recursive: bool) -> Result<u64> {
        self.chmod_with_options(path, mode, recursive, false).await
    }

    /// As local chmod: special bits belong to each object. Only an explicit
    /// root mode may replace them; rwx edits preserve them.
    pub async fn chmod_with_options(
        &self,
        path: &str,
        mode: u32,
        recursive: bool,
        preserve_special: bool,
    ) -> Result<u64> {
        let work = Work::default();
        self.chmod_all(path, mode, recursive, preserve_special, &work)
            .await
    }

    /// [`chmod_with_options`](Self::chmod_with_options), followed by `work`.
    /// Stopped, no folder is left more open than it was, or was to be.
    pub async fn chmod_all(
        &self,
        path: &str,
        mode: u32,
        recursive: bool,
        preserve_special: bool,
        work: &Work,
    ) -> Result<u64> {
        let root = self.realpath(path).await?;
        let wanted = Wanted {
            mode,
            recursive,
            preserve_special,
        };
        self.change(Change::Mode(wanted), &[root], work).await
    }

    /// Does `change` to `tops` and all below them; how many things changed.
    async fn change(&self, change: Change, tops: &[String], work: &Work) -> Result<u64> {
        work.found(tops.len());
        let mut folders: Vec<Folder> = Vec::new();
        // The last one goes first: one folder is finished before the next is
        // begun, and what waits here is what is in those on the way down.
        let mut steps: Vec<Step> = (tops.iter().rev())
            .map(|path| Step::Visit {
                name: path.clone(),
                kind: None,
                parent: None,
            })
            .collect();
        let mut flight = InFlight::default();
        let mut failed = None;
        let mut changed = 0;
        loop {
            while failed.is_none()
                && flight.len() < CHANGES_AT_ONCE
                && let Some(step) = steps.pop()
            {
                if let Err(e) = work.check() {
                    failed = Some(e);
                    break;
                }
                match step {
                    Step::Visit { name, kind, parent } => {
                        let path = match parent {
                            Some(p) => join(&folders[p].path, &name),
                            None => name,
                        };
                        let top = parent.is_none();
                        flight.push(async move {
                            let visited = match change {
                                Change::Remove => self.visit_to_remove(&path, kind, work).await,
                                Change::Mode(w) => {
                                    self.visit_to_chmod(&path, kind, top, w, work).await
                                }
                            };
                            After::Visit {
                                path,
                                parent,
                                visited,
                            }
                        });
                    }
                    Step::Close(i) => {
                        let (path, modes) = (folders[i].path.clone(), folders[i].modes);
                        let top = folders[i].parent.is_none();
                        flight.push(async move {
                            let closed = match modes {
                                None => self.remove_empty(&path).await,
                                Some(modes) => self.close_to_chmod(&path, top, modes).await,
                            };
                            After::Close(i, closed)
                        });
                    }
                }
            }
            let Some(after) = flight.next().await else {
                break;
            };
            // What is done now, by the folder it is in.
            let within = match after {
                After::Visit {
                    parent,
                    visited: Ok(Visited::Done(n)),
                    ..
                } => {
                    changed += n;
                    parent
                }
                After::Visit {
                    path,
                    parent,
                    visited: Ok(Visited::Folder { modes, entries }),
                } => {
                    let i = folders.len();
                    let entries = entries.unwrap_or_else(|e| {
                        failed.get_or_insert(e);
                        Vec::new()
                    });
                    folders.push(Folder {
                        path,
                        parent,
                        left: entries.len(),
                        modes,
                        closed: false,
                    });
                    work.found(entries.len());
                    if entries.is_empty() {
                        steps.push(Step::Close(i));
                    }
                    steps.extend(entries.into_iter().map(|e| Step::Visit {
                        // Without a mode, what it is is not known.
                        kind: e.mode.map(|_| e.kind),
                        name: e.name,
                        parent: Some(i),
                    }));
                    continue;
                }
                After::Close(i, Ok(())) => {
                    folders[i].closed = true;
                    changed += 1;
                    folders[i].parent
                }
                After::Visit {
                    visited: Err(e), ..
                }
                | After::Close(_, Err(e)) => {
                    failed.get_or_insert(e);
                    continue;
                }
            };
            work.did(1);
            if let Some(p) = within {
                folders[p].left -= 1;
                if folders[p].left == 0 {
                    steps.push(Step::Close(p));
                }
            }
        }
        let Some(e) = failed else {
            return Ok(changed);
        };
        if e != Error::Lost {
            self.put_modes_back(&folders).await;
        }
        Err(e)
    }

    async fn visit_to_remove(
        &self,
        path: &str,
        kind: Option<Kind>,
        work: &Work,
    ) -> Result<Visited> {
        // A listing said it was a folder, maybe minutes ago. Opening one
        // follows links: one that took its place would have what it leads to
        // emptied. Deleting a file never does.
        let folder = match kind {
            None | Some(Kind::Dir) => match self.lstat(path).await? {
                Some(e) => e.kind == Kind::Dir,
                None => {
                    let nothing = Err(Error::NotFound(path.to_owned()));
                    return gone(nothing).map(|()| Visited::Done(1));
                }
            },
            Some(_) => false,
        };
        if folder {
            return Ok(Visited::Folder {
                modes: None,
                entries: self.read_named(path, work).await,
            });
        }
        gone(self.remove_file(path).await).map(|()| Visited::Done(1))
    }

    async fn remove_empty(&self, path: &str) -> Result<()> {
        let removed = self.raw.ask(|raw| raw.rmdir(path)).await;
        gone(removed.map(|_| ()).map_err(|e| Error::sftp(path, e)))
    }

    async fn visit_to_chmod(
        &self,
        path: &str,
        kind: Option<Kind>,
        top: bool,
        wanted: Wanted,
        work: &Work,
    ) -> Result<Visited> {
        // Below the top, links are never followed and devices left alone.
        if matches!(kind, Some(Kind::Link | Kind::Other)) {
            return Ok(Visited::Done(0));
        }
        // Setting a mode follows links, so what is there is looked at just
        // before, whatever the listing said.
        let there = self.to_chmod(path, top).await?;
        let there = there.ok_or_else(|| Error::NotFound(path.to_owned()).of_listed())?;
        if there.kind == Kind::Link || (!top && there.kind == Kind::Other) {
            return Ok(Visited::Done(0));
        }
        let had = there
            .mode
            .ok_or_else(|| Error::Other(format!("{path}: permissions are unavailable")))?;
        let last = wanted.of(had, there.kind, top);
        if !(wanted.recursive && there.kind == Kind::Dir) {
            self.set_and_see_mode(path, had, last).await?;
            return Ok(Visited::Done(1));
        }
        let open = had | (last & 0o700);
        let entries = async {
            if open != had {
                self.set_mode(path, open).await?;
            }
            self.read_named(path, work).await
        };
        Ok(Visited::Folder {
            modes: Some(FolderModes { had, open, last }),
            entries: entries.await,
        })
    }

    /// What is at `path`, whose mode is to be set. A link that was chosen is
    /// what it leads to, even if the server does not say where that is.
    async fn to_chmod(&self, path: &str, top: bool) -> Result<Option<Entry>> {
        if top {
            self.stat(path).await
        } else {
            self.lstat(path).await
        }
    }

    async fn close_to_chmod(&self, path: &str, top: bool, modes: FolderModes) -> Result<()> {
        // A link may have taken its place since it was opened.
        match self.to_chmod(path, top).await? {
            Some(e) if e.kind == Kind::Dir => {
                let now = e.mode.unwrap_or(modes.open);
                self.set_and_see_mode(path, now, modes.last).await
            }
            _ => Err(Error::Changed(path.to_owned())),
        }
    }

    /// Changes the mode of `path` from `now` to `mode`, and sees that it did.
    async fn set_and_see_mode(&self, path: &str, now: u32, mode: u32) -> Result<()> {
        if now == mode {
            return Ok(());
        }
        // Together: requests about one file are answered in order.
        let (set, seen) = tokio::join!(self.set_mode(path, mode), self.stat(path));
        set?;
        if seen?.and_then(|e| e.mode) != Some(mode) {
            return Err(Error::Other(format!(
                "{path}: permissions could not be applied"
            )));
        }
        Ok(())
    }

    /// Gives the folders that were opened and not finished the permissions
    /// they had, those inside first. What cannot be stays as it is.
    async fn put_modes_back(&self, folders: &[Folder]) {
        for folder in folders.iter().rev().filter(|f| !f.closed) {
            if let Some(modes) = folder.modes
                && modes.open != modes.had
                && let Ok(Some(e)) = (self.to_chmod(&folder.path, folder.parent.is_none())).await
                && e.kind == Kind::Dir
            {
                let _ = self.set_mode(&folder.path, modes.had).await;
            }
        }
    }

    /// What a folder holds, to do something to each by its name. If one has
    /// a name that is not text and leads nowhere, it is said here, before
    /// anything in the folder is touched.
    async fn read_named(&self, path: &str, work: &Work) -> Result<Vec<Entry>> {
        let entries = self.read_dir(path, work).await?;
        for e in entries.iter().filter(|e| e.garbled) {
            let there = join(path, &e.name);
            if self.lstat(&there).await?.is_none() {
                return Err(Error::BadName(there));
            }
        }
        Ok(entries)
    }
}

/// How deleting something went: it is no error that it was not there, unless
/// it is that its name is not text and does not lead to it.
fn gone(removed: Result<()>) -> Result<()> {
    match removed {
        Err(Error::NotFound(path)) => match Error::NotFound(file_name(&path).into()).of_listed() {
            Error::BadName(_) => Err(Error::BadName(path)),
            _ => Ok(()),
        },
        removed => removed,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_mode_of_each_thing() {
        let wanted = |mode, preserve_special| Wanted {
            mode,
            recursive: true,
            preserve_special,
        };
        let top = wanted(0o1750, false);
        assert_eq!(top.of(0o2775, Kind::Dir, true), 0o1750);
        assert_eq!(top.of(0o2775, Kind::Dir, false), 0o2750);
        assert_eq!(wanted(0o750, true).of(0o2775, Kind::Dir, true), 0o2750);
        // A file below runs only if it did; the one asked for, as asked.
        assert_eq!(top.of(0o4640, Kind::File, false), 0o4640);
        assert_eq!(top.of(0o4755, Kind::File, false), 0o4750);
        assert_eq!(wanted(0o755, false).of(0o644, Kind::File, true), 0o755);
    }

    #[test]
    fn what_was_not_there_is_gone() {
        let missing = |path: &str| gone(Err(Error::NotFound(path.into())));
        assert_eq!(missing("/a/b"), Ok(()));
        assert_eq!(missing("/a/caf\u{fffd}/b"), Ok(()));
        let bad = "/a/caf\u{fffd}";
        assert_eq!(missing(bad), Err(Error::BadName(bad.into())));
        assert_eq!(gone(Err(Error::Lost)), Err(Error::Lost));
    }
}
