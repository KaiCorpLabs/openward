//! A file's bytes with many requests in flight. How many bytes may be
//! waiting for an answer follows the speed measured lately: about two
//! seconds' worth, so a far server gets enough to stay busy and a slow one
//! (Dropbear's 24 KiB window), or one that has become slow, is not given
//! much more than it answers.
//!
//! All of it is ahead of whatever else goes over the same line, on another
//! channel too: opening a folder takes some four requests, one after another,
//! and each would wait those two seconds. While somebody browses the window
//! is of a quarter of a second, and what a round trip takes besides: enough
//! for the copy to go on as fast.

use std::collections::{BTreeMap, VecDeque};
use std::io::SeekFrom;
use std::ops::Range;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use russh_sftp::client::error::Error as SftpError;
use russh_sftp::protocol::StatusCode;
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio::task::{JoinHandle, JoinSet};

use crate::open::Open;
use crate::remote::Remote;
use crate::{Error, Result};

const MIN_WINDOW: u64 = 512 << 10;
pub(crate) const START_WINDOW: u64 = 1 << 20;
/// Also how far past what is not answered yet anything is written, so that
/// what a cut leaves is whole up to there.
pub(crate) const MAX_WINDOW: u64 = 32 << 20;
/// What the window holds: this much time at the measured speed.
const WINDOW_TIME: Duration = Duration::from_secs(2);
/// The same while somebody browses, and some round trips more.
const BROWSED_TIME: Duration = Duration::from_millis(250);
const BROWSED_MIN: u64 = 64 << 10;
/// How many round trips more, for a file: with one it would only keep the
/// speed it has.
const FILE_TRIPS: u32 = 2;
/// And for files that go together: each has several with nothing to send, to
/// be opened, closed and renamed.
const FILES_TRIPS: u32 = 10;
/// Before this, the speed says little: keep the starting window.
const SETTLE: Duration = Duration::from_millis(250);
/// How far back the speed is measured.
const RECENT: Duration = Duration::from_secs(5);

/// Whether somebody browses on the line of a copy: if so, how long a round
/// trip takes.
pub(crate) type Browsed<'a> = &'a (dyn Fn() -> Option<Duration> + Sync);

/// How much may be on its way at a given speed.
#[derive(Clone, Copy)]
struct Ahead {
    time: Duration,
    least: u64,
}

impl Ahead {
    /// With somebody who browses at `browsed` from the server, `trips` round
    /// trips besides.
    fn new(browsed: Option<Duration>, trips: u32) -> Self {
        match browsed {
            Some(trip) => Self {
                time: (BROWSED_TIME + trip * trips).min(WINDOW_TIME),
                least: BROWSED_MIN,
            },
            None => Self {
                time: WINDOW_TIME,
                least: MIN_WINDOW,
            },
        }
    }
}

/// How fast answers have been coming.
pub(crate) struct Pace {
    started: Instant,
    /// What was answered lately, and when.
    recent: VecDeque<(Instant, u64)>,
    /// All of `recent`.
    bytes: u64,
}

impl Pace {
    pub(crate) fn new(now: Instant) -> Self {
        Self {
            started: now,
            recent: VecDeque::new(),
            bytes: 0,
        }
    }

    pub(crate) fn answered(&mut self, now: Instant, bytes: u64) {
        self.recent.push_back((now, bytes));
        self.bytes += bytes;
        self.forget(now);
    }

    fn forget(&mut self, now: Instant) {
        while let Some(&(at, bytes)) = self.recent.front()
            && now.saturating_duration_since(at) >= RECENT
        {
            self.recent.pop_front();
            self.bytes -= bytes;
        }
    }

    /// How many bytes may be on their way.
    fn window(&mut self, now: Instant, ahead: Ahead) -> u64 {
        self.forget(now);
        let elapsed = now.saturating_duration_since(self.started);
        if self.recent.is_empty() && elapsed >= RECENT {
            return ahead.least;
        }
        window(self.bytes, elapsed.min(RECENT), ahead)
    }

    /// How many bytes the files that go together may have on their way.
    pub(crate) fn room(&mut self, now: Instant, browsed: Option<Duration>) -> u64 {
        self.window(now, Ahead::new(browsed, FILES_TRIPS))
    }
}

/// The window for `bytes` answered in `elapsed`.
fn window(bytes: u64, elapsed: Duration, ahead: Ahead) -> u64 {
    if elapsed < SETTLE || bytes == 0 {
        return START_WINDOW;
    }
    let rate = bytes as f64 / elapsed.as_secs_f64();
    ((rate * ahead.time.as_secs_f64()) as u64).clamp(ahead.least, MAX_WINDOW)
}

/// The two ends of a copy.
pub(crate) struct Copying<'a> {
    pub(crate) remote: &'a Remote,
    pub(crate) handle: &'a Open,
    /// The files, as errors name them: each end's says which it is about.
    pub(crate) there: &'a str,
    pub(crate) here: &'a Path,
    /// The bytes copied, added as they are.
    pub(crate) progress: &'a AtomicU64,
    /// Of all that is being copied along with this.
    pub(crate) pace: &'a Mutex<Pace>,
    pub(crate) browsed: Browsed<'a>,
}

impl Copying<'_> {
    /// Counts `bytes` more; `pace` is this file's.
    fn copied(&self, pace: &mut Pace, bytes: u64) {
        let now = Instant::now();
        pace.answered(now, bytes);
        let mut all = self.pace.lock().unwrap_or_else(PoisonError::into_inner);
        all.answered(now, bytes);
        drop(all);
        self.progress.fetch_add(bytes, Ordering::Relaxed);
    }

    /// How much this file, whose pace is `pace`, may have on its way now, and
    /// how much of it a request takes: `chunk`, or less.
    fn window(&self, pace: &mut Pace, chunk: u32) -> (u64, u64) {
        let (now, chunk) = (Instant::now(), u64::from(chunk));
        let browsed = (self.browsed)();
        let ahead = Ahead::new(browsed, FILE_TRIPS);
        let own = pace.window(now, ahead);
        if browsed.is_none() {
            return (own, chunk);
        }
        // One that starts does not know its speed, but that of the others.
        let all = (self.pace.lock().unwrap_or_else(PoisonError::into_inner)).window(now, ahead);
        let cap = own.min(all);
        // With one request at a time, the line is idle until the next.
        (cap, chunk.min(cap / 4))
    }
}

/// Sends `local`, from where `range` starts to its end, to the server.
/// `confirmed` says, as it goes, up to where it answered for everything: it
/// may answer a block and not one before it.
pub(crate) async fn upload(
    c: &Copying<'_>,
    local: &mut tokio::fs::File,
    range: Range<u64>,
    confirmed: &AtomicU64,
) -> Result<()> {
    let Range { start: offset, end } = range;
    let unread = |e: std::io::Error| match e.kind() {
        // It is shorter than it was.
        std::io::ErrorKind::UnexpectedEof => Error::Changed(c.here.display().to_string()),
        _ => Error::local(c.here, &e),
    };
    local.seek(SeekFrom::Start(offset)).await.map_err(unread)?;
    // Each says which block it was.
    let mut set: JoinSet<Result<Range<u64>>> = JoinSet::new();
    let (mut at, mut in_flight) = (offset, 0u64);
    // Those answered after one that has not been: where they start and end.
    let mut ahead = BTreeMap::new();
    let mut whole = offset;
    let mut pace = Pace::new(Instant::now());
    loop {
        let (cap, chunk) = c.window(&mut pace, c.remote.write_len);
        while at < end && in_flight < cap && at + chunk <= whole + MAX_WINDOW {
            let n = chunk.min(end - at);
            let mut buf = vec![0u8; n as usize];
            local.read_exact(&mut buf).await.map_err(unread)?;
            let raw = Arc::clone(&c.remote.raw);
            let (handle, path) = (c.handle.id().to_owned(), c.there.to_owned());
            set.spawn(async move {
                raw.ask(|raw| raw.write(handle, at, buf))
                    .await
                    .map(|_| at..at + n)
                    .map_err(|e| Error::sftp(&path, e))
            });
            at += n;
            in_flight += n;
        }
        match set.join_next().await {
            None => return Ok(()),
            Some(Ok(Ok(block))) => {
                let n = block.end - block.start;
                ahead.insert(block.start, block.end);
                while let Some(end) = ahead.remove(&whole) {
                    whole = end;
                }
                confirmed.store(whole, Ordering::Relaxed);
                in_flight -= n;
                c.copied(&mut pace, n);
            }
            // Dropping the set cancels the requests still out.
            Some(Ok(Err(e))) => return Err(e),
            Some(Err(e)) => return Err(Error::Other(e.to_string())),
        }
    }
}

/// Sends what `local` has until there is no more, a block at a time; how much
/// it was. For a file that says it is empty, and may not be, as
/// [`download_to_end`].
pub(crate) async fn upload_to_end(c: &Copying<'_>, local: &mut tokio::fs::File) -> Result<u64> {
    let mut pace = Pace::new(Instant::now());
    let mut buf = vec![0; c.remote.write_len as usize];
    let mut at = 0;
    loop {
        let read = local.read(&mut buf).await;
        let n = read.map_err(|e| Error::local(c.here, &e))?;
        if n == 0 {
            return Ok(at);
        }
        let block = buf[..n].to_vec();
        let write = (c.remote.raw).ask(|raw| raw.write(c.handle.id(), at, block));
        write.await.map_err(|e| Error::sftp(c.there, e))?;
        at += n as u64;
        c.copied(&mut pace, n as u64);
    }
}

/// A read on its way: where, how much, and the answer to come.
type Read = (
    u64,
    u32,
    JoinHandle<std::result::Result<Vec<u8>, SftpError>>,
);

/// Reads still out; dropped (on an error, a pause) they are cancelled.
struct Reads(VecDeque<Read>);

impl Reads {
    fn cancel(&mut self) {
        for (_, _, h) in self.0.drain(..) {
            h.abort();
        }
    }
}

impl Drop for Reads {
    fn drop(&mut self) {
        self.cancel();
    }
}

/// Writes what the server has in `range` into `local`, which is already
/// where it starts. Answers are written in order.
pub(crate) async fn download(
    c: &Copying<'_>,
    local: &mut tokio::fs::File,
    range: Range<u64>,
) -> Result<()> {
    let Range { start: offset, end } = range;
    let mut reads = Reads(VecDeque::new());
    let (mut next, mut written, mut in_flight) = (offset, offset, 0u64);
    let mut pace = Pace::new(Instant::now());
    loop {
        let (cap, chunk) = c.window(&mut pace, c.remote.read_len);
        while next < end && in_flight < cap {
            let n = chunk.min(end - next) as u32;
            let (raw, at) = (Arc::clone(&c.remote.raw), next);
            let handle = c.handle.id().to_owned();
            reads.0.push_back((
                at,
                n,
                tokio::spawn(async move {
                    raw.ask(|raw| raw.read(handle, at, n)).await.map(|d| d.data)
                }),
            ));
            next += u64::from(n);
            in_flight += u64::from(n);
        }
        let Some((at, n, h)) = reads.0.pop_front() else {
            return Ok(());
        };
        let data = match h.await {
            Ok(Ok(data)) if !data.is_empty() => data,
            // The file is shorter than it was: it changed.
            Ok(Ok(_)) => return Err(Error::Changed(c.there.to_owned())),
            Ok(Err(SftpError::Status(s))) if s.status_code == StatusCode::Eof => {
                return Err(Error::Changed(c.there.to_owned()));
            }
            Ok(Err(e)) => return Err(Error::sftp(c.there, e)),
            Err(e) => return Err(Error::Other(e.to_string())),
        };
        debug_assert_eq!(at, written);
        local
            .write_all(&data)
            .await
            .map_err(|e| Error::local(c.here, &e))?;
        written += data.len() as u64;
        in_flight -= u64::from(n);
        c.copied(&mut pace, data.len() as u64);
        if data.len() < n as usize {
            // A short read: what was asked after it starts from the wrong
            // place. Ask again from where this one stopped.
            reads.cancel();
            in_flight = 0;
            next = written;
        }
    }
}

/// Writes into `local` what the server gives until it says there is no more;
/// how much it was. For a file that says it is empty, and may not be: those
/// of `/proc` do not know their size.
pub(crate) async fn download_to_end(c: &Copying<'_>, local: &mut tokio::fs::File) -> Result<u64> {
    let mut pace = Pace::new(Instant::now());
    let mut at = 0;
    loop {
        let read = (c.remote.raw).ask(|raw| raw.read(c.handle.id(), at, c.remote.read_len));
        let data = match read.await {
            Ok(d) if d.data.is_empty() => return Ok(at),
            Ok(d) => d.data,
            Err(SftpError::Status(s)) if s.status_code == StatusCode::Eof => return Ok(at),
            Err(e) => return Err(Error::sftp(c.there, e)),
        };
        local
            .write_all(&data)
            .await
            .map_err(|e| Error::local(c.here, &e))?;
        at += data.len() as u64;
        c.copied(&mut pace, data.len() as u64);
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;
    use crate::fake::Fake;

    const ALONE: Ahead = Ahead {
        time: WINDOW_TIME,
        least: MIN_WINDOW,
    };

    #[test]
    fn the_window_follows_the_speed() {
        let window = |bytes, millis| window(bytes, Duration::from_millis(millis), ALONE);
        // Too early to tell.
        assert_eq!(window(10 << 20, 100), START_WINDOW);
        // 10 MiB/s: two seconds' worth.
        assert_eq!(window(10 << 20, 1000), 20 << 20);
        // Very slow and very fast stay within bounds.
        assert_eq!(window(1000, 1000), MIN_WINDOW);
        assert_eq!(window(1 << 30, 1000), MAX_WINDOW);
    }

    /// Somebody who browses waits for little, and a copy to a far server has
    /// more than what a round trip takes, or it would go slower and slower.
    #[test]
    fn the_window_is_small_while_somebody_browses() {
        let window = |rate, trip, trips| {
            let ahead = Ahead::new(Some(Duration::from_millis(trip)), trips);
            window(rate, Duration::from_secs(1), ahead)
        };
        assert_eq!(window(8 << 20, 0, FILE_TRIPS), 2 << 20);
        assert_eq!(window(100 << 10, 0, FILE_TRIPS), BROWSED_MIN);
        for trip in [20, 100, 400] {
            let takes = (8 << 20) * trip / 1000;
            assert!(window(8 << 20, trip, FILE_TRIPS) > 2 * takes, "{trip} ms");
        }
        // Never more than with nobody there.
        assert_eq!(window(8 << 20, 5000, FILES_TRIPS), 16 << 20);
    }

    /// After a fast start, the window is that of the speed there is.
    #[test]
    fn the_window_forgets_a_fast_start() {
        let start = Instant::now();
        let at = |secs| start + Duration::from_secs(secs);
        let mut pace = Pace::new(start);
        assert_eq!(pace.window(start, ALONE), START_WINDOW);
        for s in 1..=600 {
            pace.answered(at(s), 20 << 20);
        }
        assert_eq!(pace.window(at(600), ALONE), MAX_WINDOW);
        for s in 601..=605 {
            pace.answered(at(s), 300 << 10);
        }
        assert_eq!(pace.window(at(605), ALONE), 600 << 10);
        // It says nothing for a while.
        assert_eq!(pace.window(at(620), ALONE), MIN_WINDOW);
    }

    /// Uploads to `fake`, which may say nothing for a second, the `len` bytes
    /// `source` has, or with 0 whatever it has: how it went, and up to where
    /// it was confirmed.
    async fn send(fake: &Fake, source: &Path, len: u64) -> (Result<()>, u64) {
        let mut file = tokio::fs::File::open(source).await.unwrap();
        let remote = fake.remote(Duration::from_secs(1)).await;
        let handle = remote.open_write("/there", true, None).await.unwrap();
        let copying = Copying {
            remote: &remote,
            handle: &handle,
            there: "/there",
            here: source,
            progress: &AtomicU64::new(0),
            pace: &Mutex::new(Pace::new(Instant::now())),
            browsed: &|| None,
        };
        let confirmed = AtomicU64::new(0);
        let sent = if len == 0 {
            let sent = upload_to_end(&copying, &mut file).await;
            sent.map(|sent| confirmed.store(sent, Ordering::Relaxed))
        } else {
            upload(&copying, &mut file, 0..len, &confirmed).await
        };
        (sent, confirmed.into_inner())
    }

    /// A file to send, in a folder of its own, and what it has.
    fn source(len: usize) -> (tempfile::TempDir, PathBuf, Vec<u8>) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("source");
        let data: Vec<u8> = (0..len).map(|i| (i / 251) as u8).collect();
        std::fs::write(&path, &data).unwrap();
        (dir, path, data)
    }

    /// It is the file here that changed, not the one there.
    #[tokio::test]
    async fn a_source_that_shrinks_names_the_local_file() {
        let (_dir, path, data) = source(100 << 10);
        let (sent, _) = send(&Fake::default(), &path, data.len() as u64 + 1).await;
        assert_eq!(sent, Err(Error::Changed(path.display().to_string())));
    }

    /// One that says it is empty is read until there is no more.
    #[tokio::test]
    async fn a_source_without_a_size_is_sent_whole() {
        let fake = Fake::default();
        for len in [0, 1, 3 * (32 << 10) + 5] {
            let (_dir, path, data) = source(len);
            assert_eq!(send(&fake, &path, 0).await, (Ok(()), len as u64));
            assert!(fake.state().files["/there"] == data, "{len}");
        }
    }

    /// What a server never answers for is not left far behind: a part that is
    /// gone on from a window before its end has no hole.
    #[tokio::test]
    async fn nothing_is_written_far_past_what_is_not_answered() {
        let fake = Fake::default();
        let hole = 5 * (32 << 10);
        fake.state().unanswered = Some(hole);
        let (_dir, path, data) = source(48 << 20);
        let sent = send(&fake, &path, data.len() as u64).await;
        assert_eq!(sent, (Err(Error::Lost), hole));
        let written = fake.state().files["/there"].len() as u64;
        assert!(written <= hole + MAX_WINDOW, "{written}");
        assert!(
            written > hole + MAX_WINDOW / 2,
            "the rest was not held back"
        );
    }

    /// Answers that come one after another, the last of them long after its
    /// request, are a slow server's: the connection is there.
    #[tokio::test]
    async fn a_slow_server_is_not_a_lost_one() {
        let fake = Fake::default();
        fake.state().write_takes = Duration::from_millis(100);
        let (_dir, path, data) = source(40 * (32 << 10));
        let len = data.len() as u64;
        assert_eq!(send(&fake, &path, len).await, (Ok(()), len));
        assert!(fake.state().files["/there"] == data);
    }

    #[tokio::test]
    async fn a_silent_server_is_lost() {
        let fake = Fake::default();
        fake.state().silent_from = Some(4);
        let (_dir, path, data) = source(1 << 20);
        let started = Instant::now();
        let (sent, _) = send(&fake, &path, data.len() as u64).await;
        assert_eq!(sent, Err(Error::Lost));
        assert!(started.elapsed() < Duration::from_secs(5));
    }
}
