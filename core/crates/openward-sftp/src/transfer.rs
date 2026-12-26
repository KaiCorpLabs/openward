//! The transfer queue. Each job copies a file or a folder one way; a few
//! run at once, the rest wait their turn.
//!
//! A file is written under a `.part` name ([`part_path`]) and renamed when
//! its size checks out, so the real name never holds half a file. A job
//! that stops (paused, or the connection dropped) keeps that `.part` and
//! the files it finished; resuming, or copying the same file again later,
//! goes on from where it was. The part's name says which file it is a copy
//! of, as it was then (its path, size and date): a part of anything else (a
//! browser's `name.part`, an older version of the file) is never resumed
//! nor deleted. An upload goes on from what the server had answered for: a
//! part can be longer, and have holes there. Of a part that another job left
//! that is not known, and the last [`RESUME_OVERLAP`] bytes are written
//! again. Copies keep the date the file had.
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
//! which is not followed, and what is no file: a device, a pipe. What is wrong with the job (the
//! connection, the disk, the folder chosen to copy into) fails it, and so
//! does anything wrong with the very file or folder it was asked to copy.
//! A link is never followed out of the folder being copied (SF-5).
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
//! The UI asks for [`Transfers::jobs`] as often as it repaints; nothing is
//! pushed to it.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use tokio::runtime::Handle;
use tokio::task::JoinHandle;

use crate::entry::{Entry, Kind};
use crate::flight::InFlight;
use crate::modes::Kept;
use crate::open::Open;
use crate::pipe::{Copying, Pace};
use crate::remote::Remote;
use crate::transfer_local::{LocalId, LocalRoot};
use crate::{Error, Result, join, local, pipe};

mod folders;
mod names;

use folders::{Directories, DirectoryDest, Folder};
pub use names::{PART, part_path};
use names::{local_join, namable, numbered, parent_rel, part_name, rel_join};

/// Jobs running at once.
const PARALLEL: usize = 2;
/// Files (and folders) of one job being copied at once.
pub const FILES_AT_ONCE: usize = 8;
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
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OnConflict {
    Replace,
    /// Leave it. A folder is skipped whole.
    Skip,
    /// Replace only files older than the one copied.
    Newer,
    /// Copy under a free name: `name (1).ext`.
    KeepBoth,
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

/// Where a job reaches the server: the SFTP session of a connection, which
/// is replaced when the connection comes back.
pub struct Link {
    label: String,
    remote: Mutex<Option<Connection>>,
}

/// The session, and whatever must live as long as it (the SSH connection
/// it runs on).
type Connection = (Arc<Remote>, Option<Arc<dyn std::any::Any + Send + Sync>>);

impl Link {
    pub fn new(label: impl Into<String>) -> Arc<Self> {
        Arc::new(Self {
            label: label.into(),
            remote: Mutex::new(None),
        })
    }

    pub fn label(&self) -> &str {
        &self.label
    }

    pub fn get(&self) -> Option<Arc<Remote>> {
        lock(&self.remote).as_ref().map(|(r, _)| Arc::clone(r))
    }

    pub fn set(&self, remote: Option<Arc<Remote>>) {
        *lock(&self.remote) = remote.map(|r| (r, None));
    }

    /// Sets the session and keeps `keep` (its connection) alive with it.
    pub fn set_kept(&self, remote: Arc<Remote>, keep: Arc<dyn std::any::Any + Send + Sync>) {
        *lock(&self.remote) = Some((remote, Some(keep)));
    }

    /// The value keeping the current remote alive, when it has this type.
    pub fn kept<T: std::any::Any + Send + Sync>(&self) -> Option<Arc<T>> {
        let keep = lock(&self.remote).as_ref()?.1.as_ref().map(Arc::clone)?;
        keep.downcast().ok()
    }
}

/// A name the copy would take that the destination already has.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Conflict {
    pub source: String,
    /// What is copied.
    pub ours: Entry,
    /// What is there now.
    pub theirs: Entry,
}

/// Which of `sources` already exist in `dest_dir`, for the UI to ask about
/// before queueing them.
pub async fn conflicts(
    remote: &Remote,
    direction: Direction,
    sources: &[String],
    dest_dir: &str,
) -> Result<Vec<Conflict>> {
    let mut out = Vec::new();
    for source in sources {
        let (ours, theirs) = match direction {
            Direction::Upload => {
                let path = Path::new(source);
                let Some(ours) = local::stat(path)? else {
                    continue;
                };
                let theirs = remote.stat(&join(dest_dir, &ours.name)).await?;
                (ours, theirs)
            }
            Direction::Download => {
                let Some(ours) = remote.stat(source).await? else {
                    continue;
                };
                let name = crate::file_name(source);
                let root = LocalRoot::destination(Path::new(dest_dir))?;
                let theirs = root.lstat(&local_join(Path::new(""), name)?)?;
                (ours, theirs)
            }
        };
        if let Some(theirs) = theirs {
            out.push(Conflict {
                source: source.clone(),
                ours,
                theirs,
            });
        }
    }
    Ok(out)
}

#[derive(Clone, Debug)]
pub struct Request {
    pub direction: Direction,
    /// A file or folder: a local path to upload, or a remote one to
    /// download.
    pub source: String,
    /// The folder it goes into: remote for uploads, local for downloads.
    pub dest_dir: String,
    pub on_conflict: OnConflict,
}

#[derive(Clone, Debug, PartialEq)]
pub struct JobView {
    pub id: u64,
    pub direction: Direction,
    /// The file or folder's name.
    pub name: String,
    pub source: String,
    pub dest_dir: String,
    /// The connection's label.
    pub host: String,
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
    pub error: Option<Error>,
    /// Seconds since the epoch when it ended (done, failed, cancelled).
    pub ended_at: Option<u64>,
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

/// One file or folder of a job, relative to the job's own (`""` is the
/// copied item itself).
#[derive(Clone, Debug)]
struct Item {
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

/// The `.part` being written, to delete when the job is cancelled.
#[derive(Clone)]
enum Part {
    Remote {
        path: String,
        /// Up to where the server answered for all of it.
        confirmed: Arc<AtomicU64>,
    },
    /// Below the folder the job downloads to.
    Local(PathBuf),
}

impl Part {
    /// Whether it is the same file.
    fn is(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Remote { path: a, .. }, Self::Remote { path: b, .. }) => a == b,
            (Self::Local(a), Self::Local(b)) => a == b,
            _ => false,
        }
    }
}

struct Job {
    view: JobView,
    request: Request,
    link: Arc<Link>,
    /// Its file or folder here, while it runs or is paused: held, each takes
    /// a descriptor, and there may be hundreds of failed jobs.
    local: Option<Arc<LocalRoot>>,
    /// Which one it is, since it first ran.
    local_id: Option<LocalId>,
    items: Option<Arc<Vec<Item>>>,
    /// The first item not finished.
    next: usize,
    /// Items after `next` already finished: they finish out of order.
    ahead: BTreeSet<usize>,
    /// The bytes of the finished items that were not those listed: none, of
    /// what was left out.
    sizes: BTreeMap<usize, u64>,
    /// The name it takes at the destination (another with `KeepBoth`).
    dest_name: Option<String>,
    /// Bytes done, updated while running.
    progress: Arc<AtomicU64>,
    /// The `.part` each item being copied writes, by item.
    parts: BTreeMap<usize, Part>,
    /// Those of a copy of the same thing that is off the list, for this one
    /// to go on from, or to delete.
    left: Vec<Part>,
    /// The server's files being written over where they are, by item: from
    /// before they are emptied until they are whole.
    over: BTreeMap<usize, String>,
    directories: Arc<Directories>,
    task: Option<JoinHandle<()>>,
    sample: Option<(Instant, u64)>,
}

struct Inner {
    runtime: Handle,
    jobs: Mutex<Vec<Job>>,
    next_id: AtomicU64,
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
        Self {
            inner: Arc::new(Inner {
                runtime,
                jobs: Mutex::new(Vec::new()),
                next_id: AtomicU64::new(1),
            }),
        }
    }

    /// Queues a copy; it starts when there is room.
    pub fn add(&self, link: Arc<Link>, request: Request) -> u64 {
        let id = self.inner.next_id.fetch_add(1, Ordering::Relaxed);
        let name = match request.direction {
            Direction::Upload => Path::new(&request.source)
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_else(|| request.source.clone()),
            Direction::Download => crate::file_name(&request.source).to_owned(),
        };
        let view = JobView {
            id,
            direction: request.direction,
            name,
            source: request.source.clone(),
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
            error: None,
            ended_at: None,
        };
        lock(&self.inner.jobs).push(Job {
            view,
            request,
            link,
            local: None,
            local_id: None,
            items: None,
            next: 0,
            ahead: BTreeSet::new(),
            sizes: BTreeMap::new(),
            dest_name: None,
            progress: Arc::new(AtomicU64::new(0)),
            parts: BTreeMap::new(),
            left: Vec::new(),
            over: BTreeMap::new(),
            directories: Arc::new(Directories::default()),
            task: None,
            sample: None,
        });
        pump(&self.inner);
        id
    }

    /// Every job, oldest first, with its progress now.
    pub fn jobs(&self) -> Vec<JobView> {
        let now = Instant::now();
        let mut jobs = lock(&self.inner.jobs);
        jobs.iter_mut()
            .map(|j| {
                let done = j.progress.load(Ordering::Relaxed);
                j.view.done = done;
                if j.view.state == JobState::Running {
                    match j.sample {
                        Some((at, before)) if now - at >= Duration::from_millis(500) => {
                            let rate =
                                (done.saturating_sub(before)) as f64 / (now - at).as_secs_f64();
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
                j.view.clone()
            })
            .collect()
    }

    /// Jobs that would lose something if the app ended: those moving,
    /// waiting or paused, as the queue goes with it, and those that failed
    /// knowing which file they left half written on the server.
    pub fn at_stake(&self) -> usize {
        lock(&self.inner.jobs)
            .iter()
            .filter(|j| match j.view.state {
                JobState::Queued | JobState::Running | JobState::Paused => true,
                JobState::Failed => !j.over.is_empty(),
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

    /// Stops a job, keeping what it has done.
    pub fn pause(&self, id: u64) {
        let mut jobs = lock(&self.inner.jobs);
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && matches!(j.view.state, JobState::Running | JobState::Queued)
        {
            // Kept: a cancel waits for it to have stopped.
            if let Some(t) = &j.task {
                t.abort();
            }
            j.view.state = JobState::Paused;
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
            j.view.state = JobState::Queued;
            j.view.error = None;
            j.view.ended_at = None;
        }
        drop(jobs);
        pump(&self.inner);
    }

    /// Stops a job for good, deleting the `.part`s it was writing. What it
    /// finished stays, and the folders it made end as open as their sources.
    pub fn cancel(&self, id: u64) {
        let mut jobs = lock(&self.inner.jobs);
        let parts = parts_to_delete(&mut jobs, id);
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && !j.view.state.finished()
        {
            let task = j.task.take();
            if let Some(t) = &task {
                t.abort();
            }
            j.view.state = JobState::Cancelled;
            let (local, again) = (j.local.take(), j.local_again());
            let directories = std::mem::take(&mut j.directories);
            j.view.ended_at = Some(now_secs());
            j.parts.clear();
            j.left.clear();
            if !parts.is_empty() || !directories.is_empty() {
                let link = Arc::clone(&j.link);
                self.inner.runtime.spawn(async move {
                    // Once the job has stopped: nothing it had under way
                    // makes a part after it was deleted, nor a folder.
                    if let Some(t) = task {
                        let _ = t.await;
                    }
                    directories.settled().await;
                    let local = local.or_else(|| again.take().ok().map(Arc::new));
                    // The parts first: a folder may end closed to writing.
                    for part in parts {
                        delete_part(&link, local.as_deref(), part).await;
                    }
                    let remote = link.get();
                    (directories.open_up(remote.as_deref(), local.as_deref())).await;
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
    /// else says which.
    pub fn clear_failed(&self) {
        let ids: Vec<u64> = lock(&self.inner.jobs)
            .iter()
            .filter(|j| j.view.state == JobState::Failed && j.over.is_empty())
            .map(|j| j.view.id)
            .collect();
        for id in ids {
            self.remove(id);
        }
    }

    /// Pauses every running or waiting job.
    pub fn pause_all(&self) {
        let ids: Vec<u64> = lock(&self.inner.jobs)
            .iter()
            .filter(|j| matches!(j.view.state, JobState::Running | JobState::Queued))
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

impl Job {
    fn local_again(&self) -> LocalAgain {
        LocalAgain {
            request: self.request.clone(),
            was: self.local_id,
            loosely: self.directories.without_modes(),
            parts: (self.parts.values())
                .filter_map(|part| match part {
                    Part::Local(path) => Some(path.clone()),
                    Part::Remote { .. } => None,
                })
                .collect(),
        }
    }

    /// Whether it has `part`, which is one of `other`'s: of a folder and of a
    /// file in it, the same one is not at the same place below each.
    fn has(&self, part: &Part, other: &Self) -> bool {
        let here = |job: &Self, rel: &Path| Path::new(&job.request.dest_dir).join(rel);
        let mut mine = self.parts.values().chain(&self.left);
        mine.any(|mine| match (mine, part) {
            (Part::Local(a), Part::Local(b)) => here(self, a) == here(other, b),
            _ => mine.is(part) && Arc::ptr_eq(&self.link, &other.link),
        })
    }

    /// Whether it copies the same thing to the same place as `other`.
    fn repeats(&self, other: &Self) -> bool {
        let (a, b) = (&self.request, &other.request);
        Arc::ptr_eq(&self.link, &other.link)
            && (a.direction, &a.source, &a.dest_dir) == (b.direction, &b.source, &b.dest_dir)
    }
}

/// The parts that go with job `id`, which ends. A file copied again goes on from the part
/// of the copy that failed: one that another job not finished has stays, and
/// one that a copy of the same thing has not come to yet (it may be waiting)
/// is left to it.
fn parts_to_delete(jobs: &mut [Job], id: u64) -> Vec<Part> {
    let Some(at) = jobs.iter().position(|j| j.view.id == id) else {
        return Vec::new();
    };
    let job = &jobs[at];
    let mut parts: Vec<Part> = job.parts.values().chain(&job.left).cloned().collect();
    parts.retain(|part| {
        let job = &jobs[at];
        let goes_on = |j: &Job| j.view.id != id && !j.view.state.finished();
        if jobs.iter().any(|j| goes_on(j) && j.has(part, job)) {
            return false;
        }
        let Some(next) = jobs.iter().position(|j| goes_on(j) && j.repeats(job)) else {
            return true;
        };
        jobs[next].left.push(part.clone());
        false
    });
    parts
}

/// What it takes to hold a job's file or folder here, the first time or
/// again.
struct LocalAgain {
    request: Request,
    was: Option<LocalId>,
    /// Its disk may have given it another number since.
    loosely: bool,
    /// What the job was writing in it.
    parts: Vec<PathBuf>,
}

impl LocalAgain {
    /// Fails if another has its path now.
    fn take(self) -> Result<LocalRoot> {
        let root = match self.request.direction {
            Direction::Upload => LocalRoot::source(Path::new(&self.request.source)),
            Direction::Download => LocalRoot::destination(Path::new(&self.request.dest_dir)),
        }?;
        match self.was {
            Some(was) => root.if_still(&was, self.loosely, &self.parts),
            None => Ok(root),
        }
    }
}

/// Deletes a part, of a download's in `local`.
async fn delete_part(link: &Link, local: Option<&LocalRoot>, part: Part) {
    match part {
        Part::Remote { path, .. } => {
            if let Some(remote) = link.get() {
                let _ = remote.remove_file(&path).await;
            }
        }
        Part::Local(path) => {
            if let Some(root) = local {
                let _ = root.remove_part(&path);
            }
        }
    }
}

/// Starts waiting jobs while there is room.
fn pump(inner: &Arc<Inner>) {
    let mut jobs = lock(&inner.jobs);
    let mut running = jobs
        .iter()
        .filter(|j| j.view.state == JobState::Running)
        .count();
    for j in jobs.iter_mut() {
        if running >= PARALLEL {
            break;
        }
        if j.view.state != JobState::Queued {
            continue;
        }
        j.view.state = JobState::Running;
        let (id, task_inner) = (j.view.id, Arc::clone(inner));
        let task = inner.runtime.spawn(async move {
            let result = run(&task_inner, id).await;
            finish(&task_inner, id, result);
        });
        j.task = Some(task);
        running += 1;
    }
}

fn finish(inner: &Arc<Inner>, id: u64, result: Result<()>) {
    {
        let mut jobs = lock(&inner.jobs);
        let running = (jobs.iter()).any(|j| j.view.id == id && j.view.state == JobState::Running);
        let unused = if running && result.is_ok() {
            parts_to_delete(&mut jobs, id)
        } else {
            Vec::new()
        };
        if let Some(j) = jobs.iter_mut().find(|j| j.view.id == id)
            && running
        {
            j.task = None;
            j.view.ended_at = Some(now_secs());
            match result {
                Ok(()) => {
                    j.view.state = JobState::Done;
                    j.parts.clear();
                    j.left.clear();
                    let (link, local) = (Arc::clone(&j.link), j.local.take());
                    // Left to it, and it had no use for them.
                    if !unused.is_empty() {
                        inner.runtime.spawn(async move {
                            for part in unused {
                                delete_part(&link, local.as_deref(), part).await;
                            }
                        });
                    }
                    j.directories = Arc::new(Directories::default());
                }
                Err(e) => {
                    j.view.state = JobState::Failed;
                    j.view.error = Some(e);
                    j.local = None;
                }
            }
        }
    }
    pump(inner);
}

/// What `run` needs of a job, taken under the lock.
struct Snapshot {
    request: Request,
    link: Arc<Link>,
    local: Option<Arc<LocalRoot>>,
    local_again: LocalAgain,
    items: Option<Arc<Vec<Item>>>,
    next: usize,
    ahead: BTreeSet<usize>,
    sizes: BTreeMap<usize, u64>,
    dest_name: Option<String>,
    progress: Arc<AtomicU64>,
    directories: Arc<Directories>,
}

fn with_job<T>(inner: &Inner, id: u64, f: impl FnOnce(&mut Job) -> T) -> Option<T> {
    lock(&inner.jobs)
        .iter_mut()
        .find(|j| j.view.id == id)
        .map(f)
}

async fn run(inner: &Arc<Inner>, id: u64) -> Result<()> {
    let Some(s) = with_job(inner, id, |j| Snapshot {
        request: j.request.clone(),
        link: Arc::clone(&j.link),
        local: j.local.clone(),
        local_again: j.local_again(),
        items: j.items.clone(),
        next: j.next,
        ahead: j.ahead.clone(),
        sizes: j.sizes.clone(),
        dest_name: j.dest_name.clone(),
        progress: Arc::clone(&j.progress),
        directories: Arc::clone(&j.directories),
    }) else {
        return Ok(());
    };
    let remote = s.link.get().ok_or(Error::Lost)?;
    let req = &s.request;
    let up = req.direction == Direction::Upload;
    // Waiting jobs consume no local descriptors. One acquires its authority
    // when it first runs, retains it through a pause, and once it has failed
    // acquires it again, if it is still there to acquire. An unsuccessful
    // acquisition is not cached, so retry can recover.
    let local = match s.local {
        Some(local) => local,
        None => {
            let local = Arc::new(s.local_again.take()?);
            let id_now = local.id()?;
            with_job(inner, id, |j| {
                if j.view.state.finished() {
                    return None;
                }
                // Its disk may call it something else than before.
                j.local_id = Some(id_now);
                Some(Arc::clone(j.local.get_or_insert(local)))
            })
            .flatten()
            .ok_or_else(|| Error::Other("stopped".into()))?
        }
    };

    let items = match s.items {
        Some(items) => items,
        None => {
            let (items, left_out) = expand(&remote, req, Arc::clone(&local)).await?;
            let items = Arc::new(items);
            let files = items.iter().filter(|i| !i.dir).count() as u32;
            let total = items.iter().map(|i| i.size).sum();
            with_job(inner, id, |j| {
                j.items = Some(Arc::clone(&items));
                j.view.is_dir = items.first().is_some_and(|i| i.dir);
                j.view.files = files;
                j.view.total = total;
                j.view.uncopied = 0;
                j.view.uncopied_why.clear();
                left_out.into_iter().for_each(|e| j.view.leave_out(e));
            });
            items
        }
    };

    let dest_name = match s.dest_name {
        Some(name) => name,
        None => {
            let name = with_job(inner, id, |j| j.view.name.clone()).unwrap_or_default();
            let top_dir = items.first().is_some_and(|i| i.dir);
            let exists = dest_exists(&remote, up, &req.dest_dir, &name, &local).await?;
            let reserve = |name: &str| reserve(inner, id, name);
            let name = match (exists, req.on_conflict) {
                (_, OnConflict::KeepBoth) if exists || !reserve(&name) => {
                    free_name(&remote, up, &req.dest_dir, &name, top_dir, &local, reserve).await?
                }
                (true, OnConflict::Skip) if top_dir => {
                    let files = items.iter().filter(|i| !i.dir).count() as u32;
                    with_job(inner, id, |j| {
                        j.view.skipped = files;
                        // None of it was to be copied.
                        j.view.uncopied = 0;
                        j.view.uncopied_why.clear();
                        j.next = items.len();
                        j.ahead.clear();
                    });
                    s.progress
                        .store(items.iter().map(|i| i.size).sum(), Ordering::Relaxed);
                    return Ok(());
                }
                _ => name,
            };
            with_job(inner, id, |j| j.dest_name = Some(name.clone()));
            name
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
        remote: &remote,
        local: &local,
        req,
        dest_name: &dest_name,
        progress: &s.progress,
        pace: &pace,
        directories: &s.directories,
    };
    let mut flight = InFlight::default();
    let mut flow = Flow {
        dirs: HashMap::new(),
        out: HashSet::new(),
        weight: 0,
        pace: &pace,
    };
    // Every name in lower case, to tell twins: names that a server, or
    // this machine, may take for the same.
    let mut names = HashSet::new();
    for (i, item) in items.iter().enumerate() {
        if finished(i) {
            continue;
        }
        let twin = !names.insert(item.rel.to_lowercase());
        let parent = parent_rel(&item.rel);
        // Room for it, the folder it goes in, and for a twin, all before
        // it finished.
        while !flow.room(flight.len(), weight(item))
            || (twin && flight.len() > 0)
            || parent.is_some_and(|p| flow.dirs.get(p) == Some(&None))
        {
            let (k, done) = flight.next().await.expect("items in flight");
            job.settle(k, &items, done?, &mut flow);
        }
        if flow.out.contains(&i) {
            continue;
        }
        let fresh = !twin && parent.is_some_and(|p| flow.dirs.get(p) == Some(&Some(true)));
        if item.dir {
            flow.dirs.insert(&item.rel, None);
        }
        flow.weight += weight(item);
        flight.push(async move { (i, job.copy(i, item, fresh).await) });
    }
    while let Some((k, done)) = flight.next().await {
        job.settle(k, &items, done?, &mut flow);
    }
    let note = |note| {
        with_job(inner, id, |j| j.view.note(note));
    };
    s.directories.finish(&remote, &local, note).await
}

/// What a run keeps while it hands out its items.
struct Flow<'a> {
    /// The folders this run started: `None` while being made, then whether
    /// it made them (so that they hold only what the job puts there).
    dirs: HashMap<&'a str, Option<bool>>,
    /// The items below a folder this run left out: they go with it.
    out: HashSet<usize>,
    /// What the items in flight may have on their way at once.
    weight: u64,
    /// How fast this run goes.
    pace: &'a Mutex<Pace>,
}

impl Flow<'_> {
    /// Whether one more item that may have `weight` bytes on its way goes
    /// along with the `in_flight` ones. Together they have no more on their
    /// way than one file would (its window: about two seconds' worth at the
    /// speed measured lately), so a slow server is not given much more than
    /// it answers. Alone, any item goes.
    fn room(&self, in_flight: usize, weight: u64) -> bool {
        let budget = lock(self.pace).window(Instant::now());
        in_flight == 0 || (in_flight < FILES_AT_ONCE && self.weight + weight <= budget)
    }
}

/// What an item may have on its way at once: a file starts with as much
/// as its first window.
fn weight(item: &Item) -> u64 {
    item.size.min(pipe::START_WINDOW)
}

/// What became of an item.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Done {
    /// A folder; `made` if this run made it.
    Dir { made: bool, note: Option<Note> },
    /// Left as it was, by the conflict choice.
    Skipped,
    /// Copied, with `size` bytes as it was then (in the progress already);
    /// `there` is where it is now, if that is on the server.
    Copied {
        size: u64,
        there: Option<String>,
        notes: Vec<Note>,
    },
    /// It cannot be copied, and the rest goes on without it.
    LeftOut(Error),
}

/// Why an item was not copied.
#[derive(Debug)]
enum Fault {
    /// Something of its own: in a folder, the rest goes on without it.
    Item(Error),
    /// The job's.
    Job(Error),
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

    /// From writing the copy of `source`. That a file cannot be written is
    /// the job's; that its name cannot be there, or that a link would take
    /// it out of the folder chosen, is its own.
    fn dest(e: Error, source: &str) -> Self {
        match e {
            Error::BadName(_) => Self::Item(Error::BadName(source.to_owned())),
            Error::Outside(_) => Self::Item(e),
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
    inner: &'a Inner,
    id: u64,
    remote: &'a Arc<Remote>,
    local: &'a Arc<LocalRoot>,
    req: &'a Request,
    dest_name: &'a str,
    progress: &'a AtomicU64,
    pace: &'a Mutex<Pace>,
    directories: &'a Arc<Directories>,
}

impl JobRun<'_> {
    async fn directory(
        &self,
        i: usize,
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
                let local = Arc::clone(self.local);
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

    /// Copies item `i`; `fresh` if it goes in a folder this run made and
    /// has no twin.
    async fn copy(&self, i: usize, item: &Item, fresh: bool) -> Result<Done> {
        let rel = item.rel.as_str();
        let done = if self.req.direction == Direction::Upload {
            let src = local_join(Path::new(""), rel)?;
            let dest = join(&self.req.dest_dir, &rel_join(self.dest_name, rel));
            self.upload(i, item, &src, &dest, fresh).await
        } else {
            let src = rel_join(&self.req.source, rel);
            let dest = local_join(Path::new(""), &rel_join(self.dest_name, rel))?;
            self.download(i, item, &src, &dest).await
        };
        match done {
            Ok(done) => Ok(done),
            // Only of something in a folder: what was asked for is the job.
            Err(Fault::Item(e)) if !rel.is_empty() => Ok(Done::LeftOut(e)),
            Err(Fault::Item(e) | Fault::Job(e)) => Err(e),
        }
    }

    /// Counts item `i` as finished: in the job's bytes, its files and where
    /// to go on from. A folder left out takes with it all it holds, none of
    /// it started yet.
    fn settle<'a>(&self, i: usize, items: &'a [Item], done: Done, flow: &mut Flow<'a>) {
        let item = &items[i];
        flow.weight -= weight(item);
        let copied = matches!(done, Done::Copied { .. });
        let there = match &done {
            Done::Copied { there, .. } => there.clone(),
            _ => None,
        };
        // What has other bytes than those listed, and how many.
        let mut sizes = Vec::new();
        let mut below = Vec::new();
        match done {
            Done::Dir { made, .. } => {
                flow.dirs.insert(&item.rel, Some(made));
            }
            Done::LeftOut(_) => {
                if item.dir {
                    flow.dirs.insert(&item.rel, Some(false));
                    let inside = format!("{}/", item.rel);
                    below.extend(
                        (i + 1..items.len()).filter(|&k| items[k].rel.starts_with(&inside)),
                    );
                    flow.out.extend(&below);
                }
                sizes.extend(below.iter().chain([&i]).map(|&k| (k, 0)));
            }
            // It was there already.
            Done::Skipped => {
                self.progress.fetch_add(item.size, Ordering::Relaxed);
            }
            Done::Copied { size, .. } => sizes.push((i, size)),
        }
        let whole = with_job(self.inner, self.id, |j| {
            let part = j.parts.remove(&i);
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
                Done::Copied { notes, .. } => {
                    j.over.remove(&i);
                    j.view.files_done += 1;
                    notes.into_iter().for_each(|n| j.view.note(n));
                }
                Done::Skipped => j.view.skipped += 1,
                Done::Dir { note, .. } => note.into_iter().for_each(|n| j.view.note(n)),
                Done::LeftOut(why) => j.view.leave_out(why),
            }
            // What an earlier run of the job wrote of it, if it did: nothing
            // will go on from there.
            if let Some(part) = part.filter(|_| !copied) {
                let (link, local) = (Arc::clone(&j.link), Arc::clone(self.local));
                (self.inner.runtime)
                    .spawn(async move { delete_part(&link, Some(&local), part).await });
            }
            there.map(|there| (Arc::clone(&j.link), there))
        });
        if let Some((link, there)) = whole.flatten() {
            whole_at(self.inner, &link, &there);
        }
    }

    /// Notes the `.part` item `i` is about to write, for a cancel to
    /// delete. Returns the one an earlier run of the job wrote, if it is the
    /// same; one of what the source was then is deleted. Fails if the job
    /// stopped meanwhile: no part is made that a cancel did not see.
    async fn hold(&self, i: usize, part: Part) -> Result<Option<Part>> {
        let before = with_job(self.inner, self.id, |j| {
            (j.view.state == JobState::Running).then(|| j.parts.insert(i, part.clone()))
        });
        let before = before
            .flatten()
            .ok_or_else(|| Error::Other("stopped".into()))?;
        match before {
            Some(old) if !old.is(&part) => {
                let link = with_job(self.inner, self.id, |j| Arc::clone(&j.link));
                if let Some(link) = link {
                    delete_part(&link, Some(self.local), old).await;
                }
                Ok(None)
            }
            before => Ok(before),
        }
    }

    /// Whether `item` is a file with a name that was free when it was chosen,
    /// to keep what there was: what has come to have it since stays too.
    fn keeps_both(&self, item: &Item) -> bool {
        self.req.on_conflict == OnConflict::KeepBoth && item.rel.is_empty() && !item.dir
    }

    /// Another name for a whole copy that [keeps both](Self::keeps_both), if
    /// its own is not free any more.
    async fn name_now(&self, item: &Item) -> Result<Option<String>> {
        let (remote, local, dir) = (self.remote, self.local, &self.req.dest_dir);
        let up = self.req.direction == Direction::Upload;
        if !self.keeps_both(item) || !dest_exists(remote, up, dir, self.dest_name, local).await? {
            return Ok(None);
        }
        let name = with_job(self.inner, self.id, |j| j.view.name.clone()).unwrap_or_default();
        let reserve = |name: &str| reserve(self.inner, self.id, name);
        let free = free_name(remote, up, dir, &name, false, local, reserve).await?;
        Ok(Some(free))
    }

    /// Notes that item `i` is about to be written over `dest` where it is;
    /// whether an earlier run had begun to. Fails if the job stopped
    /// meanwhile.
    fn hold_over(&self, i: usize, dest: &str) -> Result<bool> {
        with_job(self.inner, self.id, |j| {
            (j.view.state == JobState::Running).then(|| j.over.insert(i, dest.to_owned()).is_some())
        })
        .flatten()
        .ok_or_else(|| Error::Other("stopped".into()))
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

/// The files and folders a request copies, the item itself first; and what
/// of a folder cannot be copied, and why.
async fn expand(
    remote: &Remote,
    req: &Request,
    local: Arc<LocalRoot>,
) -> Result<(Vec<Item>, Vec<Error>)> {
    let item = |rel: String, e: &Entry| Item {
        rel,
        dir: e.kind == Kind::Dir,
        size: if e.kind == Kind::Dir { 0 } else { e.size },
        modified: e.modified,
        mode: e.mode,
    };
    match req.direction {
        Direction::Upload => {
            // A big folder takes a while to walk: off the runtime's threads,
            // which every connection shares.
            let walked = tokio::task::spawn_blocking(move || {
                let top = local.top()?;
                let below = (top.kind == Kind::Dir).then(|| local.walk());
                Ok::<_, Error>((top, below.transpose()?))
            })
            .await
            .map_err(|e| Error::Other(e.to_string()))??;
            let (top, below) = walked;
            let mut items = vec![item(String::new(), &top)];
            let Some(below) = below else {
                return Ok((items, Vec::new()));
            };
            for (rel, e) in below.found {
                let rel = rel
                    .components()
                    .map(|c| c.as_os_str().to_string_lossy())
                    .collect::<Vec<_>>()
                    .join("/");
                items.push(item(rel, &e));
            }
            Ok((items, below.left_out))
        }
        Direction::Download => {
            let top = remote
                .stat(&req.source)
                .await?
                .ok_or_else(|| Error::NotFound(req.source.clone()).of_listed())?;
            let mut items = vec![item(String::new(), &top)];
            let mut left_out = Vec::new();
            if top.kind == Kind::Dir {
                let walked = remote.walk(&req.source).await?;
                left_out = walked.left_out;
                for (rel, e) in namable(&req.source, walked.found, cfg!(windows), &mut left_out) {
                    items.push(item(rel, &e));
                }
            }
            Ok((items, left_out))
        }
    }
}

async fn dest_exists(
    remote: &Remote,
    up: bool,
    dir: &str,
    name: &str,
    local: &LocalRoot,
) -> Result<bool> {
    if up {
        Ok(remote.lstat(&join(dir, name)).await?.is_some())
    } else {
        local.exists(&local_join(Path::new(""), name)?)
    }
}

/// `name (1).ext`, `name (2).ext`… whichever is free and `reserve` gives;
/// `is_dir` if it is a folder's.
async fn free_name(
    remote: &Remote,
    up: bool,
    dir: &str,
    name: &str,
    is_dir: bool,
    local: &LocalRoot,
    reserve: impl Fn(&str) -> bool,
) -> Result<String> {
    for n in 1.. {
        let candidate = numbered(name, is_dir, n);
        if !dest_exists(remote, up, dir, &candidate, local).await? && reserve(&candidate) {
            return Ok(candidate);
        }
    }
    unreachable!("some name is free")
}

/// Keeps `name` at its destination for job `id`, unless another not finished
/// is copying something else to it: until that one is whole, nothing there
/// says so. A copy of the same thing shares it, to go on from its part.
fn reserve(inner: &Inner, id: u64, name: &str) -> bool {
    let mut jobs = lock(&inner.jobs);
    let Some(at) = jobs.iter().position(|j| j.view.id == id) else {
        return true;
    };
    let job = &jobs[at];
    let up = job.request.direction == Direction::Upload;
    let taken = jobs.iter().any(|other| {
        let same_server = Arc::ptr_eq(&other.link, &job.link);
        // What is downloaded goes to this machine, whichever server it is in.
        let same_folder = other.request.direction == job.request.direction
            && other.request.dest_dir == job.request.dest_dir
            && (same_server || !up);
        let same_source = other.request.source == job.request.source && (same_server || up);
        // Where case tells no names apart, two that differ in it are one.
        let has_it = (other.dest_name.as_deref())
            .is_some_and(|theirs| theirs.to_lowercase() == name.to_lowercase());
        !other.view.state.finished() && same_folder && !same_source && has_it
    });
    if !taken {
        jobs[at].dest_name = Some(name.to_owned());
    }
    !taken
}

/// Whether `existing` stays, by the conflict choice.
fn keep_existing(on_conflict: OnConflict, existing: &Entry, item: &Item) -> bool {
    match on_conflict {
        OnConflict::Skip => true,
        OnConflict::Newer if existing.kind == Kind::Link => true,
        OnConflict::Newer => match (item.modified, existing.modified) {
            (Some(ours), Some(theirs)) => ours <= theirs,
            _ => true,
        },
        OnConflict::Replace | OnConflict::KeepBoth => false,
    }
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
        src: &Path,
        dest: &str,
        fresh: bool,
    ) -> std::result::Result<Done, Fault> {
        let remote = self.remote;
        let name = self.local.display(src).display().to_string();
        let to_dest = |e| Fault::dest(e, &name);
        if item.dir {
            let source = if src.as_os_str().is_empty() {
                self.local.top()?
            } else {
                (self.local.stat(src))
                    .and_then(|e| e.ok_or_else(|| Error::NotFound(name.clone())))
                    .map_err(Fault::source)?
            };
            if !source.is_dir() {
                return Err(Error::Changed(name).into());
            }
            return self
                .directory(i, source, DirectoryDest::Remote(dest.to_owned()), fresh)
                .await
                .map_err(to_dest);
        }
        // The validated source handle is acquired before any remote write or
        // truncation, including the ownership-preserving fallback.
        let (file, source) = self.local.open_source(src).map_err(Fault::source)?;
        let mut file = tokio::fs::File::from_std(file);
        let part_of = |dest: &str, s: &Entry| part_path(dest, &name, s.size, s.modified);
        let mut dest = dest.to_owned();
        let (mut existing, mut had) = (None, None);
        if !fresh {
            // What has the name, and the part an earlier copy left: asked
            // together.
            let part = part_of(&dest, &source);
            let (there, part_there) = tokio::join!(remote.lstat(&dest), remote.lstat(&part));
            let there = there.map_err(to_dest)?.filter(|_| !self.keeps_both(item));
            let link = there.as_ref().is_some_and(|e| e.kind == Kind::Link);
            existing = if link {
                remote.stat(&dest).await?
            } else {
                there
            };
            // The half an earlier run of this job wrote over it is not a
            // newer file to keep.
            let begun = with_job(self.inner, self.id, |j| j.over.contains_key(&i));
            if let Some(e) = &existing
                && begun != Some(true)
                && keep_existing(self.req.on_conflict, e, item)
            {
                return Ok(Done::Skipped);
            }
            // A file does not take a folder's place.
            if existing.as_ref().is_some_and(Entry::is_dir) {
                return Err(Error::Exists(dest).into());
            }
            had = part_there.map_err(to_dest)?;
            // A link stays a link: what is replaced is the file it leads to.
            if link && existing.is_some() {
                dest = remote.realpath(&dest).await?;
                let part = remote.lstat(&part_of(&dest, &source)).await;
                had = part.map_err(to_dest)?;
            }
        }
        let size = source.size;
        let had = had.map(|e| e.size).filter(|&s| s <= size);
        let part = part_of(&dest, &source);
        let confirmed = Arc::new(AtomicU64::new(0));
        let ours = Part::Remote {
            path: part.clone(),
            confirmed: Arc::clone(&confirmed),
        };
        let before = self.hold(i, ours).await?;
        let offset = had.map_or(0, |had| match &before {
            // Unless the server lost it since.
            Some(Part::Remote { confirmed, .. }) => confirmed.load(Ordering::Relaxed).min(had),
            _ => had.saturating_sub(RESUME_OVERLAP),
        });
        confirmed.store(offset, Ordering::Relaxed);
        // A replaced file keeps its permissions; a new one gets ours.
        let mode = existing
            .as_ref()
            .and_then(|e| e.mode)
            .or(source.mode)
            .map(|m| m & 0o7777);
        let handle = remote.open_write(&part, had.is_none(), mode).await;
        let handle = handle.map_err(|e| to_dest(e.of(&dest)))?;
        // Someone else's file, or another group's: put in its place, ours
        // would be ours. It is written over where it is, as `sftp` does.
        if existing.is_some() {
            let (theirs, ours) = tokio::join!(remote.owner_ids(&dest), remote.owner_ids(&part));
            if theirs? != ours? {
                handle.close(&part).await?;
                remote.remove_file(&part).await?;
                with_job(self.inner, self.id, |j| j.parts.remove(&i));
                return Ok(self
                    .upload_in_place(i, &mut file, src, &dest, &source)
                    .await?);
            }
        }
        // Between being seen and being opened the part may have been deleted (a
        // job that had it too was cancelled), and this be a new one: going on
        // where that ended would leave a hole, and every write acknowledged.
        let offset = if offset == 0 {
            0
        } else {
            match remote.stat_handle(&part, &handle).await {
                Ok(now) if Some(now.size) >= had => offset,
                Err(Error::Lost) => return Err(Error::Lost.into()),
                _ => 0,
            }
        };
        confirmed.store(offset, Ordering::Relaxed);
        self.progress.fetch_add(offset, Ordering::Relaxed);
        let copying = Copying {
            remote,
            handle: &handle,
            there: &dest,
            here: &self.local.display(src),
            progress: self.progress,
            pace: self.pace,
        };
        let sent = send(&copying, &mut file, offset..size, &confirmed).await;
        let size = close_written(&dest, handle, sent).await?;
        // Its size is not asked back: every byte from `offset` to `size` was
        // acknowledged, on a part that had at least `offset` bytes and at
        // most `size` (or was emptied). Its date stays the one it had here,
        // so "only if newer" means something next time.
        let kept = remote.keep_attrs(&part, mode, source.modified).await;
        let kept = kept.map_err(|e| e.of(&dest))?;
        if let Some(name) = self.name_now(item).await? {
            dest = join(&self.req.dest_dir, &name);
        }
        let aside = remote.rename(&part, &dest, true).await;
        let aside = aside.map_err(|e| e.of(&dest))?;
        let not_kept = (kept == Kept::NotAll).then(|| Note::NotKept(dest.clone()));
        Ok(Done::Copied {
            size,
            there: Some(dest),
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
    ) -> Result<Done> {
        let remote = self.remote;
        let begun = self.hold_over(i, dest)?;
        let handle = match remote.open_write(dest, true, None).await {
            Ok(handle) => handle,
            Err(e) => {
                // The server refused: it is as it was. Without an answer,
                // it may be empty already.
                if !begun && e != Error::Lost {
                    with_job(self.inner, self.id, |j| j.over.remove(&i));
                }
                return Err(e);
            }
        };
        let copying = Copying {
            remote,
            handle: &handle,
            there: dest,
            here: &self.local.display(src),
            progress: self.progress,
            pace: self.pace,
        };
        let sent = send(&copying, file, 0..source.size, &AtomicU64::new(0)).await;
        let size = close_written(dest, handle, sent).await?;
        // Its date, where the server lets us set it on someone else's file.
        let _ = remote.set_attrs(dest, None, source.modified).await;
        Ok(Done::Copied {
            size,
            there: Some(dest.to_owned()),
            notes: Vec::new(),
        })
    }

    /// Copies one item down.
    async fn download(
        &self,
        i: usize,
        item: &Item,
        src: &str,
        dest: &Path,
    ) -> std::result::Result<Done, Fault> {
        let remote = self.remote;
        let to_dest = |e| Fault::dest(e, src);
        let source = async || {
            (remote.stat(src).await)
                .and_then(|e| e.ok_or_else(|| Error::NotFound(src.to_owned())))
                .map_err(Fault::source)
        };
        let existing =
            download_existing(self.local, dest, self.req.on_conflict, item.dir).map_err(to_dest)?;
        if item.dir {
            let source = source().await?;
            if !source.is_dir() {
                return Err(Error::Changed(src.to_owned()).into());
            }
            return self
                .directory(i, source, DirectoryDest::Local(dest.to_owned()), false)
                .await
                .map_err(to_dest);
        }
        let existing = existing.filter(|_| !self.keeps_both(item));
        if let Some(e) = &existing
            && (self.req.on_conflict == OnConflict::Skip
                || (self.req.on_conflict == OnConflict::Newer && e.kind == Kind::Link))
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
            && self.req.on_conflict == OnConflict::Newer
        {
            let source = source().await?;
            if keep_existing(self.req.on_conflict, existing, &metadata(&source)) {
                return Ok(Done::Skipped);
            }
        }
        // A file does not take a folder's place.
        if existing.as_ref().is_some_and(Entry::is_dir) {
            let shown = self.local.display(dest).display().to_string();
            return Err(Error::Exists(shown).into());
        }
        let handle = remote.open_read(src).await.map_err(Fault::source)?;
        let source = (remote.stat_handle(src, &handle).await).map_err(Fault::source)?;
        // A nested link, or its target, may have changed since expansion.
        // Compare and create the copy using the effective file's metadata.
        let current = metadata(&source);
        match source.kind {
            Kind::File => {}
            Kind::Other => return Err(Fault::source(Error::Special(src.to_owned()))),
            Kind::Dir | Kind::Link => return Err(Error::Changed(src.to_owned()).into()),
        }
        if existing
            .as_ref()
            .is_some_and(|e| keep_existing(self.req.on_conflict, e, &current))
        {
            return Ok(Done::Skipped);
        }
        let size = source.size;
        let file = dest.file_name().unwrap_or_default().to_string_lossy();
        let part = dest.with_file_name(part_name(&file, src, size, source.modified));
        let display = self.local.display(dest);
        let copying = Copying {
            remote,
            handle: &handle,
            there: src,
            here: &display,
            progress: self.progress,
            pace: self.pace,
        };
        let got = (self.download_part(i, &copying, &part, current.mode, size)).await;
        let (file, size, mut kept) = got.map_err(to_dest)?;
        // What the disk does not take of them is no reason to have no copy.
        kept = kept.and(set_local_mode(&file, current.mode).unwrap_or(Kept::NotAll));
        if let Some(t) = source.modified.and_then(|t| u64::try_from(t).ok())
            && (file.set_modified(UNIX_EPOCH + Duration::from_secs(t))).is_err()
        {
            kept = Kept::NotAll;
        }
        drop(file);
        let another = self.name_now(item).await?;
        let another = another.map(|name| local_join(Path::new(""), &name));
        let another = another.transpose()?;
        let dest = another.as_deref().unwrap_or(dest);
        let shown = || self.local.display(dest).display().to_string();
        (self.local.install(&part, dest)).map_err(|e| e.of(&shown()))?;
        let not_kept = (kept == Kept::NotAll).then(|| Note::NotKept(shown()));
        Ok(Done::Copied {
            size,
            there: None,
            notes: not_kept.into_iter().collect(),
        })
    }

    /// Writes what `c` copies into `part`, going on from what the part has,
    /// until it has `size` bytes; how many it has, as one that says it is
    /// empty is read to its end. Any other is what it was when it was
    /// opened: one that grows is not chased.
    async fn download_part(
        &self,
        i: usize,
        c: &Copying<'_>,
        part: &Path,
        mode: Option<u32>,
        size: u64,
    ) -> Result<(std::fs::File, u64, Kept)> {
        self.hold(i, Part::Local(part.to_owned())).await?;
        let local_err = |e: std::io::Error| Error::local(c.here, &e);
        // Made here, not on a thread of its own: once the job has stopped,
        // nothing it began makes a part after a cancel deleted it.
        let opened = self.local.open_part(part, mode);
        let (file, had, kept) = opened.map_err(|e| e.of(&c.here.display().to_string()))?;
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
            return Err(Error::Changed(c.there.to_owned()));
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
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("file");
        std::fs::write(&source, b"file").unwrap();
        let t = Transfers::new(Handle::current());
        let link = Link::new("not connected yet");
        let ids: Vec<u64> = (0..6)
            .map(|_| {
                t.add(
                    Arc::clone(&link),
                    Request {
                        direction: Direction::Upload,
                        source: source.to_string_lossy().into_owned(),
                        dest_dir: "/tmp".into(),
                        on_conflict: OnConflict::Replace,
                    },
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

    /// What one job left half written is whole once another copied it there.
    #[tokio::test]
    async fn a_file_another_copy_finished_is_no_longer_half_written() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("file");
        std::fs::write(&source, b"file").unwrap();
        let fake = Fake::default();
        let (t, link) = (Transfers::new(Handle::current()), linked(&fake).await);
        let request = || Request {
            direction: Direction::Upload,
            source: source.display().to_string(),
            dest_dir: "/there".into(),
            on_conflict: OnConflict::Replace,
        };
        // Two that stopped half way, one of them on another server.
        for link in [Arc::clone(&link), Link::new("fake")] {
            fake.state().refuse_open = true;
            let id = t.add(link, request());
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
            with_job(&t.inner, id, |j| {
                j.over.insert(0, "/there/file".into());
                j.over.insert(1, "/there/other".into());
            });
        }
        fake.state().refuse_open = false;
        let id = t.add(link, request());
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
                Request {
                    direction: Direction::Upload,
                    source: source.display().to_string(),
                    dest_dir: "/there".into(),
                    on_conflict: OnConflict::Replace,
                },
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
            Request {
                direction: Direction::Download,
                source: "/file".into(),
                dest_dir: dest.display().to_string(),
                on_conflict: OnConflict::Replace,
            },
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
            j.local_id = j.local_id.map(LocalId::renumbered);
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
            Request {
                direction: Direction::Upload,
                source: "tree".into(),
                dest_dir: "/there".into(),
                on_conflict: OnConflict::Replace,
            },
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
                Request {
                    direction: Direction::Upload,
                    source: name.into(),
                    dest_dir: "/there".into(),
                    on_conflict: OnConflict::Replace,
                },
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
                    Request {
                        direction,
                        source: path(!up, source),
                        dest_dir: path(up, "there"),
                        on_conflict: OnConflict::KeepBoth,
                    },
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
                Request {
                    direction: Direction::Upload,
                    source: source.display().to_string(),
                    dest_dir: "/there".into(),
                    on_conflict: OnConflict::Replace,
                },
            );
            assert_eq!(t.wait(id).await.unwrap().state, JobState::Failed);
            // As if it had stopped with most of it there, and marked: only a
            // part that is gone on from keeps the mark.
            let part = with_job(&t.inner, id, |j| j.parts[&0].clone()).unwrap();
            let Part::Remote { path, confirmed } = part else {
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
                Direction::Upload => {
                    let (path, confirmed) = ("/there/file.part".into(), Arc::default());
                    ("/there".into(), Part::Remote { path, confirmed })
                }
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
            let add = || {
                t.add(
                    Arc::clone(&link),
                    Request {
                        direction,
                        source: "/not-there/file".into(),
                        dest_dir: dest_dir.clone(),
                        on_conflict: OnConflict::Replace,
                    },
                )
            };
            let failed = add();
            with_job(&t.inner, failed, |j| j.parts.insert(0, part.clone()));
            assert_eq!(t.wait(failed).await.unwrap().state, JobState::Failed);
            let other = add();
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
        let add = || {
            t.add(
                Arc::clone(&link),
                Request {
                    direction: Direction::Upload,
                    source: source.display().to_string(),
                    dest_dir: "/there".into(),
                    on_conflict: OnConflict::Replace,
                },
            )
        };
        fake.state().refuse_open = true;
        let failed = add();
        assert_eq!(t.wait(failed).await.unwrap().state, JobState::Failed);
        // Of what the file was before.
        let old = "/there/file.old.part";
        (fake.state().files).insert(old.into(), b"half".to_vec());
        let part = Part::Remote {
            path: old.into(),
            confirmed: Arc::default(),
        };
        with_job(&t.inner, failed, |j| j.parts.insert(0, part));
        let next = add();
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
                Request {
                    direction: Direction::Upload,
                    source: source.display().to_string(),
                    dest_dir: "/remote".into(),
                    on_conflict: OnConflict::Replace,
                },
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
            weight: 0,
            pace: &pace,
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
    }
}
