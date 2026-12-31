//! Encrypted local documents and streaming recordings. The master-derived key
//! exists only while unlocked. Active writers retain only their recording key.
use std::{
    collections::BTreeMap,
    fs::{self, File},
    io::{self, Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, MutexGuard,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};
use vaelik_crypto::local::{LocalKey, MAX_LOCAL_BYTES};
use zeroize::Zeroizing;

mod queue;
use queue::{Queue, Work};

fn err(_: impl std::fmt::Display) -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "protected data authentication or format failed",
    )
}
/// What this thread has opened, for the tests that say how much of it an
/// unlock takes: files, and pieces decrypted (a key, an entry, a document,
/// a frame of a recording).
#[cfg(test)]
pub(crate) mod opened {
    use std::cell::Cell;

    thread_local! {
        static OPENED: Cell<(u32, u32)> = const { Cell::new((0, 0)) };
    }
    pub(crate) fn file() {
        let (files, pieces) = OPENED.get();
        OPENED.set((files + 1, pieces));
    }
    pub(crate) fn piece() {
        let (files, pieces) = OPENED.get();
        OPENED.set((files, pieces + 1));
    }
    /// Since the last time it was asked for.
    pub(crate) fn take() -> (u32, u32) {
        OPENED.take()
    }
}

/// Why a local file was set aside (spec/protected-local-v1.md): it stays
/// where it is, and is neither opened, deleted nor written over.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum Damage {
    #[error("its authentication failed")]
    Unauthenticated,
    /// A recording without the file that holds its key.
    #[error("its key is missing")]
    MissingKey,
    /// Authentic, and not what should be there.
    #[error("it is not what it should be")]
    Malformed,
    /// A link, a folder or too big a file: never followed nor read.
    #[error("it is a link, a folder or too large")]
    Refused,
    /// From before the vault was encrypted, and it could not be encrypted
    /// now: what it holds is still in the clear.
    #[error("it could not be encrypted")]
    Unsealed,
    #[error("it could not be read")]
    Unreadable,
}
impl Damage {
    pub(crate) fn of(e: &io::Error) -> Self {
        e.get_ref()
            .and_then(|e| e.downcast_ref::<Self>())
            .copied()
            .unwrap_or(Self::Unreadable)
    }
}
impl From<Damage> for io::Error {
    fn from(damage: Damage) -> Self {
        Self::new(io::ErrorKind::InvalidData, damage)
    }
}

/// What reading or writing a document that was set aside answers.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
#[error("the document was set aside: {0}")]
pub struct SetAside(pub Damage);

enum Mode {
    Legacy,
    Locked,
    Ready(LocalKey),
}
impl Mode {
    fn key(&self) -> io::Result<&LocalKey> {
        match self {
            Self::Ready(key) => Ok(key),
            _ => Err(io::ErrorKind::PermissionDenied.into()),
        }
    }
}
pub struct Files {
    root: PathBuf,
    /// Taken before `aside` and `queue`. Not held while a document or a
    /// recording's key is written: a lock takes it, and so does the interface
    /// to read or save a document, and neither is to wait for that.
    mode: Mutex<Mode>,
    /// Files of the documents that do not open, by name; known while
    /// unlocked.
    aside: Mutex<BTreeMap<String, Damage>>,
    /// Documents to be written, as they go to the disk. What is put here is
    /// put with `mode` held, and none of a document set aside.
    queue: Arc<Queue>,
}
impl Files {
    pub fn new(root: &Path, encrypted: bool) -> Arc<Self> {
        Arc::new(Self {
            root: root.to_owned(),
            mode: Mutex::new(if encrypted {
                Mode::Locked
            } else {
                Mode::Legacy
            }),
            aside: Mutex::default(),
            queue: Queue::new(root.to_owned()),
        })
    }
    pub fn legacy() -> Arc<Self> {
        Self::new(Path::new(""), false)
    }
    pub fn bind(&self, key: LocalKey) {
        *self.mode.lock().unwrap_or_else(|e| e.into_inner()) = Mode::Ready(key);
    }
    pub fn lock(&self) {
        let mut m = self.mode.lock().unwrap_or_else(|e| e.into_inner());
        if !matches!(*m, Mode::Legacy) {
            *m = Mode::Locked;
        }
        self.aside().clear();
    }
    fn mode(&self) -> MutexGuard<'_, Mode> {
        self.mode.lock().unwrap_or_else(|e| e.into_inner())
    }
    /// The mode, with nothing on its way to the disk, for whoever is to judge
    /// the files there: one queued in the clear before the vault was encrypted
    /// is among them, and none lands later over one that is set aside.
    fn settled(&self) -> MutexGuard<'_, Mode> {
        loop {
            self.queue.settle();
            let mode = self.mode();
            // Something may have come before the mode was taken. From here on
            // nothing does: it is put with the mode held.
            if self.queue.idle() {
                return mode;
            }
        }
    }
    fn aside(&self) -> MutexGuard<'_, BTreeMap<String, Damage>> {
        self.aside.lock().unwrap_or_else(|e| e.into_inner())
    }
    fn check_aside(&self, file: &str) -> io::Result<()> {
        match self.aside().get(file) {
            Some(damage) => Err(io::Error::other(SetAside(*damage))),
            None => Ok(()),
        }
    }
    /// The files set aside, by name, and why.
    pub fn set_aside(&self) -> Vec<(String, Damage)> {
        self.aside().iter().map(|(n, d)| (n.clone(), *d)).collect()
    }
    pub fn encrypted(&self) -> bool {
        !matches!(
            *self.mode.lock().unwrap_or_else(|e| e.into_inner()),
            Mode::Legacy
        )
    }
    pub fn available(&self) -> bool {
        !matches!(
            *self.mode.lock().unwrap_or_else(|e| e.into_inner()),
            Mode::Locked
        )
    }
    pub fn document(&self, name: &str) -> io::Result<Option<Zeroizing<String>>> {
        let m = self.mode();
        if matches!(*m, Mode::Locked) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        let name = document_name(name)?;
        let file = format!("{name}.json");
        self.check_aside(&file)?;
        let bytes = match self.queue.pending(name) {
            Some(work) => work.write,
            None => read_optional(&self.root.join(&file), MAX_LOCAL_BYTES + 45)?,
        };
        let Some(bytes) = bytes else {
            return Ok(None);
        };
        let clear = match &*m {
            Mode::Legacy => {
                if bytes.starts_with(b"VKLD") {
                    return Err(err("encrypted data in legacy mode"));
                }
                Zeroizing::new(bytes)
            }
            Mode::Locked => return Err(io::ErrorKind::PermissionDenied.into()),
            Mode::Ready(k) => match k.open(name.as_bytes(), &bytes) {
                Ok(clear) => clear,
                // Changed since it was unlocked: nothing writes over it.
                Err(_) => {
                    let damage = Damage::Unauthenticated;
                    self.aside().insert(file, damage);
                    return Err(io::Error::other(SetAside(damage)));
                }
            },
        };
        let mut json = serde_json::Deserializer::from_slice(&clear);
        use serde::Deserialize;
        let valid = serde::de::IgnoredAny::deserialize(&mut json)
            .and_then(|_| json.end())
            .is_ok();
        if !valid {
            let quarantine = self.root.join(format!("{name}.json.bad"));
            if fs::symlink_metadata(&quarantine).is_err() {
                let protected = match &*m {
                    Mode::Ready(k) => k.seal(name.as_bytes(), &clear).map_err(err)?,
                    _ => clear.to_vec(),
                };
                atomic_new(&quarantine, &protected)?;
            }
            return Ok(None);
        }
        std::str::from_utf8(&clear)
            .map(|s| Zeroizing::new(s.to_owned()))
            .map(Some)
            .map_err(err)
    }
    /// Saves a document. It returns before it is on disk, which
    /// [`flush_document`](Self::flush_document) waits for; read again
    /// meanwhile, it is this one.
    pub fn write_document(&self, name: &str, text: &str) -> io::Result<()> {
        if text.len() > MAX_LOCAL_BYTES {
            return Err(err("document too large"));
        }
        let mut json = serde_json::Deserializer::from_str(text);
        use serde::Deserialize;
        serde::de::IgnoredAny::deserialize(&mut json)
            .and_then(|_| json.end())
            .map_err(err)?;
        let name = document_name(name)?;
        let m = self.mode();
        if !matches!(*m, Mode::Locked) {
            self.check_aside(&format!("{name}.json"))?;
        }
        let bytes = match &*m {
            Mode::Legacy => text.as_bytes().to_vec(),
            Mode::Ready(k) => k.seal(name.as_bytes(), text.as_bytes()).map_err(err)?,
            Mode::Locked => return Err(io::ErrorKind::PermissionDenied.into()),
        };
        // With the mode held: what is queued is of this mode or of an older one.
        self.queue.put(
            name,
            Work {
                erase: Vec::new(),
                write: Some(bytes),
            },
        );
        Ok(())
    }
    /// Deletes a document, as [`write_document`](Self::write_document) saves
    /// one; what of it was set aside stays until it is discarded.
    pub fn erase_document(&self, name: &str) -> io::Result<()> {
        let name = document_name(name)?;
        let mode = self.mode();
        if matches!(*mode, Mode::Locked) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        let aside = self.aside();
        let erase = DOCUMENT_SUFFIXES
            .iter()
            .map(|suffix| format!("{name}{suffix}"))
            .filter(|file| !aside.contains_key(file))
            .collect();
        self.queue.put(name, Work { erase, write: None });
        Ok(())
    }
    /// Waits until a document is on disk as it was last saved, or deleted. The
    /// error is why it is not. It says so locked too: the lock does not wait.
    pub fn flush_document(&self, name: &str) -> io::Result<()> {
        self.queue.flush(document_name(name)?)
    }
    /// Waits until every document is on disk, for `limit` at most.
    pub(crate) fn settle_within(&self, limit: Duration) {
        self.queue.settle_within(limit);
    }
    /// Checks every document, encrypting those from before the vault was.
    /// One that does not open is set aside, and the rest go on.
    pub fn migrate_documents(&self) {
        for name in LOCAL_DOCUMENTS {
            for suffix in DOCUMENT_SUFFIXES {
                self.admit(name, suffix);
            }
        }
    }
    /// Looks again at the documents that were set aside.
    pub fn retry_set_aside(&self) {
        for name in LOCAL_DOCUMENTS {
            for suffix in DOCUMENT_SUFFIXES {
                if self.aside().contains_key(&format!("{name}{suffix}")) {
                    self.admit(name, suffix);
                }
            }
        }
    }
    /// Deletes a file that is set aside, still, by its name; false if it
    /// is not.
    pub fn discard_set_aside(&self, file: &str) -> io::Result<bool> {
        let _mode = self.mode.lock().unwrap_or_else(|e| e.into_inner());
        let mut aside = self.aside();
        if !aside.contains_key(file) {
            return Ok(false);
        }
        // Never through a link, and never a folder.
        match fs::remove_file(self.root.join(file)) {
            Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
            _ => {}
        }
        aside.remove(file);
        Ok(true)
    }
    fn admit(&self, name: &str, suffix: &str) {
        let mode = self.settled();
        let Ok(key) = mode.key() else { return };
        let file = format!("{name}{suffix}");
        let admitted = admit(&self.root.join(&file), name, key);
        let mut aside = self.aside();
        match admitted {
            Ok(()) => aside.remove(&file),
            Err(e) => aside.insert(file, Damage::of(&e)),
        };
    }
    pub fn new_recording(&self, dir: &Path, id: &str) -> io::Result<Option<Arc<LocalKey>>> {
        let (key, sealed) = match &*self.mode() {
            Mode::Legacy => return Ok(None),
            Mode::Locked => return Err(io::ErrorKind::PermissionDenied.into()),
            Mode::Ready(master) => {
                valid_id(id)?;
                let key = Arc::new(LocalKey::generate().map_err(err)?);
                let sealed = master.seal(id.as_bytes(), key.secret()).map_err(err)?;
                (key, sealed)
            }
        };
        // Without the mode. It may lock meanwhile, and what is written is good
        // all the same: once encrypted, a vault has the same local key for
        // ever, whatever its password.
        atomic_new(&dir.join(format!("{id}.key")), &sealed)?;
        Ok(Some(key))
    }
    pub fn recording_key(&self, dir: &Path, id: &str) -> io::Result<Option<Arc<LocalKey>>> {
        let m = self.mode.lock().unwrap_or_else(|e| e.into_inner());
        match &*m {
            Mode::Legacy => Ok(None),
            Mode::Locked => Err(io::ErrorKind::PermissionDenied.into()),
            Mode::Ready(master) => {
                valid_id(id)?;
                let b =
                    read_optional(&dir.join(format!("{id}.key")), 77)?.ok_or(Damage::MissingKey)?;
                #[cfg(test)]
                opened::piece();
                let clear = master
                    .open(id.as_bytes(), &b)
                    .map_err(|_| Damage::Unauthenticated)?;
                if clear.len() != 32 {
                    return Err(Damage::Malformed.into());
                }
                let mut key = Zeroizing::new([0; 32]);
                key.copy_from_slice(&clear);
                Ok(Some(Arc::new(LocalKey::from_secret(key))))
            }
        }
    }
}
const LOCAL_DOCUMENTS: &[&str] = &["history", "recent", "ssh_sessions"];
const DOCUMENT_SUFFIXES: &[&str] = &[".json", ".json.tmp", ".json.bad"];
fn document_name(name: &str) -> io::Result<&'static str> {
    let known = LOCAL_DOCUMENTS.iter().find(|known| **known == name);
    known.copied().ok_or_else(|| err("unknown document"))
}
/// Every file a document may be in.
pub(crate) fn document_files() -> impl Iterator<Item = String> {
    LOCAL_DOCUMENTS.iter().flat_map(|name| {
        DOCUMENT_SUFFIXES
            .iter()
            .map(move |suffix| format!("{name}{suffix}"))
    })
}

/// Encrypted by 0.4, with the headers of then (spec/README.md): not the
/// cleartext it would pass for, and no key of this vault opens it.
fn of_0_4(bytes: &[u8]) -> bool {
    bytes.starts_with(b"OWLD") || bytes.starts_with(b"OWLF")
}

/// Leaves the file at `path` encrypted and checked, if there is one.
fn admit(path: &Path, name: &str, key: &LocalKey) -> io::Result<()> {
    let Some(bytes) = read_optional(path, MAX_LOCAL_BYTES + 45)? else {
        return Ok(());
    };
    let bytes = Zeroizing::new(bytes);
    if bytes.starts_with(b"VKLD") {
        #[cfg(test)]
        opened::piece();
        key.open(name.as_bytes(), &bytes)
            .map_err(|_| Damage::Unauthenticated)?;
        return Ok(());
    }
    if of_0_4(&bytes) {
        return Err(Damage::Unauthenticated.into());
    }
    // Preserve malformed and staged legacy data encrypted as well; never
    // create a new plaintext .bad copy and never discard source on error.
    let seal = || -> io::Result<()> {
        let sealed = key.seal(name.as_bytes(), &bytes).map_err(err)?;
        key.open(name.as_bytes(), &sealed).map_err(err)?;
        atomic(path, &sealed)
    };
    seal().map_err(|_| Damage::Unsealed.into())
}
pub(crate) fn valid_id(id: &str) -> io::Result<()> {
    let parsed = id.parse::<crate::vault::proto::ItemId>().map_err(err)?;
    if parsed.to_string() != id {
        return Err(err("invalid log id"));
    }
    Ok(())
}
pub(crate) fn encrypted_prefix(path: &Path) -> io::Result<bool> {
    let md = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(false),
        Err(e) => return Err(e),
    };
    if !md.is_file() {
        return Err(Damage::Refused.into());
    }
    let mut bytes = Vec::new();
    #[cfg(test)]
    opened::file();
    File::open(path)?.take(5).read_to_end(&mut bytes)?;
    Ok(bytes.starts_with(b"VKLD") || bytes.starts_with(b"VKLF") || of_0_4(&bytes))
}
pub(crate) fn read_optional(path: &Path, max: usize) -> io::Result<Option<Vec<u8>>> {
    let md = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    if !md.is_file() || md.len() > max as u64 {
        return Err(Damage::Refused.into());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if md.nlink() != 1 {
            return Err(Damage::Refused.into());
        }
    }
    #[cfg(test)]
    opened::file();
    let mut f = File::open(path)?;
    let mut b = Vec::new();
    Read::by_ref(&mut f)
        .take(max as u64 + 1)
        .read_to_end(&mut b)?;
    if b.len() > max {
        return Err(Damage::Refused.into());
    }
    Ok(Some(b))
}
// Make newly installed wrappers durable before any recording can use their
// keys. As in the vault installer, Unix needs the directory synced as well.
fn sync_parent(path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    {
        #[cfg(test)]
        disk::syncing(path);
        File::open(path.parent().ok_or_else(|| err("missing parent"))?)?.sync_all()
    }
    #[cfg(not(unix))]
    {
        let _ = path;
        Ok(())
    }
}
pub(crate) fn atomic(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut f =
        tempfile::NamedTempFile::new_in(path.parent().ok_or_else(|| err("missing parent"))?)?;
    f.write_all(bytes)?;
    #[cfg(test)]
    disk::syncing(path);
    f.as_file().sync_all()?;
    f.persist(path).map_err(|e| e.error)?;
    sync_parent(path)
}
fn atomic_new(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut f =
        tempfile::NamedTempFile::new_in(path.parent().ok_or_else(|| err("missing parent"))?)?;
    f.write_all(bytes)?;
    #[cfg(test)]
    disk::syncing(path);
    f.as_file().sync_all()?;
    f.persist_noclobber(path).map_err(|e| e.error)?;
    sync_parent(path)
}

/// The syncs of what is written, for the tests that count who waits for them,
/// and a disk that does not answer.
#[cfg(test)]
mod disk {
    use std::{
        path::{Path, PathBuf},
        sync::{Condvar, Mutex, MutexGuard},
        thread::{self, ThreadId},
        time::{Duration, Instant},
    };

    struct Seen {
        syncs: Vec<(PathBuf, ThreadId)>,
        /// The folders where they do not end.
        stopped: Vec<PathBuf>,
    }
    static SEEN: Mutex<Seen> = Mutex::new(Seen {
        syncs: Vec::new(),
        stopped: Vec::new(),
    });
    static GOES_ON: Condvar = Condvar::new();
    fn seen() -> MutexGuard<'static, Seen> {
        SEEN.lock().unwrap_or_else(|e| e.into_inner())
    }
    /// The file at `path`, or its folder for it, is about to be synced.
    pub fn syncing(path: &Path) {
        let mut seen = seen();
        seen.syncs.push((path.to_owned(), thread::current().id()));
        drop(GOES_ON.wait_while(seen, |seen| {
            let folder = path.parent();
            seen.stopped.iter().any(|f| Some(f.as_path()) == folder)
        }));
    }
    /// The thread of each sync in `folder` so far.
    pub fn syncs(folder: &Path) -> Vec<ThreadId> {
        seen()
            .syncs
            .iter()
            .filter(|(path, _)| path.parent() == Some(folder))
            .map(|(_, thread)| *thread)
            .collect()
    }
    /// Until dropped, no sync in its folder ends.
    pub struct Stopped(PathBuf);
    pub fn stop(folder: &Path) -> Stopped {
        seen().stopped.push(folder.to_owned());
        Stopped(folder.to_owned())
    }
    impl Stopped {
        /// Waits until something is stuck there.
        pub fn reached(&self) {
            let before = Instant::now();
            while syncs(&self.0).is_empty() {
                assert!(before.elapsed() < Duration::from_secs(20), "no sync");
                thread::sleep(Duration::from_millis(5));
            }
        }
    }
    impl Drop for Stopped {
        fn drop(&mut self) {
            seen().stopped.retain(|folder| *folder != self.0);
            GOES_ON.notify_all();
        }
    }
}

const CHUNK: usize = 64 * 1024;
const STREAM: &[u8] = b"VKLF\x01";
pub(crate) enum Writer {
    Plain(File),
    Sealed(StreamWriter),
}
impl Writer {
    pub fn create(path: &Path, key: Option<Arc<LocalKey>>) -> io::Result<Self> {
        let file = crate::logs::create(path)?;
        match key {
            None => Ok(Self::Plain(file)),
            Some(key) => Ok(Self::Sealed(StreamWriter::new(file, key, label(path)?)?)),
        }
    }
    pub fn finish(&mut self) -> io::Result<()> {
        match self {
            Self::Plain(f) => f.sync_all(),
            Self::Sealed(s) => s.finish(),
        }
    }
}
impl Write for Writer {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        match self {
            Self::Plain(f) => f.write(b),
            Self::Sealed(s) => s.write(b),
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            Self::Plain(f) => f.flush(),
            Self::Sealed(s) => s.flush(),
        }
    }
}
fn label(path: &Path) -> io::Result<Vec<u8>> {
    Ok(path
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or_else(|| err("invalid name"))?
        .as_bytes()
        .to_vec())
}
pub(crate) struct StreamWriter {
    file: File,
    key: Arc<LocalKey>,
    label: Vec<u8>,
    header: Vec<u8>,
    seq: u64,
    done: bool,
    /// A frame was not written whole: any other after it could not be read.
    broken: bool,
}
impl StreamWriter {
    fn new(mut file: File, key: Arc<LocalKey>, label: Vec<u8>) -> io::Result<Self> {
        let mut h = STREAM.to_vec();
        let mut random = [0; 16];
        getrandom::fill(&mut random).map_err(err)?;
        h.extend(random);
        file.write_all(&h)?;
        Ok(Self {
            file,
            key,
            label,
            header: h,
            seq: 0,
            done: false,
            broken: false,
        })
    }
    fn frame(&mut self, b: &[u8]) -> io::Result<()> {
        if self.broken {
            return Err(err("broken stream"));
        }
        let aad = [self.label.as_slice(), &self.header, &self.seq.to_be_bytes()].concat();
        let ct = self.key.seal(&aad, b).map_err(err)?;
        let mut frame = Vec::with_capacity(4 + ct.len());
        frame.extend((ct.len() as u32).to_be_bytes());
        frame.extend(ct);
        self.file
            .write_all(&frame)
            .inspect_err(|_| self.broken = true)?;
        self.seq = self
            .seq
            .checked_add(1)
            .ok_or_else(|| err("stream exhausted"))?;
        Ok(())
    }
    fn finish(&mut self) -> io::Result<()> {
        if !self.done {
            self.frame(&[1])?;
            self.file.sync_all()?;
            self.done = true;
        }
        Ok(())
    }
}
impl Write for StreamWriter {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        if self.done {
            return Err(err("closed stream"));
        }
        let n = b.len().min(CHUNK);
        if n == 0 {
            return Ok(0);
        }
        let mut clear = Zeroizing::new(Vec::with_capacity(n + 1));
        clear.push(0);
        clear.extend(&b[..n]);
        self.frame(&clear)?;
        Ok(n)
    }
    fn flush(&mut self) -> io::Result<()> {
        self.file.flush()
    }
}

struct StreamReader {
    file: File,
    key: Arc<LocalKey>,
    label: Vec<u8>,
    header: Vec<u8>,
    seq: u64,
    buf: Zeroizing<Vec<u8>>,
    at: usize,
    ended: bool,
    partial: bool,
}
impl StreamReader {
    fn new(mut file: File, key: Arc<LocalKey>, label: Vec<u8>, partial: bool) -> io::Result<Self> {
        let mut h = vec![0; 21];
        file.read_exact(&mut h)?;
        if !h.starts_with(STREAM) {
            return Err(err("invalid stream"));
        }
        Ok(Self {
            file,
            key,
            label,
            header: h,
            seq: 0,
            buf: Zeroizing::new(Vec::new()),
            at: 0,
            ended: false,
            partial,
        })
    }
    fn next(&mut self) -> io::Result<bool> {
        if self.ended {
            return Ok(false);
        }
        let mut len = [0; 4];
        match self.file.read_exact(&mut len) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof && self.partial => return Ok(false),
            Err(e) => return Err(e),
        }
        let n = u32::from_be_bytes(len) as usize;
        if !(46..=CHUNK + 46).contains(&n) {
            return Err(err("invalid frame length"));
        }
        let mut ct = vec![0; n];
        match self.file.read_exact(&mut ct) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof && self.partial => return Ok(false),
            Err(e) => return Err(e),
        }
        let aad = [self.label.as_slice(), &self.header, &self.seq.to_be_bytes()].concat();
        #[cfg(test)]
        opened::piece();
        let clear = self.key.open(&aad, &ct).map_err(err)?;
        self.seq = self
            .seq
            .checked_add(1)
            .ok_or_else(|| err("stream exhausted"))?;
        match clear.first() {
            Some(0) => {
                self.buf = clear;
                self.at = 1;
                Ok(true)
            }
            Some(1) if clear.len() == 1 => {
                let mut extra = [0];
                if self.file.read(&mut extra)? != 0 {
                    return Err(err("trailing stream data"));
                }
                self.ended = true;
                Ok(false)
            }
            _ => Err(err("invalid frame")),
        }
    }
}
impl Read for StreamReader {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        if b.is_empty() {
            return Ok(0);
        }
        while self.at == self.buf.len() {
            if !self.next()? {
                return Ok(0);
            }
        }
        let n = b.len().min(self.buf.len() - self.at);
        b[..n].copy_from_slice(&self.buf[self.at..self.at + n]);
        self.at += n;
        Ok(n)
    }
}
/// The recording that was being opened is not wanted any more.
pub(crate) fn given_up() -> io::Error {
    io::Error::other("closed while it was being opened")
}
/// A recording's file, open and authenticated whole, to be read as many
/// times as it takes. It keeps its key: whoever has one lets it go when the
/// vault locks.
pub(crate) struct Source {
    file: File,
    key: Option<Arc<LocalKey>>,
    label: Vec<u8>,
    partial: bool,
}
impl Source {
    /// It gives up as soon as `stop` is set: a long one takes its time.
    pub fn open(
        path: &Path,
        key: Option<Arc<LocalKey>>,
        partial: bool,
        stop: &AtomicBool,
    ) -> io::Result<Self> {
        let md = fs::symlink_metadata(path)?;
        if !md.is_file() {
            return Err(err("invalid recording"));
        }
        #[cfg(test)]
        opened::file();
        let source = Self {
            file: File::open(path)?,
            key,
            label: label(path)?,
            partial,
        };
        if source.key.is_some() {
            // Validate every available authenticated frame before parsers that
            // deliberately tolerate a cut gzip/JSON line can consume any plaintext.
            let mut all = source.start()?;
            let mut piece = Zeroizing::new(vec![0_u8; CHUNK]);
            while all.read(&mut piece)? > 0 {
                if stop.load(Ordering::Relaxed) {
                    return Err(given_up());
                }
            }
        }
        Ok(source)
    }
    /// Reads it from its start; each frame is authenticated again on the way.
    /// One at a time: they share the file's position.
    pub fn start(&self) -> io::Result<Box<dyn Read + Send>> {
        let mut file = self.file.try_clone()?;
        file.seek(SeekFrom::Start(0))?;
        let Some(key) = &self.key else {
            return Ok(Box::new(file));
        };
        Ok(Box::new(StreamReader::new(
            file,
            Arc::clone(key),
            self.label.clone(),
            self.partial,
        )?))
    }
}
/// The same, to be read once.
#[cfg(test)]
pub(crate) fn reader(
    path: &Path,
    key: Option<Arc<LocalKey>>,
    partial: bool,
) -> io::Result<Box<dyn Read + Send>> {
    Source::open(path, key, partial, &AtomicBool::new(false))?.start()
}
pub(crate) fn seal_file(path: &Path, key: Arc<LocalKey>) -> io::Result<()> {
    let md = fs::symlink_metadata(path)?;
    if !md.is_file() {
        return Err(Damage::Refused.into());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if md.nlink() != 1 {
            return Err(Damage::Refused.into());
        }
    }
    #[cfg(test)]
    opened::file();
    let mut source = File::open(path)?;
    let mut magic = [0; 5];
    let n = source.read(&mut magic)?;
    source.seek(SeekFrom::Start(0))?;
    if n == 5 && magic == STREAM {
        return Ok(());
    }
    let mut temp =
        tempfile::NamedTempFile::new_in(path.parent().ok_or_else(|| err("missing parent"))?)?;
    {
        let mut out =
            StreamWriter::new(temp.as_file().try_clone()?, Arc::clone(&key), label(path)?)?;
        io::copy(&mut source, &mut out)?;
        out.finish()?;
    }
    temp.flush()?;
    temp.as_file_mut().seek(SeekFrom::Start(0))?;
    // The staged ciphertext is authenticated in full before replacing source.
    let mut check = StreamReader::new(
        temp.as_file().try_clone()?,
        Arc::clone(&key),
        label(path)?,
        false,
    )?;
    io::copy(&mut check, &mut io::sink())?;
    // Windows requires the verification/source handles closed before replace.
    drop(check);
    drop(source);
    // Close the staging file itself too; TempPath keeps cleanup-on-error.
    let stage = temp.into_temp_path();
    stage.persist(path).map_err(|e| e.error)?;
    sync_parent(path)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        App, Local,
        logs::{Begin, End, Place},
        vault::Vault,
    };
    use vaelik_crypto::{password::KdfParams, unlock::RecoveryKit};
    fn fixture() -> (tempfile::TempDir, App) {
        let d = tempfile::tempdir().unwrap();
        let path = d.path().join("vault.db");
        drop(Vault::open(&path).unwrap());
        drop(
            Vault::migrate_with_recovery(
                &path,
                b"public password",
                KdfParams::new(65536, 1).unwrap(),
                &RecoveryKit::generate().unwrap(),
            )
            .unwrap(),
        );
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        (d, app)
    }
    /// CX-132: only a vault that may lock by itself is looked at to see
    /// whether it is time to, and that one still locks.
    #[test]
    fn only_a_vault_that_may_lock_is_looked_at() {
        let (_d, app) = fixture();
        let security = app.security();
        let rest = || std::thread::sleep(std::time::Duration::from_millis(2500));
        let wait = |what: &str, done: &dyn Fn() -> bool| {
            let deadline = std::time::Instant::now() + std::time::Duration::from_secs(20);
            while !done() {
                assert!(std::time::Instant::now() < deadline, "{what}");
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
        };
        let before = security.looks();
        rest();
        let looks = security.looks() - before;
        vaelik_measure::measured("CX-132", "locked vault for 2.5 s, looks", looks);
        assert_eq!(looks, 0);
        security.unlock(b"public password").unwrap();
        wait("no look", &|| security.looks() > before);
        // It is not to lock: after the look that was on its way, no more.
        security.set_auto_lock(0).unwrap();
        rest();
        let before = security.looks();
        rest();
        assert_eq!(security.looks(), before);
        security.set_auto_lock(1).unwrap();
        wait("no lock", &|| {
            security.status().phase == crate::security::Phase::Locked
        });
    }
    fn key() -> LocalKey {
        LocalKey::from_secret(Zeroizing::new([7; 32]))
    }
    /// Local documents with a key and no vault behind them.
    fn documents() -> (tempfile::TempDir, Arc<Files>) {
        let d = tempfile::tempdir().unwrap();
        let files = Files::new(d.path(), true);
        files.bind(key());
        (d, files)
    }
    fn text(files: &Files, name: &str) -> String {
        files.document(name).unwrap().unwrap().to_string()
    }
    /// DT-114: with a disk that does not answer, the interface saves and reads
    /// its documents, and the vault locks. What waits meanwhile is sealed, and
    /// of all that was saved only the last is written.
    #[test]
    fn neither_saving_a_document_nor_locking_waits_for_the_disk() {
        let (d, files) = documents();
        let stopped = disk::stop(d.path());
        files.write_document("history", "[0]").unwrap();
        stopped.reached();
        for n in 1..=50 {
            files.write_document("history", &format!("[{n}]")).unwrap();
        }
        assert_eq!(text(&files, "history"), "[50]");
        files.lock();
        assert!(!files.available());
        let waiting = files.queue.pending("history").unwrap().write.unwrap();
        assert!(waiting.starts_with(b"VKLD\x01"));
        drop(stopped);
        files.flush_document("history").unwrap();

        let here = std::thread::current().id();
        let syncs = disk::syncs(d.path());
        let waited = syncs.iter().filter(|thread| **thread == here).count();
        vaelik_measure::measured("DT-114", "syncs that saving a document waits for", waited);
        assert_eq!(waited, 0);
        // The file's, and on Unix its folder's.
        let each = if cfg!(unix) { 2 } else { 1 };
        let writes = syncs.len() / each;
        vaelik_measure::measured("DT-114", "writes of 51 saves with a slow disk", writes);
        assert_eq!(writes, 2);
        files.bind(key());
        assert_eq!(text(&files, "history"), "[50]");
    }
    /// Nor for the key of a recording that begins, or for whoever is to look
    /// at the documents once they are there.
    #[test]
    fn what_waits_for_the_disk_does_not_keep_the_documents_nor_a_lock() {
        let (d, files) = documents();
        let logs = d.path().join("logs");
        fs::create_dir(&logs).unwrap();
        let id = crate::vault::proto::ItemId::new().to_string();
        let stopped = [disk::stop(&logs), disk::stop(d.path())];
        let beginning = std::thread::spawn({
            let (files, logs, id) = (Arc::clone(&files), logs.clone(), id.clone());
            move || files.new_recording(&logs, &id)
        });
        stopped[0].reached();
        let checking = std::thread::spawn({
            let files = Arc::clone(&files);
            // Straight there: saving it is one of the things that may wait.
            files.queue.put(
                "history",
                Work {
                    erase: Vec::new(),
                    write: Some(key().seal(b"history", b"[1]").unwrap()),
                },
            );
            move || files.migrate_documents()
        });
        stopped[1].reached();
        std::thread::sleep(Duration::from_millis(50));
        let (tx, rx) = std::sync::mpsc::channel();
        let interface = std::thread::spawn({
            let files = Arc::clone(&files);
            move || {
                assert_eq!(text(&files, "history"), "[1]");
                files.write_document("recent", "[2]").unwrap();
                files.lock();
                tx.send(()).unwrap();
            }
        });
        let waited = rx.recv_timeout(Duration::from_secs(10)).is_err();
        drop(stopped);
        interface.join().unwrap();
        checking.join().unwrap();
        assert!(!waited);
        // What was on its way as it locked is good.
        let recording = beginning.join().unwrap().unwrap().unwrap();
        files.flush_document("recent").unwrap();
        files.bind(key());
        let opened = files.recording_key(&logs, &id).unwrap().unwrap();
        assert!(opened.secret() == recording.secret());
        assert_eq!(text(&files, "history"), "[1]");
        assert_eq!(text(&files, "recent"), "[2]");
    }
    /// What was saved before the vault was encrypted does not reach the disk
    /// after it and stay there in the clear.
    #[test]
    fn what_was_queued_in_the_clear_is_encrypted_with_the_rest() {
        let d = tempfile::tempdir().unwrap();
        let files = Files::new(d.path(), false);
        let stopped = disk::stop(d.path());
        files.write_document("history", r#"["first"]"#).unwrap();
        stopped.reached();
        files.write_document("history", r#"["second"]"#).unwrap();
        files.write_document("recent", r#"["third"]"#).unwrap();
        let encrypting = std::thread::spawn({
            let files = Arc::clone(&files);
            move || {
                files.bind(key());
                files.migrate_documents();
            }
        });
        std::thread::sleep(Duration::from_millis(50));
        assert!(!encrypting.is_finished(), "it is not known to be encrypted");
        drop(stopped);
        encrypting.join().unwrap();
        assert!(files.set_aside().is_empty());
        for (name, saved) in [("history", r#"["second"]"#), ("recent", r#"["third"]"#)] {
            assert!(files.queue.pending(name).is_none());
            let bytes = fs::read(d.path().join(format!("{name}.json"))).unwrap();
            assert!(bytes.starts_with(b"VKLD\x01"), "{name}");
            assert_eq!(text(&files, name), saved);
        }
    }
    /// A document that is set aside has nothing queued, and one that has
    /// something queued is that, whatever its file holds.
    #[test]
    fn nothing_queued_lands_on_a_document_set_aside() {
        let (d, files) = documents();
        let damaged = b"VKLD\x01 damaged";
        let path = |name: &str| d.path().join(format!("{name}.json"));
        for name in ["history", "recent"] {
            fs::write(path(name), damaged).unwrap();
        }
        let stopped = disk::stop(d.path());
        files.write_document("recent", "[1]").unwrap();
        assert_eq!(text(&files, "recent"), "[1]");
        assert!(files.document("history").is_err());
        assert!(files.write_document("history", "[2]").is_err());
        files.erase_document("history").unwrap();
        // Looked at again, once what was queued is there.
        let retrying = std::thread::spawn({
            let files = Arc::clone(&files);
            move || files.retry_set_aside()
        });
        drop(stopped);
        retrying.join().unwrap();
        files.flush_document("history").unwrap();
        assert_eq!(fs::read(path("history")).unwrap(), damaged);
        let aside = [("history.json".to_owned(), Damage::Unauthenticated)];
        assert_eq!(files.set_aside(), aside);
        assert_eq!(text(&files, "recent"), "[1]");
    }
    #[test]
    fn a_document_deleted_and_saved_again_keeps_nothing_of_before() {
        let (d, files) = documents();
        let bad = d.path().join("history.json.bad");
        fs::write(&bad, "before").unwrap();
        let stopped = disk::stop(d.path());
        files.write_document("recent", "[1]").unwrap();
        stopped.reached();
        files.write_document("history", "[1]").unwrap();
        files.erase_document("history").unwrap();
        assert!(files.document("history").unwrap().is_none());
        files.write_document("history", "[2]").unwrap();
        drop(stopped);
        files.flush_document("history").unwrap();
        assert!(!bad.exists());
        assert_eq!(text(&files, "history"), "[2]");
        files.erase_document("history").unwrap();
        files.flush_document("history").unwrap();
        assert!(!d.path().join("history.json").exists());
    }
    /// Nobody waits for a save, so whoever wants to know has to ask: of that
    /// document, and until one of it does get there.
    #[test]
    fn a_save_that_fails_is_told_to_whoever_flushes_it() {
        let (d, files) = documents();
        let path = d.path().join("ssh_sessions.json");
        // Nothing can be written over a folder.
        fs::create_dir(&path).unwrap();
        files.write_document("ssh_sessions", "{}").unwrap();
        files.write_document("recent", "{}").unwrap();
        assert!(files.flush_document("ssh_sessions").is_err());
        files.lock();
        assert!(files.flush_document("ssh_sessions").is_err());
        files.flush_document("recent").unwrap();
        files.bind(key());
        fs::remove_dir(&path).unwrap();
        files.write_document("ssh_sessions", "{}").unwrap();
        files.flush_document("ssh_sessions").unwrap();
        assert!(path.exists());
    }
    fn begin() -> Begin {
        Begin {
            place: Place::Address("private.example".into()),
            label: "private host TEST".into(),
            address: "private.example".into(),
            marking: None,
            system: None,
            tmux: false,
            record: true,
            cols: 80,
            rows: 24,
            term: "xterm".into(),
        }
    }
    /// RG-104: who shows the logs reads them again when they go and when
    /// they are back, not at the next session's beginning or end.
    #[test]
    fn locking_and_unlocking_tell_that_the_logs_changed() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let (_d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        app.logs().begin(begin()).unwrap().finish(End::Closed);
        let told = Arc::new(AtomicUsize::new(0));
        let count = Arc::clone(&told);
        app.logs().watch(Arc::new(move |id: Option<&str>| {
            assert_eq!(id, None, "all of them");
            count.fetch_add(1, Ordering::Relaxed);
        }));
        app.lock_vault().unwrap();
        assert_eq!(told.swap(0, Ordering::Relaxed), 1);
        assert!(app.logs().list().is_empty());
        app.security().unlock(b"public password").unwrap();
        assert!(told.load(Ordering::Relaxed) >= 1);
        assert_eq!(app.logs().list().len(), 1);
    }
    #[test]
    fn per_recording_key_continues_after_lock_while_documents_and_index_are_unavailable() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        app.protected()
            .write_document(
                "history",
                r#"{"commands":[{"command":"private-command-TEST"}]}"#,
            )
            .unwrap();
        let log = app.logs().begin(begin()).unwrap();
        let id = log.id();
        log.output(b"before-lock-TEST\r\n");
        app.lock_vault().unwrap();
        assert!(!app.protected().available());
        assert!(app.logs().list().is_empty());
        assert!(app.protected().document("history").is_err());
        assert!(app.protected().write_document("recent", "{}").is_err());
        assert!(app.logs().read(&id).is_err());
        assert!(app.logs().begin(begin()).is_err());
        log.output(b"after-lock-TEST\r\n");
        log.finish(End::Closed);
        assert!(app.logs().list().is_empty());
        app.security().unlock(b"public password").unwrap();
        assert!(
            app.protected()
                .document("history")
                .unwrap()
                .unwrap()
                .contains("private-command")
        );
        let text = app.logs().plain_text(&id).unwrap();
        assert!(text.contains("before-lock-TEST"));
        assert!(text.contains("after-lock-TEST"));
        for file in fs::read_dir(d.path().join("logs")).unwrap() {
            let p = file.unwrap().path();
            let b = fs::read(&p).unwrap();
            for needle in [
                b"private host TEST".as_slice(),
                b"private.example",
                b"after-lock-TEST",
            ] {
                assert!(
                    !b.windows(needle.len()).any(|w| w == needle),
                    "plaintext in a managed log file"
                );
            }
        }
        assert!(app.logs().delete(&id).unwrap());
        assert!(!d.path().join("logs").join(format!("{id}.key")).exists());
    }
    /// RG-111: a recording being watched is read again for each jump. Locking
    /// takes it away with its key, and one altered meanwhile shows nothing of
    /// what does not authenticate.
    #[test]
    fn a_recording_being_watched_is_authenticated_again_and_goes_with_the_lock() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let log = app.logs().begin(begin()).unwrap();
        let id = log.id();
        // Not at its very start: there is a moment before to go back to.
        std::thread::sleep(std::time::Duration::from_millis(5));
        log.output(b"private-output-TEST\r\n");
        log.finish(End::Closed);
        let watch = || app.logs().player(&id, 100).unwrap();
        let shows = |player: &crate::logs::Player| {
            player.seek(player.duration());
            player.terminal().screen_text().contains("private-output")
        };
        let player = watch();
        assert!(shows(&player));
        app.lock_vault().unwrap();
        // From its start: there is nothing to read it from.
        player.seek(0.0);
        assert!(!shows(&player));
        assert!(app.logs().player(&id, 100).is_err());

        app.security().unlock(b"public password").unwrap();
        let player = watch();
        let path = d.path().join("logs").join(format!("{id}.cast.gz"));
        let mut bytes = fs::read(&path).unwrap();
        bytes[60] ^= 1;
        fs::write(&path, bytes).unwrap();
        assert!(!shows(&player));
        assert!(app.logs().player(&id, 100).is_err());
        assert!(
            app.logs()
                .export_cast(&id, &d.path().join("out.cast"))
                .is_err()
        );
        assert!(!d.path().join("out.cast").exists());
    }
    #[test]
    fn migration_encrypts_legacy_documents_aliases_and_recordings_before_unlock_is_published() {
        let d = tempfile::tempdir().unwrap();
        let logs = crate::Logs::open(&d.path().join("logs"), Default::default()).unwrap();
        let s = logs.begin(begin()).unwrap();
        let id = s.id();
        s.output(b"legacy-private-output-TEST\r\n");
        s.finish(End::Closed);
        drop(s);
        drop(logs);
        for name in [
            "history.json",
            "history.json.tmp",
            "history.json.bad",
            "recent.json",
        ] {
            fs::write(d.path().join(name), b"legacy-private-document-TEST").unwrap();
        }
        let path = d.path().join("vault.db");
        drop(Vault::open(&path).unwrap());
        drop(
            Vault::migrate_with_recovery(
                &path,
                b"public password",
                KdfParams::new(65536, 1).unwrap(),
                &RecoveryKit::generate().unwrap(),
            )
            .unwrap(),
        );
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        assert!(app.logs().list().is_empty());
        app.security().unlock(b"public password").unwrap();
        assert!(
            app.logs()
                .plain_text(&id)
                .unwrap()
                .contains("legacy-private-output")
        );
        for name in [
            "history.json",
            "history.json.tmp",
            "history.json.bad",
            "recent.json",
        ] {
            let b = fs::read(d.path().join(name)).unwrap();
            assert!(b.starts_with(b"VKLD\x01"));
            assert!(!b.windows(7).any(|w| w == b"legacy-"));
        }
    }
    #[test]
    fn frame_authentication_rejects_tamper_wrong_names_and_truncated_closed_streams() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("record.cast.gz");
        let key = Arc::new(LocalKey::generate().unwrap());
        let mut w = Writer::create(&p, Some(Arc::clone(&key))).unwrap();
        w.write_all(b"secret output TEST").unwrap();
        w.finish().unwrap();
        drop(w);
        let mut out = Vec::new();
        reader(&p, Some(Arc::clone(&key)), false)
            .unwrap()
            .read_to_end(&mut out)
            .unwrap();
        assert_eq!(out, b"secret output TEST");
        // Not wanted any more, it does not go over the rest.
        let stop = AtomicBool::new(true);
        assert!(Source::open(&p, Some(Arc::clone(&key)), false, &stop).is_err());
        let original = fs::read(&p).unwrap();
        let other = d.path().join("record.txt.gz");
        fs::write(&other, &original).unwrap();
        assert!(reader(&other, Some(Arc::clone(&key)), false).is_err());
        let mut altered = original.clone();
        altered[60] ^= 1;
        fs::write(&p, altered).unwrap();
        assert!(reader(&p, Some(Arc::clone(&key)), true).is_err());
        fs::write(&p, &original[..original.len() - 1]).unwrap();
        assert!(reader(&p, Some(Arc::clone(&key)), false).is_err());
        assert!(reader(&p, Some(key), true).is_ok());
    }
    /// RG-102: after a frame that was not written whole nothing goes, and
    /// what came before is read.
    #[test]
    fn a_stream_takes_nothing_after_a_failed_frame() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("record.cast.gz");
        let key = Arc::new(LocalKey::generate().unwrap());
        let mut w = StreamWriter::new(
            File::create(&p).unwrap(),
            Arc::clone(&key),
            label(&p).unwrap(),
        )
        .unwrap();
        w.write_all(b"first TEST").unwrap();
        // A file that cannot be written, as a full disk.
        let good = std::mem::replace(&mut w.file, File::open(&p).unwrap());
        assert!(w.write_all(b"second TEST").is_err());
        w.file = good;
        // Half a frame got there.
        w.file.write_all(&[0, 0, 0, 80, 1, 2, 3]).unwrap();
        let cut = fs::read(&p).unwrap();
        assert!(w.write_all(b"third TEST").is_err());
        assert!(w.finish().is_err());
        drop(w);
        assert_eq!(fs::read(&p).unwrap(), cut);
        assert!(reader(&p, Some(Arc::clone(&key)), false).is_err());
        let mut out = Vec::new();
        reader(&p, Some(key), true)
            .unwrap()
            .read_to_end(&mut out)
            .unwrap();
        assert_eq!(out, b"first TEST");
    }
    /// RG-102: a session that ends well after its recording could not be
    /// written does not leave it unreadable.
    #[test]
    fn a_recording_cut_by_a_full_disk_opens_as_far_as_it_goes() {
        let (_d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let log = app.logs().begin(begin()).unwrap();
        let id = log.id();
        log.output(b"before-TEST\r\n");
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(20);
        while !app.logs().plain_text(&id).unwrap().contains("before") {
            assert!(std::time::Instant::now() < deadline, "no flush");
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        log.break_writing();
        log.output(b"after-TEST\r\n");
        log.finish(End::Closed);
        for _ in 0..2 {
            let entry = app.logs().entry(&id).unwrap();
            assert_eq!(entry.end, End::Closed);
            assert_eq!(entry.stopped.unwrap().stop, crate::logs::Stop::Failed);
            assert_eq!(app.logs().plain_text(&id).unwrap(), "before-TEST\n");
            app.logs().player(&id, 100).unwrap();
            app.lock_vault().unwrap();
            app.security().unlock(b"public password").unwrap();
        }
    }
    /// The same, when not even its entry can be written as it ends.
    #[test]
    fn an_entry_there_was_no_room_for_is_known_after_a_lock() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let log = app.logs().begin(begin()).unwrap();
        let id = log.id();
        let path = d.path().join("logs").join(format!("{id}.json"));
        // Nothing can be written over a folder.
        fs::remove_file(&path).unwrap();
        fs::create_dir(&path).unwrap();
        log.break_writing();
        log.output(b"after-TEST\r\n");
        log.finish(End::Closed);
        let known = || {
            app.lock_vault().unwrap();
            app.security().unlock(b"public password").unwrap();
            let entry = app.logs().entry(&id).unwrap();
            assert_eq!(entry.end, End::Closed);
            assert_eq!(entry.stopped.unwrap().stop, crate::logs::Stop::Failed);
        };
        known();
        fs::remove_dir(&path).unwrap();
        known();
        assert!(fs::read(&path).unwrap().starts_with(b"VKLD"));
        known();
    }
    /// A recording that stops with the vault locked, in a session whose end
    /// Vaelik does not see: the next start knows why, and what it takes.
    #[test]
    fn a_stop_while_locked_outlives_a_sudden_exit() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let log = app.logs().begin(begin()).unwrap();
        let id = log.id();
        app.logs().save(&id, "note TEST").unwrap();
        log.output(b"before-TEST\r\n");
        let wait = |what: &str, done: &dyn Fn() -> bool| {
            let deadline = std::time::Instant::now() + std::time::Duration::from_secs(20);
            while !done() {
                assert!(std::time::Instant::now() < deadline, "{what}");
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
        };
        wait("no flush", &|| {
            app.logs().plain_text(&id).unwrap().contains("before")
        });
        app.lock_vault().unwrap();
        log.break_writing();
        log.output(b"after-TEST\r\n");
        wait("no stop", &|| log.stopped().is_some());
        app.logs().note_stop(&id);
        app.security().unlock(b"public password").unwrap();
        let logs = crate::Logs::open_protected(
            &d.path().join("logs"),
            Default::default(),
            Arc::clone(app.protected()),
        )
        .unwrap();
        logs.unlock_private(|| ());
        let entry = logs.entry(&id).unwrap();
        assert_eq!(entry.end, End::AppQuit);
        assert_eq!(entry.stopped.unwrap().stop, crate::logs::Stop::Failed);
        assert_eq!(entry.saved.unwrap().note, "note TEST");
        assert!(entry.bytes > 0);
        assert_eq!(logs.usage().bytes, entry.bytes);
    }
    /// The note on a session that ends with the vault locked.
    #[test]
    fn a_note_outlives_a_session_that_ends_while_locked() {
        let (_d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let log = app.logs().begin(begin()).unwrap();
        app.logs().save(&log.id(), "note TEST").unwrap();
        app.lock_vault().unwrap();
        log.finish(End::Closed);
        assert!(app.logs().list().is_empty());
        app.security().unlock(b"public password").unwrap();
        let entry = app.logs().entry(&log.id()).unwrap();
        assert_eq!(entry.saved.unwrap().note, "note TEST");
        assert_eq!(entry.end, End::Closed);
    }
    #[test]
    fn a_corrupt_document_is_set_aside_with_its_original_bytes() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        app.protected().write_document("history", "{}").unwrap();
        app.protected().write_document("recent", "[1]").unwrap();
        app.protected().flush_document("history").unwrap();
        app.lock_vault().unwrap();
        let path = d.path().join("history.json");
        let good = fs::read(&path).unwrap();
        let mut b = good.clone();
        *b.last_mut().unwrap() ^= 1;
        fs::write(&path, &b).unwrap();
        app.security().unlock(b"public password").unwrap();
        let files = app.protected();
        assert_eq!(
            files.set_aside(),
            [("history.json".to_owned(), Damage::Unauthenticated)]
        );
        // The rest works; this one is neither read, written over nor deleted.
        assert_eq!(files.document("recent").unwrap().unwrap().as_str(), "[1]");
        for refused in [
            files.document("history").map(drop),
            files.write_document("history", "{}"),
        ] {
            let e = refused.unwrap_err();
            assert!(e.get_ref().unwrap().is::<SetAside>(), "{e}");
        }
        files.erase_document("history").unwrap();
        assert_eq!(fs::read(&path).unwrap(), b);
        // Locked, nothing is said of it.
        app.lock_vault().unwrap();
        assert!(files.set_aside().is_empty());
        app.security().unlock(b"public password").unwrap();
        // Put back from a copy, it opens again.
        fs::write(&path, &good).unwrap();
        files.retry_set_aside();
        assert!(files.set_aside().is_empty());
        assert_eq!(files.document("history").unwrap().unwrap().as_str(), "{}");
        // Damaged under an open app: seen when it is read, and kept.
        fs::write(&path, &b).unwrap();
        assert!(files.document("history").is_err());
        assert!(files.write_document("history", "{}").is_err());
        assert_eq!(fs::read(&path).unwrap(), b);
        assert!(!files.discard_set_aside("recent.json").unwrap());
        assert!(files.discard_set_aside("history.json").unwrap());
        assert!(!path.exists());
        files.write_document("history", "{}").unwrap();
    }

    /// What 0.4 encrypted, left beside a vault of today, is not cleartext
    /// from before it was protected: it is not sealed again.
    #[test]
    fn what_0_4_encrypted_is_set_aside_as_it_is() {
        let (d, app) = fixture();
        let id = crate::vault::proto::ItemId::new().to_string();
        let logs = d.path().join("logs");
        fs::create_dir_all(&logs).unwrap();
        let left = [
            (d.path().join("history.json"), b"OWLD\x01 history"),
            (d.path().join("recent.json.bad"), b"OWLD\x01 recents"),
            (logs.join(format!("{id}.cast.gz")), b"OWLF\x01 session"),
        ];
        for (path, bytes) in &left {
            fs::write(path, bytes).unwrap();
        }
        app.security().unlock(b"public password").unwrap();
        assert_eq!(
            app.protected().set_aside(),
            ["history.json", "recent.json.bad"].map(|f| (f.to_owned(), Damage::Unauthenticated))
        );
        assert_eq!(app.logs().set_aside(), [(id, Damage::MissingKey)]);
        assert!(app.protected().document("history").is_err());
        assert!(app.protected().write_document("history", "{}").is_err());
        for (path, bytes) in &left {
            assert_eq!(fs::read(path).unwrap(), *bytes);
        }
    }

    #[test]
    fn a_recording_without_its_key_is_set_aside_without_replacing_it() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let log = app.logs().begin(begin()).unwrap();
        let id = log.id();
        log.output(b"private-output-TEST\r\n");
        log.finish(End::Closed);
        app.lock_vault().unwrap();
        let wrapper = d.path().join("logs").join(format!("{id}.key"));
        let key = fs::read(&wrapper).unwrap();
        fs::remove_file(&wrapper).unwrap();
        let cast = d.path().join("logs").join(format!("{id}.cast.gz"));
        let original = fs::read(&cast).unwrap();
        app.security().unlock(b"public password").unwrap();
        assert_eq!(app.logs().set_aside(), [(id.clone(), Damage::MissingKey)]);
        assert!(app.logs().entry(&id).is_none());
        assert!(!wrapper.exists());
        // «Delete all» is for the ones listed.
        app.logs().delete_all().unwrap();
        assert_eq!(fs::read(cast).unwrap(), original);
        fs::write(&wrapper, key).unwrap();
        app.logs().retry_set_aside();
        assert!(app.logs().set_aside().is_empty());
        assert!(app.logs().entry(&id).is_some());
    }

    /// A damaged recording and a damaged document are set aside: the rest
    /// opens, and their bytes stay as they were.
    #[test]
    fn a_malformed_recording_does_not_keep_the_app_locked() {
        let (d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let good = app.logs().begin(begin()).unwrap();
        good.finish(End::Closed);
        let bad = app.logs().begin(begin()).unwrap();
        bad.finish(End::Closed);
        app.lock_vault().unwrap();
        let path = d.path().join("logs").join(format!("{}.json", bad.id()));
        fs::write(&path, b"{ not an entry").unwrap();
        app.security().unlock(b"public password").unwrap();
        assert!(app.logs().entry(&good.id()).is_some());
        assert!(app.logs().entry(&bad.id()).is_none());
    }

    #[test]
    fn format_barrier_is_durable_and_malformed_json_is_quarantined_as_ciphertext() {
        let (d, app) = fixture();
        fs::write(d.path().join("history.json"), b"invalid-private-json-TEST").unwrap();
        assert!(app.protected().document("recent").is_err());
        app.security().unlock(b"public password").unwrap();
        assert!(app.protected().document("history").unwrap().is_none());
        let quarantine = fs::read(d.path().join("history.json.bad")).unwrap();
        assert!(quarantine.starts_with(b"VKLD\x01"));
        app.protected().write_document("history", "{}").unwrap();
        assert_eq!(
            fs::read(d.path().join("history.json.bad")).unwrap(),
            quarantine
        );
        let c = rusqlite::Connection::open(d.path().join("vault.db")).unwrap();
        let version: i64 = c
            .pragma_query_value(None, "user_version", |r| r.get(0))
            .unwrap();
        assert_eq!(version, 3);
        drop(c);
        drop(app);
        let mut v = Vault::open_session(&d.path().join("vault.db")).unwrap();
        v.unlock_in_place(b"public password").unwrap();
        assert!(v.is_encrypted());
    }

    #[cfg(unix)]
    #[test]
    fn migration_never_follows_symlinks_and_preserves_external_files() {
        let (d, app) = fixture();
        let external = d.path().join("external");
        fs::write(&external, b"private outside TEST").unwrap();
        std::os::unix::fs::symlink(&external, d.path().join("recent.json")).unwrap();
        app.security().unlock(b"public password").unwrap();
        let files = app.protected();
        assert_eq!(
            files.set_aside(),
            [("recent.json".to_owned(), Damage::Refused)]
        );
        assert!(files.document("recent").is_err());
        assert!(files.write_document("recent", "[]").is_err());
        assert_eq!(fs::read(&external).unwrap(), b"private outside TEST");
        // Discarding it takes the link, not what it points to.
        assert!(files.discard_set_aside("recent.json").unwrap());
        assert!(fs::symlink_metadata(d.path().join("recent.json")).is_err());
        assert_eq!(fs::read(external).unwrap(), b"private outside TEST");
    }

    #[test]
    fn enabling_encryption_requires_legacy_recorders_to_close_first() {
        let d = tempfile::tempdir().unwrap();
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        let session = app.logs().begin(begin()).unwrap();
        // Told before there is a kit to save.
        let refused = app.security().prepare_setup(Zeroizing::new(
            "Meteor-7-Parchment-Unfurl-Quartz-92!".into(),
        ));
        assert!(matches!(
            refused.map(drop),
            Err(crate::vault::Error::Refused(
                crate::vault::Refusal::SessionsOpen
            ))
        ));
        assert_eq!(
            app.security().status().phase,
            crate::security::Phase::Legacy
        );
        assert!(!app.vault().is_encrypted());
        session.output(b"legacy session still usable\r\n");
        session.finish(End::Closed);
    }
    /// A session that connects as the vault is being encrypted leaves nothing
    /// in the clear, and says why it is not recorded. Whether that fails or
    /// not, the next one is recorded.
    #[test]
    fn a_session_that_begins_while_encrypting_is_not_recorded_in_the_clear() {
        use crate::security::Protected;
        use crate::{Event, EventSink, LogState, Terminal};
        struct Quiet;
        impl EventSink for Quiet {
            fn send(&self, _: Event) {}
        }
        /// Asked right after the logs: when a session could come in between.
        struct Connects {
            logs: Arc<crate::Logs>,
            seen: Mutex<Vec<Option<LogState>>>,
        }
        impl Protected for Connects {
            fn before_encrypt(&self) -> crate::vault::Result<()> {
                let term = Terminal::new(80, 24, 100);
                let sink = crate::logs::LogSink::new(Arc::new(Quiet), &self.logs, &term, begin());
                sink.send(Event::Started {
                    program: "sh".into(),
                });
                let mut seen = self.seen.lock().unwrap();
                seen.push(term.log_state());
                match seen.len() {
                    1 => Err(crate::vault::Error::Invalid("test")),
                    _ => Ok(()),
                }
            }
            fn unlock(&self, _: &Vault) -> crate::vault::Result<()> {
                Ok(())
            }
            fn lock(&self) {}
        }
        let d = tempfile::tempdir().unwrap();
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        let setup = app.security().prepare_setup(Zeroizing::new(
            "Meteor-7-Parchment-Unfurl-Quartz-92!".into(),
        ));
        let kit = setup.unwrap().kit;
        let groups: Vec<_> = kit.split('-').collect();
        let connects = Arc::new(Connects {
            logs: Arc::clone(app.logs()),
            seen: Mutex::default(),
        });
        app.security()
            .protect(Arc::clone(&connects) as Arc<dyn Protected>);
        let record = || {
            let log = app.logs().begin(begin()).unwrap();
            log.output(b"private-output-TEST\r\n");
            log.finish(End::Closed);
            log.id()
        };
        let failed = app.security().complete_setup(groups[3], groups[12]);
        assert!(failed.is_err());
        assert!(app.logs().list().is_empty());
        let before = record();
        app.security()
            .complete_setup(groups[3], groups[12])
            .unwrap();
        let after = record();
        let seen = connects.seen.lock().unwrap();
        assert_eq!(seen.len(), 2);
        for state in seen.iter() {
            let state = state.as_ref().unwrap();
            assert_eq!((&state.id, state.recording), (&None, false));
            let stopped = state.stopped.as_ref().unwrap();
            assert_eq!(stopped.stop, crate::logs::Stop::Encrypting);
            assert_eq!(stopped.why, None);
        }
        assert_eq!(app.logs().list().len(), 2);
        for id in [before, after] {
            for suffix in ["json", "cast.gz", "txt.gz"] {
                let file = d.path().join("logs").join(format!("{id}.{suffix}"));
                assert!(encrypted_prefix(&file).unwrap(), "{suffix}");
            }
        }
    }
    /// What begins or ends just as the vault locks does not put its entry back
    /// in an index that was cleared.
    #[test]
    fn no_entry_comes_back_to_the_index_as_the_vault_locks() {
        let (_d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let going = app.logs().begin(begin()).unwrap();
        let id = going.id();
        let logs = Arc::downgrade(app.logs());
        let going = Mutex::new(Some(going));
        app.logs().watch(Arc::new(move |changed: Option<&str>| {
            if changed.is_some() {
                return;
            }
            // Told as soon as they are cleared, and only that time.
            let Some(going) = going.lock().unwrap().take() else {
                return;
            };
            going.finish(End::Closed);
            assert!(logs.upgrade().unwrap().begin(begin()).is_err());
        }));
        app.lock_vault().unwrap();
        assert!(app.logs().list().is_empty());
        app.security().unlock(b"public password").unwrap();
        assert_eq!(app.logs().list().len(), 1);
        assert_eq!(app.logs().entry(&id).unwrap().end, End::Closed);
    }
    /// RG-112: every unlock goes through all the recordings. Of each one it
    /// opens its key and its entry and, of what was recorded, only the
    /// header: nothing of that is decrypted.
    #[test]
    fn what_an_unlock_opens_of_each_recording() {
        const RECORDED: u32 = 20;
        const ENTRIES: u32 = 5;
        let (_d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        for i in 0..RECORDED + ENTRIES {
            let session = app
                .logs()
                .begin(Begin {
                    record: i < RECORDED,
                    ..begin()
                })
                .unwrap();
            session.output(b"output-TEST\r\n");
            session.finish(End::Closed);
        }
        app.lock_vault().unwrap();
        opened::take();
        app.security().unlock(b"public password").unwrap();
        let (files, pieces) = opened::take();
        assert_eq!(app.logs().usage().entries, RECORDED + ENTRIES);
        let what = format!("an unlock with {RECORDED} recordings and {ENTRIES} entries");
        vaelik_measure::measured("RG-112", &format!("{what}, files opened"), files);
        vaelik_measure::measured("RG-112", &format!("{what}, pieces decrypted"), pieces);
        let all = RECORDED + ENTRIES;
        assert!((all..=8 * all).contains(&files), "{files}");
        assert!((all..=8 * all).contains(&pieces), "{pieces}");
    }

    /// RG-112 and UI-133: what waits for the logs as the app starts and as
    /// the vault opens, when there are many. Release measurements:
    /// `cargo test --release -p vaelik-app --lib at_scale -- --ignored --nocapture`.
    /// The files were just written, so the system still has them in memory:
    /// after turning the computer on it takes longer.
    mod at_scale {
        use super::*;
        use std::time::{Duration, Instant};
        use vaelik_measure::measured;

        /// Far over what it should take, for a machine that is busy.
        const MOST: Duration = Duration::from_secs(10);

        fn new_id() -> String {
            crate::vault::proto::ItemId::new().to_string()
        }

        fn entry(id: &str) -> crate::logs::Entry {
            let now = crate::logs::now_ms();
            crate::logs::Entry {
                id: id.into(),
                place: Place::Address("private.example".into()),
                label: "private host TEST".into(),
                address: "ops@private.example".into(),
                marking: None,
                system: Some("deb".into()),
                started_ms: now,
                ended_ms: Some(now),
                end: End::Closed,
                tmux: false,
                recorded: true,
                bytes: 4096,
                commands: 3,
                full_screen: Some(false),
                stopped: None,
                saved: None,
            }
        }

        /// The files of a small recording that ended. Not through
        /// [`crate::Logs::begin`], which waits for the disk at each one.
        fn write_recording(dir: &Path, master: &LocalKey) {
            let id = new_id();
            let key = Arc::new(LocalKey::generate().unwrap());
            let wrapped = master.seal(id.as_bytes(), key.secret()).unwrap();
            fs::write(dir.join(format!("{id}.key")), wrapped).unwrap();
            for suffix in ["cast.gz", "txt.gz"] {
                let path = dir.join(format!("{id}.{suffix}"));
                let mut out = StreamWriter::new(
                    File::create(&path).unwrap(),
                    Arc::clone(&key),
                    label(&path).unwrap(),
                )
                .unwrap();
                out.write_all(&[7; 2048]).unwrap();
                out.frame(&[1]).unwrap();
            }
            let name = format!("{id}.json");
            let json = serde_json::to_vec(&entry(&id)).unwrap();
            let sealed = key.seal(name.as_bytes(), &json).unwrap();
            fs::write(dir.join(name), sealed).unwrap();
        }

        /// All that an unlock does with the logs, apart from the password.
        #[test]
        #[ignore = "a measurement: run it in release"]
        fn unlock_with_two_thousand_recordings() {
            const RECORDINGS: u32 = 2000;
            let (d, app) = fixture();
            app.security().unlock(b"public password").unwrap();
            {
                let mode = app.protected().mode.lock().unwrap();
                let master = mode.key().unwrap();
                for _ in 0..RECORDINGS {
                    write_recording(&d.path().join("logs"), master);
                }
            }
            let rounds: Vec<Duration> = (0..3)
                .map(|_| {
                    app.logs().lock_private(|| ());
                    let start = Instant::now();
                    app.logs().unlock_private(|| ());
                    start.elapsed()
                })
                .collect();
            assert_eq!(app.logs().usage().entries, RECORDINGS);
            assert!(app.logs().set_aside().is_empty());
            let best = rounds.iter().min().unwrap();
            let what = format!("unlock with {RECORDINGS} recordings, ms");
            measured("RG-112", &what, best.as_millis());
            assert!(*best < MOST, "{rounds:?}");
        }

        /// The first unlock after the vault is encrypted seals what was
        /// recorded before it: how fast that goes.
        #[test]
        #[ignore = "a measurement: run it in release"]
        fn sealing_a_recording_from_before() {
            const MIB: usize = 128;
            let d = tempfile::tempdir().unwrap();
            let path = d.path().join(format!("{}.cast.gz", new_id()));
            fs::write(&path, vec![7_u8; MIB * 1024 * 1024]).unwrap();
            let key = Arc::new(LocalKey::generate().unwrap());
            let start = Instant::now();
            seal_file(&path, key).unwrap();
            let took = start.elapsed();
            assert!(encrypted_prefix(&path).unwrap());
            let speed = MIB as f64 / took.as_secs_f64();
            measured("RG-112", "sealing old recordings, MiB/s", speed.round());
            assert!(took < 2 * MOST, "{took:?}");
        }

        /// With a vault without a password, which reads the entries as it
        /// starts; with one, the unlock does.
        #[test]
        #[ignore = "a measurement: run it in release"]
        fn opening_the_app_with_five_thousand_entries() {
            const ENTRIES: u32 = 5000;
            let d = tempfile::tempdir().unwrap();
            let open = || {
                let local = Local {
                    home: d.path().into(),
                    user: "fixture".into(),
                    ssh_dir: d.path().join("ssh"),
                    system_ssh_dir: d.path().join("system"),
                    agent: None,
                };
                let start = Instant::now();
                let app = App::open_as(d.path(), local).unwrap();
                (start.elapsed(), app.logs().usage().entries)
            };
            // The first time it makes the vault.
            open();
            let (without, none) = open();
            for _ in 0..ENTRIES {
                let id = new_id();
                let json = serde_json::to_vec(&entry(&id)).unwrap();
                fs::write(d.path().join("logs").join(format!("{id}.json")), json).unwrap();
            }
            let (with, all) = open();
            assert_eq!((none, all), (0, ENTRIES));
            measured(
                "UI-133",
                "opening the core, no logs, ms",
                without.as_millis(),
            );
            let what = format!("opening the core, {ENTRIES} log entries, ms");
            measured("UI-133", &what, with.as_millis());
            assert!(with < MOST, "{with:?}");
        }
    }

    /// RG-113: a tab that was just closed is not an open one, and what was
    /// left to write of its recording does not stay in the clear.
    #[test]
    fn enabling_encryption_waits_for_the_tabs_just_closed() {
        let d = tempfile::tempdir().unwrap();
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        let session = app.logs().begin(begin()).unwrap();
        let id = session.id();
        let term = app.terminal(80, 24, 100);
        term.attach_log(Arc::clone(&session));
        term.feed(b"the last of it TEST\r\n");
        session.hold_writing(true);
        term.close();
        let disk = std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(200));
            session.hold_writing(false);
        });
        let setup = app.security().prepare_setup(Zeroizing::new(
            "Meteor-7-Parchment-Unfurl-Quartz-92!".into(),
        ));
        disk.join().unwrap();
        let kit = setup.unwrap().kit;
        let groups: Vec<_> = kit.split('-').collect();
        app.security()
            .complete_setup(groups[3], groups[12])
            .unwrap();
        assert_eq!(app.logs().entry(&id).unwrap().end, End::Closed);
        assert_eq!(app.logs().plain_text(&id).unwrap(), "the last of it TEST\n");
        for suffix in ["json", "cast.gz", "txt.gz"] {
            let file = d.path().join("logs").join(format!("{id}.{suffix}"));
            assert!(encrypted_prefix(&file).unwrap(), "{suffix}");
        }
    }

    /// RG-113: nor is it lost if the app goes right after.
    #[test]
    fn an_app_that_goes_waits_for_the_tabs_just_closed() {
        let d = tempfile::tempdir().unwrap();
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        let session = app.logs().begin(begin()).unwrap();
        let path = d.path().join("logs").join(format!("{}.json", session.id()));
        session.output(b"the last of it TEST\r\n");
        session.hold_writing(true);
        Arc::clone(&session).end_later(End::Closed);
        let disk = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(200));
            session.hold_writing(false);
        });
        drop(app);
        let left = fs::read(&path).unwrap();
        disk.join().unwrap();
        let entry: crate::logs::Entry = serde_json::from_slice(&left).unwrap();
        assert_eq!(entry.end, End::Closed);
    }

    /// RG-113: nor does a lock lose the end of one.
    #[test]
    fn a_tab_closed_just_before_the_lock_is_whole_after_it() {
        let (_d, app) = fixture();
        app.security().unlock(b"public password").unwrap();
        let session = app.logs().begin(begin()).unwrap();
        let id = session.id();
        let term = app.terminal(80, 24, 100);
        term.attach_log(Arc::clone(&session));
        term.feed(b"the last of it TEST\r\n");
        session.hold_writing(true);
        term.close();
        app.lock_vault().unwrap();
        session.hold_writing(false);
        app.logs().settle();
        assert!(app.logs().list().is_empty());
        app.security().unlock(b"public password").unwrap();
        assert_eq!(app.logs().entry(&id).unwrap().end, End::Closed);
        assert_eq!(app.logs().plain_text(&id).unwrap(), "the last of it TEST\n");
    }
}
