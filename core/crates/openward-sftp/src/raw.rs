//! The requests of a session, and how long its server may be silent.

use std::any::Any;
use std::io;
use std::pin::{Pin, pin};
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};

use russh_sftp::client::error::Error as SftpError;
use russh_sftp::client::rawsession::Limits;
use russh_sftp::client::{Config, RawSftpSession};
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};

/// However much its server says meanwhile, a request waits only this many
/// times its patience.
const AT_MOST: u32 = 10;
/// Whoever opens a folder opens another soon: a session is in use until this
/// long after its last answer.
const LATELY: Duration = Duration::from_secs(5);

/// An SFTP session that is lost when its server says nothing, not when it is
/// slow: with a lot under way, the last answer comes long after its request.
pub(crate) struct Raw {
    session: RawSftpSession,
    heard: Heard,
    asked: Mutex<Asked>,
    patience: Duration,
    /// The connection it goes over, if it is its to keep: what is being asked
    /// ends well though everyone else has let go of it. Some of it takes
    /// several steps, with a file out of its place between them.
    pub(crate) connection: OnceLock<Arc<dyn Any + Send + Sync>>,
}

impl Raw {
    /// A session on `stream` whose requests wait for as long as the server
    /// does not let `patience` go by in silence.
    pub(crate) fn new<S>(stream: S, patience: Duration) -> Self
    where
        S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    {
        let heard = Heard::default();
        let stream = Listening {
            stream,
            heard: heard.clone(),
        };
        let config = Config {
            request_timeout_secs: (patience * AT_MOST).as_secs(),
            ..Config::default()
        };
        Self {
            session: RawSftpSession::new_with_config(stream, config),
            heard,
            asked: Mutex::default(),
            patience,
            connection: OnceLock::new(),
        }
    }

    pub(crate) fn set_limits(&mut self, limits: Limits) {
        self.session.set_limits(limits);
    }

    /// The answer to `request`, which is sent when this is first polled.
    pub(crate) async fn ask<'a, T, F>(
        &'a self,
        request: impl FnOnce(&'a RawSftpSession) -> F,
    ) -> Result<T, SftpError>
    where
        F: Future<Output = Result<T, SftpError>>,
    {
        let waiting = Waiting::new(&self.asked);
        let mut answer = pin!(request(&self.session));
        let mut quiet_since = Instant::now();
        loop {
            let left = self.patience.saturating_sub(quiet_since.elapsed());
            if let Ok(answer) = tokio::time::timeout(left, answer.as_mut()).await {
                if matches!(answer, Ok(_) | Err(SftpError::Status(_))) {
                    waiting.answered();
                }
                return answer;
            }
            match self.heard.last() {
                Some(heard) if heard > quiet_since => quiet_since = heard,
                _ => return Err(SftpError::Timeout),
            }
        }
    }

    /// If it is in use at `now`, the least that an answer of its server has
    /// taken: about a round trip.
    pub(crate) fn in_use(&self, now: Instant) -> Option<Duration> {
        let asked = self.asked.lock().unwrap_or_else(PoisonError::into_inner);
        let lately = |at| now.saturating_duration_since(at) < LATELY;
        if asked.waiting > 0 || asked.last.is_some_and(lately) {
            asked.quickest
        } else {
            None
        }
    }
}

/// What has been asked on a session.
#[derive(Default)]
struct Asked {
    /// How many requests have no answer yet.
    waiting: usize,
    /// When the last of the others was answered, or given up.
    last: Option<Instant>,
    /// The least that an answer has taken.
    quickest: Option<Duration>,
}

/// A request without an answer, for as long as it lives.
struct Waiting<'a> {
    asked: &'a Mutex<Asked>,
    since: Instant,
}

impl<'a> Waiting<'a> {
    fn new(asked: &'a Mutex<Asked>) -> Self {
        let since = Instant::now();
        (asked.lock().unwrap_or_else(PoisonError::into_inner)).waiting += 1;
        Self { asked, since }
    }

    /// The server answered it.
    fn answered(&self) {
        let took = self.since.elapsed();
        let mut asked = self.asked.lock().unwrap_or_else(PoisonError::into_inner);
        asked.quickest = Some(asked.quickest.map_or(took, |least| least.min(took)));
    }
}

impl Drop for Waiting<'_> {
    fn drop(&mut self) {
        let mut asked = self.asked.lock().unwrap_or_else(PoisonError::into_inner);
        asked.waiting -= 1;
        asked.last = Some(Instant::now());
    }
}

/// When a server last said anything.
#[derive(Clone, Default)]
struct Heard(Arc<Mutex<Option<Instant>>>);

impl Heard {
    fn last(&self) -> Option<Instant> {
        *self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn mark(&self) {
        *self.0.lock().unwrap_or_else(PoisonError::into_inner) = Some(Instant::now());
    }
}

/// A stream that notes when something comes through it.
struct Listening<S> {
    stream: S,
    heard: Heard,
}

impl<S: AsyncRead + Unpin> AsyncRead for Listening<S> {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        let had = buf.filled().len();
        let read = Pin::new(&mut self.stream).poll_read(cx, buf);
        if buf.filled().len() > had {
            self.heard.mark();
        }
        read
    }
}

impl<S: AsyncWrite + Unpin> AsyncWrite for Listening<S> {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.stream).poll_write(cx, buf)
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_flush(cx)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_shutdown(cx)
    }

    fn poll_write_vectored(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        bufs: &[io::IoSlice<'_>],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.stream).poll_write_vectored(cx, bufs)
    }

    fn is_write_vectored(&self) -> bool {
        self.stream.is_write_vectored()
    }
}
