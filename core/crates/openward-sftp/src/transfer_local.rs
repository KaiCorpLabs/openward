//! Local authority held by a transfer, including across pause/resume.
//!
//! Only acquisition uses ambient paths: the user explicitly selected this
//! file or directory. Descendant I/O always resolves through the retained
//! directory handle, never through a checked-then-reopened absolute path.

use std::io;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use cap_fs_ext::{
    DirExt, FollowSymlinks, MetadataExt, OpenOptionsFollowExt, Reopen, SystemTimeSpec,
};
use cap_std::ambient_authority;
use cap_std::fs::{Dir, File, Metadata, OpenOptions};

use crate::modes::{Kept, Modes};
use crate::{Entry, Error, Kind, Result};

#[derive(Debug)]
enum Authority {
    Directory(Dir),
    File(File),
}

#[derive(Debug)]
pub(crate) struct LocalRoot {
    display: PathBuf,
    authority: Authority,
}

/// Which file or folder a [`LocalRoot`] was, to know it again: a job that
/// failed lets go of it, and another may have its path by the time it goes on.
#[derive(Clone, Copy, Debug)]
pub(crate) struct LocalId {
    /// Its disk's number, and its own there.
    dev: u64,
    ino: u64,
    /// Of a file, its bytes and its date.
    file: Option<(u64, Option<SystemTime>)>,
}

impl LocalId {
    /// Whether `now` is the same one. Some disks make its own number up, and
    /// it may have another now. There a file is told by its size and date, to
    /// the nanosecond; and a folder, `loosely`, only by the disk.
    fn is(&self, now: &Self, loosely: bool) -> bool {
        self.dev == now.dev
            && (self.ino == now.ino || loosely || (self.file.is_some() && self.file == now.file))
    }

    /// The same, as its disk may call it later.
    #[cfg(test)]
    pub(crate) fn renumbered(self) -> Self {
        let ino = !self.ino;
        Self { ino, ..self }
    }
}

/// What [`LocalRoot::walk`] found below a folder.
#[derive(Debug)]
pub(crate) struct LocalWalk {
    /// Path relative to the folder, and what is there.
    pub(crate) found: Vec<(PathBuf, Entry)>,
    /// What cannot be copied from there, and why.
    pub(crate) left_out: Vec<Error>,
}

/// Only a directory this job created. Retain identity, not one descriptor
/// per directory; reopen through the job's authority before finalization.
#[derive(Debug)]
pub(crate) struct LocalDirectory {
    rel: PathBuf,
    identity: (u64, u64),
    display: PathBuf,
    modes: Modes,
}

impl LocalDirectory {
    pub(crate) fn identity(&self) -> (u64, u64) {
        self.identity
    }

    pub(crate) fn display(&self) -> String {
        self.display.display().to_string()
    }

    /// Whether its disk keeps no permissions.
    pub(crate) fn without_modes(&self) -> bool {
        self.modes == Modes::Ignored
    }

    /// Gives it its last mode and date, once its tree is whole.
    pub(crate) fn finish(
        &self,
        root: &LocalRoot,
        mode: Option<u32>,
        modified: Option<i64>,
    ) -> Result<Kept> {
        let err = |e| Error::local(&self.display, &e);
        let dir = root
            .directory()?
            .open_dir_nofollow(&self.rel)
            .map_err(err)?;
        let meta = dir.dir_metadata().map_err(err)?;
        if self.identity != (meta.dev(), meta.ino()) {
            // Disks without permissions make these numbers up, and may give
            // a folder others later: it is not known to be ours.
            if self.modes == Modes::Ignored {
                return Ok(Kept::NotAll);
            }
            return Err(Error::Changed(self.display.display().to_string()));
        }
        let mut kept = Kept::All;
        if let Some(t) = modified.and_then(|t| u64::try_from(t).ok()) {
            let time = UNIX_EPOCH + std::time::Duration::from_secs(t);
            let time = SystemTimeSpec::Absolute(cap_std::time::SystemTime::from_std(time));
            if dir.set_mtime(".", time).is_err() {
                kept = Kept::NotAll;
            }
        }
        #[cfg(unix)]
        if let Some(mode) = self.modes.last(mode) {
            use cap_std::fs::{Permissions, PermissionsExt};
            dir.set_permissions(".", Permissions::from_mode(mode))
                .map_err(err)?;
            let shown = dir.dir_metadata().map_err(err)?.permissions().mode();
            if !crate::modes::applied(mode, Some(shown)) {
                kept = Kept::NotAll;
            }
        } else {
            kept = Kept::NotAll;
        }
        #[cfg(not(unix))]
        let _ = mode;
        Ok(kept)
    }
}

impl LocalRoot {
    pub(crate) fn source(path: &Path) -> Result<Self> {
        let meta = std::fs::metadata(path).map_err(|e| Error::local(path, &e))?;
        let authority = if meta.is_dir() {
            Authority::Directory(
                Dir::open_ambient_dir(path, ambient_authority())
                    .map_err(|e| Error::local(path, &e))?,
            )
        } else if meta.is_file() {
            Authority::File(
                File::open_ambient(path, ambient_authority())
                    .map_err(|e| Error::local(path, &e))?,
            )
        } else {
            return Err(Error::Special(path.display().to_string()));
        };
        Ok(Self {
            display: path.to_owned(),
            authority,
        })
    }

    pub(crate) fn destination(path: &Path) -> Result<Self> {
        let dir =
            Dir::open_ambient_dir(path, ambient_authority()).map_err(|e| Error::local(path, &e))?;
        Ok(Self {
            display: path.to_owned(),
            authority: Authority::Directory(dir),
        })
    }

    pub(crate) fn id(&self) -> Result<LocalId> {
        let meta = self.metadata()?;
        Ok(LocalId {
            dev: meta.dev(),
            ino: meta.ino(),
            file: (meta.is_file())
                .then(|| (meta.len(), meta.modified().ok().map(|t| t.into_std()))),
        })
    }

    /// Itself, if it is still what `was` before it was let go. Of a folder on
    /// a disk that makes its numbers up, one of the `parts` left in it tells
    /// as much: they are named after what they are of.
    pub(crate) fn if_still(self, was: &LocalId, loosely: bool, parts: &[PathBuf]) -> Result<Self> {
        let left = |part: &PathBuf| matches!(self.lstat(part), Ok(Some(e)) if e.kind == Kind::File);
        if was.is(&self.id()?, loosely || parts.iter().any(left)) {
            Ok(self)
        } else {
            Err(Error::Changed(self.display.display().to_string()))
        }
    }

    fn metadata(&self) -> Result<Metadata> {
        match &self.authority {
            Authority::Directory(dir) => dir.dir_metadata(),
            Authority::File(file) => file.metadata(),
        }
        .map_err(|e| self.error(Path::new(""), e))
    }

    pub(crate) fn display(&self, rel: &Path) -> PathBuf {
        if rel.as_os_str().is_empty() {
            self.display.clone()
        } else {
            self.display.join(rel)
        }
    }

    fn error(&self, rel: &Path, e: io::Error) -> Error {
        Error::local(&self.display(rel), &e)
    }

    fn directory(&self) -> Result<&Dir> {
        match &self.authority {
            Authority::Directory(dir) => Ok(dir),
            Authority::File(_) => Err(Error::Other("not a directory selection".into())),
        }
    }

    pub(crate) fn directory_identity(&self, rel: &Path) -> Result<(u64, u64)> {
        #[cfg(unix)]
        let meta = self
            .directory()?
            .metadata(rel)
            .map_err(|e| self.error(rel, e))?;
        #[cfg(not(unix))]
        let meta = {
            let dir = self
                .directory()?
                .open_dir(rel)
                .map_err(|e| self.error(rel, e))?;
            dir.dir_metadata().map_err(|e| self.error(rel, e))?
        };
        if !meta.is_dir() {
            return Err(Error::Changed(self.display(rel).display().to_string()));
        }
        Ok((meta.dev(), meta.ino()))
    }

    pub(crate) fn top(&self) -> Result<Entry> {
        let meta = self.metadata()?;
        Ok(entry(
            self.display
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned(),
            &meta,
        ))
    }

    /// A nested file link may resolve only inside the selected directory.
    /// An explicitly selected top-level link already granted its target.
    pub(crate) fn open_source(&self, rel: &Path) -> Result<(std::fs::File, Entry)> {
        let file = match &self.authority {
            Authority::Directory(dir) => dir.open(rel),
            Authority::File(file) if rel.as_os_str().is_empty() => {
                file.reopen(OpenOptions::new().read(true))
            }
            Authority::File(_) => return Err(Error::Other("not a directory selection".into())),
        }
        .map_err(|e| self.error(rel, e))?;
        let meta = file.metadata().map_err(|e| self.error(rel, e))?;
        if !meta.is_file() {
            return Err(Error::Special(self.display(rel).display().to_string()));
        }
        let e = entry(
            rel.file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned(),
            &meta,
        );
        Ok((file.into_std(), e))
    }

    /// Everything under the selected directory, directories before what they
    /// hold. What is not copied (a folder that cannot be read, a link to a
    /// folder, to nothing or out of the selection, a device, a name that is
    /// not text) is left out, and said; the selection itself has to be
    /// readable.
    pub(crate) fn walk(&self) -> Result<LocalWalk> {
        let dir = self.directory()?;
        let mut out: Vec<Option<(PathBuf, Entry)>> = Vec::new();
        let mut left_out = Vec::new();
        // Each folder to list, and its place in `out`.
        let mut stack = vec![(PathBuf::new(), None)];
        while let Some((rel, place)) = stack.pop() {
            let path = if rel.as_os_str().is_empty() {
                Path::new(".")
            } else {
                &rel
            };
            let names = dir.read_dir(path).and_then(|entries| {
                entries
                    .map(|e| e.map(|e| e.file_name()))
                    .collect::<io::Result<Vec<_>>>()
            });
            let mut names = match (names.map_err(|e| self.error(&rel, e)), place) {
                (Ok(names), _) => names,
                (Err(e), Some(place)) if e.is_of_one() => {
                    // Not copied as if it were empty.
                    out[place] = None;
                    left_out.push(e);
                    continue;
                }
                (Err(e), _) => return Err(e),
            };
            names.sort();
            for name in names {
                let r = rel.join(&name);
                let shown = || self.display(&r).display().to_string();
                let Some(text) = name.to_str() else {
                    left_out.push(Error::BadName(shown()));
                    continue;
                };
                let meta = match dir.symlink_metadata(&r).map_err(|e| self.error(&r, e)) {
                    Ok(meta) => meta,
                    Err(e) if e.is_of_one() => {
                        left_out.push(e);
                        continue;
                    }
                    Err(e) => return Err(e),
                };
                if meta.is_symlink() {
                    // Resolve from the selection root, not the containing
                    // directory: ../ links within the selection remain useful.
                    match dir.metadata(&r).map_err(|e| self.error(&r, e)) {
                        Ok(to) if to.is_file() => out.push(Some((r, entry(text.into(), &to)))),
                        Ok(to) if to.is_dir() => left_out.push(Error::FolderLink(shown())),
                        Ok(_) => left_out.push(Error::Special(shown())),
                        Err(e @ (Error::Outside(_) | Error::Denied(_))) => left_out.push(e),
                        // Not there, or going round in circles.
                        Err(_) => left_out.push(Error::Broken(shown())),
                    }
                } else if meta.is_dir() {
                    stack.push((r.clone(), Some(out.len())));
                    out.push(Some((r, entry(text.into(), &meta))));
                } else if meta.is_file() {
                    out.push(Some((r, entry(text.into(), &meta))));
                } else {
                    left_out.push(Error::Special(shown()));
                }
            }
        }
        Ok(LocalWalk {
            found: out.into_iter().flatten().collect(),
            left_out,
        })
    }

    pub(crate) fn stat(&self, rel: &Path) -> Result<Option<Entry>> {
        self.entry_at(rel, true)
    }

    pub(crate) fn lstat(&self, rel: &Path) -> Result<Option<Entry>> {
        self.entry_at(rel, false)
    }

    fn entry_at(&self, rel: &Path, follow: bool) -> Result<Option<Entry>> {
        let dir = self.directory()?;
        match if follow {
            dir.metadata(rel)
        } else {
            dir.symlink_metadata(rel)
        } {
            Ok(meta) => Ok(Some(entry(
                rel.file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .into_owned(),
                &meta,
            ))),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(self.error(rel, e)),
        }
    }

    pub(crate) fn exists(&self, rel: &Path) -> Result<bool> {
        match self.directory()?.symlink_metadata(rel) {
            Ok(_) => Ok(true),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
            Err(e) => Err(self.error(rel, e)),
        }
    }

    /// Makes a folder that is private until [`LocalDirectory::finish`], and
    /// sees what its disk does with permissions. `source` is what the folder
    /// it is a copy of has.
    pub(crate) fn mkdir(&self, rel: &Path, source: Option<u32>) -> Result<LocalDirectory> {
        let parent = self.directory()?;
        create_dir(parent, rel, Modes::PRIVATE).map_err(|e| self.error(rel, e))?;
        let prepare = || -> io::Result<LocalDirectory> {
            #[cfg(unix)]
            let modes = prepare_dir(parent, rel, source)?;
            // There are none to keep.
            #[cfg(not(unix))]
            let modes = Modes::Applied {
                mask: source.unwrap_or(Modes::PRIVATE),
                setgid: 0,
            };
            let dir = parent.open_dir_nofollow(rel)?;
            let meta = dir.dir_metadata()?;
            Ok(LocalDirectory {
                rel: rel.to_owned(),
                identity: (meta.dev(), meta.ino()),
                display: self.display(rel),
                modes,
            })
        };
        let prepared = prepare().map_err(|e| self.error(rel, e));
        if prepared.is_err() {
            // No content has been copied. Do not adopt a pre-existing folder
            // as ours on a later attempt.
            let _ = parent.remove_dir(rel);
        }
        prepared
    }

    /// No truncation or writes before inspecting the opened object. A
    /// hardlink is as dangerous as a symlink for a predictable part name.
    /// Returns what the part already had, too.
    pub(crate) fn open_part(
        &self,
        rel: &Path,
        mode: Option<u32>,
    ) -> Result<(std::fs::File, u64, Kept)> {
        let err = |e| self.error(rel, e);
        let mut options = OpenOptions::new();
        options
            .create(true)
            .write(true)
            .truncate(false)
            .follow(FollowSymlinks::No);
        #[cfg(unix)]
        {
            use cap_std::fs::OpenOptionsExt;
            options.mode(mode.map_or(0o666, |m| 0o600 | (m & 0o066)));
        }
        #[cfg(not(unix))]
        let _ = mode;
        let dir = self.directory()?;
        let open = |options: &OpenOptions| -> Result<(std::fs::File, Metadata)> {
            let file = dir.open_with(rel, options).map_err(err)?;
            let meta = file.metadata().map_err(err)?;
            if !meta.is_file() || meta.nlink() != 1 {
                return Err(Error::Other(format!(
                    "{}: unsafe transfer part",
                    self.display(rel).display()
                )));
            }
            Ok((file.into_std(), meta))
        };
        let (file, meta) = open(&options)?;
        #[cfg(unix)]
        if let Some(mode) = mode {
            use cap_std::fs::PermissionsExt;
            let allowed = 0o600 | (mode & 0o066);
            let mut file = file;
            let mut limited = limit_mode(&file, allowed);
            // chmod cannot revoke an old reader's open descriptor: restart
            // in a private inode before adding any new bytes. Unless the
            // disk says yes and changes nothing: it has no permissions, and
            // another file there would be as open.
            let open_to_others = meta.permissions().mode() & !allowed & 0o077 != 0;
            if open_to_others && !matches!(limited, Ok(false)) {
                dir.remove_file(rel).map_err(err)?;
                options.create_new(true);
                (file, _) = open(&options)?;
                limited = limit_mode(&file, allowed);
            }
            let had = file.metadata().map_err(err)?.len();
            let kept = match limited {
                Ok(true) => Kept::All,
                _ => Kept::NotAll,
            };
            return Ok((file, had, kept));
        }
        Ok((file, meta.len(), Kept::All))
    }

    /// Puts a whole part in the place of `dest`, at once: on Windows too, a
    /// rename replaces the file there. If it cannot be, that one stays.
    pub(crate) fn install(&self, part: &Path, dest: &Path) -> Result<()> {
        let dir = self.directory()?;
        dir.rename(part, dir, dest).map_err(|e| self.error(part, e))
    }

    pub(crate) fn remove_part(&self, rel: &Path) -> Result<()> {
        self.directory()?
            .remove_file(rel)
            .map_err(|e| self.error(rel, e))
    }
}

/// Makes one folder, with `mode` where there are permissions.
fn create_dir(parent: &Dir, rel: &Path, mode: u32) -> io::Result<()> {
    let mut builder = cap_std::fs::DirBuilder::new();
    builder.recursive(false);
    #[cfg(unix)]
    {
        use cap_std::fs::DirBuilderExt;
        builder.mode(mode);
    }
    #[cfg(not(unix))]
    let _ = mode;
    parent.create_dir_with(rel, &builder)
}

/// As [`Remote::prepare_directory`](crate::Remote::prepare_directory), here.
#[cfg(unix)]
fn prepare_dir(parent: &Dir, rel: &Path, source: Option<u32>) -> io::Result<Modes> {
    use cap_std::fs::{OpenOptionsExt, PermissionsExt};
    let shown = || Ok::<_, io::Error>(parent.symlink_metadata(rel)?.permissions().mode());
    let born = shown()?;
    // Setting the mode whole would take it off.
    let setgid = born & Modes::SETGID;
    let private = match crate::local::set_named_mode(parent, rel, Modes::PRIVATE | setgid) {
        Ok(()) => crate::modes::applied(Modes::PRIVATE, Some(shown()?)),
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Err(e),
        Err(_) => false,
    };
    if !private {
        if let Some(mode) = Modes::instead(source, Some(born)) {
            parent.remove_dir(rel)?;
            create_dir(parent, rel, mode)?;
        }
        return Ok(Modes::Ignored);
    }
    // Measure the actual creation mask inside the private, empty directory.
    // Never change the process-wide umask.
    let dir = parent.open_dir_nofollow(rel)?;
    let probe = ".openward-directory-mode";
    let mut options = OpenOptions::new();
    options.write(true).create_new(true).mode(0o777);
    let meta = dir.open_with(probe, &options)?.metadata();
    dir.remove_file(probe)?;
    Ok(Modes::Applied {
        mask: meta?.permissions().mode() & 0o777,
        setgid,
    })
}

/// Takes from `file` the permissions that `allowed` does not have; whether
/// it shows none of them.
#[cfg(unix)]
fn limit_mode(file: &std::fs::File, allowed: u32) -> io::Result<bool> {
    use std::os::unix::fs::PermissionsExt;
    let extra = || Ok::<_, io::Error>(file.metadata()?.permissions().mode() & 0o7777 & !allowed);
    if extra()? == 0 {
        return Ok(true);
    }
    let mode = file.metadata()?.permissions().mode() & allowed;
    file.set_permissions(std::fs::Permissions::from_mode(mode))?;
    Ok(extra()? == 0)
}

fn entry(name: String, meta: &Metadata) -> Entry {
    let kind = if meta.is_symlink() {
        Kind::Link
    } else if meta.is_dir() {
        Kind::Dir
    } else if meta.is_file() {
        Kind::File
    } else {
        Kind::Other
    };
    #[cfg(unix)]
    let mode = {
        use cap_std::fs::PermissionsExt;
        Some(meta.permissions().mode() & 0o7777)
    };
    #[cfg(not(unix))]
    let mode = None;
    Entry {
        name,
        garbled: false,
        kind,
        link_dir: false,
        link_target: None,
        size: if kind == Kind::File { meta.len() } else { 0 },
        modified: meta
            .modified()
            .ok()
            .and_then(|t| t.into_std().duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64),
        mode,
        owner: None,
        group: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Seek, SeekFrom, Write};

    #[cfg(unix)]
    #[test]
    fn a_public_part_is_replaced_before_any_private_bytes_are_written() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("private.part");
        std::fs::write(&path, b"old public bytes").unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();
        let mut old_reader = std::fs::File::open(&path).unwrap();
        let old_inode = old_reader.metadata().unwrap().ino();
        let root = LocalRoot::destination(dir.path()).unwrap();
        let (mut file, had, _) = root
            .open_part(Path::new("private.part"), Some(0o600))
            .unwrap();
        assert_eq!(file.metadata().unwrap().permissions().mode() & 0o777, 0o600);
        assert_eq!(had, 0, "unsafe historical parts must restart");
        assert_ne!(file.metadata().unwrap().ino(), old_inode);
        file.write_all(b"new private bytes").unwrap();
        file.flush().unwrap();
        let mut exposed = Vec::new();
        old_reader.read_to_end(&mut exposed).unwrap();
        assert_eq!(exposed, b"old public bytes");
        assert_eq!(std::fs::read(&path).unwrap(), b"new private bytes");
    }

    #[test]
    fn regular_parts_resume_and_install_without_changing_their_names() {
        let dir = tempfile::tempdir().unwrap();
        let root = LocalRoot::destination(dir.path()).unwrap();
        let part = Path::new("file.ow-example.part");
        std::fs::write(dir.path().join(part), b"first").unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(
                dir.path().join(part),
                std::fs::Permissions::from_mode(0o600),
            )
            .unwrap();
        }
        let (mut file, had, _) = root.open_part(part, Some(0o600)).unwrap();
        assert_eq!(had, 5);
        file.seek(SeekFrom::Start(had)).unwrap();
        file.write_all(b" second").unwrap();
        drop(file);
        root.install(part, Path::new("file")).unwrap();
        assert_eq!(
            std::fs::read(dir.path().join("file")).unwrap(),
            b"first second"
        );
        assert!(!root.exists(part).unwrap());
        // Over a file that is there.
        std::fs::write(dir.path().join(part), b"second").unwrap();
        root.install(part, Path::new("file")).unwrap();
        assert_eq!(std::fs::read(dir.path().join("file")).unwrap(), b"second");
        assert!(!root.exists(part).unwrap());
    }

    /// Another program has the part open, as an antivirus does.
    #[cfg(windows)]
    #[test]
    fn a_part_that_cannot_move_leaves_the_old_file() {
        use std::os::windows::fs::OpenOptionsExt;
        let dir = tempfile::tempdir().unwrap();
        let at = |name: &str| dir.path().join(name);
        std::fs::write(at("file"), b"old").unwrap();
        std::fs::write(at("file.part"), b"new").unwrap();
        let root = LocalRoot::destination(dir.path()).unwrap();
        let install = || root.install(Path::new("file.part"), Path::new("file"));
        let mut options = std::fs::File::options();
        let held = options.read(true).share_mode(0).open(at("file.part"));
        let held = held.unwrap();
        assert!(install().is_err());
        assert_eq!(std::fs::read(at("file")).unwrap(), b"old");
        drop(held);
        install().unwrap();
        assert_eq!(std::fs::read(at("file")).unwrap(), b"new");
    }

    #[test]
    fn a_part_hardlink_is_rejected_before_writing_or_truncating() {
        let dir = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        let sentinel = outside.path().join("keep");
        std::fs::write(&sentinel, b"outside sentinel").unwrap();
        let before = std::fs::metadata(&sentinel).unwrap();
        std::fs::hard_link(&sentinel, dir.path().join("file.part")).unwrap();
        let root = LocalRoot::destination(dir.path()).unwrap();
        assert!(root.open_part(Path::new("file.part"), Some(0o600)).is_err());
        let after = std::fs::metadata(&sentinel).unwrap();
        assert_eq!(std::fs::read(&sentinel).unwrap(), b"outside sentinel");
        assert_eq!(before.modified().unwrap(), after.modified().unwrap());
        assert_eq!(before.permissions(), after.permissions());
    }

    /// What has a path now is only written or read if it is what had it.
    #[test]
    fn a_root_let_go_of_is_known_again() {
        let dir = tempfile::tempdir().unwrap();
        let (file, folder) = (dir.path().join("file"), dir.path().join("folder"));
        std::fs::write(&file, b"mine").unwrap();
        std::fs::create_dir(&folder).unwrap();
        let (was_file, was_folder) = (
            LocalRoot::source(&file).unwrap().id().unwrap(),
            LocalRoot::destination(&folder).unwrap().id().unwrap(),
        );
        // Both are written to, and go on being themselves.
        std::fs::write(&file, b"mine, and longer").unwrap();
        std::fs::write(folder.join("new"), b"new").unwrap();
        let again = || (LocalRoot::source(&file).unwrap()).if_still(&was_file, false, &[]);
        assert!(again().is_ok());
        let folder_again = || LocalRoot::destination(&folder).unwrap();
        let is_still = |was: &LocalId, loosely, parts: &[PathBuf]| {
            folder_again().if_still(was, loosely, parts).is_ok()
        };
        assert!(is_still(&was_folder, false, &[]));
        // Its disk calls it something else now: a part tells it, not a folder
        // nor what is not there.
        let other = was_folder.renumbered();
        std::fs::create_dir(folder.join("folder")).unwrap();
        assert!(!is_still(&other, false, &[]));
        assert!(!is_still(&other, false, &["folder".into(), "gone".into()]));
        assert!(is_still(&other, false, &["gone".into(), "new".into()]));
        // As an editor saves: another file, moved over it.
        std::fs::write(dir.path().join("saved"), b"another").unwrap();
        std::fs::rename(dir.path().join("saved"), &file).unwrap();
        assert_eq!(
            again().map(|_| ()),
            Err(Error::Changed(file.display().to_string()))
        );
        std::fs::rename(&folder, dir.path().join("before")).unwrap();
        std::fs::create_dir(&folder).unwrap();
        assert!(!is_still(&was_folder, false, &["new".into()]));
        assert!(is_still(&was_folder, true, &[]));
    }

    #[test]
    fn a_selected_file_retains_its_authority_and_original_part_hash_input() {
        let dir = tempfile::tempdir().unwrap();
        let selected = dir.path().join("selected");
        std::fs::write(&selected, b"selected bytes").unwrap();
        let root = LocalRoot::source(&selected).unwrap();
        assert_eq!(root.display(Path::new("")), selected);
        let (mut file, e) = root.open_source(Path::new("")).unwrap();
        assert_eq!(e.size, 14);
        let mut data = String::new();
        file.read_to_string(&mut data).unwrap();
        assert_eq!(data, "selected bytes");
        // Independent offsets are essential when a paused copy resumes.
        let (mut again, _) = root.open_source(Path::new("")).unwrap();
        let mut data = String::new();
        again.read_to_string(&mut data).unwrap();
        assert_eq!(data, "selected bytes");
    }

    #[cfg(unix)]
    #[test]
    fn uploads_reject_outside_links_at_expansion_and_again_at_the_actual_open() {
        use std::os::unix::fs::symlink;
        let selected = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        std::fs::write(outside.path().join("secret"), b"not selected").unwrap();
        std::fs::write(selected.path().join("safe"), b"selected").unwrap();
        std::fs::create_dir(selected.path().join("sub")).unwrap();
        symlink("../safe", selected.path().join("sub/internal")).unwrap();
        let root = LocalRoot::source(selected.path()).unwrap();
        let walked = root.walk().unwrap();
        assert!(walked.left_out.is_empty());
        let items = walked.found;
        assert!(items.iter().any(|(p, _)| p == Path::new("sub/internal")));
        let (mut internal, _) = root.open_source(Path::new("sub/internal")).unwrap();
        let mut text = String::new();
        internal.read_to_string(&mut text).unwrap();
        assert_eq!(text, "selected");
        // A source replaced after expansion (or while paused) cannot escape.
        std::fs::remove_file(selected.path().join("safe")).unwrap();
        symlink(outside.path().join("secret"), selected.path().join("safe")).unwrap();
        let safe = selected.path().join("safe").display().to_string();
        assert_eq!(
            root.open_source(Path::new("safe")).map(|_| ()),
            Err(Error::Outside(safe.clone()))
        );
        // Neither listed to copy nor a reason to copy nothing: it is named,
        // and so is what led to it.
        let walked = root.walk().unwrap();
        let rels: Vec<_> = walked.found.iter().map(|(p, _)| p.as_path()).collect();
        assert_eq!(rels, [Path::new("sub")]);
        let internal = selected.path().join("sub/internal").display().to_string();
        assert_eq!(
            walked.left_out,
            [Error::Outside(safe), Error::Outside(internal)]
        );
        // Selecting that top-level link explicitly is an authorized action.
        let explicit = LocalRoot::source(&selected.path().join("safe")).unwrap();
        let (mut file, _) = explicit.open_source(Path::new("")).unwrap();
        let mut text = String::new();
        file.read_to_string(&mut text).unwrap();
        assert_eq!(text, "not selected");
    }

    /// Nothing of a folder is passed over in silence.
    #[cfg(unix)]
    #[test]
    fn walk_names_folder_links_and_special_files() {
        let selected = tempfile::tempdir().unwrap();
        let at = |rel: &str| selected.path().join(rel);
        std::fs::create_dir(at("folder")).unwrap();
        std::fs::write(at("folder/file"), b"file").unwrap();
        std::os::unix::fs::symlink("folder", at("link")).unwrap();
        let fifo = std::process::Command::new("mkfifo")
            .arg(at("pipe"))
            .status();
        assert!(fifo.unwrap().success());
        let walked = LocalRoot::source(selected.path()).unwrap().walk().unwrap();
        let rels: Vec<_> = walked.found.iter().map(|(p, _)| p.as_path()).collect();
        assert_eq!(rels, [Path::new("folder"), Path::new("folder/file")]);
        let shown = |rel| at(rel).display().to_string();
        assert_eq!(
            walked.left_out,
            [
                Error::FolderLink(shown("link")),
                Error::Special(shown("pipe"))
            ]
        );
    }

    #[cfg(unix)]
    #[test]
    fn downloads_never_follow_prepared_file_or_directory_links() {
        use std::os::unix::fs::symlink;
        let selected = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        let sentinel = outside.path().join("keep");
        std::fs::write(&sentinel, b"outside sentinel").unwrap();
        let before = std::fs::metadata(&sentinel).unwrap();
        let root = LocalRoot::destination(selected.path()).unwrap();
        symlink(&sentinel, selected.path().join("file.part")).unwrap();
        symlink(outside.path(), selected.path().join("folder")).unwrap();
        assert!(root.open_part(Path::new("file.part"), Some(0o700)).is_err());
        assert!(
            root.open_part(Path::new("folder/keep"), Some(0o700))
                .is_err()
        );
        assert!(root.mkdir(Path::new("folder/new"), None).is_err());
        assert!(root.remove_part(Path::new("folder/keep")).is_err());
        assert!(root.stat(Path::new("folder")).is_err());
        let after = std::fs::metadata(&sentinel).unwrap();
        assert_eq!(std::fs::read(&sentinel).unwrap(), b"outside sentinel");
        assert_eq!(before.modified().unwrap(), after.modified().unwrap());
        assert_eq!(before.permissions(), after.permissions());
        assert!(!outside.path().join("new").exists());
    }

    #[cfg(unix)]
    #[test]
    fn replacing_an_ambient_parent_does_not_redirect_writes_or_cancellation() {
        use std::os::unix::fs::symlink;
        let base = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        let selected = base.path().join("selected");
        std::fs::create_dir(&selected).unwrap();
        std::fs::write(outside.path().join("file.part"), b"keep outside").unwrap();
        let root = LocalRoot::destination(&selected).unwrap();
        std::fs::rename(&selected, base.path().join("original")).unwrap();
        symlink(outside.path(), &selected).unwrap();
        let (mut file, ..) = root.open_part(Path::new("file.part"), None).unwrap();
        file.write_all(b"download").unwrap();
        drop(file);
        root.remove_part(Path::new("file.part")).unwrap();
        assert!(!base.path().join("original/file.part").exists());
        assert_eq!(
            std::fs::read(outside.path().join("file.part")).unwrap(),
            b"keep outside"
        );
        // A directory selected through a top-level link remains supported.
        let explicit = LocalRoot::destination(&selected).unwrap();
        assert!(explicit.exists(Path::new("file.part")).unwrap());
    }
    #[cfg(unix)]
    #[test]
    fn new_transfer_directories_are_private_before_contents_are_copied() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        let root = LocalRoot::destination(tmp.path()).unwrap();
        root.mkdir(Path::new("copy"), None).unwrap();
        assert_eq!(
            std::fs::metadata(tmp.path().join("copy"))
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
    }

    /// A folder whose files are its group's hands that down: the new ones in
    /// it are too, before and after their tree is whole. (macOS hands the
    /// group down without the bit.)
    #[cfg(target_os = "linux")]
    #[test]
    fn a_new_folder_keeps_the_setgid_it_inherits() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        std::fs::set_permissions(tmp.path(), std::fs::Permissions::from_mode(0o2775)).unwrap();
        let root = LocalRoot::destination(tmp.path()).unwrap();
        let created = root.mkdir(Path::new("copy"), Some(0o750)).unwrap();
        let path = tmp.path().join("copy");
        let mode = || std::fs::metadata(&path).unwrap().permissions().mode() & 0o7777;
        assert_eq!(mode(), 0o2700);
        assert_eq!(created.finish(&root, Some(0o750), None), Ok(Kept::All));
        assert_eq!(mode(), 0o2750);
    }

    /// Where a file cannot be made private, its part is not begun again each
    /// time for not being so.
    #[cfg(unix)]
    #[test]
    fn a_part_on_a_disk_without_modes_goes_on() {
        let Some(disk) = std::env::var_os("OPENWARD_FAT_DIR").filter(|v| !v.is_empty()) else {
            eprintln!("no disk without permissions: skipped");
            return;
        };
        let dir = tempfile::tempdir_in(disk).unwrap();
        let root = LocalRoot::destination(dir.path()).unwrap();
        let part = Path::new("private.part");
        let (mut file, had, kept) = root.open_part(part, Some(0o600)).unwrap();
        assert_eq!((had, kept), (0, Kept::NotAll));
        file.write_all(b"half").unwrap();
        drop(file);
        let (_, had, kept) = root.open_part(part, Some(0o600)).unwrap();
        assert_eq!((had, kept), (4, Kept::NotAll));
        let made = root.mkdir(Path::new("copy"), Some(0o750)).unwrap();
        assert_eq!(
            made.finish(&root, Some(0o750), Some(1_577_836_800)),
            Ok(Kept::NotAll)
        );
    }

    #[cfg(unix)]
    #[test]
    fn many_pending_directories_do_not_exhaust_descriptors() {
        if std::env::var_os("OPENWARD_TEST_DIRECTORY_NOFILE").is_some() {
            use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
            let tmp = tempfile::tempdir().unwrap();
            let root = LocalRoot::destination(tmp.path()).unwrap();
            let old = getrlimit(Resource::Nofile);
            setrlimit(
                Resource::Nofile,
                Rlimit {
                    current: Some(128),
                    maximum: old.maximum,
                },
            )
            .unwrap();
            let pending: Vec<_> = (0..512)
                .map(|i| root.mkdir(Path::new(&format!("dir-{i}")), None).unwrap())
                .collect();
            assert_eq!(pending.len(), 512);
            std::fs::File::open(tmp.path()).unwrap();
            return;
        }
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "transfer_local::tests::many_pending_directories_do_not_exhaust_descriptors",
                "--test-threads=1",
                "--nocapture",
            ])
            .env("OPENWARD_TEST_DIRECTORY_NOFILE", "1")
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{}{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
    }

    #[cfg(unix)]
    #[test]
    fn directory_finalization_respects_each_process_umask() {
        use std::os::unix::fs::PermissionsExt;
        if let Ok(mask) = std::env::var("OPENWARD_TEST_DIRECTORY_UMASK") {
            let tmp = tempfile::tempdir().unwrap();
            let root = LocalRoot::destination(tmp.path()).unwrap();
            let process_mask = rustix::fs::RawMode::from_str_radix(&mask, 8).unwrap();
            let mask = u32::from_str_radix(&mask, 8).unwrap();
            rustix::process::umask(rustix::fs::Mode::from_bits_truncate(process_mask));
            let created = root.mkdir(Path::new("copy"), None).unwrap();
            let path = tmp.path().join("copy");
            let mode = || std::fs::metadata(&path).unwrap().permissions().mode() & 0o7777;
            assert_eq!(mode(), 0o700);
            assert!(std::fs::read_dir(&path).unwrap().next().is_none());
            created
                .finish(&root, Some(0o4755), Some(1_577_836_800))
                .unwrap();
            assert_eq!(mode(), 0o755 & !mask);
            assert_eq!(
                std::fs::metadata(&path)
                    .unwrap()
                    .modified()
                    .unwrap()
                    .duration_since(UNIX_EPOCH)
                    .unwrap()
                    .as_secs(),
                1_577_836_800
            );
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o700)).unwrap();
            return;
        }
        for mask in ["000", "027", "077", "777"] {
            let output = std::process::Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "transfer_local::tests::directory_finalization_respects_each_process_umask",
                    "--test-threads=1",
                    "--nocapture",
                ])
                .env("OPENWARD_TEST_DIRECTORY_UMASK", mask)
                .output()
                .unwrap();
            assert!(
                output.status.success(),
                "umask {mask}: {}{}",
                String::from_utf8_lossy(&output.stdout),
                String::from_utf8_lossy(&output.stderr)
            );
        }
    }

    #[cfg(unix)]
    #[test]
    fn final_directory_metadata_rejects_replacement_of_the_recorded_identity() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let tmp = tempfile::tempdir().unwrap();
        let root = LocalRoot::destination(tmp.path()).unwrap();
        let created = root.mkdir(Path::new("copy"), None).unwrap();
        std::fs::rename(tmp.path().join("copy"), tmp.path().join("original")).unwrap();
        let outside = tempfile::tempdir().unwrap();
        std::fs::set_permissions(outside.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        symlink(outside.path(), tmp.path().join("copy")).unwrap();
        assert!(created.finish(&root, Some(0o500), None).is_err());
        assert_eq!(
            std::fs::metadata(tmp.path().join("original"))
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
        assert_eq!(
            std::fs::metadata(outside.path())
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o700
        );
    }
}
