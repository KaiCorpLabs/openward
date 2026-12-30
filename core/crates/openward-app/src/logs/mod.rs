//! Session logs (docs/plan/registros.md): every session leaves an entry
//! (where, when, how long, how it ended) and, where the user turned it on,
//! a recording of what came out on the screen, to watch again, search and
//! export. Never what was typed.
//!
//! In `logs/` beside the vault, per session `<id>`:
//! - `<id>.json`: the entry ([`Entry`]);
//! - `<id>.cast.gz`: the recording, asciicast v2 ([`cast`]);
//! - `<id>.txt.gz`: its text, a line per line with the moment it began
//!   (`seconds\ttext`), for searching ([`text`]).
//!
//! Files of their own per session: nothing is shared between two that
//! write at once, deleting one is deleting its files, and a sudden exit
//! leaves the others whole. Owner-only, like the rest of the data
//! directory: they hold whatever was on screen.

pub mod cast;
mod player;
mod recorder;
mod resync;
mod sink;
mod text;

pub use player::Player;
pub(crate) use resync::Gap;
pub(crate) use sink::LogSink;

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fs::{self, File};
use std::io::{BufRead, BufReader, BufWriter, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, Weak};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use flate2::read::MultiGzDecoder;
use serde::{Deserialize, Serialize};

use crate::protected::{self, Damage};
use crate::terminal::Waker;
use cast::{Events, Header, Mark, Recording};
use openward_crypto::local::LocalKey;
use openward_ghostty::ScreenState;
use recorder::Recorder;
use zeroize::Zeroizing;

/// Where a session went.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Place {
    /// A saved host, by id.
    Host(String),
    /// An address typed by hand, `[user@]host[:port]`.
    Address(String),
    /// A terminal on this computer.
    Local,
}

/// How a host was marked when the session began.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Marking {
    pub name: String,
    pub short: String,
    pub color: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum End {
    /// Still going.
    Open,
    /// Closed: the program ended, or the tab closed.
    Closed,
    /// The connection went away and did not come back.
    Lost,
    /// OpenWard closed (or stopped) without ending it.
    AppQuit,
}

/// Kept until the user takes it back: no age or space limit deletes it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Saved {
    #[serde(default)]
    pub note: String,
    pub at_ms: i64,
}

/// What kept a recording from holding all of its session.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Stop {
    /// It could not begin: there is none.
    NotStarted,
    /// It could not be written any more (a full disk).
    Failed,
    /// It took all that a recording may.
    Full,
    /// It could not begin, with the vault being encrypted. Never in an entry:
    /// such a session has none.
    Encrypting,
}

/// Why no session begins for a while ([`Encrypting`]).
#[derive(Debug, thiserror::Error)]
#[error("the vault is being encrypted")]
struct BeingEncrypted;

/// A recording stopped before its session did.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Stopped {
    pub stop: Stop,
    /// What the system said, if it was an error.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub why: Option<String>,
}

impl Stopped {
    /// Of one that could not begin.
    fn before_it_began(error: &std::io::Error) -> Self {
        if error.get_ref().is_some_and(|e| e.is::<BeingEncrypted>()) {
            return Self {
                stop: Stop::Encrypting,
                why: None,
            };
        }
        Self {
            stop: Stop::NotStarted,
            why: Some(error.to_string()),
        }
    }
}

/// A session, recorded or not.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Entry {
    pub id: String,
    pub place: Place,
    /// The host's name, or the address, when it began.
    pub label: String,
    /// `user@host[:port]` of the target, `~` for a local terminal.
    pub address: String,
    #[serde(default)]
    pub marking: Option<Marking>,
    /// The system's code (`deb`, `ubu`…), if it was known.
    #[serde(default)]
    pub system: Option<String>,
    pub started_ms: i64,
    #[serde(default)]
    pub ended_ms: Option<i64>,
    pub end: End,
    /// The shell ran in a persistent tmux session.
    #[serde(default)]
    pub tmux: bool,
    /// What came out was recorded.
    pub recorded: bool,
    /// The files' size on disk.
    #[serde(default)]
    pub bytes: u64,
    /// Commands marked in the recording.
    #[serde(default)]
    pub commands: u32,
    /// All of it went by in full screen, as in tmux, GNU Screen or Mosh: it
    /// can be watched, but it left no text and no commands. Not known while
    /// it goes on, after a sudden exit, or before this was noted.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub full_screen: Option<bool>,
    /// It was to be recorded, and what came out from some moment on is
    /// not in the recording.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stopped: Option<Stopped>,
    #[serde(default)]
    pub saved: Option<Saved>,
}

impl Entry {
    /// Its files may end anywhere: it goes on, OpenWard stopped with it,
    /// or it could not be written any more.
    fn cut_short(&self) -> bool {
        matches!(self.end, End::Open | End::AppQuit)
            || self
                .stopped
                .as_ref()
                .is_some_and(|s| s.stop == Stop::Failed)
    }
}

/// What a session that begins is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Begin {
    pub place: Place,
    pub label: String,
    pub address: String,
    pub marking: Option<Marking>,
    pub system: Option<String>,
    pub tmux: bool,
    /// Record what comes out, or keep the entry only.
    pub record: bool,
    pub cols: u16,
    pub rows: u16,
    pub term: String,
}

/// This device's choices, kept beside the logs (`config.json`): the
/// limits apply when the store opens, before anyone could pass them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    /// Record local terminals too.
    pub record_local: bool,
    /// Entries older than this many days go; 0 keeps them.
    pub keep_days: u32,
    /// Past this many bytes, the oldest go first; 0 for no limit.
    pub max_bytes: u64,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            record_local: false,
            keep_days: 30,
            max_bytes: 2 * 1024 * 1024 * 1024,
        }
    }
}

/// The space the logs take.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Usage {
    pub bytes: u64,
    pub entries: u32,
    pub recorded: u32,
    pub saved: u32,
}

/// Lines of one session that match a search.
#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    pub entry: Entry,
    /// The first matches, in order.
    pub hits: Vec<Hit>,
    /// All of them, past those shown.
    pub total: usize,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Hit {
    /// Seconds from the start.
    pub at: f64,
    pub line: String,
}

/// What the page shows of a recorded session.
#[derive(Clone, Debug, PartialEq)]
pub struct Preview {
    /// The last text lines, `(seconds, line)`.
    pub lines: Vec<(f64, String)>,
    /// Every marker, `(seconds, label)`.
    pub markers: Vec<(f64, String)>,
    /// All of it went by in full screen ([`Entry::full_screen`]).
    pub full_screen: bool,
}

/// Text this long or longer is not copied: whoever pastes it, and the system
/// that keeps it meanwhile, take it whole. It goes to a file instead.
pub const COPY_LIMIT: usize = 8 * 1024 * 1024;

/// Matches shown per session; the rest are counted.
const HITS_SHOWN: usize = 20;

/// A search looks whether it is still wanted once in this many lines.
const LINES_AT_ONCE: usize = 1024;

/// Entries the limits delete before letting in whoever waits for the files.
const DELETED_AT_ONCE: usize = 50;

/// Called (from any thread) when the entry it names comes, changes or goes;
/// with none, when any may have.
pub type Changed = Arc<dyn Fn(Option<&str>) + Send + Sync>;

/// Where [`Config`] is kept, in the logs' folder.
const CONFIG_FILE: &str = "config.json";

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub(crate) fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

/// A file only its owner reads.
pub(crate) fn create(path: &Path) -> std::io::Result<File> {
    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    options.open(path)
}

pub struct Logs {
    dir: PathBuf,
    cipher: Arc<protected::Files>,
    /// File mutations precede `inner` in the lock order. In particular a
    /// sweep cannot see a session between file creation and registration.
    files: Mutex<()>,
    inner: Mutex<Inner>,
    waker: Mutex<Option<Changed>>,
    /// The number of the last search that began.
    searches: AtomicU32,
    /// The sessions ending now, by id, and who waits for them.
    ending: Mutex<Vec<String>>,
    ended: Condvar,
    watched: Mutex<Watched>,
    /// The vault is being encrypted ([`Encrypting`]).
    encrypting: AtomicBool,
    #[cfg(test)]
    counts: Counts,
}

/// While it is there no session begins, unless its files would be encrypted
/// already.
pub(crate) struct Encrypting(Arc<Logs>);

impl Drop for Encrypting {
    fn drop(&mut self) {
        self.0.encrypting.store(false, Ordering::Relaxed);
    }
}

/// The recordings open to be watched, each with its file and its key.
#[derive(Default)]
struct Watched {
    players: Vec<Weak<Player>>,
    /// Those that are still being opened: set, they give up.
    opening: Vec<Weak<AtomicBool>>,
}

/// What the tests count.
#[cfg(test)]
#[derive(Default)]
struct Counts {
    /// Recordings opened to be read.
    opened: std::sync::atomic::AtomicUsize,
    /// The most entries that the limits deleted without letting go of the
    /// files.
    deleted: std::sync::atomic::AtomicUsize,
}

struct Inner {
    config: Config,
    /// It was chosen, and nobody has saved it yet.
    unsaved: bool,
    entries: BTreeMap<String, Entry>,
    /// Sessions going on now.
    open: HashMap<String, Live>,
    /// Sessions whose files do not open, known while unlocked: out of the
    /// entries, the limits and «delete all».
    aside: BTreeMap<String, Damage>,
    /// The folder could not be read whole.
    folder: Option<Damage>,
    /// Entries that could not be written as their session ended (a full
    /// disk), as they go in their files, until they can be.
    unwritten: HashMap<String, Vec<u8>>,
}

/// A session going on.
struct Live {
    session: Weak<Session>,
    recording: Option<Arc<recorder::Shared>>,
    /// Kept for good meanwhile: here, and not only in its entry, because
    /// it may end with the vault locked and no entries.
    saved: Option<Saved>,
    /// Of its recording, for its entry: the store's is out of reach with
    /// the vault locked.
    key: Option<Arc<LocalKey>>,
    /// Its entry says already why its recording stopped.
    noted: bool,
}

impl Live {
    /// Why its recording stopped, if it did by itself.
    fn stopped(&self) -> Option<Stopped> {
        self.recording.as_ref()?.stopped()
    }
}

impl Logs {
    /// Opens `dir`, making it if needed; sessions left open by a sudden
    /// exit are closed as such, and what is past the limits goes. The
    /// limits are the ones kept there, or `config` the first time.
    pub fn open(dir: &Path, config: Config) -> std::io::Result<Arc<Self>> {
        Self::open_protected(dir, config, protected::Files::legacy())
    }
    pub(crate) fn open_protected(
        dir: &Path,
        config: Config,
        cipher: Arc<protected::Files>,
    ) -> std::io::Result<Arc<Self>> {
        let private_dir = crate::create_private_dir(dir)?;
        let dir = private_dir.as_path();
        let config = fs::read(dir.join(CONFIG_FILE))
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or(config);
        let mut entries = BTreeMap::new();
        for file in fs::read_dir(dir)?.filter(|_| cipher.available()) {
            let path = file?.path();
            let Some(id) = path
                .file_name()
                .and_then(|n| n.to_str())
                .and_then(|n| n.strip_suffix(".json"))
            else {
                continue;
            };
            let Ok(mut entry) = fs::read(&path)
                .map_err(drop)
                .and_then(|b| serde_json::from_slice::<Entry>(&b).map_err(drop))
            else {
                continue;
            };
            if entry.id != id {
                continue;
            }
            if entry.end == End::Open {
                let cast = dir.join(format!("{id}.cast.gz"));
                let last = fs::metadata(&cast)
                    .or_else(|_| fs::metadata(&path))
                    .and_then(|m| m.modified())
                    .ok()
                    .and_then(|m| m.duration_since(UNIX_EPOCH).ok())
                    .map(|d| d.as_millis() as i64);
                entry.end = End::AppQuit;
                entry.ended_ms = Some(last.unwrap_or(entry.started_ms).max(entry.started_ms));
                entry.bytes = files_size(dir, id);
                write_entry(dir, &entry)?;
            }
            entries.insert(entry.id.clone(), entry);
        }
        let logs = Arc::new(Self {
            dir: dir.to_owned(),
            cipher,
            files: Mutex::new(()),
            inner: Mutex::new(Inner {
                config,
                unsaved: false,
                entries,
                open: HashMap::new(),
                aside: BTreeMap::new(),
                folder: None,
                unwritten: HashMap::new(),
            }),
            waker: Mutex::new(None),
            searches: AtomicU32::new(0),
            ending: Mutex::default(),
            ended: Condvar::new(),
            watched: Mutex::default(),
            encrypting: AtomicBool::new(false),
            #[cfg(test)]
            counts: Counts::default(),
        });
        logs.prune();
        Ok(logs)
    }

    /// Waits for the sessions that are ending ([`Session::end_later`]): until
    /// then their recordings have no end, and they still count as open. The
    /// limits just chosen are on disk too: if [`Self::apply_config`] has not
    /// come to it, this saves them, so there is nobody to wait for.
    pub fn settle(&self) {
        // First: it is little, and whoever quits does not wait for ever.
        self.save_config();
        let ending = lock(&self.ending);
        drop(self.ended.wait_while(ending, |ids| !ids.is_empty()));
    }

    /// Waits for the sessions that are ending, for `limit` at most. For them
    /// alone: writing the limits chosen has no limit of its own.
    pub(crate) fn settle_within(&self, limit: Duration) {
        let ending = lock(&self.ending);
        drop(
            self.ended
                .wait_timeout_while(ending, limit, |ids| !ids.is_empty()),
        );
    }

    /// Whether some session is being recorded now.
    pub(crate) fn recording(&self) -> bool {
        !lock(&self.inner).open.is_empty()
    }
    /// The vault begins to be encrypted. One that was beginning by then is
    /// among those [`Self::recording`].
    pub(crate) fn begin_encrypting(self: &Arc<Self>) -> Encrypting {
        self.encrypting.store(true, Ordering::Relaxed);
        // Whoever has the files did not see it; the next one does.
        drop(lock(&self.files));
        Encrypting(Arc::clone(self))
    }
    /// Clears the entries, and `drop_key` lets go of the key
    /// ([`protected::Files::lock`]): what is still to be written goes with
    /// each recording's own.
    pub(crate) fn lock_private(&self, drop_key: impl FnOnce()) {
        self.close_players();
        let files = lock(&self.files);
        // With the files held: whoever was sealing old recordings, or adding
        // an entry, had the key until the end, and nobody does without it.
        drop_key();
        self.write_late(&files);
        let active: Vec<_> = {
            let inner = lock(&self.inner);
            inner
                .open
                .iter()
                .filter_map(|(id, live)| {
                    let entry = inner.entries.get(id)?;
                    Some((self.now(&inner, entry), live.key.clone()))
                })
                .collect()
        };
        for (entry, key) in active {
            let _ = self.write_entry(&entry, key.as_deref());
        }
        let mut inner = lock(&self.inner);
        inner.entries.clear();
        inner.aside.clear();
        inner.folder = None;
        drop(inner);
        // Whoever is told that they changed may ask for them.
        drop(files);
        // One that began to open since the first time had its entry still. From
        // here on none does.
        self.close_players();
        self.changed(None);
    }
    /// Loads the entries, encrypting the recordings from before the vault
    /// was. A recording that does not open is set aside, whole, and the
    /// rest go on. `take_key` gets the key ([`protected::Files::bind`]) with
    /// the files held: a lock that comes from then on waits for all of them.
    pub(crate) fn unlock_private(&self, take_key: impl FnOnce()) {
        // One from before the vault was encrypted has a file that is about to
        // be replaced, which Windows refuses while it is open.
        self.close_players();
        let files = lock(&self.files);
        take_key();
        self.write_late(&files);
        let (ids, damage) = self.managed_ids();
        {
            let mut inner = lock(&self.inner);
            inner.entries.clear();
            inner.aside.clear();
            inner.folder = damage;
        }
        self.load(ids);
        drop(files);
        self.prune();
        self.changed(None);
    }

    /// What is being watched, or opened for that, lets go of its recording
    /// and its key.
    fn close_players(&self) {
        let players = {
            let mut watched = lock(&self.watched);
            // Before letting go of the lock: [`Self::player`] looks under it.
            for stop in watched.opening.drain(..).filter_map(|o| o.upgrade()) {
                stop.store(true, Ordering::Relaxed);
            }
            std::mem::take(&mut watched.players)
        };
        for player in players.iter().filter_map(Weak::upgrade) {
            player.close();
        }
    }

    /// Reads again what was set aside.
    pub(crate) fn retry_set_aside(&self) {
        let files = lock(&self.files);
        let folder = lock(&self.inner).folder;
        let mut ids: BTreeSet<String> = lock(&self.inner).aside.keys().cloned().collect();
        if folder.is_some() {
            let (found, damage) = self.managed_ids();
            let mut inner = lock(&self.inner);
            inner.folder = damage;
            ids.extend(
                found
                    .into_iter()
                    .filter(|id| !inner.entries.contains_key(id)),
            );
        }
        self.load(ids);
        drop(files);
        self.changed(None);
    }

    /// The recordings set aside, by id, and why.
    pub fn set_aside(&self) -> Vec<(String, Damage)> {
        let inner = lock(&self.inner);
        inner.aside.iter().map(|(i, d)| (i.clone(), *d)).collect()
    }

    /// The folder itself could not be read: there may be recordings that
    /// are not listed.
    pub fn folder_damage(&self) -> Option<Damage> {
        lock(&self.inner).folder
    }

    /// Deletes for good the files of a recording that is set aside; false
    /// if it is not.
    pub(crate) fn discard_set_aside(&self, id: &str) -> std::io::Result<bool> {
        let _files = lock(&self.files);
        {
            let inner = lock(&self.inner);
            if !inner.aside.contains_key(id) || inner.open.contains_key(id) {
                return Ok(false);
            }
        }
        self.remove_files(id)?;
        lock(&self.inner).aside.remove(id);
        Ok(true)
    }

    /// Every session with a file here, and why not all, if not all.
    fn managed_ids(&self) -> (BTreeSet<String>, Option<Damage>) {
        let mut ids = BTreeSet::new();
        let mut damage = None;
        match fs::read_dir(&self.dir) {
            Ok(files) => {
                for file in files {
                    match file {
                        Ok(file) => {
                            if let Some(id) = file.file_name().to_str().and_then(managed_id) {
                                ids.insert(id.to_owned());
                            }
                        }
                        Err(_) => damage = Some(Damage::Unreadable),
                    }
                }
            }
            Err(_) => damage = Some(Damage::Unreadable),
        }
        (ids, damage)
    }

    /// Takes in the recordings `ids`, or sets them aside. The caller holds
    /// `files`.
    fn load(&self, ids: BTreeSet<String>) {
        let open: HashSet<String> = lock(&self.inner).open.keys().cloned().collect();
        for id in ids {
            let read = self.admit(&id, open.contains(&id));
            let mut inner = lock(&self.inner);
            inner.aside.remove(&id);
            match read {
                Ok(Some(entry)) => {
                    inner.entries.insert(id, entry);
                }
                Ok(None) => {}
                Err(e) => {
                    inner.aside.insert(id, Damage::of(&e));
                }
            }
        }
    }

    /// One recording's entry, its files encrypted and with their key at
    /// hand; none if there is no entry (a leftover file).
    fn admit(&self, id: &str, open: bool) -> std::io::Result<Option<Entry>> {
        let file = |suffix: &str| self.dir.join(format!("{id}.{suffix}"));
        // Before anything is rewritten: when the session was last heard of.
        let last = fs::metadata(file("cast.gz"))
            .or_else(|_| fs::metadata(file("json")))
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|t| t.as_millis() as i64);
        let missing = matches!(
            fs::symlink_metadata(file("key")),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound
        );
        let unsealed = |e: std::io::Error| match Damage::of(&e) {
            Damage::Refused => Damage::Refused,
            _ => Damage::Unsealed,
        };
        let key = if missing {
            for suffix in ["json", "json.tmp", "cast.gz", "txt.gz"] {
                if protected::encrypted_prefix(&file(suffix))? {
                    return Err(Damage::MissingKey.into());
                }
            }
            self.cipher.new_recording(&self.dir, id).map_err(unsealed)?
        } else {
            self.cipher.recording_key(&self.dir, id)?
        };
        let key = key.ok_or(Damage::MissingKey)?;
        let mut entry = None;
        for suffix in ["json.tmp", "json"] {
            let path = file(suffix);
            let label = format!("{id}.{suffix}");
            // What there was no room for is newer than the file.
            let late = (suffix == "json")
                .then(|| lock(&self.inner).unwritten.get(id).cloned())
                .flatten();
            let read = match late {
                Some(late) => Some(late),
                None => protected::read_optional(&path, 1024 * 1024)?,
            };
            let Some(bytes) = read else {
                continue;
            };
            let bytes = Zeroizing::new(bytes);
            let clear = if bytes.starts_with(b"OWLD") {
                #[cfg(test)]
                protected::opened::piece();
                key.open(label.as_bytes(), &bytes)
                    .map_err(|_| Damage::Unauthenticated)?
            } else {
                // From before the vault was encrypted. Whatever it holds,
                // it does not stay in the clear.
                key.seal(label.as_bytes(), &bytes)
                    .map_err(std::io::Error::other)
                    .and_then(|sealed| protected::atomic(&path, &sealed))
                    .map_err(unsealed)?;
                if suffix == "json" {
                    lock(&self.inner).unwritten.remove(id);
                }
                bytes
            };
            if suffix == "json" {
                entry = Some(clear);
            }
        }
        for suffix in ["cast.gz", "txt.gz"] {
            let path = file(suffix);
            if fs::symlink_metadata(&path).is_ok() {
                protected::seal_file(&path, Arc::clone(&key)).map_err(unsealed)?;
            }
        }
        let Some(clear) = entry else {
            return Ok(None);
        };
        let mut entry: Entry = serde_json::from_slice(&clear).map_err(|_| Damage::Malformed)?;
        if entry.id != id {
            return Err(Damage::Malformed.into());
        }
        if entry.end == End::Open && !open {
            entry.end = End::AppQuit;
            entry.ended_ms = Some(last.unwrap_or(entry.started_ms).max(entry.started_ms));
            entry.bytes = files_size(&self.dir, id);
            // If it cannot be written now, the next unlock does it.
            let _ = self.write_entry(&entry, Some(&key));
        } else if entry.end == End::AppQuit && entry.recorded && entry.bytes == 0 {
            // Not counted before.
            entry.bytes = files_size(&self.dir, id);
        }
        Ok(Some(entry))
    }
    fn write_entry(&self, entry: &Entry, key: Option<&LocalKey>) -> std::io::Result<()> {
        self.put_entry(&entry.id, &entry_file(entry, key)?)
    }
    /// An entry's file, whole or not at all.
    fn put_entry(&self, id: &str, bytes: &[u8]) -> std::io::Result<()> {
        let name = format!("{id}.json");
        if bytes.starts_with(b"OWLD") {
            protected::atomic(&self.dir.join(name), bytes)
        } else {
            write_whole(&self.dir, &name, bytes)
        }
    }
    /// Writes what there was no room for: the entries of sessions that
    /// ended, and why the recording of one going on stopped. The caller
    /// holds `files`.
    fn write_late(&self, files: &MutexGuard<'_, ()>) {
        let late = lock(&self.inner).unwritten.clone();
        for (id, bytes) in late {
            if self.put_entry(&id, &bytes).is_ok() {
                lock(&self.inner).unwritten.remove(&id);
            }
        }
        let stopped: Vec<String> = lock(&self.inner)
            .open
            .iter()
            .filter(|(_, live)| !live.noted && live.stopped().is_some())
            .map(|(id, _)| id.clone())
            .collect();
        for id in stopped {
            self.write_stop(&id, files);
        }
    }
    /// The recording of a session going on stopped by itself: its entry
    /// says so from now on, as OpenWard may be gone before the session is.
    /// From the writer's thread: it must not wait for the session, that
    /// waits for it to end.
    pub(crate) fn note_stop(&self, id: &str) {
        let stopped = |live: &Live| live.stopped().is_some();
        if lock(&self.inner).open.get(id).is_some_and(stopped) {
            self.write_stop(id, &lock(&self.files));
        }
    }
    fn write_stop(&self, id: &str, _files: &MutexGuard<'_, ()>) {
        let (entry, key) = {
            let mut inner = lock(&self.inner);
            let inner = &mut *inner;
            // It may have ended while the files were waited for, and what
            // is set aside is not written over.
            let Some(live) = inner.open.get(id) else {
                return;
            };
            let Some(stopped) = live.stopped().filter(|_| !inner.aside.contains_key(id)) else {
                return;
            };
            let entry = match inner.entries.get_mut(id) {
                Some(entry) => {
                    entry.stopped = Some(stopped);
                    Some(entry.clone())
                }
                // Locked, only its file has it.
                None => live
                    .key
                    .as_deref()
                    .and_then(|key| self.stored(id, key))
                    .map(|entry| Entry {
                        stopped: Some(stopped),
                        ..entry
                    }),
            };
            (entry, live.key.clone())
        };
        let Some(mut entry) = entry else { return };
        entry.bytes = files_size(&self.dir, id);
        // With no room for it either, the next time there may be.
        if self.write_entry(&entry, key.as_deref()).is_ok()
            && let Some(live) = lock(&self.inner).open.get_mut(id)
        {
            live.noted = true;
        }
    }
    /// An entry as its file has it, opened with its recording's own key.
    fn stored(&self, id: &str, key: &LocalKey) -> Option<Entry> {
        let name = format!("{id}.json");
        let bytes = protected::read_optional(&self.dir.join(&name), 1024 * 1024).ok()??;
        let clear = key.open(name.as_bytes(), &bytes).ok()?;
        serde_json::from_slice(&clear).ok()
    }
    /// It gives up as soon as `stop` is set.
    fn source(
        &self,
        id: &str,
        cast: bool,
        stop: &AtomicBool,
    ) -> std::io::Result<protected::Source> {
        let entry = self.recorded(id)?;
        let key = self.cipher.recording_key(&self.dir, id)?;
        let source = protected::Source::open(
            &if cast {
                self.cast_path(id)
            } else {
                self.text_path(id)
            },
            key,
            entry.cut_short(),
            stop,
        )?;
        #[cfg(test)]
        self.counts.opened.fetch_add(1, Ordering::Relaxed);
        Ok(source)
    }
    /// A recording once it is whole, if its session is ending
    /// ([`Self::settled`]), open to be read as many times as it takes: neither
    /// a lock nor deleting it cuts what goes on with it.
    fn whole(&self, id: &str, cast: bool) -> std::io::Result<(Entry, protected::Source)> {
        let entry = self.settled(id)?;
        let source = self.source(id, cast, &AtomicBool::new(false))?;
        Ok((entry, source))
    }
    fn reader(&self, id: &str, cast: bool) -> std::io::Result<Box<dyn std::io::Read + Send>> {
        self.source(id, cast, &AtomicBool::new(false))?.start()
    }
    /// Its text, up to where it can be read.
    fn for_each_line(&self, id: &str, f: impl FnMut(f64, &str) -> bool) -> std::io::Result<()> {
        // An error on the way leaves what came before it.
        let _ = for_each_input(self.reader(id, false)?, f);
        Ok(())
    }
    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// Called (from any thread) when entries come, change or go.
    pub fn watch(&self, wake: Changed) {
        *lock(&self.waker) = Some(wake);
    }

    fn changed(&self, id: Option<&str>) {
        // Not with the lock taken: what is told may change something else.
        let wake = lock(&self.waker).clone();
        if let Some(wake) = wake {
            wake(id);
        }
    }

    pub fn config(&self) -> Config {
        lock(&self.inner).config
    }

    /// New limits apply at once, and from the next start. Kept for this
    /// run even if they cannot be saved.
    pub fn set_config(&self, config: Config) {
        self.choose_config(config);
        self.apply_config();
    }

    /// The first half of [`Self::set_config`], that waits for nothing: it
    /// holds for the sessions that begin from now on.
    pub fn choose_config(&self, config: Config) {
        let mut inner = lock(&self.inner);
        inner.config = config;
        inner.unsaved = true;
    }

    /// The other half: saves the last ones chosen, and deletes what is past
    /// them.
    pub fn apply_config(&self) {
        self.save_config();
        self.prune();
    }

    /// Writes the last limits chosen, unless that is done. Once, though it
    /// fails: they are for this run then.
    fn save_config(&self) {
        // Whoever comes while another one writes them waits here until it has.
        let _files = lock(&self.files);
        let config = {
            let mut inner = lock(&self.inner);
            if !std::mem::take(&mut inner.unsaved) {
                return;
            }
            inner.config
        };
        let _ = write_json(&self.dir, CONFIG_FILE, &config);
    }

    /// What going by the limits of `config` would delete, and how much it
    /// takes. Nothing if it is only what the ones of now delete anyway.
    pub fn would_delete(&self, config: Config) -> (u32, u64) {
        let inner = lock(&self.inner);
        let now: HashSet<&str> = past_limits(&inner, inner.config)
            .into_iter()
            .map(|e| e.id.as_str())
            .collect();
        let then = past_limits(&inner, config);
        if then.iter().all(|e| now.contains(e.id.as_str())) {
            return (0, 0);
        }
        (then.len() as u32, then.iter().map(|e| e.bytes).sum())
    }

    /// Every entry, the newest first.
    pub fn list(&self) -> Vec<Entry> {
        let inner = lock(&self.inner);
        let mut list: Vec<Entry> = inner
            .entries
            .values()
            .map(|e| self.now(&inner, e))
            .collect();
        list.sort_by(|a, b| b.started_ms.cmp(&a.started_ms).then(b.id.cmp(&a.id)));
        list
    }

    pub fn entry(&self, id: &str) -> Option<Entry> {
        let inner = lock(&self.inner);
        inner.entries.get(id).map(|e| self.now(&inner, e))
    }

    /// An entry as it is now: a session going on, with the room its
    /// recording takes so far.
    fn now(&self, inner: &Inner, entry: &Entry) -> Entry {
        let mut entry = entry.clone();
        if let Some(recording) = going(inner, &entry.id) {
            entry.bytes = files_size(&self.dir, &entry.id);
            entry.stopped = recording.stopped();
        }
        entry
    }

    pub fn usage(&self) -> Usage {
        let inner = lock(&self.inner);
        let mut usage = Usage::default();
        for e in inner.entries.values() {
            usage.entries += 1;
            // As in `now`, without copying every entry to add them up.
            usage.bytes += match going(&inner, &e.id) {
                Some(_) => files_size(&self.dir, &e.id),
                None => e.bytes,
            };
            usage.recorded += u32::from(e.recorded);
            usage.saved += u32::from(e.saved.is_some());
        }
        usage
    }

    /// Starts a session's entry, and its recording if `begin.record`.
    pub fn begin(self: &Arc<Self>, begin: Begin) -> std::io::Result<Arc<Session>> {
        let id = crate::vault::proto::ItemId::new().to_string();
        self.begin_with_id(begin, id)
    }

    fn begin_with_id(self: &Arc<Self>, begin: Begin, id: String) -> std::io::Result<Arc<Session>> {
        self.start(begin, id, None)
    }

    /// The entry alone of a session that was to be recorded and could not
    /// be, for this reason.
    pub(crate) fn begin_unrecorded(
        self: &Arc<Self>,
        mut begin: Begin,
        why: String,
    ) -> std::io::Result<Arc<Session>> {
        begin.record = false;
        let stopped = Stopped {
            stop: Stop::NotStarted,
            why: Some(why),
        };
        let id = crate::vault::proto::ItemId::new().to_string();
        self.start(begin, id, Some(stopped))
    }

    fn start(
        self: &Arc<Self>,
        begin: Begin,
        id: String,
        stopped: Option<Stopped>,
    ) -> std::io::Result<Arc<Session>> {
        let files = lock(&self.files);
        // It does not wait for that: who begins may be the interface, and it
        // takes as long as there is to encrypt.
        if self.encrypting.load(Ordering::Relaxed) && !self.cipher.encrypted() {
            return Err(std::io::Error::other(BeingEncrypted));
        }
        let key = self.cipher.new_recording(&self.dir, &id)?;
        let started_ms = now_ms();
        let entry = Entry {
            id: id.clone(),
            place: begin.place,
            label: begin.label,
            address: begin.address,
            marking: begin.marking,
            system: begin.system,
            started_ms,
            ended_ms: None,
            end: End::Open,
            tmux: begin.tmux,
            recorded: begin.record,
            bytes: 0,
            commands: 0,
            full_screen: None,
            stopped,
            saved: None,
        };
        let recorder = if begin.record {
            let header = Header::new(
                begin.cols,
                begin.rows,
                started_ms / 1000,
                &entry.label,
                &begin.term,
            );
            match Recorder::start(
                &self.cast_path(&id),
                &self.text_path(&id),
                &header,
                key.clone(),
            ) {
                Ok(recorder) => Some(recorder),
                Err(error) => {
                    let _ = self.remove_files(&id);
                    return Err(error);
                }
            }
        } else {
            None
        };
        if let Err(error) = self.write_entry(&entry, key.as_deref()) {
            // Join the recorder before removing files, so no late writer
            // can leave output behind after a failed session start.
            drop(recorder);
            let _ = self.remove_files(&id);
            return Err(error);
        }
        let session = Arc::new(Session {
            logs: Arc::clone(self),
            id: id.clone(),
            recorder,
            key: Mutex::new(key.clone()),
            plain: AtomicBool::new(!entry.tmux),
            deleted: AtomicBool::new(false),
            ending: Mutex::new(()),
            entry: Mutex::new(entry.clone()),
        });
        {
            let live = Live {
                session: Arc::downgrade(&session),
                recording: session.recorder.as_ref().map(Recorder::shared),
                saved: None,
                key,
                noted: false,
            };
            let mut inner = lock(&self.inner);
            inner.open.insert(id.clone(), live);
            inner.entries.insert(id.clone(), entry);
        }
        drop(files);
        self.changed(Some(&id));
        Ok(session)
    }

    /// Keeps an entry for good, with a note (or changes the note).
    pub fn save(&self, id: &str, note: &str) -> std::io::Result<()> {
        self.set_saved(id, |was| {
            Some(Saved {
                note: note.trim().to_owned(),
                at_ms: was.map_or_else(now_ms, |s| s.at_ms),
            })
        })
    }

    /// Lets the limits delete it again.
    pub fn unsave(&self, id: &str) -> std::io::Result<()> {
        self.set_saved(id, |_| None)?;
        self.prune();
        Ok(())
    }

    fn set_saved(
        &self,
        id: &str,
        change: impl FnOnce(Option<Saved>) -> Option<Saved>,
    ) -> std::io::Result<()> {
        let files = lock(&self.files);
        let mut entry = lock(&self.inner)
            .entries
            .get(id)
            .cloned()
            .ok_or_else(|| std::io::Error::new(std::io::ErrorKind::NotFound, id.to_owned()))?;
        entry.saved = change(entry.saved.take());
        let key = self.cipher.recording_key(&self.dir, id)?;
        self.write_entry(&entry, key.as_deref())?;
        {
            // Only that: one going on may have counted another command.
            let mut inner = lock(&self.inner);
            inner.unwritten.remove(id);
            if let Some(live) = inner.open.get_mut(id) {
                live.saved.clone_from(&entry.saved);
            }
            if let Some(kept) = inner.entries.get_mut(id) {
                kept.saved = entry.saved;
            }
        }
        drop(files);
        self.changed(Some(id));
        Ok(())
    }

    /// Deletes an entry and its recording; false for a session still
    /// going on, or one that is not there.
    pub fn delete(&self, id: &str) -> std::io::Result<bool> {
        let files = lock(&self.files);
        {
            let inner = lock(&self.inner);
            if inner.open.contains_key(id) || !inner.entries.contains_key(id) {
                return Ok(false);
            }
        }
        self.remove_files(id)?;
        lock(&self.inner).entries.remove(id);
        self.write_late(&files);
        drop(files);
        self.changed(Some(id));
        Ok(true)
    }

    /// Deletes an entry and its recording even if its session goes on:
    /// that goes on without them. False for one that is not there.
    pub fn stop_and_delete(&self, id: &str) -> std::io::Result<bool> {
        // It ends out of the locks: its last write is waited for.
        let live = lock(&self.inner)
            .open
            .get(id)
            .and_then(|live| live.session.upgrade());
        let Some(session) = live else {
            return self.delete(id);
        };
        session.deleted.store(true, Ordering::Relaxed);
        // If it was already ending, this waits until it has.
        session.finish(End::Closed);
        let deleted = self.delete(id);
        if let Some(r) = &session.recorder {
            r.shared().tell();
        }
        // The limits may have deleted it just now.
        deleted.map(|_| true)
    }

    /// Deletes closed sessions, saved ones and managed orphans. Active
    /// sessions, configuration and unrelated names/directories stay, and
    /// so do the ones set aside, that are discarded on their own.
    /// Returns sessions removed (an orphan's files count as one session).
    pub fn delete_all(&self) -> std::io::Result<u32> {
        // One whose tab was just closed is over for whoever asks.
        self.settle();
        let files = lock(&self.files);
        let (keep, mut ids) = {
            let inner = lock(&self.inner);
            (
                inner
                    .open
                    .keys()
                    .chain(inner.aside.keys())
                    .cloned()
                    .collect::<HashSet<_>>(),
                inner.entries.keys().cloned().collect::<BTreeSet<_>>(),
            )
        };
        let mut error = None;
        match fs::read_dir(&self.dir) {
            Ok(entries) => {
                for entry in entries {
                    let result = entry.and_then(|entry| {
                        let kind = entry.file_type()?;
                        if (kind.is_file() || kind.is_symlink())
                            && let Some(name) = entry.file_name().to_str()
                            && let Some(id) = managed_id(name)
                        {
                            ids.insert(id.to_owned());
                        }
                        Ok(())
                    });
                    if let Err(e) = result
                        && error.is_none()
                    {
                        error = Some(e);
                    }
                }
            }
            Err(e) => error = Some(e),
        }
        let mut removed = 0;
        for id in ids.into_iter().filter(|id| !keep.contains(id)) {
            match self.remove_files(&id) {
                Ok(()) => {
                    lock(&self.inner).entries.remove(&id);
                    removed += 1;
                }
                Err(e) => {
                    if error.is_none() {
                        error = Some(e);
                    }
                }
            }
        }
        self.write_late(&files);
        drop(files);
        self.changed(None);
        match error {
            Some(error) => Err(error),
            None => Ok(removed),
        }
    }

    /// The key goes last, and only once the rest is gone: a file that
    /// would not go can still be read, and deleted another time.
    fn remove_files(&self, id: &str) -> std::io::Result<()> {
        let mut result = Ok(());
        for path in [
            self.cast_path(id),
            self.text_path(id),
            self.dir.join(format!("{id}.json")),
            self.dir.join(format!("{id}.json.tmp")),
        ] {
            result = result.and(remove(&path));
        }
        result?;
        lock(&self.inner).unwritten.remove(id);
        remove(&self.dir.join(format!("{id}.key")))
    }

    /// Deletes what is past the limits: entries older than the days kept,
    /// then the oldest until the space fits. Never a saved one, nor one
    /// going on.
    pub fn prune(&self) {
        // One whose files do not go is not tried again this time.
        let mut tried = HashSet::new();
        loop {
            let files = lock(&self.files);
            // Again each time: one may have got a note meanwhile.
            let doomed: Vec<String> = {
                let inner = lock(&self.inner);
                past_limits(&inner, inner.config)
                    .iter()
                    .filter(|e| !tried.contains(&e.id))
                    .take(DELETED_AT_ONCE)
                    .map(|e| e.id.clone())
                    .collect()
            };
            #[cfg(test)]
            (self.counts.deleted).fetch_max(doomed.len(), Ordering::Relaxed);
            for id in &doomed {
                if self.remove_files(id).is_ok() {
                    lock(&self.inner).entries.remove(id);
                }
            }
            self.write_late(&files);
            drop(files);
            let more = doomed.len() == DELETED_AT_ONCE;
            tried.extend(doomed);
            if !more {
                break;
            }
            // Taken again at once, whoever waits for it would not get it.
            thread::sleep(Duration::from_millis(1));
        }
        if !tried.is_empty() {
            self.changed(None);
        }
    }

    fn cast_path(&self, id: &str) -> PathBuf {
        self.dir.join(format!("{id}.cast.gz"))
    }

    fn text_path(&self, id: &str) -> PathBuf {
        self.dir.join(format!("{id}.txt.gz"))
    }

    fn recorded(&self, id: &str) -> std::io::Result<Entry> {
        match self.entry(id) {
            Some(e) if e.recorded => Ok(e),
            _ => Err(std::io::Error::new(
                std::io::ErrorKind::NotFound,
                format!("no recording {id}"),
            )),
        }
    }

    /// The same, once it is whole if its session is ending: its tab was just
    /// closed, and there may be much left to write. One that goes on is not
    /// waited for. Never on the interface's thread, nor with a lock taken.
    fn settled(&self, id: &str) -> std::io::Result<Entry> {
        let ending = lock(&self.ending);
        let this = |ids: &mut Vec<String>| ids.iter().any(|e| e == id);
        drop(self.ended.wait_while(ending, this));
        self.recorded(id)
    }

    /// A recording, as far as it is written, all of it in memory.
    pub fn read(&self, id: &str) -> std::io::Result<Recording> {
        self.settled(id)?;
        let file = self.reader(id, true)?;
        cast::read(BufReader::new(MultiGzDecoder::new(file)))
    }

    /// Its text lines, `(seconds, line)`, as far as they are written, all of
    /// them in memory.
    pub fn text(&self, id: &str) -> std::io::Result<Vec<(f64, String)>> {
        let mut lines = Vec::new();
        let (entry, source) = self.whole(id, false)?;
        text_lines(&source, &entry, |t, line| {
            lines.push((t, line.to_owned()));
            true
        })?;
        Ok(lines)
    }

    /// Another search begins, or the last one is not wanted any more: the
    /// ones before stop where they are. Its number, for [`Self::search`].
    pub fn begin_search(&self) -> u32 {
        self.searches
            .fetch_add(1, Ordering::Relaxed)
            .wrapping_add(1)
    }

    /// Looks for `query` (ignoring case) in the recordings' text, the
    /// newest first; `found` gets each session with matches, and stops the
    /// search by returning false. So does another search, that began after
    /// this one, `number` ([`Self::begin_search`]).
    pub fn search(&self, number: u32, query: &str, mut found: impl FnMut(Found) -> bool) {
        let needle = query.trim().to_lowercase();
        if needle.is_empty() {
            return;
        }
        let wanted = || self.searches.load(Ordering::Relaxed) == number;
        for entry in self.list().into_iter().filter(|e| e.recorded) {
            let Some((hits, total)) = self.matches(&entry.id, &needle, wanted) else {
                return;
            };
            if total > 0 && !found(Found { entry, hits, total }) {
                return;
            }
        }
    }

    /// The lines of a recording that have `needle`, in lower case: the first
    /// ones, and how many. None as soon as they are not `wanted`.
    fn matches(
        &self,
        id: &str,
        needle: &str,
        mut wanted: impl FnMut() -> bool,
    ) -> Option<(Vec<Hit>, usize)> {
        if !wanted() {
            return None;
        }
        let (mut hits, mut total) = (Vec::new(), 0);
        let (mut lines, mut left) = (0_usize, false);
        let _ = self.for_each_line(id, |t, line| {
            lines += 1;
            left = lines.is_multiple_of(LINES_AT_ONCE) && !wanted();
            if !left && line.to_lowercase().contains(needle) {
                total += 1;
                if hits.len() < HITS_SHOWN {
                    hits.push(Hit {
                        at: t,
                        line: line.to_owned(),
                    });
                }
            }
            !left
        });
        (!left).then_some((hits, total))
    }

    /// Writes the recording as it is, an asciicast v2 file that asciinema
    /// plays.
    pub fn export_cast(&self, id: &str, to: &Path) -> std::io::Result<()> {
        let (entry, source) = self.whole(id, true)?;
        export(to, &|out| {
            let mut from = BufReader::new(MultiGzDecoder::new(source.start()?));
            let mut line = Vec::new();
            let mut any = false;
            loop {
                line.clear();
                match from.read_until(b'\n', &mut line) {
                    Err(e) if !entry.cut_short() => return Err(e),
                    Ok(_) if line.ends_with(b"\n") => out.write_all(&line)?,
                    // A recording cut short ends at its last whole line.
                    _ => break,
                }
                any = true;
            }
            if any { Ok(()) } else { Err(nothing_written()) }
        })
    }

    /// Writes what was seen as plain text, a line per line.
    pub fn export_text(&self, id: &str, to: &Path) -> std::io::Result<()> {
        let (entry, source) = self.whole(id, false)?;
        export(to, &|out| {
            let mut any = false;
            write_lines(out, |f| {
                text_lines(&source, &entry, |_, line| {
                    any = true;
                    f(line)
                })
            })?;
            if !any && entry.cut_short() {
                // Nothing was written, or all of it went by in full screen.
                return Err(std::io::Error::new(
                    std::io::ErrorKind::InvalidData,
                    "this recording has no text",
                ));
            }
            Ok(())
        })
    }

    /// Writes what [`Self::command_text`] gives, however long.
    pub fn export_command(&self, id: &str, index: usize, to: &Path) -> std::io::Result<()> {
        let (_, source) = self.whole(id, true)?;
        export(to, &|out| {
            write_lines(out, |f| command_lines(&source, index, f))
        })
    }

    /// What was seen as plain text, a line per line, however long.
    pub fn plain_text(&self, id: &str) -> std::io::Result<String> {
        let (entry, source) = self.whole(id, false)?;
        let mut out = Vec::new();
        write_lines(&mut out, |f| text_lines(&source, &entry, |_, line| f(line)))?;
        String::from_utf8(out).map_err(std::io::Error::other)
    }

    /// The same, to copy it: none from [`COPY_LIMIT`] on.
    pub fn copy_text(&self, id: &str) -> std::io::Result<Option<String>> {
        let (entry, source) = self.whole(id, false)?;
        short_text(|f| text_lines(&source, &entry, |_, line| f(line)))
    }

    /// The text lines around a moment: up to `before` that began before
    /// it and `after` from it on. What a search result shows of itself.
    pub fn lines_around(
        &self,
        id: &str,
        at: f64,
        before: usize,
        after: usize,
    ) -> std::io::Result<Vec<(f64, String)>> {
        self.settled(id)?;
        let mut earlier = std::collections::VecDeque::with_capacity(before + 1);
        let mut later = Vec::new();
        self.for_each_line(id, |t, line| {
            if t < at {
                earlier.push_back((t, line.to_owned()));
                if earlier.len() > before {
                    earlier.pop_front();
                }
                true
            } else {
                later.push((t, line.to_owned()));
                later.len() < after
            }
        })?;
        Ok(earlier.into_iter().chain(later).collect())
    }

    /// What the page shows of a session: its last text lines and its
    /// markers (commands and OpenWard's own), without replaying it.
    pub fn preview(&self, id: &str, lines: usize) -> std::io::Result<Preview> {
        let entry = self.settled(id)?;
        let mut last = std::collections::VecDeque::with_capacity(lines + 1);
        self.for_each_line(id, |t, line| {
            last.push_back((t, line.to_owned()));
            if last.len() > lines {
                last.pop_front();
            }
            true
        })?;
        let look = entry.full_screen.is_none() && entry.commands == 0;
        let (markers, looked) = self.skim(id, look)?;
        Ok(Preview {
            lines: last.into(),
            markers,
            full_screen: entry.full_screen.unwrap_or(looked),
        })
    }

    /// A recording's markers, `(seconds, label)`, reading only those.
    pub fn markers(&self, id: &str) -> std::io::Result<Vec<(f64, String)>> {
        self.settled(id)?;
        Ok(self.skim(id, false)?.0)
    }

    /// A recording's markers and, with `look`, whether all of it went by in
    /// full screen.
    fn skim(&self, id: &str, look: bool) -> std::io::Result<(Vec<(f64, String)>, bool)> {
        let file = self.reader(id, true)?;
        let mut input = BufReader::new(MultiGzDecoder::new(file));
        let mut line = String::new();
        let mut markers = Vec::new();
        let mut filter = text::TextFilter::default();
        // The header.
        input.read_line(&mut line)?;
        loop {
            line.clear();
            match input.read_line(&mut line) {
                Ok(0) | Err(_) => break,
                Ok(_) if !line.ends_with('\n') => break,
                Ok(_) => {}
            }
            // Output is most of it: only what is needed is parsed.
            let looking = look && !filter.has_text();
            if !looking && !line.contains(", \"m\", ") {
                continue;
            }
            let Ok((t, code, data)) = serde_json::from_str::<(f64, String, String)>(&line) else {
                continue;
            };
            match code.as_str() {
                "m" => markers.push((t, data)),
                "o" if looking => filter.feed(t, &data, &mut |_, _| {}),
                _ => {}
            }
        }
        filter.finish(&mut |_, _| {});
        Ok((markers, look && filter.full_screen(false)))
    }

    /// The `index`th command (from 0), its line and what came out after it,
    /// to copy it: none from [`COPY_LIMIT`] on.
    pub fn command_text(&self, id: &str, index: usize) -> std::io::Result<Option<String>> {
        let (_, source) = self.whole(id, true)?;
        short_text(|f| command_lines(&source, index, f))
    }

    /// A player for a recording, with a terminal of its own. It has the
    /// recording and its key until it is gone or the vault locks.
    pub fn player(&self, id: &str, scrollback: usize) -> std::io::Result<Arc<Player>> {
        // Known before it has the key: it goes over the whole recording, and
        // the vault may lock meanwhile.
        let stop = Arc::new(AtomicBool::new(false));
        {
            let mut watched = lock(&self.watched);
            watched.opening.retain(|o| o.strong_count() > 0);
            watched.opening.push(Arc::downgrade(&stop));
        }
        let entry = self.settled(id)?;
        let file = self.source(id, true, &stop)?;
        let source = move || -> std::io::Result<player::Input> {
            Ok(Box::new(BufReader::new(MultiGzDecoder::new(file.start()?))))
        };
        let full_screen = match entry.full_screen {
            // A command that ran is text.
            None if entry.commands > 0 => Some(false),
            known => known,
        };
        let player = Player::open(Box::new(source), full_screen, scrollback, &stop)?;
        let mut watched = lock(&self.watched);
        if stop.load(Ordering::Relaxed) {
            return Err(protected::given_up());
        }
        watched.players.retain(|p| p.strong_count() > 0);
        watched.players.push(Arc::downgrade(&player));
        Ok(player)
    }

    /// A session going on ran one more command: its entry says so.
    fn counted(&self, id: &str) {
        if let Some(entry) = lock(&self.inner).entries.get_mut(id) {
            entry.commands += 1;
        }
        self.changed(Some(id));
    }

    fn finished(&self, mut entry: Entry, key: Option<Arc<LocalKey>>) {
        let id = entry.id.clone();
        {
            let _files = lock(&self.files);
            let aside = {
                let inner = lock(&self.inner);
                // As it was left while it went on.
                entry.saved = inner.open.get(&entry.id).and_then(|l| l.saved.clone());
                inner.aside.contains_key(&entry.id)
            };
            let late = if aside {
                None
            } else {
                entry_file(&entry, key.as_deref())
                    .ok()
                    .filter(|bytes| self.put_entry(&entry.id, bytes).is_err())
            };
            let mut inner = lock(&self.inner);
            inner.open.remove(&entry.id);
            if let Some(late) = late {
                inner.unwritten.insert(entry.id.clone(), late);
            }
            if self.cipher.available() && !aside {
                inner.entries.insert(entry.id.clone(), entry);
            }
        }
        self.prune();
        self.changed(Some(&id));
    }
}

/// What is recorded of a session, while it goes on.
fn going<'a>(inner: &'a Inner, id: &str) -> Option<&'a Arc<recorder::Shared>> {
    inner.open.get(id)?.recording.as_ref()
}

/// The entries past the limits of `config`: those older than the days
/// kept, then the oldest until the space fits. Never a saved one, nor one
/// going on.
fn past_limits(inner: &Inner, config: Config) -> Vec<&Entry> {
    let cutoff = now_ms() - i64::from(config.keep_days) * 24 * 60 * 60 * 1000;
    let mut oldest_first: Vec<&Entry> = inner
        .entries
        .values()
        .filter(|e| e.saved.is_none() && !inner.open.contains_key(&e.id))
        .collect();
    oldest_first.sort_by(|a, b| (a.started_ms, &a.id).cmp(&(b.started_ms, &b.id)));
    let mut total: u64 = inner.entries.values().map(|e| e.bytes).sum();
    oldest_first.retain(|e| {
        let old = config.keep_days > 0 && e.ended_ms.unwrap_or(e.started_ms) < cutoff;
        let over = config.max_bytes > 0 && total > config.max_bytes;
        if old || over {
            total = total.saturating_sub(e.bytes);
        }
        old || over
    });
    oldest_first
}

/// A recording that ended before anything of it was written.
fn nothing_written() -> std::io::Error {
    std::io::Error::new(
        std::io::ErrorKind::InvalidData,
        "nothing of this recording was written",
    )
}

/// What goes to a file the user chose. It may be asked for more than once, and
/// has to be the same each time: from a recording that is already open.
type Contents<'a> = &'a dyn Fn(&mut dyn Write) -> std::io::Result<()>;

/// Goes over some lines, one at a time, until it is told to stop with false.
/// [`write_lines`] and [`short_text`] say what to do with each.
type EachLine<'a> = &'a mut dyn FnMut(&str) -> bool;

/// Writes `lines`, one per line.
fn write_lines(
    out: &mut dyn Write,
    lines: impl FnOnce(EachLine<'_>) -> std::io::Result<()>,
) -> std::io::Result<()> {
    let mut wrote = Ok(());
    lines(&mut |line| {
        wrote = writeln!(out, "{line}");
        wrote.is_ok()
    })?;
    wrote
}

/// `lines`, one per line; none from [`COPY_LIMIT`] on, without reading the
/// rest.
fn short_text(
    lines: impl FnOnce(EachLine<'_>) -> std::io::Result<()>,
) -> std::io::Result<Option<String>> {
    let mut out = String::new();
    let mut fits = true;
    lines(&mut |line| {
        fits = out.len() + line.len() + 1 < COPY_LIMIT;
        if fits {
            out.push_str(line);
            out.push('\n');
        }
        fits
    })?;
    Ok(fits.then_some(out))
}

/// A recording's text, a line at a time until `f` returns false. Half of it
/// does not go out as if it were all: that is an error, unless it is known to
/// end short.
fn text_lines(
    source: &protected::Source,
    entry: &Entry,
    f: impl FnMut(f64, &str) -> bool,
) -> std::io::Result<()> {
    match for_each_input(source.start()?, f) {
        Err(_) if entry.cut_short() => Ok(()),
        read => read,
    }
}

/// The lines of a command, until `f` returns false. Its marker comes at
/// Enter, so the lines completed from there to the next marker are the
/// command's; the line being written at the next one (the next prompt)
/// is not.
fn command_lines(source: &protected::Source, index: usize, f: EachLine<'_>) -> std::io::Result<()> {
    let events = Events::new(BufReader::new(MultiGzDecoder::new(source.start()?)))?;
    let mut filter = text::TextFilter::default();
    let mut seen = 0;
    let mut found = false;
    let mut more = true;
    for (t, event) in events {
        match event {
            cast::Event::Output(s) => {
                filter.feed(t, &s, &mut |_, line| {
                    more = more && (!found || f(line));
                });
                if !more {
                    return Ok(());
                }
            }
            cast::Event::Marker(label) if cast::command_of(&label).is_some() => {
                if found {
                    return Ok(());
                }
                found = seen == index;
                seen += 1;
            }
            _ => {}
        }
    }
    if found {
        Ok(())
    } else {
        Err(std::io::Error::new(
            std::io::ErrorKind::NotFound,
            format!("no command {index}"),
        ))
    }
}

/// Writes a file the user chose, whole: what was there is not lost to a
/// recording that cannot be read, nor to a disk without room for it.
fn export(to: &Path, contents: Contents<'_>) -> std::io::Result<()> {
    let link = fs::symlink_metadata(to).is_ok_and(|m| m.is_symlink());
    // Where a link leads: it stays. None if that cannot be told, as when
    // nothing is there yet: it is followed by writing on it.
    let place = || {
        fs::canonicalize(to)
            .ok()
            .or_else(|| (!link).then(|| to.to_owned()))
    };
    let old = fs::metadata(to);
    let new = old
        .as_ref()
        .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound);
    let old = old.ok();
    // What is not a file (a pipe) stays what it is.
    if old.as_ref().is_none_or(fs::Metadata::is_file)
        && let Some(place) = place()
    {
        if old.is_some() {
            // One that cannot be written is not to be replaced either.
            fs::OpenOptions::new().write(true).open(&place)?;
        }
        if replace(&place, old.as_ref(), contents)? {
            return Ok(());
        }
    }
    // Here it is written over as it comes: only once it is known to come
    // whole.
    contents(&mut std::io::sink())?;
    let mut file = BufWriter::new(create(to)?);
    contents(&mut file)
        .and_then(|()| file.flush())
        .inspect_err(|_| {
            if new && let Some(place) = place() {
                let _ = fs::remove_file(place);
            }
        })
}

/// Writes `contents` beside `to` and then puts them in its place. Whoever
/// could read the one there was (`old`) still can; a new one is only the
/// user's. False if that place takes no other file, only that one.
fn replace(to: &Path, old: Option<&fs::Metadata>, contents: Contents<'_>) -> std::io::Result<bool> {
    use std::io::ErrorKind;
    let folder = to.parent().ok_or(ErrorKind::InvalidInput)?;
    let mut file = match tempfile::NamedTempFile::new_in(folder) {
        Err(e)
            if matches!(
                e.kind(),
                ErrorKind::PermissionDenied
                    | ErrorKind::ReadOnlyFilesystem
                    | ErrorKind::Unsupported
            ) =>
        {
            return Ok(false);
        }
        file => file?,
    };
    {
        let mut out = BufWriter::new(&mut file);
        contents(&mut out)?;
        out.flush()?;
    }
    #[cfg(unix)]
    if let Some(old) = old {
        use std::os::unix::fs::{MetadataExt, PermissionsExt, fchown};
        let mut mode = old.mode() & 0o777;
        if fchown(file.as_file(), None, Some(old.gid())).is_err() {
            // What its group could do is not for another one.
            mode &= !0o070;
        }
        // Where there are none, there is nothing to keep.
        let _ = file
            .as_file()
            .set_permissions(fs::Permissions::from_mode(mode));
    }
    #[cfg(not(unix))]
    let _ = old;
    match file.persist(to) {
        Ok(_) => Ok(true),
        Err(e)
            if matches!(
                e.error.kind(),
                ErrorKind::StorageFull | ErrorKind::QuotaExceeded
            ) =>
        {
            Err(e.error)
        }
        // Another program may have it open.
        Err(_) => Ok(false),
    }
}

/// Deletes a file; one that is not there is deleted already.
fn remove(path: &Path) -> std::io::Result<()> {
    match fs::remove_file(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

/// Only this module's complete session filenames belong to the sweep.
/// Canonical UUID spelling also excludes traversal and configuration names.
fn managed_id(name: &str) -> Option<&str> {
    let id = [".json.tmp", ".cast.gz", ".txt.gz", ".json", ".key"]
        .into_iter()
        .find_map(|suffix| name.strip_suffix(suffix))?;
    let parsed = id.parse::<crate::vault::proto::ItemId>().ok()?;
    (parsed.to_string() == id).then_some(id)
}

fn write_entry(dir: &Path, entry: &Entry) -> std::io::Result<()> {
    write_json(dir, &format!("{}.json", entry.id), entry)
}

/// What an entry's file has: sealed, if there is a key.
fn entry_file(entry: &Entry, key: Option<&LocalKey>) -> std::io::Result<Vec<u8>> {
    let Some(key) = key else {
        return serde_json::to_vec_pretty(entry).map_err(std::io::Error::other);
    };
    let clear = Zeroizing::new(serde_json::to_vec(entry).map_err(std::io::Error::other)?);
    key.seal(format!("{}.json", entry.id).as_bytes(), &clear)
        .map_err(std::io::Error::other)
}

/// `value` in `dir/name`, whole or not at all.
fn write_json(dir: &Path, name: &str, value: &impl Serialize) -> std::io::Result<()> {
    let bytes = serde_json::to_vec_pretty(value).map_err(std::io::Error::other)?;
    write_whole(dir, name, &bytes)
}

fn write_whole(dir: &Path, name: &str, bytes: &[u8]) -> std::io::Result<()> {
    let tmp = dir.join(format!("{name}.tmp"));
    let mut file = create(&tmp)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    fs::rename(tmp, dir.join(name))
}

fn files_size(dir: &Path, id: &str) -> u64 {
    ["cast.gz", "txt.gz"]
        .iter()
        .filter_map(|ext| fs::metadata(dir.join(format!("{id}.{ext}"))).ok())
        .map(|m| m.len())
        .sum()
}

/// Calls `f` with each whole line of a text file until it returns false.
/// Says whether it could be read to its end.
fn for_each_input(
    input: impl std::io::Read,
    mut f: impl FnMut(f64, &str) -> bool,
) -> std::io::Result<()> {
    let mut input = BufReader::new(MultiGzDecoder::new(input));
    let mut line = String::new();
    loop {
        line.clear();
        match input.read_line(&mut line) {
            Err(e) => return Err(e),
            Ok(0) => return Ok(()),
            Ok(_) if !line.ends_with('\n') => return Ok(()),
            Ok(_) => {}
        }
        let Some((t, text)) = line.trim_end_matches('\n').split_once('\t') else {
            continue;
        };
        let Ok(t) = t.parse() else { continue };
        if !f(t, text) {
            return Ok(());
        }
    }
}

/// A session going on: what its terminal tells, to its entry and its
/// recording.
pub struct Session {
    logs: Arc<Logs>,
    /// Its entry's, that is out of reach while it ends.
    id: String,
    recorder: Option<Recorder>,
    key: Mutex<Option<Arc<LocalKey>>>,
    entry: Mutex<Entry>,
    /// A shell of it was neither in tmux nor over Mosh: what is printed
    /// outside full screen is its own.
    plain: AtomicBool,
    /// Its entry and its recording were deleted: it goes on without them.
    deleted: AtomicBool,
    /// Held while it ends, until its entry is in its place.
    ending: Mutex<()>,
}

impl Session {
    pub fn id(&self) -> String {
        self.id.clone()
    }

    /// It has a recording, even if nothing more goes into it.
    pub fn recording(&self) -> bool {
        self.recorder.is_some() && !self.deleted.load(Ordering::Relaxed)
    }

    /// Called (from another thread) when the recording stops by itself,
    /// leaves something out or is deleted.
    pub(crate) fn watch(&self, wake: Waker) {
        if let Some(r) = &self.recorder {
            r.watch(wake);
        }
    }

    pub(crate) fn output(&self, bytes: &[u8]) {
        if let Some(r) = &self.recorder {
            r.output(bytes);
        }
    }

    pub(crate) fn resize(&self, cols: u16, rows: u16) {
        if let Some(r) = &self.recorder {
            r.resize(cols, rows);
        }
    }

    pub(crate) fn mark(&self, mark: Mark) {
        if let Some(r) = &self.recorder {
            r.marker(mark.label().into());
        }
    }

    /// A command that ran: a marker to jump to. Not while paused.
    pub(crate) fn command(&self, command: &str) {
        let command = command.trim();
        if command.is_empty() {
            return;
        }
        if let Some(r) = &self.recorder
            && r.command(cast::command_label(command))
        {
            let id = {
                let mut entry = lock(&self.entry);
                entry.commands += 1;
                entry.id.clone()
            };
            self.logs.counted(&id);
        }
    }

    pub(crate) fn set_tmux(&self, tmux: bool) {
        lock(&self.entry).tmux = tmux;
    }

    /// Another shell of the session begins: before anything it prints.
    pub(crate) fn new_shell(&self) {
        if let Some(r) = &self.recorder {
            r.new_shell();
        }
    }

    pub(crate) fn set_plain(&self, plain: bool) {
        self.plain.store(plain, Ordering::Relaxed);
    }

    /// Stops recording what comes out, or starts again. False when there
    /// is no recording, or it already was so.
    /// `screen` is what is on it, as [`Recorder::pause`] wants it.
    pub(crate) fn pause(&self, paused: bool, screen: Option<Vec<String>>) -> bool {
        self.recorder
            .as_ref()
            .is_some_and(|r| r.pause(paused, screen))
    }

    /// Why the recording needs to be told how the terminal is, if it does
    /// ([`Recorder::behind`]).
    pub(crate) fn behind(&self, last: bool) -> Option<Gap> {
        self.recorder.as_ref()?.behind(last)
    }

    /// What is on screen is from before it ([`Recorder::hide_screen`]).
    pub(crate) fn hide_screen(&self) {
        if let Some(r) = &self.recorder {
            r.hide_screen();
        }
    }

    pub(crate) fn catch_up(&self, now: ScreenState, drawn: Option<Vec<u8>>) {
        if let Some(r) = &self.recorder {
            r.catch_up(now, drawn);
        }
    }

    pub fn paused(&self) -> bool {
        self.recorder.as_ref().is_some_and(Recorder::paused)
    }

    /// Why what comes out is not being recorded, if it was to be.
    pub fn stopped(&self) -> Option<Stopped> {
        if self.deleted.load(Ordering::Relaxed) {
            return None;
        }
        match &self.recorder {
            Some(r) => r.shared().stopped(),
            None => lock(&self.entry).stopped.clone(),
        }
    }

    /// Some output came faster than it could be written, and is missing.
    pub fn omitted(&self) -> bool {
        self.recorder.as_ref().is_some_and(Recorder::omitted)
    }

    /// The disk takes no more from now on.
    #[cfg(test)]
    pub(crate) fn break_writing(&self) {
        self.recorder.as_ref().unwrap().fail();
    }

    /// What is left to write waits until it is let go, as with a disk that
    /// takes its time ([`Recorder::hold`]).
    #[cfg(test)]
    pub(crate) fn hold_writing(&self, held: bool) {
        self.recorder.as_ref().unwrap().hold(held);
    }

    /// Ends the session: the recording is closed and the entry says how
    /// it ended. Once; later calls only wait until it has.
    pub(crate) fn finish(&self, end: End) {
        let _ending = Ending::new(&self.logs, &self.id);
        self.finish_at(end, now_ms());
    }

    /// Ends it now, as [`Self::finish`], on a thread of its own: the last
    /// write waits for the disk, and neither who closes a tab nor the network
    /// are to wait for it. [`Logs::settle`] does.
    pub(crate) fn end_later(self: Arc<Self>, end: End) {
        let at = now_ms();
        let ending = Ending::new(&self.logs, &self.id);
        let session = Arc::clone(&self);
        let started = thread::Builder::new()
            .name("openward-ending".into())
            .spawn(move || {
                let _ending = ending;
                session.finish_at(end, at);
            });
        if started.is_err() {
            // Late is better than never.
            self.finish_at(end, at);
        }
    }

    fn finish_at(&self, end: End, at_ms: i64) {
        let _ending = lock(&self.ending);
        if lock(&self.entry).end != End::Open {
            return;
        }
        // Without the entry, that the interface and the network ask for: the
        // last write takes as long as the disk does.
        let written = self.recorder.as_ref().map(|r| {
            let inside = !self.plain.load(Ordering::Relaxed);
            let full = r.finish().map(|seen| seen.full_screen(inside));
            (full, r.shared().stopped())
        });
        let bytes = files_size(&self.logs.dir, &self.id);
        let entry = {
            let mut entry = lock(&self.entry);
            if let Some((full, stopped)) = written {
                entry.full_screen = full.map(|full| full && entry.commands == 0);
                entry.stopped = stopped;
                if full.is_none() && entry.stopped.is_none() {
                    // Its writer did not get to the end.
                    entry.stopped = Some(Stopped {
                        stop: Stop::Failed,
                        why: None,
                    });
                }
            }
            entry.end = end;
            entry.ended_ms = Some(at_ms.max(entry.started_ms));
            entry.bytes = bytes;
            entry.clone()
        };
        let key = lock(&self.key).take();
        self.logs.finished(entry, key);
    }
}

/// The session `id` counts as ending ([`Logs::settle`]) while it is there.
struct Ending {
    logs: Arc<Logs>,
    id: String,
}

impl Ending {
    fn new(logs: &Arc<Logs>, id: &str) -> Self {
        lock(&logs.ending).push(id.to_owned());
        Self {
            logs: Arc::clone(logs),
            id: id.to_owned(),
        }
    }
}

impl Drop for Ending {
    fn drop(&mut self) {
        let mut ending = lock(&self.logs.ending);
        // One of them: it may be told to end twice.
        if let Some(at) = ending.iter().position(|id| *id == self.id) {
            ending.swap_remove(at);
        }
        drop(ending);
        self.logs.ended.notify_all();
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.finish(End::Closed);
    }
}

#[cfg(test)]
mod tests;
