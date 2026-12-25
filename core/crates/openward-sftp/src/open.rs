//! Files and folders open on a server: closed whatever becomes of whoever
//! was using them. A server gives a session only so many at once.

use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};

use russh_sftp::client::RawSftpSession;
use russh_sftp::client::error::Error as SftpError;
use russh_sftp::protocol::Handle;

use crate::{Error, Result};

/// A file or folder open on the server. Dropped (its reader is done, the job
/// was paused), it is closed without waiting for the answer.
pub(crate) struct Open {
    raw: Arc<RawSftpSession>,
    handle: String,
}

impl Open {
    /// Waits for the answer to `request`, which opens something. Given up
    /// once sent, its answer still comes, and what it opened is closed.
    /// It is sent from here and not from a task of its own: that one could
    /// make a part after a cancel deleted it.
    pub(crate) async fn when<F>(
        raw: &Arc<RawSftpSession>,
        request: F,
    ) -> std::result::Result<Self, SftpError>
    where
        F: Future<Output = std::result::Result<Handle, SftpError>> + Send + 'static,
    {
        let opening = Opening {
            raw: Arc::clone(raw),
            request: Some(Box::pin(request)),
            sent: false,
        };
        Ok(Self {
            raw: Arc::clone(raw),
            handle: opening.await?.handle,
        })
    }

    /// What the server calls it.
    pub(crate) fn id(&self) -> &str {
        &self.handle
    }

    /// Closes it; what was written may only fail to be there now.
    pub(crate) async fn close(mut self, path: &str) -> Result<()> {
        let handle = std::mem::take(&mut self.handle);
        let closed = self.raw.close(handle).await;
        closed.map(|_| ()).map_err(|e| Error::sftp(path, e))
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        let handle = std::mem::take(&mut self.handle);
        if !handle.is_empty() {
            close_later(Arc::clone(&self.raw), async move { Ok(handle) });
        }
    }
}

/// Closes what `handle` ends up being, in a task of its own.
fn close_later<F>(raw: Arc<RawSftpSession>, handle: F)
where
    F: Future<Output = std::result::Result<String, SftpError>> + Send + 'static,
{
    // Without a runtime the session, which runs on it, is gone too.
    if let Ok(runtime) = tokio::runtime::Handle::try_current() {
        runtime.spawn(async move {
            if let Ok(handle) = handle.await {
                let _ = raw.close(handle).await;
            }
        });
    }
}

type Request = Pin<Box<dyn Future<Output = std::result::Result<Handle, SftpError>> + Send>>;

/// The answer to come of something being opened.
struct Opening {
    raw: Arc<RawSftpSession>,
    request: Option<Request>,
    sent: bool,
}

impl Future for Opening {
    type Output = std::result::Result<Handle, SftpError>;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        self.sent = true;
        let request = self.request.as_mut().expect("polled after its answer");
        let answer = std::task::ready!(request.as_mut().poll(cx));
        self.request = None;
        Poll::Ready(answer)
    }
}

impl Drop for Opening {
    fn drop(&mut self) {
        if let Some(request) = self.request.take().filter(|_| self.sent) {
            close_later(Arc::clone(&self.raw), async move {
                request.await.map(|h| h.handle)
            });
        }
    }
}
