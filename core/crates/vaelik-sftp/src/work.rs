//! Following a long operation, and stopping it.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

use crate::{Error, Result};

/// A long operation as whoever started it follows it: how far it has got,
/// and a way to stop it. Looked at between requests, so it stops within the
/// answers already on their way and leaves no handle open on the server.
#[derive(Debug, Default)]
pub struct Work {
    cancelled: AtomicBool,
    done: AtomicU64,
    found: AtomicU64,
}

impl Work {
    /// Stops it soon: what it was asked for ends with [`Error::Cancelled`],
    /// and what it had changed by then stays so.
    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Relaxed);
    }

    /// How many things are done, and how many are known of. What a folder
    /// holds is not known until it is listed, so both grow.
    pub fn progress(&self) -> (u64, u64) {
        // In this order: `done` never passes what is read of `found`.
        let done = self.done.load(Ordering::Acquire);
        (done, self.found.load(Ordering::Relaxed))
    }

    pub(crate) fn check(&self) -> Result<()> {
        if self.cancelled.load(Ordering::Relaxed) {
            Err(Error::Cancelled)
        } else {
            Ok(())
        }
    }

    pub(crate) fn found(&self, n: usize) {
        self.found.fetch_add(n as u64, Ordering::Relaxed);
    }

    pub(crate) fn did(&self, n: usize) {
        self.done.fetch_add(n as u64, Ordering::Release);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_counts_and_stops() {
        let work = Work::default();
        work.found(3);
        work.did(1);
        assert_eq!(work.progress(), (1, 3));
        assert_eq!(work.check(), Ok(()));
        work.cancel();
        assert_eq!(work.check(), Err(Error::Cancelled));
        assert_eq!(work.progress(), (1, 3), "what is done stays done");
    }
}
