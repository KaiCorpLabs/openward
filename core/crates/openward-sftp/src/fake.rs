//! A server in this process, for what a real one cannot be made to do when a
//! test wants it: take its time, or stop answering. Its files are in memory.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use russh_sftp::protocol::{
    Attrs, Data, File, FileAttributes, Handle, Name, OpenFlags, Status, StatusCode,
};
use russh_sftp::server::Handler;
use tokio::sync::Semaphore;

use crate::Remote;

#[derive(Default)]
pub(crate) struct State {
    pub(crate) files: BTreeMap<String, Vec<u8>>,
    /// Their dates, of those that were given one.
    pub(crate) dates: BTreeMap<String, u32>,
    /// Files of somebody else's.
    pub(crate) others: BTreeSet<String>,
    /// Nothing can be opened.
    pub(crate) refuse_open: bool,
    /// Somebody else's cannot be written.
    pub(crate) refuse_others: bool,
    /// Each opening waits for one of these.
    pub(crate) hold_open: Option<Arc<Semaphore>>,
    /// Openings that came.
    pub(crate) opens: usize,
    /// This file is deleted just before it is next opened.
    pub(crate) deleted_on_open: Option<String>,
    /// What each write takes.
    pub(crate) write_takes: Duration,
    /// And each read.
    pub(crate) read_takes: Duration,
    /// From this write on, none is answered.
    pub(crate) silent_from: Option<usize>,
    /// The write that starts here is not done nor answered.
    pub(crate) unanswered: Option<u64>,
    /// Writes that came.
    pub(crate) writes: usize,
    /// The next rename is done, and it is the last thing this session does.
    pub(crate) mute_after_rename: bool,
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

impl Fake {
    fn attrs(&self, id: u32, path: &str) -> Result<Attrs, StatusCode> {
        let state = self.state();
        let file = state.files.get(path).ok_or(StatusCode::NoSuchFile)?;
        let owner = u32::from(state.others.contains(path));
        let date = state.dates.get(path).copied();
        let attrs = FileAttributes {
            size: Some(file.len() as u64),
            uid: Some(owner),
            gid: Some(owner),
            permissions: Some(0o100_644),
            atime: date,
            mtime: date,
            ..FileAttributes::empty()
        };
        Ok(Attrs { id, attrs })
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
        let hold = {
            let mut state = self.state();
            state.opens += 1;
            state.hold_open.clone()
        };
        if let Some(hold) = hold {
            hold.acquire().await.unwrap().forget();
        }
        let mut state = self.state();
        if state.refuse_open {
            return Err(StatusCode::Failure);
        }
        if state.refuse_others && state.others.contains(&path) && flags.contains(OpenFlags::WRITE) {
            return Err(StatusCode::PermissionDenied);
        }
        if state.deleted_on_open.take_if(|it| *it == path).is_some() {
            state.files.remove(&path);
        }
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

    async fn read(
        &mut self,
        id: u32,
        path: String,
        offset: u64,
        len: u32,
    ) -> Result<Data, StatusCode> {
        let takes = self.state().read_takes;
        if !takes.is_zero() {
            tokio::time::sleep(takes).await;
        }
        let state = self.state();
        let file = state.files.get(&path).ok_or(StatusCode::NoSuchFile)?;
        let rest = file.get(offset as usize..).filter(|rest| !rest.is_empty());
        let rest = rest.ok_or(StatusCode::Eof)?;
        let data = rest[..rest.len().min(len as usize)].to_vec();
        Ok(Data { id, data })
    }

    async fn stat(&mut self, id: u32, path: String) -> Result<Attrs, StatusCode> {
        self.attrs(id, &path)
    }

    async fn lstat(&mut self, id: u32, path: String) -> Result<Attrs, StatusCode> {
        self.attrs(id, &path)
    }

    async fn fstat(&mut self, id: u32, path: String) -> Result<Attrs, StatusCode> {
        self.attrs(id, &path)
    }

    async fn setstat(
        &mut self,
        id: u32,
        path: String,
        attrs: FileAttributes,
    ) -> Result<Status, StatusCode> {
        if let Some(date) = attrs.mtime {
            self.state().dates.insert(path, date);
        }
        Ok(status(id))
    }

    async fn remove(&mut self, id: u32, path: String) -> Result<Status, StatusCode> {
        let mut state = self.state();
        state.dates.remove(&path);
        let gone = state.files.remove(&path);
        gone.map(|_| status(id)).ok_or(StatusCode::NoSuchFile)
    }

    async fn rename(&mut self, id: u32, from: String, to: String) -> Result<Status, StatusCode> {
        let mute = {
            let mut state = self.state();
            if state.files.contains_key(&to) {
                return Err(StatusCode::Failure);
            }
            let file = state.files.remove(&from).ok_or(StatusCode::NoSuchFile)?;
            if let Some(date) = state.dates.remove(&from) {
                state.dates.insert(to.clone(), date);
            }
            state.files.insert(to, file);
            std::mem::take(&mut state.mute_after_rename)
        };
        if mute {
            std::future::pending::<()>().await;
        }
        Ok(status(id))
    }
}
