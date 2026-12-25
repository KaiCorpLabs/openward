//! A server in this process, for what a real one cannot be made to do when a
//! test wants it: take its time, or stop answering. Its files are in memory.

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use russh_sftp::protocol::{File, FileAttributes, Handle, Name, OpenFlags, Status, StatusCode};
use russh_sftp::server::Handler;

use crate::Remote;

#[derive(Default)]
pub(crate) struct State {
    pub(crate) files: BTreeMap<String, Vec<u8>>,
    /// What each write takes.
    pub(crate) write_takes: Duration,
    /// From this write on, none is answered.
    pub(crate) silent_from: Option<usize>,
    /// The write that starts here is not done nor answered.
    pub(crate) unanswered: Option<u64>,
    /// Writes that came.
    pub(crate) writes: usize,
}

/// A handle is the path it is open on.
#[derive(Clone, Default)]
pub(crate) struct Fake(Arc<Mutex<State>>);

impl Fake {
    pub(crate) fn state(&self) -> MutexGuard<'_, State> {
        self.0.lock().unwrap()
    }

    /// SFTP with it, taken for lost once it says nothing for `patience`.
    pub(crate) async fn remote(&self, patience: Duration) -> Arc<Remote> {
        let (client, server) = tokio::io::duplex(1 << 20);
        russh_sftp::server::run(server, self.clone()).await;
        Remote::open_with(client, patience).await.unwrap()
    }
}

fn status(id: u32) -> Status {
    Status {
        id,
        status_code: StatusCode::Ok,
        error_message: String::new(),
        language_tag: String::new(),
    }
}

impl Handler for Fake {
    type Error = StatusCode;

    fn unimplemented(&self) -> StatusCode {
        StatusCode::OpUnsupported
    }

    async fn realpath(&mut self, id: u32, path: String) -> Result<Name, StatusCode> {
        Ok(Name {
            id,
            files: vec![File::dummy(path)],
        })
    }

    async fn open(
        &mut self,
        id: u32,
        path: String,
        flags: OpenFlags,
        _: FileAttributes,
    ) -> Result<Handle, StatusCode> {
        let mut state = self.state();
        if !flags.contains(OpenFlags::CREATE) && !state.files.contains_key(&path) {
            return Err(StatusCode::NoSuchFile);
        }
        let file = state.files.entry(path.clone()).or_default();
        if flags.contains(OpenFlags::TRUNCATE) {
            file.clear();
        }
        Ok(Handle { id, handle: path })
    }

    async fn close(&mut self, id: u32, _: String) -> Result<Status, StatusCode> {
        Ok(status(id))
    }

    async fn write(
        &mut self,
        id: u32,
        path: String,
        offset: u64,
        data: Vec<u8>,
    ) -> Result<Status, StatusCode> {
        let (takes, silent) = {
            let mut state = self.state();
            state.writes += 1;
            let silent = state.silent_from.is_some_and(|n| state.writes > n);
            (state.write_takes, silent)
        };
        if silent {
            std::future::pending::<()>().await;
        }
        if !takes.is_zero() {
            tokio::time::sleep(takes).await;
        }
        let mut state = self.state();
        if state.unanswered == Some(offset) {
            // One nobody waits for: it answers one request after another.
            return Ok(status(u32::MAX));
        }
        let file = state.files.get_mut(&path).ok_or(StatusCode::NoSuchFile)?;
        let end = offset as usize + data.len();
        if file.len() < end {
            file.resize(end, 0);
        }
        file[offset as usize..end].copy_from_slice(&data);
        Ok(status(id))
    }
}
