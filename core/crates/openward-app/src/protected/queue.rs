//! Documents on their way to the disk. What comes here is ready to be
//! written, sealed if the vault is encrypted, and a thread takes it there:
//! neither whoever saves a document, which is the interface, nor a lock waits
//! for the disk.
use std::{
    collections::BTreeMap,
    fs, io,
    path::PathBuf,
    sync::{Arc, Condvar, Mutex, MutexGuard},
    time::Duration,
};

/// What is to be done with the files of a document, in this order.
#[derive(Clone)]
pub(super) struct Work {
    /// The names of those to delete.
    pub erase: Vec<String>,
    /// What the document's own is to hold.
    pub write: Option<Vec<u8>>,
}

#[derive(Default)]
struct State {
    /// The newest of each document; the first that came, first.
    waiting: Vec<(&'static str, Work)>,
    /// What the thread is at.
    doing: Option<(&'static str, Arc<Work>)>,
    /// There is a thread. It ends when there is nothing left to do.
    busy: bool,
    /// Why the last of a document could not be done.
    failed: BTreeMap<&'static str, io::Error>,
}
impl State {
    fn has(&self, name: &str) -> bool {
        self.waiting.iter().any(|(n, _)| *n == name)
            || self.doing.as_ref().is_some_and(|(n, _)| *n == name)
    }
}

pub(super) struct Queue {
    root: PathBuf,
    state: Mutex<State>,
    /// Something was done, well or not.
    done: Condvar,
}
impl Queue {
    pub fn new(root: PathBuf) -> Arc<Self> {
        Arc::new(Self {
            root,
            state: Mutex::default(),
            done: Condvar::new(),
        })
    }
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }
    /// Leaves `work` to be done, in place of what was still waiting of the
    /// same document.
    pub fn put(self: &Arc<Self>, name: &'static str, work: Work) {
        let mut state = self.state();
        match state.waiting.iter_mut().find(|(n, _)| *n == name) {
            Some((_, waiting)) => {
                // What was to be deleted still is.
                if !work.erase.is_empty() {
                    waiting.erase = work.erase;
                }
                waiting.write = work.write;
            }
            None => state.waiting.push((name, work)),
        }
        if std::mem::replace(&mut state.busy, true) {
            return;
        }
        drop(state);
        let queue = Arc::clone(self);
        let thread = std::thread::Builder::new().name("local documents".into());
        if thread.spawn(move || queue.run()).is_err() {
            self.run();
        }
    }
    /// The newest of a document that is not on disk yet.
    pub fn pending(&self, name: &str) -> Option<Work> {
        let state = self.state();
        if let Some((_, work)) = state.waiting.iter().find(|(n, _)| *n == name) {
            return Some(work.clone());
        }
        let (doing, work) = state.doing.as_ref()?;
        (*doing == name).then(|| Work::clone(work))
    }
    fn run(&self) {
        let mut state = self.state();
        while !state.waiting.is_empty() {
            let (name, work) = state.waiting.remove(0);
            let work = Arc::new(work);
            state.doing = Some((name, Arc::clone(&work)));
            drop(state);
            let result = self.do_work(name, &work);
            state = self.state();
            state.doing = None;
            match result {
                Ok(()) => state.failed.remove(name),
                Err(e) => state.failed.insert(name, e),
            };
            self.done.notify_all();
        }
        state.busy = false;
        self.done.notify_all();
    }
    fn do_work(&self, name: &str, work: &Work) -> io::Result<()> {
        let mut result = Ok(());
        for file in &work.erase {
            match fs::remove_file(self.root.join(file)) {
                Err(e) if e.kind() != io::ErrorKind::NotFound => result = Err(e),
                _ => {}
            }
        }
        match &work.write {
            Some(bytes) => {
                super::atomic(&self.root.join(format!("{name}.json")), bytes).and(result)
            }
            None => result,
        }
    }
    /// Waits until nothing of a document is on its way, and says how the last
    /// of it went.
    pub fn flush(&self, name: &str) -> io::Result<()> {
        let state = (self.done)
            .wait_while(self.state(), |state| state.has(name))
            .unwrap_or_else(|e| e.into_inner());
        match state.failed.get(name) {
            Some(e) => Err(io::Error::new(e.kind(), e.to_string())),
            None => Ok(()),
        }
    }
    /// There is nothing to do.
    pub fn idle(&self) -> bool {
        !self.state().busy
    }
    /// Waits until there is nothing to do.
    pub fn settle(&self) {
        drop(self.done.wait_while(self.state(), |state| state.busy));
    }
    /// The same, for a while at most.
    pub fn settle_within(&self, limit: Duration) {
        drop(
            self.done
                .wait_timeout_while(self.state(), limit, |state| state.busy),
        );
    }
}
