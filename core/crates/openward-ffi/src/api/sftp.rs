//! SFTP as Dart sees it: a browser per tab, this machine's files, and the
//! transfer queue the app keeps.
//!
//! Errors are [`FileError`]: a kind the UI words itself, and the path.

use std::path::PathBuf;
use std::sync::Arc;

use flutter_rust_bridge::frb;
use openward_app::files::{
    self, Batch, Changes, Conflict, Direction, Entry, JobState, JobView, Kind, Note, OnConflict,
    Request, Source, Wait, Work, local,
};
use openward_app::{App, Sftp};

use crate::frb_generated::StreamSink;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileKind {
    File,
    Dir,
    Link,
    Other,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileEntry {
    pub name: String,
    /// The name is not text: this only resembles it, and does not lead to
    /// what has it.
    pub garbled: bool,
    pub kind: FileKind,
    /// A link to a folder: it opens like one.
    pub link_dir: bool,
    pub link_target: Option<String>,
    /// Bytes; for a link to a file, the file's.
    pub size: i64,
    /// Seconds since the epoch.
    pub modified: Option<i64>,
    /// Permission bits, when known.
    pub mode: Option<u32>,
    pub owner: Option<String>,
    pub group: Option<String>,
}

impl From<Entry> for FileEntry {
    fn from(e: Entry) -> Self {
        Self {
            name: e.name,
            garbled: e.garbled,
            kind: match e.kind {
                Kind::File => FileKind::File,
                Kind::Dir => FileKind::Dir,
                Kind::Link => FileKind::Link,
                Kind::Other => FileKind::Other,
            },
            link_dir: e.link_dir,
            link_target: e.link_target,
            size: i64::try_from(e.size).unwrap_or(i64::MAX),
            modified: e.modified,
            mode: e.mode,
            owner: e.owner,
            group: e.group,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileErrorKind {
    Locked,
    NotFound,
    Denied,
    Exists,
    /// The connection is gone; it may come back.
    Lost,
    /// It came back with another server than the one that was asked, or as
    /// another user: nothing was done.
    Elsewhere,
    Changed,
    /// A link to nothing.
    Broken,
    /// A link out of the chosen folder, which is not followed.
    Outside,
    /// A link to a folder inside what is copied, which is not followed.
    FolderLink,
    /// Neither a file nor a folder: a device, a pipe.
    Special,
    /// A name the system it goes to, or the server, does not take.
    BadName,
    /// No room on this machine's disk.
    Full,
    ReadOnly,
    Quota,
    /// Whoever asked for it stopped it.
    Cancelled,
    Other,
}

/// What went wrong with a file; thrown in Dart.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileError {
    pub kind: FileErrorKind,
    /// The file, when there is one.
    pub path: String,
    /// In English, for logs and for errors the UI has no words for.
    pub message: String,
}

impl From<openward_app::vault::Error> for FileError {
    fn from(_: openward_app::vault::Error) -> Self {
        Self {
            kind: FileErrorKind::Locked,
            path: String::new(),
            message: "the vault is locked".into(),
        }
    }
}
impl From<files::Error> for FileError {
    fn from(e: files::Error) -> Self {
        let message = e.to_string();
        let (kind, path) = match e {
            files::Error::NotFound(p) => (FileErrorKind::NotFound, p),
            files::Error::Denied(p) => (FileErrorKind::Denied, p),
            files::Error::Exists(p) => (FileErrorKind::Exists, p),
            files::Error::Lost => (FileErrorKind::Lost, String::new()),
            files::Error::Elsewhere => (FileErrorKind::Elsewhere, String::new()),
            files::Error::Changed(p) => (FileErrorKind::Changed, p),
            files::Error::Broken(p) => (FileErrorKind::Broken, p),
            files::Error::Outside(p) => (FileErrorKind::Outside, p),
            files::Error::Special(p) => (FileErrorKind::Special, p),
            files::Error::FolderLink(p) => (FileErrorKind::FolderLink, p),
            files::Error::BadName(p) => (FileErrorKind::BadName, p),
            files::Error::Full(p) => (FileErrorKind::Full, p),
            files::Error::ReadOnly(p) => (FileErrorKind::ReadOnly, p),
            files::Error::Quota(p) => (FileErrorKind::Quota, p),
            files::Error::Cancelled => (FileErrorKind::Cancelled, String::new()),
            files::Error::Other(_) => (FileErrorKind::Other, String::new()),
        };
        Self {
            kind,
            path,
            message,
        }
    }
}

type Result<T> = std::result::Result<T, FileError>;

fn entries(list: Vec<Entry>) -> Vec<FileEntry> {
    list.into_iter().map(FileEntry::from).collect()
}

/// Part of a listing.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ListBatch {
    pub entries: Vec<FileEntry>,
    /// They are links given before, now followed: each replaces the one of
    /// its name.
    pub links: bool,
    /// It is the last one, and brings no entries.
    pub done: bool,
    /// Why there is no more, if it is not that it was all.
    pub error: Option<FileError>,
}

impl From<Batch> for ListBatch {
    fn from(b: Batch) -> Self {
        let (list, links) = match b {
            Batch::Entries(list) => (list, false),
            Batch::Links(list) => (list, true),
        };
        Self {
            entries: entries(list),
            links,
            done: false,
            error: None,
        }
    }
}

/// How far something long has got.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WorkProgress {
    pub done: u32,
    /// What there is to do, as far as is known: it grows with each folder
    /// that is listed.
    pub found: u32,
}

/// Follows something long that a browser does, and stops it.
#[frb(opaque)]
pub struct FileWork {
    work: Arc<Work>,
}

impl FileWork {
    /// Stops it soon; it ends with an error that says so.
    #[frb(sync)]
    pub fn cancel(&self) {
        self.work.cancel();
    }

    /// Only numbers: it answers with the vault locked too.
    #[frb(sync)]
    pub fn progress(&self) -> WorkProgress {
        let count = |n: u64| u32::try_from(n).unwrap_or(u32::MAX);
        let (done, found) = self.work.progress();
        WorkProgress {
            done: count(done),
            found: count(found),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransferDirection {
    Upload,
    Download,
}

impl From<TransferDirection> for Direction {
    fn from(d: TransferDirection) -> Self {
        match d {
            TransferDirection::Upload => Direction::Upload,
            TransferDirection::Download => Direction::Download,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConflictChoice {
    Replace,
    Skip,
    /// Replace only what is older.
    Newer,
    /// Copy under a free name.
    KeepBoth,
}

/// A file or folder to copy, and what to do if there is one already.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TransferSource {
    pub path: String,
    /// None if nothing was there, and nobody was asked: whatever comes to be
    /// there before the copy ends stays.
    pub on_conflict: Option<ConflictChoice>,
}

impl From<TransferSource> for Source {
    fn from(s: TransferSource) -> Self {
        Self {
            path: s.path,
            on_conflict: match s.on_conflict {
                None => OnConflict::Unasked,
                Some(ConflictChoice::Replace) => OnConflict::Replace,
                Some(ConflictChoice::Skip) => OnConflict::Skip,
                Some(ConflictChoice::Newer) => OnConflict::Newer,
                Some(ConflictChoice::KeepBoth) => OnConflict::KeepBoth,
            },
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ConflictView {
    pub source: String,
    pub ours: FileEntry,
    pub theirs: FileEntry,
}

impl From<Conflict> for ConflictView {
    fn from(c: Conflict) -> Self {
        Self {
            source: c.source,
            ours: c.ours.into(),
            theirs: c.theirs.into(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransferState {
    Queued,
    Running,
    Paused,
    Failed,
    Done,
    Cancelled,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransferNoteKind {
    /// The destination did not take the permissions or the date; the first
    /// thing it happened to.
    NotKept,
    /// A folder that was there is private, and its source is not.
    StillPrivate,
    /// What was replaced could not be deleted: it has this name now.
    SetAside,
}

/// Something to know about what was copied, which is whole.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TransferNote {
    pub kind: TransferNoteKind,
    pub path: String,
}

impl From<Note> for TransferNote {
    fn from(n: Note) -> Self {
        let (kind, path) = match n {
            Note::NotKept(p) => (TransferNoteKind::NotKept, p),
            Note::StillPrivate(p) => (TransferNoteKind::StillPrivate, p),
            Note::SetAside(p) => (TransferNoteKind::SetAside, p),
        };
        Self { kind, path }
    }
}

/// What a transfer that is not running waits for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransferWait {
    /// Others to its host.
    Host,
    /// Others, to any.
    Turn,
    /// Its connection, which is being made again: it goes on by itself then.
    Connection,
    /// The same, but nobody is making it: it goes on once a browser is open
    /// to that host.
    Browser,
}

impl From<Wait> for TransferWait {
    fn from(w: Wait) -> Self {
        match w {
            Wait::Host => Self::Host,
            Wait::Turn => Self::Turn,
            Wait::Connection => Self::Connection,
            Wait::Browser => Self::Browser,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct TransferView {
    pub id: u64,
    pub direction: TransferDirection,
    /// Of the first thing copied, as `source`.
    pub name: String,
    pub source: String,
    /// How many files and folders were chosen.
    pub sources: u32,
    pub dest_dir: String,
    /// The connection's label.
    pub host: String,
    /// It is one folder.
    pub is_dir: bool,
    /// Files in it; 0 until counted.
    pub files: u32,
    pub files_done: u32,
    pub skipped: u32,
    /// What of the folder was not copied; a folder counts once, with all it
    /// holds.
    pub uncopied: u32,
    /// Which, and why: the first ones, if they are many.
    pub uncopied_why: Vec<FileError>,
    /// Files on the server written over where they are and not whole yet: of
    /// a job that stopped, they hold only part of the copy.
    pub incomplete: Vec<String>,
    /// The first ones of each kind, if they are many.
    pub notes: Vec<TransferNote>,
    /// Bytes of what is copied; 0 until counted.
    pub total: i64,
    pub done: i64,
    /// Bytes per second, while running.
    pub rate: f64,
    pub state: TransferState,
    /// Queued, or failed for want of its connection.
    pub waits: Option<TransferWait>,
    pub error: Option<FileError>,
    /// Seconds since the epoch.
    pub ended_at: Option<i64>,
}

impl From<JobView> for TransferView {
    fn from(j: JobView) -> Self {
        Self {
            id: j.id,
            direction: match j.direction {
                Direction::Upload => TransferDirection::Upload,
                Direction::Download => TransferDirection::Download,
            },
            name: j.name,
            source: j.source,
            sources: j.sources,
            dest_dir: j.dest_dir,
            host: j.host,
            is_dir: j.is_dir,
            files: j.files,
            files_done: j.files_done,
            skipped: j.skipped,
            uncopied: j.uncopied,
            uncopied_why: j.uncopied_why.into_iter().map(FileError::from).collect(),
            incomplete: j.incomplete,
            notes: j.notes.into_iter().map(TransferNote::from).collect(),
            total: i64::try_from(j.total).unwrap_or(i64::MAX),
            done: i64::try_from(j.done).unwrap_or(i64::MAX),
            rate: j.rate,
            state: match j.state {
                JobState::Queued => TransferState::Queued,
                JobState::Running => TransferState::Running,
                JobState::Paused => TransferState::Paused,
                JobState::Failed => TransferState::Failed,
                JobState::Done => TransferState::Done,
                JobState::Cancelled => TransferState::Cancelled,
            },
            waits: j.waits.map(TransferWait::from),
            error: j.error.map(FileError::from),
            ended_at: j.ended_at.map(|t| t as i64),
        }
    }
}

/// What changed of the transfers since they were last asked for.
#[derive(Clone, Debug, PartialEq)]
pub struct TransferChanges {
    /// To ask with the next time.
    pub revision: u64,
    /// Those that changed, or are new, with their progress now.
    pub jobs: Vec<TransferView>,
    /// Every one there is, oldest first, if any came or went.
    pub ids: Option<Vec<u64>>,
}

impl From<Changes> for TransferChanges {
    fn from(c: Changes) -> Self {
        Self {
            revision: c.revision,
            jobs: c.jobs.into_iter().map(TransferView::from).collect(),
            ids: c.ids,
        }
    }
}

/// A tab's SFTP browser. Closing it leaves its transfers running.
///
/// It may come back on another server: a host is edited, or a new one takes
/// its address. So whatever is asked of it says of which one
/// ([`server`](Self::server)), and it is done in that one or fails
/// ([`FileErrorKind::Elsewhere`]).
#[frb(opaque)]
pub struct SftpBrowser {
    pub(crate) sftp: Arc<Sftp>,
    pub(crate) access: Arc<openward_app::security::AccessGate>,
}

impl SftpBrowser {
    /// Which server it is on, and as whom, in no format to rely on; `None`
    /// until it has connected. Of nothing in the vault: it answers with it
    /// locked too.
    #[frb(sync)]
    pub fn server(&self) -> Option<String> {
        self.sftp.server()
    }

    /// Tries to connect again now, if it is waiting to.
    #[frb(sync)]
    pub fn retry_now(&self) {
        self.sftp.retry_now();
    }

    /// Puts a public key in the server's `~/.ssh/authorized_keys`, as
    /// `ssh-copy-id` does: in the server it is on. False when it was there
    /// already.
    pub async fn install_public_key(&self, line: String) -> Result<bool> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            Ok(self.sftp.site().install_public_key(line).await?)
        })
        .await?
    }

    /// The folder the server starts in.
    pub async fn home(&self, server: String) -> Result<String> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async { Ok(self.sftp.on(&server)?.home().await?) })
            .await?
    }

    /// `path` made absolute, `..` and links resolved.
    pub async fn realpath(&self, server: String, path: String) -> Result<String> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            Ok(self.sftp.on(&server)?.realpath(path).await?)
        })
        .await?
    }

    /// To follow and stop one of the things below that take one: each time,
    /// a new one.
    #[frb(sync)]
    pub fn work(&self) -> FileWork {
        FileWork {
            work: Arc::default(),
        }
    }

    /// What is in a folder, in no order, as it comes. An error is said in
    /// the last event: what was given before it is good.
    pub async fn list(
        &self,
        server: String,
        path: String,
        work: &FileWork,
        batches: StreamSink<ListBatch>,
    ) {
        let batches = Arc::new(batches);
        let listed: Result<()> = async {
            let ticket = self.access.ticket()?;
            let (gate, to) = (Arc::clone(&self.access), Arc::clone(&batches));
            let give = move |batch: Batch| {
                gate.check(ticket).is_ok() && to.add(ListBatch::from(batch)).is_ok()
            };
            let listed = match self.sftp.on(&server) {
                Ok(site) => site.list_batches(path, Arc::clone(&work.work), give).await,
                Err(e) => Err(e),
            };
            // First: locked, it stopped because of that.
            self.access.check(ticket)?;
            Ok(listed?)
        }
        .await;
        let _ = batches.add(ListBatch {
            entries: Vec::new(),
            links: false,
            done: true,
            error: listed.err(),
        });
    }

    pub async fn stat(&self, server: String, path: String) -> Result<Option<FileEntry>> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            Ok((self.sftp.on(&server)?.stat(path).await?).map(FileEntry::from))
        })
        .await?
    }

    pub async fn mkdir(&self, server: String, path: String) -> Result<()> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            Ok(self.sftp.on(&server)?.mkdir(path).await?)
        })
        .await?
    }

    /// Never over something that exists.
    pub async fn rename(&self, server: String, from: String, to: String) -> Result<()> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            Ok(self.sftp.on(&server)?.rename(from, to).await?)
        })
        .await?
    }

    /// Files, links (not what they point to) and folders with all they
    /// hold. There is no undo.
    pub async fn remove(&self, server: String, paths: Vec<String>, work: &FileWork) -> Result<()> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            let site = self.sftp.on(&server)?;
            Ok(site.remove_all(paths, Arc::clone(&work.work)).await?)
        })
        .await?
    }

    /// With `recursive`, files keep execute only if they had it. Returns
    /// how many entries changed.
    pub async fn chmod(
        &self,
        server: String,
        path: String,
        mode: u32,
        recursive: bool,
        preserve_special: Option<bool>,
        work: &FileWork,
    ) -> Result<i64> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            let (preserve_special, work) =
                (preserve_special.unwrap_or(false), Arc::clone(&work.work));
            let site = self.sftp.on(&server)?;
            let changed = site.chmod_all(path, mode, recursive, preserve_special, work);
            Ok(changed.await? as i64)
        })
        .await?
    }

    /// Which of `sources` already exist in `dest_dir` (on the other side).
    /// Stopped, it fails: it does not know.
    pub async fn conflicts(
        &self,
        server: String,
        direction: TransferDirection,
        sources: Vec<String>,
        dest_dir: String,
        work: &FileWork,
    ) -> Result<Vec<ConflictView>> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::async_access(&gate, async {
            let site = self.sftp.on(&server)?;
            let found = site
                .conflicts(direction.into(), sources, dest_dir, Arc::clone(&work.work))
                .await?;
            Ok(found.into_iter().map(ConflictView::from).collect())
        })
        .await?
    }

    /// Stops connecting or watching the connection.
    #[frb(sync)]
    pub fn close(&self) {
        self.sftp.close();
    }
}

// ------------------------------------------------- this machine's side

/// The user's home folder.
#[frb(sync)]
pub fn local_home() -> String {
    local::home().map_or_else(|| "/".to_owned(), |p| p.display().to_string())
}

/// What is in a folder on this machine, in no order.
pub fn local_list(path: String) -> Result<Vec<FileEntry>> {
    Ok(entries(local::list(&PathBuf::from(path))?))
}

pub fn local_stat(path: String) -> Result<Option<FileEntry>> {
    Ok(local::stat(&PathBuf::from(path))?.map(FileEntry::from))
}

pub fn local_mkdir(path: String) -> Result<()> {
    Ok(local::mkdir(&PathBuf::from(path))?)
}

/// Never over something that exists.
pub fn local_rename(from: String, to: String) -> Result<()> {
    Ok(local::rename(&PathBuf::from(from), &PathBuf::from(to))?)
}

/// Files, links and folders with all they hold. There is no undo.
pub fn local_remove(paths: Vec<String>) -> Result<()> {
    for p in paths {
        local::remove(&PathBuf::from(p))?;
    }
    Ok(())
}

pub fn local_chmod(
    path: String,
    mode: u32,
    recursive: bool,
    preserve_special: Option<bool>,
) -> Result<i64> {
    Ok(local::chmod_with_options(
        &PathBuf::from(path),
        mode,
        recursive,
        preserve_special.unwrap_or(false),
    )? as i64)
}

pub(crate) fn transfer(
    app: &App,
    browser: &SftpBrowser,
    server: &str,
    direction: TransferDirection,
    sources: Vec<TransferSource>,
    dest_dir: String,
    interactive: bool,
) -> Result<u64> {
    let request = Request {
        direction: direction.into(),
        sources: sources.into_iter().map(Source::from).collect(),
        dest_dir,
        interactive,
    };
    Ok(app.transfer(&browser.sftp.on(server)?, request))
}
