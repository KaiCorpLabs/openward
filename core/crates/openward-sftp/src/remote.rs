//! A server's files over SFTP (version 3, with OpenSSH's extensions when
//! the server has them).

use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use russh_sftp::client::rawsession::Limits;
use russh_sftp::protocol::{FileAttributes, OpenFlags, StatusCode};
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::task::JoinSet;

use crate::entry::{Entry, Kind};
use crate::flight::InFlight;
use crate::modes::{Kept, Modes, applied};
use crate::open::Open;
use crate::raw::Raw;
use crate::{Error, Result, Work, file_name, is_name, join};

/// How many links of a listing are asked about at once: a directory of
/// thousands of them (`/usr/lib`, `node_modules/.bin`) no longer queues
/// thousands of requests on the channel.
const LINKS_AT_ONCE: usize = 32;
/// How long a listing gathers entries before it hands over more of them.
const GATHER: Duration = Duration::from_millis(250);
/// How many directories a walk lists at once: far away, a folder with many
/// below it no longer waits for the 4 round trips of each listing (open,
/// read, read to the end, close) one after another.
const DIRS_AT_ONCE: usize = 8;

/// The most a request reads or writes: what OpenSSH's `sftp-server` takes
/// (its `limits@openssh.com` says 255 KiB), within russh-sftp's 256 KiB
/// packets.
const MAX_CHUNK: u32 = 255 * 1024;
/// Without the limits extension: what every server must take.
const SAFE_CHUNK: u32 = 32 * 1024;
/// How long a server that has something to answer may say nothing before it
/// is taken for lost.
const PATIENCE: Duration = Duration::from_secs(60);

/// What a [`walk`](Remote::walk) found below a folder.
#[derive(Clone, Debug)]
pub struct Walked {
    /// Path relative to the folder, and what is there.
    pub found: Vec<(String, Entry)>,
    /// What cannot be copied from there, and why.
    pub left_out: Vec<Error>,
}

/// Part of a listing, as it comes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Batch {
    /// New entries. Links are not followed yet: neither where they point nor
    /// whether that is a folder is known.
    Entries(Vec<Entry>),
    /// Links already given, now followed: they replace those of their name.
    Links(Vec<Entry>),
}

/// Whether what a listing has gathered is to be handed over, with `sent`
/// entries given before, `pending` waiting and the last ones given `since`
/// ago. The first ones at once; then in parts that grow with the listing, as
/// whoever shows it sorts it all again with each.
fn due(sent: usize, pending: usize, since: Duration) -> bool {
    pending > 0 && (sent == 0 || (since >= GATHER && pending >= sent / 4))
}

/// Gathers a listing and hands it over in parts.
struct Gather<F> {
    give: F,
    pending: Vec<Entry>,
    sent: usize,
    last: Instant,
}

impl<F: FnMut(Batch) -> bool> Gather<F> {
    fn new(give: F) -> Self {
        Self {
            give,
            pending: Vec::new(),
            sent: 0,
            last: Instant::now(),
        }
    }

    /// Some more; handed over, as `batch`, if it is time.
    fn add(&mut self, more: Vec<Entry>, batch: fn(Vec<Entry>) -> Batch) -> Result<()> {
        self.pending.extend(more);
        if due(self.sent, self.pending.len(), self.last.elapsed()) {
            self.flush(batch)?;
        }
        Ok(())
    }

    /// Hands over what is left. Fails if nobody wants it any more.
    fn flush(&mut self, batch: fn(Vec<Entry>) -> Batch) -> Result<()> {
        if self.pending.is_empty() {
            return Ok(());
        }
        self.sent += self.pending.len();
        self.last = Instant::now();
        if (self.give)(batch(std::mem::take(&mut self.pending))) {
            Ok(())
        } else {
            Err(Error::Cancelled)
        }
    }
}

pub struct Remote {
    pub(crate) raw: Arc<Raw>,
    posix_rename: bool,
    pub(crate) read_len: u32,
    pub(crate) write_len: u32,
    home: String,
}

/// Whether `ours` and `theirs` may be the same thing, that its server finds
/// by both names because it does not tell their case.
fn may_be_one(from: &str, ours: Entry, to: &str, theirs: Entry) -> bool {
    let named = Entry {
        name: ours.name.clone(),
        ..theirs
    };
    crate::parent(from) == crate::parent(to)
        && crate::differ_in_case(file_name(from), file_name(to))
        && ours == named
}

/// Where to put `path` out of its place, beside it.
fn aside(path: &str, suffix: &str) -> String {
    join(
        &crate::parent(path),
        &crate::name_aside(file_name(path), suffix),
    )
}

/// Renames `from` to `to`, that nothing has: a server refuses if it does.
async fn rename_to_free(raw: &Raw, from: &str, to: &str) -> Result<()> {
    (raw.ask(|raw| raw.rename(from, to)).await)
        .map(|_| ())
        .map_err(|e| Error::sftp(from, e))
}

/// Puts back in `path` what was moved to `aside`, as `why` the rest could not
/// be. If it cannot be either, `why` says where it is.
async fn put_back(raw: &Raw, aside: &str, path: &str, why: Error) -> Error {
    match rename_to_free(raw, aside, path).await {
        Ok(()) => why,
        Err(_) if why == Error::Lost => why,
        Err(_) => Error::Other(format!("{why}; what was at {path} is now {aside}")),
    }
}

/// Puts `from` in the place of the file `to` of a server that does not
/// replace: the old one is set aside, not deleted, until the new one is in
/// its place, and comes back if it cannot be. The name it has if it could
/// not be deleted.
async fn replace(raw: &Raw, from: &str, to: &str) -> Result<Option<String>> {
    let aside = aside(to, "old");
    rename_to_free(raw, to, &aside).await?;
    if let Err(e) = rename_to_free(raw, from, to).await {
        return Err(put_back(raw, &aside, to, e).await);
    }
    let removed = raw.ask(|raw| raw.remove(aside.as_str())).await;
    Ok(removed.is_err().then_some(aside))
}

/// Renames `from` to `to`, which differ in case and look the same. Whether
/// they were one is seen by what is left with `from` out of the way.
async fn change_case(raw: &Raw, from: &str, to: &str) -> Result<()> {
    let aside = aside(from, "tmp");
    rename_to_free(raw, from, &aside).await?;
    let renamed = match raw.ask(|raw| raw.lstat(to)).await {
        Ok(_) => Err(Error::Exists(to.to_owned())),
        Err(e) => match Error::sftp(to, e) {
            Error::NotFound(_) => rename_to_free(raw, &aside, to).await,
            e => Err(e),
        },
    };
    match renamed {
        Ok(()) => Ok(()),
        Err(e) => Err(put_back(raw, &aside, from, e).await),
    }
}

impl Remote {
    /// Starts SFTP on `stream` (the subsystem channel).
    pub async fn open<S>(stream: S) -> Result<Arc<Self>>
    where
        S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    {
        Self::open_with(stream, PATIENCE).await
    }

    /// [`open`](Self::open) with another patience.
    pub(crate) async fn open_with<S>(stream: S, patience: Duration) -> Result<Arc<Self>>
    where
        S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    {
        let lost = |e| Error::sftp("sftp", e);
        let mut raw = Raw::new(stream, patience);
        let version = raw.ask(|raw| raw.init()).await.map_err(lost)?;
        let has = |name: &str, v: &str| version.extensions.get(name).is_some_and(|x| x == v);
        let (mut read_len, mut write_len) = (SAFE_CHUNK, SAFE_CHUNK);
        if has(russh_sftp::extensions::LIMITS, "1") {
            let limits = raw.ask(|raw| raw.limits()).await.map_err(lost)?;
            let cap = |n: u64| {
                if n == 0 {
                    MAX_CHUNK
                } else {
                    n.min(u64::from(MAX_CHUNK)) as u32
                }
            };
            read_len = cap(limits.max_read_len);
            write_len = cap(limits.max_write_len);
            raw.set_limits(Limits::from(limits));
        }
        let home = match raw.ask(|raw| raw.realpath(".")).await {
            Ok(name) => name.files.into_iter().next().map(|f| f.filename),
            Err(_) => None,
        }
        .unwrap_or_else(|| "/".to_owned());
        Ok(Arc::new(Self {
            raw: Arc::new(raw),
            posix_rename: has("posix-rename@openssh.com", "1"),
            read_len,
            write_len,
            home,
        }))
    }

    /// Where the server starts (the user's home, usually).
    pub fn home(&self) -> &str {
        &self.home
    }

    /// The absolute form of `path`, `..` and links resolved.
    pub async fn realpath(&self, path: &str) -> Result<String> {
        let name = self
            .raw
            .ask(|raw| raw.realpath(path))
            .await
            .map_err(|e| Error::sftp(path, e))?;
        name.files
            .into_iter()
            .next()
            .map(|f| f.filename)
            .ok_or_else(|| Error::NotFound(path.to_owned()))
    }

    /// What is in a directory, `.` and `..` left out, in no order. Links
    /// say where they point and whether that is a directory. A name that
    /// is a path (`a/b`, `../x`) is left out too: only a hostile server
    /// sends one.
    pub async fn list(&self, dir: &str) -> Result<Vec<Entry>> {
        let mut out = Vec::new();
        let mut followed = HashMap::new();
        let gather = |batch| {
            match batch {
                Batch::Entries(more) => out.extend(more),
                Batch::Links(links) => {
                    followed.extend(links.into_iter().map(|e| (e.name.clone(), e)));
                }
            }
            true
        };
        self.list_batches(dir, &Work::default(), gather).await?;
        for e in out.iter_mut().filter(|e| e.kind == Kind::Link) {
            if let Some(link) = followed.get(&e.name) {
                e.clone_from(link);
            }
        }
        Ok(out)
    }

    /// [`list`](Self::list), handed to `give` as it comes: first what there
    /// is, and then its links, followed. It stops with [`Error::Cancelled`]
    /// when `give` says that nobody wants more.
    pub async fn list_batches(
        &self,
        dir: &str,
        work: &Work,
        give: impl FnMut(Batch) -> bool + Send,
    ) -> Result<()> {
        let mut gather = Gather::new(give);
        let mut links = Vec::new();
        self.read_dir_by_parts(dir, work, |more| {
            links.extend(more.iter().filter(|e| e.kind == Kind::Link).cloned());
            gather.add(more, Batch::Entries)
        })
        .await?;
        gather.flush(Batch::Entries)?;
        let followed = |link: &Entry| gather.add(vec![link.clone()], Batch::Links);
        let nowhere = (self.follow_links(dir, &mut links, true, work, followed)).await?;
        // Those it did not get to ask about are not links to nothing.
        if nowhere.iter().any(|(_, e)| *e == Error::Lost) {
            return Err(Error::Lost);
        }
        gather.flush(Batch::Links)
    }

    /// [`list`](Self::list) without asking where links point: what
    /// removing or changing modes needs, which never follows them.
    async fn read_dir(&self, dir: &str, work: &Work) -> Result<Vec<Entry>> {
        let mut out = Vec::new();
        self.read_dir_by_parts(dir, work, |more| {
            out.extend(more);
            Ok(())
        })
        .await?;
        Ok(out)
    }

    /// Hands to `each` what every answer of the server brings of a folder.
    async fn read_dir_by_parts(
        &self,
        dir: &str,
        work: &Work,
        mut each: impl FnMut(Vec<Entry>) -> Result<()> + Send,
    ) -> Result<()> {
        work.check()?;
        let open = self.open_dir(dir).await?;
        let result = loop {
            if let Err(e) = work.check() {
                break Err(e);
            }
            match self.raw.ask(|raw| raw.readdir(open.id())).await {
                Ok(name) => {
                    // Not `.`, `..`, nor names no server should send.
                    let entries = (name.files.into_iter())
                        .filter(|f| is_name(&f.filename))
                        .map(|f| Entry::remote(f.filename, &f.longname, &f.attrs))
                        .collect();
                    if let Err(e) = each(entries) {
                        break Err(e);
                    }
                }
                Err(russh_sftp::client::error::Error::Status(s))
                    if s.status_code == StatusCode::Eof =>
                {
                    break Ok(());
                }
                Err(e) => break Err(Error::sftp(dir, e)),
            }
        };
        let _ = open.close(dir).await;
        result
    }

    /// Opens a folder to list it.
    pub(crate) async fn open_dir(&self, path: &str) -> Result<Open> {
        let (raw, dir) = (Arc::clone(&self.raw), path.to_owned());
        Open::when(
            &self.raw,
            async move { raw.ask(|raw| raw.opendir(dir)).await },
        )
        .await
        .map_err(|e| Error::sftp(path, e))
    }

    /// Fills in what links point to, [`LINKS_AT_ONCE`] at a time, and with
    /// `target` where (a `readlink` more each). `each` sees every one as it
    /// is answered. Returns those that lead to no file or folder, by their
    /// place in `entries`, and why.
    async fn follow_links(
        &self,
        dir: &str,
        entries: &mut [Entry],
        target: bool,
        work: &Work,
        mut each: impl FnMut(&Entry) -> Result<()> + Send,
    ) -> Result<Vec<(usize, Error)>> {
        let mut links = entries
            .iter()
            .enumerate()
            .filter(|(_, e)| e.kind == Kind::Link)
            .map(|(i, e)| (i, join(dir, &e.name)))
            .collect::<Vec<_>>()
            .into_iter();
        let mut asks = JoinSet::new();
        let mut nowhere = Vec::new();
        loop {
            // Given up, the answers on their way are not waited for: they
            // open nothing.
            work.check()?;
            while asks.len() < LINKS_AT_ONCE
                && let Some((i, path)) = links.next()
            {
                let raw = Arc::clone(&self.raw);
                asks.spawn(async move {
                    let to = async {
                        if !target {
                            return None;
                        }
                        let to = raw.ask(|raw| raw.readlink(path.as_str())).await.ok()?;
                        to.files.into_iter().next().map(|f| f.filename)
                    };
                    let (to, attrs) = tokio::join!(to, raw.ask(|raw| raw.stat(path.as_str())));
                    let attrs = attrs.map(|a| a.attrs).map_err(|e| {
                        match Error::sftp(&path, e) {
                            e @ (Error::Lost | Error::Denied(_)) => e,
                            // Not there, or going round in circles.
                            _ => Error::Broken(path.clone()),
                        }
                    });
                    (i, to, attrs)
                });
            }
            let Some(done) = asks.join_next().await else {
                break;
            };
            let Ok((i, to, attrs)) = done else { continue };
            let e = &mut entries[i];
            e.link_target = to;
            e.follow_target(attrs.as_ref().ok());
            each(e)?;
            match attrs {
                Ok(a) if crate::entry::kind(&a) == Kind::Other => {
                    nowhere.push((i, Error::Special(join(dir, &e.name))));
                }
                Ok(_) => {}
                Err(e) => nowhere.push((i, e)),
            }
        }
        Ok(nowhere)
    }

    /// The entry at `path`, links followed; `None` if there is nothing.
    pub async fn stat(&self, path: &str) -> Result<Option<Entry>> {
        self.attrs(path, true).await
    }

    /// The entry at `path` itself, links not followed.
    pub async fn lstat(&self, path: &str) -> Result<Option<Entry>> {
        self.attrs(path, false).await
    }

    /// The user and group ids `path` itself belongs to, when the server
    /// says; `None` if there is nothing.
    pub async fn owner_ids(&self, path: &str) -> Result<Option<(u32, u32)>> {
        match self.raw.ask(|raw| raw.lstat(path)).await {
            Ok(a) => Ok(a.attrs.uid.zip(a.attrs.gid)),
            Err(e) => match Error::sftp(path, e) {
                Error::NotFound(_) => Ok(None),
                e => Err(e),
            },
        }
    }

    async fn attrs(&self, path: &str, follow: bool) -> Result<Option<Entry>> {
        let r = if follow {
            self.raw.ask(|raw| raw.stat(path)).await
        } else {
            self.raw.ask(|raw| raw.lstat(path)).await
        };
        match r {
            Ok(a) => Ok(Some(Entry::remote(
                file_name(path).to_owned(),
                "",
                &a.attrs,
            ))),
            Err(e) => match Error::sftp_name(path, e) {
                Error::NotFound(_) => Ok(None),
                e => Err(e),
            },
        }
    }

    pub async fn mkdir(&self, path: &str) -> Result<()> {
        let made = self.raw.ask(|raw| raw.mkdir(path, FileAttributes::empty()));
        match made.await {
            Ok(_) => Ok(()),
            // Servers answer a plain "failure" when it exists: say so.
            Err(e) => match self.lstat(path).await {
                Ok(Some(_)) => Err(Error::Exists(path.to_owned())),
                _ => Err(Error::sftp(path, e)),
            },
        }
    }

    /// A transfer owns a directory only after an acknowledged exclusive
    /// mkdir. It stays private until the entire tree has been copied.
    pub(crate) async fn mkdir_private(&self, path: &str) -> Result<()> {
        self.mkdir_new(path, Modes::PRIVATE).await
    }

    async fn mkdir_new(&self, path: &str, mode: u32) -> Result<()> {
        let attrs = FileAttributes {
            permissions: Some(mode),
            ..FileAttributes::empty()
        };
        self.raw
            .ask(|raw| raw.mkdir(path, attrs))
            .await
            .map(|_| ())
            .map_err(|e| Error::sftp_name(path, e))
    }

    /// The mode a folder the job made shows, if its server says it.
    async fn directory_mode(&self, path: &str) -> Result<Option<u32>> {
        match self.lstat(path).await? {
            // Without a mode, its kind is not known either.
            Some(e) if e.mode.is_none() || e.kind == Kind::Dir => Ok(e.mode),
            _ => Err(Error::Changed(path.to_owned())),
        }
    }

    /// Makes sure that a folder just made, and empty, is private, and sees
    /// what its server does with permissions. `source` is what the folder it
    /// is a copy of has.
    pub(crate) async fn prepare_directory(&self, path: &str, source: Option<u32>) -> Result<Modes> {
        let born = self.directory_mode(path).await?;
        // Setting the mode whole would take it off.
        let setgid = born.unwrap_or(0) & Modes::SETGID;
        let private = match self.set_mode(path, Modes::PRIVATE | setgid).await {
            Ok(()) => applied(Modes::PRIVATE, self.directory_mode(path).await?),
            Err(e @ (Error::Lost | Error::NotFound(_))) => return Err(e),
            Err(_) => false,
        };
        if !private {
            if let Some(mode) = Modes::instead(source, born) {
                self.raw
                    .ask(|raw| raw.rmdir(path))
                    .await
                    .map_err(|e| Error::sftp(path, e))?;
                self.mkdir_new(path, mode).await?;
            }
            return Ok(Modes::Ignored);
        }
        // Observe the server's creation mask without asking it to widen the
        // final copied directory beyond that mask. This file is empty and
        // lives only inside the job's private directory.
        let probe = join(path, ".openward-directory-mode");
        let handle = self.open_write(&probe, true, Some(0o777)).await?;
        let mode = self.stat_handle(&probe, &handle).await.and_then(|e| {
            e.mode
                .ok_or_else(|| Error::Other(format!("{path}: permissions are unavailable")))
        });
        let closed = handle.close(&probe).await;
        let removed = self.remove_file(&probe).await;
        let mode = mode?;
        closed?;
        removed?;
        Ok(Modes::Applied {
            mask: mode & 0o777,
            setgid,
        })
    }

    /// Gives a folder whose tree is whole its last mode (`None`: it is left
    /// alone) and its date.
    pub(crate) async fn finish_directory(
        &self,
        path: &str,
        mode: Option<u32>,
        modified: Option<i64>,
    ) -> Result<Kept> {
        let Some(mode) = mode else {
            return match self.set_attrs(path, None, modified).await {
                Err(Error::Lost) => Err(Error::Lost),
                _ => Ok(Kept::NotAll),
            };
        };
        let kept = match self.set_attrs(path, Some(mode), modified).await {
            Ok(()) => Kept::All,
            Err(e @ (Error::Lost | Error::NotFound(_))) => return Err(e),
            // For its date, it is not left closed.
            Err(_) => {
                self.set_mode(path, mode).await?;
                Kept::NotAll
            }
        };
        if applied(mode, self.directory_mode(path).await?) {
            Ok(kept)
        } else {
            Ok(Kept::NotAll)
        }
    }

    /// Renames `from` to `to`. With `overwrite`, a file replaces the one at
    /// `to`, at once where the server can (`posix-rename`); never a folder.
    /// Without it nothing is replaced, but a name can change only its case
    /// on a server that finds a file by both. Returns the name that what was
    /// replaced has now, if it could not be deleted.
    pub async fn rename(&self, from: &str, to: &str, overwrite: bool) -> Result<Option<String>> {
        if overwrite && self.posix_rename {
            let mut data = Vec::with_capacity(8 + from.len() + to.len());
            for s in [from, to] {
                data.extend_from_slice(&(s.len() as u32).to_be_bytes());
                data.extend_from_slice(s.as_bytes());
            }
            let reply = self
                .raw
                .ask(|raw| raw.extended("posix-rename@openssh.com", data))
                .await
                .map_err(|e| Error::sftp(to, e))?;
            return match reply {
                russh_sftp::protocol::Packet::Status(s) if s.status_code == StatusCode::Ok => {
                    Ok(None)
                }
                russh_sftp::protocol::Packet::Status(s) => {
                    Err(Error::sftp(to, russh_sftp::client::error::Error::Status(s)))
                }
                _ => Err(Error::Other(format!("{to}: unexpected answer to rename"))),
            };
        }
        let Some(theirs) = self.lstat(to).await? else {
            return rename_to_free(&self.raw, from, to).await.map(|()| None);
        };
        let ours = self.lstat(from).await?;
        let ours = ours.ok_or_else(|| Error::NotFound(from.to_owned()))?;
        let exists = || Error::Exists(to.to_owned());
        let (raw, from, to) = (Arc::clone(&self.raw), from.to_owned(), to.to_owned());
        // It takes more than one step, and between them nothing has the name
        // asked for: in a task of its own, that ends whatever becomes of who
        // waits for it (a paused job).
        let steps = if overwrite && ours.kind != Kind::Dir && theirs.kind != Kind::Dir {
            tokio::spawn(async move { replace(&raw, &from, &to).await })
        } else if !overwrite && may_be_one(&from, ours, &to, theirs) {
            tokio::spawn(async move { change_case(&raw, &from, &to).await.map(|()| None) })
        } else {
            return Err(exists());
        };
        steps.await.map_err(|e| Error::Other(e.to_string()))?
    }

    pub async fn remove_file(&self, path: &str) -> Result<()> {
        self.raw
            .ask(|raw| raw.remove(path))
            .await
            .map(|_| ())
            .map_err(|e| Error::sftp(path, e))
    }

    /// Removes `path`: a file, a link (not what it points to) or a
    /// directory with everything in it.
    pub async fn remove(&self, path: &str) -> Result<()> {
        match self.lstat(path).await? {
            None => Ok(()),
            Some(e) if e.kind == Kind::Dir => {
                for child in self.read_dir(path, &Work::default()).await? {
                    Box::pin(self.remove(&join(path, &child.name))).await?;
                }
                self.raw
                    .ask(|raw| raw.rmdir(path))
                    .await
                    .map(|_| ())
                    .map_err(|e| Error::sftp(path, e))
            }
            Some(_) => self.remove_file(path).await,
        }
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
        let root = self.realpath(path).await?;
        self.chmod_entry(&root, mode, recursive, preserve_special, false)
            .await
    }

    async fn chmod_entry(
        &self,
        path: &str,
        requested: u32,
        recursive: bool,
        preserve_special: bool,
        child: bool,
    ) -> Result<u64> {
        let top = if child {
            self.lstat(path).await?
        } else {
            self.stat(path).await?
        }
        .ok_or_else(|| Error::NotFound(path.to_owned()))?;
        if top.kind == Kind::Link || (child && top.kind == Kind::Other) {
            return Ok(0);
        }
        let had = top
            .mode
            .ok_or_else(|| Error::Other(format!("{path}: permissions are unavailable")))?;
        let mut mode = (requested & 0o777)
            | if child || preserve_special {
                had & 0o7000
            } else {
                requested & 0o7000
            };
        if child && top.kind == Kind::File && had & 0o111 == 0 {
            mode &= !0o111;
        }
        let mut changed = 1;
        if recursive && top.kind == Kind::Dir {
            let temporary = had | (mode & 0o700);
            if temporary != had {
                self.set_mode(path, temporary).await?;
            }
            let mut entries = self.read_dir(path, &Work::default()).await?;
            entries.sort_by(|a, b| a.name.cmp(&b.name));
            for e in entries {
                // Recheck each child's own attributes. Descendant links are
                // never followed, including links to directories.
                changed +=
                    Box::pin(self.chmod_entry(&join(path, &e.name), requested, true, true, true))
                        .await?;
            }
        }
        self.set_mode(path, mode).await?;
        if self.stat(path).await?.and_then(|e| e.mode) != Some(mode) {
            return Err(Error::Other(format!(
                "{path}: permissions could not be applied"
            )));
        }
        Ok(changed)
    }

    /// Sets the permission bits and the modification time (seconds since
    /// the epoch; access time too, as SFTP sets them together) in one go.
    pub(crate) async fn set_attrs(
        &self,
        path: &str,
        mode: Option<u32>,
        modified: Option<i64>,
    ) -> Result<()> {
        let time = modified.and_then(|t| u32::try_from(t).ok());
        if mode.is_none() && time.is_none() {
            return Ok(());
        }
        let attrs = FileAttributes {
            permissions: mode.map(|m| m & 0o7777),
            atime: time,
            mtime: time,
            ..FileAttributes::empty()
        };
        self.raw
            .ask(|raw| raw.setstat(path, attrs))
            .await
            .map(|_| ())
            .map_err(|e| Error::sftp(path, e))
    }

    /// [`set_attrs`](Self::set_attrs) on a copy: what the server does not
    /// take of it is no reason to have none.
    pub(crate) async fn keep_attrs(
        &self,
        path: &str,
        mode: Option<u32>,
        modified: Option<i64>,
    ) -> Result<Kept> {
        match self.set_attrs(path, mode, modified).await {
            Ok(()) => return Ok(Kept::All),
            Err(e @ (Error::Lost | Error::NotFound(_))) => return Err(e),
            Err(_) => {}
        }
        let mut kept = Kept::All;
        for (mode, modified) in [(mode, None), (None, modified)] {
            match self.set_attrs(path, mode, modified).await {
                Ok(()) => {}
                Err(Error::Lost) => return Err(Error::Lost),
                Err(_) => kept = Kept::NotAll,
            }
        }
        Ok(kept)
    }

    pub(crate) async fn set_mode(&self, path: &str, mode: u32) -> Result<()> {
        self.set_attrs(path, Some(mode), None).await
    }

    /// Everything under `dir`, depth first: (path relative to `dir`, entry),
    /// directories before what they hold. Links to files count as the file.
    /// [`DIRS_AT_ONCE`] directories are listed at once, and the order is
    /// that of listing them one after another. A folder that cannot be read,
    /// a device and a link to nothing or to a folder (it could loop) are left
    /// out, and said; `dir` itself has to be readable.
    pub async fn walk(&self, dir: &str) -> Result<Walked> {
        // What each directory holds, by its path relative to `dir`; of one
        // that cannot be read, nothing.
        let mut listed = HashMap::new();
        let mut left_out = Vec::new();
        let mut waiting = vec![String::new()];
        let mut listing = InFlight::default();
        let mut failed = None;
        loop {
            // Once one fails, no other starts; those on their way finish,
            // and close what they opened.
            while failed.is_none()
                && listing.len() < DIRS_AT_ONCE
                && let Some(rel) = waiting.pop()
            {
                listing.push(async move {
                    let abs = if rel.is_empty() {
                        dir.to_owned()
                    } else {
                        join(dir, &rel)
                    };
                    let entries = self.walk_one(&abs).await;
                    (rel, entries.map_err(Error::of_listed))
                });
            }
            let Some((rel, entries)) = listing.next().await else {
                break;
            };
            match entries {
                Ok((entries, nowhere)) => {
                    let dirs = entries.iter().filter(|e| e.kind == Kind::Dir);
                    waiting.extend(dirs.map(|e| join(&rel, &e.name)));
                    left_out.extend(nowhere);
                    listed.insert(rel, Some(entries));
                }
                Err(e) if !rel.is_empty() && e.is_of_one() => {
                    left_out.push(e);
                    listed.insert(rel, None);
                }
                Err(e) => {
                    failed.get_or_insert(e);
                }
            }
        }
        if let Some(e) = failed {
            return Err(e);
        }
        let mut out = Vec::new();
        let mut stack = vec![String::new()];
        while let Some(rel) = stack.pop() {
            // Nothing the second time, for a name a server lists twice.
            for e in listed.remove(&rel).flatten().unwrap_or_default() {
                let r = join(&rel, &e.name);
                match e.kind {
                    Kind::Dir if matches!(listed.get(&r), Some(None)) => {}
                    Kind::Dir => {
                        stack.push(r.clone());
                        out.push((r, e));
                    }
                    Kind::File => out.push((r, e)),
                    Kind::Link if !e.link_dir => out.push((r, e)),
                    Kind::Link => left_out.push(Error::FolderLink(join(dir, &r))),
                    Kind::Other => left_out.push(Error::Special(join(dir, &r))),
                }
            }
        }
        // They were answered in any order.
        left_out.sort_by_key(Error::to_string);
        Ok(Walked {
            found: out,
            left_out,
        })
    }

    /// One directory of a [`walk`](Self::walk), by name, and its links
    /// that lead to no file or folder.
    async fn walk_one(&self, dir: &str) -> Result<(Vec<Entry>, Vec<Error>)> {
        let work = &Work::default();
        let mut entries = self.read_dir(dir, work).await?;
        // Whether a link is to a directory, not where it points.
        let mut nowhere = (self.follow_links(dir, &mut entries, false, work, |_| Ok(()))).await?;
        // From the last, so that the places of the others hold.
        nowhere.sort_by_key(|&(i, _)| std::cmp::Reverse(i));
        let mut left_out = Vec::new();
        for (i, e) in nowhere {
            if e == Error::Lost {
                return Err(e);
            }
            entries.swap_remove(i);
            left_out.push(e.of_listed());
        }
        entries.sort_by(|a, b| a.name.cmp(&b.name));
        Ok((entries, left_out))
    }

    /// A small file, all of it; `None` when it is not there. One larger
    /// than `limit` bytes is an error, not read.
    pub async fn read_small(&self, path: &str, limit: u64) -> Result<Option<Vec<u8>>> {
        let handle = match self.open_read(path).await {
            Ok(h) => h,
            Err(Error::NotFound(_)) => return Ok(None),
            Err(e) => return Err(e),
        };
        let mut out = Vec::new();
        let result = loop {
            match self
                .raw
                .ask(|raw| raw.read(handle.id(), out.len() as u64, self.read_len))
                .await
            {
                Ok(d) if d.data.is_empty() => break Ok(()),
                Ok(d) => {
                    out.extend_from_slice(&d.data);
                    if out.len() as u64 > limit {
                        break Err(Error::Other(format!("{path}: larger than {limit} bytes")));
                    }
                }
                Err(russh_sftp::client::error::Error::Status(s))
                    if s.status_code == StatusCode::Eof =>
                {
                    break Ok(());
                }
                Err(e) => break Err(Error::sftp(path, e)),
            }
        };
        let closed = handle.close(path).await;
        result?;
        closed?;
        Ok(Some(out))
    }

    /// Writes `data` as the whole of `path`, created with `mode` if new.
    pub async fn write_all(&self, path: &str, data: &[u8], mode: u32) -> Result<()> {
        let handle = self.open_write(path, true, Some(mode)).await?;
        let mut at = 0u64;
        let mut result = Ok(());
        for chunk in data.chunks(self.write_len as usize) {
            let write = (self.raw).ask(|raw| raw.write(handle.id(), at, chunk.to_vec()));
            if let Err(e) = write.await {
                result = Err(Error::sftp(path, e));
                break;
            }
            at += chunk.len() as u64;
        }
        let closed = handle.close(path).await;
        result?;
        closed
    }

    pub(crate) async fn open_read(&self, path: &str) -> Result<Open> {
        self.open_file(path, OpenFlags::READ, FileAttributes::empty())
            .await
            .map_err(|e| Error::sftp(path, e))
    }

    async fn open_file(
        &self,
        path: &str,
        flags: OpenFlags,
        attrs: FileAttributes,
    ) -> std::result::Result<Open, russh_sftp::client::error::Error> {
        let (raw, path) = (Arc::clone(&self.raw), path.to_owned());
        Open::when(&self.raw, async move {
            raw.ask(|raw| raw.open(path, flags, attrs)).await
        })
        .await
    }

    /// Metadata of the opened source, not a path that may now name another file.
    pub(crate) async fn stat_handle(&self, path: &str, handle: &Open) -> Result<Entry> {
        let attrs = self
            .raw
            .ask(|raw| raw.fstat(handle.id()))
            .await
            .map_err(|e| Error::sftp(path, e))?;
        Ok(Entry::remote(file_name(path).to_owned(), "", &attrs.attrs))
    }

    /// Opens `path` for writing, created with `mode` if new; `truncate`
    /// empties it, otherwise writing goes on from an offset.
    pub(crate) async fn open_write(
        &self,
        path: &str,
        truncate: bool,
        mode: Option<u32>,
    ) -> Result<Open> {
        let mut flags = OpenFlags::WRITE | OpenFlags::CREATE;
        if truncate {
            flags |= OpenFlags::TRUNCATE;
        }
        let attrs = FileAttributes {
            permissions: mode.map(|m| m & 0o7777),
            ..FileAttributes::empty()
        };
        self.open_file(path, flags, attrs)
            .await
            .map_err(|e| Error::sftp_name(path, e))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// How many times a listing of `total` is handed over, when an answer
    /// brings a hundred names every `pace`; and how many come first.
    fn parts(total: usize, pace: Duration) -> (usize, usize) {
        let (mut sent, mut pending, mut since) = (0, 0, Duration::ZERO);
        let (mut parts, mut first) = (0, 0);
        for _ in 0..total / 100 {
            pending += 100;
            since += pace;
            if due(sent, pending, since) {
                if sent == 0 {
                    first = pending;
                }
                sent += pending;
                (pending, since) = (0, Duration::ZERO);
                parts += 1;
            }
        }
        (parts + usize::from(pending > 0), first)
    }

    /// The first names are shown as they come, however big the folder is;
    /// all of it, without sorting it again hundreds of times.
    #[test]
    fn batches_grow_with_the_listing() {
        assert!(!due(0, 0, GATHER));
        for pace in [0, 1, 20, 80, 300, 2000].map(Duration::from_millis) {
            let (parts, first) = parts(50_000, pace);
            assert_eq!(first, 100, "{pace:?}");
            assert!(parts <= 25, "{parts} parts at {pace:?}");
        }
        assert_eq!(parts(500, GATHER).0, 5);
    }
}
