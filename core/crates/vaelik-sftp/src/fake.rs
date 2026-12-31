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
    pub(crate) folders: BTreeSet<String>,
    /// Names that differ only in case are the same one.
    pub(crate) folds_case: bool,
    /// Their dates, of those that were given one.
    pub(crate) dates: BTreeMap<String, u32>,
    /// Files of somebody else's.
    pub(crate) others: BTreeSet<String>,
    /// Folders that take nothing new.
    pub(crate) locked: BTreeSet<String>,
    /// Files that nobody may open to write, as they were made.
    pub(crate) read_only: BTreeSet<String>,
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
    /// Folders that said all they have, and not yet that it was all.
    listed: BTreeSet<String>,
}

impl State {
    /// What the file at `path` is called, if there is one.
    fn called(&self, path: String) -> String {
        let same = |name: &&String| self.folds_case && name.eq_ignore_ascii_case(&path);
        self.files.keys().find(same).cloned().unwrap_or(path)
    }

    /// Whether something new called `path` is refused by the folder it goes in.
    fn refuses(&self, path: &str) -> bool {
        path.rsplit_once('/')
            .is_some_and(|(folder, _)| self.locked.contains(folder))
    }

    fn attrs(&self, path: &str) -> Option<FileAttributes> {
        let date = self.dates.get(path).copied();
        let (size, owner, mode) = match self.files.get(path) {
            Some(file) => (
                file.len() as u64,
                u32::from(self.others.contains(path)),
                0o100_644,
            ),
            None if self.folders.contains(path) => (0, 0, 0o040_700),
            None => return None,
        };
        Some(FileAttributes {
            size: Some(size),
            uid: Some(owner),
            gid: Some(owner),
            permissions: Some(mode),
            atime: date,
            mtime: date,
            ..FileAttributes::empty()
        })
    }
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
    fn attrs(&self, id: u32, path: String) -> Result<Attrs, StatusCode> {
        let state = self.state();
        let attrs = state.attrs(&state.called(path));
        let attrs = attrs.ok_or(StatusCode::NoSuchFile)?;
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
        attrs: FileAttributes,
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
        let path = state.called(path);
        if state.refuse_open {
            return Err(StatusCode::Failure);
        }
        if state.refuse_others && state.others.contains(&path) && flags.contains(OpenFlags::WRITE) {
            return Err(StatusCode::PermissionDenied);
        }
        let there = state.files.contains_key(&path);
        let closed = state.read_only.contains(&path) && flags.contains(OpenFlags::WRITE);
        if (there && closed) || (!there && state.refuses(&path)) {
            return Err(StatusCode::PermissionDenied);
        }
        if state.deleted_on_open.take_if(|it| *it == path).is_some() {
            state.files.remove(&path);
        }
        if !flags.contains(OpenFlags::CREATE) && !state.files.contains_key(&path) {
            return Err(StatusCode::NoSuchFile);
        }
        if !there && attrs.permissions.is_some_and(|mode| mode & 0o200 == 0) {
            state.read_only.insert(path.clone());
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
        self.attrs(id, path)
    }

    async fn lstat(&mut self, id: u32, path: String) -> Result<Attrs, StatusCode> {
        self.attrs(id, path)
    }

    async fn fstat(&mut self, id: u32, path: String) -> Result<Attrs, StatusCode> {
        self.attrs(id, path)
    }

    async fn setstat(
        &mut self,
        id: u32,
        path: String,
        attrs: FileAttributes,
    ) -> Result<Status, StatusCode> {
        let mut state = self.state();
        let path = state.called(path);
        if let Some(date) = attrs.mtime {
            state.dates.insert(path, date);
        }
        Ok(status(id))
    }

    async fn remove(&mut self, id: u32, path: String) -> Result<Status, StatusCode> {
        let mut state = self.state();
        let path = state.called(path);
        state.dates.remove(&path);
        state.read_only.remove(&path);
        let gone = state.files.remove(&path);
        gone.map(|_| status(id)).ok_or(StatusCode::NoSuchFile)
    }

    async fn rename(&mut self, id: u32, from: String, to: String) -> Result<Status, StatusCode> {
        let mute = {
            let mut state = self.state();
            let from = state.called(from);
            if state.files.contains_key(&state.called(to.clone())) {
                return Err(StatusCode::Failure);
            }
            let file = state.files.remove(&from).ok_or(StatusCode::NoSuchFile)?;
            if let Some(date) = state.dates.remove(&from) {
                state.dates.insert(to.clone(), date);
            }
            if state.read_only.remove(&from) {
                state.read_only.insert(to.clone());
            }
            state.files.insert(to, file);
            std::mem::take(&mut state.mute_after_rename)
        };
        if mute {
            std::future::pending::<()>().await;
        }
        Ok(status(id))
    }

    async fn mkdir(
        &mut self,
        id: u32,
        path: String,
        _: FileAttributes,
    ) -> Result<Status, StatusCode> {
        let mut state = self.state();
        if state.refuses(&path) {
            return Err(StatusCode::PermissionDenied);
        }
        let made = state.folders.insert(path);
        made.then(|| status(id)).ok_or(StatusCode::Failure)
    }

    async fn opendir(&mut self, id: u32, path: String) -> Result<Handle, StatusCode> {
        let there = self.state().folders.contains(&path);
        there
            .then_some(Handle { id, handle: path })
            .ok_or(StatusCode::NoSuchFile)
    }

    async fn readdir(&mut self, id: u32, path: String) -> Result<Name, StatusCode> {
        let mut state = self.state();
        if state.listed.remove(&path) {
            return Err(StatusCode::Eof);
        }
        let files = (state.files.keys().chain(&state.folders))
            .filter_map(|inside| {
                let name = inside.strip_prefix(&path)?.strip_prefix('/')?;
                (!name.contains('/')).then(|| File::new(name, state.attrs(inside).unwrap()))
            })
            .collect();
        state.listed.insert(path);
        Ok(Name { id, files })
    }
}
