//! Writes one session's recording on a thread of its own: the terminal
//! only queues what came out, under its lock, and never waits for the
//! disk.
//!
//! Two gzip files: the asciicast and the searchable text. Both are
//! flushed every [`FLUSH_EVERY`] while output comes, so a sudden exit
//! loses at most those last seconds.

use crate::protected::Writer;
use openward_crypto::local::LocalKey;
use openward_ghostty::ScreenState;
use std::io::{BufWriter, Write};
use std::path::Path;
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use flate2::Compression;
use flate2::write::GzEncoder;

use super::cast::{self, Header, Mark, Utf8Stream};
use super::resync::{Gap, Resync};
use super::text::TextFilter;
use super::{Stop, Stopped};
use crate::terminal::Waker;

/// How often what was written reaches the file.
const FLUSH_EVERY: Duration = Duration::from_secs(2);
/// How long the writer waits for more once something comes: a shell echoing
/// keys says little, many times.
const GATHER: Duration = Duration::from_millis(250);
/// It does not wait for more past this much.
const WAKE_AT: usize = 256 * 1024;
/// Output waiting past this (a disk far slower than the program) is left
/// out, and a marker says so: the terminal never waits.
const MAX_QUEUED: usize = 32 * 1024 * 1024;
/// Markers of output left out, at most one this often: with a flood, it
/// happens many times a second.
const OMITTED_EVERY: f64 = 1.0;
/// The most output one recording keeps (before compression).
pub(crate) const MAX_OUTPUT: u64 = 1024 * 1024 * 1024;
/// Two outputs this close are written as one event, up to this size: a
/// shell echoing keys sends many small ones; a flood, big ones that need
/// no joining (and copying again to join).
const COALESCE: f64 = 0.01;
const COALESCE_UP_TO: usize = 16 * 1024;

enum Pending {
    Output(f64, Vec<u8>),
    Resize(f64, u16, u16),
    Marker(f64, String),
    /// Some output was left out, and it goes on from how the terminal is.
    Resync(f64, Box<Resync>),
    /// What comes next is another shell's. Not in the recording.
    Shell,
}

struct Queue {
    events: Vec<Pending>,
    bytes: usize,
    /// The most that waits, and the most it takes in all.
    max_queued: usize,
    max_output: u64,
    /// Output taken so far.
    total: u64,
    /// Output was left out, and nothing says yet how it left the terminal:
    /// until then, no more is taken.
    gap: Option<Gap>,
    /// What was on screen when the pause began, if it is still what whoever
    /// plays the recording has on theirs.
    kept: Option<Vec<String>>,
    /// Something on screen came out while nothing was kept: in a pause, or
    /// before this recording. No telling when it is gone (a program may
    /// leave it there for hours, and a wider window bring it back), so the
    /// screen is not drawn again in this one.
    hidden: bool,
    /// Some output was left out because it did not fit, and when the last
    /// marker of that was.
    omitted: Option<f64>,
    paused: bool,
    full: bool,
    done: bool,
    /// The writer stopped on an error.
    failed: Option<String>,
    /// It stopped, or left something out, and whoever shows it was not told.
    news: bool,
}

impl Queue {
    /// Nothing more goes into the recording.
    fn over(&self) -> bool {
        self.done || self.full || self.failed.is_some()
    }
}

pub(super) struct Shared {
    queue: Mutex<Queue>,
    wake: Condvar,
    start: Instant,
    /// Called, from the writer's thread, when it stops by itself or leaves
    /// something out.
    waker: Mutex<Option<Waker>>,
    /// Makes the next write fail.
    #[cfg(test)]
    fail: std::sync::atomic::AtomicBool,
    /// Times the writer woke up.
    #[cfg(test)]
    turns: std::sync::atomic::AtomicU64,
    /// Its last write waits, as with a disk that takes its time.
    #[cfg(test)]
    held: Mutex<bool>,
    #[cfg(test)]
    let_go: Condvar,
}

impl Shared {
    /// Queues `event`. The writer sleeps for as long as the queue is empty:
    /// the first one wakes it.
    fn push(&self, q: &mut Queue, event: Pending) {
        let first = q.events.is_empty();
        q.events.push(event);
        if first {
            self.wake.notify_one();
        }
    }

    /// For the writer: sleeps until there is something to write, the
    /// recording ends or, if part of it has not reached the file, it is time
    /// for that (`flush_at`). No wake-up is missed: what it looks at only
    /// changes under the queue's lock, which it has until it sleeps.
    fn wait(&self, flush_at: Option<Instant>) -> MutexGuard<'_, Queue> {
        let nothing = |q: &mut Queue| q.events.is_empty() && !q.done;
        let left = || flush_at.map(|at| at.saturating_duration_since(Instant::now()));
        let q = lock(&self.queue);
        let q = match left() {
            Some(left) => {
                let woken = self.wake.wait_timeout_while(q, left, nothing);
                woken.unwrap_or_else(|e| e.into_inner()).0
            }
            None => {
                let woken = self.wake.wait_while(q, nothing);
                woken.unwrap_or_else(|e| e.into_inner())
            }
        };
        self.woke();
        if q.events.is_empty() {
            return q;
        }
        // More comes soon, likely: written together, and never past the flush.
        let more = |q: &mut Queue| !q.over() && q.bytes < WAKE_AT;
        let gather = left().map_or(GATHER, |left| left.min(GATHER));
        let woken = self.wake.wait_timeout_while(q, gather, more);
        let q = woken.unwrap_or_else(|e| e.into_inner()).0;
        self.woke();
        q
    }

    /// The writer woke up: the tests count it.
    fn woke(&self) {
        #[cfg(test)]
        self.turns
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    }

    /// Why it stopped before the session did, if it did.
    pub(super) fn stopped(&self) -> Option<Stopped> {
        let q = lock(&self.queue);
        match &q.failed {
            Some(why) => Some(Stopped {
                stop: Stop::Failed,
                why: Some(why.clone()),
            }),
            None => q.full.then_some(Stopped {
                stop: Stop::Full,
                why: None,
            }),
        }
    }

    /// Something of it changed. Never under a lock: whoever listens may
    /// ask how it is.
    pub(super) fn tell(&self) {
        let waker = lock(&self.waker).clone();
        if let Some(wake) = waker {
            wake();
        }
    }
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub(crate) struct Recorder {
    shared: Arc<Shared>,
    /// Ends with the filter that went over all the output.
    writer: Mutex<Option<JoinHandle<TextFilter>>>,
}

impl Recorder {
    /// Creates both files and starts the writer.
    pub(crate) fn start(
        cast_path: &Path,
        text_path: &Path,
        header: &Header,
        key: Option<Arc<LocalKey>>,
    ) -> std::io::Result<Self> {
        let result = Self::start_writer(cast_path, text_path, header, key);
        if result.is_err() {
            // A failed second file, header or thread start must not leave
            // the first recording as an unindexed session on disk.
            let _ = std::fs::remove_file(cast_path);
            let _ = std::fs::remove_file(text_path);
        }
        result
    }

    fn start_writer(
        cast_path: &Path,
        text_path: &Path,
        header: &Header,
        key: Option<Arc<LocalKey>>,
    ) -> std::io::Result<Self> {
        let mut cast = GzEncoder::new(
            BufWriter::new(Writer::create(cast_path, key.clone())?),
            Compression::fast(),
        );
        let text = GzEncoder::new(
            BufWriter::new(Writer::create(text_path, key)?),
            Compression::fast(),
        );
        cast.write_all(header.line().as_bytes())?;
        let shared = Arc::new(Shared {
            queue: Mutex::new(Queue {
                events: Vec::new(),
                bytes: 0,
                max_queued: MAX_QUEUED,
                max_output: MAX_OUTPUT,
                total: 0,
                gap: None,
                kept: None,
                hidden: false,
                omitted: None,
                paused: false,
                full: false,
                done: false,
                failed: None,
                news: false,
            }),
            wake: Condvar::new(),
            start: Instant::now(),
            waker: Mutex::new(None),
            #[cfg(test)]
            fail: false.into(),
            #[cfg(test)]
            turns: std::sync::atomic::AtomicU64::new(0),
            #[cfg(test)]
            held: Mutex::new(false),
            #[cfg(test)]
            let_go: Condvar::new(),
        });
        let theirs = Arc::clone(&shared);
        let writer = thread::Builder::new()
            .name("openward-log".into())
            .spawn(move || write_loop(&theirs, cast, text))?;
        Ok(Self {
            shared,
            writer: Mutex::new(Some(writer)),
        })
    }

    fn now(&self) -> f64 {
        self.shared.start.elapsed().as_secs_f64()
    }

    pub(super) fn shared(&self) -> Arc<Shared> {
        Arc::clone(&self.shared)
    }

    /// Called (from another thread) when it stops by itself or leaves
    /// something out; at once, if it already did.
    pub(crate) fn watch(&self, wake: Waker) {
        *lock(&self.shared.waker) = Some(Arc::clone(&wake));
        let told = {
            let q = lock(&self.shared.queue);
            (q.full || q.failed.is_some() || q.omitted.is_some()) && !q.news
        };
        if told {
            wake();
        }
    }

    /// Output from the program, as the terminal got it.
    pub(crate) fn output(&self, bytes: &[u8]) {
        let t = self.now();
        let mut q = lock(&self.shared.queue);
        let n = bytes.len();
        if q.over() || n == 0 {
            return;
        }
        if q.paused {
            q.hidden = true;
            // Over one that did not fit, too: nothing on screen is told.
            if q.gap != Some(Gap::Paused) {
                q.kept = q.kept.take().filter(|_| q.gap.is_none());
                q.gap = Some(Gap::Paused);
            }
            return;
        }
        if q.gap.is_some() {
            return;
        }
        if q.total + n as u64 > q.max_output {
            q.full = true;
            q.news = true;
            q.events.push(Pending::Marker(t, Mark::Full.label().into()));
            // Whether it was asleep or waiting for more.
            self.shared.wake.notify_one();
            return;
        }
        if q.bytes + n > q.max_queued {
            q.gap = Some(Gap::Omitted);
            q.kept = None;
            if q.omitted.is_none_or(|last| t - last >= OMITTED_EVERY) {
                q.news |= q.omitted.is_none();
                q.omitted = Some(t);
                let mark = Mark::Omitted.label().into();
                self.shared.push(&mut q, Pending::Marker(t, mark));
            }
            return;
        }
        q.total += n as u64;
        q.bytes += n;
        match q.events.last_mut() {
            Some(Pending::Output(t0, buf))
                if t - *t0 < COALESCE && buf.len() + n <= COALESCE_UP_TO =>
            {
                buf.extend_from_slice(bytes)
            }
            _ => (self.shared).push(&mut q, Pending::Output(t, bytes.to_vec())),
        }
        if q.bytes >= WAKE_AT {
            self.shared.wake.notify_one();
        }
    }

    pub(crate) fn resize(&self, cols: u16, rows: u16) {
        let t = self.now();
        let mut q = lock(&self.shared.queue);
        if !q.over() {
            // What was on screen is no longer where it was.
            q.kept = None;
            self.shared.push(&mut q, Pending::Resize(t, cols, rows));
        }
    }

    /// Why some output is missing, when it is time to say how that left the
    /// terminal ([`Self::catch_up`]): not while it is paused, nor while the
    /// writer is behind, unless this is the `last` of it.
    pub(crate) fn behind(&self, last: bool) -> Option<Gap> {
        let q = lock(&self.shared.queue);
        if q.paused || q.over() || (q.bytes > q.max_queued / 2 && !last) {
            return None;
        }
        q.gap
    }

    /// Goes on after some output was left out: how the terminal is `now`,
    /// and what draws it, unless some of it is not to be told.
    pub(crate) fn catch_up(&self, now: ScreenState, drawn: Option<Vec<u8>>) {
        let t = self.now();
        let mut q = lock(&self.shared.queue);
        if q.paused || q.over() {
            return;
        }
        let Some(gap) = q.gap.take() else {
            return;
        };
        let drawn = drawn.filter(|_| gap == Gap::Omitted && !q.hidden);
        let n = drawn.as_ref().unwrap_or(&now.pen).len();
        q.total += n as u64;
        q.bytes += n;
        let kept = q.kept.take();
        let resync = Box::new(Resync { now, kept, drawn });
        self.shared.push(&mut q, Pending::Resync(t, resync));
    }

    /// There is something on screen from before this recording: it is not
    /// this one's to tell.
    pub(crate) fn hide_screen(&self) {
        lock(&self.shared.queue).hidden = true;
    }

    /// What comes out from here on is another shell's.
    pub(crate) fn new_shell(&self) {
        let mut q = lock(&self.shared.queue);
        if !q.over() {
            self.shared.push(&mut q, Pending::Shell);
        }
    }

    pub(crate) fn marker(&self, label: String) {
        let t = self.now();
        let mut q = lock(&self.shared.queue);
        if !q.over() {
            self.shared.push(&mut q, Pending::Marker(t, label));
        }
    }

    /// A command's marker, unless paused: what runs in a pause is not
    /// kept, not even its name. False if it was left out.
    pub(crate) fn command(&self, label: String) -> bool {
        let t = self.now();
        let mut q = lock(&self.shared.queue);
        if q.paused || q.over() {
            return false;
        }
        self.shared.push(&mut q, Pending::Marker(t, label));
        true
    }

    /// Stops keeping output, or starts again; a marker notes each. False
    /// if it already was so. `screen` is what is on it as a pause begins:
    /// what is still there when it ends needs no telling.
    pub(crate) fn pause(&self, paused: bool, screen: Option<Vec<String>>) -> bool {
        let t = self.now();
        let mut q = lock(&self.shared.queue);
        if q.paused == paused || q.over() {
            return false;
        }
        q.paused = paused;
        if paused && q.gap.is_none() {
            q.kept = screen;
        }
        let mark = if paused { Mark::Pause } else { Mark::Resume };
        (self.shared).push(&mut q, Pending::Marker(t, mark.label().into()));
        true
    }

    pub(crate) fn paused(&self) -> bool {
        lock(&self.shared.queue).paused
    }

    /// Some output came faster than it could be written, and is missing.
    pub(crate) fn omitted(&self) -> bool {
        lock(&self.shared.queue).omitted.is_some()
    }

    /// The most that waits, and the most it takes in all.
    #[cfg(test)]
    pub(super) fn limit(&self, max_queued: usize, max_output: u64) {
        let mut q = lock(&self.shared.queue);
        q.max_queued = max_queued;
        q.max_output = max_output;
    }

    /// The disk fills up.
    #[cfg(test)]
    pub(super) fn fail(&self) {
        self.shared
            .fail
            .store(true, std::sync::atomic::Ordering::Relaxed);
    }

    /// Its last write waits until it is let go. A test lets go before it
    /// asserts: whoever ends the session waits for its writer.
    #[cfg(test)]
    pub(super) fn hold(&self, held: bool) {
        *lock(&self.shared.held) = held;
        self.shared.let_go.notify_all();
    }

    /// Times its writer has woken up, with something to write or not.
    #[cfg(test)]
    pub(super) fn turns(&self) -> u64 {
        self.shared.turns.load(std::sync::atomic::Ordering::Relaxed)
    }

    /// Writes what is left and closes the files. Returns the filter that
    /// went over it all, for what it saw. Once; later calls return at once,
    /// with nothing.
    pub(crate) fn finish(&self) -> Option<TextFilter> {
        lock(&self.shared.queue).done = true;
        self.shared.wake.notify_one();
        lock(&self.writer).take()?.join().ok()
    }
}

impl Drop for Recorder {
    fn drop(&mut self) {
        self.finish();
    }
}

type Gz = GzEncoder<BufWriter<Writer>>;

fn write_loop(shared: &Shared, mut cast: Gz, mut text: Gz) -> TextFilter {
    let mut utf8 = Utf8Stream::default();
    let mut filter = TextFilter::default();
    let mut out = String::new();
    let mut lines = String::new();
    let mut stamp = (f64::NAN, String::new());
    let mut last_flush = Instant::now();
    let mut dirty = false;
    loop {
        let (events, news, done) = {
            let mut q = shared.wait(dirty.then_some(last_flush + FLUSH_EVERY));
            q.bytes = 0;
            (
                std::mem::take(&mut q.events),
                std::mem::take(&mut q.news),
                q.done,
            )
        };
        // Lines that began with the same output share its moment: it is
        // written out once.
        let mut emit = |t: f64, line: &str| {
            use std::fmt::Write as _;
            if t != stamp.0 {
                stamp.1.clear();
                let _ = write!(stamp.1, "{t:.3}\t");
                stamp.0 = t;
            }
            lines.push_str(&stamp.1);
            lines.push_str(line);
            lines.push('\n');
        };
        for event in &events {
            match event {
                Pending::Output(t, bytes) => {
                    let s = utf8.decode(bytes);
                    filter.feed(*t, &s, &mut emit);
                    cast::push_event(&mut out, *t, 'o', &s);
                }
                Pending::Resize(t, cols, rows) => {
                    cast::push_event(&mut out, *t, 'r', &cast::size_data(*cols, *rows));
                }
                Pending::Marker(t, label) => cast::push_event(&mut out, *t, 'm', label),
                Pending::Resync(t, resync) => {
                    // The rest of what was cut never came.
                    utf8 = Utf8Stream::default();
                    filter.finish(&mut emit);
                    let in_alt = filter.alt();
                    filter.feed(*t, &resync.output(in_alt, false), &mut emit);
                    cast::push_event(&mut out, *t, 'o', &resync.output(in_alt, true));
                }
                Pending::Shell => filter.new_shell(),
            }
        }
        if done {
            filter.finish(&mut emit);
            #[cfg(test)]
            drop(shared.let_go.wait_while(lock(&shared.held), |held| *held));
        }
        let wrote = !out.is_empty() || !lines.is_empty();
        let result = (|| -> std::io::Result<()> {
            #[cfg(test)]
            if shared.fail.load(std::sync::atomic::Ordering::Relaxed) {
                return Err(std::io::Error::other("no space left"));
            }
            cast.write_all(out.as_bytes())?;
            text.write_all(lines.as_bytes())?;
            if done {
                cast.try_finish()?;
                text.try_finish()?;
                cast.get_mut().flush()?;
                text.get_mut().flush()?;
                cast.get_mut().get_mut().finish()?;
                text.get_mut().get_mut().finish()?;
            } else if (dirty || wrote) && last_flush.elapsed() >= FLUSH_EVERY {
                // A sync flush: what is in the file so far reads back.
                cast.flush()?;
                text.flush()?;
                last_flush = Instant::now();
                dirty = false;
            } else if wrote {
                dirty = true;
            }
            Ok(())
        })();
        out.clear();
        lines.clear();
        if let Err(e) = result {
            let mut q = lock(&shared.queue);
            q.failed = Some(e.to_string());
            q.events.clear();
            q.bytes = 0;
            drop(q);
            shared.tell();
            return filter;
        }
        if news {
            shared.tell();
        }
        if done {
            return filter;
        }
    }
}
