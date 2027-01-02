//! `vaelik-sftp` against the S2 test servers
//! (`spikes/s2-ssh/servers/up.sh`). Skipped when they are not running,
//! unless `VAELIK_REQUIRE_SERVERS` is set (`make ci`).

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, Mutex, OnceLock};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};

use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::net::tcp::{OwnedReadHalf, OwnedWriteHalf};
use tokio::task::AbortHandle;
use vaelik_sftp::transfer::{FILES_AT_ONCE, PART, RESUME_OVERLAP, part_path};
use vaelik_sftp::{
    Batch, Direction, Entry, Error, JobState, Kind, Link, OnConflict, Opener, Remote, Request,
    Source, Transfers, Wait, Work, join,
};
use vaelik_ssh::client::{self, Auth, Hop, Options, Session, Target};
use vaelik_ssh::known_hosts::{KnownHosts, Unknown};

#[cfg(unix)]
use support::faults::{Faults, Hold, SetStat, faulty};
#[cfg(unix)]
use vaelik_sftp::Note;

#[cfg(unix)]
mod support {
    pub mod faults;
}

const HOST: &str = "127.0.0.1";
const OPENSSH: u16 = 22100;
const DROPBEAR: u16 = 22200;
/// Every server of the matrix: OpenSSH 8.9, 9.2 and 10.0, and Dropbear.
const ALL: [u16; 4] = [22089, 22092, OPENSSH, DROPBEAR];

/// Where the servers' keys are, if they run. Looked for once: on Windows a
/// connection to a port that nobody has takes two seconds to fail.
fn fixtures() -> Option<PathBuf> {
    static FOUND: OnceLock<Option<PathBuf>> = OnceLock::new();
    FOUND.get_or_init(find_fixtures).clone()
}

fn find_fixtures() -> Option<PathBuf> {
    let dir = std::env::var_os("S2_FIXTURES")
        .map(PathBuf::from)
        .or_else(|| {
            let home = PathBuf::from(std::env::var_os("HOME")?);
            Some(if cfg!(target_os = "macos") {
                home.join("Library/Caches/vaelik/s2-fixtures")
            } else {
                home.join(".cache/vaelik/s2-fixtures")
            })
        })?;
    let up = || std::net::TcpStream::connect((HOST, OPENSSH)).is_ok();
    (dir.join("id_ed25519").is_file() && up()).then_some(dir)
}

/// Says that this test did nothing, and why: a skipped one counts as passed,
/// and the harness hides what `eprintln` writes. The CI counts these lines
/// (`.github/scripts/count-skipped.sh`); each goes in one write, so that
/// another test's cannot split it.
fn skipped(why: &str) {
    use std::io::Write;
    let test = std::thread::current();
    let line = format!("skipped test: {}: {why}\n", test.name().unwrap_or("?"));
    let _ = std::io::stderr().write_all(line.as_bytes());
}

/// Whether the variable `name` is set: where the tests that need something
/// run, one skipped for not having it would pass untested.
fn set(name: &str) -> bool {
    std::env::var_os(name).is_some_and(|v| !v.is_empty())
}

/// `make ci` and Linux's CI start the servers.
fn required() -> bool {
    set("VAELIK_REQUIRE_SERVERS")
}

macro_rules! servers {
    () => {
        match fixtures() {
            Some(dir) => dir,
            None if required() => panic!("S2 servers not running (spikes/s2-ssh/servers/up.sh)"),
            None => {
                skipped("S2 servers not running");
                return;
            }
        }
    };
}

struct Server {
    ssh: Session,
    remote: Arc<Remote>,
    /// A folder of this test's own in the user's home, removed at the end.
    dir: String,
}

async fn connect(fx: &Path, port: u16) -> Session {
    let opts = Options {
        user: "demo".into(),
        known_hosts: Arc::new(Mutex::new(KnownHosts::new(Unknown::Learn))),
        host_certificates: false,
        legacy_host_keys: false,
        connect_timeout: None,
        keepalive: None,
        agent_forward: None,
        on_untrusted: None,
        on_banner: None,
    };
    let auth = Auth::Key {
        path: fx.join("id_ed25519"),
        passphrase: None,
    };
    client::connect(&Target::new(HOST, port), Hop::Tcp, &auth, &opts)
        .await
        .unwrap()
}

async fn server(fx: &Path, port: u16, name: &str) -> Server {
    let ssh = connect(fx, port).await;
    let remote = Remote::open(ssh.sftp().await.unwrap()).await.unwrap();
    let dir = join(
        remote.home(),
        &format!("vk-sftp-{name}-{}-{port}", std::process::id()),
    );
    remote.remove(&dir).await.unwrap();
    remote.mkdir(&dir).await.unwrap();
    Server { ssh, remote, dir }
}

impl Server {
    async fn sh(&self, script: &str) {
        let out = self
            .ssh
            .exec(&format!("cd {} && {script}", self.dir))
            .await
            .unwrap();
        assert_eq!(out.status, Some(0), "{script}");
    }

    async fn cat(&self, rel: &str) -> Vec<u8> {
        self.ssh
            .exec(&format!("cat '{}'", join(&self.dir, rel)))
            .await
            .unwrap()
            .stdout
    }

    async fn entry(&self, rel: &str) -> Option<Entry> {
        self.remote.lstat(&join(&self.dir, rel)).await.unwrap()
    }

    /// The `.part` files in a folder of the test's.
    async fn parts(&self, rel: &str) -> Vec<String> {
        let mut names: Vec<String> = (self.remote.list(&join(&self.dir, rel)).await)
            .unwrap()
            .into_iter()
            .map(|e| e.name)
            .filter(|n| n.ends_with(PART))
            .collect();
        names.sort();
        names
    }

    /// The `.part` files anywhere below a folder of the test's.
    async fn parts_below(&self, rel: &str) -> Vec<String> {
        let out = self
            .ssh
            .exec(&format!(
                "cd '{}' && find . -name '*{PART}' | sort",
                join(&self.dir, rel)
            ))
            .await
            .unwrap();
        out.text().lines().map(str::to_owned).collect()
    }

    /// How many whole files (not parts) there are below a folder of the
    /// test's.
    async fn files_below(&self, rel: &str) -> usize {
        let out = self
            .ssh
            .exec(&format!(
                "cd '{}' && find . -type f ! -name '*{PART}' | wc -l",
                join(&self.dir, rel)
            ))
            .await
            .unwrap();
        out.text().trim().parse().unwrap()
    }

    async fn done(self) {
        self.remote.remove(&self.dir).await.unwrap();
        assert!(self.remote.lstat(&self.dir).await.unwrap().is_none());
    }
}

/// A TCP proxy to a server that holds what goes through it `delay` each
/// way, as a far server's network would; [`cut`](Far::cut) drops every
/// connection through it, as a lost one does.
struct Far {
    port: u16,
    /// The tasks that carry each connection: aborted, it is gone.
    pipes: Arc<Mutex<Vec<AbortHandle>>>,
}

impl Far {
    async fn new(to: u16, delay: Duration) -> Self {
        Self::through(to, delay, None).await
    }

    /// One that also lets only `rate` bytes a second through each way. Little
    /// of what does not fit waits here: it does in whoever sends it, as
    /// behind a narrow line.
    async fn slow(to: u16, delay: Duration, rate: u32) -> Self {
        Self::through(to, delay, Some(rate)).await
    }

    async fn through(to: u16, delay: Duration, rate: Option<u32>) -> Self {
        // A narrow line keeps little of what comes to it, and the system
        // would keep megabytes here.
        let socket = move || {
            let socket = tokio::net::TcpSocket::new_v4().unwrap();
            if rate.is_some() {
                socket.set_recv_buffer_size(128 << 10).unwrap();
            }
            socket
        };
        let at = |port| std::net::SocketAddr::new(HOST.parse().unwrap(), port);
        let near = socket();
        near.bind(at(0)).unwrap();
        let listener = near.listen(16).unwrap();
        let port = listener.local_addr().unwrap().port();
        let pipes = Arc::new(Mutex::new(Vec::new()));
        let held = Arc::clone(&pipes);
        tokio::spawn(async move {
            while let Ok((near, _)) = listener.accept().await {
                let Ok(far) = socket().connect(at(to)).await else {
                    continue;
                };
                let _ = (near.set_nodelay(true), far.set_nodelay(true));
                let (near_read, near_write) = near.into_split();
                let (far_read, far_write) = far.into_split();
                let mut pipes = held.lock().unwrap();
                for (from, to) in [(near_read, far_write), (far_read, near_write)] {
                    pipes.extend(match rate {
                        Some(rate) => narrow(from, to, delay, rate),
                        None => late(from, to, delay),
                    });
                }
            }
        });
        Self { port, pipes }
    }

    fn cut(&self) {
        for pipe in self.pipes.lock().unwrap().drain(..) {
            pipe.abort();
        }
    }

    /// A connection to the server through here, with its SFTP requests
    /// counted in `sent`.
    async fn remote(&self, fx: &Path, sent: &Sent) -> (Session, Arc<Remote>) {
        let ssh = connect(fx, self.port).await;
        let stream = Counted {
            inner: ssh.sftp().await.unwrap(),
            sent: sent.clone(),
            head: Vec::new(),
            left: 0,
        };
        let remote = Remote::open(stream).await.unwrap();
        (ssh, remote)
    }
}

/// Copies `from` to `to`, each read `delay` after it came.
fn late(mut from: OwnedReadHalf, mut to: OwnedWriteHalf, delay: Duration) -> [AbortHandle; 2] {
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<(tokio::time::Instant, Vec<u8>)>();
    let write = tokio::spawn(async move {
        while let Some((at, data)) = rx.recv().await {
            tokio::time::sleep_until(at + delay).await;
            if to.write_all(&data).await.is_err() {
                break;
            }
        }
    });
    let read = tokio::spawn(async move {
        let mut buf = vec![0u8; 64 << 10];
        while let Ok(n @ 1..) = from.read(&mut buf).await {
            if tx
                .send((tokio::time::Instant::now(), buf[..n].to_vec()))
                .is_err()
            {
                break;
            }
        }
    });
    [write.abort_handle(), read.abort_handle()]
}

/// [`late`], and no more than `rate` bytes a second.
fn narrow(
    mut from: OwnedReadHalf,
    mut to: OwnedWriteHalf,
    delay: Duration,
    rate: u32,
) -> [AbortHandle; 2] {
    let (tx, mut rx) = tokio::sync::mpsc::channel::<(tokio::time::Instant, Vec<u8>)>(8);
    let write = tokio::spawn(async move {
        let mut free = tokio::time::Instant::now();
        while let Some((at, data)) = rx.recv().await {
            free = free.max(at + delay);
            tokio::time::sleep_until(free).await;
            free += Duration::from_secs_f64(data.len() as f64 / f64::from(rate));
            if to.write_all(&data).await.is_err() {
                break;
            }
        }
    });
    let read = tokio::spawn(async move {
        let mut buf = vec![0u8; 16 << 10];
        while let Ok(n @ 1..) = from.read(&mut buf).await {
            let sent = (tokio::time::Instant::now(), buf[..n].to_vec());
            if tx.send(sent).await.is_err() {
                break;
            }
        }
    });
    [write.abort_handle(), read.abort_handle()]
}

/// Says a number the documents quote, so that the run's log has it: of a test
/// that passes, what `println` writes is not shown.
fn measured(what: &str) {
    use std::io::Write;
    let _ = writeln!(std::io::stderr(), "measured: {what}");
}

/// The SFTP requests sent on a stream, by type.
#[derive(Clone, Default)]
struct Sent(Arc<Mutex<BTreeMap<u8, u64>>>);

impl Sent {
    /// What was sent since the last time.
    fn take(&self) -> BTreeMap<u8, u64> {
        std::mem::take(&mut self.0.lock().unwrap())
    }
}

/// An SFTP stream that counts the packets written to it: four bytes of
/// length, then the type.
struct Counted<S> {
    inner: S,
    sent: Sent,
    /// The start of the packet being written, until its type is known.
    head: Vec<u8>,
    /// What is left of the packet being written, after its type.
    left: usize,
}

impl<S> Counted<S> {
    fn count(&mut self, mut bytes: &[u8]) {
        while !bytes.is_empty() {
            if self.left > 0 {
                let n = self.left.min(bytes.len());
                self.left -= n;
                bytes = &bytes[n..];
                continue;
            }
            let n = (5 - self.head.len()).min(bytes.len());
            self.head.extend_from_slice(&bytes[..n]);
            bytes = &bytes[n..];
            if self.head.len() == 5 {
                let len = u32::from_be_bytes(self.head[..4].try_into().unwrap()) as usize;
                *self.sent.0.lock().unwrap().entry(self.head[4]).or_default() += 1;
                self.left = len - 1;
                self.head.clear();
            }
        }
    }
}

impl<S: AsyncRead + Unpin> AsyncRead for Counted<S> {
    fn poll_read(
        self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.get_mut().inner).poll_read(cx, buf)
    }
}

impl<S: AsyncWrite + Unpin> AsyncWrite for Counted<S> {
    fn poll_write(
        self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<std::io::Result<usize>> {
        let this = self.get_mut();
        let written = Pin::new(&mut this.inner).poll_write(cx, buf);
        if let Poll::Ready(Ok(n)) = written {
            this.count(&buf[..n]);
        }
        written
    }

    fn poll_flush(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.get_mut().inner).poll_flush(cx)
    }

    fn poll_shutdown(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.get_mut().inner).poll_shutdown(cx)
    }
}

/// The requests in `sent`, by name, and how many there were per file.
fn requests(sent: &BTreeMap<u8, u64>, files: usize) -> String {
    let name = |t: u8| match t {
        3 => "open",
        4 => "close",
        5 => "read",
        6 => "write",
        7 => "lstat",
        9 => "setstat",
        11 => "opendir",
        12 => "readdir",
        13 => "remove",
        14 => "mkdir",
        16 => "realpath",
        17 => "stat",
        18 => "rename",
        19 => "readlink",
        200 => "extended",
        _ => "other",
    };
    let total: u64 = sent.values().sum();
    let each: Vec<String> = sent
        .iter()
        .map(|(t, n)| format!("{} {n}", name(*t)))
        .collect();
    format!(
        "{total} requests, {:.2} per file ({})",
        total as f64 / files as f64,
        each.join(", ")
    )
}

/// `n` small files below `root`, in `dirs` folders with a folder each
/// inside: what they are called (`/`-separated) and hold.
fn small_files(root: &Path, dirs: usize, n: usize) -> Vec<(String, Vec<u8>)> {
    (0..n)
        .map(|i| {
            let dir = format!("d{:02}", i % dirs);
            let rel = if i % 2 == 0 {
                format!("{dir}/f{i:04}.txt")
            } else {
                format!("{dir}/inner/f{i:04}.txt")
            };
            let data = pattern(100 + (i * 37) % 3000, i as u8);
            let path = root.join(&rel);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(&path, &data).unwrap();
            (rel, data)
        })
        .collect()
}

/// Whether every one of `files` is below `root` as it should be.
fn same_files(root: &Path, files: &[(String, Vec<u8>)]) {
    for (rel, data) in files {
        assert_eq!(&std::fs::read(root.join(rel)).unwrap(), data, "{rel}");
    }
}

/// Bytes that differ along the file, so a misplaced block shows.
fn pattern(len: usize, seed: u8) -> Vec<u8> {
    (0..len)
        .map(|i| ((i / 7) as u8).wrapping_mul(31).wrapping_add(seed) ^ (i >> 13) as u8)
        .collect()
}

fn transfers() -> Transfers {
    Transfers::new(tokio::runtime::Handle::current())
}

fn link(remote: &Arc<Remote>) -> Arc<Link> {
    let link = Link::new("test");
    link.set(Some(Arc::clone(remote)));
    link
}

async fn copy(
    t: &Transfers,
    l: &Arc<Link>,
    direction: Direction,
    source: impl Into<String>,
    dest_dir: impl Into<String>,
    on_conflict: OnConflict,
) -> vaelik_sftp::JobView {
    let id = t.add(
        Arc::clone(l),
        Request::one(direction, source, dest_dir, on_conflict),
    );
    t.wait(id).await.unwrap()
}

fn view(t: &Transfers, id: u64) -> vaelik_sftp::JobView {
    t.jobs().into_iter().find(|j| j.id == id).unwrap()
}

/// Waits until job `id` has copied `files` files.
async fn until(t: &Transfers, id: u64, files: u32) {
    while view(t, id).files_done < files {
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
}

/// Waits until job `id` has copied `bytes`; fails if it stops before.
async fn until_bytes(t: &Transfers, id: u64, bytes: u64) {
    loop {
        let v = view(t, id);
        if v.done >= bytes {
            return;
        }
        assert!(
            matches!(v.state, JobState::Queued | JobState::Running),
            "it stopped at {} bytes: {:?} {:?}",
            v.done,
            v.state,
            v.error
        );
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
}

/// What `look` says once it has said the same five times running: what was on
/// its way when a job stopped has landed, however slow the machine is.
async fn at_rest<T: PartialEq + std::fmt::Debug>(mut look: impl AsyncFnMut() -> T) -> T {
    let deadline = Instant::now() + Duration::from_secs(20);
    let (mut last, mut same) = (look().await, 1);
    while same < 5 {
        assert!(Instant::now() < deadline, "still changing: {last:?}");
        tokio::time::sleep(Duration::from_millis(50)).await;
        let now = look().await;
        same = if now == last { same + 1 } else { 1 };
        last = now;
    }
    last
}

/// What `look` says, once it is `wanted` or has had ten seconds to be.
#[cfg(unix)]
async fn in_time<T: PartialEq>(wanted: &T, mut look: impl AsyncFnMut() -> T) -> T {
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        let now = look().await;
        if now == *wanted || Instant::now() > deadline {
            return now;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// The `.part` files anywhere below a local folder.
fn local_parts(root: &Path) -> Vec<PathBuf> {
    vaelik_sftp::local::walk(root)
        .unwrap()
        .into_iter()
        .map(|(rel, _)| rel)
        .filter(|rel| rel.to_string_lossy().ends_with(PART))
        .collect()
}

fn path_str(p: &Path) -> String {
    p.display().to_string()
}

/// One test at a time on the disk without permissions: it is small.
#[cfg(unix)]
static FAT: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// A folder of a test's own on a disk without Unix permissions (a FAT one),
/// here and as the server on [`OPENSSH`] sees it. Here the disk's owner is
/// who runs the tests, and it takes a chmod and does nothing; there it is
/// somebody else, and it refuses.
#[cfg(unix)]
struct Fat {
    here: PathBuf,
    there: String,
    _turn: tokio::sync::MutexGuard<'static, ()>,
}

#[cfg(unix)]
impl Drop for Fat {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.here);
    }
}

/// `None` where there is no such disk (`VAELIK_FAT_DIR`). It takes root to
/// make one: only Linux's CI does (ci.yml), and asks for it.
#[cfg(unix)]
async fn fat(name: &str) -> Option<Fat> {
    let Some(disk) = std::env::var_os("VAELIK_FAT_DIR").filter(|v| !v.is_empty()) else {
        assert!(
            !set("VAELIK_REQUIRE_FAT"),
            "no disk without permissions (VAELIK_FAT_DIR)"
        );
        skipped("no disk without permissions");
        return None;
    };
    let turn = FAT.lock().await;
    let fat = Fat {
        here: PathBuf::from(disk).join(name),
        there: format!("/srv/fat/{name}"),
        _turn: turn,
    };
    let _ = std::fs::remove_dir_all(&fat.here);
    std::fs::create_dir(&fat.here).unwrap();
    Some(fat)
}

#[cfg(unix)]
fn set_mode(p: &Path, mode: u32) {
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(p, std::fs::Permissions::from_mode(mode)).unwrap();
}

#[cfg(unix)]
fn mode_of(p: &Path) -> u32 {
    use std::os::unix::fs::PermissionsExt;
    std::fs::metadata(p).unwrap().permissions().mode() & 0o777
}

#[cfg(unix)]
#[tokio::test]
async fn copies_private_and_readonly_directories_and_retries_final_metadata() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "directory-modes").await;
        let local = tempfile::tempdir().unwrap();
        let tree = local.path().join("tree");
        std::fs::create_dir_all(tree.join("private")).unwrap();
        std::fs::write(
            tree.join("private/data"),
            b"copied inside a readonly folder",
        )
        .unwrap();
        set_mode(&tree, 0o550);
        set_mode(&tree.join("private"), 0o500);
        // Some systems' homes hand their group down (Dropbear's here, an
        // Alpine): what is made there keeps saying it.
        let home = s.remote.stat(&s.dir).await.unwrap().unwrap();
        let group = home.mode.unwrap() & 0o2000;
        let through = faulty(
            &s.ssh,
            Faults {
                fail_mode_once: Some((join(&s.dir, "tree"), 0o550 | group)),
                ..Faults::default()
            },
        )
        .await;
        let (t, l) = (transfers(), link(&through.remote));
        let id = t.add(
            Arc::clone(&l),
            Request::one(
                Direction::Upload,
                path_str(&tree),
                s.dir.clone(),
                OnConflict::Replace,
            ),
        );
        let failed = t.wait(id).await.unwrap();
        assert_eq!(
            (failed.state, failed.files_done),
            (JobState::Failed, 1),
            "{port}: {:?}",
            failed.error
        );
        let mode = async |rel| s.entry(rel).await.unwrap().mode;
        assert_eq!(mode("tree").await, Some(0o700 | group));
        assert_eq!(mode("tree/private").await, Some(0o500 | group));
        t.resume(id);
        let done = t.wait(id).await.unwrap();
        assert_eq!(
            (done.state, done.files_done),
            (JobState::Done, 1),
            "{port}: {:?}",
            done.error
        );
        assert_eq!(mode("tree").await, Some(0o550 | group));
        let back = tempfile::tempdir().unwrap();
        let down = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "tree"),
            path_str(back.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(down.state, JobState::Done, "{port}: {:?}", down.error);
        assert_eq!(mode_of(&back.path().join("tree/private")), 0o500);
        assert_eq!(
            std::fs::read(back.path().join("tree/private/data")).unwrap(),
            b"copied inside a readonly folder"
        );
        // A merge into pre-existing directories must not rewrite their modes.
        set_mode(&back.path().join("tree"), 0o700);
        set_mode(&back.path().join("tree/private"), 0o700);
        let merged = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "tree"),
            path_str(back.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(merged.state, JobState::Done, "{port}: {:?}", merged.error);
        assert_eq!(mode_of(&back.path().join("tree")), 0o700);
        assert_eq!(mode_of(&back.path().join("tree/private")), 0o700);
        // Merging through a directory link contained in the selected root
        // remains valid; only the newly created child receives metadata.
        let linked = tempfile::tempdir().unwrap();
        std::fs::create_dir(linked.path().join("real")).unwrap();
        set_mode(&linked.path().join("real"), 0o700);
        std::os::unix::fs::symlink("real", linked.path().join("tree")).unwrap();
        let merged = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "tree"),
            path_str(linked.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(merged.state, JobState::Done, "{port}: {:?}", merged.error);
        assert_eq!(mode_of(&linked.path().join("real")), 0o700);
        assert_eq!(mode_of(&linked.path().join("real/private")), 0o500);
        assert_eq!(
            std::fs::read(linked.path().join("real/private/data")).unwrap(),
            b"copied inside a readonly folder"
        );
        set_mode(&linked.path().join("real/private"), 0o700);
        set_mode(&tree, 0o700);
        set_mode(&tree.join("private"), 0o700);
        s.sh("chmod -R u+rwX tree").await;
        s.done().await;
    }
}

#[cfg(unix)]
#[tokio::test]
async fn directory_creation_keeps_ownership_when_paused_or_cancelled_in_flight() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "directory-create-gate").await;
    for cancel in [false, true] {
        let local = tempfile::tempdir().unwrap();
        let name = if cancel { "cancel" } else { "pause" };
        let tree = local.path().join(name);
        std::fs::create_dir(&tree).unwrap();
        std::fs::write(tree.join("data"), b"copied after resume").unwrap();
        set_mode(&tree, 0o550);
        let (hold, entered_rx, release_tx) = Hold::mkdir(join(&s.dir, name));
        let through = faulty(
            &s.ssh,
            Faults {
                hold: Some(hold),
                ..Faults::default()
            },
        )
        .await;
        let (t, l) = (transfers(), link(&through.remote));
        let id = t.add(
            l,
            Request::one(
                Direction::Upload,
                path_str(&tree),
                s.dir.clone(),
                OnConflict::Replace,
            ),
        );
        tokio::time::timeout(Duration::from_secs(10), entered_rx)
            .await
            .unwrap()
            .unwrap();
        if cancel {
            t.cancel(id);
        } else {
            t.pause(id);
        }
        release_tx.send(()).unwrap();
        tokio::time::timeout(Duration::from_secs(10), async {
            while s.entry(name).await.is_none() {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .unwrap();
        let mode = async || s.entry(name).await.unwrap().mode;
        assert!(s.entry(&format!("{name}/data")).await.is_none());
        if cancel {
            // Nothing will go on with it: it is not left private.
            assert_eq!(in_time(&Some(0o550), mode).await, Some(0o550));
            assert!(s.entry(&format!("{name}/data")).await.is_none());
        } else {
            assert_eq!(mode().await, Some(0o700));
            t.resume(id);
            let done = t.wait(id).await.unwrap();
            assert_eq!(done.state, JobState::Done, "{:?}", done.error);
            assert_eq!(s.entry(name).await.unwrap().mode, Some(0o550));
            assert_eq!(s.cat(&format!("{name}/data")).await, b"copied after resume");
        }
        set_mode(&tree, 0o700);
    }
    s.sh("chmod -R u+rwX pause cancel").await;
    s.done().await;
}

#[tokio::test]
async fn lists_and_changes_files() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "ops").await;
    s.sh(
        "mkdir -p sub && printf hola > a.txt && chmod 754 a.txt && printf x > sub/s.txt \
         && chmod 644 sub/s.txt && ln -s sub dirlink && ln -s a.txt filelink",
    )
    .await;

    let mut list = s.remote.list(&s.dir).await.unwrap();
    list.sort_by(|a, b| a.name.cmp(&b.name));
    let names: Vec<_> = list.iter().map(|e| (e.name.as_str(), e.kind)).collect();
    assert_eq!(
        names,
        [
            ("a.txt", Kind::File),
            ("dirlink", Kind::Link),
            ("filelink", Kind::Link),
            ("sub", Kind::Dir)
        ]
    );
    let a = &list[0];
    assert_eq!((a.size, a.mode), (4, Some(0o754)));
    assert_eq!(a.owner.as_deref(), Some("demo"));
    assert!(a.modified.is_some());
    let dirlink = &list[1];
    assert!(dirlink.link_dir && dirlink.is_dir());
    assert_eq!(dirlink.link_target.as_deref(), Some("sub"));
    let filelink = &list[2];
    assert!(!filelink.link_dir);
    assert_eq!(filelink.size, 4, "a link to a file has the file's size");

    // Many links, more than are asked about at once: all of them answered.
    s.sh("mkdir many && for i in $(seq 1 100); do ln -s ../a.txt many/l$i; done")
        .await;
    let many = s.remote.list(&join(&s.dir, "many")).await.unwrap();
    assert_eq!(many.len(), 100);
    assert!(
        many.iter()
            .all(|e| e.link_target.as_deref() == Some("../a.txt") && e.size == 4)
    );
    s.sh("rm -r many").await;

    // Folders, renames and what already exists.
    let p = |rel: &str| join(&s.dir, rel);
    assert_eq!(
        s.remote.mkdir(&p("sub")).await,
        Err(vaelik_sftp::Error::Exists(p("sub")))
    );
    s.remote.mkdir(&p("new")).await.unwrap();
    s.remote
        .rename(&p("a.txt"), &p("b.txt"), false)
        .await
        .unwrap();
    assert!(s.entry("a.txt").await.is_none());
    assert_eq!(
        s.remote.rename(&p("b.txt"), &p("sub"), false).await,
        Err(vaelik_sftp::Error::Exists(p("sub")))
    );
    s.sh("printf old > c.txt").await;
    s.remote
        .rename(&p("b.txt"), &p("c.txt"), true)
        .await
        .unwrap();
    assert_eq!(s.cat("c.txt").await, b"hola");

    // chmod -R with X: the folder and files that ran keep execute.
    s.sh("chmod 755 c.txt").await;
    s.remote
        .rename(&p("c.txt"), &p("sub/run.sh"), false)
        .await
        .unwrap();
    assert_eq!(s.remote.chmod(&p("sub"), 0o750, true).await.unwrap(), 3);
    assert_eq!(s.entry("sub").await.unwrap().mode, Some(0o750));
    assert_eq!(s.entry("sub/run.sh").await.unwrap().mode, Some(0o750));
    assert_eq!(s.entry("sub/s.txt").await.unwrap().mode, Some(0o640));

    // Removing a link leaves what it points to.
    s.remote.remove(&p("dirlink")).await.unwrap();
    assert!(s.entry("sub/s.txt").await.is_some());
    s.remote.remove(&p("sub")).await.unwrap();
    assert!(s.entry("sub").await.is_none());
    assert_eq!(
        s.remote.list(&p("nothing")).await.err(),
        Some(vaelik_sftp::Error::NotFound(p("nothing")))
    );
    s.done().await;
}

#[tokio::test]
async fn chmod_selected_links_preserves_each_objects_special_bits() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "chmod-special").await;
        s.sh("mkdir -p root/child && printf run > root/child/run && printf data > root/plain && printf outside > outside && chmod 640 outside && chmod 1777 root && chmod 2775 root/child && chmod 4755 root/child/run && chmod 4640 root/plain && ln -s ../outside root/skip && ln -s root selected").await;
        let selected = join(&s.dir, "selected");
        assert_eq!(s.entry("root/child").await.unwrap().mode, Some(0o2775));
        assert_eq!(s.entry("root/child/run").await.unwrap().mode, Some(0o4755));
        assert_eq!(
            s.remote
                .chmod_with_options(&selected, 0o750, true, true)
                .await
                .unwrap(),
            4
        );
        for (path, mode) in [
            ("root", 0o1750),
            ("root/child", 0o2750),
            ("root/child/run", 0o4750),
            ("root/plain", 0o4640),
            ("outside", 0o640),
        ] {
            assert_eq!(
                s.entry(path).await.unwrap().mode,
                Some(mode),
                "{port}: {path}"
            );
        }
        assert_eq!(s.remote.chmod(&selected, 0o000, true).await.unwrap(), 4);
        assert_eq!(s.entry("root").await.unwrap().mode, Some(0));
        // Requested owner access allows changing an initially inaccessible tree.
        assert_eq!(s.remote.chmod(&selected, 0o700, true).await.unwrap(), 4);
        assert_eq!(s.entry("root").await.unwrap().mode, Some(0o700));
        assert_eq!(s.entry("root/child").await.unwrap().mode, Some(0o2700));
        assert_eq!(s.entry("root/plain").await.unwrap().mode, Some(0o4600));
        assert_eq!(s.entry("outside").await.unwrap().mode, Some(0o640));
        s.done().await;
    }
}

/// Walking a folder, what a download does first, on every server of the
/// matrix; and far away, with several listings at once.
#[tokio::test]
async fn walks_a_folder_several_listings_at_once() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "walk").await;
        s.sh(
            "mkdir -p t/a/b/c t/d && printf x > t/a/b/c/f && printf yy > t/a/one \
             && printf z > t/d/z && ln -s a t/dirlink && ln -s a/one t/filelink",
        )
        .await;
        let walked = s.remote.walk(&join(&s.dir, "t")).await.unwrap();
        let dirlink = Error::FolderLink(join(&s.dir, "t/dirlink"));
        assert_eq!(walked.left_out, [dirlink], "port {port}");
        let walked = walked.found;
        let rels: Vec<&str> = walked.iter().map(|(rel, _)| rel.as_str()).collect();
        // Folders before what they hold, in the order of one listing after
        // another; the link to a folder is not followed.
        assert_eq!(
            rels,
            [
                "a", "d", "filelink", "d/z", "a/b", "a/one", "a/b/c", "a/b/c/f"
            ],
            "port {port}"
        );
        let filelink = &walked[2].1;
        assert_eq!(
            (filelink.kind, filelink.link_dir, filelink.size),
            (Kind::Link, false, 2),
            "port {port}"
        );
        s.done().await;
    }

    // Far away, the listings overlap.
    let s = server(&fx, OPENSSH, "walk-far").await;
    s.sh("for i in $(seq 10 25); do mkdir -p w/d$i/in && printf x > w/d$i/in/f; done")
        .await;
    let rtt = Duration::from_millis(50);
    let far = Far::new(OPENSSH, rtt / 2).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    let w = join(&s.dir, "w");
    sent.take();
    let started = Instant::now();
    let walked = remote.walk(&w).await.unwrap().found;
    let took = started.elapsed();
    assert_eq!(walked.len(), 16 * 3);
    let folders = 1 + 16 * 2;
    assert_eq!(sent.take().get(&11), Some(&folders), "an opendir each");
    // One after another, each folder costs 4 round trips.
    let one_by_one = rtt * 4 * folders as u32;
    assert!(took < one_by_one / 2, "{took:?}, one by one {one_by_one:?}");

    // One that cannot be read is left out, not listed as if it were empty;
    // the rest is there. The folder asked for has to be readable.
    s.sh("mkdir w/d17/locked && chmod 000 w/d17/locked").await;
    let walked = remote.walk(&w).await.unwrap();
    assert_eq!(walked.found.len(), 16 * 3);
    let locked = join(&w, "d17/locked");
    assert_eq!(walked.left_out, [Error::Denied(locked.clone())]);
    assert_eq!(
        remote.walk(&locked).await.map(|walked| walked.found.len()),
        Err(Error::Denied(locked))
    );
    assert_eq!(remote.list(&join(&w, "d17")).await.unwrap().len(), 2);
    s.sh("chmod 755 w/d17/locked").await;
    s.done().await;
}

/// A folder up and back down, on every server of the matrix.
#[tokio::test]
async fn copies_a_folder_both_ways_everywhere() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "both").await;
        let local = tempfile::tempdir().unwrap();
        let site = local.path().join("site");
        std::fs::create_dir_all(site.join("assets/img")).unwrap();
        let big = pattern(3 << 20, 7);
        std::fs::write(site.join("big.bin"), &big).unwrap();
        std::fs::write(site.join("empty"), b"").unwrap();
        std::fs::write(site.join("assets/img/logo.svg"), b"<svg/>").unwrap();
        std::fs::write(site.join("deploy.sh"), b"#!/bin/sh\n").unwrap();
        #[cfg(unix)]
        {
            set_mode(&site.join("deploy.sh"), 0o755);
            set_mode(&site.join("big.bin"), 0o640);
        }

        let t = transfers();
        let l = link(&s.remote);
        let up = copy(
            &t,
            &l,
            Direction::Upload,
            path_str(&site),
            &s.dir,
            OnConflict::Replace,
        )
        .await;
        assert_eq!(up.state, JobState::Done, "port {port}: {:?}", up.error);
        assert!(up.is_dir);
        assert_eq!((up.files, up.files_done, up.skipped), (4, 4, 0));
        assert_eq!(up.total, (3 << 20) + 6 + 10);
        assert_eq!(up.done, up.total);
        assert_eq!(s.entry("site/big.bin").await.unwrap().size, 3 << 20);
        assert_eq!(s.entry("site/empty").await.unwrap().size, 0);
        assert!(s.entry("site/assets/img").await.unwrap().is_dir());
        assert!(s.parts("site").await.is_empty());
        let mtime = |p: &Path| {
            std::fs::metadata(p)
                .unwrap()
                .modified()
                .unwrap()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_secs() as i64
        };
        assert_eq!(
            s.entry("site/big.bin").await.unwrap().modified,
            Some(mtime(&site.join("big.bin"))),
            "the date goes with the file"
        );
        #[cfg(unix)]
        {
            assert_eq!(s.entry("site/deploy.sh").await.unwrap().mode, Some(0o755));
            assert_eq!(s.entry("site/big.bin").await.unwrap().mode, Some(0o640));
        }

        // Private on the server, private here.
        s.sh("chmod 600 site/empty").await;

        let back = tempfile::tempdir().unwrap();
        let down = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "site"),
            path_str(back.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(down.state, JobState::Done, "port {port}: {:?}", down.error);
        let got = back.path().join("site");
        assert_eq!(std::fs::read(got.join("big.bin")).unwrap(), big);
        assert_eq!(mtime(&got.join("big.bin")), mtime(&site.join("big.bin")));
        assert_eq!(
            std::fs::read(got.join("assets/img/logo.svg")).unwrap(),
            b"<svg/>"
        );
        assert_eq!(std::fs::read(got.join("empty")).unwrap(), b"");
        #[cfg(unix)]
        {
            assert_eq!(
                mode_of(&got.join("deploy.sh")) & 0o100,
                0o100,
                "stays runnable"
            );
            assert_eq!(mode_of(&got.join("big.bin")) & 0o007, 0, "0640 there");
            assert_eq!(mode_of(&got.join("empty")), 0o600, "0600 there");
        }
        s.done().await;
    }
}

#[tokio::test]
async fn conflicts_skip_replace_newer_or_keep_both() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "conflicts").await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("x.txt");
    std::fs::write(&file, b"mine").unwrap();
    s.sh("printf theirs > x.txt && chmod 751 x.txt").await;
    let (t, l) = (transfers(), link(&s.remote));
    let up = |on| copy(&t, &l, Direction::Upload, path_str(&file), &s.dir, on);

    let skip = up(OnConflict::Skip).await;
    assert_eq!(
        (skip.state, skip.skipped, skip.files_done),
        (JobState::Done, 1, 0)
    );
    assert_eq!(s.cat("x.txt").await, b"theirs");

    // Ours is older: "only if newer" leaves theirs.
    std::fs::File::options()
        .write(true)
        .open(&file)
        .unwrap()
        .set_modified(std::time::UNIX_EPOCH + Duration::from_secs(1_000_000))
        .unwrap();
    let newer = up(OnConflict::Newer).await;
    assert_eq!(newer.skipped, 1);
    assert_eq!(s.cat("x.txt").await, b"theirs");

    let both = up(OnConflict::KeepBoth).await;
    assert_eq!(both.state, JobState::Done);
    assert_eq!(s.cat("x (1).txt").await, b"mine");
    assert_eq!(s.cat("x.txt").await, b"theirs");

    // Replacing keeps the permissions the server's file had.
    let replace = up(OnConflict::Replace).await;
    assert_eq!((replace.files_done, replace.skipped), (1, 0));
    assert_eq!(s.cat("x.txt").await, b"mine");
    assert_eq!(s.entry("x.txt").await.unwrap().mode, Some(0o751));

    // A folder that exists: skipped whole, or merged.
    let dir = local.path().join("d");
    std::fs::create_dir(&dir).unwrap();
    std::fs::write(dir.join("new.txt"), b"n").unwrap();
    s.sh("mkdir d && printf keep > d/old.txt").await;
    let skip_dir = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&dir),
        &s.dir,
        OnConflict::Skip,
    )
    .await;
    assert_eq!(skip_dir.skipped, 1);
    assert!(s.entry("d/new.txt").await.is_none());
    let merge = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&dir),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!(merge.files_done, 1);
    assert_eq!(s.cat("d/new.txt").await, b"n");
    assert_eq!(s.cat("d/old.txt").await, b"keep");
    s.done().await;
}

/// Replacing through a link writes the file it leads to: the link stays.
/// Replacing someone else's file writes over it where it is: it stays
/// theirs (`/srv/shared/notes.txt`, `otp`'s, that `demo` may write).
#[tokio::test]
async fn an_upload_leaves_links_and_owners_as_they_were() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "owners").await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("notes.txt");
    std::fs::write(&file, b"ours now").unwrap();
    s.sh("mkdir real && printf old > real/notes.txt && ln -s real/notes.txt notes.txt")
        .await;
    let (t, l) = (transfers(), link(&s.remote));
    let up = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&file),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!((up.state, up.files_done), (JobState::Done, 1), "{up:?}");
    assert_eq!(s.entry("notes.txt").await.unwrap().kind, Kind::Link);
    assert_eq!(s.cat("real/notes.txt").await, b"ours now");

    let shared = "/srv/shared/notes.txt";
    let theirs = s.remote.owner_ids(shared).await.unwrap().unwrap();
    let up = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&file),
        "/srv/shared",
        OnConflict::Replace,
    )
    .await;
    assert_eq!((up.state, up.files_done), (JobState::Done, 1), "{up:?}");
    let out = s.ssh.exec(&format!("cat {shared}")).await.unwrap();
    assert_eq!(out.stdout, b"ours now");
    assert_eq!(s.remote.owner_ids(shared).await.unwrap(), Some(theirs));
    let left: Vec<String> = s
        .remote
        .list("/srv/shared")
        .await
        .unwrap()
        .into_iter()
        .map(|e| e.name)
        .collect();
    assert_eq!(left, ["notes.txt"], "no part left behind");
    s.done().await;
}

/// What the app asks a server (os-release, tmux) keeps to a short answer,
/// whatever the server sends.
#[tokio::test]
async fn a_short_command_keeps_its_answer_short() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "short").await;
    let out = s.ssh.exec_short("head -c 1000000 /dev/zero").await.unwrap();
    assert_eq!(out.stdout.len(), vaelik_ssh::client::EXEC_OUTPUT);
    let out = s.ssh.exec_short("echo hola").await.unwrap();
    assert_eq!((out.text().as_str(), out.status), ("hola", Some(0)));
    s.done().await;
}

/// An upload finds the `.part` a previous one of the same file left and
/// goes on from it, rewriting the last [`RESUME_OVERLAP`] bytes. The test
/// leaves a marker in the part's first bytes: had it started over, the
/// marker would be gone. Someone else's `name.part` is neither used nor
/// deleted.
#[tokio::test]
async fn uploads_and_downloads_resume_from_the_part() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "resume").await;
    let local = tempfile::tempdir().unwrap();
    let len = (RESUME_OVERLAP + (8 << 20)) as usize;
    let data = pattern(len, 3);
    let file = local.path().join("big.bin");
    std::fs::write(&file, &data).unwrap();
    // A part of the right length but with zeros where the overlap does not
    // reach: only a resumed upload keeps them.
    let mut part = data[..len - (1 << 20)].to_vec();
    part[..1024].fill(0);
    let staged = local.path().join("stage");
    std::fs::create_dir(&staged).unwrap();
    let modified = vaelik_sftp::local::stat(&file).unwrap().unwrap().modified;
    let ours = part_path("big.bin", &path_str(&file), len as u64, modified);
    // A browser's download of a file with the same name.
    let theirs = format!("big.bin{PART}");
    std::fs::write(staged.join(&ours), &part).unwrap();
    std::fs::write(staged.join(&theirs), b"someone else's").unwrap();
    let (t, l) = (transfers(), link(&s.remote));
    for name in [&ours, &theirs] {
        let stage = copy(
            &t,
            &l,
            Direction::Upload,
            path_str(&staged.join(name)),
            &s.dir,
            OnConflict::Replace,
        )
        .await;
        assert_eq!(stage.state, JobState::Done);
    }

    let up = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&file),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!(up.state, JobState::Done, "{:?}", up.error);
    let got = s.cat("big.bin").await;
    assert_eq!(got.len(), len);
    assert_eq!(&got[..1024], &[0u8; 1024], "went on from the part");
    assert_eq!(&got[1024..], &data[1024..]);
    assert_eq!(s.parts("").await, std::slice::from_ref(&theirs));
    assert_eq!(s.cat(&theirs).await, b"someone else's");

    // Downloads go on from the local part's length exactly; a part of
    // another version of the file is left as it was.
    let back = tempfile::tempdir().unwrap();
    let remote = join(&s.dir, "big.bin");
    let modified = s.remote.stat(&remote).await.unwrap().unwrap().modified;
    let ours = part_path("big.bin", &remote, len as u64, modified);
    let old = part_path("big.bin", &remote, len as u64 - 1, modified);
    std::fs::write(back.path().join(&ours), vec![1u8; 4096]).unwrap();
    std::fs::write(back.path().join(&old), vec![2u8; 8192]).unwrap();
    std::fs::write(back.path().join(&theirs), b"someone else's").unwrap();
    let down = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "big.bin"),
        path_str(back.path()),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(down.state, JobState::Done, "{:?}", down.error);
    let mine = std::fs::read(back.path().join("big.bin")).unwrap();
    assert_eq!(&mine[..4096], &[1u8; 4096]);
    assert_eq!(&mine[4096..], &got[4096..]);
    assert!(!back.path().join(&ours).exists());
    assert_eq!(std::fs::read(back.path().join(&old)).unwrap(), [2u8; 8192]);
    assert_eq!(
        std::fs::read(back.path().join(&theirs)).unwrap(),
        b"someone else's"
    );
    s.done().await;
}

#[tokio::test]
async fn downloads_refuse_prepared_local_parts_without_touching_their_targets() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "local-part-boundary").await;
    s.sh("printf remote-bytes > file").await;
    let source = join(&s.dir, "file");
    let meta = s.remote.stat(&source).await.unwrap().unwrap();
    let part = part_path("file", &source, meta.size, meta.modified);
    let (t, l) = (transfers(), link(&s.remote));
    let outside = tempfile::tempdir().unwrap();
    let sentinel = outside.path().join("keep");
    std::fs::write(&sentinel, b"outside sentinel must remain whole").unwrap();
    let before = std::fs::metadata(&sentinel).unwrap();
    // Hardlinks work on Windows as well and are not stopped by nofollow.
    let dest = tempfile::tempdir().unwrap();
    std::fs::hard_link(&sentinel, dest.path().join(&part)).unwrap();
    let down = copy(
        &t,
        &l,
        Direction::Download,
        &source,
        path_str(dest.path()),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(down.state, JobState::Failed, "{:?}", down.error);
    assert!(!dest.path().join("file").exists());
    #[cfg(unix)]
    {
        let dest = tempfile::tempdir().unwrap();
        std::os::unix::fs::symlink(&sentinel, dest.path().join(&part)).unwrap();
        let down = copy(
            &t,
            &l,
            Direction::Download,
            &source,
            path_str(dest.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(down.state, JobState::Failed, "{:?}", down.error);
        assert!(!dest.path().join("file").exists());
    }
    let after = std::fs::metadata(&sentinel).unwrap();
    assert_eq!(
        std::fs::read(&sentinel).unwrap(),
        b"outside sentinel must remain whole"
    );
    assert_eq!(before.permissions(), after.permissions());
    assert_eq!(before.modified().unwrap(), after.modified().unwrap());
    #[cfg(unix)]
    {
        let dest = tempfile::tempdir().unwrap();
        std::os::unix::fs::symlink(&sentinel, dest.path().join("file")).unwrap();
        let conflicts = vaelik_sftp::conflicts(
            &s.remote,
            Direction::Download,
            std::slice::from_ref(&source),
            &path_str(dest.path()),
            &Work::default(),
        )
        .await
        .unwrap();
        assert_eq!(conflicts.len(), 1);
        assert_eq!(conflicts[0].theirs.kind, Kind::Link);
        let skip = copy(
            &t,
            &l,
            Direction::Download,
            &source,
            path_str(dest.path()),
            OnConflict::Skip,
        )
        .await;
        assert_eq!(skip.state, JobState::Done, "{:?}", skip.error);
        assert_eq!(skip.skipped, 1);
        let both = copy(
            &t,
            &l,
            Direction::Download,
            &source,
            path_str(dest.path()),
            OnConflict::KeepBoth,
        )
        .await;
        assert_eq!(both.state, JobState::Done, "{:?}", both.error);
        assert_eq!(
            std::fs::read(dest.path().join("file (1)")).unwrap(),
            b"remote-bytes"
        );
        let replace = copy(
            &t,
            &l,
            Direction::Download,
            &source,
            path_str(dest.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(replace.state, JobState::Done, "{:?}", replace.error);
        assert_eq!(
            std::fs::read(dest.path().join("file")).unwrap(),
            b"remote-bytes"
        );
        assert_eq!(
            std::fs::read(&sentinel).unwrap(),
            b"outside sentinel must remain whole"
        );
        let inside = dest.path().join("inside");
        std::fs::write(&inside, b"older contained target").unwrap();
        std::fs::File::options()
            .write(true)
            .open(&inside)
            .unwrap()
            .set_modified(std::time::UNIX_EPOCH + Duration::from_secs(1))
            .unwrap();
        std::fs::remove_file(dest.path().join("file")).unwrap();
        std::os::unix::fs::symlink("inside", dest.path().join("file")).unwrap();
        let newer = copy(
            &t,
            &l,
            Direction::Download,
            &source,
            path_str(dest.path()),
            OnConflict::Newer,
        )
        .await;
        assert_eq!(newer.state, JobState::Done, "{:?}", newer.error);
        assert_eq!(newer.files_done, 1);
        assert_eq!(
            std::fs::read(dest.path().join("file")).unwrap(),
            b"remote-bytes"
        );
        assert_eq!(std::fs::read(&inside).unwrap(), b"older contained target");
    }
    s.done().await;
}

/// SF-5: a link never takes a copy out of the folder chosen, neither to read
/// nor to write. In a folder, what it leads to is left out and named; as the
/// very destination, nothing can be copied and the job fails.
#[cfg(unix)]
#[tokio::test]
async fn transfers_reject_escaping_links_but_accept_an_explicit_selection() {
    use std::os::unix::fs::symlink;
    let fx = servers!();
    let s = server(&fx, OPENSSH, "local-link-boundary").await;
    s.sh("mkdir -p tree tree/sub/deep; printf remote > tree/child; \
          printf remote > tree/sub/child; printf remote > tree/sub/deep/child")
        .await;
    let (t, l) = (transfers(), link(&s.remote));
    let local = tempfile::tempdir().unwrap();
    let outside = tempfile::tempdir().unwrap();
    let sentinel = outside.path().join("child");
    std::fs::write(&sentinel, b"outside").unwrap();
    let before = std::fs::metadata(&sentinel).unwrap();
    let untouched = || {
        assert_eq!(std::fs::read(&sentinel).unwrap(), b"outside");
        let after = std::fs::metadata(&sentinel).unwrap();
        assert_eq!(before.permissions(), after.permissions());
        assert_eq!(before.modified().unwrap(), after.modified().unwrap());
        let there = std::fs::read_dir(outside.path()).unwrap().count();
        assert_eq!(there, 1, "nothing written outside");
    };
    // The folder it would become is a link out of here: nothing to copy to.
    symlink(outside.path(), local.path().join("tree")).unwrap();
    let down = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(local.path()),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(down.state, JobState::Failed, "{:?}", down.error);
    assert_eq!(
        down.error,
        Some(Error::Outside(path_str(&local.path().join("tree"))))
    );
    untouched();

    // One of the folders in it is: that one is left out, with all it holds.
    let merged = tempfile::tempdir().unwrap();
    std::fs::create_dir(merged.path().join("tree")).unwrap();
    symlink(outside.path(), merged.path().join("tree/sub")).unwrap();
    let down = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(merged.path()),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(down.state, JobState::Done, "{:?}", down.error);
    assert_eq!((down.files, down.files_done, down.uncopied), (3, 1, 1));
    assert_eq!(
        down.uncopied_why,
        [Error::Outside(path_str(&merged.path().join("tree/sub")))]
    );
    assert_eq!(down.done, down.total);
    assert_eq!(
        std::fs::read(merged.path().join("tree/child")).unwrap(),
        b"remote"
    );
    untouched();

    let selection = local.path().join("selection");
    std::fs::create_dir(&selection).unwrap();
    std::fs::write(selection.join("mine"), b"mine").unwrap();
    symlink(&sentinel, selection.join("leak")).unwrap();
    symlink(outside.path(), selection.join("leakdir")).unwrap();
    symlink("../../../../../../../../etc/hosts", selection.join("up")).unwrap();
    let up = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&selection),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!(up.state, JobState::Done, "{:?}", up.error);
    assert_eq!((up.files, up.files_done, up.uncopied), (1, 1, 3));
    assert_eq!(
        up.uncopied_why,
        ["leak", "leakdir", "up"].map(|n| Error::Outside(path_str(&selection.join(n))))
    );
    let names: Vec<String> = (s.remote.list(&join(&s.dir, "selection")).await)
        .unwrap()
        .into_iter()
        .map(|e| e.name)
        .collect();
    assert_eq!(names, ["mine"], "nothing of what the links lead to");
    untouched();
    // Explicitly choosing the link grants that one target; ordinary file
    // selection, whole-file resume and source hashing keep their behavior.
    let up = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&selection.join("leak")),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!(up.state, JobState::Done, "{:?}", up.error);
    assert_eq!(up.uncopied, 0);
    assert_eq!(s.cat("leak").await, b"outside");
    s.done().await;
}

/// The reasons of `view` by path relative to `root`, in order.
#[cfg(unix)]
fn left_out(view: &vaelik_sftp::JobView, root: &str) -> Vec<String> {
    let mut out: Vec<String> = (view.uncopied_why.iter())
        .map(|e| {
            let (why, path) = match e {
                Error::Broken(p) => ("broken", p),
                Error::Outside(p) => ("outside", p),
                Error::FolderLink(p) => ("folder", p),
                Error::Special(p) => ("special", p),
                Error::BadName(p) => ("name", p),
                Error::Denied(p) => ("denied", p),
                e => panic!("{e:?}"),
            };
            let rel = path.strip_prefix(root).unwrap_or_else(|| panic!("{path}"));
            // Long enough to tell them.
            format!("{why} {:.8}", rel.trim_start_matches('/'))
        })
        .collect();
    out.sort();
    out
}

/// One thing of a folder that cannot be copied does not stop the rest, up
/// or down, and resuming does not trip on it again.
#[cfg(unix)]
#[tokio::test]
async fn a_folder_leaves_out_what_cannot_be_copied_and_names_it() {
    use std::os::unix::fs::symlink;
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "left-out").await;
        let local = tempfile::tempdir().unwrap();
        let tree = local.path().join("tree");
        let long = "n".repeat(250);
        std::fs::create_dir_all(tree.join("sub")).unwrap();
        std::fs::create_dir(tree.join("shut")).unwrap();
        std::fs::write(tree.join("shut/in"), b"unreachable").unwrap();
        std::fs::write(tree.join("sub/ok"), b"ok").unwrap();
        std::fs::write(tree.join("last"), b"last").unwrap();
        std::fs::write(tree.join("denied"), b"unreadable").unwrap();
        // It fits, but not with what a part usually adds to it.
        std::fs::write(tree.join(&long), b"long").unwrap();
        symlink("missing", tree.join("broken")).unwrap();
        symlink("sub/ok", tree.join("inside")).unwrap();
        symlink("sub", tree.join("tosub")).unwrap();
        let fifo = std::process::Command::new("mkfifo")
            .arg(tree.join("pipe"))
            .status();
        assert!(fifo.unwrap().success());
        symlink("pipe", tree.join("topipe")).unwrap();
        set_mode(&tree.join("shut"), 0o000);
        set_mode(&tree.join("denied"), 0o000);
        let (t, l) = (transfers(), link(&s.remote));
        let limit = Duration::from_secs(30);
        let up = copy(
            &t,
            &l,
            Direction::Upload,
            path_str(&tree),
            &s.dir,
            OnConflict::Replace,
        );
        let up = tokio::time::timeout(limit, up).await.expect("no hang");
        set_mode(&tree.join("shut"), 0o700);
        set_mode(&tree.join("denied"), 0o600);
        assert_eq!(up.state, JobState::Done, "port {port}: {:?}", up.error);
        assert_eq!(
            left_out(&up, &path_str(&tree)),
            [
                "broken broken",
                "denied denied",
                "denied shut",
                "folder tosub",
                "special pipe",
                "special topipe"
            ],
            "port {port}"
        );
        assert_eq!((up.uncopied, up.files_done, up.skipped), (6, 4, 0));
        // The bytes of the four, not of what was left out.
        assert_eq!((up.done, up.total), (12, 12), "port {port}");
        for (rel, data) in [
            ("sub/ok", "ok"),
            ("last", "last"),
            ("inside", "ok"),
            (&long, "long"),
        ] {
            assert_eq!(s.cat(&format!("tree/{rel}")).await, data.as_bytes());
        }
        assert_eq!(s.files_below("tree").await, 4, "port {port}");
        assert!(s.parts_below("tree").await.is_empty());
        assert!(s.entry("tree/shut").await.is_none(), "no empty stand-in");

        // The other way: the server's.
        s.sh(&format!(
            "mkdir -p far/sub far/shut && printf ok > far/sub/ok && printf last > far/last \
             && printf no > far/denied && printf no > far/shut/in && printf long > far/{long} \
             && ln -s missing far/broken && ln -s sub/ok far/inside && ln -s /dev/null far/dev \
             && ln -s sub far/tosub \
             && mkfifo far/pipe && ln -s pipe far/topipe && chmod 000 far/shut far/denied"
        ))
        .await;
        let back = tempfile::tempdir().unwrap();
        let down = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "far"),
            path_str(back.path()),
            OnConflict::Replace,
        );
        let down = tokio::time::timeout(limit, down).await.expect("no hang");
        assert_eq!(down.state, JobState::Done, "port {port}: {:?}", down.error);
        assert_eq!(
            left_out(&down, &join(&s.dir, "far")),
            [
                "broken broken",
                "denied denied",
                "denied shut",
                "folder tosub",
                "special dev",
                "special pipe",
                "special topipe"
            ],
            "port {port}"
        );
        assert_eq!((down.uncopied, down.files_done), (7, 4));
        assert_eq!((down.done, down.total), (12, 12), "port {port}");
        let got = back.path().join("far");
        assert_eq!(std::fs::read(got.join("sub/ok")).unwrap(), b"ok");
        assert_eq!(std::fs::read(got.join("inside")).unwrap(), b"ok");
        assert_eq!(std::fs::read(got.join("last")).unwrap(), b"last");
        assert_eq!(std::fs::read(got.join(&long)).unwrap(), b"long");
        assert_eq!(std::fs::read_dir(&got).unwrap().count(), 4, "port {port}");
        s.sh("chmod 700 far/shut").await;
        s.done().await;
    }
}

/// A name that is not text (of an old system, in Latin-1) cannot be asked
/// for: it is marked in the listing, and the rest of its folder is copied.
#[cfg(target_os = "linux")]
#[tokio::test]
async fn names_that_are_not_text_are_left_out_both_ways() {
    use std::os::unix::ffi::OsStrExt;
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "not-text").await;
        s.sh(
            "mkdir far && cd far && printf ok > ok && printf no > \"$(printf 'caf\\351')\" \
             && mkdir \"$(printf 'dir\\351')\" && printf in > \"$(printf 'dir\\351')/in\" \
             && ln -s ok \"$(printf 'link\\351')\"",
        )
        .await;
        let far = join(&s.dir, "far");
        let mut list: Vec<_> = (s.remote.list(&far).await.unwrap().into_iter())
            .map(|e| (e.name, e.garbled))
            .collect();
        list.sort();
        let garbled = |name: &str| (format!("{name}\u{fffd}"), true);
        let mut names = ["caf", "dir", "link"].map(garbled).to_vec();
        names.push(("ok".into(), false));
        assert_eq!(list, names, "port {port}");
        let (t, l) = (transfers(), link(&s.remote));
        let back = tempfile::tempdir().unwrap();
        let replace = OnConflict::Replace;
        let down = Direction::Download;
        let done = copy(&t, &l, down, &far, path_str(back.path()), replace).await;
        assert_eq!(done.state, JobState::Done, "port {port}: {:?}", done.error);
        assert_eq!(
            left_out(&done, &far),
            ["name caf\u{fffd}", "name dir\u{fffd}", "name link\u{fffd}"],
            "port {port}"
        );
        assert_eq!(done.files_done, 1);
        // By itself, its name is what is wrong: it is there.
        let alone = join(&far, "caf\u{fffd}");
        let failed = copy(&t, &l, down, &alone, path_str(back.path()), replace).await;
        assert_eq!(
            (failed.state, failed.error),
            (JobState::Failed, Some(Error::BadName(alone)))
        );

        let tree = back.path().join("near");
        std::fs::create_dir(&tree).unwrap();
        std::fs::write(tree.join("ok"), b"ok").unwrap();
        std::fs::write(tree.join(std::ffi::OsStr::from_bytes(b"caf\xe9")), b"no").unwrap();
        let up = Direction::Upload;
        let done = copy(&t, &l, up, path_str(&tree), &s.dir, replace).await;
        assert_eq!(done.state, JobState::Done, "port {port}: {:?}", done.error);
        assert_eq!(left_out(&done, &path_str(&tree)), ["name caf\u{fffd}"]);
        assert_eq!(done.files_done, 1);
        assert_eq!(s.cat("near/ok").await, b"ok");
        // Nor can it be deleted over SFTP.
        s.sh("rm -r far").await;
        s.done().await;
    }
}

/// A file whose name is as long as a name can be, by itself.
#[cfg(unix)]
#[tokio::test]
async fn a_name_with_no_room_for_a_suffix_copies_both_ways() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "long-name").await;
        let local = tempfile::tempdir().unwrap();
        let long = "n".repeat(255);
        std::fs::write(local.path().join(&long), b"long").unwrap();
        let (t, l) = (transfers(), link(&s.remote));
        let up = copy(
            &t,
            &l,
            Direction::Upload,
            path_str(&local.path().join(&long)),
            &s.dir,
            OnConflict::Replace,
        )
        .await;
        assert_eq!(up.state, JobState::Done, "port {port}: {:?}", up.error);
        assert_eq!(s.cat(&long).await, b"long", "port {port}");
        assert!(s.parts("").await.is_empty(), "port {port}");
        let back = tempfile::tempdir().unwrap();
        let down = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, &long),
            path_str(back.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(down.state, JobState::Done, "port {port}: {:?}", down.error);
        assert_eq!(std::fs::read(back.path().join(&long)).unwrap(), b"long");
        assert!(local_parts(back.path()).is_empty(), "port {port}");
        s.done().await;
    }
}

/// A file that says it has no bytes may have them: the system's own do not
/// know their size.
#[tokio::test]
async fn a_file_that_declares_no_size_is_copied_whole() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "no-size").await;
    s.sh("touch empty").await;
    let (t, l) = (transfers(), link(&s.remote));
    let back = tempfile::tempdir().unwrap();
    let mut got = Vec::new();
    for source in ["/proc/cpuinfo".to_owned(), join(&s.dir, "empty")] {
        let down = copy(
            &t,
            &l,
            Direction::Download,
            &source,
            path_str(back.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(down.state, JobState::Done, "{:?}", down.error);
        let name = source.rsplit('/').next().unwrap();
        let data = std::fs::read(back.path().join(name)).unwrap();
        assert_eq!((down.done, down.total), (data.len() as u64, down.done));
        got.push(String::from_utf8(data).unwrap());
    }
    // How fast each goes changes; which there are does not.
    let cpus = |text: &str| -> Vec<String> {
        let lines = text.lines().filter(|l| l.starts_with("processor"));
        lines.map(str::to_owned).collect()
    };
    let there = s.ssh.exec("cat /proc/cpuinfo").await.unwrap();
    assert!(!cpus(&got[0]).is_empty());
    assert_eq!(cpus(&got[0]), cpus(&there.text()));
    assert_eq!(got[1], "");
    // And the other way, where this machine has such files.
    if cfg!(target_os = "linux") {
        let up = Direction::Upload;
        let up = copy(&t, &l, up, "/proc/cpuinfo", &s.dir, OnConflict::Replace).await;
        assert_eq!(up.state, JobState::Done, "{:?}", up.error);
        let sent = s.cat("cpuinfo").await;
        assert_eq!((up.done, up.total), (sent.len() as u64, up.done));
        let here = std::fs::read_to_string("/proc/cpuinfo").unwrap();
        assert!(!cpus(&here).is_empty());
        assert_eq!(cpus(&String::from_utf8(sent).unwrap()), cpus(&here));
    }
    s.done().await;
}

/// What was left out stays so when the job goes on after a stop, once.
/// What is not one thing's fault still fails the job: the connection, the
/// folder chosen to copy into.
#[cfg(unix)]
#[tokio::test]
async fn resuming_does_not_trip_on_what_was_left_out() {
    use std::os::unix::fs::symlink;
    let fx = servers!();
    let s = server(&fx, OPENSSH, "left-out-resume").await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    std::fs::create_dir(&tree).unwrap();
    symlink("missing", tree.join("a-broken")).unwrap();
    std::fs::write(tree.join("b-denied"), b"unreadable").unwrap();
    set_mode(&tree.join("b-denied"), 0o000);
    std::fs::write(tree.join("c-big"), pattern(48 << 20, 3)).unwrap();
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let (t, l) = (transfers(), link(&remote));
    let id = t.add(
        Arc::clone(&l),
        Request::one(
            Direction::Upload,
            path_str(&tree),
            s.dir.clone(),
            OnConflict::Newer,
        ),
    );
    until_bytes(&t, id, 4 << 20).await;
    far.cut();
    let failed = t.wait(id).await.unwrap();
    assert_eq!(
        (failed.state, failed.error),
        (JobState::Failed, Some(Error::Lost))
    );
    l.set(Some(Arc::clone(&s.remote)));
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    assert_eq!((done.files_done, done.uncopied), (1, 2));
    assert_eq!((done.done, done.total), (48 << 20, 48 << 20));
    assert_eq!(
        done.uncopied_why,
        [
            Error::Broken(path_str(&tree.join("a-broken"))),
            Error::Denied(path_str(&tree.join("b-denied")))
        ]
    );

    s.sh("mkdir readonly && chmod 555 readonly").await;
    let refused = copy(
        &t,
        &link(&s.remote),
        Direction::Upload,
        path_str(&tree),
        join(&s.dir, "readonly"),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(refused.state, JobState::Failed);
    s.sh("chmod 755 readonly").await;
    // Chosen by itself, what cannot be copied is the job's failure.
    for name in ["a-broken", "b-denied"] {
        let alone = copy(
            &t,
            &link(&s.remote),
            Direction::Upload,
            path_str(&tree.join(name)),
            &s.dir,
            OnConflict::Replace,
        )
        .await;
        assert_eq!((alone.state, alone.uncopied), (JobState::Failed, 0));
    }
    s.done().await;
}

/// A file of another owner is written over where it is. Cut half way, the
/// server's is short and newer than ours: "only if newer" must not take it
/// for done, and the job says which file it left so.
#[tokio::test]
async fn an_upload_cut_while_writing_in_place_is_finished_not_skipped() {
    let fx = servers!();
    // Not the server where the other test writes the same file.
    const PORT: u16 = 22092;
    let s = server(&fx, PORT, "in-place-cut").await;
    let shared = "/srv/shared/notes.txt";
    let theirs = s.remote.owner_ids(shared).await.unwrap();
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("notes.txt");
    let data = pattern(48 << 20, 7);
    std::fs::write(&file, &data).unwrap();
    // Newer than the server's by a second, and older than anything written
    // from now on.
    let was = s.remote.stat(shared).await.unwrap().unwrap().modified;
    let newer = std::time::UNIX_EPOCH + Duration::from_secs(was.unwrap() as u64 + 1);
    std::fs::File::options()
        .write(true)
        .open(&file)
        .unwrap()
        .set_modified(newer)
        .unwrap();
    tokio::time::sleep(Duration::from_millis(1500)).await;
    let far = Far::new(PORT, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let (t, l) = (transfers(), link(&remote));
    let request = |on_conflict| {
        Request::one(
            Direction::Upload,
            path_str(&file),
            "/srv/shared",
            on_conflict,
        )
    };
    let id = t.add(Arc::clone(&l), request(OnConflict::Newer));
    until_bytes(&t, id, 4 << 20).await;
    far.cut();
    let cut = Instant::now();
    let failed = t.wait(id).await.unwrap();
    assert!(
        cut.elapsed() < Duration::from_secs(20),
        "it does not wait for answers that cannot come: {:?}",
        cut.elapsed()
    );
    assert_eq!(
        (failed.state, failed.error),
        (JobState::Failed, Some(Error::Lost))
    );
    let there = s.remote.stat(shared).await.unwrap().unwrap();
    assert!(there.size < data.len() as u64, "cut half way");
    assert!(there.modified > was.map(|t| t + 1), "and newer than ours");
    assert_eq!(failed.incomplete, [shared]);

    // Paused half way too: the same.
    l.set(Some(Arc::clone(&s.remote)));
    t.resume(id);
    until_bytes(&t, id, 4 << 20).await;
    t.pause(id);
    assert_eq!(view(&t, id).incomplete, [shared]);
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    assert_eq!((done.files_done, done.skipped), (1, 0));
    assert!(done.incomplete.is_empty());
    let out = s.ssh.exec(&format!("cat {shared}")).await.unwrap();
    assert!(out.stdout == data, "the whole file is there");
    assert_eq!(s.remote.owner_ids(shared).await.unwrap(), theirs);

    // Cancelled: nothing will finish it, and it says so.
    let id = t.add(Arc::clone(&l), request(OnConflict::Replace));
    until_bytes(&t, id, 4 << 20).await;
    t.cancel(id);
    let cancelled = view(&t, id);
    assert_eq!(cancelled.state, JobState::Cancelled);
    assert_eq!(cancelled.incomplete, [shared]);
    // As it was for the next run; and whole, so nobody says otherwise.
    std::fs::write(&file, b"short again").unwrap();
    let last = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&file),
        "/srv/shared",
        OnConflict::Replace,
    )
    .await;
    assert_eq!(last.state, JobState::Done, "{:?}", last.error);
    assert!(view(&t, id).incomplete.is_empty());
    s.done().await;
}

#[tokio::test]
async fn a_failed_local_acquisition_can_be_retried_after_the_path_is_available() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "local-retry").await;
    s.sh("printf remote > file").await;
    let (t, l) = (transfers(), link(&s.remote));
    let local = tempfile::tempdir().unwrap();
    let dest = local.path().join("later");
    let down = t.add(
        Arc::clone(&l),
        Request::one(
            Direction::Download,
            join(&s.dir, "file"),
            path_str(&dest),
            OnConflict::Replace,
        ),
    );
    assert_eq!(t.wait(down).await.unwrap().state, JobState::Failed);
    std::fs::create_dir(&dest).unwrap();
    t.resume(down);
    let done = t.wait(down).await.unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    assert_eq!(std::fs::read(dest.join("file")).unwrap(), b"remote");
    // A finished download releases its directory authority, including on
    // Windows, where that handle deliberately disallows directory deletion.
    std::fs::remove_dir_all(&dest).unwrap();
    s.done().await;
}

#[tokio::test]
async fn pause_resume_and_cancel() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "pause").await;
    let local = tempfile::tempdir().unwrap();
    let data = pattern(96 << 20, 9);
    let file = local.path().join("video.bin");
    std::fs::write(&file, &data).unwrap();
    let (t, l) = (transfers(), link(&s.remote));
    let request = || {
        Request::one(
            Direction::Upload,
            path_str(&file),
            s.dir.clone(),
            OnConflict::Replace,
        )
    };
    let progress = |t: &Transfers, id| t.jobs().into_iter().find(|j| j.id == id).unwrap();

    let id = t.add(Arc::clone(&l), request());
    while progress(&t, id).done < 4 << 20 {
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    t.pause(id);
    assert_eq!(progress(&t, id).state, JobState::Paused);
    assert_eq!(t.active(), 1);
    let parts = s.parts("").await;
    assert_eq!(parts.len(), 1);
    let part = s.entry(&parts[0]).await.unwrap();
    assert!(part.size < data.len() as u64);
    assert!(s.entry("video.bin").await.is_none());
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(done.state, JobState::Done);
    assert_eq!(s.entry("video.bin").await.unwrap().size, data.len() as u64);
    t.clear_finished();
    assert!(t.jobs().is_empty());

    // Cancelled: the part goes, nothing takes the name.
    s.remote.remove(&join(&s.dir, "video.bin")).await.unwrap();
    let id = t.add(Arc::clone(&l), request());
    while progress(&t, id).done < 4 << 20 {
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    t.cancel(id);
    assert_eq!(progress(&t, id).state, JobState::Cancelled);
    for _ in 0..100 {
        if s.parts("").await.is_empty() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert!(s.parts("").await.is_empty());
    assert!(s.entry("video.bin").await.is_none());
    assert_eq!(t.active(), 0);
    s.done().await;
}

/// What a cancelled folder had copied stays, open to whoever could open its
/// source: nothing would open it later. Its parts go, also from a folder
/// that ends closed to writing.
#[cfg(unix)]
#[tokio::test]
async fn a_cancelled_folder_is_not_left_private() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "cancelled").await;
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let local = tempfile::tempdir().unwrap();
    let back = tempfile::tempdir().unwrap();
    let big = pattern(24 << 20, 23);
    for (name, mode) in [("open", 0o755), ("closed", 0o550)] {
        let tree = local.path().join(name);
        std::fs::create_dir_all(tree.join("sub")).unwrap();
        std::fs::write(tree.join("sub/big.bin"), &big).unwrap();
        s.sh(&format!("mkdir -p there/{name}/sub")).await;
        let there = join(&s.dir, &format!("there/{name}"));
        (s.remote
            .write_all(&join(&there, "sub/big.bin"), &big, 0o644))
        .await
        .unwrap();
        for dir in ["sub", ""] {
            set_mode(&tree.join(dir), mode);
            s.sh(&format!("chmod {mode:o} there/{name}/{dir}")).await;
        }
        for (direction, source, dest_dir) in [
            (Direction::Upload, path_str(&tree), s.dir.clone()),
            (Direction::Download, there, path_str(back.path())),
        ] {
            let t = transfers();
            let id = t.add(
                link(&remote),
                Request::one(direction, source, dest_dir, OnConflict::Replace),
            );
            until_bytes(&t, id, 2 << 20).await;
            t.cancel(id);
            let copy = back.path().join(name);
            let wanted = ([Some(mode); 2], 0);
            let left = in_time(&wanted, async || match direction {
                Direction::Upload => {
                    let top = s.entry(name).await.unwrap().mode;
                    let sub = s.entry(&format!("{name}/sub")).await.unwrap().mode;
                    ([top, sub], s.parts_below(name).await.len())
                }
                Direction::Download => {
                    let modes = [&copy, &copy.join("sub")].map(|d| Some(mode_of(d)));
                    let files = std::fs::read_dir(copy.join("sub")).unwrap().count();
                    (modes, files)
                }
            })
            .await;
            assert_eq!(left, wanted, "{direction:?} {name}");
        }
        for dir in [&tree, &back.path().join(name)] {
            set_mode(dir, 0o700);
            set_mode(&dir.join("sub"), 0o700);
        }
    }
    s.sh("chmod -R u+rwX .").await;
    s.done().await;
}

/// A folder that is there keeps its permissions. If only its owner may open
/// it and its source was not so, the copy says it.
#[cfg(unix)]
#[tokio::test]
async fn copying_into_a_private_folder_says_so() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "still-private").await;
    let local = tempfile::tempdir().unwrap();
    let back = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    std::fs::create_dir(&tree).unwrap();
    std::fs::write(tree.join("file"), b"file").unwrap();
    std::fs::create_dir(back.path().join("tree")).unwrap();
    set_mode(&back.path().join("tree"), 0o700);
    s.sh("mkdir -p tree there/tree && chmod 700 tree && printf file > there/tree/file")
        .await;
    let (t, l) = (transfers(), link(&s.remote));
    for (mode, said) in [(0o755, true), (0o700, false)] {
        set_mode(&tree, mode);
        s.sh(&format!("chmod {mode:o} there/tree")).await;
        for (direction, source, dest_dir) in [
            (Direction::Upload, path_str(&tree), s.dir.clone()),
            (
                Direction::Download,
                join(&s.dir, "there/tree"),
                path_str(back.path()),
            ),
        ] {
            let copied = match direction {
                Direction::Upload => join(&dest_dir, "tree"),
                Direction::Download => path_str(&back.path().join("tree")),
            };
            let done = copy(&t, &l, direction, source, dest_dir, OnConflict::Replace).await;
            assert_eq!(done.state, JobState::Done, "{:?}", done.error);
            let notes = Vec::from_iter(said.then_some(Note::StillPrivate(copied)));
            assert_eq!(done.notes, notes, "{direction:?} {mode:o}");
        }
    }
    assert_eq!(s.entry("tree").await.unwrap().mode, Some(0o700));
    assert_eq!(mode_of(&back.path().join("tree")), 0o700);
    s.done().await;
}

#[tokio::test]
async fn a_link_without_a_session_fails_and_resumes_later() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "relink").await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("a.txt");
    std::fs::write(&file, b"a").unwrap();
    let t = transfers();
    let l = Link::new("web-1");
    let id = t.add(
        Arc::clone(&l),
        Request::one(
            Direction::Upload,
            path_str(&file),
            s.dir.clone(),
            OnConflict::Replace,
        ),
    );
    let failed = t.wait(id).await.unwrap();
    assert_eq!(failed.state, JobState::Failed);
    assert_eq!(failed.error, Some(Error::Lost));
    assert_eq!(failed.host, "web-1");
    // The connection comes back: the same job goes on.
    l.set(Some(Arc::clone(&s.remote)));
    t.resume(id);
    assert_eq!(t.wait(id).await.unwrap().state, JobState::Done);
    assert_eq!(s.cat("a.txt").await, b"a");
    s.done().await;
}

/// Nested links use the file they copy, not the symlink's mode/date.
#[cfg(unix)]
#[tokio::test]
async fn nested_remote_links_copy_target_permissions_and_compare_target_dates() {
    use std::time::UNIX_EPOCH;
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "link-meta").await;
        s.sh("mkdir tree && printf private > secret && chmod 600 secret && touch -m -t 202001010000 secret && ln -s ../secret tree/link").await;
        let source = s
            .remote
            .stat(&join(&s.dir, "secret"))
            .await
            .unwrap()
            .unwrap();
        let listed = s.remote.list(&join(&s.dir, "tree")).await.unwrap();
        assert_eq!(
            (listed[0].kind, listed[0].mode, listed[0].modified),
            (Kind::Link, Some(0o600), source.modified)
        );
        let back = tempfile::tempdir().unwrap();
        let (t, l) = (transfers(), link(&s.remote));
        let down = |on| {
            copy(
                &t,
                &l,
                Direction::Download,
                join(&s.dir, "tree"),
                path_str(back.path()),
                on,
            )
        };
        let first = down(OnConflict::Replace).await;
        assert_eq!(
            first.state,
            JobState::Done,
            "port {port}: {:?}",
            first.error
        );
        let file = back.path().join("tree/link");
        assert_eq!(std::fs::read(&file).unwrap(), b"private");
        assert_eq!(
            mode_of(&file),
            0o600,
            "a private non-executable target stays private"
        );
        std::fs::write(&file, b"keep newer local copy").unwrap();
        std::fs::File::options()
            .write(true)
            .open(&file)
            .unwrap()
            .set_modified(UNIX_EPOCH + Duration::from_secs(source.modified.unwrap() as u64 + 60))
            .unwrap();
        s.sh("chmod 000 secret").await;
        let skipped = down(OnConflict::Newer).await;
        assert_eq!((skipped.state, skipped.skipped), (JobState::Done, 1));
        assert_eq!(std::fs::read(&file).unwrap(), b"keep newer local copy");
        assert_eq!(mode_of(&file), 0o600);
        s.sh("chmod 700 secret && printf updated > secret && touch -m -t 202201010000 secret")
            .await;
        let replaced = down(OnConflict::Newer).await;
        assert_eq!(
            (replaced.state, replaced.files_done),
            (JobState::Done, 1),
            "{:?}",
            replaced.error
        );
        assert_eq!(std::fs::read(&file).unwrap(), b"updated");
        assert_eq!(mode_of(&file), 0o700);
        assert!(local_parts(back.path()).is_empty());
        s.done().await;
    }
}

/// A folder of a few hundred small files, several at once, on every
/// server: up, again with each conflict choice, and back down.
#[tokio::test]
async fn many_small_files_both_ways_everywhere() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "many").await;
        let local = tempfile::tempdir().unwrap();
        let tree = local.path().join("tree");
        let files = small_files(&tree, 6, 300);
        let total: u64 = files.iter().map(|(_, data)| data.len() as u64).sum();
        let (t, l) = (transfers(), link(&s.remote));
        let up = |on| copy(&t, &l, Direction::Upload, path_str(&tree), &s.dir, on);

        let first = up(OnConflict::Replace).await;
        assert_eq!(
            first.state,
            JobState::Done,
            "port {port}: {:?}",
            first.error
        );
        assert_eq!(
            (first.files, first.files_done, first.skipped),
            (300, 300, 0)
        );
        assert_eq!((first.total, first.done), (total, total));
        assert_eq!(s.files_below("tree").await, 300);
        assert!(s.parts_below("tree").await.is_empty());

        // Again: every file is there, and each is left or replaced by the
        // choice; "keep both" goes to a folder of its own.
        for (on, done, skipped) in [
            (OnConflict::Newer, 0, 300),
            (OnConflict::Replace, 300, 0),
            (OnConflict::KeepBoth, 300, 0),
        ] {
            let again = up(on).await;
            assert_eq!(
                (again.state, again.files_done, again.skipped),
                (JobState::Done, done, skipped),
                "port {port}: {on:?} {:?}",
                again.error
            );
            assert_eq!(again.done, total);
        }
        assert_eq!(s.files_below("tree (1)").await, 300);
        assert!(s.parts_below("").await.is_empty());

        let back = tempfile::tempdir().unwrap();
        let down = |on| {
            copy(
                &t,
                &l,
                Direction::Download,
                join(&s.dir, "tree"),
                path_str(back.path()),
                on,
            )
        };
        let first = down(OnConflict::Replace).await;
        assert_eq!(
            first.state,
            JobState::Done,
            "port {port}: {:?}",
            first.error
        );
        assert_eq!((first.files_done, first.skipped), (300, 0));
        assert_eq!(first.done, total);
        same_files(&back.path().join("tree"), &files);
        let again = down(OnConflict::Newer).await;
        assert_eq!((again.files_done, again.skipped), (0, 300));
        assert!(local_parts(back.path()).is_empty());
        s.done().await;
    }
}

/// Names that differ only in case go one after the other: here, if this
/// machine takes them for one (a Mac does), the second is a conflict like
/// any other.
#[tokio::test]
async fn names_that_differ_in_case_keep_the_conflict_choice() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "case").await;
    s.sh("mkdir twins && printf upper > twins/Twin.txt && printf lower > twins/twin.txt")
        .await;
    let probe = tempfile::tempdir().unwrap();
    std::fs::write(probe.path().join("A"), b"").unwrap();
    let one_name = probe.path().join("a").exists();
    let (t, l) = (transfers(), link(&s.remote));
    let down = |dir: &Path, on| {
        copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "twins"),
            path_str(dir),
            on,
        )
    };

    let skip = tempfile::tempdir().unwrap();
    let job = down(skip.path(), OnConflict::Skip).await;
    assert_eq!(job.state, JobState::Done, "{:?}", job.error);
    let got = |dir: &Path, name| std::fs::read(dir.join("twins").join(name)).unwrap();
    if one_name {
        // `Twin` comes first (`T` before `t`): it stays.
        assert_eq!((job.files_done, job.skipped), (1, 1));
        assert_eq!(got(skip.path(), "twin.txt"), b"upper");
    } else {
        assert_eq!((job.files_done, job.skipped), (2, 0));
        assert_eq!(got(skip.path(), "twin.txt"), b"lower");
    }
    // Replacing, the second wins, as one after the other.
    let replace = tempfile::tempdir().unwrap();
    let job = down(replace.path(), OnConflict::Replace).await;
    assert_eq!((job.files_done, job.skipped), (2, 0));
    assert_eq!(got(replace.path(), "twin.txt"), b"lower");
    assert_eq!(
        got(replace.path(), "Twin.txt"),
        if one_name { b"lower" } else { b"upper" }
    );
    #[cfg(unix)]
    {
        s.sh("mkdir -p dirs/A dirs/a && printf secret > dirs/a/secret && chmod 755 dirs/A && chmod 700 dirs/a && chmod 644 dirs/a/secret").await;
        let folders = tempfile::tempdir().unwrap();
        let copied = copy(
            &t,
            &l,
            Direction::Download,
            join(&s.dir, "dirs"),
            path_str(folders.path()),
            OnConflict::Replace,
        )
        .await;
        assert_eq!(copied.state, JobState::Done, "{:?}", copied.error);
        assert_eq!(
            mode_of(&folders.path().join("dirs/A")),
            if one_name { 0o700 } else { 0o755 }
        );
        assert_eq!(mode_of(&folders.path().join("dirs/a")), 0o700);
        assert_eq!(
            std::fs::read(folders.path().join("dirs/a/secret")).unwrap(),
            b"secret"
        );
    }
    s.done().await;
}

/// A folder of many small files paused in the middle and resumed, and
/// cancelled in the middle both ways: every part under way goes, and the
/// counts stay right. Through a far server, to have a middle.
#[tokio::test]
async fn pause_and_cancel_in_the_middle_of_many_files() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "many-pause").await;
    let far = Far::new(OPENSSH, Duration::from_millis(5)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 6, 300);
    let (t, l) = (transfers(), link(&remote));
    let upload = |dest_dir: &str| {
        Request::one(
            Direction::Upload,
            path_str(&tree),
            dest_dir.to_owned(),
            OnConflict::Replace,
        )
    };

    let id = t.add(Arc::clone(&l), upload(&s.dir));
    until(&t, id, 60).await;
    t.pause(id);
    let paused = view(&t, id);
    assert_eq!(paused.state, JobState::Paused);
    assert!(paused.files_done < 300);
    // What was on its way lands; then nothing moves. Whole files are those
    // counted, and perhaps some whose answer the pause did not wait for.
    let (whole, parts) =
        at_rest(async || (s.files_below("tree").await, s.parts_below("tree").await)).await;
    let counted = paused.files_done as usize;
    assert!(
        (counted..=counted + FILES_AT_ONCE).contains(&whole),
        "{whole}"
    );
    assert!(parts.len() <= FILES_AT_ONCE, "{parts:?}");
    assert_eq!(view(&t, id).files_done, paused.files_done);
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(
        (done.state, done.files_done, done.skipped),
        (JobState::Done, 300, 0),
        "{:?}",
        done.error
    );
    assert_eq!(done.done, done.total);
    assert!(s.parts_below("tree").await.is_empty());
    let back = tempfile::tempdir().unwrap();
    let check = copy(
        &t,
        &link(&s.remote),
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(back.path()),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(check.files_done, 300);
    same_files(&back.path().join("tree"), &files);

    // Cancelled: every part under way goes, nothing more is counted.
    let again = join(&s.dir, "again");
    s.remote.mkdir(&again).await.unwrap();
    let id = t.add(Arc::clone(&l), upload(&again));
    until(&t, id, 60).await;
    t.cancel(id);
    assert_eq!(view(&t, id).state, JobState::Cancelled);
    let counted = view(&t, id).files_done;
    let deadline = Instant::now() + Duration::from_secs(20);
    while !s.parts_below("again").await.is_empty() {
        assert!(Instant::now() < deadline, "parts left behind");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let (whole, parts) =
        at_rest(async || (s.files_below("again").await, s.parts_below("again").await)).await;
    assert!(parts.is_empty(), "{parts:?}");
    assert_eq!(view(&t, id).files_done, counted);
    let counted = counted as usize;
    assert!(
        (counted..=counted + FILES_AT_ONCE).contains(&whole),
        "{whole}"
    );

    // And down: the parts here go.
    let down = tempfile::tempdir().unwrap();
    let id = t.add(
        Arc::clone(&l),
        Request::one(
            Direction::Download,
            join(&s.dir, "tree"),
            path_str(down.path()),
            OnConflict::Replace,
        ),
    );
    until(&t, id, 60).await;
    t.cancel(id);
    let counted = view(&t, id).files_done;
    let deadline = Instant::now() + Duration::from_secs(20);
    while !local_parts(down.path()).is_empty() {
        assert!(Instant::now() < deadline, "parts left behind");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let parts = at_rest(async || local_parts(down.path())).await;
    assert!(parts.is_empty(), "{parts:?}");
    assert!(counted < 300);
    assert_eq!(view(&t, id).files_done, counted);
    assert_eq!(t.active(), 0);
    s.done().await;
}

/// The connection drops in the middle of a folder, up and then down: the
/// job fails, and once the connection is back it goes on, with every file
/// counted once.
#[tokio::test]
async fn a_folder_goes_on_after_the_connection_drops() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "many-drop").await;
    let far = Far::new(OPENSSH, Duration::from_millis(5)).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 6, 300);
    let (t, l) = (transfers(), link(&remote));
    let back = tempfile::tempdir().unwrap();
    let requests = [
        Request::one(
            Direction::Upload,
            path_str(&tree),
            s.dir.clone(),
            OnConflict::Replace,
        ),
        Request::one(
            Direction::Download,
            join(&s.dir, "tree"),
            path_str(back.path()),
            OnConflict::Replace,
        ),
    ];
    let mut connections = Vec::new();
    for request in requests {
        let id = t.add(Arc::clone(&l), request);
        until(&t, id, 60).await;
        far.cut();
        let failed = t.wait(id).await.unwrap();
        assert_eq!(
            (failed.state, failed.error),
            (JobState::Failed, Some(Error::Lost))
        );
        assert!(failed.files_done < 300);
        let (ssh, remote) = far.remote(&fx, &sent).await;
        connections.push(ssh);
        l.set(Some(remote));
        t.resume(id);
        let done = t.wait(id).await.unwrap();
        assert_eq!(
            (done.state, done.files_done, done.skipped),
            (JobState::Done, 300, 0),
            "{:?}",
            done.error
        );
        assert_eq!(done.done, done.total);
    }
    assert!(s.parts_below("tree").await.is_empty());
    assert_eq!(s.files_below("tree").await, 300);
    same_files(&back.path().join("tree"), &files);
    assert!(local_parts(back.path()).is_empty());
    s.done().await;
}

/// A paused upload goes on from what the server had answered for, however
/// little it was; from less if the server has less now.
#[tokio::test]
async fn an_upload_resumes_from_what_was_confirmed() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "confirmed").await;
    let local = tempfile::tempdir().unwrap();
    let data = pattern(16 << 20, 17);
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    for (name, then) in [("kept", ""), ("cut", "&& truncate -s 1M")] {
        let file = local.path().join(name);
        std::fs::write(&file, &data).unwrap();
        let t = transfers();
        let id = t.add(
            link(&remote),
            Request::one(
                Direction::Upload,
                path_str(&file),
                s.dir.clone(),
                OnConflict::Replace,
            ),
        );
        until_bytes(&t, id, 2 << 20).await;
        t.pause(id);
        // The writes under way when it paused still land in the part.
        let (part, size) = at_rest(async || {
            let part = s.parts("").await.pop().unwrap();
            let size = s.entry(&part).await.unwrap().size;
            (part, size)
        })
        .await;
        assert!(size < data.len() as u64, "paused too late to tell");
        let then = if then.is_empty() {
            String::new()
        } else {
            format!("{then} '{part}'")
        };
        s.sh(&format!(
            "dd if=/dev/zero of='{part}' bs=1024 count=1 conv=notrunc 2>/dev/null {then}"
        ))
        .await;
        t.resume(id);
        let done = t.wait(id).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        let got = s.cat(name).await;
        assert_eq!(got.len(), data.len());
        assert!(got[..1024] == [0u8; 1024], "{name}: went on from the part");
        assert!(got[1024..] == data[1024..], "{name}");
    }
    s.done().await;
}

/// A file that changed while its copy was paused is copied anew, and the
/// part of what it was is not left behind.
#[tokio::test]
async fn a_source_that_changed_leaves_no_old_part() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "changed").await;
    let local = tempfile::tempdir().unwrap();
    let data = pattern(24 << 20, 19);
    let file = local.path().join("up.bin");
    std::fs::write(&file, &data).unwrap();
    let down = join(&s.dir, "down.bin");
    s.remote.write_all(&down, &data, 0o600).await.unwrap();
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let back = tempfile::tempdir().unwrap();
    for (direction, source, dest_dir) in [
        (Direction::Upload, path_str(&file), s.dir.clone()),
        (Direction::Download, down, path_str(back.path())),
    ] {
        let t = transfers();
        let id = t.add(
            link(&remote),
            Request::one(direction, source, dest_dir, OnConflict::Replace),
        );
        until_bytes(&t, id, 2 << 20).await;
        t.pause(id);
        match direction {
            Direction::Upload => {
                let file = std::fs::File::options().append(true).open(&file);
                std::io::Write::write_all(&mut file.unwrap(), b"more").unwrap();
            }
            Direction::Download => s.sh("printf more >> down.bin").await,
        }
        t.resume(id);
        let done = t.wait(id).await.unwrap();
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        let len = data.len() as u64 + 4;
        assert_eq!((done.done, done.total), (len, len), "{direction:?}");
        let (got, parts) = match direction {
            Direction::Upload => (s.cat("up.bin").await, s.parts("").await.len()),
            Direction::Download => (
                std::fs::read(back.path().join("down.bin")).unwrap(),
                local_parts(back.path()).len(),
            ),
        };
        assert!(got[..data.len()] == data && &got[data.len()..] == b"more");
        assert_eq!(parts, 0, "{direction:?}");
    }
    s.done().await;
}

/// A part left in a folder the job made itself is found when the job goes
/// on: only the run that made a folder knows it holds nothing.
#[tokio::test]
async fn a_part_in_a_folder_the_job_made_resumes() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "made-resume").await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    small_files(&tree, 2, 20);
    let len = (RESUME_OVERLAP + (48 << 20)) as usize;
    let big = pattern(len, 5);
    std::fs::write(tree.join("d00/big.bin"), &big).unwrap();
    #[cfg(unix)]
    {
        set_mode(&tree, 0o700);
        set_mode(&tree.join("d00"), 0o550);
    }
    let (t, l) = (transfers(), link(&s.remote));
    let id = t.add(
        Arc::clone(&l),
        Request::one(
            Direction::Upload,
            path_str(&tree),
            s.dir.clone(),
            OnConflict::Replace,
        ),
    );
    while view(&t, id).done < RESUME_OVERLAP + (4 << 20) {
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    t.pause(id);
    // The writes under way when it paused still land in the part.
    let (rel, size) = at_rest(async || {
        let parts = s.parts("tree/d00").await;
        let part = parts.iter().find(|p| p.starts_with("big.bin")).unwrap();
        let rel = format!("tree/d00/{part}");
        let size = s.entry(&rel).await.unwrap().size;
        (rel, size)
    })
    .await;
    assert!(size > RESUME_OVERLAP + 1024, "{size}");
    assert_eq!(s.entry("tree").await.unwrap().mode, Some(0o700));
    assert_eq!(s.entry("tree/d00").await.unwrap().mode, Some(0o700));
    // A marker the overlap does not reach: only a part that is gone on
    // from keeps it.
    s.sh(&format!(
        "dd if=/dev/zero of='{rel}' bs=1024 count=1 conv=notrunc 2>/dev/null"
    ))
    .await;
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(
        (done.state, done.files_done, done.skipped),
        (JobState::Done, 21, 0),
        "{:?}",
        done.error
    );
    let got = s.cat("tree/d00/big.bin").await;
    assert_eq!(got.len(), len);
    assert_eq!(&got[..1024], &[0u8; 1024], "went on from the part");
    assert_eq!(&got[1024..], &big[1024..]);
    assert!(s.parts_below("tree").await.is_empty());
    #[cfg(unix)]
    {
        assert_eq!(s.entry("tree").await.unwrap().mode, Some(0o700));
        assert_eq!(s.entry("tree/d00").await.unwrap().mode, Some(0o550));
        set_mode(&tree.join("d00"), 0o700);
    }
    s.sh("chmod -R u+rwX tree").await;
    s.done().await;
}

/// A folder that failed half way through a file, and then the file alone
/// copied to where the folder has it: it goes on from the same part, which
/// stays when the folder is taken off the list.
#[tokio::test]
async fn a_part_of_a_folder_stays_for_the_file_copied_alone() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "folder-then-file").await;
    s.sh("mkdir tree && head -c 50331648 /dev/urandom > tree/big.bin")
        .await;
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let (t, l) = (transfers(), link(&remote));
    let back = tempfile::tempdir().unwrap();
    let tree = back.path().join("tree");
    let down = |source, dest: &Path| {
        t.add(
            Arc::clone(&l),
            Request::one(
                Direction::Download,
                join(&s.dir, source),
                path_str(dest),
                OnConflict::Replace,
            ),
        )
    };
    let folder = down("tree", back.path());
    until_bytes(&t, folder, 4 << 20).await;
    far.cut();
    assert_eq!(t.wait(folder).await.unwrap().state, JobState::Failed);
    let parts = local_parts(back.path());
    assert_eq!(parts.len(), 1, "{parts:?}");

    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    l.set(Some(remote));
    let file = down("tree/big.bin", &tree);
    until_bytes(&t, file, 1).await;
    t.pause(file);
    assert_eq!(local_parts(back.path()), parts, "the same one");
    t.clear_failed();
    // Time for what must not happen.
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(local_parts(back.path()), parts);
    t.resume(file);
    let done = t.wait(file).await.unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    let got = std::fs::read(tree.join("big.bin")).unwrap();
    assert!(got == s.cat("tree/big.bin").await);
    s.done().await;
}

/// Whatever a job or a listing was doing when it stopped, no file or folder
/// is left open on the server, which gives a session only so many.
#[tokio::test]
async fn stopping_leaves_nothing_open_on_the_server() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "handles").await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 4, 400);
    let sent = Sent::default();
    let far = Far::new(OPENSSH, Duration::from_millis(5)).await;
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    let t = transfers();
    let id = t.add(
        link(&remote),
        Request::one(
            Direction::Upload,
            path_str(&tree),
            s.dir.clone(),
            OnConflict::Replace,
        ),
    );
    for n in 0..20 {
        tokio::time::sleep(Duration::from_millis(15 + n)).await;
        t.pause(id);
        t.resume(id);
    }
    // It takes four answers, some 10 ms each.
    for n in 0..20 {
        let (remote, dir) = (Arc::clone(&remote), s.dir.clone());
        let list = tokio::spawn(async move { remote.list(&dir).await });
        tokio::time::sleep(Duration::from_millis(2 * n)).await;
        list.abort();
    }
    let up = t.wait(id).await.unwrap();
    assert_eq!(up.state, JobState::Done, "{:?}", up.error);
    assert_eq!(s.files_below("tree").await, files.len());
    let (opened, closed) = at_rest(async || {
        let sent = sent.0.lock().unwrap();
        let of = |t: u8| sent.get(&t).copied().unwrap_or(0);
        (of(3) + of(11), of(4))
    })
    .await;
    assert!(opened > files.len() as u64);
    assert_eq!(opened, closed);
    s.done().await;
}

/// Copies up a folder and then a file alone through `faults`, and checks
/// that both ended whole; the modes the folder and one inside it were left
/// with on the server, and whether each copy said that not all was kept.
#[cfg(unix)]
async fn copied_up_through(name: &str, faults: Faults) -> ([Option<u32>; 2], [bool; 2]) {
    let fx = fixtures().unwrap();
    let s = server(&fx, OPENSSH, name).await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 2, 8);
    let alone = local.path().join("alone.txt");
    std::fs::write(&alone, b"by itself").unwrap();
    let through = faulty(&s.ssh, faults).await;
    let (t, l) = (transfers(), link(&through.remote));
    let mut noted = [false; 2];
    for (noted, source) in noted.iter_mut().zip([&tree, &alone]) {
        let up = copy(
            &t,
            &l,
            Direction::Upload,
            path_str(source),
            &s.dir,
            OnConflict::Replace,
        )
        .await;
        assert_eq!(up.state, JobState::Done, "{name}: {:?}", up.error);
        assert_eq!((up.uncopied, up.skipped), (0, 0), "{name}");
        *noted = not_kept(&up, &s.dir);
    }
    for (rel, data) in &files {
        assert_eq!(&s.cat(&format!("tree/{rel}")).await, data, "{name}: {rel}");
    }
    assert_eq!(s.cat("alone.txt").await, b"by itself");
    assert!(s.parts_below("").await.is_empty(), "{name}");
    let mut modes = [None; 2];
    for (mode, rel) in modes.iter_mut().zip(["tree", "tree/d01/inner"]) {
        *mode = s.entry(rel).await.unwrap().mode;
    }
    s.done().await;
    (modes, noted)
}

/// Whether a copy says that its destination, below `root`, did not keep
/// permissions or dates. It says it once.
#[cfg(unix)]
fn not_kept(view: &vaelik_sftp::JobView, root: &str) -> bool {
    match &view.notes[..] {
        [] => false,
        [Note::NotKept(path)] if path.starts_with(root) => true,
        notes => panic!("{notes:?}"),
    }
}

/// Every name in a test's folder of the server, sorted.
#[cfg(unix)]
async fn names(s: &Server) -> Vec<String> {
    let list = s.remote.list(&s.dir).await.unwrap();
    let mut names: Vec<_> = list.into_iter().map(|e| e.name).collect();
    names.sort();
    names
}

/// A server that does not replace when it renames takes three steps, and
/// leaves the same: the new file, and nothing else.
#[cfg(unix)]
#[tokio::test]
async fn replacing_works_without_posix_rename() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "no-posix-rename").await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("notes.txt");
    std::fs::write(&file, b"new").unwrap();
    for keep_old in [false, true] {
        s.sh("printf old > notes.txt && chmod 640 notes.txt").await;
        let faults = Faults {
            no_posix_rename: true,
            keep_old,
            ..Faults::default()
        };
        let through = faulty(&s.ssh, faults).await;
        let (t, l) = (transfers(), link(&through.remote));
        let up = Direction::Upload;
        let done = copy(&t, &l, up, path_str(&file), &s.dir, OnConflict::Replace).await;
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        assert_eq!(s.cat("notes.txt").await, b"new");
        assert_eq!(s.entry("notes.txt").await.unwrap().mode, Some(0o640));
        let names = names(&s).await;
        if keep_old {
            // It could not be deleted: it says which it is.
            let [old, new] = &names[..] else {
                panic!("{names:?}")
            };
            let (old, new) = if new == "notes.txt" {
                (old, new)
            } else {
                (new, old)
            };
            assert_eq!(new, "notes.txt");
            assert_eq!(s.cat(old).await, b"old");
            assert_eq!(done.notes, [Note::SetAside(join(&s.dir, old))]);
        } else {
            assert_eq!(names, ["notes.txt"]);
            assert!(done.notes.is_empty(), "{:?}", done.notes);
        }
    }
    s.done().await;
}

/// What has the name of a file to copy and is a folder stays, with all it
/// holds, on the server and here.
#[cfg(unix)]
#[tokio::test]
async fn a_file_does_not_take_a_folders_place() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "folder-there").await;
    s.sh("mkdir notes && printf keep > notes/keep && printf file > file")
        .await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("notes");
    std::fs::write(&file, b"new").unwrap();
    let notes = join(&s.dir, "notes");
    for no_posix_rename in [false, true] {
        let faults = Faults {
            no_posix_rename,
            ..Faults::default()
        };
        let through = faulty(&s.ssh, faults).await;
        let (t, l) = (transfers(), link(&through.remote));
        let up = Direction::Upload;
        let failed = copy(&t, &l, up, path_str(&file), &s.dir, OnConflict::Replace).await;
        assert_eq!(
            (failed.state, failed.error),
            (JobState::Failed, Some(Error::Exists(notes.clone())))
        );
        // Nor by a rename that would replace.
        let file = join(&s.dir, "file");
        assert!(through.remote.rename(&file, &notes, true).await.is_err());
        assert_eq!(names(&s).await, ["file", "notes"]);
        assert_eq!(s.cat("notes/keep").await, b"keep");
    }
    let back = tempfile::tempdir().unwrap();
    let there = back.path().join("file");
    std::fs::create_dir(&there).unwrap();
    std::fs::write(there.join("keep"), b"keep").unwrap();
    let (t, l) = (transfers(), link(&s.remote));
    let failed = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "file"),
        path_str(back.path()),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(
        (failed.state, failed.error),
        (JobState::Failed, Some(Error::Exists(path_str(&there))))
    );
    assert_eq!(std::fs::read(there.join("keep")).unwrap(), b"keep");
    assert_eq!(std::fs::read_dir(back.path()).unwrap().count(), 1);
    // One that is newer is left there for being so, and the rest is copied.
    s.sh("mkdir tree && printf file > tree/build && printf other > tree/other")
        .await;
    s.sh("touch -d 2020-01-01 tree/build").await;
    let build = back.path().join("tree/build");
    std::fs::create_dir_all(&build).unwrap();
    std::fs::write(build.join("keep"), b"keep").unwrap();
    let newer = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(back.path()),
        OnConflict::Newer,
    )
    .await;
    assert_eq!(newer.state, JobState::Done, "{:?}", newer.error);
    assert_eq!((newer.files_done, newer.skipped), (1, 1));
    assert_eq!(std::fs::read(build.join("keep")).unwrap(), b"keep");
    let other = back.path().join("tree/other");
    assert_eq!(std::fs::read(other).unwrap(), b"other");
    s.done().await;
}

/// Between setting the old file aside and putting the new one there, nothing
/// has the name: a job stopped then does not leave it so.
#[cfg(unix)]
#[tokio::test]
async fn a_pause_between_the_two_renames_loses_nothing() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "between-renames").await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("notes.txt");
    std::fs::write(&file, b"new").unwrap();
    let ours = vaelik_sftp::local::stat(&file).unwrap().unwrap();
    let dest = join(&s.dir, "notes.txt");
    let part = part_path(&dest, &path_str(&file), ours.size, ours.modified);
    for cancel in [false, true] {
        s.sh("printf old > notes.txt").await;
        let (hold, entered, release) = Hold::rename(part.clone());
        let faults = Faults {
            no_posix_rename: true,
            hold: Some(hold),
            ..Faults::default()
        };
        let through = faulty(&s.ssh, faults).await;
        let t = transfers();
        let id = t.add(
            link(&through.remote),
            Request::one(
                Direction::Upload,
                path_str(&file),
                s.dir.clone(),
                OnConflict::Replace,
            ),
        );
        let came = tokio::time::timeout(Duration::from_secs(10), entered);
        came.await.unwrap().unwrap();
        assert!(s.entry("notes.txt").await.is_none(), "it is set aside");
        if cancel {
            t.cancel(id);
        } else {
            t.pause(id);
        }
        release.send(()).unwrap();
        let wanted = vec!["notes.txt".to_owned()];
        assert_eq!(in_time(&wanted, async || names(&s).await).await, wanted);
        assert_eq!(s.cat("notes.txt").await, b"new");
    }
    s.done().await;
}

/// Where the server does not tell upper from lower case, a name can change
/// only that; where it does, two such names are two files.
#[cfg(unix)]
#[tokio::test]
async fn a_servers_name_can_change_only_its_case() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "case").await;
    // Alike but for their names.
    s.sh("touch -d 2020-01-01 readme.md README.md").await;
    let (from, to) = (join(&s.dir, "readme.md"), join(&s.dir, "README.md"));
    assert_eq!(
        s.remote.rename(&from, &to, false).await,
        Err(Error::Exists(to))
    );
    assert_eq!(names(&s).await, ["README.md", "readme.md"]);
    let Some(fat) = fat("case").await else { return };
    std::fs::write(fat.here.join("readme.md"), b"text").unwrap();
    std::fs::create_dir(fat.here.join("folder")).unwrap();
    for (from, to) in [("readme.md", "README.md"), ("folder", "Folder")] {
        let at = |name| join(&fat.there, name);
        let renamed = s.remote.rename(&at(from), &at(to), false).await;
        assert_eq!(renamed, Ok(None), "{from}");
    }
    let list = s.remote.list(&fat.there).await.unwrap();
    let mut names: Vec<_> = list.into_iter().map(|e| e.name).collect();
    names.sort();
    assert_eq!(names, ["Folder", "README.md"]);
    s.done().await;
}

/// A server that refuses to change permissions and dates (some
/// devices, gateways to other storage) takes files and folders all the same.
#[cfg(unix)]
#[tokio::test]
async fn a_server_that_refuses_setstat_takes_files_and_folders() {
    let _ = servers!();
    // "Permission denied" and "operation unsupported".
    for (name, status) in [("setstat-denied", 3), ("setstat-unsupported", 8)] {
        let faults = Faults {
            setstat: SetStat::Refuse(status),
            ..Faults::default()
        };
        let (modes, noted) = copied_up_through(name, faults).await;
        assert_eq!(modes, [Some(0o755); 2], "not left private for good");
        assert_eq!(noted, [true; 2]);
    }
}

/// One that takes no folder away either: they cannot be made again with
/// their permissions, and are as good without them.
#[cfg(unix)]
#[tokio::test]
async fn a_server_that_refuses_setstat_and_rmdir_takes_folders() {
    let _ = servers!();
    let faults = Faults {
        setstat: SetStat::Refuse(3),
        refuse_rmdir: true,
        ..Faults::default()
    };
    let (modes, noted) = copied_up_through("rmdir-denied", faults).await;
    assert_eq!(modes, [Some(0o700); 2]);
    assert_eq!(noted, [true; 2]);
}

/// A folder is made again where its permissions cannot be changed: a job
/// that stops after it was taken away, and before, makes it when it goes on.
#[cfg(unix)]
#[tokio::test]
async fn a_folder_taken_away_to_make_it_again_is_made_on_resume() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "folder-again").await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 2, 8);
    let faults = Faults {
        setstat: SetStat::Refuse(3),
        fail_mkdir_after_rmdir: true,
        ..Faults::default()
    };
    let through = faulty(&s.ssh, faults).await;
    let t = transfers();
    let id = t.add(
        link(&through.remote),
        Request::one(
            Direction::Upload,
            path_str(&tree),
            s.dir.clone(),
            OnConflict::Replace,
        ),
    );
    let failed = t.wait(id).await.unwrap();
    assert_eq!(failed.state, JobState::Failed, "{:?}", failed.error);
    assert!(s.entry("tree").await.is_none());
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    for (rel, data) in &files {
        assert_eq!(&s.cat(&format!("tree/{rel}")).await, data, "{rel}");
    }
    assert_eq!(s.entry("tree").await.unwrap().mode, Some(0o755));
    s.done().await;
}

/// And one that says it did, and did not. It is seen on a folder, which is
/// asked: it stays private. What a file alone kept is not looked at.
#[cfg(unix)]
#[tokio::test]
async fn a_server_that_ignores_setstat_takes_files_and_folders() {
    let _ = servers!();
    let faults = Faults {
        setstat: SetStat::Ignore,
        ..Faults::default()
    };
    let (modes, noted) = copied_up_through("setstat-ignored", faults).await;
    assert_eq!(modes, [Some(0o700); 2]);
    assert_eq!(noted, [true, false]);
}

/// And one that does not say what permissions its files have.
#[cfg(unix)]
#[tokio::test]
async fn a_server_that_hides_modes_takes_files_and_folders() {
    let _ = servers!();
    let faults = Faults {
        hide_modes: true,
        ..Faults::default()
    };
    let (modes, noted) = copied_up_through("modes-hidden", faults).await;
    assert_eq!(modes, [Some(0o755); 2], "not left private for good");
    assert_eq!(noted, [true, false]);
}

/// The same for real: the server's folder is on a FAT disk.
#[cfg(unix)]
#[tokio::test]
async fn uploads_to_a_disk_without_modes() {
    let fx = servers!();
    let Some(fat) = fat("up").await else { return };
    let s = server(&fx, OPENSSH, "fat-up").await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 2, 8);
    let alone = local.path().join("alone.txt");
    std::fs::write(&alone, b"by itself").unwrap();
    let (t, l) = (transfers(), link(&s.remote));
    let mut ended = Vec::new();
    for source in [&tree, &alone] {
        let up = copy(
            &t,
            &l,
            Direction::Upload,
            path_str(source),
            &fat.there,
            OnConflict::Replace,
        )
        .await;
        let noted = not_kept(&up, &fat.there);
        ended.push((up.state, up.uncopied, noted, up.error));
    }
    let well = (JobState::Done, 0, true, None);
    assert_eq!(ended, [well.clone(), well]);
    same_files(&fat.here.join("tree"), &files);
    assert_eq!(
        std::fs::read(fat.here.join("alone.txt")).unwrap(),
        b"by itself"
    );
    assert!(local_parts(&fat.here).is_empty());
    s.done().await;
}

/// A download to a FAT disk of this machine's ends, with a private
/// file in it too, and goes on after a pause from what it had.
#[cfg(unix)]
#[tokio::test]
async fn downloads_to_a_disk_without_modes() {
    let fx = servers!();
    let Some(fat) = fat("down").await else { return };
    let s = server(&fx, OPENSSH, "fat-down").await;
    s.sh(
        "mkdir -p tree/sub && printf open > tree/sub/open && printf private > tree/private \
         && chmod 600 tree/private",
    )
    .await;
    let (t, l) = (transfers(), link(&s.remote));
    let down = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(&fat.here),
        OnConflict::Replace,
    )
    .await;
    assert_eq!(
        std::fs::read(fat.here.join("tree/private")).ok().as_deref(),
        Some(&b"private"[..]),
        "{:?}",
        down.error
    );
    assert_eq!(down.state, JobState::Done, "{:?}", down.error);
    assert_eq!((down.files_done, down.uncopied), (2, 0));
    assert!(not_kept(&down, &path_str(&fat.here)));

    let big = pattern(24 << 20, 5);
    let source = join(&s.dir, "big.bin");
    s.remote.write_all(&source, &big, 0o600).await.unwrap();
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let id = t.add(
        link(&remote),
        Request::one(
            Direction::Download,
            source,
            path_str(&fat.here),
            OnConflict::Replace,
        ),
    );
    until_bytes(&t, id, 4 << 20).await;
    t.pause(id);
    // The writes under way when it paused still land in the part.
    let (part, _) = at_rest(async || {
        let part = fat.here.join(&local_parts(&fat.here)[0]);
        let size = std::fs::metadata(&part).unwrap().len();
        (part, size)
    })
    .await;
    // Only a part that is gone on from keeps this.
    let mut file = std::fs::File::options().write(true).open(&part).unwrap();
    std::io::Write::write_all(&mut file, &[0u8; 1024]).unwrap();
    drop(file);
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    let got = std::fs::read(fat.here.join("big.bin")).unwrap();
    assert_eq!(got.len(), big.len());
    assert!(got[..1024] == [0u8; 1024], "went on from the part");
    assert!(got[1024..] == big[1024..]);
    assert!(not_kept(&done, &path_str(&fat.here)));
    s.done().await;
}

/// A download that does not fit says so, and of which file.
#[cfg(unix)]
#[tokio::test]
async fn a_full_disk_is_said_with_its_path() {
    let fx = servers!();
    let Some(fat) = fat("full").await else { return };
    let s = server(&fx, OPENSSH, "fat-full").await;
    s.sh("truncate -s 80M big.bin").await;
    let down = copy(
        &transfers(),
        &link(&s.remote),
        Direction::Download,
        join(&s.dir, "big.bin"),
        path_str(&fat.here),
        OnConflict::Replace,
    )
    .await;
    let full = Error::Full(path_str(&fat.here.join("big.bin")));
    assert_eq!((down.state, down.error), (JobState::Failed, Some(full)));
    s.done().await;
}

/// In a folder of a group's, what is copied is the group's too, at
/// every depth, and private until it is whole.
#[cfg(unix)]
#[tokio::test]
async fn new_folders_keep_the_group_of_a_setgid_parent() {
    let fx = servers!();
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    std::fs::create_dir_all(tree.join("sub")).unwrap();
    std::fs::write(tree.join("sub/file"), b"file").unwrap();
    for dir in [tree.clone(), tree.join("sub")] {
        set_mode(&dir, 0o755);
    }
    for port in ALL {
        let s = server(&fx, port, "setgid").await;
        s.sh("mkdir shared && chmod 2775 shared").await;
        let mut parents = vec![join(&s.dir, "shared")];
        // `demo` is in its group, which is not the one of what it makes.
        let team = format!("/srv/team/vk-sftp-{}-{port}", std::process::id());
        let mine = s.remote.owner_ids(&s.dir).await.unwrap();
        if s.remote.lstat("/srv/team").await.unwrap().is_some() {
            s.remote.mkdir(&team).await.unwrap();
            assert_ne!(s.remote.owner_ids(&team).await.unwrap(), mine);
            parents.push(team.clone());
        } else {
            assert_eq!(port, DROPBEAR);
        }
        for parent in parents {
            let at = |rel: &str| join(&parent, rel);
            let (hold, came, go) = Hold::mkdir(at("tree/sub"));
            let through = faulty(
                &s.ssh,
                Faults {
                    hold: Some(hold),
                    ..Faults::default()
                },
            )
            .await;
            let (t, l) = (transfers(), link(&through.remote));
            let request = Request::one(
                Direction::Upload,
                path_str(&tree),
                parent.clone(),
                OnConflict::Replace,
            );
            let id = t.add(l, request);
            came.await.unwrap();
            let mode = async |rel: &str| s.remote.lstat(&at(rel)).await.unwrap().unwrap().mode;
            assert_eq!(mode("tree").await, Some(0o2700), "port {port}: {parent}");
            go.send(()).unwrap();
            let up = t.wait(id).await.unwrap();
            assert_eq!(up.state, JobState::Done, "port {port}: {:?}", up.error);
            assert_eq!(up.notes, []);
            let group = async |rel: &str| {
                let ids = s.remote.owner_ids(&at(rel)).await.unwrap();
                ids.unwrap().1
            };
            for rel in ["tree", "tree/sub"] {
                assert_eq!(mode(rel).await, Some(0o2755), "port {port}: {parent} {rel}");
                assert_eq!(group(rel).await, group("").await, "port {port}: {rel}");
            }
            assert_eq!(group("tree/sub/file").await, group("").await);
        }
        s.remote.remove(&team).await.unwrap();
        s.done().await;
    }
}

/// A server may answer the writes after one it has not, and then the
/// connection drops: the part is long, with a hole. Going on writes it, in
/// the same job and in a new one that only finds the part.
#[cfg(unix)]
#[tokio::test]
async fn a_hole_left_by_a_cut_is_written() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "hole").await;
    let local = tempfile::tempdir().unwrap();
    let data = pattern(48 << 20, 11);
    for again in ["resumed", "anew"] {
        let file = local.path().join(again);
        std::fs::write(&file, &data).unwrap();
        let through = faulty(
            &s.ssh,
            Faults {
                swallow_write_at: Some(4 << 20),
                ..Faults::default()
            },
        )
        .await;
        let (t, l) = (transfers(), link(&through.remote));
        let request = Request::one(
            Direction::Upload,
            path_str(&file),
            s.dir.clone(),
            OnConflict::Replace,
        );
        let id = t.add(Arc::clone(&l), request.clone());
        until_bytes(&t, id, 30 << 20).await;
        through.cut();
        let failed = t.wait(id).await.unwrap();
        assert_eq!(
            (failed.state, failed.error),
            (JobState::Failed, Some(Error::Lost))
        );
        // What the server had been sent has landed.
        at_rest(async || {
            let part = s.parts("").await.pop().unwrap();
            s.entry(&part).await.unwrap().size
        })
        .await;
        let done = if again == "resumed" {
            l.set(Some(Arc::clone(&s.remote)));
            t.resume(id);
            t.wait(id).await.unwrap()
        } else {
            let t = transfers();
            let id = t.add(link(&s.remote), request);
            t.wait(id).await.unwrap()
        };
        assert_eq!(done.state, JobState::Done, "{:?}", done.error);
        assert!(s.cat(again).await == data, "{again}: the hole is written");
        assert!(s.parts("").await.is_empty());
    }
    s.done().await;
}

/// A server that takes the writes in another order leaves the same file.
#[cfg(unix)]
#[tokio::test]
async fn writes_done_in_another_order_leave_the_same_file() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "reversed").await;
    let local = tempfile::tempdir().unwrap();
    let data = pattern(24 << 20, 13);
    let file = local.path().join("big.bin");
    std::fs::write(&file, &data).unwrap();
    let through = faulty(
        &s.ssh,
        Faults {
            reverse_writes: 8,
            ..Faults::default()
        },
    )
    .await;
    let up = copy(
        &transfers(),
        &link(&through.remote),
        Direction::Upload,
        path_str(&file),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!(up.state, JobState::Done, "{:?}", up.error);
    assert!(s.cat("big.bin").await == data);
    s.done().await;
}

/// DT-7, measured: a folder of many small files on a far server, up and
/// back down, with the requests each file costs. 500 files and 80 ms there
/// and back unless `OW_FILES` and `OW_RTT_MS` say otherwise. It takes
/// minutes, so it runs on its own:
/// `cargo test -p vaelik-sftp --test servers -- --ignored --nocapture`.
#[tokio::test]
#[ignore]
async fn measure_many_small_files_far_away() {
    let fx = servers!();
    let var = |name, default| {
        std::env::var(name)
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(default)
    };
    let (n, rtt) = (var("OW_FILES", 500), var("OW_RTT_MS", 80));
    let s = server(&fx, OPENSSH, "measure").await;
    let far = Far::new(OPENSSH, Duration::from_millis(rtt as u64 / 2)).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 10, n);
    let (t, l) = (transfers(), link(&remote));

    sent.take();
    let started = Instant::now();
    let up = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&tree),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    let (up_time, up_sent) = (started.elapsed(), sent.take());
    assert_eq!(
        (up.state, up.files_done),
        (JobState::Done, n as u32),
        "{up:?}"
    );
    // Again, over what is there: each name is asked about first.
    let mut again = Vec::new();
    for on in [OnConflict::Newer, OnConflict::Replace] {
        let started = Instant::now();
        let job = copy(&t, &l, Direction::Upload, path_str(&tree), &s.dir, on).await;
        assert_eq!(job.state, JobState::Done, "{job:?}");
        again.push((on, started.elapsed(), sent.take()));
    }

    // The same files, chosen one by one, somewhere else.
    s.sh("mkdir flat").await;
    let flat = join(&s.dir, "flat");
    let paths: Vec<String> = (files.iter().map(|(rel, _)| path_str(&tree.join(rel)))).collect();
    let started = Instant::now();
    let work = Work::default();
    let found = vaelik_sftp::conflicts(&remote, Direction::Upload, &paths, &flat, &work).await;
    assert!(found.unwrap().is_empty());
    let (check_time, check_sent) = (started.elapsed(), sent.take());
    let chosen = paths.into_iter().map(|p| (p, OnConflict::Replace));
    let id = t.add(Arc::clone(&l), selection(Direction::Upload, chosen, flat));
    let job = t.wait(id).await.unwrap();
    assert_eq!((job.state, job.files_done), (JobState::Done, n as u32));
    let (chosen_time, chosen_sent) = (started.elapsed() - check_time, sent.take());

    // What a download does first, alone: walk the folder.
    let started = Instant::now();
    let walked = remote.walk(&join(&s.dir, "tree")).await.unwrap().found;
    let (walk_time, walk_sent) = (started.elapsed(), sent.take());
    assert_eq!(
        walked.iter().filter(|(_, e)| e.kind == Kind::File).count(),
        n
    );

    let back = tempfile::tempdir().unwrap();
    let started = Instant::now();
    let down = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(back.path()),
        OnConflict::Replace,
    )
    .await;
    let (down_time, down_sent) = (started.elapsed(), sent.take());
    assert_eq!(
        (down.state, down.files_done),
        (JobState::Done, n as u32),
        "{down:?}"
    );
    same_files(&back.path().join("tree"), &files);

    let mut folders: std::collections::BTreeSet<&str> = files
        .iter()
        .flat_map(|(rel, _)| rel.match_indices('/').map(|(k, _)| &rel[..k]))
        .collect();
    folders.insert("");
    println!(
        "DT-7: {n} files in {} folders, {rtt} ms there and back",
        folders.len()
    );
    println!(
        "  up:   {:.1} s, {}",
        up_time.as_secs_f64(),
        requests(&up_sent, n)
    );
    for (on, time, sent) in &again {
        println!(
            "  up again, {on:?}: {:.1} s, {}",
            time.as_secs_f64(),
            requests(sent, n)
        );
    }
    println!(
        "  chosen one by one: {:.1} s to ask, {}",
        check_time.as_secs_f64(),
        requests(&check_sent, n)
    );
    println!(
        "  and {:.1} s to copy, {}",
        chosen_time.as_secs_f64(),
        requests(&chosen_sent, n)
    );
    println!(
        "  walk: {:.1} s, {}",
        walk_time.as_secs_f64(),
        requests(&walk_sent, n)
    );
    println!(
        "  down: {:.1} s, {}",
        down_time.as_secs_f64(),
        requests(&down_sent, n)
    );
    s.done().await;
}

/// A folder of 50,000 files, 20 ms there and back: its first names come long
/// before the last ones, and whoever leaves it stops the listing.
#[tokio::test]
async fn a_huge_folder_shows_before_it_ends_and_can_be_cancelled() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "huge").await;
    s.sh("mkdir huge && cd huge && seq 1 50000 | xargs touch")
        .await;
    let huge = join(&s.dir, "huge");
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    sent.take();
    let started = Instant::now();
    let (mut first, mut parts, mut names) = (None, 0, Vec::new());
    let work = Work::default();
    let whole = remote.list_batches(&huge, &work, |batch| {
        let Batch::Entries(more) = batch else {
            panic!("there are no links")
        };
        first.get_or_insert_with(|| started.elapsed());
        parts += 1;
        names.extend(more.into_iter().map(|e| e.name.parse::<u32>().unwrap()));
        true
    });
    whole.await.unwrap();
    let (first, all) = (first.unwrap(), started.elapsed());
    measured(&format!(
        "50,000 entries at 20 ms: first rows in {first:?}, all in {all:?} and {parts} parts, {}",
        requests(&sent.take(), names.len())
    ));
    assert!(first < all / 4, "{first:?} of {all:?}");
    names.sort_unstable();
    assert!(names.into_iter().eq(1..=50_000), "each name, and once");

    // Left as soon as it shows: it stops with the answers on their way, and
    // the folder is closed. The next thing asked does not wait for it.
    for by_hand in [true, false] {
        let work = Work::default();
        let mut got = 0;
        let left = remote.list_batches(&huge, &work, |batch| {
            if let Batch::Entries(more) = batch {
                got += more.len();
            }
            if by_hand {
                work.cancel();
            }
            by_hand
        });
        assert_eq!(left.await, Err(Error::Cancelled));
        assert!((1..50_000).contains(&got), "{got}");
        let started = Instant::now();
        assert!(remote.stat(&huge).await.unwrap().is_some());
        assert!(started.elapsed() < all / 4);
        let sent = at_rest(async || sent.0.lock().unwrap().clone()).await;
        let of = |kind: u8| sent.get(&kind).copied().unwrap_or(0);
        assert_eq!(of(11), of(4), "every folder opened is closed");
        assert!(of(12) < 50, "{}", requests(&sent, got));
    }
    s.sh("rm -rf huge").await;
    s.done().await;
}

/// The names of a folder do not wait for where its links lead, which comes
/// after them; and what it says in the end is what [`Remote::list`] says.
#[tokio::test]
async fn links_come_after_the_listing_and_at_once() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "links-far").await;
    s.sh(
        "printf hola > a && mkdir sub many && for i in $(seq 1 100); do \
         ln -s ../a many/file$i; ln -s ../sub many/dir$i; ln -s nothing many/broken$i; done",
    )
    .await;
    let many = join(&s.dir, "many");
    let rtt = Duration::from_millis(50);
    let far = Far::new(OPENSSH, rtt / 2).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let mut there = BTreeMap::new();
    let mut listed = None;
    let work = Work::default();
    let whole = remote.list_batches(&many, &work, |batch| {
        let (entries, links) = match batch {
            Batch::Entries(entries) => (entries, false),
            Batch::Links(links) => (links, true),
        };
        for e in entries {
            assert!(links || (e.link_target.is_none() && !e.link_dir));
            let before = there.insert(e.name.clone(), e);
            assert_eq!(before.is_some(), links);
        }
        if links {
            assert_eq!(there.len(), 300, "all the names before any link");
        } else {
            listed = Some(Instant::now());
        }
        true
    });
    whole.await.unwrap();
    let took = listed.unwrap().elapsed();
    measured(&format!("300 links at 50 ms, followed: {took:?}"));
    let as_before = rtt * 2 * 300 / 16;
    assert!(took < as_before / 2, "{took:?}, it was {as_before:?}");
    assert_eq!(there["file7"].link_target.as_deref(), Some("../a"));
    assert_eq!((there["file7"].size, there["file7"].link_dir), (4, false));
    assert!(there["dir7"].link_dir && !there["broken7"].link_dir);
    let mut list = s.remote.list(&many).await.unwrap();
    list.sort_by(|a, b| a.name.cmp(&b.name));
    assert_eq!(there.into_values().collect::<Vec<_>>(), list);
    s.done().await;
}

/// A folder of 5,000 entries, deleted 20 ms away: it says how far it is, and
/// cancelled it stops there. What a link inside leads to stays.
#[tokio::test]
async fn removing_a_big_folder_counts_and_can_be_cancelled() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "removing").await;
    let make = "mkdir -p outside && touch outside/keep && for a in 0 1 2 3 4 5 6 7 8 9; do \
         for b in 0 1 2 3 4 5 6 7 8 9; do mkdir -p tree/d$a/e$b && \
         (cd tree/d$a/e$b && seq 1 49 | xargs touch); done; done && \
         ln -s ../../../outside tree/d3/e3/link && ln -s ../outside tree/link";
    // The files, the links and the folders, itself too.
    let total: u64 = 4_900 + 2 + 111;
    let tree = join(&s.dir, "tree");
    let rtt = Duration::from_millis(20);
    let far = Far::new(OPENSSH, rtt / 2).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    let remove = |work: &Arc<Work>| {
        let (remote, work, tree) = (Arc::clone(&remote), Arc::clone(work), tree.clone());
        tokio::spawn(async move { remote.remove_all(&[tree], &work).await })
    };

    s.sh(make).await;
    sent.take();
    let work = Arc::new(Work::default());
    let started = Instant::now();
    let removing = remove(&work);
    let mut seen = vec![(0, 0)];
    while !removing.is_finished() {
        seen.push(work.progress());
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    removing.await.unwrap().unwrap();
    let took = started.elapsed();
    measured(&format!(
        "deleting {total} entries at 20 ms: {took:?}, {}",
        requests(&sent.take(), total as usize)
    ));
    assert!(s.entry("tree").await.is_none());
    assert!(s.entry("outside/keep").await.is_some());
    assert_eq!(work.progress(), (total, total));
    assert!(
        seen.windows(2)
            .all(|w| w[0].0 <= w[1].0 && w[0].1 <= w[1].1)
    );
    assert!(seen.iter().any(|&(done, found)| 0 < done && done < found));
    assert!(took < rtt * total as u32 / 4, "{took:?}");

    s.sh(make).await;
    let work = Arc::new(Work::default());
    let removing = remove(&work);
    while work.progress().0 < 1_000 {
        tokio::time::sleep(Duration::from_millis(2)).await;
    }
    work.cancel();
    assert_eq!(removing.await.unwrap(), Err(Error::Cancelled));
    let left = s.ssh.exec(&format!("find {tree} | wc -l")).await.unwrap();
    let left: u64 = left.text().trim().parse().unwrap();
    let (gone, counted) = (total - left, work.progress().0);
    assert!(left > 0, "nothing was left");
    assert!(
        (counted..=counted + 16).contains(&gone),
        "{gone} gone, {counted} counted"
    );
    let sent = at_rest(async || sent.0.lock().unwrap().clone()).await;
    assert_eq!(sent.get(&11), sent.get(&4), "every folder opened is closed");
    s.sh("rm -rf tree").await;
    s.done().await;
}

/// A folder that another took the place of, once its parent was listed, is
/// not opened: a link there would have what it leads to deleted.
#[cfg(unix)]
#[tokio::test]
async fn a_link_that_took_a_folders_place_is_not_followed() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "swapped").await;
    s.sh("mkdir -p tree/sub outside && touch tree/sub/x outside/keep")
        .await;
    let (hold, came, go) = Hold::lstat(join(&s.dir, "tree/sub"));
    let through = faulty(
        &s.ssh,
        Faults {
            hold: Some(hold),
            ..Faults::default()
        },
    )
    .await;
    let (remote, tree) = (Arc::clone(&through.remote), join(&s.dir, "tree"));
    let removing = tokio::spawn(async move { remote.remove(&tree).await });
    (tokio::time::timeout(Duration::from_secs(20), came).await)
        .expect("the folder is looked at before it is opened")
        .unwrap();
    s.sh("mv tree/sub moved && ln -s ../outside tree/sub").await;
    go.send(()).unwrap();
    removing.await.unwrap().unwrap();
    assert!(s.entry("tree").await.is_none());
    assert!(s.entry("outside/keep").await.is_some());
    assert!(s.entry("moved/x").await.is_some());
    s.done().await;
}

/// A name that is not text cannot be asked for, so its folder cannot be
/// deleted: it says so, and which, before it takes anything from there.
#[tokio::test]
async fn a_folder_with_a_name_that_is_not_text_is_not_emptied() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "not-text").await;
    s.sh("mkdir -p bad good && touch bad/keep && touch \"$(printf 'bad/caf\\351')\" && chmod 500 bad")
        .await;
    let bad = join(&s.dir, "bad");
    let named = Err(Error::BadName(join(&bad, "caf\u{fffd}")));
    assert_eq!(s.remote.remove(&bad).await, named);
    assert!(s.entry("bad/keep").await.is_some());
    let changed = s.remote.chmod(&bad, 0o750, true).await;
    assert_eq!(changed.map(|_| ()), named);
    assert_eq!(s.entry("bad").await.unwrap().mode, Some(0o500));
    // One that is text, however it looks, is like any other.
    s.sh("touch \"$(printf 'good/caf\\357\\277\\275')\"").await;
    s.remote.remove(&join(&s.dir, "good")).await.unwrap();
    assert!(s.entry("good").await.is_none());
    s.sh("chmod 700 bad && rm -r bad").await;
    s.done().await;
}

/// Changing the permissions of many files goes many at once; and cancelled,
/// every folder has the ones it had or the ones asked for, not those it is
/// given meanwhile to get in.
#[tokio::test]
async fn a_cancelled_chmod_leaves_no_folder_wider() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "chmod-far").await;
    s.sh("mkdir many && (cd many && seq 1 250 | xargs touch) && \
         for a in 0 1 2 3 4 5; do for b in 0 1 2 3 4 5; do mkdir -p tree/d$a/e$b && \
         (cd tree/d$a/e$b && seq 1 20 | xargs touch); done; done && \
         find tree -depth -type d -exec chmod 500 {} +")
        .await;
    let rtt = Duration::from_millis(20);
    let far = Far::new(OPENSSH, rtt / 2).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    sent.take();
    let started = Instant::now();
    let many = join(&s.dir, "many");
    assert_eq!(remote.chmod(&many, 0o700, true).await.unwrap(), 251);
    let took = started.elapsed();
    measured(&format!(
        "chmod of 250 files at 20 ms: {took:?}, {}",
        requests(&sent.take(), 250)
    ));
    assert!(took < rtt * 250 / 2, "{took:?}");

    let work = Arc::new(Work::default());
    let changing = {
        let (remote, work, tree) = (Arc::clone(&remote), Arc::clone(&work), join(&s.dir, "tree"));
        tokio::spawn(async move { remote.chmod_all(&tree, 0o750, true, false, &work).await })
    };
    while work.progress().0 < 200 {
        tokio::time::sleep(Duration::from_millis(2)).await;
    }
    work.cancel();
    assert_eq!(changing.await.unwrap(), Err(Error::Cancelled));
    let modes = (s.ssh)
        .exec(&format!(
            "cd {} && find tree -type d -printf '%m\\n' | sort | uniq -c",
            s.dir
        ))
        .await
        .unwrap();
    let modes = modes.text();
    let modes: Vec<&str> = (modes.lines())
        .filter_map(|l| l.split_whitespace().last())
        .collect();
    assert_eq!(modes, ["500", "750"], "as they were, or as asked");
    s.sh("chmod -R u+rwX tree").await;
    s.done().await;
}

/// Not every server says where a link leads when asked for the real path. The
/// folder behind one that was chosen ends all the same with the permissions
/// asked for, or, if it could not be done, with those it had.
#[cfg(unix)]
#[tokio::test]
async fn a_chosen_link_to_a_folder_gets_its_mode() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "chmod-link").await;
    s.sh(
        "mkdir -p real/in && touch real/in/run && chmod 755 real/in/run && chmod 500 real/in && \
         chmod 500 real && ln -s real chosen",
    )
    .await;
    let faults = |fail| Faults {
        plain_realpath: true,
        fail_mode_once: fail,
        ..Faults::default()
    };
    let chosen = join(&s.dir, "chosen");
    let modes = async || {
        let modes = "stat -c %a real real/in real/in/run | xargs";
        let out = s.ssh.exec(&format!("cd {} && {modes}", s.dir)).await;
        out.unwrap().text().trim().to_owned()
    };
    let run = Some((join(&chosen, "in/run"), 0o740));
    let through = faulty(&s.ssh, faults(run)).await;
    let failed = through.remote.chmod(&chosen, 0o740, true).await;
    assert!(failed.is_err());
    assert_eq!(modes().await, "500 500 755", "as they were");
    let through = faulty(&s.ssh, faults(None)).await;
    let changed = through.remote.chmod(&chosen, 0o740, true).await;
    assert_eq!(changed, Ok(3));
    assert_eq!(modes().await, "740 740 740");
    let is_link = s.entry("chosen").await.unwrap().kind == Kind::Link;
    assert!(is_link);
    s.done().await;
}

/// `paths` in one request, with what to do about each.
fn selection(
    direction: Direction,
    paths: impl IntoIterator<Item = (String, OnConflict)>,
    dest_dir: impl Into<String>,
) -> Request {
    let source = |(path, on_conflict)| Source { path, on_conflict };
    Request {
        direction,
        sources: paths.into_iter().map(source).collect(),
        dest_dir: dest_dir.into(),
        interactive: false,
    }
}

/// UI-130: what was chosen together is one job. It keeps the answer given for
/// each thing, and what is wrong with one does not stop the rest.
#[tokio::test]
async fn many_sources_are_one_job() {
    use OnConflict::{KeepBoth, Newer, Replace, Skip};
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "many-sources").await;
        let (local, back) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let here = |name: &str| local.path().join(name);
        let mut names: Vec<String> = (0..40).map(|n| format!("f{n:02}.txt")).collect();
        let mut files = Vec::new();
        for (n, name) in names.iter().enumerate() {
            let data = pattern(n * 997, n as u8);
            std::fs::write(here(name), &data).unwrap();
            files.push((name.clone(), data));
        }
        for dir in ["d1", "d2"] {
            let inside = small_files(&here(dir), 2, 6).into_iter();
            files.extend(inside.map(|(rel, data)| (format!("{dir}/{rel}"), data)));
            names.push(dir.to_owned());
        }
        let (t, l) = (transfers(), link(&s.remote));

        names.insert(7, "gone".into());
        let paths: Vec<String> = names.iter().map(|n| path_str(&here(n))).collect();
        let all = paths.iter().map(|p| (p.clone(), Replace));
        let id = t.add(Arc::clone(&l), selection(Direction::Upload, all, &s.dir));
        let up = t.wait(id).await.unwrap();
        assert_eq!(up.state, JobState::Done, "port {port}: {:?}", up.error);
        assert_eq!((t.jobs().len(), up.sources, up.is_dir), (1, 43, false));
        assert_eq!((up.files, up.files_done, up.skipped), (52, 52, 0));
        assert_eq!(up.uncopied_why, [Error::NotFound(paths[7].clone())]);
        assert_eq!(up.done, up.total);

        // They are all there now, and are asked about in their order.
        let work = Work::default();
        let there =
            vaelik_sftp::conflicts(&s.remote, Direction::Upload, &paths, &s.dir, &work).await;
        let there: Vec<String> = there.unwrap().into_iter().map(|c| c.source).collect();
        names.remove(7);
        let mut paths = paths;
        paths.remove(7);
        assert_eq!((there, work.progress()), (paths.clone(), (43, 43)));

        s.sh("printf hidden > secret && chmod 000 secret").await;
        let mut there: Vec<_> = names.iter().map(|n| (join(&s.dir, n), Replace)).collect();
        there.insert(3, (join(&s.dir, "secret"), Replace));
        let id = t.add(
            Arc::clone(&l),
            selection(Direction::Download, there, path_str(back.path())),
        );
        let down = t.wait(id).await.unwrap();
        assert_eq!(down.state, JobState::Done, "port {port}: {:?}", down.error);
        assert_eq!((down.sources, down.files, down.files_done), (43, 53, 52));
        assert_eq!(
            down.uncopied_why,
            [Error::Denied(join(&s.dir, "secret"))],
            "port {port}"
        );
        same_files(back.path(), &files);
        assert!(local_parts(back.path()).is_empty());

        // Each with its own answer.
        for name in ["f00", "f01", "f02", "f03", "f04", "d1/new", "d2/new"] {
            let extension = if name.starts_with('f') { ".txt" } else { "" };
            std::fs::write(here(&format!("{name}{extension}")), name).unwrap();
        }
        let dated = |name: &str, secs| {
            let file = std::fs::File::options().write(true).open(here(name));
            let date = std::time::UNIX_EPOCH + Duration::from_secs(secs);
            file.unwrap().set_modified(date).unwrap();
        };
        dated("f02.txt", 4_000_000_000);
        dated("f03.txt", 1_000_000_000);
        let answers = [
            ("f00.txt", Replace),
            ("f01.txt", Skip),
            ("f02.txt", Newer),
            ("f03.txt", Newer),
            ("f04.txt", KeepBoth),
            ("d1", Skip),
            ("d2", KeepBoth),
        ];
        let answers = answers.map(|(name, on)| (path_str(&here(name)), on));
        let id = t.add(
            Arc::clone(&l),
            selection(Direction::Upload, answers, &s.dir),
        );
        let mixed = t.wait(id).await.unwrap();
        assert_eq!(mixed.state, JobState::Done, "{:?}", mixed.error);
        assert_eq!(
            (mixed.files, mixed.files_done, mixed.skipped),
            (19, 10, 9),
            "port {port}"
        );
        for (name, holds) in [
            ("f00.txt", "f00"),
            ("f02.txt", "f02"),
            ("f04 (1).txt", "f04"),
            ("d2 (1)/new", "d2/new"),
        ] {
            assert_eq!(s.cat(name).await, holds.as_bytes(), "port {port}: {name}");
        }
        for (name, data) in &files {
            if ["f01.txt", "f03.txt", "f04.txt"].contains(&name.as_str()) {
                assert_eq!(&s.cat(name).await, data, "port {port}: {name}");
            }
        }
        for name in ["d1/new", "d2/new"] {
            assert!(s.entry(name).await.is_none(), "port {port}: {name}");
        }
        assert!(s.parts_below("").await.is_empty());
        s.sh("chmod 600 secret").await;
        s.done().await;
    }
}

/// SF-5: that two folders are chosen together does not let a link in one lead
/// to the other, as it would not if they were copied one by one.
#[cfg(unix)]
#[tokio::test]
async fn links_between_selected_folders_stay_outside() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "between").await;
    let local = tempfile::tempdir().unwrap();
    let here = |name: &str| local.path().join(name);
    for dir in ["a", "b"] {
        std::fs::create_dir(here(dir)).unwrap();
    }
    std::fs::write(here("a/own"), b"own").unwrap();
    std::fs::write(here("b/x"), b"x").unwrap();
    std::os::unix::fs::symlink("../b/x", here("a/l")).unwrap();
    std::os::unix::fs::symlink("own", here("a/inside")).unwrap();
    let (t, l) = (transfers(), link(&s.remote));
    let both = ["a", "b"].map(|dir| (path_str(&here(dir)), OnConflict::Replace));
    let id = t.add(l, selection(Direction::Upload, both, &s.dir));
    let up = t.wait(id).await.unwrap();
    assert_eq!(up.state, JobState::Done, "{:?}", up.error);
    assert_eq!((up.files, up.files_done), (3, 3));
    assert_eq!(up.uncopied_why, [Error::Outside(path_str(&here("a/l")))]);
    assert_eq!(s.cat("a/inside").await, b"own");
    assert_eq!(s.cat("b/x").await, b"x");
    s.done().await;
}

/// DT-132: 300 files chosen one by one, 20 ms there and back, take about what
/// their folder does; and to know which are there already, all are asked for
/// at once.
#[tokio::test]
async fn a_selection_costs_about_what_its_folder_does() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "selection").await;
    let far = Far::new(OPENSSH, Duration::from_millis(10)).await;
    let sent = Sent::default();
    let (_ssh, remote) = far.remote(&fx, &sent).await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    std::fs::create_dir(&tree).unwrap();
    let sources: Vec<String> = (0..300)
        .map(|i| {
            let path = tree.join(format!("f{i:04}.txt"));
            std::fs::write(&path, pattern(100 + i * 7, i as u8)).unwrap();
            path_str(&path)
        })
        .collect();
    let (t, l) = (transfers(), link(&remote));
    let all = |sent: &BTreeMap<u8, u64>| sent.values().sum::<u64>();
    sent.take();
    let started = Instant::now();
    let folder = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&tree),
        &s.dir,
        OnConflict::Replace,
    )
    .await;
    assert_eq!(folder.state, JobState::Done, "{:?}", folder.error);
    let (folder, asked) = (started.elapsed(), sent.take());
    measured(&format!(
        "300 files at 20 ms, as a folder: {folder:?}, {}",
        requests(&asked, 300)
    ));

    s.sh("mkdir flat").await;
    let flat = join(&s.dir, "flat");
    let started = Instant::now();
    for _ in 0..10 {
        assert!(remote.stat(&flat).await.unwrap().is_some());
    }
    let one = started.elapsed() / 10;
    sent.take();
    let started = Instant::now();
    let work = Work::default();
    let found = vaelik_sftp::conflicts(&remote, Direction::Upload, &sources, &flat, &work);
    assert!(found.await.unwrap().is_empty());
    let check = started.elapsed();
    measured(&format!(
        "300 files at 20 ms, asking what is there: {check:?}, {}",
        requests(&sent.take(), 300)
    ));
    assert!(check < one * 300 / 8, "{check:?}, and one takes {one:?}");
    // Stopped, it says so: never that nothing is there.
    let work = Work::default();
    let found = vaelik_sftp::conflicts(&remote, Direction::Upload, &sources, &flat, &work);
    let stop = async {
        while work.progress().0 == 0 {
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
        work.cancel();
    };
    let (found, ()) = tokio::join!(found, stop);
    assert_eq!(found, Err(Error::Cancelled));
    assert!(work.progress().0 < 300);
    at_rest(async || sent.0.lock().unwrap().clone()).await;
    assert!(all(&sent.take()) < 300);

    let started = Instant::now();
    let chosen = sources.iter().map(|p| (p.clone(), OnConflict::Replace));
    let id = t.add(
        Arc::clone(&l),
        selection(Direction::Upload, chosen, flat.clone()),
    );
    let chosen = t.wait(id).await.unwrap();
    assert_eq!((chosen.state, chosen.files_done), (JobState::Done, 300));
    let (chosen, asked_more) = (started.elapsed(), sent.take());
    measured(&format!(
        "300 files at 20 ms, chosen one by one: {chosen:?}, {}",
        requests(&asked_more, 300)
    ));
    assert!(chosen < folder * 2, "{chosen:?}, and the folder {folder:?}");
    // What has the name, and the part an earlier copy left.
    let extra = all(&asked_more).saturating_sub(all(&asked));
    assert!(extra <= 2 * 300, "{extra} more requests");
    s.done().await;
}

/// A folder copied again while it is being copied may have changed: what the
/// first copy had already sent goes again, and so does what came since.
#[tokio::test]
async fn a_folder_copied_again_takes_what_changed() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "again").await;
    s.sh("mkdir dist && echo before > dist/a.js").await;
    let local = tempfile::tempdir().unwrap();
    let dist = local.path().join("dist");
    std::fs::create_dir(&dist).unwrap();
    // As a build does: another file with its name.
    let put = |name: &str, data: &[u8]| {
        let new = local.path().join("new");
        std::fs::write(&new, data).unwrap();
        std::fs::rename(&new, dist.join(name)).unwrap();
    };
    let big = [pattern(12 << 20, 1), pattern(5 << 20, 2)];
    put("a.js", b"first");
    put("z.bin", &big[0]);
    let far = Far::slow(OPENSSH, Duration::from_millis(5), 4 << 20).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let (t, l) = (transfers(), link(&remote));
    let add = || {
        let (dist, dest) = (path_str(&dist), s.dir.clone());
        let request = Request::one(Direction::Upload, dist, dest, OnConflict::Replace);
        t.add(Arc::clone(&l), request)
    };
    let first = add();
    until(&t, first, 1).await;
    assert_eq!(view(&t, first).state, JobState::Running);
    put("a.js", b"second");
    put("b.js", b"new");
    put("z.bin", &big[1]);
    let second = add();
    for id in [first, second] {
        let done = t.wait(id).await.unwrap();
        assert_eq!((done.state, done.uncopied), (JobState::Done, 0), "{done:?}");
    }
    assert_eq!(s.cat("dist/a.js").await, b"second");
    assert_eq!(s.cat("dist/b.js").await, b"new");
    assert!(s.cat("dist/z.bin").await == big[1], "the old one was left");
    assert!(s.parts_below("dist").await.is_empty());
    s.done().await;
}

/// Of several things chosen, one that finds a folder where a file of it goes,
/// or that is something else by the time its turn comes, does not stop the
/// rest.
#[tokio::test]
async fn one_that_cannot_be_put_there_does_not_stop_the_rest() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "not-there").await;
    let local = tempfile::tempdir().unwrap();
    for (name, data) in [("a/x", "ax"), ("a/y", "ay"), ("b/x", "bx")] {
        let path = local.path().join(name);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, data).unwrap();
    }
    s.sh("mkdir -p to/a/x").await;
    let (t, l) = (transfers(), link(&s.remote));
    let replaced = |paths: Vec<String>| paths.into_iter().map(|p| (p, OnConflict::Replace));
    let folders = replaced(vec![
        path_str(&local.path().join("a")),
        path_str(&local.path().join("b")),
    ]);
    let to = join(&s.dir, "to");
    let id = t.add(
        Arc::clone(&l),
        selection(Direction::Upload, folders, to.clone()),
    );
    let done = t.wait(id).await.unwrap();
    assert_eq!((done.state, done.files_done), (JobState::Done, 2));
    assert_eq!(done.uncopied_why, [Error::Exists(join(&to, "a/x"))]);
    assert_eq!(s.cat("to/a/y").await, b"ay");
    assert_eq!(s.cat("to/b/x").await, b"bx");

    // Down: one is a folder by the time it is opened.
    s.sh(
        "mkdir from && truncate -s 16M from/big && echo two > from/two && echo three > from/three",
    )
    .await;
    let far = Far::slow(OPENSSH, Duration::from_millis(5), 4 << 20).await;
    let (_ssh, remote) = far.remote(&fx, &Sent::default()).await;
    let from = |name: &str| join(&s.dir, &format!("from/{name}"));
    let files = replaced(["big", "two", "three"].map(from).into());
    let here = local.path().join("here");
    std::fs::create_dir(&here).unwrap();
    let id = t.add(
        link(&remote),
        selection(Direction::Download, files, path_str(&here)),
    );
    // It goes alone at first.
    until_bytes(&t, id, 1).await;
    t.pause(id);
    assert_eq!(view(&t, id).files_done, 0);
    s.sh("rm from/two && mkdir from/two").await;
    t.resume(id);
    let done = t.wait(id).await.unwrap();
    assert_eq!((done.state, done.files_done), (JobState::Done, 2));
    assert_eq!(done.uncopied_why, [Error::Changed(from("two"))]);
    assert_eq!(std::fs::read(here.join("three")).unwrap(), b"three\n");
    s.done().await;
}

/// What is chosen together does not stop at a folder that takes nothing new,
/// be it the one it goes in or one that a link leads to, up or down.
#[cfg(unix)]
#[tokio::test]
async fn a_shut_folder_does_not_stop_the_rest_of_a_selection() {
    let fx = servers!();
    for port in ALL {
        let s = server(&fx, port, "shut-folder").await;
        let local = tempfile::tempdir().unwrap();
        let from = local.path().join("from");
        for rel in ["a/x", "a/open/y", "c", "d/w", "e/z"] {
            std::fs::create_dir_all(from.join(rel).parent().unwrap()).unwrap();
            std::fs::write(from.join(rel), rel).unwrap();
        }
        s.sh("mkdir -p to/a/open else shut/in && printf old > else/c \
             && ln -s ../else/c to/c && ln -s ../shut/in to/d \
             && chmod 555 to/a else && chmod 000 shut")
            .await;
        let (t, l) = (transfers(), link(&s.remote));
        let replaced = |paths: Vec<String>| paths.into_iter().map(|p| (p, OnConflict::Replace));
        let chosen = ["a", "c", "d", "e"].map(|name| path_str(&from.join(name)));
        let to = join(&s.dir, "to");
        let id = t.add(
            Arc::clone(&l),
            selection(Direction::Upload, replaced(chosen.into()), to),
        );
        let up = t.wait(id).await.unwrap();
        s.sh("chmod 755 to/a else shut").await;
        assert_eq!(up.state, JobState::Done, "port {port}: {:?}", up.error);
        assert_eq!(
            left_out(&up, &s.dir),
            ["denied else/c", "denied to/a/x", "denied to/d"],
            "port {port}"
        );
        assert_eq!((up.files, up.files_done, up.uncopied), (5, 2, 3));
        assert_eq!(up.done, up.total, "port {port}");
        for (rel, data) in [
            ("to/a/open/y", "a/open/y"),
            ("to/e/z", "e/z"),
            ("else/c", "old"),
        ] {
            assert_eq!(s.cat(rel).await, data.as_bytes(), "port {port}: {rel}");
        }
        assert_eq!(s.files_below("to").await, 2, "port {port}");

        s.sh(
            "mkdir -p far/a/open far/d far/e && printf x > far/a/x && printf y > far/a/open/y \
             && printf w > far/d/w && printf z > far/e/z",
        )
        .await;
        let far = |name: &&str| join(&s.dir, &format!("far/{name}"));
        let chosen = |names: &[&str]| replaced(names.iter().map(far).collect());
        let back = local.path().join("back");
        std::fs::create_dir_all(back.join("a/open")).unwrap();
        std::fs::create_dir_all(back.join("shut/in")).unwrap();
        std::os::unix::fs::symlink("shut/in", back.join("d")).unwrap();
        set_mode(&back.join("a"), 0o555);
        set_mode(&back.join("shut"), 0o000);
        let all = chosen(&["a", "d", "e"]);
        let request = selection(Direction::Download, all, path_str(&back));
        let some = t.wait(t.add(Arc::clone(&l), request)).await.unwrap();
        set_mode(&back.join("a"), 0o755);
        set_mode(&back.join("shut"), 0o755);
        assert_eq!(some.state, JobState::Done, "port {port}: {:?}", some.error);
        assert_eq!(
            left_out(&some, &path_str(&back)),
            ["denied a/x", "denied d"]
        );
        assert_eq!(std::fs::read(back.join("a/open/y")).unwrap(), b"y");
        assert_eq!(std::fs::read(back.join("e/z")).unwrap(), b"z");

        // Where nothing can be put, the job fails, and goes on once it can.
        let closed = local.path().join("closed");
        std::fs::create_dir(&closed).unwrap();
        set_mode(&closed, 0o555);
        let two = chosen(&["a", "e"]);
        let request = selection(Direction::Download, two, path_str(&closed));
        let id = t.add(Arc::clone(&l), request);
        let none = t.wait(id).await.unwrap();
        set_mode(&closed, 0o755);
        assert_eq!((none.state, none.uncopied), (JobState::Failed, 0));
        assert!(matches!(none.error, Some(Error::Denied(_))), "{none:?}");
        t.resume(id);
        let all = t.wait(id).await.unwrap();
        assert_eq!((all.state, all.files_done), (JobState::Done, 3), "{all:?}");
        s.done().await;
    }
}

/// Opens other SFTP sessions on `ssh`, as the app does for the copies.
fn opener(ssh: Session) -> Opener {
    let ssh = Arc::new(ssh);
    Arc::new(move || {
        let ssh = Arc::clone(&ssh);
        Box::pin(async move {
            let stream = (ssh.sftp().await).map_err(|e| Error::Other(e.to_string()))?;
            Remote::open(stream).await
        })
    })
}

/// DT-115: a folder opened while something big is copied over a line of
/// 4 MiB/s does not wait, at each request, for all that the copy has on its
/// way: that goes on another channel of the same connection, and is little
/// while somebody browses.
#[tokio::test]
async fn browsing_does_not_wait_behind_a_big_copy() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "behind").await;
    s.sh("mkdir small to0 to1 && touch small/a small/b && truncate -s 96M there.bin")
        .await;
    let small = join(&s.dir, "small");
    let local = tempfile::tempdir().unwrap();
    let here = local.path().join("here.bin");
    (std::fs::File::create(&here).unwrap())
        .set_len(96 << 20)
        .unwrap();
    for (direction, source) in [
        (Direction::Upload, path_str(&here)),
        (Direction::Download, join(&s.dir, "there.bin")),
    ] {
        let mut took = Vec::new();
        for apart in [false, true] {
            // Each has its own, or it would go on from the part of another.
            let to = format!("to{}", u8::from(apart));
            let dest_dir = match direction {
                Direction::Upload => join(&s.dir, &to),
                Direction::Download => {
                    std::fs::create_dir(local.path().join(&to)).unwrap();
                    path_str(&local.path().join(&to))
                }
            };
            let far = Far::slow(OPENSSH, Duration::from_millis(5), 4 << 20).await;
            let (ssh, browsing) = far.remote(&fx, &Sent::default()).await;
            let l = link(&browsing);
            // Without the opener to hold it, the connection would close.
            let held = if apart {
                l.set_kept(Arc::clone(&browsing), Arc::new(()), opener(ssh));
                None
            } else {
                Some(ssh)
            };
            let listing = async || {
                let started = Instant::now();
                assert_eq!(browsing.list(&small).await.unwrap().len(), 2);
                started.elapsed()
            };
            let alone = listing().await;
            let t = transfers();
            let request = Request::one(direction, source.clone(), dest_dir, OnConflict::Unasked);
            let id = t.add(Arc::clone(&l), request);
            // Until the copy has as much under way as it will have: nobody
            // has browsed for the 8 seconds that this takes.
            until_bytes(&t, id, 32 << 20).await;
            let behind = listing().await;
            let next = listing().await;
            assert_eq!(view(&t, id).state, JobState::Running);
            t.cancel(id);
            far.cut();
            drop(held);
            let channels = if apart { "two channels" } else { "one channel" };
            measured(&format!(
                "listing behind {direction:?}, {channels}: {behind:?}, the next one \
                 {next:?} ({alone:?} with no copy)"
            ));
            took.push(behind);
        }
        assert!(took[1] * 2 < took[0], "{direction:?}: {took:?}");
    }
    s.done().await;
}

/// A copy goes as fast as its line lets it, a narrow one or one to a far
/// server, and not much slower while somebody opens one folder after another.
#[tokio::test]
async fn browsing_leaves_a_copy_its_speed() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "speed").await;
    s.sh("mkdir small && touch small/a small/b && truncate -s 512M there.bin")
        .await;
    let small = join(&s.dir, "small");
    let local = tempfile::tempdir().unwrap();
    let here = local.path().join("here.bin");
    (std::fs::File::create(&here).unwrap())
        .set_len(64 << 20)
        .unwrap();
    // How much is copied before it is measured, and by its end. That from far
    // away takes a while to know how fast it goes.
    for (line, delay, rate, up, down) in [
        (
            "4 MiB/s",
            5,
            Some(4 << 20),
            (4 << 20, 24 << 20),
            (4 << 20, 24 << 20),
        ),
        (
            "100 ms away",
            50,
            None,
            (4 << 20, 48 << 20),
            (128 << 20, 384 << 20),
        ),
    ] {
        for (direction, source, (start, end)) in [
            (Direction::Upload, path_str(&here), up),
            (Direction::Download, join(&s.dir, "there.bin"), down),
        ] {
            let mut speeds = Vec::new();
            for browsed in [false, true] {
                let name = format!("{line} {direction:?} {browsed}").replace(['/', ' '], "-");
                let dest_dir = match direction {
                    Direction::Upload => {
                        s.sh(&format!("mkdir {name}")).await;
                        join(&s.dir, &name)
                    }
                    Direction::Download => {
                        std::fs::create_dir(local.path().join(&name)).unwrap();
                        path_str(&local.path().join(&name))
                    }
                };
                let far = Far::through(OPENSSH, Duration::from_millis(delay), rate).await;
                let (ssh, browsing) = far.remote(&fx, &Sent::default()).await;
                let l = link(&browsing);
                l.set_kept(Arc::clone(&browsing), Arc::new(()), opener(ssh));
                if !browsed {
                    // What was asked to connect is long past.
                    tokio::time::sleep(Duration::from_secs(6)).await;
                }
                let t = transfers();
                let on = OnConflict::Unasked;
                let request = Request::one(direction, source.clone(), dest_dir, on);
                let id = t.add(Arc::clone(&l), request);
                until_bytes(&t, id, start).await;
                let (started, from) = (Instant::now(), view(&t, id).done);
                let look = async {
                    let mut looked = 0;
                    while view(&t, id).done < end && browsed {
                        assert_eq!(browsing.list(&small).await.unwrap().len(), 2);
                        looked += 1;
                        tokio::time::sleep(Duration::from_millis(200)).await;
                    }
                    looked
                };
                let (looked, ()) = tokio::join!(look, until_bytes(&t, id, end));
                let copied = (view(&t, id).done - from) as f64 / (1 << 20) as f64;
                let speed = copied / started.elapsed().as_secs_f64();
                t.cancel(id);
                far.cut();
                measured(&format!(
                    "{direction:?}, {line}: {speed:.2} MiB/s, {looked} folders opened"
                ));
                speeds.push(speed);
            }
            assert!(
                speeds[1] * 2.0 > speeds[0],
                "{direction:?}, {line}: {speeds:?}"
            );
        }
    }
    s.done().await;
}

/// The copies go on the browser's channel if the server gives no other.
#[tokio::test]
async fn a_server_with_one_session_still_copies() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "one-session").await;
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("a.txt");
    std::fs::write(&file, b"a").unwrap();
    let l = Link::new("test");
    let refused: Opener =
        Arc::new(|| Box::pin(async { Err(Error::Other("no more sessions".into())) }));
    l.set_kept(Arc::clone(&s.remote), Arc::new(()), refused);
    let t = transfers();
    let done = copy(
        &t,
        &l,
        Direction::Upload,
        path_str(&file),
        s.dir.clone(),
        OnConflict::Unasked,
    )
    .await;
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    assert_eq!(s.cat("a.txt").await, b"a");
    s.done().await;
}

/// DT-134: with as many copies to a server as may run, and more waiting, one
/// that someone waits for goes past them all.
#[tokio::test]
async fn a_remote_edit_goes_past_two_big_copies() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "edit-past").await;
    s.sh("echo config > edited.conf").await;
    let local = tempfile::tempdir().unwrap();
    let far = Far::slow(OPENSSH, Duration::from_millis(5), 4 << 20).await;
    let (ssh, browsing) = far.remote(&fx, &Sent::default()).await;
    let l = Link::new("test");
    l.set_kept(browsing, Arc::new(()), opener(ssh));
    let t = transfers();
    let big: Vec<u64> = (0..3)
        .map(|n| {
            let file = local.path().join(format!("big{n}"));
            (std::fs::File::create(&file).unwrap())
                .set_len(96 << 20)
                .unwrap();
            let request = Request::one(
                Direction::Upload,
                path_str(&file),
                s.dir.clone(),
                OnConflict::Unasked,
            );
            t.add(Arc::clone(&l), request)
        })
        .collect();
    until_bytes(&t, big[0], 4 << 20).await;
    let states = || {
        big.iter()
            .map(|&id| (view(&t, id).state, view(&t, id).waits))
    };
    let as_before = [
        (JobState::Running, None),
        (JobState::Running, None),
        (JobState::Queued, Some(Wait::Host)),
    ];
    assert!(states().eq(as_before), "{:?}", states().collect::<Vec<_>>());
    let mut request = Request::one(
        Direction::Download,
        join(&s.dir, "edited.conf"),
        path_str(local.path()),
        OnConflict::Replace,
    );
    request.interactive = true;
    let id = t.add(Arc::clone(&l), request);
    assert_eq!(t.wait(id).await.unwrap().state, JobState::Done);
    assert!(states().eq(as_before), "{:?}", states().collect::<Vec<_>>());
    let edited = std::fs::read(local.path().join("edited.conf")).unwrap();
    assert_eq!(edited, b"config\n");
    for id in big {
        t.cancel(id);
    }
    far.cut();
    s.done().await;
}

/// DT-105: what a cut stopped goes on when the connection is back, with
/// nobody's help: not what was paused, nor what someone waited for.
#[tokio::test]
async fn a_lost_copy_goes_on_when_the_link_is_back() {
    let fx = servers!();
    let s = server(&fx, OPENSSH, "goes-on").await;
    let far = Far::new(OPENSSH, Duration::from_millis(5)).await;
    let local = tempfile::tempdir().unwrap();
    let tree = local.path().join("tree");
    let files = small_files(&tree, 6, 300);
    for name in ["paused", "edited"] {
        (std::fs::File::create(local.path().join(name)).unwrap())
            .set_len(256 << 20)
            .unwrap();
    }
    let (t, l) = (transfers(), Link::new("test"));
    let _watch = l.watch();
    let connect = async || {
        let (ssh, remote) = far.remote(&fx, &Sent::default()).await;
        l.set_kept(remote, Arc::new(()), opener(ssh));
        t.link_is_back(&l);
    };
    connect().await;
    let add = |name: &str, interactive| {
        let mut request = Request::one(
            Direction::Upload,
            path_str(&local.path().join(name)),
            s.dir.clone(),
            OnConflict::Unasked,
        );
        request.interactive = interactive;
        t.add(Arc::clone(&l), request)
    };
    let paused = add("paused", false);
    until_bytes(&t, paused, 1).await;
    t.pause(paused);
    let id = add("tree", false);
    // Twice: it goes on as often as it gets further.
    for more in [40, 80] {
        until(&t, id, more).await;
        let edited = add("edited", true);
        until_bytes(&t, edited, 1).await;
        far.cut();
        l.set(None);
        for id in [id, edited] {
            let failed = t.wait(id).await.unwrap();
            assert_eq!(failed.error, Some(Error::Lost));
        }
        assert_eq!(view(&t, id).waits, Some(Wait::Connection));
        assert!(view(&t, id).files_done < 300);
        connect().await;
        assert_eq!(view(&t, edited).state, JobState::Failed);
        assert_eq!(view(&t, edited).waits, None);
        t.cancel(edited);
    }
    let done = t.wait(id).await.unwrap();
    assert_eq!(
        (done.state, done.files_done, done.skipped, done.uncopied),
        (JobState::Done, 300, 0, 0),
        "{:?} {:?}",
        done.error,
        done.uncopied_why
    );
    assert_eq!(done.done, done.total);
    assert_eq!(view(&t, paused).state, JobState::Paused);
    t.cancel(paused);
    assert!(s.parts_below("tree").await.is_empty());
    assert_eq!(s.files_below("tree").await, 300);
    let back = tempfile::tempdir().unwrap();
    let down = copy(
        &t,
        &l,
        Direction::Download,
        join(&s.dir, "tree"),
        path_str(back.path()),
        OnConflict::Unasked,
    )
    .await;
    assert_eq!(down.state, JobState::Done, "{:?}", down.error);
    same_files(&back.path().join("tree"), &files);
    s.done().await;
}
