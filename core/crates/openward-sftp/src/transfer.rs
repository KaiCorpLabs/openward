//! The transfer queue. Each job copies one way what was chosen together,
//! files and folders; a few run at once over each connection, and the rest
//! wait their turn. They have a channel of their own there, apart from what
//! the browser asks ([`Link::set_kept`]).
//!
//! What was chosen is one job, however much it is, with its own answer for
//! each thing that was there already. Asked for again while it waits, it is
//! not copied twice ([`Transfers::add`]); once its job has looked at what it
//! copies, it is, as it may have changed since. Whatever was asked for, no two
//! jobs write one file at once, be it the same version of it or not: the
//! second waits, and then looks again at what is there. Of two that copy
//! something to the same place, what was asked for last is what stays, in
//! whichever order they get to it. If nobody was asked about what the first
//! one put there, as it was not there yet, only the same file takes its place:
//! another with its name is left out. Names that differ only in case count as
//! one until the destination says that they are two. Nor does one go on from a
//! part that another is deleting.
//!
//! A file is written under a `.part` name ([`part_path`]) and renamed when its
//! size checks out, so the real name never holds half a file. A job that stops
//! (paused, or the connection dropped) keeps that `.part` and the files it
//! finished; resuming, or copying the same file again later, goes on from
//! where it was. One that lost its connection does so by itself when it is
//! back ([`Transfers::link_is_back`]). It keeps no connection meanwhile: with
//! its browser closed, it goes on once another is open to that host. The
//! part's name says which file it is a copy of, as it was then (its path, size
//! and date): a part of anything else (a browser's `name.part`, an older
//! version of the file) is never resumed nor deleted. An upload goes on from
//! what the server had answered for: a part can be longer, and have holes
//! there. Of a part that another job left that is not known, and the last
//! [`RESUME_OVERLAP`] bytes are written again. Copies keep the date the file
//! had.
//!
//! A job copies [`FILES_AT_ONCE`] of its files at once: with many small
//! ones, what each costs is mostly waiting for the server's answers. A
//! folder is made before anything goes in it. A file in a folder the job
//! has just made asks nothing about its name first (nothing can be there
//! yet, not even a part), and what it wrote is not asked back either: every
//! write was acknowledged. Two names that differ only in case go one after
//! the other, and ask, as with a server (or a Mac) that takes them for one.
//!
//! The names in a download come from the server, and none may lead outside
//! the folder it goes to (`..`; `\` and `:` on Windows).
//!
//! What is wrong with one thing of a folder (a link to nothing or out of
//! the folder, something unreadable, a name the other side does not take)
//! does not stop the rest: it is left out, and the job ends done, saying
//! which and why ([`JobView::uncopied`]). So are a link to another folder,
//! which is not followed, and what is no file: a device, a pipe. What is wrong
//! with the job (the connection, the disk, a folder to copy into that is gone)
//! fails it, and so does anything wrong with the very file or folder it was
//! asked to copy, if it was only one: of several, that one is left out. So
//! is a file of the server's that does not let itself be written over, one of
//! this machine's that a program has open, and what goes in a folder that
//! takes nothing new, be it the one chosen to copy into. But if these leave
//! the job with not one file copied, it fails, and goes on with all of them
//! once it may.
//! A link is never followed out of the folder being copied (SF-5), be it to
//! another that was chosen with it.
//!
//! A folder the job makes is private until all it holds is copied, and then
//! has its source's permissions and date. A destination that keeps neither
//! (a FAT disk, a server that refuses to change them) has the copy all the
//! same, and the job says so ([`Note::NotKept`]). A job that is cancelled
//! leaves the ones it made with their source's permissions too: what it had
//! copied stays, and nothing would open them later. Without a connection by
//! then, or if the app ends, they stay private; a later copy into them says
//! that ([`Note::StillPrivate`]), as it never changes a folder it finds.
//!
//! A file of the server's with another owner is written over where it is,
//! not by its `.part`. A job that stops half way through one leaves it so:
//! it says which ([`JobView::incomplete`]), and going on writes it again
//! whatever the conflict choice, as what is there now is its own half. The
//! queue is not kept on disk: if the app ends before that, nothing is left
//! to tell.
//!
//! The UI asks what changed ([`Transfers::changes_since`]) a few times a
//! second while anything moves; nothing is pushed to it.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, Weak};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use tokio::runtime::Handle;
use tokio::task::JoinHandle;

use crate::entry::{Entry, Kind};
use crate::flight::InFlight;
use crate::modes::Kept;
use crate::open::Open;
use crate::pipe::{Browsed, Copying, Pace};
use crate::raw::Raw;
use crate::remote::{Remote, remove_on};
use crate::transfer_local::{LocalId, LocalRoot};
use crate::{Error, Result, join, pipe};

mod check;
mod expand;
mod folders;
mod link;
mod names;
mod turns;

pub use check::{Conflict, conflicts};
use expand::{Expanded, expand};
use folders::{Directories, DirectoryDest, Folder};
use link::Hold;
pub use link::{Link, Opener, Watch};
pub use names::{PART, part_path};
use names::{local_join, numbered, parent_rel, part_name, rel_join};
pub use turns::Wait;
use turns::{Running, next_to_start};

/// Files (and folders) of one job being copied at once.
pub const FILES_AT_ONCE: usize = 8;
/// Things chosen that are asked about at once, before copying them.
const ASKS_AT_ONCE: usize = 32;
/// How often a job looks whether another has finished with a file that both
/// would write.
const BUSY_WAIT: Duration = Duration::from_millis(100);
/// How long a connection keeps the channel of its copies with none to do.
/// Given back, it takes a while to close: a copy that is stopped and goes on
/// at once would find that the server lets in no more.
const COPIES_IDLE: Duration = Duration::from_secs(5);
/// Bytes rewritten before the end of a part that another job left on the
/// server: past them, it was all answered for.
pub const RESUME_OVERLAP: u64 = pipe::MAX_WINDOW;
/// How many of the things a job left out it names ([`JobView::uncopied_why`]);
/// it counts them all. Whoever shows the queue asks for it often.
pub const UNCOPIED_SHOWN: usize = 200;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Direction {
    Upload,
    Download,
}

/// What to do when the destination already has the name.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum OnConflict {
    Replace,
    /// Leave it. A folder is skipped whole.
    Skip,
    /// Replace only files older than the one copied.
    Newer,
    /// Copy under a free name: `name (1).ext`.
    KeepBoth,
    /// Nothing was there, so nobody was asked. What has come to be there since
    /// stays, and what was to be copied is left out: between the question and
    /// the copy there may be a long queue, or a connection that was cut.
    Unasked,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum JobState {
    Queued,
    Running,
    Paused,
    /// Stopped by an error; it can be resumed.
    Failed,
    Done,
    Cancelled,
}

impl JobState {
    pub fn finished(self) -> bool {
        matches!(self, Self::Done | Self::Cancelled)
    }
}

/// A file or folder to copy: a local path to upload, or a remote one to
/// download.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Source {
    pub path: String,
    pub on_conflict: OnConflict,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request {
    pub direction: Direction,
    /// What was chosen together: one job copies it all. Never empty.
    pub sources: Vec<Source>,
    /// The folder they go into: remote for uploads, local for downloads.
    pub dest_dir: String,
    /// Someone waits for it with the file in front, as when editing one of
    /// the server's.
    pub interactive: bool,
}

impl Request {
    /// To copy one file or folder.
    pub fn one(
        direction: Direction,
        path: impl Into<String>,
        dest_dir: impl Into<String>,
        on_conflict: OnConflict,
    ) -> Self {
        Self {
            direction,
            sources: vec![Source {
                path: path.into(),
                on_conflict,
            }],
            dest_dir: dest_dir.into(),
            interactive: false,
        }
    }

    /// The name source `top` has where it is.
    fn name(&self, top: usize) -> String {
        source_name(self.direction, &self.sources[top].path)
    }
}

/// The name of the file or folder at `path`.
fn source_name(direction: Direction, path: &str) -> String {
    match direction {
        Direction::Upload => (Path::new(path).file_name())
            .map_or_else(|| path.to_owned(), |n| n.to_string_lossy().into_owned()),
        Direction::Download => crate::file_name(path).to_owned(),
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct JobView {
    pub id: u64,
    pub direction: Direction,
    /// The file or folder's name; of the first one, if they are more.
    pub name: String,
    pub source: String,
    /// How many files and folders were chosen.
    pub sources: u32,
    pub dest_dir: String,
    /// The connection's label.
    pub host: String,
    /// It is one folder.
    pub is_dir: bool,
    /// Files in it (1 for a file); 0 until counted.
    pub files: u32,
    pub files_done: u32,
    /// Left as they were because of the conflict choice.
    pub skipped: u32,
    /// What of the folder was not copied: a link to nothing, to a folder or
    /// out of the one copied, a device, something unreadable, a name the
    /// other side does not take. A folder counts once, with all it holds.
    pub uncopied: u32,
    /// Which, and why: the first [`UNCOPIED_SHOWN`].
    pub uncopied_why: Vec<Error>,
    /// Files of the server's being written over where they are, and not
    /// whole yet. Of a job that stopped, they hold only part of the copy.
    pub incomplete: Vec<String>,
    /// What there is to know of what was copied: up to [`UNCOPIED_SHOWN`]
    /// of each kind.
    pub notes: Vec<Note>,
    /// Bytes of what is copied; 0 until counted.
    pub total: u64,
    pub done: u64,
    /// Bytes per second, while running.
    pub rate: f64,
    pub state: JobState,
    /// What it waits for, if it goes on by itself then.
    pub waits: Option<Wait>,
    pub error: Option<Error>,
    /// Seconds since the epoch when it ended (done, failed, cancelled).
    pub ended_at: Option<u64>,
}

/// What changed of the queue since a revision of it.
#[derive(Clone, Debug, PartialEq)]
pub struct Changes {
    /// The one it is at now, to ask with the next time.
    pub revision: u64,
    /// The jobs that changed or are new, whole and oldest first.
    pub jobs: Vec<JobView>,
    /// Every job there is, oldest first, if any came or went.
    pub ids: Option<Vec<u64>>,
}

/// Something to know about a copy that is whole.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Note {
    /// The destination did not take the permissions or the date of something
    /// copied: the first of them, as the rest will be the same.
    NotKept(String),
    /// A folder that was there is private, and its source is not: the copy
    /// left it as it was.
    StillPrivate(String),
    /// What was replaced could not be deleted, and stays with this name.
    SetAside(String),
}

/// One file or folder of a job.
#[derive(Clone, Debug)]
struct Item {
    /// Which of the job's sources it is of.
    top: usize,
    /// Relative to it (`""` is the source itself).
    rel: String,
    dir: bool,
    size: u64,
    modified: Option<i64>,
    mode: Option<u32>,
}

/// Closes a file that was written; how the writing went, and the closing.
/// With the connection lost no answer will come: it is not waited for, or the
/// job would take a whole request timeout to say so.
async fn close_written(path: &str, handle: Open, sent: Result<u64>) -> Result<u64> {
    if sent == Err(Error::Lost) {
        return sent;
    }
    let closed = handle.close(path).await;
    sent.and_then(|size| closed.map(|()| size))
}

/// Sends `range` of `file`, which goes to its end; the bytes the file has, as
/// one that says it is empty is read until there is no more.
async fn send(
    c: &Copying<'_>,
    file: &mut tokio::fs::File,
    range: Range<u64>,
    confirmed: &AtomicU64,
) -> Result<u64> {
    let size = range.end;
    if size == 0 {
        return pipe::upload_to_end(c, file).await;
    }
    pipe::upload(c, file, range, confirmed).await?;
    Ok(size)
}

/// A file being written: the `.part`, to delete when the job is cancelled, or
/// the one it becomes.
#[derive(Clone)]
enum Part {
    Remote {
        path: String,
        /// Up to where the server answered for all of it.
        confirmed: Arc<AtomicU64>,
        /// The session it is opened on, which lives while something asked of
        /// it has no answer. What deletes it goes the same way: on another
        /// channel it could come before what makes it.
        on: Weak<Raw>,
    },
    /// Below the folder the job downloads to.
    Local(PathBuf),
}

impl Part {
    /// Whether it is the same file, for one job.
    fn is(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Remote { path: a, .. }, Self::Remote { path: b, .. }) => a == b,
            (Self::Local(a), Self::Local(b)) => a == b,
            _ => false,
        }
    }

    /// Whether it, of a job at `side`, is the same file as `other` of one at
    /// `theirs`. A folder and a file of it copied alone to where the folder
    /// has it do not have it at the same place below each.
    fn same(&self, side: Side<'_>, other: &Self, theirs: Side<'_>) -> bool {
        match (self, other) {
            (Self::Local(_), Self::Local(_)) => self.whole(side) == other.whole(theirs),
            _ => self.is(other) && Arc::ptr_eq(side.link, theirs.link),
        }
    }

    /// Whether they may be the same file: [`same`](Self::same), or a name that
    /// differs only in case, which not everybody tells apart.
    fn may_be(&self, side: Side<'_>, other: &Self, theirs: Side<'_>) -> bool {
        let together = match (self, other) {
            (Self::Local(_), Self::Local(_)) => true,
            (Self::Remote { .. }, Self::Remote { .. }) => Arc::ptr_eq(side.link, theirs.link),
            _ => false,
        };
        together && same_path(&self.whole(side), &other.whole(theirs))
    }

    /// Its whole path, in the server or here, for a job at `side`.
    fn whole(&self, side: Side<'_>) -> PathBuf {
        match self {
            Self::Remote { path, .. } => PathBuf::from(path),
            Self::Local(path) => Path::new(side.dest_dir).join(path),
        }
    }

    /// The server's file at `path`, which is no part.
    fn there(path: &str) -> Self {
        Self::Remote {
            path: path.to_owned(),
            confirmed: Arc::default(),
            on: Weak::new(),
        }
    }
}

/// Where the parts of a job are.
#[derive(Clone, Copy)]
struct Side<'a> {
    link: &'a Arc<Link>,
    dest_dir: &'a str,
}

struct Job {
    view: JobView,
    /// The view as it was last told, and the queue's revision then.
    told: Option<(JobView, u64)>,
    request: Arc<Request>,
    link: Arc<Link>,
    /// While it runs or is about to: its connection stays with its browser
    /// closed.
    hold: Option<Hold>,
    /// What it holds of this machine while it runs or is paused: the folder
    /// it downloads to, or the source being handed out of those it uploads,
    /// and which. Held, each takes a descriptor, and there may be hundreds of
    /// failed jobs and thousands of sources.
    local: Option<(usize, Arc<LocalRoot>)>,
    /// Which one each is, since it was first held.
    local_ids: Vec<Option<LocalId>>,
    items: Option<Arc<Vec<Item>>>,
    /// The first item not finished.
    next: usize,
    /// Items after `next` already finished: they finish out of order.
    ahead: BTreeSet<usize>,
    /// The bytes of the finished items that were not those listed: none, of
    /// what was left out.
    sizes: BTreeMap<usize, u64>,
    /// The name each source takes at the destination. One to keep both gets
    /// its own when its turn comes.
    dest_names: Vec<Option<String>>,
    /// Bytes done, updated while running.
    progress: Arc<AtomicU64>,
    /// The `.part` each item being copied writes, by item.
    parts: BTreeMap<usize, Part>,
    /// Parts of jobs that are gone, of files this one still has to copy: it
    /// may go on from them, and if it does not, they are its to delete.
    inherited: Vec<(String, Part)>,
    /// The server's files being written over where they are, by item: from
    /// before they are emptied until they are whole.
    over: BTreeMap<usize, String>,
    /// What each item being copied by this run is writing: its part, if it
    /// has one, and last the file it will be. No other job writes any of them
    /// meanwhile.
    writing: BTreeMap<usize, Vec<Part>>,
    /// When each source was asked for, by the queue's own count: again, if
    /// it was asked for twice before it began.
    asked: Vec<u64>,
    /// Files that other jobs have put where this one may still copy to, and
    /// when those were asked for; by their path in lower case.
    outdone: HashMap<String, Vec<(PathBuf, u64)>>,
    /// The items it copied, and the date each copy was given.
    put: BTreeMap<usize, Option<i64>>,
    directories: Arc<Directories>,
    task: Option<JoinHandle<()>>,
    sample: Option<(Instant, u64)>,
    /// Which connection of its link it runs on, or last did; `None` if there
    /// was none when it started.
    session: Option<u64>,
    /// The most it had copied when it lost one: bytes, and files and folders.
    farthest: (u64, usize),
    /// How many times in a row it has lost it without getting any further.
    losses: u32,
}

/// What [`Transfers::changes_since`] has told of the queue as a whole.
#[derive(Default)]
struct Told {
    /// One more each time that something is found changed.
    revision: u64,
    ids: Vec<u64>,
    /// The revision `ids` are of.
    ids_at: u64,
}

struct Inner {
    runtime: Handle,
    jobs: Mutex<Vec<Job>>,
    /// Locked after `jobs`.
    told: Mutex<Told>,
    /// Parts being deleted, by a number of their own: nobody goes on from
    /// them. Locked after `jobs`, or alone.
    doomed: Mutex<BTreeMap<u64, Doomed>>,
    next_id: AtomicU64,
    /// How many jobs have started.
    started: AtomicU64,
    /// [`COPIES_IDLE`], or what a test says.
    idle: Duration,
}

/// The queue, shared by every browser: closing one leaves its transfers
/// running.
#[derive(Clone)]
pub struct Transfers {
    inner: Arc<Inner>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

impl Transfers {
    /// Jobs run on `runtime`.
    pub fn new(runtime: Handle) -> Self {
        Self::with_idle(runtime, COPIES_IDLE)
    }

    fn with_idle(runtime: Handle, idle: Duration) -> Self {
        Self {
            inner: Arc::new(Inner {
                runtime,
                jobs: Mutex::new(Vec::new()),
                told: Mutex::default(),
                doomed: Mutex::default(),
                next_id: AtomicU64::new(1),
                started: AtomicU64::new(0),
                idle,
            }),
        }
    }

    /// Queues a copy; it starts when there is room. One that another job has
    /// yet to begin is not done twice: it returns that job's id, which goes on
    /// if it had stopped.
    pub fn add(&self, link: Arc<Link>, mut request: Request) -> u64 {
        let direction = request.direction;
        let mut paths = HashSet::new();
        request.sources.retain(|s| paths.insert(s.path.clone()));
        // Two with one name, from different folders: nobody was asked which.
        let mut names = HashSet::new();
        for source in &mut request.sources {
            if !names.insert(source_name(direction, &source.path)) {
                source.on_conflict = OnConflict::KeepBoth;
            }
        }
        let mut jobs = lock(&self.inner.jobs);
        let new = self.inner.next_id.fetch_add(1, Ordering::Relaxed);
        let id = already(&mut jobs, &link, &mut request, new).unwrap_or_else(|| {
            jobs.push(Job::new(new, link, request));
            new
        });
        drop(jobs);
        pump(&self.inner);
        id
    }

    /// Every job, oldest first, with its progress now.
    pub fn jobs(&self) -> Vec<JobView> {
        let mut jobs = lock(&self.inner.jobs);
        refresh(&mut jobs);
        jobs.iter().map(|j| j.view.clone()).collect()
    }

    /// What changed since `revision`, which an earlier call gave; all there
    /// is, since 0. Whoever shows the queue asks often, and of a long one
    /// little changes: that is all it is given.
    pub fn changes_since(&self, revision: u64) -> Changes {
        let mut jobs = lock(&self.inner.jobs);
        refresh(&mut jobs);
        let mut told = lock(&self.inner.told);
        let next = told.revision + 1;
        for j in jobs.iter_mut() {
            if j.told.as_ref().is_none_or(|(view, _)| *view != j.view) {
                j.told = Some((j.view.clone(), next));
                told.revision = next;
            }
        }
        let ids = || jobs.iter().map(|j| j.view.id);
        if !ids().eq(told.ids.iter().copied()) {
            told.ids = ids().collect();
            told.ids_at = next;
            told.revision = next;
        }
        Changes {
            revision: told.revision,
            jobs: (jobs.iter())
                .filter_map(|j| j.told.as_ref())
                .filter(|(_, at)| *at > revision)
                .map(|(view, _)| view.clone())
                .collect(),
            ids: (told.ids_at > revision).then(|| told.ids.clone()),
        }
    }

    /// Jobs that would lose something if the app ended: those moving,
    /// waiting or paused, as the queue goes with it; those that go on when
    /// their connection is back, if it is being made; and those that failed
    /// knowing which file they left half written on the server.
    pub fn at_stake(&self) -> usize {
        lock(&self.inner.jobs)
            .iter()
            .filter(|j| match j.view.state {
                JobState::Queued | JobState::Running | JobState::Paused => true,
                JobState::Failed => {
                    !j.over.is_empty() || j.waits_for_connection() == Some(Wait::Connection)
                }
                JobState::Done | JobState::Cancelled => false,
            })
            .count()
    }

    /// Jobs not finished (running, waiting, paused or failed).
    pub fn active(&self) -> usize {
        lock(&self.inner.jobs)
            .iter()
            .filter(|j| !j.view.state.finished())
            .count()
    }

    /// Stops a job, keeping what it has done. One that waits for its
    /// connection does not go on when that is back.
    pub fn pause(&self, id: u64) {
        let mut jobs = lock(&self.inner.jobs);
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && j.is_underway()
        {
            // Kept: a cancel waits for it to have stopped.
            if let Some(t) = &j.task {
                t.abort();
            }
            j.view.state = JobState::Paused;
            j.hold = None;
            j.view.error = None;
            j.view.ended_at = None;
            let link = Arc::clone(&j.link);
            give_back(&self.inner, &jobs, &link);
        }
        drop(jobs);
        pump(&self.inner);
    }

    /// Queues a paused or failed job again, to go on where it stopped.
    pub fn resume(&self, id: u64) {
        let mut jobs = lock(&self.inner.jobs);
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && matches!(j.view.state, JobState::Paused | JobState::Failed)
        {
            j.queue_again();
        }
        drop(jobs);
        pump(&self.inner);
    }

    /// Goes on with what stopped for want of `link`'s connection, which is
    /// back. Not with what was paused, nor with what someone waited for, nor
    /// with what gets no further however often it is tried.
    pub fn link_is_back(&self, link: &Arc<Link>) {
        for j in lock(&self.inner.jobs).iter_mut() {
            if Arc::ptr_eq(&j.link, link) && j.goes_on_alone() {
                j.go_on();
            }
        }
        pump(&self.inner);
    }

    /// Stops a job for good, deleting the `.part`s it was writing. What it
    /// finished stays, and the folders it made end as open as their sources.
    pub fn cancel(&self, id: u64) {
        let mut jobs = lock(&self.inner.jobs);
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && !j.view.state.finished()
        {
            let task = j.task.take();
            if let Some(t) = &task {
                t.abort();
            }
            j.view.state = JobState::Cancelled;
            let local = j.local.take().map(|(_, local)| local);
            let again = (j.request.direction == Direction::Download).then(|| j.local_again(0));
            let directories = std::mem::take(&mut j.directories);
            let parts = j.take_parts();
            j.view.ended_at = Some(now_secs());
            let link = Arc::clone(&j.link);
            // Until what it leaves on the server is as it has to be.
            let hold = link.hold();
            j.hold = None;
            let parts = doom(&self.inner, &mut jobs, id, parts);
            give_back(&self.inner, &jobs, &link);
            if !parts.is_empty() || !directories.is_empty() {
                self.inner.runtime.spawn(async move {
                    // Once the job has stopped: nothing it had under way
                    // makes a part after it was deleted, nor a folder.
                    if let Some(t) = task {
                        let _ = t.await;
                    }
                    directories.settled().await;
                    let local = local.or_else(|| again?.take().ok().map(Arc::new));
                    // The parts first: a folder may end closed to writing.
                    for part in parts {
                        part.delete(local.as_deref()).await;
                    }
                    let remote = link.get();
                    (directories.open_up(remote.as_deref(), local.as_deref())).await;
                    drop(hold);
                });
            }
        }
        drop(jobs);
        pump(&self.inner);
    }

    /// Takes a job off the list; one not finished is cancelled first.
    pub fn remove(&self, id: u64) {
        self.cancel(id);
        lock(&self.inner.jobs).retain(|j| j.view.id != id);
    }

    /// Takes every finished job off the list.
    pub fn clear_finished(&self) {
        lock(&self.inner.jobs).retain(|j| !j.view.state.finished());
    }

    /// Takes every failed job off the list, as [`remove`](Self::remove)
    /// does. Those that left a file half written on the server stay: nothing
    /// else says which. So do those that go on once their connection, which
    /// is being made again, is back.
    pub fn clear_failed(&self) {
        let ids: Vec<u64> = lock(&self.inner.jobs)
            .iter()
            .filter(|j| {
                j.view.state == JobState::Failed
                    && j.over.is_empty()
                    && j.waits_for_connection() != Some(Wait::Connection)
            })
            .map(|j| j.view.id)
            .collect();
        for id in ids {
            self.remove(id);
        }
    }

    /// Pauses every running or waiting job, be it for its turn or for its
    /// connection.
    pub fn pause_all(&self) {
        let ids: Vec<u64> = lock(&self.inner.jobs)
            .iter()
            .filter(|j| j.is_underway())
            .map(|j| j.view.id)
            .collect();
        for id in ids {
            self.pause(id);
        }
    }

    /// Waits until the job stops (finished, paused or failed): for tests
    /// and the command line.
    pub async fn wait(&self, id: u64) -> Option<JobView> {
        loop {
            let view = self.jobs().into_iter().find(|j| j.id == id)?;
            if !matches!(view.state, JobState::Queued | JobState::Running) {
                return Some(view);
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
}

/// Brings the views up to date: progress, speed, and what each waits for.
fn refresh(jobs: &mut [Job]) {
    let now = Instant::now();
    let running = Running::of(jobs);
    for j in jobs {
        let done = j.progress.load(Ordering::Relaxed);
        j.view.done = done;
        if j.view.state == JobState::Running {
            match j.sample {
                Some((at, before)) if now - at >= Duration::from_millis(500) => {
                    let rate = (done.saturating_sub(before)) as f64 / (now - at).as_secs_f64();
                    j.view.rate = if j.view.rate == 0.0 {
                        rate
                    } else {
                        0.6 * j.view.rate + 0.4 * rate
                    };
                    j.sample = Some((now, done));
                }
                Some(_) => {}
                None => j.sample = Some((now, done)),
            }
        } else {
            j.view.rate = 0.0;
            j.sample = None;
        }
        j.view.incomplete = j.over.values().cloned().collect();
        j.view.waits = j.waits(&running);
    }
}

impl Job {
    fn new(id: u64, link: Arc<Link>, request: Request) -> Self {
        let view = JobView {
            id,
            direction: request.direction,
            name: request.name(0),
            source: request.sources[0].path.clone(),
            sources: u32::try_from(request.sources.len()).unwrap_or(u32::MAX),
            dest_dir: request.dest_dir.clone(),
            host: link.label().to_owned(),
            is_dir: false,
            files: 0,
            files_done: 0,
            skipped: 0,
            uncopied: 0,
            uncopied_why: Vec::new(),
            incomplete: Vec::new(),
            notes: Vec::new(),
            total: 0,
            done: 0,
            rate: 0.0,
            state: JobState::Queued,
            waits: None,
            error: None,
            ended_at: None,
        };
        let dest_names = (request.sources.iter().enumerate())
            .map(|(top, s)| (s.on_conflict != OnConflict::KeepBoth).then(|| request.name(top)))
            .collect();
        Self {
            view,
            told: None,
            hold: Some(link.hold()),
            link,
            local: None,
            local_ids: vec![None; request.sources.len()],
            items: None,
            next: 0,
            ahead: BTreeSet::new(),
            sizes: BTreeMap::new(),
            dest_names,
            progress: Arc::new(AtomicU64::new(0)),
            parts: BTreeMap::new(),
            inherited: Vec::new(),
            over: BTreeMap::new(),
            writing: BTreeMap::new(),
            asked: vec![id; request.sources.len()],
            outdone: HashMap::new(),
            put: BTreeMap::new(),
            directories: Arc::new(Directories::default()),
            task: None,
            sample: None,
            session: None,
            farthest: (0, 0),
            losses: 0,
            request: Arc::new(request),
        }
    }

    /// Queues it as whoever looks at it asks.
    fn queue_again(&mut self) {
        self.losses = 0;
        self.go_on();
    }

    fn go_on(&mut self) {
        self.view.state = JobState::Queued;
        self.hold = Some(self.link.hold());
        self.view.error = None;
        self.view.ended_at = None;
    }

    /// Notes that it lost its connection, if that is why it failed. One that
    /// had none to begin with tried nothing.
    fn count_loss(&mut self) {
        if self.view.error != Some(Error::Lost) || self.session.is_none() {
            return;
        }
        let (bytes, items) = (
            self.progress.load(Ordering::Relaxed),
            self.next + self.ahead.len(),
        );
        let further = bytes > self.farthest.0 || items > self.farthest.1;
        self.losses = if further { 0 } else { self.losses + 1 };
        self.farthest = (bytes.max(self.farthest.0), items.max(self.farthest.1));
    }

    fn side(&self) -> Side<'_> {
        Side {
            link: &self.link,
            dest_dir: &self.request.dest_dir,
        }
    }

    fn finished(&self, i: usize) -> bool {
        i < self.next || self.ahead.contains(&i)
    }

    /// Whether it has yet to look at what it copies: whatever that is by then
    /// is what it will copy.
    fn untouched(&self) -> bool {
        self.items.is_none() && self.local_ids.iter().all(Option::is_none)
    }

    /// Whether it has something left to copy of the source at `path`.
    fn wants(&self, path: &str) -> bool {
        let sources = &self.request.sources;
        match &self.items {
            None => sources.iter().any(|source| source.path == path),
            Some(items) => (items.iter().enumerate())
                .any(|(i, item)| sources[item.top].path == path && !self.finished(i)),
        }
    }

    /// What other jobs have put at `dest`, or at what may be another name of
    /// it, having been asked for after source `top` of this one.
    fn outdone_by(&self, top: usize, dest: &Part) -> Vec<PathBuf> {
        if self.outdone.is_empty() {
            return Vec::new();
        }
        let there = self.outdone.get(&folded(&dest.whole(self.side())));
        (there.into_iter().flatten())
            .filter(|(_, asked)| *asked > self.asked[top])
            .map(|(place, _)| place.clone())
            .collect()
    }

    /// Where `item` goes, whole; `None` if it has no name there yet.
    fn place_of(&self, item: &Item) -> Option<PathBuf> {
        let (request, name) = (&self.request, self.dest_names[item.top].as_ref()?);
        let rel = rel_join(name, &item.rel);
        Some(match request.direction {
            Direction::Upload => join(&request.dest_dir, &rel).into(),
            Direction::Download => local_join(Path::new(&request.dest_dir), &rel).ok()?,
        })
    }

    /// Where what `item` copies is, whole.
    fn origin_of(&self, item: &Item) -> PathBuf {
        rel_join(&self.request.sources[item.top].path, &item.rel).into()
    }

    /// Whether it copied `origin` to `place`, asked for before `asked`, and
    /// `there` is that, as it left it.
    fn put_there(&self, there: &Entry, place: &Path, origin: &Path, asked: u64) -> bool {
        let Some(items) = &self.items else {
            return false;
        };
        there.kind == Kind::File
            && self.put.iter().any(|(i, modified)| {
                let item = &items[*i];
                let size = self.sizes.get(i).copied().unwrap_or(item.size);
                (there.size, there.modified) == (size, *modified)
                    && modified.is_some()
                    && self.asked[item.top] < asked
                    && self.origin_of(item) == origin
                    && self.place_of(item).is_some_and(|own| own == place)
            })
    }

    /// Where the source of item `i` is.
    fn source_of(&self, i: usize) -> &str {
        let top = self.items.as_ref().map_or(0, |items| items[i].top);
        &self.request.sources[top].path
    }

    /// The parts that are its to delete if it goes no further, each with the
    /// source it is of.
    fn take_parts(&mut self) -> Vec<(String, Part)> {
        let mut all = std::mem::take(&mut self.inherited);
        for (i, part) in std::mem::take(&mut self.parts) {
            all.push((self.source_of(i).to_owned(), part));
        }
        all
    }

    /// To hold again what [`local`](Self::local) says, `top` being the source
    /// of an upload.
    fn local_again(&self, top: usize) -> LocalAgain {
        let request = &self.request;
        LocalAgain {
            direction: request.direction,
            path: match request.direction {
                Direction::Upload => request.sources[top].path.clone(),
                Direction::Download => request.dest_dir.clone(),
            },
            was: self.local_ids[top],
            loosely: self.directories.without_modes(),
            parts: (self.parts.values())
                .filter_map(|part| match part {
                    Part::Local(path) => Some(path.clone()),
                    Part::Remote { .. } => None,
                })
                .collect(),
        }
    }
}

/// The job that copies all of `request`, if one does. Takes from it the
/// sources that one waiting will copy, with the same conflict choice: asked
/// for twice in a row, nothing is copied twice. Only one that has not looked
/// at them yet: what it has seen may have changed, and be asked for again
/// because of that. `asked` is when.
fn already(jobs: &mut [Job], link: &Arc<Link>, request: &mut Request, asked: u64) -> Option<u64> {
    if request.interactive {
        return None;
    }
    let (direction, dest_dir) = (request.direction, &request.dest_dir);
    let sources = &mut request.sources;
    let alike = |j: &Job| {
        let theirs = &j.request;
        j.untouched()
            && Arc::ptr_eq(&j.link, link)
            && (theirs.direction, &theirs.dest_dir) == (direction, dest_dir)
            && !theirs.interactive
    };
    // One that stopped before it began goes on for both.
    let stopped = jobs.iter_mut().find(|j| {
        matches!(j.view.state, JobState::Paused | JobState::Failed)
            && alike(j)
            && j.request.sources == *sources
    });
    if let Some(j) = stopped {
        j.asked.fill(asked);
        j.queue_again();
        return Some(j.view.id);
    }
    let mut doing = None;
    for j in jobs.iter_mut() {
        if j.view.state != JobState::Queued || !alike(j) {
            continue;
        }
        let theirs: HashMap<&Source, usize> = (j
            .request
            .sources
            .iter()
            .enumerate()
            .map(|(top, s)| (s, top)))
        .collect();
        let before = sources.len();
        sources.retain(|source| match theirs.get(source) {
            Some(&top) => {
                j.asked[top] = asked;
                false
            }
            None => true,
        });
        if sources.len() < before {
            doing = Some(j.view.id);
        }
    }
    doing.filter(|_| sources.is_empty())
}

/// Those of `parts`, which were job `id`'s, to delete: the ones that no other
/// job not finished has, nor may go on from. A file copied again goes on from
/// the part of the copy that failed, and that job is then the one to delete
/// it, even if it still waits for its turn. Decided with the jobs locked, so
/// that whoever wants one of them from now on waits until it is gone.
fn doom(
    inner: &Arc<Inner>,
    jobs: &mut [Job],
    id: u64,
    parts: impl IntoIterator<Item = (String, Part)>,
) -> Vec<Doom> {
    let Some(job) = jobs.iter().find(|j| j.view.id == id) else {
        return Vec::new();
    };
    let (link, request) = (Arc::clone(&job.link), Arc::clone(&job.request));
    let other = |j: &Job| j.view.id != id && !j.view.state.finished();
    let mut doomed = Vec::new();
    for (source, part) in parts {
        let side = Side {
            link: &link,
            dest_dir: &request.dest_dir,
        };
        let has_it = |j: &Job| {
            let mut theirs = (j.parts.values()).chain(j.inherited.iter().map(|(_, part)| part));
            other(j) && theirs.any(|p| part.same(side, p, j.side()))
        };
        let wants_it = |j: &Job| {
            let theirs = &j.request;
            other(j)
                && Arc::ptr_eq(&j.link, &link)
                && (theirs.direction, &theirs.dest_dir) == (request.direction, &request.dest_dir)
                && j.wants(&source)
        };
        if jobs.iter().any(has_it) {
            continue;
        }
        match jobs.iter().position(wants_it) {
            Some(heir) => jobs[heir].inherited.push((source, part)),
            None => doomed.push(part),
        }
    }
    (doomed.into_iter())
        .map(|part| {
            let doomed = Doomed {
                part,
                _hold: link.hold(),
                link: Arc::clone(&link),
                dest_dir: request.dest_dir.clone(),
            };
            let key = inner.next_id.fetch_add(1, Ordering::Relaxed);
            lock(&inner.doomed).insert(key, doomed);
            Doom {
                inner: Arc::clone(inner),
                key,
            }
        })
        .collect()
}

/// A part being deleted.
struct Doomed {
    part: Part,
    link: Arc<Link>,
    _hold: Hold,
    dest_dir: String,
}

/// Holds a part as [`Doomed`], until it is deleted or nobody will.
struct Doom {
    inner: Arc<Inner>,
    key: u64,
}

impl Doom {
    /// Deletes the part, of a download's in `local`.
    async fn delete(self, local: Option<&LocalRoot>) {
        let what = (lock(&self.inner.doomed).get(&self.key))
            .map(|doomed| (doomed.part.clone(), doomed.link.get()));
        match what {
            Some((Part::Remote { path, on, .. }, remote)) => {
                if let Some(raw) = on.upgrade()
                    && remove_on(&raw, &path).await != Err(Error::Lost)
                {
                    return;
                }
                if let Some(remote) = remote {
                    let _ = remote.remove_file(&path).await;
                }
            }
            Some((Part::Local(path), _)) => {
                if let Some(root) = local {
                    let _ = root.remove_part(&path);
                }
            }
            None => {}
        }
    }
}

/// Deletes `parts`, of a download's in `local`, without waiting for it.
fn delete_all(inner: &Inner, parts: Vec<Doom>, local: Option<Arc<LocalRoot>>) {
    if parts.is_empty() {
        return;
    }
    inner.runtime.spawn(async move {
        for part in parts {
            part.delete(local.as_deref()).await;
        }
    });
}

impl Drop for Doom {
    fn drop(&mut self) {
        lock(&self.inner.doomed).remove(&self.key);
    }
}

/// Whether another job is writing one of `parts` now, or it is being deleted.
fn busy(inner: &Inner, jobs: &[Job], id: u64, parts: &[Part]) -> bool {
    let Some(job) = jobs.iter().find(|j| j.view.id == id) else {
        return false;
    };
    let among = |theirs: &Part, side: Side<'_>| {
        (parts.iter()).any(|part| part.may_be(job.side(), theirs, side))
    };
    let written = jobs.iter().any(|other| {
        other.view.id != id
            && other.view.state == JobState::Running
            && (other.writing.values().flatten()).any(|theirs| among(theirs, other.side()))
    });
    written
        || lock(&inner.doomed).values().any(|doomed| {
            let side = Side {
                link: &doomed.link,
                dest_dir: &doomed.dest_dir,
            };
            among(&doomed.part, side)
        })
}

/// Tells the jobs that may still copy something to `place`, where job `id`
/// has just put item `i`, that they were asked for before it. It still holds
/// the place: who waits for it knows this by the time it is free.
fn outdo(inner: &Inner, id: u64, i: usize, place: &Part) {
    let mut jobs = lock(&inner.jobs);
    let Some(ours) = jobs.iter().find(|j| j.view.id == id) else {
        return;
    };
    let top = ours.items.as_ref().map_or(0, |items| items[i].top);
    let (place, asked) = (place.whole(ours.side()), ours.asked[top]);
    let (link, direction) = (Arc::clone(&ours.link), ours.request.direction);
    let name = folded(&place);
    let within = |dir: &str| Path::new(&name).starts_with(folded(Path::new(dir)));
    // A link took it out of the folder: it may be anybody's.
    let away = !within(&ours.request.dest_dir);
    for other in jobs.iter_mut() {
        // The number of a job is when its first source was asked for.
        if other.view.id < asked
            && other.view.id != id
            && !other.view.state.finished()
            && other.request.direction == direction
            && (direction == Direction::Download || Arc::ptr_eq(&other.link, &link))
            && (away || within(&other.request.dest_dir))
        {
            let there = other.outdone.entry(name.clone()).or_default();
            there.retain(|(other, _)| *other != place);
            there.push((place.clone(), asked));
        }
    }
}

/// What it takes to hold a job's file or folder here, the first time or
/// again.
struct LocalAgain {
    direction: Direction,
    path: String,
    was: Option<LocalId>,
    /// Its disk may have given it another number since.
    loosely: bool,
    /// What the job was writing in it.
    parts: Vec<PathBuf>,
}

impl LocalAgain {
    /// Fails if another has its path now.
    fn take(self) -> Result<LocalRoot> {
        let path = Path::new(&self.path);
        let root = match self.direction {
            Direction::Upload => LocalRoot::source(path),
            Direction::Download => LocalRoot::destination(path),
        }?;
        match self.was {
            Some(was) => root.if_still(&was, self.loosely, &self.parts),
            None => Ok(root),
        }
    }
}

/// Holds what job `id` needs of this machine to copy source `top`: that, or
/// the folder it downloads to. Fails if another has its path since the job
/// first held it, or if the job stopped for good.
fn hold_local(inner: &Inner, id: u64, top: usize) -> Result<Arc<LocalRoot>> {
    let held = with_job(inner, id, |j| {
        let which = match j.request.direction {
            Direction::Upload => top,
            Direction::Download => 0,
        };
        match &j.local {
            Some((held, local)) if *held == which => (which, Ok(Arc::clone(local))),
            _ => (which, Err(j.local_again(which))),
        }
    });
    let (which, again) = match held.ok_or_else(stopped)? {
        (_, Ok(local)) => return Ok(local),
        (which, Err(again)) => (which, again),
    };
    let local = Arc::new(again.take()?);
    let id_now = local.id()?;
    with_job(inner, id, |j| {
        (!j.view.state.finished()).then(|| {
            // Its disk may call it something else than before.
            j.local_ids[which] = Some(id_now);
            j.local = Some((which, Arc::clone(&local)));
        })
    })
    .flatten()
    .ok_or_else(stopped)?;
    Ok(local)
}

/// Its job was paused or cancelled: nobody reads it.
fn stopped() -> Error {
    Error::Other("stopped".into())
}

/// Whether some copy of `link`'s queue is running or about to.
fn copying(jobs: &[Job], link: &Arc<Link>) -> bool {
    jobs.iter().any(|j| {
        matches!(j.view.state, JobState::Queued | JobState::Running)
            && !j.request.interactive
            && Arc::ptr_eq(&j.link, link)
    })
}

/// Closes the channel that `link` has for its copies if none begins in a
/// while: a server lets in only so many, and the next browser may need it.
/// Decided with the jobs locked, for one that starts not to lose it.
fn give_back(inner: &Arc<Inner>, jobs: &[Job], link: &Arc<Link>) {
    if copying(jobs, link) {
        return;
    }
    let (idle, last) = (inner.idle, link.turn.load(Ordering::Relaxed));
    // Not to keep a connection that nobody else has.
    let (task_inner, task_link) = (Arc::downgrade(inner), Arc::downgrade(link));
    inner.runtime.spawn(async move {
        tokio::time::sleep(idle).await;
        let (Some(inner), Some(link)) = (task_inner.upgrade(), task_link.upgrade()) else {
            return;
        };
        let jobs = lock(&inner.jobs);
        // If another one went meanwhile, its own end sees to it.
        if link.turn.load(Ordering::Relaxed) == last && !copying(&jobs, &link) {
            link.copies_ended();
        }
    });
}

/// Starts waiting jobs while there is room.
fn pump(inner: &Arc<Inner>) {
    let mut jobs = lock(&inner.jobs);
    while let Some(i) = next_to_start(&jobs) {
        let j = &mut jobs[i];
        if !j.request.interactive {
            let turn = inner.started.fetch_add(1, Ordering::Relaxed) + 1;
            j.link.turn.store(turn, Ordering::Relaxed);
        }
        j.view.state = JobState::Running;
        j.session = None;
        j.writing.clear();
        let (id, task_inner) = (j.view.id, Arc::clone(inner));
        let task = inner.runtime.spawn(async move {
            let result = run(&task_inner, id).await;
            finish(&task_inner, id, result);
        });
        j.task = Some(task);
    }
}

fn finish(inner: &Arc<Inner>, id: u64, result: Result<()>) {
    {
        let mut jobs = lock(&inner.jobs);
        let (mut unused, mut link, mut hold) = ((Vec::new(), None), None, None);
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && j.view.state == JobState::Running
        {
            j.task = None;
            link = Some(Arc::clone(&j.link));
            j.view.ended_at = Some(now_secs());
            match result {
                Ok(()) => {
                    j.view.state = JobState::Done;
                    j.parts.clear();
                    let local = j.local.take().map(|(_, local)| local);
                    unused = (std::mem::take(&mut j.inherited), local);
                    j.directories = Arc::new(Directories::default());
                }
                Err(e) => {
                    j.view.state = JobState::Failed;
                    j.view.error = Some(e);
                    j.local = None;
                    j.count_loss();
                    // Its connection was back before this one was known to
                    // be gone: nobody will say so again.
                    if j.goes_on_alone() && j.link.nth().is_some_and(|n| j.session != Some(n)) {
                        j.go_on();
                    }
                }
            }
            if j.view.state != JobState::Queued {
                hold = j.hold.take();
            }
        }
        let (parts, local) = unused;
        let parts = doom(inner, &mut jobs, id, parts);
        delete_all(inner, parts, local);
        // Not before those to delete hold it too.
        drop(hold);
        if let Some(link) = link {
            give_back(inner, &jobs, &link);
        }
    }
    pump(inner);
}

/// What `run` needs of a job, taken under the lock.
struct Snapshot {
    request: Arc<Request>,
    items: Option<Arc<Vec<Item>>>,
    next: usize,
    ahead: BTreeSet<usize>,
    sizes: BTreeMap<usize, u64>,
    dest_names: Vec<Option<String>>,
    progress: Arc<AtomicU64>,
    directories: Arc<Directories>,
    copied: bool,
}

fn with_job<T>(inner: &Inner, id: u64, f: impl FnOnce(&mut Job) -> T) -> Option<T> {
    lock(&inner.jobs)
        .iter_mut()
        .find(|j| j.view.id == id)
        .map(f)
}

/// Copies job `id`, or what is left of it, over its link as it is now.
async fn run(inner: &Arc<Inner>, id: u64) -> Result<()> {
    let job = with_job(inner, id, |j| (Arc::clone(&j.link), j.request.interactive));
    let Some((link, interactive)) = job else {
        return Ok(());
    };
    let session = if interactive {
        link.for_now()
    } else {
        link.for_copies().await
    };
    let (nth, remote) = session.ok_or(Error::Lost)?;
    with_job(inner, id, |j| j.session = Some(nth));
    let browsed = || link.browsed(&remote, Instant::now());
    let result = run_on(&remote, &browsed, inner, id).await;
    if result == Err(Error::Lost) {
        link.forget_copies(&remote);
    }
    result
}

async fn run_on(
    remote: &Arc<Remote>,
    browsed: Browsed<'_>,
    inner: &Arc<Inner>,
    id: u64,
) -> Result<()> {
    let Some(s) = with_job(inner, id, |j| Snapshot {
        request: Arc::clone(&j.request),
        items: j.items.clone(),
        next: j.next,
        ahead: j.ahead.clone(),
        sizes: j.sizes.clone(),
        dest_names: j.dest_names.clone(),
        progress: Arc::clone(&j.progress),
        directories: Arc::clone(&j.directories),
        copied: !j.put.is_empty(),
    }) else {
        return Ok(());
    };
    let req = &s.request;
    let up = req.direction == Direction::Upload;
    // Waiting jobs consume no local descriptors. One acquires its authority
    // when it first runs, retains it through a pause, and once it has failed
    // acquires it again, if it is still there to acquire. An unsuccessful
    // acquisition is not cached, so retry can recover. Of many sources, each
    // is held in its turn.
    let local = if up && req.sources.len() > 1 {
        None
    } else {
        Some(hold_local(inner, id, 0)?)
    };

    let items = match s.items {
        Some(items) => items,
        None => {
            let Expanded {
                items,
                left_out,
                skipped,
                is_dir,
                ids,
            } = expand(remote, req, local.as_ref()).await?;
            let items = Arc::new(items);
            let files = items.iter().filter(|i| !i.dir).count() as u32;
            let total = items.iter().map(|i| i.size).sum();
            with_job(inner, id, |j| {
                j.items = Some(Arc::clone(&items));
                j.view.is_dir = is_dir;
                j.view.files = files + skipped;
                j.view.skipped = skipped;
                j.view.total = total;
                j.view.uncopied = 0;
                j.view.uncopied_why.clear();
                left_out.into_iter().for_each(|e| j.view.leave_out(e));
                for (top, was) in ids {
                    j.local_ids[top] = Some(was);
                }
            });
            items
        }
    };

    let finished = |i: usize| i < s.next || s.ahead.contains(&i);
    let base = (items.iter().enumerate())
        .filter(|&(i, _)| finished(i))
        .map(|(i, item)| s.sizes.get(&i).copied().unwrap_or(item.size))
        .sum();
    s.progress.store(base, Ordering::Relaxed);
    let pace = Mutex::new(Pace::new(Instant::now()));
    let job = &JobRun {
        inner,
        id,
        remote,
        req,
        progress: &s.progress,
        pace: &pace,
        browsed,
        directories: &s.directories,
    };
    let mut flight = InFlight::default();
    let mut flow = Flow {
        dirs: HashMap::new(),
        out: HashSet::new(),
        copied: s.copied,
        refused: Vec::new(),
        weight: 0,
        pace: &pace,
        browsed,
    };
    // Where everything goes, in lower case, to tell twins: names that a
    // server, or this machine, may take for the same.
    let mut names = HashSet::new();
    let place = |item: &Item| match &s.dest_names[item.top] {
        Some(name) => rel_join(name, &item.rel).to_lowercase(),
        // A name that will be nobody else's.
        None => format!("\0{}/{}", item.top, item.rel.to_lowercase()),
    };
    for (i, item) in items.iter().enumerate() {
        if finished(i) {
            continue;
        }
        let twin = !names.insert(place(item));
        let parent = parent_rel(&item.rel).map(|p| (item.top, p));
        // Room for it, the folder it goes in, and for a twin, all before
        // it finished.
        while !flow.room(flight.len(), weight(item))
            || (twin && flight.len() > 0)
            || parent.is_some_and(|p| flow.dirs.get(&p) == Some(&None))
        {
            let (k, done) = flight.next().await.expect("items in flight");
            job.settle(k, &items, done?, &mut flow);
        }
        if flow.out.contains(&i) {
            continue;
        }
        let local = match hold_local(inner, id, item.top) {
            Ok(local) => local,
            Err(e) if up && job.many() && (e.is_of_one() || matches!(e, Error::Changed(_))) => {
                job.count(i, &items, Done::Gone(e), &mut flow);
                continue;
            }
            Err(e) => return Err(e),
        };
        let fresh = !twin && parent.is_some_and(|p| flow.dirs.get(&p) == Some(&Some(true)));
        if item.dir {
            flow.dirs.insert((item.top, item.rel.as_str()), None);
        }
        flow.weight += weight(item);
        flight.push(async move { (i, job.copy(i, item, &local, fresh).await) });
    }
    while let Some((k, done)) = flight.next().await {
        job.settle(k, &items, done?, &mut flow);
    }
    if let Some((_, why)) = flow.refused.into_iter().next() {
        return Err(why);
    }
    let note = |note| {
        with_job(inner, id, |j| j.view.note(note));
    };
    (s.directories.finish(remote, local.as_deref(), note)).await
}

/// What a run keeps while it hands out its items.
struct Flow<'a> {
    /// The folders this run started, by their source: `None` while being
    /// made, then whether it made them (so that they hold only what the job
    /// puts there).
    dirs: HashMap<(usize, &'a str), Option<bool>>,
    /// The items below a folder this run left out: they go with it.
    out: HashSet<usize>,
    /// Whether the job has copied some file, in this run or before.
    copied: bool,
    /// What was refused while it had not, and why: left out as soon as it has.
    /// Until then it is not finished, as it may be that nothing is let in.
    refused: Vec<(usize, Error)>,
    /// What the items in flight may have on their way at once.
    weight: u64,
    /// How fast this run goes.
    pace: &'a Mutex<Pace>,
    browsed: Browsed<'a>,
}

impl Flow<'_> {
    /// Whether one more item that may have `weight` bytes on its way goes
    /// along with the `in_flight` ones. Together they have no more on their
    /// way than one file would (its window: about two seconds' worth at the
    /// speed measured lately), so a slow server is not given much more than
    /// it answers. Alone, any item goes.
    fn room(&self, in_flight: usize, weight: u64) -> bool {
        let budget = lock(self.pace).room(Instant::now(), (self.browsed)());
        in_flight == 0 || (in_flight < FILES_AT_ONCE && self.weight + weight <= budget)
    }
}

/// What an item may have on its way at once: a file starts with as much
/// as its first window.
fn weight(item: &Item) -> u64 {
    item.size.min(pipe::START_WINDOW)
}

/// What became of an item.
enum Done {
    /// A folder; `made` if this run made it.
    Dir { made: bool, note: Option<Note> },
    /// Left as it was, by the conflict choice.
    Skipped,
    /// Copied, with `size` bytes as it was then (in the progress already), and
    /// its date; `there` is where it is now.
    Copied {
        size: u64,
        modified: Option<i64>,
        there: Part,
        notes: Vec<Note>,
    },
    /// It cannot be copied, and the rest goes on without it.
    LeftOut(Error),
    /// It may not be put there: the same, once something could be.
    Refused(Error),
    /// Its source is not there any more, or is another: what was not copied
    /// of it is left out, as one thing.
    Gone(Error),
}

/// Why an item was not copied.
enum Fault {
    /// Something of its own: in a folder, the rest goes on without it.
    Item(Error),
    /// The job's.
    Job(Error),
    /// It may not be put there: the folder it goes in takes nothing new
    /// (`by_folder`), or what is there does not let itself be replaced.
    Refused { why: Error, by_folder: bool },
    /// Another job is writing one of these, or has just put something there
    /// that was asked for later: it starts again once that one is done.
    Busy(Vec<Part>),
}

impl From<Error> for Fault {
    fn from(e: Error) -> Self {
        Self::Job(e)
    }
}

impl Fault {
    /// From reading what is copied.
    fn source(e: Error) -> Self {
        let e = e.of_listed();
        if e.is_of_one() {
            Self::Item(e)
        } else {
            Self::Job(e)
        }
    }

    /// From writing the copy of `source` in its folder. That its name cannot
    /// be there, or that a link would take it out of the folder chosen, is its
    /// own, and so may be that the folder refuses it
    /// ([`Refused`](Self::Refused)); anything else (a full disk) is the job's.
    fn dest(e: Error, source: &str) -> Self {
        match e {
            Error::BadName(_) => Self::Item(Error::BadName(source.to_owned())),
            Error::Outside(_) => Self::Item(e),
            Error::Denied(_) => Self::Refused {
                why: e,
                by_folder: true,
            },
            e => Self::Job(e),
        }
    }

    /// From what is in its place, or from where a link there leads: a refusal
    /// says nothing of the folder it goes in.
    fn place(e: Error) -> Self {
        match e {
            Error::Denied(_) => Self::Refused {
                why: e,
                by_folder: false,
            },
            e => Self::Job(e),
        }
    }
}

impl JobView {
    /// Counts one thing that is not copied, and why.
    fn leave_out(&mut self, why: Error) {
        self.uncopied += 1;
        if self.uncopied_why.len() < UNCOPIED_SHOWN {
            self.uncopied_why.push(why);
        }
    }

    fn note(&mut self, note: Note) {
        let kind = std::mem::discriminant(&note);
        let same = (self.notes.iter()).filter(|n| std::mem::discriminant(*n) == kind);
        let shown = match note {
            Note::NotKept(_) => 1,
            Note::StillPrivate(_) | Note::SetAside(_) => UNCOPIED_SHOWN,
        };
        if same.count() < shown {
            self.notes.push(note);
        }
    }
}

/// One run of a job: what its items share.
struct JobRun<'a> {
    inner: &'a Arc<Inner>,
    id: u64,
    remote: &'a Arc<Remote>,
    req: &'a Request,
    progress: &'a AtomicU64,
    pace: &'a Mutex<Pace>,
    browsed: Browsed<'a>,
    directories: &'a Arc<Directories>,
}

impl JobRun<'_> {
    /// Whether several things were chosen: what is wrong with one of them is
    /// not wrong with the job.
    fn many(&self) -> bool {
        self.req.sources.len() > 1
    }

    /// Whether what is wrong with `item` is not wrong with the job: it is
    /// something of a folder, or one of several things chosen.
    fn one_of_many(&self, item: &Item) -> bool {
        !item.rel.is_empty() || self.many()
    }

    /// Whether `item` goes right in the copy of the only folder chosen. If that
    /// one takes nothing new, there is no need to try with all it holds.
    fn in_the_only_one(&self, item: &Item) -> bool {
        !self.many() && parent_rel(&item.rel) == Some("")
    }

    /// `item` was copied and could not take its place: its `size` bytes do not
    /// count, if the rest goes on without it.
    fn take_back(&self, item: &Item, size: u64) {
        if self.one_of_many(item) {
            self.progress.fetch_sub(size, Ordering::Relaxed);
        }
    }

    /// What was a file is a folder now, or the other way round: `path`, that
    /// was to be copied.
    fn another_kind(&self, path: &str) -> Fault {
        let changed = Error::Changed(path.to_owned());
        if self.many() {
            Fault::Item(changed)
        } else {
            Fault::Job(changed)
        }
    }

    /// What to do if there is something in the place of `item`.
    fn choice(&self, item: &Item) -> OnConflict {
        self.req.sources[item.top].on_conflict
    }

    async fn directory(
        &self,
        i: usize,
        local: &Arc<LocalRoot>,
        source: Entry,
        dest: DirectoryDest,
        fresh: bool,
    ) -> Result<Done> {
        let mut result = {
            let mut work = lock(&self.directories.work);
            if let Some(existing) = work.get(&i)
                && !existing.borrow().as_ref().is_some_and(Result::is_err)
            {
                existing.clone()
            } else {
                let (tx, rx) = tokio::sync::watch::channel(None);
                work.insert(i, rx.clone());
                let directories = Arc::clone(self.directories);
                let remote = Arc::clone(self.remote);
                let local = Arc::clone(local);
                // Deliberately independent of the cancellable copy task: an
                // acknowledged mkdir must not lose its ownership record.
                tokio::spawn(async move {
                    let result = directories
                        .prepare(i, source, dest, fresh, &remote, &local)
                        .await;
                    let _ = tx.send(Some(result));
                });
                rx
            }
        };
        loop {
            let ready = result.borrow().clone();
            if let Some(ready) = ready {
                return ready.map(|Folder { made, note }| Done::Dir { made, note });
            }
            result
                .changed()
                .await
                .map_err(|_| Error::Other("directory creation stopped".into()))?;
        }
    }

    /// Copies item `i`; `local` is what the job holds of this machine for it,
    /// and `fresh` says that it goes in a folder this run made and has no
    /// twin.
    async fn copy(
        &self,
        i: usize,
        item: &Item,
        local: &Arc<LocalRoot>,
        fresh: bool,
    ) -> Result<Done> {
        loop {
            let own = self.one_of_many(item);
            match self.copy_once(i, item, local, fresh).await {
                Ok(done) => return Ok(done),
                Err(Fault::Item(e)) if own => return Ok(Done::LeftOut(e)),
                // The rest of what was chosen does not wait for what cannot
                // take the place of something.
                Err(Fault::Job(e @ Error::Exists(_))) if self.many() => {
                    return Ok(Done::LeftOut(e));
                }
                // One it had begun to write over is half written, and only a job
                // that has not ended says it.
                Err(Fault::Refused { why, by_folder })
                    if own && !(by_folder && self.in_the_only_one(item)) && !self.begun(i) =>
                {
                    return Ok(Done::Refused(why));
                }
                Err(Fault::Item(e) | Fault::Job(e) | Fault::Refused { why: e, .. }) => {
                    return Err(e);
                }
                // What it asked of what is there may be true no more.
                Err(Fault::Busy(places)) => {
                    with_job(self.inner, self.id, |j| j.writing.remove(&i));
                    while busy(self.inner, &lock(&self.inner.jobs), self.id, &places) {
                        tokio::time::sleep(BUSY_WAIT).await;
                    }
                }
            }
        }
    }

    async fn copy_once(
        &self,
        i: usize,
        item: &Item,
        local: &Arc<LocalRoot>,
        fresh: bool,
    ) -> std::result::Result<Done, Fault> {
        let (top, rel) = (&self.req.sources[item.top].path, item.rel.as_str());
        match self.req.direction {
            Direction::Upload => {
                let name = self.dest_name(i, item, local).await?;
                let src = local_join(Path::new(""), rel)?;
                let dest = join(&self.req.dest_dir, &rel_join(&name, rel));
                self.upload(i, item, local, &src, &dest, fresh).await
            }
            Direction::Download => {
                let src = rel_join(top, rel);
                let to_dest = |e| Fault::dest(e, &src);
                let name = self.dest_name(i, item, local).await.map_err(to_dest)?;
                let dest = local_join(Path::new(""), &rel_join(&name, rel)).map_err(to_dest)?;
                self.download(i, item, local, &src, &dest).await
            }
        }
    }

    /// Counts what became of item `i`, which was on its way.
    fn settle<'a>(&self, i: usize, items: &'a [Item], done: Done, flow: &mut Flow<'a>) {
        flow.weight -= weight(&items[i]);
        match done {
            Done::Refused(why) if !flow.copied => {
                if items[i].dir {
                    let dir = (items[i].top, items[i].rel.as_str());
                    flow.dirs.insert(dir, Some(false));
                    flow.out.extend(inside(items, i));
                }
                with_job(self.inner, self.id, |j| j.writing.remove(&i));
                flow.refused.push((i, why));
                return;
            }
            Done::Copied { .. } => flow.copied = true,
            _ => {}
        }
        self.count(i, items, done, flow);
        if flow.copied {
            for (i, why) in std::mem::take(&mut flow.refused) {
                self.count(i, items, Done::Refused(why), flow);
            }
        }
    }

    /// Counts item `i` as finished: in the job's bytes, its files and where
    /// to go on from. A folder left out takes with it all it holds, none of
    /// it started yet; and so does a source that is gone, all it had left.
    fn count<'a>(&self, i: usize, items: &'a [Item], done: Done, flow: &mut Flow<'a>) {
        let item = &items[i];
        let there = match &done {
            Done::Copied { there, .. } => Some(there.clone()),
            _ => None,
        };
        if let Some(there) = &there {
            outdo(self.inner, self.id, i, there);
        }
        // What has other bytes than those listed, and how many.
        let mut sizes = Vec::new();
        let mut below: Vec<usize> = Vec::new();
        match done {
            Done::Dir { made, .. } => {
                flow.dirs.insert((item.top, item.rel.as_str()), Some(made));
            }
            Done::LeftOut(_) | Done::Refused(_) if item.dir => {
                flow.dirs.insert((item.top, item.rel.as_str()), Some(false));
                below.extend(inside(items, i));
            }
            Done::Gone(_) => {
                with_job(self.inner, self.id, |j| {
                    below.extend(rest_of(items, i).filter(|&k| !j.finished(k)));
                });
            }
            Done::LeftOut(_) | Done::Refused(_) => {}
            // It was there already.
            Done::Skipped => {
                self.progress.fetch_add(item.size, Ordering::Relaxed);
            }
            Done::Copied { size, .. } => sizes.push((i, size)),
        }
        if matches!(done, Done::LeftOut(_) | Done::Refused(_) | Done::Gone(_)) {
            flow.out.extend(&below);
            sizes.extend(below.iter().chain([&i]).map(|&k| (k, 0)));
        }
        let whole = with_job(self.inner, self.id, |j| {
            let part = j.parts.remove(&i);
            j.writing.remove(&i);
            mark_finished(&mut j.next, &mut j.ahead, i);
            for k in below {
                mark_finished(&mut j.next, &mut j.ahead, k);
            }
            for (k, size) in sizes {
                if size != items[k].size {
                    j.view.total = j.view.total - items[k].size + size;
                    j.sizes.insert(k, size);
                }
            }
            match done {
                Done::Copied {
                    modified, notes, ..
                } => {
                    j.put.insert(i, modified);
                    j.over.remove(&i);
                    j.view.files_done += 1;
                    notes.into_iter().for_each(|n| j.view.note(n));
                }
                Done::Skipped => {
                    // What another job put there is whole.
                    j.over.remove(&i);
                    j.view.skipped += 1;
                }
                Done::Dir { note, .. } => note.into_iter().for_each(|n| j.view.note(n)),
                Done::LeftOut(why) | Done::Refused(why) | Done::Gone(why) => {
                    j.view.leave_out(why);
                }
            }
            if let (Some(_), Some(part)) = (&there, &part) {
                j.inherited.retain(|(_, inherited)| !inherited.is(part));
            }
            // What an earlier run of the job wrote of it, if it did: nothing
            // will go on from there.
            let left = part.filter(|_| there.is_none());
            let left = left.map(|part| (j.source_of(i).to_owned(), part));
            let local = j.local.as_ref().map(|(_, local)| Arc::clone(local));
            (left, local, Arc::clone(&j.link))
        });
        let Some((left, local, link)) = whole else {
            return;
        };
        if let Some(Part::Remote { path, .. }) = &there {
            whole_at(self.inner, &link, path);
        }
        let left = doom(self.inner, &mut lock(&self.inner.jobs), self.id, left);
        delete_all(self.inner, left, local);
    }

    /// Notes the `.part` item `i` is about to write, for a cancel to
    /// delete. Returns the one an earlier run of the job wrote, if it is the
    /// same; one of what the source was then is deleted. Fails if another job
    /// is writing it, or `dest`, the file it will be; and if this one stopped
    /// meanwhile: no part is made that a cancel did not see. `outdone` is
    /// whether [`outdone_by`](Self::outdone_by) said something before looking
    /// at what is there.
    async fn hold(
        &self,
        i: usize,
        part: Part,
        dest: Part,
        outdone: bool,
        local: &LocalRoot,
    ) -> std::result::Result<Option<Part>, Fault> {
        let places = vec![part.clone(), dest];
        let (source, before) = self.write(i, places, outdone, |j| {
            (j.source_of(i).to_owned(), j.parts.insert(i, part.clone()))
        })?;
        match before {
            Some(old) if !old.is(&part) => {
                let old = [(source, old)];
                let old = doom(self.inner, &mut lock(&self.inner.jobs), self.id, old);
                for old in old {
                    old.delete(Some(local)).await;
                }
                Ok(None)
            }
            before => Ok(before),
        }
    }

    /// Notes, with `note`, that item `i` is about to write `places`, the last
    /// of them being where it ends, if no other job is and this one goes on.
    fn write<T>(
        &self,
        i: usize,
        places: Vec<Part>,
        outdone: bool,
        note: impl FnOnce(&mut Job) -> T,
    ) -> std::result::Result<T, Fault> {
        let mut jobs = lock(&self.inner.jobs);
        if busy(self.inner, &jobs, self.id, &places) {
            return Err(Fault::Busy(places));
        }
        let job = (jobs.iter_mut())
            .find(|j| j.view.id == self.id && j.view.state == JobState::Running)
            .ok_or_else(stopped)?;
        let top = job.items.as_ref().map_or(0, |items| items[i].top);
        // Since it was looked at.
        if !outdone && (places.last()).is_some_and(|dest| !job.outdone_by(top, dest).is_empty()) {
            return Err(Fault::Busy(places));
        }
        job.writing.insert(i, places);
        Ok(note(job))
    }

    /// What other jobs have put at `dest`, or at what may be another name of
    /// it, having been asked for after `item`. To ask before looking at what is
    /// there: if that is one of them, it stays.
    fn outdone_by(&self, item: &Item, dest: &Part) -> Vec<PathBuf> {
        with_job(self.inner, self.id, |j| j.outdone_by(item.top, dest)).unwrap_or_default()
    }

    /// Whether `there`, found at `dest` on the server, is one of `others`,
    /// which other jobs put there.
    async fn is_one_of(&self, there: &Entry, dest: &str, others: &[PathBuf]) -> Result<bool> {
        for other in others {
            if other == Path::new(dest) {
                return Ok(true);
            }
            let other = self.remote.lstat(&other.to_string_lossy()).await?;
            if other.is_some_and(|other| alike(&other, there)) {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// Whether `there`, found at `dest`, is what another job of the queue put
    /// there, as it left it, having been asked for before `item`: the same
    /// file, as it was then. It was not there yet when nobody was asked about
    /// it. Another file that only has its name is not to take its place.
    fn put_before(&self, item: &Item, dest: &Part, there: &Entry) -> bool {
        let jobs = lock(&self.inner.jobs);
        let Some(ours) = jobs.iter().find(|j| j.view.id == self.id) else {
            return false;
        };
        let (place, origin) = (dest.whole(ours.side()), ours.origin_of(item));
        let asked = ours.asked[item.top];
        jobs.iter().any(|other| {
            other.view.id != self.id
                && other.request.direction == self.req.direction
                && Arc::ptr_eq(&other.link, &ours.link)
                && other.put_there(there, &place, &origin, asked)
        })
    }

    /// Whether `item` is a file with a name that was free when it was chosen,
    /// to keep what there was: what has come to have it since stays too.
    fn keeps_both(&self, item: &Item) -> bool {
        self.choice(item) == OnConflict::KeepBoth && item.rel.is_empty() && !item.dir
    }

    /// What became of item `i` if `there`, which is in its place, `dest`, is
    /// what an earlier run of the job put there, and the connection
    /// was cut before it was told so.
    fn landed(&self, i: usize, there: &Entry, source: &Entry, dest: &Part) -> Option<Done> {
        let begun = with_job(self.inner, self.id, |j| j.parts.contains_key(&i));
        if begun != Some(true) || !is_copy_of(there, source) {
            return None;
        }
        self.progress.fetch_add(source.size, Ordering::Relaxed);
        Some(Done::Copied {
            size: source.size,
            modified: source.modified,
            there: dest.clone(),
            notes: Vec::new(),
        })
    }

    /// What became of the folder `item`, now at `dest`. One that was there and
    /// nobody was asked about is left out, with all that would go into it.
    /// Below the first, what is there is looked at file by file.
    fn merged(&self, item: &Item, folder: Done, dest: String) -> std::result::Result<Done, Fault> {
        let found = matches!(folder, Done::Dir { made: false, .. });
        if found && item.rel.is_empty() && self.choice(item) == OnConflict::Unasked {
            return Err(Fault::Item(Error::Exists(dest)));
        }
        Ok(folder)
    }

    /// The name the source of `item` takes at the destination. One that keeps
    /// both gets it here, when its turn comes.
    async fn dest_name(&self, i: usize, item: &Item, local: &LocalRoot) -> Result<String> {
        let chosen = with_job(self.inner, self.id, |j| j.dest_names[item.top].clone());
        if let Some(name) = chosen.ok_or_else(stopped)? {
            return Ok(name);
        }
        let own = self.req.name(item.top);
        let free = !dest_exists(self.remote, self.req, &own, Some(local)).await?;
        if free && reserve(self.inner, self.id, i, item.top, &own)? {
            return Ok(own);
        }
        self.free_name(i, item, local).await
    }

    /// `name (1).ext`, `name (2).ext`… whichever is free for the source of
    /// `item`, and is kept for it.
    async fn free_name(&self, i: usize, item: &Item, local: &LocalRoot) -> Result<String> {
        let own = self.req.name(item.top);
        for n in 1.. {
            let candidate = numbered(&own, item.dir, n);
            if !dest_exists(self.remote, self.req, &candidate, Some(local)).await?
                && reserve(self.inner, self.id, i, item.top, &candidate)?
            {
                return Ok(candidate);
            }
        }
        unreachable!("some name is free")
    }

    /// Another name for a whole copy that [keeps both](Self::keeps_both), if
    /// its own is not free any more.
    async fn name_now(&self, i: usize, item: &Item, local: &LocalRoot) -> Result<Option<String>> {
        if !self.keeps_both(item) {
            return Ok(None);
        }
        let own = self.dest_name(i, item, local).await?;
        let mut name = own.clone();
        // Each is looked at once it is kept: from then on no other job puts
        // anything there.
        while dest_exists(self.remote, self.req, &name, Some(local)).await? {
            name = self.free_name(i, item, local).await?;
        }
        Ok((name != own).then_some(name))
    }

    /// Whether an earlier run began to write item `i` over what was there.
    fn begun(&self, i: usize) -> bool {
        with_job(self.inner, self.id, |j| j.over.contains_key(&i)) == Some(true)
    }

    /// Notes that item `i` is about to be written over `dest` where it is;
    /// whether an earlier run had begun to. Fails as [`hold`](Self::hold).
    fn hold_over(&self, i: usize, dest: &str) -> std::result::Result<bool, Fault> {
        // It holds it already, for the part it was going to be.
        let place = vec![Part::there(dest)];
        self.write(i, place, true, |j| {
            j.over.insert(i, dest.to_owned()).is_some()
        })
    }
}

/// The server's file at `path` is whole: a job that had stopped half way
/// through writing it has nothing to warn of any more. The link says which
/// server: two hosts may have the same label.
fn whole_at(inner: &Inner, link: &Arc<Link>, path: &str) {
    for j in lock(&inner.jobs).iter_mut() {
        if j.view.state != JobState::Running && Arc::ptr_eq(&j.link, link) {
            j.over.retain(|_, over| over != path);
        }
    }
}

/// What comes after item `i` of the same source: they go together.
fn rest_of(items: &[Item], i: usize) -> impl Iterator<Item = usize> {
    (i + 1..items.len()).take_while(move |&k| items[k].top == items[i].top)
}

/// What the folder that is item `i` holds.
fn inside(items: &[Item], i: usize) -> impl Iterator<Item = usize> {
    let folder = items[i].rel.as_str();
    rest_of(items, i).filter(move |&k| {
        let rest = items[k].rel.strip_prefix(folder);
        folder.is_empty() || rest.is_some_and(|rest| rest.starts_with('/'))
    })
}

/// Marks item `i` finished: `next` goes past every finished item.
fn mark_finished(next: &mut usize, ahead: &mut BTreeSet<usize>, i: usize) {
    if i != *next {
        ahead.insert(i);
        return;
    }
    *next += 1;
    while ahead.remove(next) {
        *next += 1;
    }
}

/// Whether there is something called `name` where `req` copies to: `local` in
/// a download.
async fn dest_exists(
    remote: &Remote,
    req: &Request,
    name: &str,
    local: Option<&LocalRoot>,
) -> Result<bool> {
    match req.direction {
        Direction::Upload => Ok(remote.lstat(&join(&req.dest_dir, name)).await?.is_some()),
        Direction::Download => {
            let local = local.ok_or_else(stopped)?;
            local.exists(&local_join(Path::new(""), name)?)
        }
    }
}

/// Keeps `name` at its destination for item `i` of job `id`, its source `top`,
/// unless it is where another not finished is copying something else to, or
/// another source of its own: until that one is whole, nothing there says so.
/// A copy of the same thing shares it, to go on from its part. Nor if another
/// is writing it now, be it with the folder it is in; and if this one is
/// writing already, for the name it had, nobody else will write this one.
fn reserve(inner: &Inner, id: u64, i: usize, top: usize, name: &str) -> Result<bool> {
    let mut jobs = lock(&inner.jobs);
    let Some(at) = jobs.iter().position(|j| j.view.id == id) else {
        return Ok(true);
    };
    let request = &jobs[at].request;
    let place = match request.direction {
        Direction::Upload => Part::there(&join(&request.dest_dir, name)),
        Direction::Download => Part::Local(local_join(Path::new(""), name)?),
    };
    let places = [place];
    if busy(inner, &jobs, id, &places) {
        return Ok(false);
    }
    let job = &jobs[at];
    let (ours, up) = (&job.request, job.request.direction == Direction::Upload);
    let source = &ours.sources[top].path;
    let taken = jobs.iter().any(|other| {
        let same_server = Arc::ptr_eq(&other.link, &job.link);
        let theirs = &other.request;
        // What is downloaded goes to this machine, whichever server it is in.
        let same_folder = theirs.direction == ours.direction
            && theirs.dest_dir == ours.dest_dir
            && (same_server || !up);
        let has_it = |(s, taken): (&Source, &Option<String>)| {
            let same_source = s.path == *source && (same_server || up);
            !same_source && taken.as_deref().is_some_and(|taken| same_name(taken, name))
        };
        !other.view.state.finished()
            && same_folder
            && theirs.sources.iter().zip(&other.dest_names).any(has_it)
    });
    if !taken {
        jobs[at].dest_names[top] = Some(name.to_owned());
        if let Some(writing) = jobs[at].writing.get_mut(&i) {
            writing.extend(places);
        }
    }
    Ok(!taken)
}

/// Whether two names are one where case tells none apart.
fn same_name(a: &str, b: &str) -> bool {
    fn lower(name: &str) -> impl Iterator<Item = char> {
        name.chars().flat_map(char::to_lowercase)
    }
    lower(a).eq(lower(b))
}

/// Whether two paths are one where case tells none apart. From their ends,
/// where they differ if they do.
fn same_path(a: &Path, b: &Path) -> bool {
    let (mut a, mut b) = (a.components().rev(), b.components().rev());
    loop {
        match (a.next(), b.next()) {
            (None, None) => return true,
            (Some(a), Some(b))
                if a == b
                    || same_name(
                        &a.as_os_str().to_string_lossy(),
                        &b.as_os_str().to_string_lossy(),
                    ) => {}
            _ => return false,
        }
    }
}

/// `path` in lower case, to find it by where case tells none apart. On Windows
/// `/` separates as `\` does: each path is written again one way.
fn folded(path: &Path) -> String {
    let path: PathBuf = path.components().collect();
    path.to_string_lossy().to_lowercase()
}

/// Whether two names of the same place seem to lead to one file.
fn alike(a: &Entry, b: &Entry) -> bool {
    (a.kind, a.size, a.modified, a.mode) == (b.kind, b.size, b.modified, b.mode)
}

/// Whether `existing` stays, by the conflict choice.
fn keep_existing(on_conflict: OnConflict, existing: &Entry, item: &Item) -> bool {
    match on_conflict {
        OnConflict::Skip | OnConflict::Unasked => true,
        OnConflict::Newer if existing.kind == Kind::Link => true,
        OnConflict::Newer => match (item.modified, existing.modified) {
            (Some(ours), Some(theirs)) => ours <= theirs,
            _ => true,
        },
        OnConflict::Replace | OnConflict::KeepBoth => false,
    }
}

/// Whether what is there is the whole copy of `source`: its date is the last
/// thing a part gets before its name.
fn is_copy_of(existing: &Entry, source: &Entry) -> bool {
    existing.kind == Kind::File
        && existing.size == source.size
        && existing.modified.is_some()
        && existing.modified == source.modified
}

fn download_existing(
    local: &LocalRoot,
    dest: &Path,
    on_conflict: OnConflict,
    directory: bool,
) -> Result<Option<Entry>> {
    if directory {
        return local.stat(dest);
    }
    let existing = local.lstat(dest)?;
    if on_conflict == OnConflict::Newer && existing.as_ref().is_some_and(|e| e.kind == Kind::Link) {
        // Compare a contained target as before (a dangling link is absent).
        // A target we cannot inspect safely stays a Link, which Newer skips.
        if let Ok(target) = local.stat(dest) {
            return Ok(target);
        }
    }
    Ok(existing)
}

impl JobRun<'_> {
    /// Copies one item up.
    async fn upload(
        &self,
        i: usize,
        item: &Item,
        local: &Arc<LocalRoot>,
        src: &Path,
        dest: &str,
        fresh: bool,
    ) -> std::result::Result<Done, Fault> {
        let remote = self.remote;
        let name = local.display(src).display().to_string();
        let to_dest = |e| Fault::dest(e, &name);
        if item.dir {
            let source = if src.as_os_str().is_empty() {
                local.top()?
            } else {
                (local.stat(src))
                    .and_then(|e| e.ok_or_else(|| Error::NotFound(name.clone())))
                    .map_err(Fault::source)?
            };
            if !source.is_dir() {
                return Err(self.another_kind(&name));
            }
            let made = self
                .directory(
                    i,
                    local,
                    source,
                    DirectoryDest::Remote(dest.to_owned()),
                    fresh,
                )
                .await;
            let made = match made {
                // Made, and it cannot be got ready: left so, nobody would.
                Err(e) if self.directories.has_made(i) => return Err(Fault::Job(e)),
                // It is there, a link that leads where nobody lets it look.
                Err(e @ Error::Denied(_)) if matches!(remote.lstat(dest).await, Ok(Some(_))) => {
                    return Err(Fault::place(e));
                }
                made => made.map_err(to_dest)?,
            };
            return self.merged(item, made, dest.to_owned());
        }
        // What is there stays, if it was asked for later. Seen first of all:
        // what this one copied may be there no more.
        let mut others = self.outdone_by(item, &Part::there(dest));
        if !others.is_empty() && !self.keeps_both(item) {
            let there = remote.lstat(dest).await.map_err(to_dest)?;
            if let Some(there) = there
                && self.is_one_of(&there, dest, &others).await?
            {
                return Ok(Done::Skipped);
            }
        }
        let fresh = fresh && others.is_empty();
        // The validated source handle is acquired before any remote write or
        // truncation, including the ownership-preserving fallback.
        let (file, source) = local.open_source(src).map_err(Fault::source)?;
        let mut file = tokio::fs::File::from_std(file);
        let part_of = |dest: &str, s: &Entry| part_path(dest, &name, s.size, s.modified);
        let asked = dest;
        let mut dest = dest.to_owned();
        let (mut existing, mut had) = (None, None);
        if !fresh {
            // What has the name, and the part an earlier copy left: asked
            // together.
            let part = part_of(&dest, &source);
            let (there, part_there) = tokio::join!(remote.lstat(&dest), remote.lstat(&part));
            let there = there.map_err(to_dest)?;
            // What nobody was asked about is left out, unless it is only the
            // copy asked for before this one; what keeps both takes another
            // name.
            let mut choice = self.choice(item);
            if let Some(there) = &there
                && (self.keeps_both(item) || choice == OnConflict::Unasked)
            {
                let place = Part::there(&dest);
                if let Some(done) = self.landed(i, there, &source, &place) {
                    return Ok(done);
                }
                if !self.keeps_both(item) {
                    if !self.put_before(item, &place, there) {
                        return Err(Fault::Item(Error::Exists(dest)));
                    }
                    choice = OnConflict::Replace;
                }
            }
            let there = there.filter(|_| !self.keeps_both(item));
            let link = there.as_ref().is_some_and(|e| e.kind == Kind::Link);
            existing = if link {
                remote.stat(&dest).await.map_err(Fault::place)?
            } else {
                there
            };
            // The half an earlier run of this job wrote over it is not a
            // newer file to keep.
            if let Some(e) = &existing
                && !self.begun(i)
                && keep_existing(choice, e, item)
            {
                return Ok(Done::Skipped);
            }
            // A file does not take a folder's place.
            if existing.as_ref().is_some_and(Entry::is_dir) {
                return Err(Error::Exists(dest).into());
            }
            had = part_there.map_err(to_dest)?;
            // A link stays a link: what is replaced is the file it leads to.
            if link && let Some(existing) = &existing {
                dest = remote.realpath(&dest).await.map_err(Fault::place)?;
                others = self.outdone_by(item, &Part::there(&dest));
                if self.is_one_of(existing, &dest, &others).await? {
                    return Ok(Done::Skipped);
                }
                let part = remote.lstat(&part_of(&dest, &source)).await;
                had = part.map_err(Fault::place)?;
            }
        }
        let size = source.size;
        let had = had.map(|e| e.size).filter(|&s| s <= size);
        let part = part_of(&dest, &source);
        let confirmed = Arc::new(AtomicU64::new(0));
        let ours = Part::Remote {
            path: part.clone(),
            confirmed: Arc::clone(&confirmed),
            on: Arc::downgrade(&remote.raw),
        };
        let place = Part::there(&dest);
        let outdone = !others.is_empty();
        let before = self.hold(i, ours, place, outdone, local).await?;
        let mut offset = had.map_or(0, |had| match &before {
            // Unless the server lost it since.
            Some(Part::Remote { confirmed, .. }) => confirmed.load(Ordering::Relaxed).min(had),
            _ => had.saturating_sub(RESUME_OVERLAP),
        });
        // A replaced file keeps its permissions; a new one gets ours.
        let mode = existing
            .as_ref()
            .and_then(|e| e.mode)
            .or(source.mode)
            .map(|m| m & 0o7777);
        let mut handle = remote.open_write(&part, had.is_none(), mode).await;
        // Between being seen and being opened somebody may have deleted it, or
        // begun it again: going on where it ended would leave a hole, with
        // every write acknowledged. And that of a file that nobody writes
        // cannot be written either, once closed: it begins again.
        let again = had.is_some()
            && match handle {
                Err(Error::NotFound(_)) => true,
                Err(Error::Denied(_)) => match remote.remove_file(&part).await {
                    Err(Error::Lost) => return Err(Error::Lost.into()),
                    removed => removed.is_ok(),
                },
                _ => false,
            };
        if again {
            offset = 0;
            handle = remote.open_write(&part, true, mode).await;
        }
        let handle = handle.map_err(|e| match e.of(&dest) {
            e @ Error::Denied(_) if had.is_none() || again => {
                // It made none.
                with_job(self.inner, self.id, |j| j.parts.remove(&i));
                // A link leads to another folder.
                if dest == asked {
                    to_dest(e)
                } else {
                    Fault::place(e)
                }
            }
            e @ Error::Denied(_) => Fault::place(e),
            e => to_dest(e),
        })?;
        if offset > 0 {
            match remote.stat_handle(&part, &handle).await {
                Ok(now) if Some(now.size) >= had => {}
                Err(Error::Lost) => return Err(Error::Lost.into()),
                _ => offset = 0,
            }
        }
        confirmed.store(offset, Ordering::Relaxed);
        // Someone else's file, or another group's: put in its place, ours
        // would be ours. It is written over where it is, as `sftp` does.
        if existing.is_some() {
            let (theirs, ours) = tokio::join!(remote.owner_ids(&dest), remote.owner_ids(&part));
            if theirs? != ours? {
                handle.close(&part).await?;
                remote.remove_file(&part).await?;
                with_job(self.inner, self.id, |j| j.parts.remove(&i));
                return self
                    .upload_in_place(i, &mut file, &local.display(src), &dest, &source)
                    .await;
            }
        }
        self.progress.fetch_add(offset, Ordering::Relaxed);
        let copying = Copying {
            remote,
            handle: &handle,
            there: &dest,
            here: &local.display(src),
            progress: self.progress,
            pace: self.pace,
            browsed: self.browsed,
        };
        let sent = send(&copying, &mut file, offset..size, &confirmed).await;
        let size = close_written(&dest, handle, sent).await?;
        // Its size is not asked back: every byte from `offset` to `size` was
        // acknowledged, on a part that had at least `offset` bytes and at
        // most `size` (or was emptied). Its date stays the one it had here,
        // so "only if newer" means something next time.
        let kept = remote.keep_attrs(&part, mode, source.modified).await;
        let kept = kept.map_err(|e| e.of(&dest))?;
        if let Some(name) = self.name_now(i, item, local).await? {
            dest = join(&self.req.dest_dir, &name);
        }
        let there = Part::there(&dest);
        // In a folder that is only ours there is nothing to look out for.
        let mut over = fresh || self.choice(item) != OnConflict::Unasked;
        if !over {
            match remote.rename_new(&part, &dest).await {
                // Only what was there when this began, if it is still that.
                Err(e @ Error::Exists(_)) => match remote.lstat(&dest).await? {
                    Some(now) if self.put_before(item, &there, &now) => over = true,
                    _ => {
                        self.take_back(item, size);
                        return Err(Fault::Item(e));
                    }
                },
                renamed => renamed.map_err(|e| e.of(&dest))?,
            }
        }
        let aside = if over {
            remote.rename(&part, &dest, true).await
        } else {
            Ok(None)
        };
        // A server that takes files and gives them no name refuses them all:
        // that is the job's.
        let aside = aside.map_err(|e| e.of(&dest))?;
        let not_kept = (kept == Kept::NotAll).then(|| Note::NotKept(dest.clone()));
        Ok(Done::Copied {
            size,
            modified: source.modified,
            there,
            notes: not_kept
                .into_iter()
                .chain(aside.map(Note::SetAside))
                .collect(),
        })
    }

    /// Writes the already opened source over `dest`, keeping its owner, group and
    /// links. It starts again each time, as with `sftp`'s `put`; until it is
    /// whole, the job holds that `dest` is not.
    async fn upload_in_place(
        &self,
        i: usize,
        file: &mut tokio::fs::File,
        src: &Path,
        dest: &str,
        source: &Entry,
    ) -> std::result::Result<Done, Fault> {
        let remote = self.remote;
        let begun = self.hold_over(i, dest)?;
        let handle = match remote.open_write(dest, true, None).await {
            Ok(handle) => handle,
            Err(e) => {
                // An earlier run left it half written, and that has to be
                // said. Without an answer, it may be empty already.
                if begun || e == Error::Lost {
                    return Err(e.into());
                }
                // The server refused: it is as it was.
                with_job(self.inner, self.id, |j| j.over.remove(&i));
                return Err(match e {
                    Error::Denied(_) => Fault::place(e),
                    e if e.is_of_one() => Fault::Item(e),
                    e => Fault::Job(e),
                });
            }
        };
        let copying = Copying {
            remote,
            handle: &handle,
            there: dest,
            here: src,
            progress: self.progress,
            pace: self.pace,
            browsed: self.browsed,
        };
        let sent = send(&copying, file, 0..source.size, &AtomicU64::new(0)).await;
        let size = close_written(dest, handle, sent).await?;
        // Its date, where the server lets us set it on someone else's file.
        let _ = remote.set_attrs(dest, None, source.modified).await;
        Ok(Done::Copied {
            size,
            modified: source.modified,
            there: Part::there(dest),
            notes: Vec::new(),
        })
    }

    /// Copies one item down.
    async fn download(
        &self,
        i: usize,
        item: &Item,
        local: &Arc<LocalRoot>,
        src: &str,
        dest: &Path,
    ) -> std::result::Result<Done, Fault> {
        let (remote, mut on_conflict) = (self.remote, self.choice(item));
        let to_dest = |e| Fault::dest(e, src);
        let source = async || {
            (remote.stat(src).await)
                .and_then(|e| e.ok_or_else(|| Error::NotFound(src.to_owned())))
                .map_err(Fault::source)
        };
        // It is there, and does not let itself be looked into.
        let to_there = |e: Error| match e {
            Error::Denied(_) if matches!(local.lstat(dest), Ok(Some(_))) => Fault::place(e),
            e => to_dest(e),
        };
        let place = Part::Local(dest.to_owned());
        let others = self.outdone_by(item, &place);
        let existing = download_existing(local, dest, on_conflict, item.dir).map_err(to_there)?;
        if item.dir {
            let source = source().await?;
            if !source.is_dir() {
                return Err(self.another_kind(src));
            }
            let made = self
                .directory(
                    i,
                    local,
                    source,
                    DirectoryDest::Local(dest.to_owned()),
                    false,
                )
                .await
                .map_err(to_there)?;
            return self.merged(item, made, local.display(dest).display().to_string());
        }
        let existing = existing.filter(|_| !self.keeps_both(item));
        // It was asked for later.
        if let Some(there) = &existing {
            let whole = Path::new(&self.req.dest_dir).join(dest);
            let is_it = |other: &PathBuf| {
                let other = (*other != whole).then(|| crate::local::stat(other));
                other.is_none_or(|e| e.is_ok_and(|e| e.is_some_and(|e| alike(&e, there))))
            };
            if others.iter().any(is_it) {
                return Ok(Done::Skipped);
            }
        }
        let shown = |dest: &Path| local.display(dest).display().to_string();
        if let Some(there) = &existing
            && on_conflict == OnConflict::Unasked
        {
            if !self.put_before(item, &place, there) {
                let done = self.landed(i, there, &source().await?, &place);
                return done.ok_or_else(|| Fault::Item(Error::Exists(shown(dest))));
            }
            // It is only the copy asked for before this one.
            on_conflict = OnConflict::Replace;
        }
        if let Some(e) = &existing
            && (on_conflict == OnConflict::Skip
                || (on_conflict == OnConflict::Newer && e.kind == Kind::Link))
        {
            return Ok(Done::Skipped);
        }
        let metadata = |source: &Entry| Item {
            mode: source.mode,
            modified: source.modified,
            size: source.size,
            ..item.clone()
        };
        // Skipping an older source must not require permission to read it.
        if let Some(existing) = &existing
            && on_conflict == OnConflict::Newer
        {
            let source = source().await?;
            if keep_existing(on_conflict, existing, &metadata(&source)) {
                return Ok(Done::Skipped);
            }
        }
        // A file does not take a folder's place.
        if existing.as_ref().is_some_and(Entry::is_dir) {
            return Err(Error::Exists(shown(dest)).into());
        }
        let handle = remote.open_read(src).await.map_err(Fault::source)?;
        let source = (remote.stat_handle(src, &handle).await).map_err(Fault::source)?;
        // A nested link, or its target, may have changed since expansion.
        // Compare and create the copy using the effective file's metadata.
        let current = metadata(&source);
        match source.kind {
            Kind::File => {}
            Kind::Other => return Err(Fault::source(Error::Special(src.to_owned()))),
            Kind::Dir | Kind::Link => return Err(self.another_kind(src)),
        }
        if existing
            .as_ref()
            .is_some_and(|e| keep_existing(on_conflict, e, &current))
        {
            return Ok(Done::Skipped);
        }
        let size = source.size;
        let file = dest.file_name().unwrap_or_default().to_string_lossy();
        let part = dest.with_file_name(part_name(&file, src, size, source.modified));
        let display = local.display(dest);
        let copying = Copying {
            remote,
            handle: &handle,
            there: src,
            here: &display,
            progress: self.progress,
            pace: self.pace,
            browsed: self.browsed,
        };
        let outdone = !others.is_empty();
        (self.hold(i, Part::Local(part.clone()), place, outdone, local)).await?;
        let (file, size, mut kept) =
            (self.download_part(local, &copying, &part, current.mode, size)).await?;
        // What the disk does not take of them is no reason to have no copy.
        kept = kept.and(set_local_mode(&file, current.mode).unwrap_or(Kept::NotAll));
        if let Some(t) = source.modified.and_then(|t| u64::try_from(t).ok())
            && (file.set_modified(UNIX_EPOCH + Duration::from_secs(t))).is_err()
        {
            kept = Kept::NotAll;
        }
        drop(file);
        let another = self.name_now(i, item, local).await?;
        let another = another.map(|name| local_join(Path::new(""), &name));
        let another = another.transpose()?;
        let dest = another.as_deref().unwrap_or(dest);
        let there = Part::Local(dest.to_owned());
        if self.choice(item) == OnConflict::Unasked
            && let Some(now) = local.lstat(dest)?
            && !self.put_before(item, &there, &now)
        {
            self.take_back(item, size);
            return Err(Fault::Item(Error::Exists(shown(dest))));
        }
        if let Err(e) = local.install(&part, dest) {
            let e = e.of(&shown(dest));
            // On Windows, a program has open what is there. If not, it is the
            // folder that gives no names, and would refuse them all.
            let open = cfg!(windows)
                && matches!(e, Error::Denied(_))
                && matches!(local.lstat(dest), Ok(Some(_)));
            if !open {
                return Err(e.into());
            }
            self.take_back(item, size);
            return Err(Fault::place(e));
        }
        let not_kept = (kept == Kept::NotAll).then(|| Note::NotKept(shown(dest)));
        Ok(Done::Copied {
            size,
            modified: source.modified,
            there,
            notes: not_kept.into_iter().collect(),
        })
    }

    /// Writes what `c` copies into `part`, going on from what the part has,
    /// until it has `size` bytes; how many it has, as one that says it is
    /// empty is read to its end. Any other is what it was when it was
    /// opened: one that grows is not chased.
    async fn download_part(
        &self,
        local: &LocalRoot,
        c: &Copying<'_>,
        part: &Path,
        mode: Option<u32>,
        size: u64,
    ) -> std::result::Result<(std::fs::File, u64, Kept), Fault> {
        let local_err = |e: std::io::Error| Error::local(c.here, &e);
        // Made here, not on a thread of its own: once the job has stopped,
        // nothing it began makes a part after a cancel deleted it.
        let opened = local.open_part(part, mode);
        let to_dest = |e: Error| Fault::dest(e.of(&c.here.display().to_string()), c.there);
        let (file, had, kept) = opened.map_err(to_dest)?;
        let offset = if had <= size { had } else { 0 };
        let mut file = tokio::fs::File::from_std(file);
        file.set_len(offset).await.map_err(local_err)?;
        tokio::io::AsyncSeekExt::seek(&mut file, std::io::SeekFrom::Start(offset))
            .await
            .map_err(local_err)?;
        self.progress.fetch_add(offset, Ordering::Relaxed);
        let size = if size == 0 {
            pipe::download_to_end(c, &mut file).await?
        } else {
            pipe::download(c, &mut file, offset..size).await?;
            size
        };
        tokio::io::AsyncWriteExt::flush(&mut file)
            .await
            .map_err(local_err)?;
        file.sync_all().await.map_err(local_err)?;
        let file = file.into_std().await;
        if file.metadata().map_err(local_err)?.len() != size {
            return Err(Error::Changed(c.there.to_owned()).into());
        }
        Ok((file, size, kept))
    }
}

/// The local umask, narrowed to what the server's copy lets group and
/// others do (a `.part` resumed from before keeps what it was born with);
/// and a program stays runnable: execute goes wherever reading is, when
/// the server's copy had it. Whether the file shows it.
#[cfg(unix)]
fn set_local_mode(file: &std::fs::File, remote_mode: Option<u32>) -> std::io::Result<Kept> {
    use crate::modes::applied;
    use std::os::unix::fs::PermissionsExt;
    if let Some(remote) = remote_mode {
        let had = file.metadata()?.permissions().mode() & 0o777;
        let mut mode = had & (0o600 | (remote & 0o066));
        if remote & 0o100 != 0 {
            mode |= (mode & 0o444) >> 2;
        }
        if mode != had {
            file.set_permissions(std::fs::Permissions::from_mode(mode))?;
            if !applied(mode, Some(file.metadata()?.permissions().mode())) {
                return Ok(Kept::NotAll);
            }
        }
    }
    Ok(Kept::All)
}

#[cfg(not(unix))]
fn set_local_mode(_: &std::fs::File, _: Option<u32>) -> std::io::Result<Kept> {
    Ok(Kept::All)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fake::Fake;

    #[cfg(unix)]
    #[test]
    fn effective_mode_tightens_resumed_parts_without_widening_the_umask() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        let root = LocalRoot::destination(tmp.path()).unwrap();
        let (file, ..) = root.open_part(Path::new("part"), Some(0o600)).unwrap();
        let mode = || file.metadata().unwrap().permissions().mode() & 0o777;
        // A residual from the link-mode bug must lose execute and public bits.
        file.set_permissions(std::fs::Permissions::from_mode(0o755))
            .unwrap();
        set_local_mode(&file, Some(0o600)).unwrap();
        assert_eq!(mode(), 0o600);
        // Group/others blocked by the local mask are never added back.
        set_local_mode(&file, Some(0o777)).unwrap();
        assert_eq!(mode(), 0o700);
        set_local_mode(&file, Some(0o640)).unwrap();
        assert_eq!(mode(), 0o600);
    }

    #[cfg(unix)]
    #[test]
    fn newer_compares_contained_links_and_skips_uninspectable_targets() {
        use std::os::unix::fs::symlink;
        let dir = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        let inside = dir.path().join("inside");
        std::fs::write(&inside, b"older").unwrap();
        std::fs::File::options()
            .write(true)
            .open(&inside)
            .unwrap()
            .set_modified(UNIX_EPOCH + Duration::from_secs(1))
            .unwrap();
        std::fs::write(outside.path().join("outside"), b"keep").unwrap();
        symlink("inside", dir.path().join("contained")).unwrap();
        symlink("missing", dir.path().join("dangling")).unwrap();
        symlink(outside.path().join("outside"), dir.path().join("escaping")).unwrap();
        let root = LocalRoot::destination(dir.path()).unwrap();
        let item = Item {
            top: 0,
            rel: String::new(),
            dir: false,
            size: 3,
            modified: Some(2),
            mode: None,
        };
        let contained = download_existing(&root, Path::new("contained"), OnConflict::Newer, false)
            .unwrap()
            .unwrap();
        assert!(!keep_existing(OnConflict::Newer, &contained, &item));
        let escaping = download_existing(&root, Path::new("escaping"), OnConflict::Newer, false)
            .unwrap()
            .unwrap();
        assert!(keep_existing(OnConflict::Newer, &escaping, &item));
        assert!(
            download_existing(&root, Path::new("dangling"), OnConflict::Newer, false)
                .unwrap()
                .is_none()
        );
    }

    /// UI-127: what quitting asks about, counted without its names.
    #[tokio::test]
    async fn what_the_app_ending_would_lose_is_counted() {
        let t = Transfers::new(Handle::current());
        let link = Link::new("not connected yet");
        let ids: Vec<u64> = (0..6)
            .map(|n| {
                t.add(
                    Arc::clone(&link),
                    Request::one(
                        Direction::Upload,
                        format!("/not-there/{n}"),
                        "/tmp",
                        OnConflict::Replace,
                    ),
                )
            })
            .collect();
        for (id, state) in ids.iter().zip([
            JobState::Queued,
            JobState::Running,
            JobState::Paused,
            JobState::Failed,
            JobState::Done,
            JobState::Cancelled,
        ]) {
            let mut jobs = lock(&t.inner.jobs);
            jobs.iter_mut()
                .find(|j| j.view.id == *id)
                .unwrap()
                .view
                .state = state;
        }
        assert_eq!(t.at_stake(), 3);
        lock(&t.inner.jobs)[3].over.insert(0, "/tmp/file".into());
        assert_eq!(t.at_stake(), 4);
    }

    /// `finished` copies that ended, each with `left_out` things that it did
    /// not copy, and one that goes on.
    fn long_queue(finished: u64, left_out: usize) -> Transfers {
        let t = Transfers::new(Handle::current());
        let link = Link::new("not connected");
        for id in 1..=finished + 1 {
            let path = format!("/not-there/{id}");
            let request = Request::one(Direction::Upload, path, "/tmp", OnConflict::Replace);
            let mut job = Job::new(id, Arc::clone(&link), request);
            if id <= finished {
                job.view.state = JobState::Done;
                job.view.uncopied_why = vec![Error::Denied("/a".into()); left_out];
            } else {
                job.view.state = JobState::Running;
            }
            lock(&t.inner.jobs).push(job);
        }
        t
    }

    /// DT-133: the interface looks four times a second, and pays for what a
    /// look copies: only what moved.
    #[tokio::test]
    async fn a_look_at_a_long_queue_copies_what_changed() {
        for (finished, left_out) in [(2999, 0), (20, UNCOPIED_SHOWN)] {
            let t = long_queue(finished, left_out);
            let (moving, all) = (finished + 1, finished as usize + 1);
            let first = t.changes_since(0);
            assert_eq!(first.jobs, t.jobs());
            assert_eq!(first.ids, Some((1..=moving).collect()));
            with_job(&t.inner, moving, |j| {
                j.progress.fetch_add(1000, Ordering::Relaxed);
            });
            let second = t.changes_since(first.revision);
            openward_measure::measured(
                "DT-133",
                &format!("transfers that a look copies, of {all} with one moving"),
                second.jobs.len(),
            );
            let told: Vec<_> = second.jobs.iter().map(|j| (j.id, j.done)).collect();
            assert_eq!((told, second.ids), (vec![(moving, 1000)], None));
            // It stops, which is news once: its speed cannot change any more.
            with_job(&t.inner, moving, |j| j.view.state = JobState::Paused);
            let third = t.changes_since(second.revision);
            assert_eq!(third.jobs.len(), 1);
            let nothing = Changes {
                revision: third.revision,
                jobs: Vec::new(),
                ids: None,
            };
            assert_eq!(t.changes_since(third.revision), nothing);
            // Whoever asks from the beginning gets it all.
            assert_eq!(t.changes_since(0).jobs, t.jobs());
        }
    }

    /// One that is taken off the list has nothing to say of itself: the rest
    /// of them do.
    #[tokio::test]
    async fn a_job_that_goes_is_told_by_those_that_stay() {
        let t = long_queue(3, 0);
        let first = t.changes_since(0);
        t.remove(2);
        let second = t.changes_since(first.revision);
        assert!(second.jobs.is_empty(), "{second:?}");
        assert_eq!(second.ids, Some(vec![1, 3, 4]));
        t.clear_finished();
        let third = t.changes_since(second.revision);
        assert_eq!(third.ids, Some(vec![4]));
        // Two who ask, each from where it was.
        assert_eq!(t.changes_since(first.revision).ids, Some(vec![4]));
        t.remove(4);
        let last = t.changes_since(third.revision);
        assert_eq!((last.jobs, last.ids), (Vec::new(), Some(Vec::new())));
    }

    /// What one job left half written is whole once another copied it there.
    #[tokio::test]
    async fn a_file_another_copy_finished_is_no_longer_half_written() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("file");
        std::fs::write(&source, b"file").unwrap();
        let fake = Fake::default();
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let request = |on_conflict| {
            Request::one(
                Direction::Upload,
                source.display().to_string(),
                "/there",
                on_conflict,
            )
        };
        // Two that stopped half way, one of them on another server.
        for link in [Arc::clone(&link), Link::new("fake")] {
            fake.state().refuse_open = true;
            let id = t.add(link, request(OnConflict::Replace));
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
            with_job(&t.inner, id, |j| {
                j.over.insert(0, "/there/file".into());
                j.over.insert(1, "/there/other".into());
            });
        }
        fake.state().refuse_open = false;
        let id = t.add(link, request(OnConflict::Newer));
        let done = t.wait(id).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        let left: Vec<_> = t.jobs().into_iter().map(|j| j.incomplete).collect();
        assert_eq!(left[0], ["/there/other"]);
        assert_eq!(left[1], ["/there/file", "/there/other"]);
        assert!(left[2].is_empty());
    }

    /// A link to `fake`.
    async fn linked(fake: &Fake) -> Arc<Link> {
        let link = Link::new("fake");
        link.set(Some(fake.remote(Duration::from_secs(5)).await));
        link
    }

    /// DT-105: a cut stops them, and they go on with nobody's help.
    #[tokio::test]
    async fn a_cut_copy_goes_on_when_its_link_is_back() {
        let dir = tempfile::tempdir().unwrap();
        let add = |t: &Transfers, link: &Arc<Link>, name: &str, interactive| {
            let source = dir.path().join(name);
            std::fs::write(&source, name).unwrap();
            let source = source.display().to_string();
            let unasked = OnConflict::Unasked;
            let mut request = Request::one(Direction::Upload, source, "/there", unasked);
            request.interactive = interactive;
            t.add(Arc::clone(link), request)
        };
        // One whose server says nothing to what is written.
        let mute = async || {
            let fake = Fake::default();
            fake.state().silent_from = Some(0);
            let link = Link::new("fake");
            link.set(Some(fake.remote(Duration::from_millis(300)).await));
            (fake, link)
        };
        let (_mute, link) = mute().await;
        let t = Transfers::new(Handle::current());
        let ids = [
            add(&t, &link, "queued", false),
            add(&t, &link, "paused", false),
            add(&t, &link, "awaited", true),
        ];
        t.pause(ids[1]);
        for id in [ids[0], ids[2]] {
            let failed = t.wait(id).await.unwrap();
            let lost = (JobState::Failed, Some(Error::Lost));
            assert_eq!((failed.state, failed.error), lost);
        }
        let views = || t.jobs().into_iter().map(|j| (j.state, j.waits));
        // Nobody makes the connection again; then somebody does.
        let failed = |waits| (JobState::Failed, waits);
        let paused = (JobState::Paused, None);
        assert!(views().eq([failed(Some(Wait::Browser)), paused, failed(None)]));
        assert_eq!(t.at_stake(), 1);
        let watch = link.watch();
        link.set(None);
        assert!(views().eq([failed(Some(Wait::Connection)), paused, failed(None)]));
        assert_eq!(t.at_stake(), 2);
        t.clear_failed();
        assert_eq!(t.jobs().len(), 2, "that goes on by itself");
        // It is not of another connection's.
        t.link_is_back(&Link::new("fake"));
        assert_eq!(t.jobs()[0].state, JobState::Failed);
        let fake = Fake::default();
        link.set(Some(fake.remote(Duration::from_secs(5)).await));
        t.link_is_back(&link);
        let done = t.wait(ids[0]).await.unwrap();
        assert_eq!((done.state, done.waits), (JobState::Done, None));
        assert_eq!(fake.state().files["/there/queued"], b"queued");
        assert_eq!(t.wait(ids[1]).await.unwrap().state, JobState::Paused);
        drop(watch);

        // The connection may be back before the copy knows it was gone.
        let (old, link) = mute().await;
        let id = add(&t, &link, "late", false);
        while old.state().writes == 0 {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        link.set(Some(fake.remote(Duration::from_secs(5)).await));
        t.link_is_back(&link);
        assert_eq!(t.wait(id).await.unwrap().state, JobState::Done);
        assert_eq!(fake.state().files["/there/late"], b"late");
    }

    /// A failed job waits to be resumed, or not, without holding anything
    /// open: there may be hundreds.
    #[tokio::test]
    async fn failed_jobs_hold_no_descriptors() {
        let dir = tempfile::tempdir().unwrap();
        let fake = Fake::default();
        fake.state().refuse_open = true;
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let mut ids = Vec::new();
        for n in 0..64 {
            let source = dir.path().join(format!("file-{n}"));
            std::fs::write(&source, b"file").unwrap();
            ids.push(t.add(
                Arc::clone(&link),
                Request::one(
                    Direction::Upload,
                    source.display().to_string(),
                    "/there",
                    OnConflict::Replace,
                ),
            ));
        }
        for &id in &ids {
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
        }
        assert!(lock(&t.inner.jobs).iter().all(|j| j.local.is_none()));
        fake.state().refuse_open = false;
        t.resume(ids[0]);
        let done = t.wait(ids[0]).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        assert_eq!(fake.state().files["/there/file-0"], b"file");
        // Taking them off the list leaves the one that is done.
        t.clear_failed();
        assert_eq!(t.jobs().len(), 1);
    }

    /// The folder a failed job goes on writing to is the one it was, not
    /// another that has its name now.
    #[cfg(unix)]
    #[tokio::test]
    async fn a_replaced_destination_is_not_written_after_a_failure() {
        let dir = tempfile::tempdir().unwrap();
        let (dest, other) = (dir.path().join("dest"), dir.path().join("other"));
        std::fs::create_dir(&dest).unwrap();
        std::fs::create_dir(&other).unwrap();
        let fake = Fake::default();
        (fake.state().files).insert("/file".into(), b"file".to_vec());
        fake.state().refuse_open = true;
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let id = t.add(
            link,
            Request::one(
                Direction::Download,
                "/file",
                dest.display().to_string(),
                OnConflict::Replace,
            ),
        );
        assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
        fake.state().refuse_open = false;
        std::fs::rename(&dest, dir.path().join("before")).unwrap();
        std::os::unix::fs::symlink(&other, &dest).unwrap();
        t.resume(id);
        let failed = t.wait(id).await.unwrap();
        let changed = Error::Changed(dest.display().to_string());
        assert_eq!(
            (failed.state, failed.error),
            (JobState::Failed, Some(changed))
        );
        assert_eq!(std::fs::read_dir(&other).unwrap().count(), 0);
        // Back in its place, it goes on, even if its disk gave it another
        // number meanwhile (a FAT one may): the part in it is the job's.
        std::fs::remove_file(&dest).unwrap();
        std::fs::rename(dir.path().join("before"), &dest).unwrap();
        std::fs::write(dest.join("file.part"), b"fi").unwrap();
        with_job(&t.inner, id, |j| {
            j.local_ids[0] = j.local_ids[0].map(LocalId::renumbered);
            j.parts.insert(0, Part::Local("file.part".into()));
        });
        t.resume(id);
        let done = t.wait(id).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        assert_eq!(std::fs::read(dest.join("file")).unwrap(), b"file");
    }

    /// A job of many folders does not say the same of each one for ever.
    #[tokio::test]
    async fn notes_have_an_end() {
        let t = Transfers::new(Handle::current());
        let id = t.add(
            Link::new("not connected"),
            Request::one(Direction::Upload, "tree", "/there", OnConflict::Replace),
        );
        with_job(&t.inner, id, |j| {
            for n in 0..UNCOPIED_SHOWN + 10 {
                j.view.note(Note::NotKept(format!("/{n}")));
                j.view.note(Note::StillPrivate(format!("/{n}")));
            }
            assert_eq!(j.view.notes.len(), 1 + UNCOPIED_SHOWN);
            assert_eq!(j.view.notes[0], Note::NotKept("/0".into()));
        });
    }

    /// Of a file left half written, the job is the only trace.
    #[tokio::test]
    async fn clearing_the_failed_keeps_what_names_a_half_written_file() {
        let t = Transfers::new(Handle::current());
        let link = Link::new("not connected");
        for name in ["one", "two"] {
            let id = t.add(
                Arc::clone(&link),
                Request::one(Direction::Upload, name, "/there", OnConflict::Replace),
            );
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
        }
        lock(&t.inner.jobs)[1].over.insert(0, "/there/two".into());
        t.clear_failed();
        let left: Vec<String> = t.jobs().into_iter().map(|j| j.name).collect();
        assert_eq!(left, ["two"]);
    }

    /// Until a copy is whole only its part is there: what has its name when
    /// it ends, another copy or not, stays.
    #[tokio::test]
    async fn copies_that_keep_both_replace_nothing() {
        for direction in [Direction::Upload, Direction::Download] {
            let up = direction == Direction::Upload;
            let dir = tempfile::tempdir().unwrap();
            let fake = Fake::default();
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            for folder in ["a", "b", "there"] {
                std::fs::create_dir(dir.path().join(folder)).unwrap();
            }
            let put = |on_server: bool, path: &str, data: &str| {
                if on_server {
                    (fake.state().files).insert(format!("/{path}"), data.into());
                } else {
                    std::fs::write(dir.path().join(path), data).unwrap();
                }
            };
            let copied = |path: &str| {
                if up {
                    fake.state().files.get(&format!("/{path}")).cloned()
                } else {
                    std::fs::read(dir.path().join(path)).ok()
                }
            };
            let path = |on_server: bool, path: &str| {
                if on_server {
                    format!("/{path}")
                } else {
                    dir.path().join(path).display().to_string()
                }
            };
            let add = |source: &str| {
                t.add(
                    Arc::clone(&link),
                    Request::one(
                        direction,
                        path(!up, source),
                        path(up, "there"),
                        OnConflict::KeepBoth,
                    ),
                )
            };
            put(!up, "a/x.txt", "a");
            put(!up, "b/x.txt", "b");
            // It stops once it has its name.
            fake.state().refuse_open = true;
            let first = add("a/x.txt");
            assert_eq!(t.wait(first).await.unwrap().state, JobState::Failed);
            fake.state().refuse_open = false;
            let second = t.wait(add("b/x.txt")).await.unwrap();
            assert_eq!(second.state, JobState::Done, "{:?}", second.error);
            assert_eq!(copied("there/x.txt"), None, "{direction:?}: it is taken");
            put(up, "there/x.txt", "theirs");
            t.resume(first);
            let first = t.wait(first).await.unwrap();
            assert_eq!(first.state, JobState::Done, "{:?}", first.error);
            for (name, data) in [("x", "theirs"), ("x (1)", "b"), ("x (2)", "a")] {
                let got = copied(&format!("there/{name}.txt"));
                assert_eq!(
                    got.as_deref(),
                    Some(data.as_bytes()),
                    "{direction:?}: {name}"
                );
            }
        }
    }

    /// A part that another job deletes just before this one opens it is begun
    /// again: gone on from, it would have a hole that nothing tells.
    #[tokio::test]
    async fn a_part_deleted_before_it_is_opened_leaves_no_hole() {
        for deleted in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let source = dir.path().join("file");
            let data: Vec<u8> = (0..100_000).map(|n| (n % 251) as u8 + 1).collect();
            std::fs::write(&source, &data).unwrap();
            let fake = Fake::default();
            fake.state().refuse_open = true;
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let id = t.add(
                link,
                upload(&[&source.display().to_string()], OnConflict::Replace),
            );
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
            // As if it had stopped with most of it there, and marked: only a
            // part that is gone on from keeps the mark.
            let part = with_job(&t.inner, id, |j| j.parts[&0].clone()).unwrap();
            let Part::Remote {
                path, confirmed, ..
            } = part
            else {
                panic!("a download's part");
            };
            confirmed.store(90_000, Ordering::Relaxed);
            let mut sent = data[..90_000].to_vec();
            sent[0] = 0;
            {
                let mut state = fake.state();
                state.refuse_open = false;
                state.files.insert(path.clone(), sent);
                state.deleted_on_open = deleted.then_some(path);
            }
            t.resume(id);
            let done = t.wait(id).await.unwrap();
            assert_eq!(done.state, JobState::Done, "{:?}", done.error);
            assert_eq!((done.done, done.total), (100_000, 100_000));
            let mut wanted = data;
            if !deleted {
                wanted[0] = 0;
            }
            let same = fake.state().files["/there/file"] == wanted;
            assert!(same, "deleted: {deleted}");
        }
    }

    /// The same file copied again goes on from the part of the copy that
    /// failed, or will when its turn comes: taking that one off the list does
    /// not leave it without it.
    #[tokio::test]
    async fn a_part_stays_while_another_job_has_it() {
        let dir = tempfile::tempdir().unwrap();
        let fake = Fake::default();
        let link = linked(&fake).await;
        let here = dir.path().join("file.part");
        for (direction, waiting) in [
            (Direction::Upload, false),
            (Direction::Upload, true),
            (Direction::Download, false),
            (Direction::Download, true),
        ] {
            (fake.state().files).insert("/there/file.part".into(), b"half".to_vec());
            std::fs::write(&here, b"half").unwrap();
            let (dest_dir, part) = match direction {
                Direction::Upload => ("/there".into(), Part::there("/there/file.part")),
                Direction::Download => (
                    dir.path().display().to_string(),
                    Part::Local("file.part".into()),
                ),
            };
            let there = || match direction {
                Direction::Upload => fake.state().files.contains_key("/there/file.part"),
                Direction::Download => here.exists(),
            };
            let t = Transfers::new(Handle::current());
            // Asked for the same, the one that failed would go on.
            let add = |on_conflict| {
                let source = "/not-there/file";
                let request = Request::one(direction, source, dest_dir.clone(), on_conflict);
                t.add(Arc::clone(&link), request)
            };
            let failed = add(OnConflict::Replace);
            with_job(&t.inner, failed, |j| j.parts.insert(0, part.clone()));
            assert_eq!(t.wait(failed).await.unwrap().state, JobState::Failed);
            let other = add(OnConflict::Newer);
            t.pause(other);
            with_job(&t.inner, other, |j| {
                if waiting {
                    j.view.state = JobState::Queued;
                } else {
                    j.parts.insert(0, part.clone());
                }
            });
            t.clear_failed();
            assert_eq!(t.jobs().len(), 1);
            // Time for what must not happen.
            tokio::time::sleep(Duration::from_millis(200)).await;
            assert!(there(), "{direction:?}: the other job goes on from it");
            t.cancel(other);
            let gone = async {
                while there() {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            };
            let gone = tokio::time::timeout(Duration::from_secs(10), gone).await;
            assert!(gone.is_ok(), "{direction:?}: nobody deleted it");
        }
    }

    /// A part left to a copy that has no use for it goes when it ends: no
    /// other job says that it is there.
    #[tokio::test]
    async fn a_part_left_to_a_copy_that_does_not_use_it_goes() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("file");
        std::fs::write(&source, b"file").unwrap();
        let fake = Fake::default();
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let source = source.display().to_string();
        let add = |on| t.add(Arc::clone(&link), upload(&[&source], on));
        fake.state().refuse_open = true;
        let failed = add(OnConflict::Replace);
        assert_eq!(t.wait(failed).await.unwrap().state, JobState::Failed);
        // Of what the file was before.
        let old = "/there/file.old.part";
        (fake.state().files).insert(old.into(), b"half".to_vec());
        let part = Part::there(old);
        with_job(&t.inner, failed, |j| j.parts.insert(0, part));
        let next = add(OnConflict::Newer);
        t.pause(next);
        t.clear_failed();
        fake.state().refuse_open = false;
        t.resume(next);
        let done = t.wait(next).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        let alone = async {
            while fake.state().files.len() > 1 {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
        };
        let alone = tokio::time::timeout(Duration::from_secs(10), alone).await;
        assert!(alone.is_ok(), "{:?}", fake.state().files.keys());
        assert_eq!(fake.state().files["/there/file"], b"file");
    }

    /// What nobody was asked about, as it was not there, is not replaced: not
    /// if it comes while the copy waits, or is stopped, or is under way.
    #[tokio::test]
    async fn what_came_since_nobody_was_asked_stays() {
        for direction in [Direction::Upload, Direction::Download] {
            let up = direction == Direction::Upload;
            let dir = tempfile::tempdir().unwrap();
            let fake = Fake::default();
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let put = |on_server: bool, name: &str, data: &[u8]| {
                if on_server {
                    (fake.state().files).insert(format!("/{name}"), data.to_vec());
                } else {
                    std::fs::write(dir.path().join(name), data).unwrap();
                }
            };
            let get = |on_server: bool, name: &str| {
                if on_server {
                    fake.state().files.get(&format!("/{name}")).cloned()
                } else {
                    std::fs::read(dir.path().join(name)).ok()
                }
            };
            let path = |on_server: bool, name: &str| {
                if on_server {
                    format!("/{name}")
                } else {
                    dir.path().join(name).display().to_string()
                }
            };
            std::fs::create_dir(dir.path().join("to")).unwrap();
            let add = |names: &[&str]| {
                let request = Request {
                    direction,
                    sources: (names.iter())
                        .map(|name| Source {
                            path: path(!up, name),
                            on_conflict: OnConflict::Unasked,
                        })
                        .collect(),
                    dest_dir: path(up, "to"),
                    interactive: false,
                };
                t.add(Arc::clone(&link), request)
            };
            for name in ["a", "b", "c"] {
                put(!up, name, b"ours");
            }
            // Nothing comes: it is copied.
            let id = add(&["a"]);
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Done);
            assert_eq!(get(up, "to/a").unwrap(), b"ours");
            // It stops, and when it goes on there is something.
            fake.state().refuse_open = true;
            let id = add(&["b"]);
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
            fake.state().refuse_open = false;
            put(up, "to/b", b"theirs");
            t.resume(id);
            let failed = t.wait(id).await.unwrap();
            let exists = |name: &str| {
                let to = path(up, "to");
                Error::Exists(if up {
                    join(&to, name)
                } else {
                    Path::new(&to).join(name).display().to_string()
                })
            };
            assert_eq!(
                (failed.state, failed.error),
                (JobState::Failed, Some(exists("b"))),
                "{direction:?}"
            );
            // Of several, only that one is left out.
            let id = add(&["b", "c"]);
            let done = t.wait(id).await.unwrap();
            assert_eq!((done.state, done.files_done), (JobState::Done, 1));
            assert_eq!(done.uncopied_why, [exists("b")]);
            assert_eq!(get(up, "to/b").unwrap(), b"theirs");
            assert_eq!(get(up, "to/c").unwrap(), b"ours");
        }
        // It comes while it is being written.
        let dir = tempfile::tempdir().unwrap();
        let (paths, _) = files(dir.path(), &["file"]);
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(10);
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let id = t.add(link, upload(&[&paths[0]], OnConflict::Unasked));
        writing(&fake).await;
        (fake.state().files).insert("/there/file".into(), b"theirs".to_vec());
        let failed = t.wait(id).await.unwrap();
        let exists = Error::Exists("/there/file".into());
        assert_eq!(
            (failed.state, failed.error),
            (JobState::Failed, Some(exists))
        );
        assert_eq!(fake.state().files["/there/file"], b"theirs");
    }

    /// The connection may be cut once a copy has its name and before that is
    /// answered: it is not somebody else's.
    #[test]
    fn a_whole_copy_is_told_from_what_came_since() {
        let ours = entry(Some(100));
        assert!(is_copy_of(&ours, &ours));
        assert!(!is_copy_of(&entry(Some(101)), &ours));
        assert!(!is_copy_of(&entry(None), &entry(None)), "it cannot be told");
        let longer = Entry {
            size: 2,
            ..ours.clone()
        };
        assert!(!is_copy_of(&longer, &ours));
        let folder = Entry {
            kind: Kind::Dir,
            ..ours.clone()
        };
        assert!(!is_copy_of(&folder, &ours));
    }

    /// Cancelling a copy leaves its part to another that will go on from it,
    /// though it has not looked at what there is yet; and that one deletes it
    /// if it does not.
    #[tokio::test]
    async fn a_part_goes_to_a_job_that_waits() {
        let dir = tempfile::tempdir().unwrap();
        let fake = Fake::default();
        let link = linked(&fake).await;
        let here = dir.path().join("file.part");
        let directions = [Direction::Upload, Direction::Download];
        for (direction, cancelled) in directions.iter().flat_map(|d| [(*d, true), (*d, false)]) {
            (fake.state().files).insert("/there/file.part".into(), b"half".to_vec());
            std::fs::write(&here, b"half").unwrap();
            let (dest_dir, part) = match direction {
                Direction::Upload => ("/there".to_owned(), Part::there("/there/file.part")),
                Direction::Download => (
                    dir.path().display().to_string(),
                    Part::Local("file.part".into()),
                ),
            };
            let there = || match direction {
                Direction::Upload => fake.state().files.contains_key("/there/file.part"),
                Direction::Download => here.exists(),
            };
            let t = Transfers::new(Handle::current());
            let add = |paths: &[&str]| {
                let request = Request {
                    direction,
                    dest_dir: dest_dir.clone(),
                    ..upload(paths, OnConflict::Replace)
                };
                t.add(Arc::clone(&link), request)
            };
            let failed = add(&["/not-there/file"]);
            with_job(&t.inner, failed, |j| j.parts.insert(0, part.clone()));
            assert_eq!(t.wait(failed).await.unwrap().state, JobState::Failed);
            let waiting = add(&["/not-there/other", "/not-there/file"]);
            t.pause(waiting);
            t.remove(failed);
            // Time for what must not happen.
            tokio::time::sleep(Duration::from_millis(100)).await;
            assert!(there(), "{direction:?}: the other job may go on from it");
            if cancelled {
                t.cancel(waiting);
            } else {
                // What it was to copy is not there any more.
                t.resume(waiting);
                assert_eq!(t.wait(waiting).await.unwrap().state, JobState::Done);
            }
            let gone = async {
                while there() {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            };
            let gone = tokio::time::timeout(Duration::from_secs(10), gone).await;
            assert!(
                gone.is_ok(),
                "{direction:?}, {cancelled}: nobody deleted it"
            );
        }
    }

    fn upload(paths: &[&str], on_conflict: OnConflict) -> Request {
        let source = |path: &&str| Source {
            path: (*path).to_owned(),
            on_conflict,
        };
        Request {
            direction: Direction::Upload,
            sources: paths.iter().map(source).collect(),
            dest_dir: "/there".into(),
            interactive: false,
        }
    }

    /// DT-132: asked for twice in a row, it is copied once.
    #[tokio::test]
    async fn the_same_copy_is_not_queued_twice() {
        use OnConflict::{Replace, Skip};
        let t = Transfers::new(Handle::current());
        let link = Link::new("not connected yet");
        // Nothing of this waits, so no job gets to run. These two have the
        // places of their server.
        let add = |paths: &[&str], on| t.add(Arc::clone(&link), upload(paths, on));
        let begun = add(&["/a"], Replace);
        assert_ne!(add(&["/a"], Replace), begun, "it may have changed since");
        let first = add(&["/a", "/b"], Replace);
        assert_eq!(add(&["/a", "/b"], Replace), first);
        assert_eq!(add(&["/b"], Replace), first, "it copies it too");
        assert_eq!(t.jobs().len(), 3);
        // Only what nobody is going to copy.
        let rest = add(&["/b", "/c", "/c"], Replace);
        let view = |id| t.jobs().into_iter().find(|j| j.id == id).unwrap();
        let rest = view(rest);
        assert_eq!((rest.source.as_str(), rest.sources), ("/c", 1));
        // Another answer, another server: another copy.
        let skip = add(&["/a", "/b"], Skip);
        assert_ne!(skip, first);
        let elsewhere = Link::new("not connected yet");
        assert_ne!(t.add(elsewhere, upload(&["/a", "/b"], Replace)), first);
        // Stopped before it began, it goes on.
        for state in [JobState::Paused, JobState::Failed] {
            with_job(&t.inner, first, |j| j.view.state = state);
            assert_eq!(add(&["/a", "/b"], Replace), first);
            assert_ne!(view(first).state, state);
        }
        // It had looked at them, though it had copied neither.
        for state in [JobState::Failed, JobState::Queued] {
            with_job(&t.inner, first, |j| {
                j.view.state = state;
                j.items = Some(Arc::new(vec![item(None)]));
            });
            let again = add(&["/a", "/b"], Replace);
            assert_ne!(again, first);
            t.remove(again);
        }
        // Who edits a file waits for its last version.
        let edit = || Request {
            interactive: true,
            ..upload(&["/e"], Replace)
        };
        let first = t.add(Arc::clone(&link), edit());
        assert_ne!(t.add(Arc::clone(&link), edit()), first);
    }

    /// Files of a selection, 1 MiB each, whose bytes differ along them.
    fn files(dir: &Path, names: &[&str]) -> (Vec<String>, Vec<u8>) {
        let data: Vec<u8> = (0..1 << 20).map(|i: u32| (i / 977) as u8).collect();
        let paths = names.iter().map(|name| {
            let path = dir.join(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(&path, &data).unwrap();
            path.display().to_string()
        });
        (paths.collect(), data)
    }

    async fn writing(fake: &Fake) {
        while fake.state().writes == 0 {
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
    }

    /// A second copy of a file waits for the first one to end, whatever was
    /// answered about each, and then looks again at what is there.
    #[tokio::test]
    async fn two_jobs_never_write_the_same_part() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, data) = files(dir.path(), &["file"]);
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(10);
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let add = |on| t.add(Arc::clone(&link), upload(&[&paths[0]], on));
        let first = add(OnConflict::Replace);
        writing(&fake).await;
        let second = add(OnConflict::Skip);
        let first = t.wait(first).await.unwrap();
        assert_eq!((first.state, first.files_done), (JobState::Done, 1));
        let writes = fake.state().writes;
        let second = t.wait(second).await.unwrap();
        assert_eq!((second.state, second.skipped), (JobState::Done, 1));
        assert_eq!(fake.state().writes, writes, "written once");
        assert!(fake.state().files["/there/file"] == data);
        assert_eq!(fake.state().files.len(), 1, "no parts left");
    }

    /// Waits until `is` says so, or ten seconds.
    async fn soon(is: impl Fn() -> bool) -> bool {
        let wait = async {
            while !is() {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
        };
        (tokio::time::timeout(Duration::from_secs(10), wait).await).is_ok()
    }

    /// A file saved again while it is being copied, or while its copy is
    /// stopped, and asked for again: that copy has the file as it was, and
    /// does not put it back later.
    #[tokio::test]
    async fn what_was_saved_meanwhile_is_copied_again() {
        for stopped in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let (paths, _) = files(dir.path(), &["file"]);
            let fake = Fake::default();
            fake.state().write_takes = Duration::from_millis(10);
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let replace = || upload(&[&paths[0]], OnConflict::Replace);
            let first = t.add(Arc::clone(&link), replace());
            writing(&fake).await;
            if stopped {
                t.pause(first);
            }
            // As programs save: another file with its name.
            let new = dir.path().join("new");
            std::fs::write(&new, b"saved again").unwrap();
            std::fs::rename(&new, &paths[0]).unwrap();
            let second = t.wait(t.add(Arc::clone(&link), replace())).await.unwrap();
            assert_eq!(second.state, JobState::Done, "{:?}", second.error);
            let saved = || fake.state().files["/there/file"] == b"saved again";
            assert!(saved(), "stopped: {stopped}");
            t.resume(first);
            let first = t.wait(first).await.unwrap();
            assert_eq!(first.state, JobState::Done, "{:?}", first.error);
            assert!(saved(), "stopped: {stopped}, once it goes on");
            assert!(soon(|| fake.state().files.len() == 1).await, "parts left");
        }
    }

    /// Two things with one name, to one folder: whichever ends first, or goes
    /// on last, there stays what was asked for last.
    #[tokio::test]
    async fn what_was_asked_for_last_is_what_stays() {
        for (direction, stopped) in both_ways() {
            let up = direction == Direction::Upload;
            let dir = tempfile::tempdir().unwrap();
            // The second one takes less.
            let (paths, big) = files(dir.path(), &["a/x", "b/x", "to/none"]);
            std::fs::write(&paths[1], b"last").unwrap();
            let fake = Fake::default();
            {
                let mut state = fake.state();
                state.files.insert("/a/x".into(), big);
                state.files.insert("/b/x".into(), b"last".to_vec());
                state.dates = [("/a/x".to_owned(), 100), ("/b/x".to_owned(), 200)].into();
                state.write_takes = Duration::from_millis(10);
                state.read_takes = Duration::from_millis(10);
            }
            let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
            let (browser, (open, _)) = (fake.remote(Duration::from_secs(5)).await, another(&fake));
            let _watch = link.watch();
            link.set_kept(browser, Arc::new(()), open);
            let to = dir.path().join("to");
            let add = |n: usize| {
                let (source, dest_dir) = if up {
                    (paths[n].clone(), "/there".to_owned())
                } else {
                    (["/a/x", "/b/x"][n].to_owned(), to.display().to_string())
                };
                let mut request = Request::one(direction, source, dest_dir, OnConflict::Replace);
                // On another channel, it does not wait behind the first.
                request.interactive = n == 1;
                t.add(Arc::clone(&link), request)
            };
            let first = add(0);
            assert!(soon(|| t.jobs()[0].done > 0).await);
            if stopped {
                t.pause(first);
            }
            let second = t.wait(add(1)).await.unwrap();
            assert_eq!(second.state, JobState::Done, "{:?}", second.error);
            t.resume(first);
            let first = t.wait(first).await.unwrap();
            assert_eq!(first.state, JobState::Done, "{:?}", first.error);
            let there = if up {
                fake.state().files["/there/x"].clone()
            } else {
                std::fs::read(to.join("x")).unwrap()
            };
            let last = there == b"last";
            assert!(
                last,
                "{direction:?}, stopped: {stopped}: the first one is there"
            );
        }
    }

    /// Nor was anybody asked about the first copy of a file, when nothing had
    /// the name yet: it is no reason to leave out the second, with what was
    /// saved since.
    #[tokio::test]
    async fn what_an_earlier_copy_put_there_is_not_in_the_way() {
        for direction in [Direction::Upload, Direction::Download] {
            let up = direction == Direction::Upload;
            let dir = tempfile::tempdir().unwrap();
            let (paths, big) = files(dir.path(), &["x", "to/none"]);
            let fake = Fake::default();
            {
                let mut state = fake.state();
                state.files.insert("/x".into(), big);
                state.dates.insert("/x".into(), 100);
                state.write_takes = Duration::from_millis(10);
                state.read_takes = Duration::from_millis(10);
            }
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let to = dir.path().join("to");
            let add = || {
                let (source, dest_dir) = if up {
                    (paths[0].clone(), "/there".to_owned())
                } else {
                    ("/x".to_owned(), to.display().to_string())
                };
                let request = Request::one(direction, source, dest_dir, OnConflict::Unasked);
                t.add(Arc::clone(&link), request)
            };
            let first = add();
            assert!(soon(|| t.jobs()[0].done > 0).await);
            let second = add();
            assert_ne!(first, second, "{direction:?}");
            t.pause(second);
            let first = t.wait(first).await.unwrap();
            assert_eq!(first.state, JobState::Done, "{:?}", first.error);
            if up {
                std::fs::write(&paths[0], b"saved again").unwrap();
            } else {
                let mut state = fake.state();
                state.files.insert("/x".into(), b"saved again".to_vec());
                state.dates.insert("/x".into(), 200);
            }
            t.resume(second);
            let second = t.wait(second).await.unwrap();
            assert_eq!(second.state, JobState::Done, "{:?}", second.error);
            let there = if up {
                fake.state().files["/there/x"].clone()
            } else {
                std::fs::read(to.join("x")).unwrap()
            };
            assert!(there == b"saved again", "{direction:?}: the first is there");
        }
    }

    /// Another file that only has the name of the first, which was not there
    /// yet when nobody was asked: it does not take its place. Nor if that name
    /// is the one the first took to keep both.
    #[tokio::test]
    async fn another_file_does_not_take_the_place_of_an_earlier_copy() {
        for direction in [Direction::Upload, Direction::Download] {
            for (on, name) in [(OnConflict::Unasked, "x"), (OnConflict::KeepBoth, "x (1)")] {
                let up = direction == Direction::Upload;
                let dir = tempfile::tempdir().unwrap();
                let other = format!("b/{name}");
                let (paths, big) = files(dir.path(), &["a/x", &other, "to/none"]);
                std::fs::write(&paths[1], b"another").unwrap();
                let to = dir.path().join("to");
                let fake = Fake::default();
                {
                    let mut state = fake.state();
                    let other = format!("/{other}");
                    state.dates = [("/a/x".to_owned(), 100), (other.clone(), 200)].into();
                    state.files.insert("/a/x".into(), big.clone());
                    state.files.insert(other, b"another".to_vec());
                    state.write_takes = Duration::from_millis(10);
                    state.read_takes = Duration::from_millis(10);
                    if on == OnConflict::KeepBoth {
                        state.files.insert("/there/x".into(), b"old".to_vec());
                        std::fs::write(to.join("x"), b"old").unwrap();
                    }
                }
                let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
                let add = |n: usize, on| {
                    let (source, dest_dir) = if up {
                        (paths[n].clone(), "/there".to_owned())
                    } else {
                        let source = ["/a/x".to_owned(), format!("/{other}")][n].clone();
                        (source, to.display().to_string())
                    };
                    let request = Request::one(direction, source, dest_dir, on);
                    t.add(Arc::clone(&link), request)
                };
                let first = add(0, on);
                assert!(soon(|| t.jobs()[0].done > 0).await);
                let second = t.wait(add(1, OnConflict::Unasked)).await.unwrap();
                let first = t.wait(first).await.unwrap();
                assert_eq!(first.state, JobState::Done, "{:?}", first.error);
                let there = if up {
                    fake.state().files[&format!("/there/{name}")].clone()
                } else {
                    std::fs::read(to.join(name)).unwrap()
                };
                assert!(
                    there == big,
                    "{direction:?}, {name}: the other one is there"
                );
                assert_eq!(second.state, JobState::Failed, "{direction:?}, {name}");
                let exists = matches!(second.error, Some(Error::Exists(_)));
                assert!(exists, "{direction:?}, {name}: {:?}", second.error);
            }
        }
    }

    /// Up and down, and the first of two copies going on or stopped meanwhile.
    fn both_ways() -> impl Iterator<Item = (Direction, bool)> {
        [Direction::Upload, Direction::Download]
            .into_iter()
            .flat_map(|direction| [(direction, false), (direction, true)])
    }

    /// What somebody else puts there, over what an earlier copy of the queue
    /// did, was not asked about: before the second one looks, or while it is
    /// written.
    #[tokio::test]
    async fn what_comes_over_an_earlier_copy_stays() {
        for meanwhile in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let (paths, _) = files(dir.path(), &["x"]);
            let fake = Fake::default();
            fake.state().write_takes = Duration::from_millis(5);
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let add = || {
                let request = upload(&[&paths[0]], OnConflict::Unasked);
                t.add(Arc::clone(&link), request)
            };
            let first = add();
            writing(&fake).await;
            let second = add();
            t.pause(second);
            assert_eq!(t.wait(first).await.unwrap().state, JobState::Done);
            let theirs = || {
                let mut state = fake.state();
                state.files.insert("/there/x".into(), b"theirs".to_vec());
                state.dates.insert("/there/x".into(), 100);
            };
            if !meanwhile {
                theirs();
            }
            let writes = fake.state().writes;
            t.resume(second);
            if meanwhile {
                let begun = soon(|| fake.state().writes > writes).await;
                theirs();
                assert!(begun, "{:?}", t.jobs()[1].error);
            }
            let second = t.wait(second).await.unwrap();
            let exists = Error::Exists("/there/x".into());
            assert_eq!(
                (second.state, second.error),
                (JobState::Failed, Some(exists))
            );
            assert_eq!(fake.state().files["/there/x"], b"theirs");
        }
    }

    /// One that keeps both takes a name that is free now, and that a folder
    /// asked for before may bring too: there it stays, whichever name it got.
    #[tokio::test]
    async fn a_folder_leaves_what_kept_both_in_it() {
        for (direction, stopped) in both_ways() {
            let up = direction == Direction::Upload;
            let dir = tempfile::tempdir().unwrap();
            let names = ["photos/a", "photos/x (1)", "x", "to/photos/x"];
            let (paths, big) = files(dir.path(), &names);
            std::fs::write(&paths[2], b"kept").unwrap();
            let fake = Fake::default();
            {
                let mut state = fake.state();
                state.folders = ["/photos", "/there", "/there/photos"]
                    .map(str::to_owned)
                    .into();
                for name in ["/photos/a", "/photos/x (1)", "/there/photos/x"] {
                    state.files.insert(name.into(), big.clone());
                }
                state.files.insert("/x".into(), b"kept".to_vec());
                state.write_takes = Duration::from_millis(10);
                state.read_takes = Duration::from_millis(10);
            }
            let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
            let (browser, (open, _)) = (fake.remote(Duration::from_secs(5)).await, another(&fake));
            let _watch = link.watch();
            link.set_kept(browser, Arc::new(()), open);
            let here = |path: &str| dir.path().join(path).display().to_string();
            let (from, to) = if up {
                (here(""), "/there".to_owned())
            } else {
                ("/".to_owned(), here("to"))
            };
            let folder = Request::one(
                direction,
                format!("{from}photos"),
                to.clone(),
                OnConflict::Replace,
            );
            let folder = t.add(Arc::clone(&link), folder);
            assert!(soon(|| t.jobs()[0].done > 0).await);
            if stopped {
                t.pause(folder);
            }
            let mut file = Request::one(
                direction,
                format!("{from}x"),
                format!("{to}/photos"),
                OnConflict::KeepBoth,
            );
            // On another channel, it does not wait behind the folder.
            file.interactive = true;
            let file = t.wait(t.add(Arc::clone(&link), file)).await.unwrap();
            assert_eq!(file.state, JobState::Done, "{:?}", file.error);
            t.resume(folder);
            let folder = t.wait(folder).await.unwrap();
            assert_eq!(folder.state, JobState::Done, "{:?}", folder.error);
            let there: Vec<Vec<u8>> = if up {
                let state = fake.state();
                let there = state.files.iter();
                (there.filter(|(path, _)| path.starts_with("/there/")))
                    .map(|(_, data)| data.clone())
                    .collect()
            } else {
                let there = std::fs::read_dir(dir.path().join("to/photos")).unwrap();
                (there.map(|e| std::fs::read(e.unwrap().path()).unwrap())).collect()
            };
            let kept = there.iter().any(|data| data == b"kept");
            assert!(kept, "{direction:?}, stopped: {stopped}: it is gone");
        }
    }

    /// Whether two names that differ only in case are one file is for the
    /// server to say: if they are, there stays what was asked for last; if
    /// not, both.
    #[tokio::test]
    async fn names_that_differ_in_case_may_be_one_file() {
        for (folds_case, stopped) in [(true, false), (true, true), (false, false), (false, true)] {
            let dir = tempfile::tempdir().unwrap();
            let (paths, big) = files(dir.path(), &["a/README.md", "b/readme.md"]);
            std::fs::write(&paths[1], b"last").unwrap();
            let fake = Fake::default();
            {
                let mut state = fake.state();
                state.folds_case = folds_case;
                state.write_takes = Duration::from_millis(10);
                (state.files).insert("/there/README.md".into(), b"old".to_vec());
            }
            let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
            let (browser, (open, _)) = (fake.remote(Duration::from_secs(5)).await, another(&fake));
            let _watch = link.watch();
            link.set_kept(browser, Arc::new(()), open);
            let add = |n: usize| {
                let mut request = upload(&[&paths[n]], OnConflict::Replace);
                request.interactive = n == 1;
                t.add(Arc::clone(&link), request)
            };
            let first = add(0);
            writing(&fake).await;
            if stopped {
                t.pause(first);
            }
            let second = t.wait(add(1)).await.unwrap();
            assert_eq!(second.state, JobState::Done, "{:?}", second.error);
            t.resume(first);
            let first = t.wait(first).await.unwrap();
            assert_eq!(first.state, JobState::Done, "{:?}", first.error);
            let parts = || {
                let state = fake.state();
                state.files.keys().any(|name| name.ends_with(PART))
            };
            assert!(soon(|| !parts()).await, "parts left");
            let state = fake.state();
            let there: Vec<&[u8]> = state.files.values().map(Vec::as_slice).collect();
            let expected: &[&[u8]] = if folds_case {
                &[b"last"]
            } else {
                &[&big, b"last"]
            };
            let names = state.files.keys();
            assert!(
                there == expected,
                "one file: {folds_case}, stopped: {stopped}: {names:?}"
            );
        }
    }

    /// Paused while it waits for its connection, a copy does not go on by
    /// itself when that is back.
    #[tokio::test]
    async fn what_waits_for_its_connection_can_be_paused() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, _) = files(dir.path(), &["one", "two", "three"]);
        let fake = Fake::default();
        let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
        let _watch = link.watch();
        let ids: Vec<u64> = (paths.iter())
            .map(|path| t.add(Arc::clone(&link), upload(&[path], OnConflict::Unasked)))
            .collect();
        for &id in &ids {
            assert_eq!(t.wait(id).await.unwrap().error, Some(Error::Lost));
        }
        let waits = |j: &JobView| j.waits == Some(Wait::Connection);
        assert!(t.jobs().iter().all(waits));
        let paused = |j: &JobView| {
            (j.state, &j.error, j.ended_at, j.waits) == (JobState::Paused, &None, None, None)
        };
        t.pause(ids[0]);
        assert!(paused(&t.jobs()[0]), "{:?}", t.jobs()[0]);
        t.pause_all();
        assert!(t.jobs().iter().all(paused), "{:?}", t.jobs());
        link.set(Some(fake.remote(Duration::from_secs(5)).await));
        t.link_is_back(&link);
        assert!(t.jobs().iter().all(paused), "{:?}", t.jobs());
        t.resume(ids[1]);
        let done = t.wait(ids[1]).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        assert!(paused(&t.jobs()[0]) && paused(&t.jobs()[2]));
    }

    /// A file that nobody lets it write does not stop the rest of what was
    /// chosen. One it had begun to write over does: only the job says that it
    /// is half written.
    #[tokio::test]
    async fn a_file_that_refuses_does_not_stop_the_others() {
        for begun in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let (paths, data) = files(dir.path(), &["a", "b", "c"]);
            let paths: Vec<&str> = paths.iter().map(String::as_str).collect();
            let fake = Fake::default();
            {
                let mut state = fake.state();
                state.files.insert("/there/b".into(), b"theirs".to_vec());
                state.others.insert("/there/b".into());
                state.refuse_others = true;
            }
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let id = t.add(link, upload(&paths, OnConflict::Replace));
            if begun {
                with_job(&t.inner, id, |j| j.over.insert(1, "/there/b".into()));
            }
            let ended = t.wait(id).await.unwrap();
            let denied = Error::Denied("/there/b".into());
            assert_eq!(fake.state().files["/there/b"], b"theirs");
            if begun {
                assert_eq!((ended.state, ended.error), (JobState::Failed, Some(denied)));
                assert_eq!(ended.incomplete, ["/there/b"]);
                continue;
            }
            assert_eq!(ended.state, JobState::Done, "{:?}", ended.error);
            assert_eq!((ended.files_done, ended.uncopied_why), (2, vec![denied]));
            assert!(ended.incomplete.is_empty());
            let state = fake.state();
            assert_eq!(state.files.len(), 3, "{:?}", state.files.keys());
            assert!(state.files["/there/a"] == data && state.files["/there/c"] == data);
        }
    }

    /// A folder that takes nothing new does not stop what goes anywhere else,
    /// be it the one chosen to copy into. If nothing can be copied, the job
    /// fails, and goes on with all of it once it is let in; and so it does if
    /// it cannot get ready a folder that it has made.
    #[tokio::test]
    async fn a_folder_that_takes_nothing_new_does_not_stop_the_rest() {
        /// What takes nothing new, what is copied, and what is left out;
        /// nothing, if the job fails.
        type Case<'a> = (&'a [&'a str], &'a [&'a str], &'a [&'a str]);
        let dir = tempfile::tempdir().unwrap();
        let names = ["a/new/w", "a/open/y", "a/x", "b/z", "c"];
        let (_, data) = files(dir.path(), &names);
        let all = ["a", "b", "c"].map(|name| dir.path().join(name).display().to_string());
        let all = [&all[0], &all[1], &all[2]].map(String::as_str);
        let one = &all[..1];
        let cases: [Case<'_>; 7] = [
            (&["/there/a"], &all, &["/there/a/new", "/there/a/x"]),
            (&["/there"], &all, &["/there/b", "/there/c"]),
            (&["/there/a/open"], one, &["/there/a/open/y"]),
            (&["/there/a"], one, &[]),
            (&["/there", "/there/a", "/there/a/open"], &all, &[]),
            (&["/there/a/new"], one, &[]),
            (&["/there/a/new"], &all, &[]),
        ];
        for (locked, chosen, left_out) in cases {
            let fake = Fake::default();
            {
                let mut state = fake.state();
                let folders = ["/there", "/there/a", "/there/a/open"];
                state.folders.extend(folders.map(String::from));
                state.locked.extend(locked.iter().map(ToString::to_string));
            }
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let id = t.add(link, upload(chosen, OnConflict::Replace));
            let mut ended = t.wait(id).await.unwrap();
            if left_out.is_empty() {
                assert_eq!(ended.state, JobState::Failed, "{locked:?}: {ended:?}");
                assert!(matches!(ended.error, Some(Error::Denied(_))), "{ended:?}");
                assert_eq!(ended.uncopied, 0, "{locked:?}: {ended:?}");
                fake.state().locked.clear();
                t.resume(id);
                ended = t.wait(id).await.unwrap();
            }
            assert_eq!(ended.state, JobState::Done, "{locked:?}: {:?}", ended.error);
            let mut why = ended.uncopied_why.clone();
            why.sort_by_key(ToString::to_string);
            let denied = |path: &&str| Error::Denied((*path).to_owned());
            assert_eq!(why, left_out.iter().map(denied).collect::<Vec<_>>());
            // Each of these holds, or is, one file.
            let chosen = if chosen.len() == 1 { 3 } else { 5 };
            let copied = chosen - left_out.len();
            assert_eq!(ended.files_done as usize, copied, "{locked:?}");
            let bytes = (copied << 20) as u64;
            assert_eq!((ended.done, ended.total), (bytes, bytes), "{locked:?}");
            let state = fake.state();
            assert_eq!(state.files.len(), copied, "{:?}", state.files.keys());
            assert!(state.files.values().all(|file| *file == data));
        }
    }

    /// If all it copies takes the place of files that nobody lets it write, it
    /// is the job that fails, and it goes on with all of them once it may.
    #[tokio::test]
    async fn files_that_all_refuse_fail_the_job() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, data) = files(dir.path(), &["a", "b"]);
        let fake = Fake::default();
        {
            let mut state = fake.state();
            for path in ["/there/a", "/there/b"] {
                state.files.insert(path.into(), b"theirs".to_vec());
                state.others.insert(path.into());
            }
            state.refuse_others = true;
        }
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let id = t.add(link, upload(&[&paths[0], &paths[1]], OnConflict::Replace));
        let ended = t.wait(id).await.unwrap();
        assert_eq!((ended.state, ended.uncopied), (JobState::Failed, 0));
        assert!(matches!(ended.error, Some(Error::Denied(_))), "{ended:?}");
        assert!(ended.incomplete.is_empty());
        fake.state().refuse_others = false;
        t.resume(id);
        let ended = t.wait(id).await.unwrap();
        assert_eq!(ended.state, JobState::Done, "{:?}", ended.error);
        assert_eq!((ended.files_done, ended.uncopied), (2, 0));
        assert_eq!(ended.done, ended.total);
        assert!(fake.state().files.values().all(|file| *file == data));
    }

    /// Nor does the job end if what is refused is a file that it had begun to
    /// write over: only it says that it is half written.
    #[tokio::test]
    async fn a_half_written_file_is_still_said_when_its_folder_closes() {
        let dir = tempfile::tempdir().unwrap();
        files(dir.path(), &["a/x", "b"]);
        let chosen = ["a", "b"].map(|name| dir.path().join(name).display().to_string());
        let fake = Fake::default();
        {
            let mut state = fake.state();
            state.folders.insert("/there/a".into());
            state.locked.insert("/there/a".into());
            state.files.insert("/there/a/x".into(), b"half".to_vec());
            state.others.insert("/there/a/x".into());
        }
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let id = t.add(link, upload(&[&chosen[0], &chosen[1]], OnConflict::Replace));
        with_job(&t.inner, id, |j| j.over.insert(1, "/there/a/x".into()));
        let ended = t.wait(id).await.unwrap();
        let denied = Error::Denied("/there/a/x".into());
        assert_eq!((ended.state, ended.error), (JobState::Failed, Some(denied)));
        assert_eq!(ended.incomplete, ["/there/a/x"]);
    }

    /// The part of a file that nobody may write cannot be written either: the
    /// copy that was stopped begins again, and is not left out.
    #[cfg(unix)]
    #[tokio::test]
    async fn a_read_only_file_goes_on_after_a_stop() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let (paths, data) = files(dir.path(), &["a/b/file"]);
        let read_only = std::fs::Permissions::from_mode(0o444);
        std::fs::set_permissions(&paths[0], read_only).unwrap();
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(10);
        let folders = ["/there/a", "/there/a/b"].map(String::from);
        fake.state().folders.extend(folders);
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let folder = dir.path().join("a").display().to_string();
        let id = t.add(link, upload(&[&folder], OnConflict::Replace));
        writing(&fake).await;
        t.pause(id);
        assert_eq!(t.wait(id).await.unwrap().state, JobState::Paused);
        {
            let state = fake.state();
            let part: Vec<&String> = state.files.keys().collect();
            assert!(part.len() == 1 && part[0].ends_with(PART), "{part:?}");
            assert!(state.read_only.contains(part[0]), "{part:?}");
        }
        t.resume(id);
        let ended = t.wait(id).await.unwrap();
        assert_eq!(ended.state, JobState::Done, "{:?}", ended.error);
        assert_eq!((ended.files_done, ended.uncopied_why), (1, vec![]));
        let state = fake.state();
        assert_eq!(state.files.len(), 1, "{:?}", state.files.keys());
        assert!(state.files["/there/a/b/file"] == data);
    }

    /// On Windows, a file that a program has open does not let another take
    /// its place: it stays, and the rest of what was chosen is copied.
    #[cfg(windows)]
    #[tokio::test]
    async fn a_file_in_use_does_not_stop_the_others() {
        use std::os::windows::fs::OpenOptionsExt;
        let dir = tempfile::tempdir().unwrap();
        let there = dir.path().join("b");
        std::fs::write(&there, b"in use").unwrap();
        const FILE_SHARE_READ: u32 = 1;
        let mut open = std::fs::File::options();
        let held = open.read(true).share_mode(FILE_SHARE_READ).open(&there);
        let held = held.unwrap();
        let fake = Fake::default();
        for name in ["a", "b", "c"] {
            let path = format!("/from/{name}");
            fake.state().files.insert(path, vec![7; 1 << 20]);
        }
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let request = Request {
            direction: Direction::Download,
            dest_dir: dir.path().display().to_string(),
            ..upload(&["/from/a", "/from/b", "/from/c"], OnConflict::Replace)
        };
        let id = t.add(link, request);
        let ended = t.wait(id).await.unwrap();
        assert_eq!(ended.state, JobState::Done, "{:?}", ended.error);
        let denied = Error::Denied(there.display().to_string());
        assert_eq!((ended.files_done, ended.uncopied_why), (2, vec![denied]));
        assert_eq!((ended.done, ended.total), (2 << 20, 2 << 20));
        drop(held);
        assert_eq!(std::fs::read(&there).unwrap(), b"in use");
        let left = || std::fs::read_dir(dir.path()).unwrap().count();
        assert!(soon(|| left() == 3).await, "its part stays: {}", left());
    }

    /// The connection may be cut once a copy has its name and before that is
    /// answered: one that keeps both does not make another for it.
    #[tokio::test]
    async fn a_copy_that_keeps_both_is_made_once() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, data) = files(dir.path(), &["file"]);
        let fake = Fake::default();
        (fake.state().files).insert("/there/file".into(), b"theirs".to_vec());
        fake.state().mute_after_rename = true;
        let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
        link.set(Some(fake.remote(Duration::from_millis(300)).await));
        let id = t.add(
            Arc::clone(&link),
            upload(&[&paths[0]], OnConflict::KeepBoth),
        );
        assert_eq!(t.wait(id).await.unwrap().error, Some(Error::Lost));
        let writes = fake.state().writes;
        link.set(Some(fake.remote(Duration::from_secs(5)).await));
        t.link_is_back(&link);
        let done = t.wait(id).await.unwrap();
        assert_eq!((done.state, done.files_done), (JobState::Done, 1));
        assert_eq!(done.done, done.total);
        let state = fake.state();
        let there: Vec<&str> = state.files.keys().map(String::as_str).collect();
        assert_eq!(there, ["/there/file", "/there/file (1)"]);
        assert!(state.files["/there/file (1)"] == data);
        assert_eq!(state.writes, writes, "sent once");
    }

    /// Opens sessions with `fake` for the copies of a link; and those it has
    /// opened.
    fn another(fake: &Fake) -> (Opener, Arc<Mutex<Vec<std::sync::Weak<Remote>>>>) {
        let opened = Arc::new(Mutex::new(Vec::new()));
        let (fake, all) = (fake.clone(), Arc::clone(&opened));
        let open: Opener = Arc::new(move || {
            let (fake, all) = (fake.clone(), Arc::clone(&all));
            Box::pin(async move {
                let remote = fake.remote(Duration::from_secs(5)).await;
                lock(&all).push(Arc::downgrade(&remote));
                Ok(remote)
            })
        });
        (open, opened)
    }

    /// CX-115: with its browser closed, a copy keeps the connection only while
    /// it is under way, or while what it leaves is being deleted. What stopped
    /// goes on once the host is open again.
    #[tokio::test]
    async fn what_ended_or_stopped_keeps_no_connection() {
        use JobState::{Cancelled, Done, Failed, Paused};
        let dir = tempfile::tempdir().unwrap();
        let (paths, data) = files(dir.path(), &["file"]);
        for end in [Done, Failed, Paused, Cancelled] {
            let fake = Fake::default();
            let answer = Arc::new(tokio::sync::Semaphore::new(0));
            fake.state().hold_open = Some(Arc::clone(&answer));
            let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
            // Opens a browser; what it returns says whether its connection is
            // still there.
            let open = async || {
                let watch = link.watch();
                let (keep, browser) = (Arc::new(()), fake.remote(Duration::from_secs(5)).await);
                let there = Arc::downgrade(&keep);
                link.set_kept(browser, keep, another(&fake).0);
                (watch, there)
            };
            let (watch, there) = open().await;
            let id = t.add(Arc::clone(&link), upload(&[&paths[0]], OnConflict::Replace));
            drop(watch);
            assert!(soon(|| fake.state().opens == 1).await);
            assert!(link.get().is_some(), "{end:?}: it is being copied");
            match end {
                Failed => fake.state().refuse_open = true,
                Paused => t.pause(id),
                Cancelled => {
                    t.cancel(id);
                    assert!(link.get().is_some(), "its part is not deleted yet");
                }
                _ => {}
            }
            answer.add_permits(100);
            let ended = t.wait(id).await.unwrap();
            assert_eq!(ended.state, end, "{:?}", ended.error);
            assert!(soon(|| there.strong_count() == 0).await, "{end:?}");
            assert!(link.get().is_none(), "{end:?}");
            if end == Cancelled {
                assert!(fake.state().files.is_empty(), "its part is left");
            }
            if !matches!(end, Failed | Paused) {
                continue;
            }
            fake.state().refuse_open = false;
            t.resume(id);
            let waits = t.wait(id).await.unwrap();
            let lost = (Failed, Some(Error::Lost), Some(Wait::Browser));
            assert_eq!((waits.state, waits.error, waits.waits), lost, "{end:?}");
            let (watch, there) = open().await;
            t.link_is_back(&link);
            drop(watch);
            let done = t.wait(id).await.unwrap();
            assert_eq!(done.state, Done, "{end:?}: {:?}", done.error);
            assert!(fake.state().files["/there/file"] == data);
            assert_eq!(fake.state().files.len(), 1, "no parts left");
            assert!(soon(|| there.strong_count() == 0).await, "{end:?}");
        }
    }

    /// What deletes a part goes after what makes it, on the same channel: on
    /// another one it might come first, and nobody would know of the part.
    #[tokio::test]
    async fn a_part_made_after_the_cancel_goes_too() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, _) = files(dir.path(), &["file"]);
        let fake = Fake::default();
        let hold = Arc::new(tokio::sync::Semaphore::new(0));
        fake.state().hold_open = Some(Arc::clone(&hold));
        let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
        let (browser, (open, _)) = (fake.remote(Duration::from_secs(5)).await, another(&fake));
        link.set_kept(Arc::clone(&browser), Arc::new(()), open);
        let id = t.add(link, upload(&[&paths[0]], OnConflict::Replace));
        assert!(soon(|| fake.state().opens == 1).await);
        t.cancel(id);
        // Time for an order to come first, on the other channel.
        tokio::time::sleep(Duration::from_millis(200)).await;
        hold.add_permits(1);
        // The channel answers again: what was opened on it is there.
        assert!(soon(|| hold.available_permits() == 0).await);
        let gone = || fake.state().files.is_empty() && lock(&t.inner.doomed).is_empty();
        assert!(soon(gone).await, "{:?}", fake.state().files.keys());
        // Not before it was made.
        tokio::time::sleep(Duration::from_millis(50)).await;
        assert!(gone(), "{:?}", fake.state().files.keys());
    }

    /// A server gives only so many channels: the one of the copies goes a
    /// little after there is nothing more to copy, and not between one copy and
    /// the next.
    #[tokio::test]
    async fn the_channel_of_the_copies_is_given_back() {
        let dir = tempfile::tempdir().unwrap();
        let names = ["a", "b", "c", "d", "e", "f"];
        let (paths, _) = files(dir.path(), &names);
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(1);
        let t = Transfers::with_idle(Handle::current(), Duration::from_millis(50));
        let link = Link::new("fake");
        let (browser, (open, opened)) = (fake.remote(Duration::from_secs(5)).await, another(&fake));
        let _watch = link.watch();
        link.set_kept(Arc::clone(&browser), Arc::new(()), open);
        let add = |n: usize| t.add(Arc::clone(&link), upload(&[&paths[n]], OnConflict::Unasked));
        let count = || lock(&opened).len();
        let held = || (lock(&opened).iter()).any(|remote| remote.strong_count() > 0);
        for id in [add(0), add(1), add(2)] {
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Done);
        }
        assert_eq!(count(), 1, "one for them all");
        assert!(soon(|| !held()).await, "nothing is being copied");
        assert!(
            link.get()
                .is_some_and(|remote| Arc::ptr_eq(&remote, &browser))
        );
        // Stopped, it is not copying either; nor cancelled.
        fake.state().write_takes = Duration::from_millis(20);
        for (n, stop) in [(3, true), (4, false)] {
            let id = add(n);
            let writes = fake.state().writes;
            assert!(soon(|| fake.state().writes > writes).await);
            assert!(held());
            if stop {
                t.pause(id)
            } else {
                t.cancel(id)
            }
            assert!(soon(|| !held()).await, "{n}");
        }
        // One that was refused is not asked for with each copy.
        let asked = Arc::new(AtomicU64::new(0));
        let refuse: Opener = {
            let asked = Arc::clone(&asked);
            Arc::new(move || {
                asked.fetch_add(1, Ordering::Relaxed);
                Box::pin(async { Err(Error::Other("no more sessions".into())) })
            })
        };
        link.set_kept(browser, Arc::new(()), refuse);
        for n in [3, 5, 4] {
            std::fs::write(&paths[n], b"again").unwrap();
            assert_eq!(t.wait(add(n)).await.unwrap().state, JobState::Done);
        }
        assert_eq!(asked.load(Ordering::Relaxed), 1);
    }

    /// Its channel takes a while to close: a server that lets in no more would
    /// refuse the next one, and from then on the copies would be on the
    /// browser's.
    #[tokio::test]
    async fn a_copy_stopped_for_a_moment_keeps_its_channel() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, _) = files(dir.path(), &["file"]);
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(10);
        let (t, link) = (Transfers::new(Handle::current()), Link::new("fake"));
        let (browser, (open, opened)) = (fake.remote(Duration::from_secs(5)).await, another(&fake));
        let _watch = link.watch();
        link.set_kept(browser, Arc::new(()), open);
        let id = t.add(link, upload(&[&paths[0]], OnConflict::Replace));
        writing(&fake).await;
        t.pause(id);
        t.resume(id);
        assert_eq!(t.wait(id).await.unwrap().state, JobState::Done);
        assert_eq!(lock(&opened).len(), 1);
    }

    /// Cancelling a copy leaves its part to another of the same file that
    /// waited for it, or deletes it: one asked for while that is under way
    /// does not go on from what is being deleted.
    #[tokio::test]
    async fn a_part_being_deleted_is_not_gone_on_from() {
        let dir = tempfile::tempdir().unwrap();
        let (paths, data) = files(dir.path(), &["file"]);
        let whens = [
            (true, 0),
            (true, 3),
            (true, 20),
            (false, 0),
            (false, 2),
            (false, 8),
        ];
        for (waited, ahead) in whens {
            let fake = Fake::default();
            fake.state().write_takes = Duration::from_millis(5);
            let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
            let add = |on| t.add(Arc::clone(&link), upload(&[&paths[0]], on));
            let first = add(OnConflict::Replace);
            writing(&fake).await;
            let ahead = tokio::time::sleep(Duration::from_millis(ahead));
            let second = if waited {
                let second = add(OnConflict::Skip);
                ahead.await;
                t.cancel(first);
                second
            } else {
                t.cancel(first);
                ahead.await;
                add(OnConflict::Skip)
            };
            let second = t.wait(second).await.unwrap();
            assert_eq!(second.state, JobState::Done, "{:?}", second.error);
            assert_eq!(second.files_done, 1);
            assert!(fake.state().files["/there/file"] == data, "it has a hole");
            assert_eq!(fake.state().files.len(), 1, "no parts left");
            assert!(lock(&t.inner.doomed).is_empty());
        }
    }

    /// Of several things chosen, what is wrong with one is not wrong with the
    /// rest; and two with one name are both kept.
    #[tokio::test]
    async fn one_bad_source_does_not_stop_the_others() {
        let dir = tempfile::tempdir().unwrap();
        let names = ["a/x", "b/x", "y", "z", "w"];
        let (mut paths, data) = files(dir.path(), &names);
        // Told from the others by its size, as they may have one date.
        std::fs::write(dir.path().join("w"), b"w").unwrap();
        let missing = dir.path().join("missing").display().to_string();
        paths.insert(1, missing.clone());
        let paths: Vec<&str> = paths.iter().map(String::as_str).collect();
        let fake = Fake::default();
        fake.state().refuse_open = true;
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let id = t.add(link, upload(&paths, OnConflict::Replace));
        let failed = t.wait(id).await.unwrap();
        assert_eq!(failed.state, JobState::Failed);
        assert_eq!((failed.name.as_str(), failed.sources), ("x", 6));
        assert_eq!((failed.files, failed.is_dir), (5, false));
        let missing = Error::NotFound(missing);
        assert_eq!(failed.uncopied_why, std::slice::from_ref(&missing));
        // While it was stopped one is replaced, and another goes away.
        fake.state().refuse_open = false;
        std::fs::rename(dir.path().join("w"), dir.path().join("z")).unwrap();
        t.resume(id);
        let done = t.wait(id).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        assert_eq!((done.files, done.files_done), (5, 3));
        let (z, w) = (paths[4].to_owned(), paths[5].to_owned());
        let why = [missing, Error::Changed(z), Error::NotFound(w)];
        assert_eq!(done.uncopied_why, why);
        assert_eq!(done.done, done.total);
        let state = fake.state();
        let there: Vec<&str> = state.files.keys().map(String::as_str).collect();
        assert_eq!(there, ["/there/x", "/there/x (1)", "/there/y"]);
        assert!(state.files.values().all(|got| *got == data));
    }

    /// Only what is being copied is open, of the hundreds that were chosen.
    #[cfg(target_os = "linux")]
    #[tokio::test]
    async fn a_selection_holds_few_descriptors() {
        let dir = tempfile::tempdir().unwrap();
        let paths: Vec<String> = (0..500)
            .map(|n| {
                let path = dir.path().join(format!("file-{n}"));
                std::fs::write(&path, b"file").unwrap();
                path.display().to_string()
            })
            .collect();
        let paths: Vec<&str> = paths.iter().map(String::as_str).collect();
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(1);
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let id = t.add(link, upload(&paths, OnConflict::Replace));
        let open = || {
            let fds = std::fs::read_dir("/proc/self/fd").unwrap();
            fds.filter_map(|fd| std::fs::read_link(fd.ok()?.path()).ok())
                .filter(|path| path.starts_with(dir.path()))
                .count()
        };
        let mut most = 0;
        while matches!(t.jobs()[0].state, JobState::Queued | JobState::Running) {
            most = most.max(open());
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
        assert_eq!(t.wait(id).await.unwrap().files_done, 500);
        // Each one twice, as what was chosen and as what is read; and the
        // next one.
        let limit = 2 * FILES_AT_ONCE + 1;
        assert!((1..=limit).contains(&most), "{most} open at once");
    }

    #[tokio::test]
    async fn queued_files_do_not_exhaust_open_descriptors() {
        let dir = tempfile::tempdir().unwrap();
        let probe = dir.path().join("probe");
        std::fs::write(&probe, b"probe").unwrap();
        let t = Transfers::new(Handle::current());
        let link = Link::new("not connected yet");
        // No yield: two jobs have slots, all the others must wait without
        // consuming a source descriptor. Also run with a low ulimit.
        for n in 0..512 {
            let source = dir.path().join(format!("file-{n}"));
            std::fs::write(&source, b"file").unwrap();
            t.add(
                Arc::clone(&link),
                Request::one(
                    Direction::Upload,
                    source.display().to_string(),
                    "/remote",
                    OnConflict::Replace,
                ),
            );
        }
        assert_eq!(t.jobs().len(), 512);
        std::fs::File::open(&probe).expect("the waiting queue must leave descriptors available");
    }

    fn entry(modified: Option<i64>) -> Entry {
        Entry {
            name: "x".into(),
            garbled: false,
            kind: Kind::File,
            link_dir: false,
            link_target: None,
            size: 1,
            modified,
            mode: None,
            owner: None,
            group: None,
        }
    }

    fn item(modified: Option<i64>) -> Item {
        Item {
            top: 0,
            rel: String::new(),
            dir: false,
            size: 1,
            modified,
            mode: None,
        }
    }

    #[test]
    fn conflict_choices() {
        let theirs = entry(Some(100));
        assert!(!keep_existing(
            OnConflict::Replace,
            &theirs,
            &item(Some(50))
        ));
        assert!(keep_existing(OnConflict::Skip, &theirs, &item(Some(500))));
        assert!(!keep_existing(OnConflict::Newer, &theirs, &item(Some(101))));
        assert!(keep_existing(OnConflict::Newer, &theirs, &item(Some(100))));
        // Without dates, "newer" cannot be told: nothing is replaced.
        assert!(keep_existing(
            OnConflict::Newer,
            &entry(None),
            &item(Some(1))
        ));
    }

    /// Items finish out of order; a resumed job starts after the first
    /// unfinished one and leaves out those finished after it.
    #[test]
    fn items_finish_out_of_order() {
        let (mut next, mut ahead) = (0, BTreeSet::new());
        for i in [2, 1, 4] {
            mark_finished(&mut next, &mut ahead, i);
        }
        assert_eq!((next, ahead.len()), (0, 3));
        mark_finished(&mut next, &mut ahead, 0);
        assert_eq!((next, ahead), (3, BTreeSet::from([4])));
        let mut ahead = BTreeSet::from([4]);
        mark_finished(&mut next, &mut ahead, 3);
        assert_eq!((next, ahead.is_empty()), (5, true));
    }

    /// Small files go together; a big one goes alone until the speed says
    /// the server takes more.
    #[test]
    fn what_goes_along() {
        let now = Instant::now();
        let pace = Mutex::new(Pace::new(now));
        let in_a_second = |bytes| {
            let mut pace = Pace::new(now.checked_sub(Duration::from_secs(1)).unwrap());
            pace.answered(now, bytes);
            pace
        };
        let mut flow = Flow {
            dirs: HashMap::new(),
            out: HashSet::new(),
            copied: false,
            refused: Vec::new(),
            weight: 0,
            pace: &pace,
            browsed: &|| None,
        };
        let small = 4 << 10;
        let big = pipe::START_WINDOW;
        assert!(flow.room(0, big));
        flow.weight = 7 * small;
        assert!(flow.room(7, small));
        assert!(!flow.room(FILES_AT_ONCE, small));
        // A big file in flight, and nothing measured yet.
        flow.weight = big;
        assert!(!flow.room(1, small));
        // 10 MiB in a second: room for two seconds of it, 20 MiB.
        *lock(&pace) = in_a_second(10 << 20);
        assert!(flow.room(1, big));
        // 50 KiB in a second: one big file at a time, small ones together.
        *lock(&pace) = in_a_second(50 << 10);
        assert!(!flow.room(1, big));
        assert!(flow.room(0, big));
        flow.weight = 7 * small;
        assert!(flow.room(7, small));
        // With somebody browsing, a quarter of a second of what it does.
        *lock(&pace) = in_a_second(10 << 20);
        flow.weight = 2 * big;
        assert!(flow.room(2, big));
        flow.browsed = &|| Some(Duration::ZERO);
        assert!(!flow.room(2, big));
        assert!(flow.room(2, small));
    }
}
