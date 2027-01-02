//! Connections through `App` against the S2 test servers
//! (`spikes/s2-ssh/servers/up.sh`). Skipped when they are not running,
//! unless `VAELIK_REQUIRE_SERVERS` is set (`make ci`). On Windows, also
//! against the system's own sshd (`system_sshd`, at the end).

#[cfg(unix)]
use std::future::Future;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU16, AtomicU32, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::sync::{Arc, Mutex, OnceLock, Weak};
use std::time::{Duration, Instant};

use vaelik_app::alive::Timing;
use vaelik_app::events::{
    CertProblem, ChangedKey, Connected, Health, KeySource, MoshFallback, NetCause, Persistence,
    PreviousKey, SecurityKeyProblem, Stage, Trust,
};
use vaelik_app::vault::Error as VaultError;
use vaelik_app::vault::proto::{
    Agent, Data, Group, Host, HostKeyPolicy, Identity, ItemId, Jump, Route, Settings, System,
    SystemSource, UseIdentity,
};
use vaelik_app::{Answer, App, Event, EventSink, Failure, Local, PlanError, Prompt, Terminal};
#[cfg(unix)]
use vaelik_ssh::russh::keys::{Algorithm, PrivateKey, agent};
use zeroize::Zeroizing;

const BASTION: u16 = 22100;
/// Its own server, for the test that freezes it.
const FREEZE: u16 = 22101;
/// It lets one session in on each connection.
const ONE_SESSION: u16 = 22102;
// These two tests temporarily replace the same remote file. Other tests only
// read the baseline keys; concurrent installers must not restore over a peer's
// new key (or rename the same .restore file).
static AUTHORIZED_KEYS_INSTALLER: Mutex<()> = Mutex::new(());
// The bastion's tmux sessions are counted: one test at a time makes them.
static BASTION_TMUX: Mutex<()> = Mutex::new(());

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
    let up = || std::net::TcpStream::connect(("127.0.0.1", BASTION)).is_ok();
    (dir.join("id_ed25519").is_file() && up()).then_some(dir)
}

/// Says that this test did nothing, and why: a skipped one counts as passed,
/// and the harness hides what `eprintln` writes. The CI counts these lines
/// (`.github/scripts/count-skipped.sh`); each goes in one write, so that
/// another test's cannot split it.
fn skipped(why: &str) {
    let test = std::thread::current();
    let line = format!("skipped test: {}: {why}\n", test.name().unwrap_or("?"));
    let _ = std::io::stderr().write_all(line.as_bytes());
}

macro_rules! servers {
    () => {
        match fixtures() {
            Some(dir) => dir,
            // `make ci` sets it: there a skipped test would pass untested.
            None if std::env::var_os("VAELIK_REQUIRE_SERVERS").is_some_and(|v| !v.is_empty()) => {
                panic!("S2 servers not running (spikes/s2-ssh/servers/up.sh)")
            }
            None => {
                skipped("S2 servers not running");
                return;
            }
        }
    };
}

/// Records events and answers prompts with `reply`.
struct Ui {
    app: OnceLock<Weak<App>>,
    tx: Mutex<Sender<Event>>,
    reply: Box<dyn Fn(&Prompt) -> Answer + Send + Sync>,
}

impl EventSink for Ui {
    fn send(&self, event: Event) {
        if let Event::Prompt { id, prompt } = &event
            && let Some(app) = self.app.get().and_then(Weak::upgrade)
        {
            app.answer(*id, (self.reply)(prompt));
        }
        let _ = self.tx.lock().unwrap().send(event);
    }
}

struct Fixture {
    app: Arc<App>,
    fx: PathBuf,
    _dir: tempfile::TempDir,
}

fn text(s: &str) -> Answer {
    Answer::Text(vec![Zeroizing::new(s.to_owned())])
}

impl Fixture {
    fn new(fx: PathBuf) -> Self {
        let dir = tempfile::tempdir().unwrap();
        // A home of its own: the tester's keys, agent and known_hosts stay out.
        let local = Local {
            home: dir.path().into(),
            user: "nobody".into(),
            ssh_dir: dir.path().join(".ssh"),
            system_ssh_dir: dir.path().join("etc-ssh"),
            agent: None,
        };
        let app = Arc::new(App::open_as(&dir.path().join("data"), local).unwrap());
        Self { app, fx, _dir: dir }
    }

    fn host(&self, label: &str, address: &str, port: u16, settings: Settings) -> ItemId {
        let settings = Settings {
            port: Some(port),
            agent: Some(Agent::Off),
            ..settings
        };
        self.app
            .vault()
            .create(Data::Host(Host {
                label: label.into(),
                address: address.into(),
                settings,
                ..Host::default()
            }))
            .unwrap()
    }

    fn key(&self, name: &str) -> Option<Vec<String>> {
        Some(vec![self.fx.join(name).display().to_string()])
    }

    fn read(&self, name: &str) -> String {
        std::fs::read_to_string(self.fx.join(name))
            .unwrap()
            .trim()
            .to_owned()
    }

    fn password(&self, user: &str) -> String {
        self.read("passwords")
            .lines()
            .find_map(|l| l.strip_prefix(&format!("{user}=")).map(str::to_owned))
            .unwrap()
    }

    fn connect(
        &self,
        host: ItemId,
        reply: impl Fn(&Prompt) -> Answer + Send + Sync + 'static,
    ) -> (Arc<Terminal>, Receiver<Event>) {
        let term = self.app.terminal(80, 24, 1000);
        let rx = self.reconnect(&term, host, reply);
        (term, rx)
    }

    /// Connects `term` again, as «Reconnect» does.
    fn reconnect(
        &self,
        term: &Arc<Terminal>,
        host: ItemId,
        reply: impl Fn(&Prompt) -> Answer + Send + Sync + 'static,
    ) -> Receiver<Event> {
        self.connect_with(term, host, reply, false)
    }

    /// A new terminal on the tmux session `name`, as the app does when it
    /// opens again.
    fn resume(
        &self,
        host: ItemId,
        name: &str,
    ) -> Result<(Arc<Terminal>, Receiver<Event>), PlanError> {
        let (tx, rx) = channel();
        let ui = Arc::new(Ui {
            app: OnceLock::new(),
            tx: Mutex::new(tx),
            reply: Box::new(|_| Answer::Cancel),
        });
        let _ = ui.app.set(Arc::downgrade(&self.app));
        let term = self.app.terminal(80, 24, 1000);
        self.app.resume_ssh(&term, host, name, ui)?;
        Ok((term, rx))
    }

    fn connect_with(
        &self,
        term: &Arc<Terminal>,
        host: ItemId,
        reply: impl Fn(&Prompt) -> Answer + Send + Sync + 'static,
        reuse: bool,
    ) -> Receiver<Event> {
        let (tx, rx) = channel();
        let ui = Arc::new(Ui {
            app: OnceLock::new(),
            tx: Mutex::new(tx),
            reply: Box::new(reply),
        });
        let _ = ui.app.set(Arc::downgrade(&self.app));
        if reuse {
            self.app.connect_reusing(term, host, ui).unwrap();
        } else {
            self.app.connect(term, host, ui).unwrap();
        }
        rx
    }
}

/// Waits for the outcome: connected, or closed with a failure.
fn outcome(rx: &Receiver<Event>) -> (Result<Connected, Option<Failure>>, Vec<Prompt>) {
    let mut prompts = Vec::new();
    loop {
        match rx
            .recv_timeout(Duration::from_secs(30))
            .expect("no outcome in 30 s")
        {
            Event::Connected(c) => return (Ok(c), prompts),
            Event::Closed { failure, .. } => return (Err(failure), prompts),
            Event::Prompt { prompt, .. } => prompts.push(prompt),
            Event::Stage { .. }
            | Event::Banner { .. }
            | Event::Started { .. }
            | Event::Route { .. }
            | Event::PromptGone { .. }
            | Event::Together { .. }
            | Event::Reconnecting { .. }
            | Event::AwaitingUnlock { .. }
            | Event::Health(_)
            | Event::Hops { .. }
            | Event::HostsChanged { .. }
            | Event::LogChanged
            | Event::MoshUp
            | Event::MoshFallback { .. }
            | Event::Persistent { .. } => {}
        }
    }
}

/// Waits until the session `rx` hears of is over, and its connection with it:
/// what comes next to a host that asks would go over that one.
fn until_gone(rx: &Receiver<Event>) {
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        match rx.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
            Ok(_) => {}
            Err(RecvTimeoutError::Disconnected) => return,
            Err(RecvTimeoutError::Timeout) => panic!("the session goes on"),
        }
    }
}

fn wait_for(term: &Terminal, needle: &str) {
    let deadline = Instant::now() + Duration::from_secs(10);
    while !term.screen_text().contains(needle) {
        assert!(
            Instant::now() < deadline,
            "{needle:?} not on screen:\n{}",
            term.screen_text()
        );
        std::thread::sleep(Duration::from_millis(20));
    }
}

#[test]
fn a_key_learns_the_host_and_runs_a_shell() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            env: Some([("LC_VAELIK".to_owned(), "a2".to_owned())].into()),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, prompts) = outcome(&rx);
    let connected = connected.unwrap();
    assert_eq!(connected.user.as_deref(), Some("demo"));
    assert!(prompts.is_empty());
    assert_eq!(connected.trust, Trust::New);
    assert!(
        connected.post_quantum,
        "OpenSSH 10 negotiates ML-KEM: {}",
        connected.kex
    );
    assert!(
        f.app
            .vault()
            .known_hosts_text()
            .contains("[127.0.0.1]:22100 ssh-")
    );

    term.resize(100, 30);
    term.text("stty size; echo app-$((6*7))\n");
    wait_for(&term, "app-42");
    wait_for(&term, "30 100");
    // The terminal's modes: UTF-8, and ⌫ (DEL) erases.
    term.text("case \"$(stty -a)\" in *' iutf8'*'erase = ^?'*|*'erase = ^?'*' iutf8'*) echo modes-$((2*2));; esac\n");
    wait_for(&term, "modes-4");
    term.text("exit 5\n");
    let closed = loop {
        if let Event::Closed {
            exit_code, failure, ..
        } = rx.recv_timeout(Duration::from_secs(10)).unwrap()
        {
            break (exit_code, failure);
        }
    };
    assert_eq!(closed, (Some(5), None));

    // Known from now on.
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    assert_eq!(outcome(&rx).0.unwrap().trust, Trust::Known);
}

/// CX-116: a shell that is killed did not end by itself, and both servers say
/// so.
#[test]
fn a_killed_shell_says_by_which_signal() {
    let f = Fixture::new(servers!());
    for (label, port) in [("s2-openssh-9.2", 22092), ("dropbear", 22200)] {
        let host = demo_host(&f, label, port, None);
        let (term, rx) = f.connect(host, |_| Answer::Cancel);
        outcome(&rx).0.unwrap();
        term.text("kill -9 $$\n");
        let closed = loop {
            let event = rx.recv_timeout(Duration::from_secs(10)).unwrap();
            if matches!(event, Event::Closed { .. }) {
                break event;
            }
        };
        let killed = Event::Closed {
            exit_code: None,
            signal: Some("KILL".into()),
            failure: None,
        };
        assert_eq!(closed, killed, "{label}");
    }
}

/// Letting go of a connected terminal hangs up: the connection task holds
/// the event sink, so the sink is released when the task ends.
#[test]
fn dropping_the_terminal_hangs_up() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (tx, rx) = channel();
    let ui = Arc::new(Ui {
        app: OnceLock::new(),
        tx: Mutex::new(tx),
        reply: Box::new(|_| Answer::Cancel),
    });
    let term = f.app.terminal(80, 24, 1000);
    f.app.connect(&term, host, ui.clone()).unwrap();
    outcome(&rx).0.unwrap();
    assert!(Arc::strong_count(&ui) > 1);
    drop(term);
    let deadline = Instant::now() + Duration::from_secs(5);
    while Arc::strong_count(&ui) > 1 {
        assert!(
            Instant::now() < deadline,
            "the connection outlived its terminal"
        );
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// The container runtime the servers run on (`up.sh` reads the same).
fn runtime() -> String {
    std::env::var("S2_RUNTIME").unwrap_or_else(|_| "podman".into())
}

/// Drops a bastion connection without a goodbye, like a network that
/// goes away.
fn cut_bastion(term: &Terminal) {
    kill_bastion(&bastion_pid(term));
}

/// The sshd of this connection to the bastion: the parent of its shell.
fn bastion_pid(term: &Terminal) -> String {
    echoed(term, "ppid", "$PPID")
}

/// What the shell of `term` makes of `what`. `tag` tells its line from any
/// other on the screen.
fn echoed(term: &Terminal, tag: &str, what: &str) -> String {
    term.text(&format!("echo {tag}-{what}-end\n"));
    // The output line, not the echo of the command (which has `-end` too).
    wait_for(term, &format!("\n{tag}-"));
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        let screen = term.screen_text();
        if let Some(said) = screen
            .lines()
            .find_map(|l| l.strip_prefix(tag)?.strip_prefix('-')?.strip_suffix("-end"))
        {
            return said.to_owned();
        }
        assert!(Instant::now() < deadline, "the line of {tag}:\n{screen}");
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn kill_bastion(pid: &str) {
    let killed = std::process::Command::new(runtime())
        .args(["exec", "bastion", "kill", "-9", pid])
        .status()
        .unwrap();
    assert!(killed.success());
}

/// A connection that drops is made again, on the same screen.
#[test]
fn a_lost_connection_comes_back() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    cut_bastion(&term);

    let deadline = Instant::now() + Duration::from_secs(20);
    let mut reconnecting = None;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left).expect("no reconnection") {
            Event::Reconnecting {
                attempt, reason, ..
            } => reconnecting = Some((attempt, reason)),
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    }
    let (attempt, reason) = reconnecting.expect("no Reconnecting event");
    assert_eq!(attempt, 1);
    assert!(
        matches!(
            reason,
            Failure::Network {
                cause: NetCause::Lost,
                ..
            }
        ),
        "{reason:?}"
    );
    term.text("echo back-$((6*7))\n");
    wait_for(&term, "back-42");
}

/// Asked to retry with the server still away, it goes on trying: it does
/// not start over as a connection that never was. And with it back, it does
/// not wait for its turn.
#[test]
fn retrying_by_hand_does_not_end_the_reconnection() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    relay.down.store(true, Ordering::SeqCst);
    relay.cut();
    let mut asked = None;
    let deadline = Instant::now() + Duration::from_secs(40);
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left).expect("no reconnection") {
            Event::Reconnecting { attempt: 1, .. } => term.retry_now(),
            Event::Reconnecting { delay_ms, .. } if delay_ms >= 8000 => {
                relay.down.store(false, Ordering::SeqCst);
                asked = Some(Instant::now());
                term.retry_now();
            }
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    }
    let took = asked.expect("it waited").elapsed();
    assert!(took < Duration::from_secs(6), "{took:?}");
}

/// A login has a time limit: the server hangs up while its question is on
/// screen. The answer that comes later was not turned down, and it is asked
/// again.
#[test]
fn a_question_answered_too_late_is_asked_again() {
    let f = Fixture::new(servers!());
    let relay = Arc::new(Relay::to(BASTION));
    let host = password_host(&f, &relay);
    answered_too_late(&f, &relay, host, f.password("demo"));
}

/// The passphrase of a key is asked for with the server waiting too.
#[test]
fn a_passphrase_given_too_late_is_asked_again() {
    let f = Fixture::new(servers!());
    let relay = Arc::new(Relay::to(BASTION));
    let host = f.host(
        "with passphrase",
        "127.0.0.1",
        relay.port,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519_pass"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    answered_too_late(&f, &relay, host, "s2-passphrase".into());
}

/// `host`, through `relay`, asks one thing to log in. After a cut, the
/// answer comes once the server is gone.
fn answered_too_late(f: &Fixture, relay: &Arc<Relay>, host: ItemId, answer: String) {
    let asked = Arc::new(AtomicU32::new(0));
    let (times, through) = (Arc::clone(&asked), Arc::clone(relay));
    let (term, rx) = f.connect(host, move |p| match p {
        Prompt::Password { .. }
        | Prompt::KeyboardInteractive { .. }
        | Prompt::Passphrase { .. } => {
            if times.fetch_add(1, Ordering::SeqCst) == 1 {
                through.cut();
                // The app answers from a thread of its own: meanwhile the
                // connection goes on, and sees that it was cut.
                tokio::task::block_in_place(|| {
                    std::thread::sleep(Duration::from_millis(500));
                });
            }
            text(&answer)
        }
        _ => Answer::Cancel,
    });
    outcome(&rx).0.unwrap();
    relay.cut();
    outcome(&rx).0.unwrap();
    assert_eq!(asked.load(Ordering::SeqCst), 3);
    term.text("echo back-$((6*7))\n");
    wait_for(&term, "back-42");
}

/// The server is off and the bastion in front of it is not: each try logs
/// in to the bastion, and is still one that did not get to the server. An
/// agent with no keys on the way asks nobody anything.
#[test]
fn a_server_that_is_off_behind_a_bastion_is_waited_for() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let bastion = demo_host(&f, "bastion", relay.port, None);
    let target = f.host(
        "target1",
        "target1",
        22,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            route: Some(Route::Jump(vec![Jump::Host(bastion)])),
            ..Settings::default()
        },
    );
    let edit = |id: ItemId, change: &dyn Fn(&mut Settings)| {
        let mut vault = f.app.vault();
        let mut h = vault.host(id).unwrap().clone();
        change(&mut h.settings);
        let rev = vault.get(id).unwrap().rev;
        vault.update(id, rev, Data::Host(h)).unwrap();
    };
    edit(bastion, &|s| {
        s.agent = Some(Agent::Socket("/nobody/here".into()))
    });
    let (term, rx) = f.connect(target, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    // Nothing listens there.
    edit(target, &|s| s.port = Some(2));
    relay.cut();
    loop {
        match rx.recv_timeout(Duration::from_secs(30)).expect("stuck") {
            Event::Reconnecting { attempt, .. } => {
                // More than what a server that is noticed gets.
                if attempt == 12 {
                    edit(target, &|s| s.port = Some(22));
                }
                term.retry_now();
            }
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    }
}

/// A port that goes to a server's, to cut what goes through it at once.
struct Relay {
    port: u16,
    /// While it is set, new connections are dropped at once.
    down: Arc<AtomicBool>,
    through: Arc<Mutex<Vec<std::net::TcpStream>>>,
}

impl Relay {
    fn to(port: u16) -> Self {
        use std::net::{Shutdown, TcpListener, TcpStream};
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let own = listener.local_addr().unwrap().port();
        let through = Arc::new(Mutex::new(Vec::new()));
        let kept = Arc::clone(&through);
        let down = Arc::new(AtomicBool::new(false));
        let is_down = Arc::clone(&down);
        std::thread::spawn(move || {
            while let Ok((near, _)) = listener.accept() {
                if is_down.load(Ordering::SeqCst) {
                    continue;
                }
                let far = TcpStream::connect(("127.0.0.1", port)).unwrap();
                let (near2, far2) = (near.try_clone().unwrap(), far.try_clone().unwrap());
                kept.lock()
                    .unwrap()
                    .extend([near.try_clone().unwrap(), far.try_clone().unwrap()]);
                for (mut from, mut to) in [(near, far), (far2, near2)] {
                    std::thread::spawn(move || {
                        let _ = std::io::copy(&mut from, &mut to);
                        let _ = to.shutdown(Shutdown::Both);
                    });
                }
            }
        });
        Self {
            port: own,
            down,
            through,
        }
    }

    fn cut(&self) {
        for stream in self.through.lock().unwrap().drain(..) {
            let _ = stream.shutdown(std::net::Shutdown::Both);
        }
    }
}

/// Records events, and cuts the connection as the shell is about to open,
/// for as many times as it is told.
struct CutsTheShell {
    relay: Arc<Relay>,
    cuts: AtomicU32,
    tx: Mutex<Sender<Event>>,
}

impl EventSink for CutsTheShell {
    fn send(&self, event: Event) {
        let opening = matches!(
            event,
            Event::Stage {
                stage: Stage::OpeningShell,
                ..
            }
        );
        if opening && self.cuts.load(Ordering::SeqCst) > 0 {
            self.cuts.fetch_sub(1, Ordering::SeqCst);
            self.relay.cut();
        }
        let _ = self.tx.lock().unwrap().send(event);
    }
}

/// A connection cut after the login and before the shell was lost as any
/// other: it is tried again, once it has been up, and says so if not.
#[test]
fn a_cut_as_the_shell_opens_is_tried_again() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let (tx, rx) = channel();
    let ui = Arc::new(CutsTheShell {
        relay: Arc::new(relay),
        cuts: AtomicU32::new(1),
        tx: Mutex::new(tx),
    });
    let term = f.app.terminal(80, 24, 1000);
    let lost = |reason: &Failure| {
        matches!(
            reason,
            Failure::Network {
                cause: NetCause::Lost,
                ..
            }
        )
    };
    f.app
        .connect(&term, host, Arc::clone(&ui) as Arc<dyn EventSink>)
        .unwrap();
    let first = outcome(&rx).0.unwrap_err();
    assert!(first.as_ref().is_some_and(lost), "{first:?}");

    f.app
        .connect(&term, host, Arc::clone(&ui) as Arc<dyn EventSink>)
        .unwrap();
    outcome(&rx).0.unwrap();
    ui.cuts.store(2, Ordering::SeqCst);
    ui.relay.cut();
    let deadline = Instant::now() + Duration::from_secs(60);
    let mut tries = Vec::new();
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left).expect("no reconnection") {
            Event::Reconnecting {
                attempt, reason, ..
            } => {
                assert!(lost(&reason), "{reason:?}");
                tries.push(attempt);
            }
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    }
    assert_eq!(tries, [1, 2, 3]);
    term.text("echo back-$((6*7))\n");
    wait_for(&term, "back-42");
}

/// Unpauses a container when dropped, even if the test fails.
struct Paused(&'static str);

impl Paused {
    fn new(name: &'static str) -> Self {
        let ok = std::process::Command::new(runtime())
            .args(["pause", name])
            .status()
            .unwrap();
        assert!(ok.success(), "could not pause {name}");
        Self(name)
    }
}

impl Drop for Paused {
    fn drop(&mut self) {
        let _ = std::process::Command::new(runtime())
            .args(["unpause", self.0])
            .status();
    }
}

/// The system connecting stored for a host, once it has.
fn system_of(f: &Fixture, id: ItemId) -> System {
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        if let Some(s) = f.app.vault().host(id).unwrap().system.clone() {
            return s;
        }
        assert!(Instant::now() < deadline, "no system for {id}");
        std::thread::sleep(Duration::from_millis(50));
    }
}

fn bastion_host(f: &Fixture, persistent: Option<bool>) -> ItemId {
    demo_host(f, "bastion", BASTION, persistent)
}

fn demo_host(f: &Fixture, label: &str, port: u16, persistent: Option<bool>) -> ItemId {
    f.host(
        label,
        "127.0.0.1",
        port,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            persistent_session: persistent,
            ..Settings::default()
        },
    )
}

/// A second terminal asked to reuse goes over the first one's connection:
/// it does not log in again, and both shells answer.
#[test]
fn a_second_shell_goes_over_the_connection_that_is_up() {
    let f = Fixture::new(servers!());
    let host = demo_host(&f, "s2-openssh-9.2", 22092, None);
    let (first, rx) = f.connect(host, |_| Answer::Cancel);
    first_shell(&rx);
    let second = f.app.terminal(80, 24, 1000);
    let rx2 = f.connect_with(&second, host, |_| Answer::Cancel, true);
    let mut logged_in = false;
    loop {
        match rx2
            .recv_timeout(Duration::from_secs(30))
            .expect("no outcome")
        {
            Event::Stage {
                stage: Stage::Authenticating,
                ..
            } => logged_in = true,
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("{failure:?}"),
            _ => {}
        }
    }
    assert!(!logged_in, "it logged in again");
    second.text("echo second-$((6*7))\n");
    wait_for(&second, "second-42");
    first.text("echo first-$((6*7))\n");
    wait_for(&first, "first-42");
}

/// A session whose questions wait for the test to answer them, and how it
/// stands.
struct Pane {
    term: Arc<Terminal>,
    rx: Receiver<Event>,
    /// The one on screen.
    question: Option<u64>,
    /// How many there have been.
    asked: usize,
    /// How many wait for the same login.
    together: usize,
    persistent: Option<Persistence>,
    up: Option<Connected>,
    closed: Option<Option<Failure>>,
}

impl Pane {
    /// Until `done`, which it may be already.
    fn until(&mut self, done: impl Fn(&Self) -> bool) {
        let deadline = Instant::now() + Duration::from_secs(30);
        while !done(self) {
            let left = deadline.saturating_duration_since(Instant::now());
            let Ok(event) = self.rx.recv_timeout(left) else {
                panic!(
                    "nothing more: asked {} times, {} together, up {:?}, closed {:?}",
                    self.asked, self.together, self.up, self.closed
                );
            };
            match event {
                Event::Prompt { id, .. } => {
                    self.question = Some(id);
                    self.asked += 1;
                }
                Event::PromptGone { id } => assert_eq!(self.question.take(), Some(id)),
                Event::Together { waiting } => self.together = waiting,
                Event::Persistent { state, .. } => self.persistent = Some(state),
                Event::Reconnecting { .. } => self.up = None,
                Event::Connected(c) => self.up = Some(c),
                Event::Closed { failure, .. } => self.closed = Some(failure),
                _ => {}
            }
        }
    }

    /// Until it is connected.
    fn is_up(&mut self) -> Connected {
        self.until(|p| p.up.is_some() || p.closed.is_some());
        let up = self.up.clone();
        up.unwrap_or_else(|| panic!("closed: {:?}", self.closed))
    }

    /// Until it asks something, with `together` waiting for the answer.
    fn asks(&mut self, together: usize) {
        self.until(|p| (p.question.is_some() && p.together == together) || p.closed.is_some());
        assert_eq!(self.closed, None);
    }

    fn answer(&mut self, f: &Fixture, answer: Answer) {
        let id = self.question.take().expect("it asks");
        assert!(f.app.answer(id, answer), "nobody waits for it");
    }

    /// The shell answers.
    fn says(&self, tag: &str) {
        assert_eq!(echoed(&self.term, tag, "$((6*7))"), "42");
    }
}

impl Fixture {
    fn pane(&self, host: ItemId) -> Pane {
        let (tx, rx) = channel();
        self.pane_to(host, Arc::new(Listens(Mutex::new(tx))), rx)
    }

    /// One that tells `sink`, which passes it on to `rx`.
    fn pane_to(&self, host: ItemId, sink: Arc<dyn EventSink>, rx: Receiver<Event>) -> Pane {
        let term = self.app.terminal(80, 24, 1000);
        self.app.connect(&term, host, sink).unwrap();
        Pane {
            term,
            rx,
            question: None,
            asked: 0,
            together: 1,
            persistent: None,
            up: None,
            closed: None,
        }
    }

    /// A pane on a host that asks for the password of `demo`, connected.
    fn logged_in(&self, host: ItemId) -> Pane {
        let mut pane = self.pane(host);
        pane.asks(1);
        pane.answer(self, text(&self.password("demo")));
        pane.is_up();
        pane
    }
}

/// CX-108: opened at once on a host that asks, the panes wait for one login.
/// They all show its question, and what one answers does for them all.
#[test]
fn panes_of_a_host_that_asks_share_one_login() {
    let f = Fixture::new(servers!());
    let host = password_host(&f, &Relay::to(BASTION));
    let mut panes: Vec<Pane> = (0..4).map(|_| f.pane(host)).collect();
    for (who, password) in [(0, "nope".to_owned()), (2, f.password("demo"))] {
        for pane in &mut panes {
            pane.asks(4);
        }
        panes[who].answer(&f, text(&password));
        for (i, pane) in panes.iter_mut().enumerate() {
            if i != who {
                pane.until(|p| p.question.is_none());
            }
        }
    }
    let mut over = Vec::new();
    for pane in &mut panes {
        assert!(pane.is_up().shared);
        pane.until(|p| p.together == 1);
        assert_eq!(pane.asked, 2);
        over.push(bastion_pid(&pane.term));
    }
    assert!(over.iter().all(|pid| *pid == over[0]), "{over:?}");
}

/// A cut takes them all, and they come back with one answer too.
#[test]
fn panes_that_share_a_connection_come_back_with_one_answer() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = password_host(&f, &relay);
    let mut a = f.logged_in(host);
    let mut b = f.pane(host);
    b.is_up();
    assert_eq!(b.asked, 0, "one more pane does not ask again");
    assert_eq!(bastion_pid(&a.term), bastion_pid(&b.term));

    relay.cut();
    for pane in [&mut a, &mut b] {
        pane.until(|p| p.up.is_none());
        pane.asks(2);
    }
    b.answer(&f, text(&f.password("demo")));
    for pane in [&mut a, &mut b] {
        pane.is_up();
        pane.says("back");
    }
    assert_eq!((a.asked, b.asked), (2, 1));
    assert_eq!(
        echoed(&a.term, "again", "$PPID"),
        echoed(&b.term, "again", "$PPID")
    );
}

/// Cancelling in one, or closing the one that started the login, leaves the
/// question to the others.
#[test]
fn a_pane_that_leaves_does_not_take_the_login_with_it() {
    let f = Fixture::new(servers!());
    let host = password_host(&f, &Relay::to(BASTION));
    let mut a = f.pane(host);
    a.asks(1);
    let (mut b, mut c) = (f.pane(host), f.pane(host));
    for pane in [&mut a, &mut b, &mut c] {
        pane.asks(3);
    }
    c.answer(&f, Answer::Cancel);
    c.until(|p| p.closed.is_some());
    assert_eq!(c.closed, Some(Some(Failure::Cancelled)));
    a.asks(2);
    a.term.close();
    b.asks(1);
    b.answer(&f, text(&f.password("demo")));
    b.is_up();
    assert_eq!(b.asked, 1);
    b.says("here");
}

/// A pane and a file browser opened later go over the connection too, and
/// closing one ends its shell and nothing else.
#[test]
fn closing_a_pane_that_shares_a_connection_ends_its_shell_only() {
    let f = Fixture::new(servers!());
    let host = password_host(&f, &Relay::to(BASTION));
    let a = f.logged_in(host);
    let mut b = f.pane(host);
    b.is_up();
    let (sftp, events) = f.sftp(host, |p| panic!("asked again: {p:?}"));
    outcome(&events).0.unwrap();
    let shell = echoed(&b.term, "shell", "$$");
    b.term.close();
    a.term.text(&format!(
        "while kill -0 {shell} 2>/dev/null; do sleep 0.1; done; echo gone-$((6*7))\n"
    ));
    wait_for(&a.term, "gone-42");
    assert_eq!(block_on(sftp.site().home()).unwrap(), "/home/demo");
}

/// With nothing to ask, each pane has a connection of its own: a cut in one
/// is not one in the others.
#[test]
fn panes_of_a_host_that_does_not_ask_have_a_connection_each() {
    let f = Fixture::new(servers!());
    let host = demo_host(&f, "bastion", BASTION, None);
    let mut panes = [f.pane(host), f.pane(host)];
    let mut over = Vec::new();
    for pane in &mut panes {
        assert!(!pane.is_up().shared);
        over.push(bastion_pid(&pane.term));
    }
    assert_ne!(over[0], over[1]);
}

/// The key of a new host is asked about once for them all. If that is all
/// there is to ask, each goes on to a connection of its own.
#[test]
fn a_new_host_is_trusted_once_for_the_panes_that_wait() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "new",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::Ask),
            ..Settings::default()
        },
    );
    let mut panes = [f.pane(host), f.pane(host)];
    for pane in &mut panes {
        pane.asks(2);
    }
    panes[1].answer(&f, Answer::Accept);
    let mut over = Vec::new();
    for pane in &mut panes {
        assert!(!pane.is_up().shared);
        assert_eq!((pane.asked, pane.question), (1, None));
        over.push(bastion_pid(&pane.term));
    }
    assert_ne!(over[0], over[1]);
}

/// OpenSSH lets ten sessions in on a connection (`MaxSessions`). The next one
/// makes another, that those after it share.
#[test]
fn a_full_connection_is_followed_by_another() {
    let f = Fixture::new(servers!());
    let host = password_host(&f, &Relay::to(BASTION));
    let mut panes = vec![f.logged_in(host)];
    for _ in 1..10 {
        let mut pane = f.pane(host);
        pane.is_up();
        assert_eq!(pane.asked, 0);
        panes.push(pane);
    }
    let one_more = f.logged_in(host);
    let mut last = f.pane(host);
    last.is_up();
    assert_eq!(last.asked, 0);
    let first = bastion_pid(&panes[0].term);
    assert_eq!(bastion_pid(&panes[9].term), first);
    assert_ne!(bastion_pid(&one_more.term), first);
    assert_eq!(bastion_pid(&last.term), bastion_pid(&one_more.term));
}

/// A server that lets one session in has a connection for each, that asks:
/// as they all were before.
#[test]
fn a_server_of_one_session_is_asked_for_each_pane() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "one session",
        "127.0.0.1",
        ONE_SESSION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let a = f.logged_in(host);
    // It finds out, and the next one knows.
    let b = f.logged_in(host);
    let asked = Instant::now();
    let mut c = f.pane(host);
    c.asks(1);
    c.answer(&f, text(&f.password("demo")));
    assert!(!c.is_up().shared);
    let password = f.password("demo");
    let (_sftp, events) = f.sftp(host, move |_| text(&password));
    outcome(&events).0.unwrap();
    for pane in [&a, &b, &c] {
        assert_eq!(pane.asked, 1);
        pane.says("here");
    }
    assert!(asked.elapsed() < Duration::from_secs(30));
}

/// Some servers hang up as one more session opens. The pane that was opening
/// logs in again, instead of giving up as one that never got there.
#[test]
fn a_pane_that_is_hung_up_on_as_it_joins_logs_in_again() {
    let f = Fixture::new(servers!());
    let relay = Arc::new(Relay::to(BASTION));
    let host = password_host(&f, &relay);
    let mut a = f.logged_in(host);
    let (tx, rx) = channel();
    let cuts = CutsTheShell {
        relay,
        cuts: AtomicU32::new(1),
        tx: Mutex::new(tx),
    };
    let mut b = f.pane_to(host, Arc::new(cuts), rx);
    // The other one lost its connection too.
    b.asks(2);
    a.asks(2);
    b.answer(&f, text(&f.password("demo")));
    for pane in [&mut a, &mut b] {
        assert!(pane.is_up().shared);
        pane.says("here");
    }
    assert_eq!((a.asked, b.asked), (2, 1));
}

/// Persistent sessions share a connection too, and each comes back to its own
/// after a cut.
#[test]
fn persistent_panes_that_share_a_connection_come_back_to_their_sessions() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let relay = Relay::to(BASTION);
    let host = persistent_password_host(&f, relay.port);
    let mut a = f.logged_in(host);
    let mut b = f.pane(host);
    b.is_up();
    for (pane, mine) in [(&a, "one"), (&b, "two")] {
        assert_eq!(pane.persistent, Some(Persistence::New));
        pane.term.text(&format!("mine={mine}\n"));
        assert_eq!(echoed(&pane.term, "set", "$mine"), mine);
    }
    relay.cut();
    for pane in [&mut a, &mut b] {
        pane.until(|p| p.up.is_none());
        pane.asks(2);
    }
    a.answer(&f, text(&f.password("demo")));
    for (pane, mine) in [(&mut a, "one"), (&mut b, "two")] {
        assert!(pane.is_up().shared);
        assert_eq!(pane.persistent, Some(Persistence::Resumed));
        assert_eq!(echoed(&pane.term, "kept", "$mine"), mine);
    }
    for pane in [&a, &b] {
        assert!(block_on(pane.term.end_persistent_ssh()));
    }
}

/// Where the server lets one session in, looking for tmux is what it turns
/// down: the pane logs in by itself, and has its tmux.
#[test]
fn a_persistent_pane_that_is_not_let_in_is_persistent_over_another_connection() {
    let f = Fixture::new(servers!());
    let host = persistent_password_host(&f, ONE_SESSION);
    let a = f.logged_in(host);
    let b = f.logged_in(host);
    for pane in [&a, &b] {
        assert_eq!(pane.persistent, Some(Persistence::New));
        assert_eq!(pane.asked, 1);
        pane.says("here");
        pane.term.close();
    }
}

fn persistent_password_host(f: &Fixture, port: u16) -> ItemId {
    f.host(
        "persistent",
        "127.0.0.1",
        port,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            persistent_session: Some(true),
            ..Settings::default()
        },
    )
}

/// A program that reads nothing of a lot that is pasted holds back its own
/// pane, not the others of its connection.
#[test]
fn a_stuck_pane_does_not_stop_the_others_of_its_connection() {
    let f = Fixture::new(servers!());
    let host = password_host(&f, &Relay::to(BASTION));
    let a = f.logged_in(host);
    let mut b = f.pane(host);
    b.is_up();
    a.term
        .text("stty raw -echo; echo still-$((6*7)); sleep 300\n");
    wait_for(&a.term, "still-42");
    let lot = "x".repeat(64 << 10);
    for _ in 0..100 {
        a.term.text(&lot);
    }
    std::thread::sleep(Duration::from_secs(1));
    b.says("free");
    let mut c = f.pane(host);
    c.is_up();
    c.says("too");
    assert_eq!((b.asked, c.asked), (0, 0));
}

/// Nor does a program here that does not read what a tunnel brings; and once
/// it does, it gets it all.
#[test]
fn a_stuck_tunnel_does_not_stop_the_panes_of_its_connection() {
    let f = Fixture::new(servers!());
    let host = password_host(&f, &Relay::to(BASTION));
    let a = f.logged_in(host);
    let (port, far) = (free_port(), 45671);
    let tunnel = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", far)),
        false,
    );
    outcome(&f.open_tunnel(tunnel, |p| panic!("asked again: {p:?}")))
        .0
        .unwrap();
    a.term.text(&format!(
        "(yes | nc -l 127.0.0.1 {far}) >/dev/null 2>&1 &\n"
    ));
    let deadline = Instant::now() + Duration::from_secs(20);
    let mut stream = loop {
        let mut stream = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
        let wait = Some(Duration::from_secs(20));
        stream.set_read_timeout(wait).unwrap();
        // Nobody listens there yet: it is closed.
        if stream.read_exact(&mut [0; 2]).is_ok() {
            break stream;
        }
        assert!(Instant::now() < deadline, "nothing listens there");
        std::thread::sleep(Duration::from_millis(100));
    };
    std::thread::sleep(Duration::from_secs(2));
    a.says("free");
    let mut lot = vec![0; 32 << 20];
    stream.read_exact(&mut lot).unwrap();
    assert!(lot.chunks(2).all(|two| two == b"y\n"));
    a.says("still");
}

/// A server that stops answering without closing (frozen, as when it
/// reboots or its network goes) is said not to respond within seconds, and
/// given up and reconnected to in under half a minute, not two.
#[test]
fn a_server_that_stops_answering_is_noticed_in_seconds() {
    let f = Fixture::new(servers!());
    let host = demo_host(&f, "s2-freeze", FREEZE, None);
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    term.text("echo ready-$((6*7))\n");
    wait_for(&term, "ready-42");
    let paused = Paused::new("s2-freeze");
    // The host's keepalive is the default: the bounds follow from it, with
    // room for a machine busy with the other tests.
    let t = Timing::from_keepalive(Some(Duration::from_secs(10))).unwrap();
    let slack = Duration::from_secs(5);
    let start = Instant::now();
    let mut stalled = None;
    let lost = loop {
        let left = (t.every + t.lost_after + slack * 2).saturating_sub(start.elapsed());
        match rx.recv_timeout(left).expect("not given up in time") {
            Event::Health(Health::Stalled { .. }) => stalled = Some(start.elapsed()),
            Event::Reconnecting { reason, .. } => break (start.elapsed(), reason),
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    };
    let stalled = stalled.expect("never said it did not respond");
    // A question every 10 s; no answer for 5 s: stalled; for 20 s: lost.
    assert!(
        stalled <= t.every + t.stalled_after + slack,
        "stalled after {stalled:?}"
    );
    assert!(
        lost.0 <= t.every + t.lost_after + slack,
        "lost after {:?}",
        lost.0
    );
    let silent = t.lost_after.as_secs() as u32;
    assert!(
        matches!(
            &lost.1,
            Failure::Network { message, cause: NetCause::Silent(s), .. }
                if *s == silent && *message == format!("no answer for {silent} s")
        ),
        "{:?}",
        lost.1
    );
    drop(paused);
    let deadline = Instant::now() + Duration::from_secs(60);
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left).expect("not back in a minute") {
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    }
    term.text("echo back-$((6*7))\n");
    wait_for(&term, "back-42");
}

/// A host with Mosh on.
fn mosh_host(f: &Fixture, label: &str, port: u16) -> ItemId {
    mosh_host_at(f, label, "127.0.0.1", port)
}

fn mosh_host_at(f: &Fixture, label: &str, address: &str, port: u16) -> ItemId {
    f.host(
        label,
        address,
        port,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            mosh: Some(true),
            session_log: Some(true),
            ..Settings::default()
        },
    )
}

/// Whether this computer has `mosh-client`.
fn has_mosh_client() -> bool {
    tokio::runtime::Runtime::new()
        .unwrap()
        .block_on(vaelik_ssh::client::find_program("mosh-client"))
        .is_some()
}

/// The events until the first shell is up, with the Mosh fallbacks that
/// came before it.
fn first_shell(rx: &Receiver<Event>) -> (Connected, Vec<MoshFallback>) {
    let mut fallbacks = Vec::new();
    loop {
        match rx
            .recv_timeout(Duration::from_secs(45))
            .expect("no outcome")
        {
            Event::Connected(c) => return (c, fallbacks),
            Event::MoshFallback { reason } => fallbacks.push(reason),
            // Asked again after Mosh's, it is for the one over SSH.
            Event::MoshUp => panic!("Mosh got in"),
            Event::Closed { failure, .. } => panic!("{failure:?}"),
            _ => {}
        }
    }
}

/// Mosh asked for where it cannot be (no mosh-server in Dropbear's
/// image, or no mosh-client here): the session goes on over SSH, saying
/// why.
#[test]
fn mosh_where_it_cannot_be_goes_on_over_ssh() {
    let f = Fixture::new(servers!());
    let host = mosh_host(&f, "dropbear", 22200);
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, fallbacks) = first_shell(&rx);
    assert!(!connected.mosh);
    let want = if has_mosh_client() {
        MoshFallback::NoServer
    } else {
        MoshFallback::NoClient
    };
    assert_eq!(fallbacks, [want]);
    term.text("echo ssh-$((6*7))\n");
    wait_for(&term, "ssh-42");
}

/// Over Mosh to the bastion, whose UDP is published: the shell is
/// mosh-client's, and exit ends it.
#[test]
fn a_mosh_session_over_udp() {
    let f = Fixture::new(servers!());
    if !has_mosh_client() {
        return skipped("no mosh-client here");
    }
    let host = mosh_host(&f, "bastion", BASTION);
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, fallbacks) = first_shell(&rx);
    assert!(fallbacks.is_empty(), "{fallbacks:?}");
    assert!(connected.mosh);
    term.text("echo mosh-$((6*7))\n");
    wait_for(&term, "mosh-42");
    term.text("exit\n");
    let mut ups = 0;
    loop {
        match rx.recv_timeout(Duration::from_secs(30)).expect("no end") {
            Event::MoshFallback { reason } => panic!("fell back: {reason:?}"),
            Event::MoshUp => ups += 1,
            Event::Closed {
                exit_code, failure, ..
            } => {
                assert_eq!((exit_code, failure), (Some(0), None));
                break;
            }
            _ => {}
        }
    }
    assert_eq!(ups, 1);
    // Its log has all of it to watch, from the first byte, and no text.
    let logs = f.app.logs();
    logs.settle();
    let [entry] = logs.list().try_into().unwrap();
    assert!(recorded_output(logs, &entry.id).contains("\x1b[?1049h"));
    assert_eq!(entry.full_screen, Some(true));
}

/// CX-109: the packets go to the address that SSH got to, not to the first
/// one its name has. Here `localhost`, which in the CI and on many systems is
/// `::1` before it is `127.0.0.1`, where the bastion is.
#[test]
fn mosh_goes_to_the_address_that_ssh_got_to() {
    let f = Fixture::new(servers!());
    if !has_mosh_client() {
        return skipped("no mosh-client here");
    }
    let host = mosh_host_at(&f, "by name", "localhost", BASTION);
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, fallbacks) = first_shell(&rx);
    assert!(connected.mosh && fallbacks.is_empty(), "{fallbacks:?}");
    term.text("echo named-$((6*7))\n");
    wait_for(&term, "named-42");
    // Its port on the bastion is let go of.
    term.text("exit\n");
    closed(&rx);
}

/// A server whose UDP does not get through (this one's is not published):
/// after the wait, the session goes on over SSH, in tmux.
#[test]
fn mosh_without_udp_goes_on_over_ssh() {
    let f = Fixture::new(servers!());
    if !has_mosh_client() {
        return skipped("no mosh-client here");
    }
    let host = mosh_host(&f, "s2-openssh-9.2", 22092);
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (first, fallbacks) = first_shell(&rx);
    assert!(first.mosh && fallbacks.is_empty());
    let (again, fallbacks) = first_shell(&rx);
    assert_eq!(fallbacks, [MoshFallback::NoUdp]);
    assert!(!again.mosh);
    term.text("echo back-$((6*7))\n");
    wait_for(&term, "back-42");
    term.text("exit\n");
    closed(&rx);
    // Only a plain shell leaves text in its log.
    f.app.logs().settle();
    let [entry] = f.app.logs().list().try_into().unwrap();
    assert_eq!(entry.full_screen, Some(entry.tmux));
}

/// The log of a session in tmux says that it has no text: there is nothing
/// to search or to export, and all of it to watch.
#[test]
fn the_log_of_a_persistent_session_says_that_it_has_no_text() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            persistent_session: Some(true),
            session_log: Some(true),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    assert_eq!(tmux_shell(&term, &rx).1, Persistence::New);
    term.text("echo inside-$((6*7))\n");
    wait_for(&term, "inside-42");
    term.text("exit\n");
    closed(&rx);
    let logs = f.app.logs();
    logs.settle();
    let [entry] = logs.list().try_into().unwrap();
    assert!(entry.tmux);
    assert_eq!(entry.full_screen, Some(true));
    assert!(recorded_output(logs, &entry.id).contains("inside-42"));
    let text = logs.text(&entry.id).unwrap();
    assert!(!text.iter().any(|(_, line)| line.contains("inside-42")));
}

/// Without tmux on the server (Dropbear's has none), a persistent session
/// is an ordinary shell, and says so.
#[test]
fn a_persistent_session_without_tmux_is_an_ordinary_shell() {
    let f = Fixture::new(servers!());
    let host = demo_host(&f, "dropbear", 22200, Some(true));
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let mut state = None;
    loop {
        match rx
            .recv_timeout(Duration::from_secs(30))
            .expect("no outcome")
        {
            Event::Persistent { session, state: s } => {
                assert!(session.starts_with("vk-"), "{session}");
                state = Some(s);
            }
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("{failure:?}"),
            _ => {}
        }
    }
    assert_eq!(state, Some(Persistence::NoTmux));
    term.text("echo plain-$((6*7))\n");
    wait_for(&term, "plain-42");
}

fn bastion_has_tmux() -> bool {
    std::process::Command::new(runtime())
        .args(["exec", "bastion", "sh", "-c", "command -v tmux"])
        .output()
        .unwrap()
        .status
        .success()
}

/// Whether the tmux session `name` is there, asked past the app.
fn in_bastion(name: &str) -> bool {
    std::process::Command::new(runtime())
        .args(["exec", "-u", "demo", "bastion", "tmux", "has-session"])
        .args(["-t", &format!("={name}")])
        .output()
        .unwrap()
        .status
        .success()
}

/// Waits for a persistent shell to answer: its tmux session, and whether
/// it was there.
fn tmux_shell(term: &Terminal, rx: &Receiver<Event>) -> (String, Persistence) {
    let mut found = None;
    loop {
        match rx
            .recv_timeout(Duration::from_secs(60))
            .expect("no outcome")
        {
            Event::Persistent { session, state } => found = Some((session, state)),
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("{failure:?}"),
            _ => {}
        }
    }
    // tmux is up once its shell answers.
    term.text("echo up-$((6*7))\n");
    wait_for(term, "up-42");
    found.expect("not a persistent session")
}

/// Closing a persistent terminal that is connected ends its session, and
/// says so.
#[test]
fn closing_a_persistent_session_says_that_it_ended() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let host = bastion_host(&f, Some(true));
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (name, state) = tmux_shell(&term, &rx);
    assert_eq!(state, Persistence::New);
    assert!(in_bastion(&name));
    assert!(block_on(term.end_persistent_ssh()));
    assert!(!in_bastion(&name));
}

/// What scrolled away is in tmux, not in the terminal: clearing it reaches
/// there, also when it is on view.
#[test]
fn clearing_the_history_of_a_persistent_session_reaches_tmux() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let host = bastion_host(&f, Some(true));
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (name, _) = tmux_shell(&term, &rx);
    let kept = || -> usize {
        let out = std::process::Command::new(runtime())
            .args(["exec", "-u", "demo", "bastion", "tmux", "display-message"])
            .args(["-p", "-t", &format!("={name}:"), "#{history_size}"])
            .output()
            .unwrap();
        String::from_utf8_lossy(&out.stdout).trim().parse().unwrap()
    };
    // A mark for each round: the last one's may still be on view.
    for (scrolled, done) in [(false, "one-42"), (true, "two-42")] {
        let mark = done.replace("42", "$((6*7))");
        term.text(&format!("seq 1 200; echo {mark}\n"));
        wait_for(&term, done);
        assert!(kept() > 100);
        if scrolled {
            term.wheel(5, 1.0, 1.0, 0);
            let deadline = Instant::now() + Duration::from_secs(10);
            while term.screen_text().contains(done) {
                assert!(Instant::now() < deadline, "tmux did not scroll");
                std::thread::sleep(Duration::from_millis(20));
            }
        }
        term.clear_history();
        let deadline = Instant::now() + Duration::from_secs(10);
        while kept() != 0 {
            assert!(Instant::now() < deadline, "tmux keeps {}", kept());
            std::thread::sleep(Duration::from_millis(50));
        }
        wait_for(&term, done);
    }
    assert!(block_on(term.end_persistent_ssh()));
}

/// Closed while it was cut, the session stays on the server and nobody says
/// otherwise; the next connection to the host ends it, and only it.
#[test]
fn a_session_left_by_a_cut_ends_over_the_next_connection() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "relayed", relay.port, Some(true));
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (left, _) = tmux_shell(&term, &rx);
    relay.cut();
    while !matches!(
        rx.recv_timeout(Duration::from_secs(30))
            .expect("the cut went unnoticed"),
        Event::Reconnecting { .. }
    ) {}
    assert!(!block_on(term.end_persistent_ssh()));
    assert!(in_bastion(&left));
    let end = |name: &str| block_on(f.app.end_ssh_sessions(host, vec![name.to_owned()])).unwrap();
    // It opens no connection of its own.
    assert!(end(&left).is_empty());
    assert!(in_bastion(&left));

    let (next, rx) = f.connect(host, |_| Answer::Cancel);
    let (open, state) = tmux_shell(&next, &rx);
    assert_eq!(state, Persistence::New);
    assert_ne!(open, left);
    assert_eq!(end(&left), std::slice::from_ref(&left));
    assert!(!in_bastion(&left));
    assert!(in_bastion(&open));
    // One that is not there any more is known to have ended, too.
    assert_eq!(end(&left), std::slice::from_ref(&left));
    assert!(block_on(next.end_persistent_ssh()));
}

/// A saved session is found as it was by a terminal of the next run; one
/// that ended meanwhile closes the terminal instead of opening another.
#[test]
fn a_saved_session_is_resumed_only_while_it_exists() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let host = bastion_host(&f, Some(true));
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (name, _) = tmux_shell(&term, &rx);
    term.text("MARK=kept-$((6*7)); echo set-$MARK\n");
    wait_for(&term, "set-kept-42");
    // As quitting the app does.
    term.detach_on_exit();
    drop(term);

    let (term, rx) = f.resume(host, &name).unwrap();
    assert_eq!(tmux_shell(&term, &rx), (name.clone(), Persistence::Resumed));
    term.text("echo again-$MARK\n");
    wait_for(&term, "again-kept-42");
    assert!(block_on(term.end_persistent_ssh()));

    let (_term, rx) = f.resume(host, &name).unwrap();
    assert_eq!(closed(&rx), (Some(0), None));
    assert!(!in_bastion(&name));
}

/// The name of a saved session goes in a shell command: only ours do. No S2
/// needed, nor for a host that keeps no sessions any more.
#[test]
fn a_saved_session_with_another_name_is_refused() {
    let f = Fixture::new(PathBuf::new());
    let host = demo_host(&f, "keeps", 1, Some(true));
    let good = format!("vk-{}", "0123456789abcdef".repeat(2));
    for bad in ["", "main", "vk-1", format!("{good}'; reboot; '").as_str()] {
        assert!(
            matches!(
                f.resume(host, bad),
                Err(PlanError::Vault(VaultError::Invalid(_)))
            ),
            "{bad:?}"
        );
        // Not even with a good one beside it.
        let names = vec![good.clone(), bad.to_owned()];
        assert!(
            matches!(
                block_on(f.app.end_ssh_sessions(host, names)),
                Err(PlanError::Vault(VaultError::Invalid(_)))
            ),
            "{bad:?}"
        );
    }
    let host = demo_host(&f, "keeps none", 1, Some(false));
    let (_term, rx) = f.resume(host, &good).unwrap();
    assert_eq!(closed(&rx), (Some(0), None));
}

/// With tmux, a persistent session is found as it was after a cut and
/// after reconnecting by hand, and ends with the terminal.
#[test]
fn a_persistent_session_comes_back_as_it_was() {
    let f = Fixture::new(servers!());
    let _tmux = BASTION_TMUX.lock().unwrap_or_else(|e| e.into_inner());
    if !bastion_has_tmux() {
        return skipped("no tmux in bastion");
    }
    let persistence = |rx: &Receiver<Event>| {
        let mut state = None;
        loop {
            match rx
                .recv_timeout(Duration::from_secs(60))
                .expect("no outcome")
            {
                Event::Persistent { state: s, .. } => state = Some(s),
                Event::Connected(_) => return state,
                Event::Closed { failure, .. } => panic!("{failure:?}"),
                _ => {}
            }
        }
    };
    let host = bastion_host(&f, Some(true));
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    assert_eq!(persistence(&rx), Some(Persistence::New));
    term.text("MARK=kept-$((6*7)); echo set-$MARK\n");
    wait_for(&term, "set-kept-42");
    // Cut this connection only (other tests use the bastion too): the
    // sshd above the tmux client goes, tmux stays.
    term.text("echo sshd-$(ps -o ppid= -p $(tmux display -p '#{client_pid}') | tr -d ' ')-end\n");
    let deadline = Instant::now() + Duration::from_secs(10);
    let pid = loop {
        let screen = term.screen_text();
        if let Some(pid) = screen.lines().find_map(|l| {
            let pid = l.strip_prefix("sshd-")?.strip_suffix("-end")?;
            pid.chars().all(|c| c.is_ascii_digit()).then_some(pid)
        }) {
            break pid.to_owned();
        }
        assert!(Instant::now() < deadline, "the sshd pid:\n{screen}");
        std::thread::sleep(Duration::from_millis(20));
    };
    let killed = std::process::Command::new(runtime())
        .args(["exec", "bastion", "kill", "-9", &pid])
        .status()
        .unwrap();
    assert!(killed.success());
    assert_eq!(persistence(&rx), Some(Persistence::Resumed));
    term.text("echo again-$MARK\n");
    wait_for(&term, "again-kept-42");
    // «Reconnect» by hand: the same session, not a new one.
    let rx = f.reconnect(&term, host, |_| Answer::Cancel);
    assert_eq!(persistence(&rx), Some(Persistence::Resumed));
    term.text("echo by-hand-$MARK\n");
    wait_for(&term, "by-hand-kept-42");
    let sessions = || {
        let out = std::process::Command::new(runtime())
            .args(["exec", "-u", "demo", "bastion", "tmux", "ls"])
            .output()
            .unwrap();
        String::from_utf8_lossy(&out.stdout).into_owned()
    };
    assert_eq!(sessions().matches("vk-").count(), 1, "{}", sessions());
    // Closing the terminal ends it on the server.
    term.close();
    let deadline = Instant::now() + Duration::from_secs(10);
    while sessions().contains("vk-") {
        assert!(Instant::now() < deadline, "still there: {}", sessions());
        std::thread::sleep(Duration::from_millis(200));
    }
}

/// A server that takes the connection and never says a word is given up
/// on in the time the host allows, instead of «Connecting» for ever. No S2
/// needed: a listener here plays the silent server.
#[test]
fn a_silent_server_is_given_up_on_in_time() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    std::thread::spawn(move || {
        let mut held = Vec::new();
        for socket in listener.incoming() {
            held.push(socket);
        }
    });
    let f = Fixture::new(PathBuf::new());
    let host = f.host(
        "mute",
        "127.0.0.1",
        port,
        Settings {
            user: Some("demo".into()),
            connect_timeout_secs: Some(2),
            ..Settings::default()
        },
    );
    let started = Instant::now();
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    match outcome(&rx).0 {
        Err(Some(Failure::Network { message, cause, .. })) => {
            assert_eq!(message, "no answer for 2 s");
            assert_eq!(cause, NetCause::Silent(2));
        }
        other => panic!("not given up on: {other:?}"),
    }
    let took = started.elapsed();
    assert!(
        took >= Duration::from_secs(2) && took < Duration::from_secs(6),
        "{took:?}"
    );
}

/// A port nobody listens on: refused, by its kind and not its words. No
/// S2 needed.
#[test]
fn a_closed_port_is_refused() {
    let port = {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        listener.local_addr().unwrap().port()
    };
    let f = Fixture::new(PathBuf::new());
    let host = f.host(
        "closed",
        "127.0.0.1",
        port,
        Settings {
            user: Some("demo".into()),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    match outcome(&rx).0 {
        Err(Some(Failure::Network { cause, .. })) => assert_eq!(cause, NetCause::Refused),
        other => panic!("not refused: {other:?}"),
    }
}

#[test]
fn an_unknown_host_is_asked_about() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "ninetwo",
        "127.0.0.1",
        22092,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            ..Settings::default()
        },
    );
    let (_t, rx) = f.connect(host, |_| Answer::Cancel);
    let (result, prompts) = outcome(&rx);
    assert!(matches!(result, Err(Some(Failure::HostKeyRejected { .. }))));
    let [
        Prompt::HostKey {
            fingerprint, port, ..
        },
    ] = prompts.as_slice()
    else {
        panic!("{prompts:?}")
    };
    assert!(fingerprint.starts_with("SHA256:"));
    assert_eq!(*port, 22092);
    assert!(f.app.vault().known_hosts().is_empty());

    let (_t, rx) = f.connect(host, |p| match p {
        Prompt::HostKey { .. } => Answer::Accept,
        _ => Answer::Cancel,
    });
    assert_eq!(outcome(&rx).0.unwrap().trust, Trust::New);
    assert_eq!(f.app.vault().known_hosts().len(), 1);
}

#[test]
fn a_changed_host_key_is_refused_until_trusted() {
    let f = Fixture::new(servers!());
    let fake = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILg+ccEU+buKk8f5ORMPyzCAzWM04Omv+MOaI8CvGd7f";
    f.app.trust_host_key("127.0.0.1", 22089, fake).unwrap();
    let host = f.host(
        "eightnine",
        "127.0.0.1",
        22089,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_t, rx) = f.connect(host, |_| Answer::Accept);
    let (result, prompts) = outcome(&rx);
    assert!(prompts.is_empty(), "a changed key is never asked about");
    let Err(Some(Failure::HostKeyChanged(changed))) = result else {
        panic!("{result:?}")
    };
    let ChangedKey {
        key,
        fingerprint,
        previous,
        ..
    } = *changed;
    assert!(fingerprint.starts_with("SHA256:"));
    // What was trusted before, and where: Vaelik's own list.
    assert_eq!(
        previous,
        [PreviousKey {
            fingerprint: "SHA256:OcXwgqVGP3Hoo1XR2bnfs1DJan7drTyBcfSdQo6EdIE".into(),
            source: KeySource::Vaelik,
            key: fake.to_owned(),
        }]
    );

    f.app.trust_host_key("127.0.0.1", 22089, &key).unwrap();
    let (_t, rx) = f.connect(host, |_| Answer::Cancel);
    assert_eq!(outcome(&rx).0.unwrap().trust, Trust::Known);
}

#[test]
fn passphrase_and_password_are_asked_for() {
    let f = Fixture::new(servers!());
    let with_passphrase = f.host(
        "pass",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519_pass"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_t, rx) = f.connect(with_passphrase, |p| match p {
        Prompt::Passphrase { retry: false, .. } => text("wrong"),
        Prompt::Passphrase { retry: true, .. } => text("s2-passphrase"),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert_eq!(prompts.len(), 2, "{prompts:?}");

    let password = f.password("demo");
    let with_password = f.host(
        "password",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    // With PAM the password comes as keyboard-interactive, which OpenSSH
    // (and Vaelik) try before the password method.
    let (term, rx) = f.connect(with_password, move |p| match p {
        Prompt::Password { retry, .. } => text(if *retry { &password } else { "nope" }),
        Prompt::KeyboardInteractive {
            retry, questions, ..
        } if questions.len() == 1 => text(if *retry { &password } else { "nope" }),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    let retries: Vec<bool> = prompts
        .iter()
        .map(|p| match p {
            Prompt::Password { retry, .. } | Prompt::KeyboardInteractive { retry, .. } => *retry,
            other => panic!("{other:?}"),
        })
        .collect();
    assert_eq!(retries, [false, true]);

    // Cancelling gives up.
    drop(term);
    until_gone(&rx);
    let (_t, rx) = f.connect(with_password, |_| Answer::Cancel);
    assert_eq!(outcome(&rx).0.unwrap_err(), Some(Failure::Cancelled));
}

/// About one P-256 key in 512 that `ssh-keygen` makes has a 31-byte
/// scalar, which `ssh-key` alone refuses. `vaelik-ssh`'s fixture (in
/// every server's authorized_keys, by fixtures.sh) logs in on all of them,
/// and behind a passphrase too.
#[test]
fn an_ecdsa_key_with_a_short_scalar_logs_in() {
    let f = Fixture::new(servers!());
    let key = |name: &str| {
        let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../vaelik-ssh/tests/fixtures");
        Some(vec![dir.join(name).display().to_string()])
    };
    let host = |label: &str, port, file: &str| {
        f.host(
            label,
            "127.0.0.1",
            port,
            Settings {
                user: Some("demo".into()),
                identity_files: key(file),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Settings::default()
            },
        )
    };
    for (label, port) in [
        ("s2-openssh-8.9", 22089),
        ("s2-openssh-9.2", 22092),
        ("bastion", BASTION),
        ("dropbear", 22200),
    ] {
        // No passphrase, no password: only the key gets in.
        let (_t, rx) = f.connect(host(label, port, "ecdsa-p256-short"), |_| Answer::Cancel);
        let (result, prompts) = outcome(&rx);
        result.unwrap_or_else(|e| panic!("{label}: {e:?}"));
        assert!(prompts.is_empty(), "{label}: {prompts:?}");
    }

    let encrypted = host("pass", BASTION, "ecdsa-p256-short-aes256-ctr");
    let (_t, rx) = f.connect(encrypted, |p| match p {
        Prompt::Passphrase { retry: false, .. } => text("openward-test"),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert_eq!(prompts.len(), 1, "{prompts:?}");
}

/// An agent of the test's own at `socket`, holding `keys`; with `refuse`,
/// it will not sign with them, as when its user says no. On a Unix socket:
/// the Windows agent (a named pipe) is tried by hand, in
/// docs/plan/prueba-v0.3.md.
#[cfg(unix)]
fn test_agent(socket: &Path, keys: Vec<PrivateKey>, refuse: bool) {
    #[derive(Clone)]
    struct Refuse(bool);
    impl agent::server::Agent for Refuse {
        fn confirm_request(
            &self,
            msg: agent::server::MessageType,
        ) -> impl Future<Output = bool> + Send {
            let refused = self.0 && matches!(msg, agent::server::MessageType::Sign);
            async move { !refused }
        }
    }
    let socket = socket.to_owned();
    let (ready, ready_rx) = channel();
    std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        rt.block_on(async move {
            let listener = tokio::net::UnixListener::bind(&socket).unwrap();
            let incoming = futures::stream::unfold(listener, |l| async move {
                Some((l.accept().await.map(|(s, _)| s), l))
            });
            tokio::spawn(agent::server::serve(Box::pin(incoming), Refuse(refuse)));
            let mut client = agent::client::AgentClient::connect_uds(&socket)
                .await
                .unwrap();
            for key in &keys {
                client.add_identity(key, &[]).await.unwrap();
            }
            ready.send(()).unwrap();
            std::future::pending::<()>().await;
        });
    });
    ready_rx.recv().unwrap();
}

/// An agent that will not sign (a denied confirmation, a locked password
/// manager) is passed over for the next method, not taken for a network
/// failure.
#[cfg(unix)]
#[test]
fn an_agent_that_will_not_sign_is_passed_over() {
    let f = Fixture::new(servers!());
    let socket = f._dir.path().join("agent.sock");
    let key = PrivateKey::read_openssh_file(f.fx.join("id_ed25519")).unwrap();
    test_agent(&socket, vec![key], true);
    let password = f.password("demo");
    let host = f.host(
        "refused",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    {
        let mut vault = f.app.vault();
        let Data::Host(mut h) = vault.get(host).unwrap().body.data.clone() else {
            unreachable!()
        };
        h.settings.agent = Some(Agent::Socket(socket.display().to_string()));
        vault.update(host, 1, Data::Host(h)).unwrap();
    }
    let (_t, rx) = f.connect(host, move |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&password),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert_eq!(prompts.len(), 1, "{prompts:?}");
}

/// `host` uses the agent at `socket`.
#[cfg(unix)]
fn use_agent(f: &Fixture, host: ItemId, socket: &Path) {
    let mut vault = f.app.vault();
    let mut h = vault.host(host).unwrap().clone();
    h.settings.agent = Some(Agent::Socket(socket.display().to_string()));
    vault.update(host, 1, Data::Host(h)).unwrap();
}

/// OpenSSH's own agent, which also holds certificates.
#[cfg(unix)]
struct OpenSshAgent {
    child: std::process::Child,
    socket: PathBuf,
}

#[cfg(unix)]
impl OpenSshAgent {
    fn start(dir: &Path) -> Self {
        let socket = dir.join("openssh-agent.sock");
        let child = std::process::Command::new("ssh-agent")
            .args(["-D", "-a"])
            .arg(&socket)
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let agent = Self { child, socket };
        let deadline = Instant::now() + Duration::from_secs(10);
        while std::os::unix::net::UnixStream::connect(&agent.socket).is_err() {
            assert!(Instant::now() < deadline, "ssh-agent did not start");
            std::thread::sleep(Duration::from_millis(20));
        }
        agent
    }

    /// `ssh-add <args> <key>`: with nothing else, the key alone and, if
    /// there is one, with its `-cert.pub`.
    fn add(&self, args: &[&str], key: &Path) {
        let done = std::process::Command::new("ssh-add")
            .arg("-q")
            .args(args)
            .arg(key)
            .env("SSH_AUTH_SOCK", &self.socket)
            .status()
            .unwrap();
        assert!(done.success(), "ssh-add {args:?}");
    }
}

#[cfg(unix)]
impl Drop for OpenSshAgent {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// Gives `host` an agent of the test's own, forwarded to it or not.
#[cfg(unix)]
fn with_agent(f: &Fixture, host: ItemId, forward: bool) {
    let socket = f._dir.path().join("agent.sock");
    if !socket.exists() {
        test_agent(&socket, vec![], false);
    }
    let mut vault = f.app.vault();
    let Data::Host(mut h) = vault.get(host).unwrap().body.data.clone() else {
        unreachable!()
    };
    h.settings.agent = Some(Agent::Socket(socket.display().to_string()));
    h.settings.agent_forward = Some(forward);
    vault.update(host, 1, Data::Host(h)).unwrap();
}

/// A session says whether its server can use the agent, and that is what
/// the server finds.
#[cfg(unix)]
#[test]
fn a_session_says_whether_the_agent_goes_with_it() {
    let f = Fixture::new(servers!());
    for forward in [true, false] {
        let host = bastion_host(&f, None);
        with_agent(&f, host, forward);
        let (term, rx) = f.connect(host, |_| Answer::Cancel);
        let (connected, _) = first_shell(&rx);
        assert_eq!(connected.agent_forward, forward);
        term.text("echo \"agent:${SSH_AUTH_SOCK:+here}.\"\n");
        wait_for(&term, if forward { "agent:here." } else { "agent:." });
    }
}

/// Mosh does not carry the agent; the shell over SSH that follows when it
/// cannot be used does.
#[cfg(unix)]
#[test]
fn over_mosh_the_agent_does_not_go() {
    let f = Fixture::new(servers!());
    if !has_mosh_client() {
        return skipped("no mosh-client here");
    }
    let host = mosh_host(&f, "s2-openssh-9.2", 22092);
    with_agent(&f, host, true);
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (over_mosh, _) = first_shell(&rx);
    assert!(over_mosh.mosh && !over_mosh.agent_forward);
    let (over_ssh, _) = first_shell(&rx);
    assert!(!over_ssh.mosh && over_ssh.agent_forward);
}

/// A server that hangs up after too many keys (`MaxAuthTries`) failed the
/// login: no network failure, to be tried again offering them all.
#[cfg(unix)]
#[test]
fn too_many_keys_is_a_failed_login() {
    let f = Fixture::new(servers!());
    let socket = f._dir.path().join("agent.sock");
    let keys = (0..8)
        .map(|_| PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap())
        .collect();
    test_agent(&socket, keys, false);
    let host = f.host(
        "keyring",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    {
        let mut vault = f.app.vault();
        let Data::Host(mut h) = vault.get(host).unwrap().body.data.clone() else {
            unreachable!()
        };
        h.settings.agent = Some(Agent::Socket(socket.display().to_string()));
        vault.update(host, 1, Data::Host(h)).unwrap();
    }
    let (_t, rx) = f.connect(host, |_| Answer::Cancel);
    let (result, prompts) = outcome(&rx);
    match result {
        Err(Some(Failure::AuthFailed { methods, .. })) => {
            assert!(methods.contains(&"publickey".to_owned()), "{methods:?}");
        }
        other => panic!("not a failed login: {other:?}"),
    }
    assert!(prompts.is_empty(), "{prompts:?}");
}

/// As it does after a wrong password: the server says that it gives up,
/// unlike one that hung up while the question was on screen.
#[cfg(unix)]
#[test]
fn a_wrong_password_that_is_one_too_many_is_a_failed_login() {
    let f = Fixture::new(servers!());
    let socket = f._dir.path().join("agent.sock");
    // `MaxAuthTries` is 6: these, and the password.
    let keys = (0..5)
        .map(|_| PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap())
        .collect();
    test_agent(&socket, keys, false);
    let host = f.host(
        "keyring",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    {
        let mut vault = f.app.vault();
        let mut h = vault.host(host).unwrap().clone();
        h.settings.agent = Some(Agent::Socket(socket.display().to_string()));
        vault.update(host, 1, Data::Host(h)).unwrap();
    }
    let (_t, rx) = f.connect(host, |p| match p {
        Prompt::KeyboardInteractive { .. } => text("wrong"),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    assert!(
        matches!(result, Err(Some(Failure::AuthFailed { .. }))),
        "{result:?}"
    );
    assert_eq!(prompts.len(), 1, "{prompts:?}");
}

/// Dropbear has no PAM: the plain password method.
#[test]
fn dropbear_asks_for_the_password_itself() {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let host = f.host(
        "dropbear",
        "127.0.0.1",
        22200,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_t, rx) = f.connect(host, move |p| match p {
        Prompt::Password { .. } => text(&password),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert!(
        matches!(prompts.as_slice(), [Prompt::Password { retry: false, .. }]),
        "{prompts:?}"
    );
}

#[test]
fn two_factor_through_keyboard_interactive() {
    let f = Fixture::new(servers!());
    let (password, secret) = (f.password("otp"), f.read("totp_secret"));
    let host = f.host(
        "otp",
        "127.0.0.1",
        22089,
        Settings {
            user: Some("otp".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_t, rx) = f.connect(host, move |p| {
        let Prompt::KeyboardInteractive { questions, .. } = p else {
            return Answer::Cancel;
        };
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs();
        Answer::Text(
            questions
                .iter()
                .map(|q| {
                    Zeroizing::new(if q.text.to_lowercase().contains("password") {
                        password.clone()
                    } else {
                        vaelik_ssh::totp::code(&secret, now).unwrap()
                    })
                })
                .collect(),
        )
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert!(
        prompts
            .iter()
            .all(|p| matches!(p, Prompt::KeyboardInteractive { .. }))
    );
}

#[test]
fn a_saved_host_as_jump() {
    let f = Fixture::new(servers!());
    let common = Settings {
        user: Some("demo".into()),
        identity_files: f.key("id_ed25519"),
        host_key_policy: Some(HostKeyPolicy::AcceptNew),
        ..Settings::default()
    };
    let bastion = f.host("bastion", "127.0.0.1", BASTION, common.clone());
    let target = f.host(
        "target1",
        "target1",
        22,
        Settings {
            route: Some(Route::Jump(vec![Jump::Host(bastion)])),
            ..common
        },
    );
    let (term, rx) = f.connect(target, |_| Answer::Cancel);
    let (result, _) = outcome(&rx);
    assert_eq!(result.unwrap().hops, 2);
    // The bastion's round trip comes with the first check, at once.
    let hops = loop {
        if let Event::Hops { rtt_ms } = rx.recv_timeout(Duration::from_secs(10)).expect("no hops") {
            break rtt_ms;
        }
    };
    assert!(matches!(hops[..], [Some(_)]), "{hops:?}");
    term.text("hostname\n");
    wait_for(&term, "target1");
    assert_eq!(f.app.vault().known_hosts().len(), 2);
    // Each saved hop tells its system by its banner, the jump too.
    assert_eq!(system_of(&f, target).name, "Debian 12");
    assert_eq!(system_of(&f, bastion).name, "Debian 13");
}

/// Connecting tells the system: by the banner, which runs nothing, and
/// from /etc/os-release where the host asks for it (Dropbear's banner says
/// nothing).
#[test]
fn connecting_tells_the_system() {
    let f = Fixture::new(servers!());
    let ubuntu = demo_host(&f, "ubuntu", 22089, None);
    let (_term, rx) = f.connect(ubuntu, |_| Answer::Cancel);
    let (result, _) = outcome(&rx);
    result.unwrap();
    let s = system_of(&f, ubuntu);
    assert_eq!((s.code.as_str(), s.name.as_str()), ("ubu", "Ubuntu 22.04"));
    assert_eq!(s.source, SystemSource::Banner);
    assert!(
        s.evidence.starts_with("SSH-2.0-OpenSSH_8.9p1 Ubuntu"),
        "{s:?}"
    );

    let plain = demo_host(&f, "dropbear", 22200, None);
    let (_term, rx) = f.connect(plain, |_| Answer::Cancel);
    // Connected, and the app can offer to read os-release for it (the two
    // come in either order).
    let (mut connected, mut unknown) = (false, None);
    let deadline = Instant::now() + Duration::from_secs(30);
    while !connected || unknown.is_none() {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left).expect("not connected and told") {
            Event::Connected(_) => connected = true,
            Event::HostsChanged { unknown: u } => unknown = Some(u),
            Event::Closed { failure, .. } => panic!("closed: {failure:?}"),
            _ => {}
        }
    }
    assert_eq!(system_of(&f, plain).code, "?");
    assert_eq!(unknown, Some(vec![plain]));
    // Asked to, it is read from now on, and now over the connection that
    // is up.
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    assert!(runtime.block_on(f.app.read_os_release(plain)).unwrap());
    let h = f.app.vault().host(plain).unwrap().clone();
    assert_eq!(h.settings.read_os_release, Some(true));
    let s = h.system.unwrap();
    assert_eq!(
        (s.code.as_str(), s.source),
        ("alp", SystemSource::OsRelease)
    );
    // Without a connection it waits for the next one.
    let idle = demo_host(&f, "idle", 22299, None);
    assert!(!runtime.block_on(f.app.read_os_release(idle)).unwrap());
    assert_eq!(
        f.app.vault().host(idle).unwrap().settings.read_os_release,
        Some(true)
    );

    let asks = f.host(
        "dropbear-os",
        "127.0.0.1",
        22200,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            read_os_release: Some(true),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(asks, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let s = system_of(&f, asks);
    assert_eq!(s.code, "alp");
    assert!(s.name.starts_with("Alpine Linux 3."), "{s:?}");
    assert_eq!(s.source, SystemSource::OsRelease);
}

#[cfg(unix)]
#[test]
fn a_local_shell() {
    let dir = tempfile::tempdir().unwrap();
    let app = App::open_as(&dir.path().join("data"), Local::from_env()).unwrap();
    let (tx, rx) = channel();
    let ui = Arc::new(Ui {
        app: OnceLock::new(),
        tx: Mutex::new(tx),
        reply: Box::new(|_| Answer::Cancel),
    });
    let term = app.terminal(80, 24, 1000);
    app.open_local(&term, Some("/bin/sh".into()), ui).unwrap();
    assert!(matches!(rx.recv().unwrap(), Event::Started { program } if program == "/bin/sh"));
    term.text("echo local-$((40+2)); exit 3\n");
    wait_for(&term, "local-42");
    let Event::Closed {
        exit_code, failure, ..
    } = rx.recv_timeout(Duration::from_secs(10)).unwrap()
    else {
        panic!("expected the shell to end")
    };
    assert_eq!((exit_code, failure), (Some(3), None));
    assert!(term.poll().is_some());
}

impl Fixture {
    fn sftp(
        &self,
        host: ItemId,
        reply: impl Fn(&Prompt) -> Answer + Send + Sync + 'static,
    ) -> (Arc<vaelik_app::Sftp>, Receiver<Event>) {
        let (tx, rx) = channel();
        let ui = Arc::new(Ui {
            app: OnceLock::new(),
            tx: Mutex::new(tx),
            reply: Box::new(reply),
        });
        let _ = ui.app.set(Arc::downgrade(&self.app));
        let sftp = self.app.sftp();
        self.app.connect_sftp(&sftp, host, ui).unwrap();
        (sftp, rx)
    }
}

/// Runs a browser's calls, which may come from any executor.
fn block_on<F: std::future::Future>(f: F) -> F::Output {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
        .block_on(f)
}

/// A browser for a host with a terminal open goes over the terminal's
/// connection: no password again, and it stays up when the terminal goes.
#[test]
fn sftp_goes_over_the_terminal_connection() {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let host = f.host(
        "password",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, move |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&password),
        _ => Answer::Cancel,
    });
    let terminal = outcome(&rx).0.unwrap();

    let (sftp, events) = f.sftp(host, |p| panic!("asked again: {p:?}"));
    let mut stages = Vec::new();
    let connected = loop {
        match events.recv_timeout(Duration::from_secs(30)).unwrap() {
            Event::Connected(c) => break c,
            Event::Stage { stage, .. } => stages.push(stage),
            Event::Closed { failure, .. } => panic!("{failure:?}"),
            _ => {}
        }
    };
    assert!(!stages.contains(&Stage::Authenticating), "{stages:?}");
    assert_eq!(connected.fingerprint, terminal.fingerprint);
    let home = block_on(sftp.site().home()).unwrap();
    assert_eq!(home, "/home/demo");

    // The terminal ends; the browser keeps the connection.
    term.text("exit\n");
    loop {
        if let Event::Closed { .. } = rx.recv_timeout(Duration::from_secs(10)).unwrap() {
            break;
        }
    }
    drop(term);
    let names: Vec<String> = block_on(sftp.site().list(home))
        .unwrap()
        .into_iter()
        .map(|e| e.name)
        .collect();
    assert!(names.contains(&".profile".to_owned()), "{names:?}");
}

/// A new key's public half put on the server over SFTP (as ssh-copy-id
/// does), once; then that key logs in. The server's file is put back.
#[test]
fn a_public_key_put_on_the_server_then_used() {
    use vaelik_ssh::russh::keys::ssh_key::{Algorithm, LineEnding, PrivateKey};
    let _installer = AUTHORIZED_KEYS_INSTALLER.lock().unwrap();
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let host = f.host(
        "with-password",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (sftp, events) = f.sftp(host, move |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&password),
        _ => Answer::Cancel,
    });
    outcome(&events).0.unwrap();
    let remote = sftp.link().get().unwrap();
    let file = "/home/demo/.ssh/authorized_keys";
    let original = block_on(remote.read_small(file, 1 << 20)).unwrap();

    let keys = tempfile::tempdir().unwrap();
    let key = PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap();
    let path = keys.path().join("id_new");
    std::fs::write(&path, key.to_openssh(LineEnding::LF).unwrap().as_bytes()).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    }
    let line = key.public_key().to_openssh().unwrap();
    let extra = PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap();
    let injected = format!("{line}\n{}", extra.public_key().to_openssh().unwrap());
    let refused = block_on(sftp.site().install_public_key(injected));
    let after_refusal = block_on(remote.read_small(file, 1 << 20)).unwrap();
    let added = block_on(sftp.site().install_public_key(line.clone()));
    let again = block_on(sftp.site().install_public_key(line));

    let with_key = f.host(
        "with-new-key",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![path.display().to_string()]),
            identities_only: Some(true),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(with_key, |p| panic!("asked: {p:?}"));
    let logged_in = outcome(&rx).0;

    // Put the server's file back before checking anything; whole, since
    // other tests log in with it meanwhile.
    if let Some(bytes) = &original {
        let next = format!("{file}.restore");
        block_on(remote.write_all(&next, bytes, 0o600)).unwrap();
        block_on(remote.rename(&next, file, true)).unwrap();
    }
    assert!(added.unwrap(), "the key went in");
    assert!(refused.is_err(), "a second key must be rejected");
    assert_eq!(
        after_refusal, original,
        "invalid input must not change authorized_keys"
    );
    assert!(!again.unwrap(), "a key already there is not added again");
    logged_in.unwrap();
}

/// Without a terminal, a browser connects on its own; transfers go through
/// the app and outlive the browser.
#[test]
fn sftp_on_its_own_and_transfers_that_outlive_it() {
    use vaelik_app::files::{Direction, JobState, OnConflict, Request};
    let f = Fixture::new(servers!());
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (sftp, events) = f.sftp(host, |_| Answer::Cancel);
    outcome(&events).0.unwrap();
    let dir = format!("/home/demo/vk-app-sftp-{}", std::process::id());
    block_on(sftp.site().remove(vec![dir.clone()])).unwrap();
    block_on(sftp.site().mkdir(dir.clone())).unwrap();

    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("data.bin");
    std::fs::write(&file, vec![7u8; 5 << 20]).unwrap();
    let id = f.app.transfer(
        &sftp.site(),
        Request::one(
            Direction::Upload,
            file.display().to_string(),
            dir.clone(),
            OnConflict::Replace,
        ),
    );
    // Closed at once: the transfer still has its connection.
    let link = sftp.link();
    drop(sftp);
    let job = block_on(f.app.transfers().wait(id)).unwrap();
    assert_eq!(job.state, JobState::Done, "{:?}", job.error);
    assert_eq!(job.host, "bastion");

    // And then nobody does, though the job is still in the queue (CX-115).
    let deadline = Instant::now() + Duration::from_secs(10);
    while link.get().is_some() {
        assert!(Instant::now() < deadline, "the connection is still there");
        std::thread::sleep(Duration::from_millis(20));
    }

    // A browser opened again takes up the same link.
    let (again, events) = f.sftp(host, |_| Answer::Cancel);
    outcome(&events).0.unwrap();
    assert!(Arc::ptr_eq(&again.link(), &link));
    let got = block_on(again.site().stat(format!("{dir}/data.bin")));
    assert_eq!(got.unwrap().unwrap().size, 5 << 20);
    let conflicts = block_on(again.site().conflicts(
        Direction::Upload,
        vec![file.display().to_string()],
        dir.clone(),
        Arc::default(),
    ))
    .unwrap();
    assert_eq!(conflicts.len(), 1);
    assert_eq!(conflicts[0].theirs.size, 5 << 20);
    block_on(again.site().remove(vec![dir])).unwrap();
}

/// A big copy up on the connection of a terminal, moving, and what it takes to
/// cut it.
struct BigCopy {
    /// `None` once the browser is closed.
    sftp: Option<Arc<vaelik_app::Sftp>>,
    host: ItemId,
    id: u64,
    dir: String,
    /// The connection's process, on the server.
    pid: String,
    _term: Arc<Terminal>,
    _local: tempfile::TempDir,
}

const BIG: u64 = 256 << 20;

impl BigCopy {
    fn start(f: &Fixture, name: &str) -> Self {
        use vaelik_app::files::{Direction, OnConflict, Request};
        let host = f.host(
            "bastion",
            "127.0.0.1",
            BASTION,
            Settings {
                user: Some("demo".into()),
                identity_files: f.key("id_ed25519"),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Settings::default()
            },
        );
        let (term, shell) = f.connect(host, |_| Answer::Cancel);
        outcome(&shell).0.unwrap();
        let pid = bastion_pid(&term);
        let (sftp, files) = f.sftp(host, |_| Answer::Cancel);
        outcome(&files).0.unwrap();
        let dir = format!("/home/demo/vk-app-{name}-{}", std::process::id());
        block_on(sftp.site().remove(vec![dir.clone()])).unwrap();
        block_on(sftp.site().mkdir(dir.clone())).unwrap();
        let local = tempfile::tempdir().unwrap();
        let file = local.path().join("big.bin");
        (std::fs::File::create(&file).unwrap())
            .set_len(BIG)
            .unwrap();
        let source = file.display().to_string();
        let request = Request::one(Direction::Upload, source, dir.clone(), OnConflict::Unasked);
        let id = f.app.transfer(&sftp.site(), request);
        let copy = Self {
            sftp: Some(sftp),
            host,
            id,
            dir,
            pid,
            _term: term,
            _local: local,
        };
        copy.until(f, "moving", |j| j.done > 0);
        copy
    }

    /// The job, once it is as `wanted`.
    fn until(
        &self,
        f: &Fixture,
        what: &str,
        wanted: impl Fn(&vaelik_app::files::JobView) -> bool,
    ) -> vaelik_app::files::JobView {
        let deadline = Instant::now() + Duration::from_secs(120);
        loop {
            let mut jobs = f.app.transfers().jobs().into_iter();
            let job = jobs.find(|j| j.id == self.id).unwrap();
            if wanted(&job) {
                return job;
            }
            assert!(Instant::now() < deadline, "not {what}: {job:?}");
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// Cuts it, and waits until it says that it waits for `what`.
    fn cut(&self, f: &Fixture, what: vaelik_app::files::Wait) {
        use vaelik_app::files::{Error, JobState};
        kill_bastion(&self.pid);
        let job = self.until(f, "cut", |j| j.waits == Some(what));
        let lost = (JobState::Failed, Some(Error::Lost));
        assert_eq!((job.state, job.error), lost);
        assert!(job.done < BIG);
    }

    /// Waits until it is whole, by itself, and takes it away.
    fn done(&self, f: &Fixture, sftp: &vaelik_app::Sftp) {
        use vaelik_app::files::JobState;
        let done = self.until(f, "done", |j| j.state == JobState::Done);
        assert_eq!((done.done, done.uncopied), (BIG, 0));
        let copied = block_on(sftp.site().stat(format!("{}/big.bin", self.dir)));
        assert_eq!(copied.unwrap().unwrap().size, BIG);
        block_on(sftp.site().remove(vec![self.dir.clone()])).unwrap();
    }
}

/// DT-105: nobody touches the queue, and the copy ends.
#[test]
fn a_cut_copy_goes_on_by_itself() {
    use vaelik_app::files::Wait;
    let f = Fixture::new(servers!());
    let copy = BigCopy::start(&f, "goes-on");
    copy.cut(&f, Wait::Connection);
    copy.done(&f, copy.sftp.as_ref().unwrap());
}

/// With the vault locked nothing connects, and so nothing goes on until it
/// opens.
#[test]
fn a_copy_cut_with_the_vault_locked_goes_on_once_it_opens() {
    use vaelik_app::files::{JobState, Wait};
    let f = Fixture::new(servers!());
    encrypt_fixture(&f);
    let copy = BigCopy::start(&f, "locked");
    f.app.lock_vault().unwrap();
    copy.cut(&f, Wait::Connection);
    std::thread::sleep(Duration::from_secs(3));
    let still = copy.until(&f, "the same", |_| true);
    let waiting = (JobState::Failed, Some(Wait::Connection));
    assert_eq!((still.state, still.waits), waiting);
    f.app
        .security()
        .unlock(b"Meteor-7-Parchment-Unfurl-Quartz-92!")
        .unwrap();
    copy.done(&f, copy.sftp.as_ref().unwrap());
}

/// With its tab closed nobody connects again for it. The next browser to the
/// same host takes up its link, and it goes on.
#[test]
fn a_copy_left_by_a_closed_tab_goes_on_when_the_host_opens_again() {
    use vaelik_app::files::Wait;
    let f = Fixture::new(servers!());
    let mut copy = BigCopy::start(&f, "closed-tab");
    let link = copy.sftp.take().unwrap().link();
    copy.cut(&f, Wait::Browser);
    assert_eq!(f.app.transfers().at_stake(), 0, "it does not go by itself");
    let (again, events) = f.sftp(copy.host, |_| Answer::Cancel);
    outcome(&events).0.unwrap();
    assert!(Arc::ptr_eq(&again.link(), &link));
    copy.done(&f, &again);
}

/// A host edited while its tab is open is another server the next time it
/// connects. What was cut on the first one was answered about that one, and
/// stays there until somebody opens it again.
#[test]
fn a_cut_copy_does_not_go_on_in_another_server() {
    use vaelik_app::files::{Direction, Error, JobState, OnConflict, Request, Wait};
    const OTHER: u16 = 22089;
    let f = Fixture::new(servers!());
    let copy = BigCopy::start(&f, "edited");
    let sftp = copy.sftp.as_ref().unwrap();
    let link = sftp.link();
    let first = sftp.server().unwrap();
    // It would find where to go there too.
    let other = f.host(
        "other",
        "127.0.0.1",
        OTHER,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (there, files) = f.sftp(other, |_| Answer::Cancel);
    outcome(&files).0.unwrap();
    block_on(there.site().remove(vec![copy.dir.clone()])).unwrap();
    block_on(there.site().mkdir(copy.dir.clone())).unwrap();

    let edit = |port| {
        let mut vault = f.app.vault();
        let item = vault.get(copy.host).unwrap();
        let (rev, Data::Host(mut h)) = (item.rev, item.body.data.clone()) else {
            unreachable!()
        };
        h.settings.port = Some(port);
        vault.update(copy.host, rev, Data::Host(h)).unwrap();
    };
    edit(OTHER);
    copy.cut(&f, Wait::Connection);
    // The tab makes a folder there as soon as it is back.
    let made = format!("{}/made", copy.dir);
    let deadline = Instant::now() + Duration::from_secs(60);
    loop {
        let went = block_on(sftp.site().mkdir(made.clone()));
        if block_on(there.site().stat(made.clone())).unwrap().is_some() {
            break;
        }
        assert!(Instant::now() < deadline, "the tab is not back: {went:?}");
        std::thread::sleep(Duration::from_millis(50));
    }
    // Time for what must not happen.
    std::thread::sleep(Duration::from_secs(2));
    let left = copy.until(&f, "as it was", |_| true);
    assert_eq!(
        (left.state, left.error, left.waits),
        (JobState::Failed, Some(Error::Lost), Some(Wait::Browser))
    );
    let names = || -> Vec<String> {
        let entries = block_on(there.site().list(copy.dir.clone())).unwrap();
        entries.into_iter().map(|e| e.name).collect()
    };
    assert_eq!(names(), ["made"]);
    // Nor is what was on view of the first one deleted here.
    assert_eq!(sftp.on(&first).err(), Some(Error::Elsewhere));
    // What is asked for now is for the server there is now.
    let local = tempfile::tempdir().unwrap();
    let file = local.path().join("now.txt");
    std::fs::write(&file, b"now").unwrap();
    let source = file.display().to_string();
    let dest = made.clone();
    let id = (f.app).transfer(
        &sftp.site(),
        Request::one(Direction::Upload, source, dest, OnConflict::Unasked),
    );
    let done = block_on(f.app.transfers().wait(id)).unwrap();
    assert_eq!(done.state, JobState::Done, "{:?}", done.error);
    let now = block_on(there.site().stat(format!("{made}/now.txt"))).unwrap();
    assert_eq!(now.unwrap().size, 3);
    assert_eq!(
        copy.until(&f, "as it was", |_| true).state,
        JobState::Failed
    );
    block_on(there.site().remove(vec![copy.dir.clone()])).unwrap();

    // The first server is back in its place, and so is what was left on it.
    edit(BASTION);
    let (again, events) = f.sftp(copy.host, |_| Answer::Cancel);
    outcome(&events).0.unwrap();
    assert!(Arc::ptr_eq(&again.link(), &link));
    copy.done(&f, &again);
}

// ----------------------------------------------------------------- tunnels

use std::io::{Read, Write};
use vaelik_app::vault::proto::{ForwardKind, PortForward, Proxy, ProxyServer};
use vaelik_app::{RefusedWhy, TunnelError, TunnelState};

impl Fixture {
    fn tunnel(
        &self,
        host: ItemId,
        kind: ForwardKind,
        port: u16,
        dest: Option<(&str, u16)>,
        autostart: bool,
    ) -> ItemId {
        self.app
            .vault()
            .create(Data::PortForward(PortForward {
                label: format!("{kind:?} {port}"),
                host,
                kind,
                listen_port: port,
                listen_address: None,
                dest_host: dest.map(|(h, _)| h.to_owned()),
                dest_port: dest.map(|(_, p)| p),
                autostart,
                source: None,
                imported: None,
                extra: Default::default(),
            }))
            .unwrap()
    }

    fn state(&self, id: ItemId) -> TunnelState {
        self.app
            .tunnels()
            .into_iter()
            .find(|t| t.id == id)
            .unwrap()
            .state
    }

    fn wait_state(&self, id: ItemId, done: impl Fn(&TunnelState) -> bool) -> TunnelState {
        let deadline = Instant::now() + Duration::from_secs(20);
        loop {
            let s = self.state(id);
            if done(&s) {
                return s;
            }
            assert!(Instant::now() < deadline, "tunnel stuck in {s:?}");
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// Opens a tunnel, answering questions with `reply`.
    fn open_tunnel(
        &self,
        id: ItemId,
        reply: impl Fn(&Prompt) -> Answer + Send + Sync + 'static,
    ) -> Receiver<Event> {
        let (tx, rx) = channel();
        let ui = Arc::new(Ui {
            app: OnceLock::new(),
            tx: Mutex::new(tx),
            reply: Box::new(reply),
        });
        let _ = ui.app.set(Arc::downgrade(&self.app));
        self.app.open_tunnel(id, ui).unwrap();
        rx
    }

    fn bastion(&self) -> ItemId {
        self.host(
            "bastion",
            "127.0.0.1",
            BASTION,
            Settings {
                user: Some("demo".into()),
                identity_files: self.key("id_ed25519"),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Settings::default()
            },
        )
    }
}

/// A port that nobody has, nor will be given: it is below those that the
/// system hands out, to a connection or to who asks for any (from 32768 on
/// Linux, from 49152 on the others). One of those may be taken by another test
/// before the one that asked for it listens there.
fn free_port() -> u16 {
    static NEXT: AtomicU16 = AtomicU16::new(24_000);
    loop {
        let port = NEXT.fetch_add(1, Ordering::Relaxed);
        assert!(port < 32_768, "no port left");
        if std::net::TcpListener::bind(("127.0.0.1", port)).is_ok() {
            return port;
        }
    }
}

/// The first bytes a server sends on `port`: an SSH banner, say.
fn banner(stream: &mut std::net::TcpStream) -> String {
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    let mut buf = [0u8; 64];
    let n = stream.read(&mut buf).unwrap();
    String::from_utf8_lossy(&buf[..n]).into_owned()
}

/// Local (-L) and dynamic (-D) tunnels reach the bastion's own SSH server.
#[test]
fn local_and_dynamic_tunnels() {
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let rx = f.open_tunnel(local, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    assert_eq!(
        f.state(local),
        TunnelState::Open {
            port,
            connections: 0,
            refused: None,
            out_of_files: false
        }
    );
    let mut s = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
    assert!(
        banner(&mut s).starts_with("SSH-2.0-OpenSSH"),
        "through the tunnel"
    );
    f.wait_state(local, |s| {
        matches!(s, TunnelState::Open { connections: 1, .. })
    });
    drop(s);

    // A SOCKS5 proxy whose connections leave from the bastion.
    let socks_port = free_port();
    let dynamic = f.tunnel(host, ForwardKind::Dynamic, socks_port, None, false);
    let rx = f.open_tunnel(dynamic, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    let stream = rt
        .block_on(vaelik_ssh::forward::socks5_connect(
            socks_port,
            "127.0.0.1",
            22,
        ))
        .unwrap();
    let mut s = stream.into_std().unwrap();
    s.set_nonblocking(false).unwrap();
    assert!(banner(&mut s).starts_with("SSH-2.0-OpenSSH"));

    // Taken: the second one cannot listen.
    let clash = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let rx = f.open_tunnel(clash, |_| Answer::Cancel);
    assert!(outcome(&rx).0.is_err());
    assert_eq!(
        f.state(clash),
        TunnelState::Failed {
            error: TunnelError::PortInUse {
                port,
                remote: false
            },
            on_connect: false
        }
    );
    assert!(f.app.free_port_near(None, port).is_some_and(|p| p > port));

    // Closed, the port is free again.
    f.app.close_tunnel(local);
    assert_eq!(f.state(local), TunnelState::Closed);
    let deadline = Instant::now() + Duration::from_secs(5);
    while std::net::TcpListener::bind(("127.0.0.1", port)).is_err() {
        assert!(Instant::now() < deadline, "still listening");
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// A tunnel to `localhost` listens on both loopbacks; closing it cuts the
/// connections going through it, not just new ones.
#[test]
fn closing_a_tunnel_cuts_its_connections() {
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    outcome(&f.open_tunnel(local, |_| Answer::Cancel))
        .0
        .unwrap();
    let mut s = std::net::TcpStream::connect(("::1", port)).unwrap();
    assert!(banner(&mut s).starts_with("SSH-2.0-OpenSSH"), "over IPv6");
    f.wait_state(local, |s| {
        matches!(s, TunnelState::Open { connections: 1, .. })
    });

    f.app.close_tunnel(local);
    let mut rest = [0u8; 64];
    match s.read(&mut rest) {
        Ok(0) => {}
        Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => {}
        other => panic!("still connected: {other:?}"),
    }
}

/// Closed while it was connecting (a question pending): it stays closed,
/// whatever the connection does next.
#[test]
fn a_tunnel_closed_while_opening_stays_closed() {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let host = f.host(
        "with password",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let app = Arc::downgrade(&f.app);
    let rx = f.open_tunnel(local, move |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => {
            app.upgrade().unwrap().close_tunnel(local);
            text(&password)
        }
        _ => Answer::Cancel,
    });
    assert_eq!(outcome(&rx).0.unwrap_err(), None, "closed, not failed");
    assert_eq!(f.state(local), TunnelState::Closed);
    assert!(std::net::TcpListener::bind(("127.0.0.1", port)).is_ok());
}

/// Only records what it is told: its questions stay unanswered.
struct Listens(Mutex<Sender<Event>>);

impl EventSink for Listens {
    fn send(&self, event: Event) {
        let _ = self.0.lock().unwrap().send(event);
    }
}

/// The bastion through `relay`, with a password to type.
fn password_host(f: &Fixture, relay: &Relay) -> ItemId {
    f.host(
        "with password",
        "127.0.0.1",
        relay.port,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    )
}

fn is_open(s: &TunnelState) -> bool {
    matches!(s, TunnelState::Open { .. })
}

fn is_free(port: u16) -> bool {
    std::net::TcpListener::bind(("127.0.0.1", port)).is_ok()
}

fn assert_goes_through(port: u16) {
    let mut s = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
    assert!(banner(&mut s).starts_with("SSH-2.0-OpenSSH"));
}

/// CX-110: closed with its question on screen, the login ends there: the
/// question is withdrawn, whoever opened it is told, and opening it again
/// starts over.
#[test]
fn closing_a_tunnel_that_asks_ends_its_login() {
    closed_while_it_asks(HostKeyPolicy::AcceptNew);
}

/// The host key's question too, which another task asks.
#[test]
fn closing_a_tunnel_that_asks_about_a_host_key_ends_its_login() {
    closed_while_it_asks(HostKeyPolicy::Ask);
}

fn closed_while_it_asks(policy: HostKeyPolicy) {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let relay = Relay::to(BASTION);
    let host = f.host(
        "asks",
        "127.0.0.1",
        relay.port,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(policy),
            ..Settings::default()
        },
    );
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let (tx, rx) = channel();
    let sink = Arc::new(Listens(Mutex::new(tx)));
    f.app
        .open_tunnel(local, Arc::clone(&sink) as Arc<dyn EventSink>)
        .unwrap();
    let asked = loop {
        match rx.recv_timeout(Duration::from_secs(20)).expect("no prompt") {
            Event::Prompt { id, prompt } => {
                let of_key = matches!(prompt, Prompt::HostKey { .. });
                assert_eq!(of_key, policy == HostKeyPolicy::Ask, "{prompt:?}");
                break id;
            }
            Event::Closed { failure, .. } => panic!("did not ask: {failure:?}"),
            _ => {}
        }
    };
    f.app.close_tunnel(local);
    assert_eq!(outcome(&rx).0.unwrap_err(), None, "closed, not failed");
    // Nothing of that login is left.
    let deadline = Instant::now() + Duration::from_secs(5);
    while Arc::strong_count(&sink) > 1 {
        assert!(Instant::now() < deadline, "it goes on");
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(!f.app.answer(asked, Answer::Accept), "still waiting");
    assert_eq!(f.state(local), TunnelState::Closed);

    let rx = f.open_tunnel(local, move |p| match p {
        Prompt::HostKey { .. } => Answer::Accept,
        _ => text(&password),
    });
    outcome(&rx).0.unwrap();
    assert_goes_through(port);
}

/// CX-104: with no terminal to come back with, a tunnel opened by hand does
/// so on its own, as many times as it is cut.
#[test]
fn a_tunnel_opened_by_hand_comes_back_after_a_cut() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let rx = f.open_tunnel(local, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    for _ in 0..2 {
        relay.cut();
        assert_eq!(
            f.wait_state(local, |s| !is_open(s)),
            TunnelState::Reconnecting { waiting: false }
        );
        assert_eq!(f.app.open_tunnels(), 1, "quitting would end it");
        f.wait_state(local, is_open);
        assert_goes_through(port);
    }
    f.app.close_tunnel(local);
    assert_eq!(f.state(local), TunnelState::Closed);
}

/// Those of a host that shared its connection share the one they come back
/// over: whichever is first logs in, once.
#[test]
fn tunnels_cut_together_come_back_over_one_login() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let tunnels = [(); 4].map(|()| {
        let port = free_port();
        let dest = Some(("127.0.0.1", 22));
        (f.tunnel(host, ForwardKind::Local, port, dest, false), port)
    });
    for (id, _) in tunnels {
        outcome(&f.open_tunnel(id, |_| Answer::Cancel)).0.unwrap();
    }
    relay.cut();
    for (id, _) in tunnels {
        f.wait_state(id, |s| !is_open(s));
    }
    for (id, _) in tunnels {
        f.wait_state(id, is_open);
    }
    // Both ends of one connection.
    assert_eq!(relay.through.lock().unwrap().len(), 2);
    for (_, port) in tunnels {
        assert_goes_through(port);
    }
}

/// A security key listed first, that the server does not know: nobody is
/// there to touch it, and the next key logs in as it does by hand.
#[test]
fn a_security_key_in_the_way_does_not_keep_a_tunnel_from_coming_back() {
    let f = Fixture::new(servers!());
    let soft = Arc::new(vaelik_fido::soft::SoftKeys::new());
    f.app.set_security_keys(soft.clone());
    let key = vaelik_fido::new_key(&*soft, vaelik_fido::Kind::Ed25519, "unknown", None, false)
        .unwrap()
        .to_openssh(vaelik_ssh::russh::keys::ssh_key::LineEnding::LF)
        .unwrap();
    let keys = tempfile::tempdir().unwrap();
    let path = keys.path().join("id_ed25519_sk");
    std::fs::write(&path, key.as_bytes()).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    }
    let relay = Relay::to(BASTION);
    let host = f.host(
        "two-keys",
        "127.0.0.1",
        relay.port,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![
                path.display().to_string(),
                f.key("id_ed25519").unwrap().remove(0),
            ]),
            identities_only: Some(true),
            agent: Some(vaelik_app::vault::proto::Agent::Off),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let port = free_port();
    let dest = Some(("127.0.0.1", 22));
    let local = f.tunnel(host, ForwardKind::Local, port, dest, false);
    let (opened, prompts) = outcome(&f.open_tunnel(local, |_| Answer::Cancel));
    opened.unwrap();
    assert!(prompts.is_empty(), "{prompts:?}");
    relay.cut();
    f.wait_state(local, |s| !is_open(s));
    f.wait_state(local, is_open);
    assert_goes_through(port);
}

/// Closed while it was coming back, it does not.
#[test]
fn a_tunnel_closed_after_a_cut_stays_closed() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let rx = f.open_tunnel(local, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    relay.cut();
    f.wait_state(local, |s| !is_open(s));
    f.app.close_tunnel(local);
    // It would have been back by now.
    std::thread::sleep(Duration::from_secs(4));
    assert_eq!(f.state(local), TunnelState::Closed);
    assert_eq!(f.app.open_tunnels(), 0);
    assert!(is_free(port));
}

/// The login takes a password: cut, the tunnel asks nothing by itself, and
/// is back with the host's next connection, or by hand.
#[test]
fn a_tunnel_that_needs_a_password_waits_for_its_host() {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let relay = Relay::to(BASTION);
    let host = password_host(&f, &relay);
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    let answer = move |p: &Prompt| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&password),
        _ => Answer::Cancel,
    };
    let by_hand = f.open_tunnel(local, answer.clone());
    outcome(&by_hand).0.unwrap();
    let waits = || {
        relay.cut();
        let waiting = TunnelState::Reconnecting { waiting: true };
        f.wait_state(local, |s| *s == waiting);
        std::thread::sleep(Duration::from_secs(2));
        assert_eq!(f.state(local), waiting);
        assert!(is_free(port));
    };
    waits();
    let more: Vec<_> = by_hand.try_iter().collect();
    let asks = |e: &Event| matches!(e, Event::Prompt { .. } | Event::Closed { .. });
    assert!(!more.iter().any(asks), "{more:?}");

    let (term, shell) = f.connect(host, answer.clone());
    outcome(&shell).0.unwrap();
    f.wait_state(local, is_open);
    assert_goes_through(port);

    drop(term);
    waits();
    let (connected, prompts) = outcome(&f.open_tunnel(local, answer));
    connected.unwrap();
    assert!(!prompts.is_empty(), "by hand it asks");
    assert_goes_through(port);
}

/// Cut with the vault locked, it tries nothing until that opens.
#[test]
fn a_tunnel_cut_with_the_vault_locked_waits_for_it() {
    let f = Fixture::new(servers!());
    encrypt_fixture(&f);
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let port = free_port();
    let local = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        false,
    );
    outcome(&f.open_tunnel(local, |_| Answer::Cancel))
        .0
        .unwrap();
    f.app.lock_vault().unwrap();
    relay.cut();
    std::thread::sleep(Duration::from_secs(4));
    assert!(relay.through.lock().unwrap().is_empty(), "tried locked");
    f.app
        .security()
        .unlock(b"Meteor-7-Parchment-Unfurl-Quartz-92!")
        .unwrap();
    f.wait_state(local, is_open);
    assert_goes_through(port);
}

/// One that opens on connect does so with the host's next connection, even
/// if nothing had noticed yet that the one it was on is gone.
#[test]
fn a_dead_connection_does_not_keep_a_tunnel_from_opening_with_the_next() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let host = demo_host(&f, "bastion", relay.port, None);
    let port = free_port();
    let auto = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        true,
    );
    let (first, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    f.wait_state(auto, is_open);
    drop(first);
    relay.cut();
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    // Time for whoever looks at the first connection to do so.
    std::thread::sleep(Duration::from_secs(2));
    assert!(is_open(&f.state(auto)), "{:?}", f.state(auto));
    assert_goes_through(port);
}

/// A browser through a SOCKS tunnel opens hundreds of connections at once:
/// the tunnel answers them all and is still there after. (To a closed port
/// of the server: hundreds at its sshd would make it drop the other
/// tests' connections, `MaxStartups`.)
///
/// They come a hundred at a time, and are all open before any asks for
/// anything. macOS keeps 128 at most waiting for a program to accept them
/// (`kern.ipc.somaxconn`), and with SYN cookies on, as a Mac has them and
/// GitHub's do not (`net.inet.tcp.syncookie`), it resets those that come
/// when there is no room. The tunnel never hears of them, and there is
/// nothing it can do: with 300 in the same instant, one of every ten runs on
/// a Mac lost some. A hundred always fit.
#[test]
fn a_socks_tunnel_takes_a_browser_s_load() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let port = free_port();
    let socks = f.tunnel(host, ForwardKind::Dynamic, port, None, false);
    outcome(&f.open_tunnel(socks, |_| Answer::Cancel))
        .0
        .unwrap();
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap();
    let open = rt.block_on(async {
        let room = Arc::new(tokio::sync::Semaphore::new(100));
        let mut all = tokio::task::JoinSet::new();
        for _ in 0..300 {
            let room = Arc::clone(&room);
            all.spawn(async move {
                let _waiting = room.acquire().await.unwrap();
                let mut s = tokio::net::TcpStream::connect(("127.0.0.1", port)).await?;
                s.write_all(&[5, 1, 0]).await?;
                let mut hello = [0; 2];
                // Whoever is answered has been accepted.
                s.read_exact(&mut hello).await?;
                std::io::Result::Ok((s, hello))
            });
        }
        all.join_all().await
    });
    let open: Vec<_> = open.into_iter().map(Result::unwrap).collect();
    assert!(open.iter().all(|(_, hello)| *hello == [5, 0]));
    f.wait_state(socks, |s| {
        matches!(
            s,
            TunnelState::Open {
                connections: 300,
                ..
            }
        )
    });
    let answered = rt.block_on(async {
        let mut all = tokio::task::JoinSet::new();
        for (mut s, _) in open {
            all.spawn(async move {
                s.write_all(&[5, 1, 0, 1, 127, 0, 0, 1, 0, 9]).await?;
                let mut answer = [0; 10];
                s.read_exact(&mut answer).await?;
                std::io::Result::Ok(answer)
            });
        }
        let answers = all.join_all().await.into_iter().map(Result::unwrap);
        // Each gets its own: that it could not be reached.
        answers.filter(|a| a[0] == 5 && a[1] != 0).count()
    });
    assert_eq!(answered, 300);
    let ended = f.wait_state(socks, |s| {
        matches!(s, TunnelState::Open { connections: 0, .. })
    });
    let last = match ended {
        TunnelState::Open {
            refused: Some(last),
            ..
        } => last,
        other => panic!("{other:?}"),
    };
    assert_eq!((last.count, last.why), (300, RefusedWhy::Unreachable));
    assert_eq!(last.destination, "127.0.0.1:9");
    // Still taking connections.
    let stream = rt
        .block_on(vaelik_ssh::forward::socks5_connect(port, "127.0.0.1", 22))
        .unwrap();
    let mut s = stream.into_std().unwrap();
    s.set_nonblocking(false).unwrap();
    assert!(banner(&mut s).starts_with("SSH-2.0-OpenSSH"));
}

/// Remote (-R): the server's port leads to an echo server here.
#[test]
fn remote_tunnel() {
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let echo = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let echo_port = echo.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for s in echo.incoming() {
            let Ok(mut s) = s else { return };
            let mut buf = [0u8; 64];
            if let Ok(n) = s.read(&mut buf) {
                let _ = s.write_all(&buf[..n]);
            }
        }
    });
    let server_port = 20000 + (std::process::id() % 10000) as u16;
    let id = f.tunnel(
        host,
        ForwardKind::Remote,
        server_port,
        Some(("127.0.0.1", echo_port)),
        false,
    );
    let rx = f.open_tunnel(id, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    // From the server, through it.
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    term.text(&format!(
        "echo hola | nc -q1 127.0.0.1 {server_port} | sed 's/^/got-/'\n"
    ));
    wait_for(&term, "got-hola");
    f.app.close_tunnel(id);
}

/// CX-113: the same as a local one's. A terminal keeps the connection to the
/// host, which is what used to keep them going; and each is told as it comes.
#[test]
fn closing_a_remote_tunnel_cuts_its_connections() {
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let here = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let dest = here.local_addr().unwrap().port();
    let server_port = 34000 + (std::process::id() % 2000) as u16;
    let id = f.tunnel(
        host,
        ForwardKind::Remote,
        server_port,
        Some(("127.0.0.1", dest)),
        false,
    );
    outcome(&f.open_tunnel(id, |_| Answer::Cancel)).0.unwrap();
    let told = Arc::new(AtomicU32::new(0));
    let tell = Arc::clone(&told);
    f.app.watch_tunnels(Arc::new(move || {
        tell.fetch_add(1, Ordering::SeqCst);
    }));

    // On the server, one that stays for as long as it is let.
    let (tx, came) = channel();
    std::thread::spawn(move || tx.send(here.accept().unwrap().0));
    term.text(&format!(
        "nc -d 127.0.0.1 {server_port}; echo cut-$((6*7))\n"
    ));
    let mut s = came
        .recv_timeout(Duration::from_secs(20))
        .expect("nothing came through it");
    s.write_all(b"from-here\n").unwrap();
    wait_for(&term, "from-here");
    f.wait_state(id, |s| {
        matches!(s, TunnelState::Open { connections: 1, .. })
    });
    assert!(told.load(Ordering::SeqCst) > 0, "nobody was told");

    f.app.close_tunnel(id);
    s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
    match s.read(&mut [0u8; 64]) {
        Ok(0) => {}
        Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => {}
        other => panic!("still connected: {other:?}"),
    }
    // There too, and nothing else of that connection.
    wait_for(&term, "cut-42");
    term.text("echo still-$((6*7))\n");
    wait_for(&term, "still-42");
}

/// The server takes a moment to let go of the port: opening it again waits
/// for that, also when it was closed while it opened.
#[test]
fn a_remote_tunnel_closed_and_opened_at_once_has_its_port() {
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let server_port = 38000 + (std::process::id() % 2000) as u16;
    let dest = Some(("127.0.0.1", free_port()));
    let id = f.tunnel(host, ForwardKind::Remote, server_port, dest, false);
    for i in 0..20 {
        let given_up = f.open_tunnel(id, |_| Answer::Cancel);
        // Each time it gets a little further.
        std::thread::sleep(Duration::from_micros(250 * i));
        f.app.close_tunnel(id);
        drop(given_up);
        let opened = outcome(&f.open_tunnel(id, |_| Answer::Cancel)).0;
        assert!(opened.is_ok(), "{i}: {opened:?}");
        f.app.close_tunnel(id);
    }
}

/// Nothing answers where it leads: whoever connected on the server is let
/// go of instead of left waiting, and the tunnel stays.
#[test]
fn a_remote_tunnel_that_leads_to_nothing_says_no() {
    let f = Fixture::new(servers!());
    let host = f.bastion();
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let server_port = 36000 + (std::process::id() % 2000) as u16;
    let id = f.tunnel(
        host,
        ForwardKind::Remote,
        server_port,
        Some(("127.0.0.1", free_port())),
        false,
    );
    outcome(&f.open_tunnel(id, |_| Answer::Cancel)).0.unwrap();
    term.text(&format!(
        "nc -d 127.0.0.1 {server_port}; echo gone-$((6*7))\n"
    ));
    wait_for(&term, "gone-42");
    f.wait_state(id, |s| {
        matches!(s, TunnelState::Open { connections: 0, .. })
    });
}

/// After a cut the server can keep the port for the connection that was
/// lost for a while: the tunnel waits for it instead of ending.
#[test]
fn a_remote_tunnel_waits_for_a_server_that_holds_its_port() {
    let f = Fixture::new(servers!());
    let relay = Relay::to(BASTION);
    let port = 30000 + (std::process::id() % 2000) as u16;
    let dest = Some(("127.0.0.1", 22));
    let host = demo_host(&f, "relayed", relay.port, None);
    let cut = f.tunnel(host, ForwardKind::Remote, port, dest, false);
    outcome(&f.open_tunnel(cut, |_| Answer::Cancel)).0.unwrap();

    relay.down.store(true, Ordering::SeqCst);
    relay.cut();
    f.wait_state(cut, |s| !is_open(s));
    // Another one takes the port as soon as the server lets go of it.
    let holder = f.tunnel(f.bastion(), ForwardKind::Remote, port, dest, false);
    let deadline = Instant::now() + Duration::from_secs(10);
    while outcome(&f.open_tunnel(holder, |_| Answer::Cancel))
        .0
        .is_err()
    {
        assert!(Instant::now() < deadline, "the server kept the port");
        std::thread::sleep(Duration::from_millis(100));
    }
    relay.down.store(false, Ordering::SeqCst);
    // Time enough for a try that finds the port taken.
    std::thread::sleep(Duration::from_secs(9));
    assert_eq!(
        f.state(cut),
        TunnelState::Reconnecting { waiting: false },
        "gave up"
    );
    f.app.close_tunnel(holder);
    f.wait_state(cut, is_open);
}

/// Opened by hand while it waited for its host, it waits for the port as
/// well: the login that was just answered is not thrown away.
#[test]
fn a_remote_tunnel_opened_by_hand_as_it_comes_back_waits_for_its_port() {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let relay = Relay::to(BASTION);
    let port = 32000 + (std::process::id() % 2000) as u16;
    let dest = Some(("127.0.0.1", 22));
    let host = password_host(&f, &relay);
    let cut = f.tunnel(host, ForwardKind::Remote, port, dest, false);
    let answer = move |p: &Prompt| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&password),
        _ => Answer::Cancel,
    };
    outcome(&f.open_tunnel(cut, answer.clone())).0.unwrap();
    relay.cut();
    f.wait_state(cut, |s| *s == TunnelState::Reconnecting { waiting: true });
    let holder = f.tunnel(f.bastion(), ForwardKind::Remote, port, dest, false);
    let deadline = Instant::now() + Duration::from_secs(10);
    while outcome(&f.open_tunnel(holder, |_| Answer::Cancel))
        .0
        .is_err()
    {
        assert!(Instant::now() < deadline, "the server kept the port");
        std::thread::sleep(Duration::from_millis(100));
    }

    let (opened, prompts) = outcome(&f.open_tunnel(cut, answer));
    assert!(matches!(opened, Err(Some(_))), "{opened:?}");
    assert_eq!(prompts.len(), 1, "{prompts:?}");
    assert_eq!(f.state(cut), TunnelState::Reconnecting { waiting: false });
    f.app.close_tunnel(holder);
    f.wait_state(cut, is_open);
}

/// A tunnel that opens on connect comes up with a terminal, over its
/// connection; one whose port is taken says so and the terminal carries on.
#[test]
fn tunnels_open_with_the_terminal() {
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let host = f.host(
        "password",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let port = free_port();
    let auto = f.tunnel(
        host,
        ForwardKind::Local,
        port,
        Some(("127.0.0.1", 22)),
        true,
    );
    let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let taken_port = taken.local_addr().unwrap().port();
    let busy = f.tunnel(
        host,
        ForwardKind::Local,
        taken_port,
        Some(("127.0.0.1", 22)),
        true,
    );
    let manual = f.tunnel(host, ForwardKind::Dynamic, free_port(), None, false);

    let (term, rx) = f.connect(host, move |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&password),
        _ => Answer::Cancel,
    });
    outcome(&rx).0.unwrap();
    f.wait_state(auto, |s| matches!(s, TunnelState::Open { .. }));
    assert_eq!(
        f.wait_state(busy, |s| matches!(s, TunnelState::Failed { .. })),
        TunnelState::Failed {
            error: TunnelError::PortInUse {
                port: taken_port,
                remote: false
            },
            on_connect: true
        }
    );
    assert_eq!(f.state(manual), TunnelState::Closed);

    // Opened by hand while the terminal is up: no password again.
    let opened = f.open_tunnel(manual, |p| panic!("asked again: {p:?}"));
    outcome(&opened).0.unwrap();

    // The terminal goes (its shell, then the terminal itself); the tunnels
    // keep the connection.
    term.text("exit\n");
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if let Event::Closed { .. } = rx.recv_timeout(left).expect("the shell did not end") {
            break;
        }
    }
    drop(term);
    assert!(matches!(f.state(auto), TunnelState::Open { .. }));
    let mut s = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
    assert!(banner(&mut s).starts_with("SSH-2.0-OpenSSH"));
    drop(taken);
}

/// IM-1: old foreign-program records cannot start tunnels through either
/// connection entry point. Ordinary autostart and explicit opening remain.
#[test]
fn imported_tunnels_wait_for_review_in_terminal_and_sftp_connections() {
    use vaelik_app::vault::proto::Imported;

    for browser in [false, true] {
        let f = Fixture::new(servers!());
        let host = f.bastion();
        let mut imported = Vec::new();
        for kind in [
            ForwardKind::Local,
            ForwardKind::Remote,
            ForwardKind::Dynamic,
        ] {
            let id = f.tunnel(host, kind, free_port(), Some(("127.0.0.1", 22)), true);
            let mut vault = f.app.vault();
            let mut spec = vault.port_forward(id).unwrap().clone();
            spec.imported = Some(Imported {
                from: "termius".into(),
                id: format!("legacy-{kind:?}"),
                extra: Default::default(),
            });
            let rev = vault.get(id).unwrap().rev;
            vault.update(id, rev, Data::PortForward(spec)).unwrap();
            imported.push(id);
        }
        let control = f.tunnel(
            host,
            ForwardKind::Local,
            free_port(),
            Some(("127.0.0.1", 22)),
            true,
        );
        let (_terminal, _browser) = if browser {
            let (sftp, events) = f.sftp(host, |p| panic!("unexpected prompt: {p:?}"));
            outcome(&events).0.unwrap();
            (None, Some(sftp))
        } else {
            let (terminal, events) = f.connect(host, |p| panic!("unexpected prompt: {p:?}"));
            outcome(&events).0.unwrap();
            (Some(terminal), None)
        };
        // They open beside the session: once one did, the others would be
        // opening at least.
        f.wait_state(control, is_open);
        for id in &imported {
            assert_eq!(f.state(*id), TunnelState::Closed, "browser={browser}");
        }
        let opened = f.open_tunnel(imported[0], |p| panic!("asked again: {p:?}"));
        outcome(&opened).0.unwrap();
        assert!(matches!(f.state(imported[0]), TunnelState::Open { .. }));
    }
}

/// A tiny HTTP CONNECT proxy that wants ana:secreto; its port.
fn login_proxy() -> u16 {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for s in listener.incoming() {
            let Ok(mut s) = s else { return };
            std::thread::spawn(move || {
                let mut head = Vec::new();
                let mut byte = [0u8; 1];
                while !head.ends_with(b"\r\n\r\n") {
                    if s.read(&mut byte).unwrap_or(0) == 0 {
                        return;
                    }
                    head.push(byte[0]);
                }
                let head = String::from_utf8_lossy(&head).into_owned();
                // "ana:secreto" in base64.
                if !head.contains("Proxy-Authorization: Basic YW5hOnNlY3JldG8=") {
                    let _ = s.write_all(b"HTTP/1.1 407 Proxy Authentication Required\r\n\r\n");
                    return;
                }
                let target = head.split_whitespace().nth(1).unwrap().to_owned();
                let up = std::net::TcpStream::connect(target).unwrap();
                s.write_all(b"HTTP/1.1 200 OK\r\n\r\n").unwrap();
                let (mut a, mut b) = (s.try_clone().unwrap(), up.try_clone().unwrap());
                let (mut c, mut d) = (s, up);
                std::thread::spawn(move || std::io::copy(&mut a, &mut b));
                let _ = std::io::copy(&mut d, &mut c);
            });
        }
    });
    port
}

/// Through an HTTP proxy that asks for a login: the password is asked
/// for, the user comes from the settings.
#[test]
fn through_a_proxy_that_asks_for_a_password() {
    let f = Fixture::new(servers!());
    let proxy_port = login_proxy();
    let host = f.host(
        "behind",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            proxy: Some(Proxy::Http(ProxyServer {
                host: "127.0.0.1".into(),
                port: proxy_port,
                user: Some("ana".into()),
                extra: Default::default(),
            })),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, |p| match p {
        Prompt::ProxyLogin { retry: false, .. } => text("mal"),
        Prompt::ProxyLogin { retry: true, .. } => text("secreto"),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert_eq!(
        prompts,
        [
            Prompt::ProxyLogin {
                proxy: format!("127.0.0.1:{proxy_port}"),
                user: "ana".into(),
                retry: false
            },
            Prompt::ProxyLogin {
                proxy: format!("127.0.0.1:{proxy_port}"),
                user: "ana".into(),
                retry: true
            },
        ]
    );
    // Cancelling gives up.
    drop(term);
    until_gone(&rx);
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    assert_eq!(outcome(&rx).0.unwrap_err(), Some(Failure::Cancelled));
}

/// No security key is plugged in.
struct Unplugged;

impl vaelik_fido::Authenticator for Unplugged {
    fn ready(&self) -> Result<(), vaelik_fido::FidoError> {
        Err(vaelik_fido::FidoError::NoKey)
    }

    fn assert(
        &self,
        _: &str,
        _: &[u8],
        _: &[u8],
        _: Option<&str>,
    ) -> Result<vaelik_fido::Assertion, vaelik_fido::FidoError> {
        unreachable!("there is none to touch")
    }

    fn make(
        &self,
        _: vaelik_fido::Kind,
        _: &str,
        _: Option<&str>,
        _: bool,
    ) -> Result<vaelik_fido::Made, vaelik_fido::FidoError> {
        unreachable!("there is none to touch")
    }
}

/// A security key's sk-ssh-ed25519 key on the server: it logs in, asking
/// for the touch; with another key plugged in, the failure says it was not
/// this one. With none, the next key of the host logs in, and nobody was
/// asked anything. (A key in software, which signs as a real one does.)
#[test]
fn a_security_key_logs_in_and_says_when_it_is_not_this_one() {
    use vaelik_fido::soft::SoftKeys;
    let _installer = AUTHORIZED_KEYS_INSTALLER.lock().unwrap();
    let f = Fixture::new(servers!());
    let password = f.password("demo");
    let soft = Arc::new(SoftKeys::new());
    f.app.set_security_keys(soft.clone());
    let with_password = f.host(
        "with-password",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let answer = password.clone();
    let (sftp, events) = f.sftp(with_password, move |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text(&answer),
        _ => Answer::Cancel,
    });
    outcome(&events).0.unwrap();
    let remote = sftp.link().get().unwrap();
    let file = "/home/demo/.ssh/authorized_keys";
    let original = block_on(remote.read_small(file, 1 << 20)).unwrap();

    let key =
        vaelik_fido::new_key(&*soft, vaelik_fido::Kind::Ed25519, "s2-sk", None, false).unwrap();
    let keys = tempfile::tempdir().unwrap();
    let path = keys.path().join("id_ed25519_sk");
    std::fs::write(
        &path,
        key.to_openssh(vaelik_ssh::russh::keys::ssh_key::LineEnding::LF)
            .unwrap()
            .as_bytes(),
    )
    .unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    }
    let added = block_on(
        sftp.site()
            .install_public_key(key.public_key().to_openssh().unwrap()),
    );

    let with_key = f.host(
        "with-security-key",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![path.display().to_string()]),
            identities_only: Some(true),
            agent: Some(vaelik_app::vault::proto::Agent::Off),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(with_key, |p| panic!("asked: {p:?}"));
    let mut touched = false;
    let logged_in = loop {
        match rx
            .recv_timeout(Duration::from_secs(30))
            .expect("no outcome")
        {
            Event::Stage {
                stage: Stage::TouchKey,
                ..
            } => touched = true,
            Event::Connected(c) => break Ok(c),
            Event::Closed { failure, .. } => break Err(failure),
            _ => {}
        }
    };

    // Another key plugged in: not this one.
    drop(term);
    until_gone(&rx);
    f.app.set_security_keys(Arc::new(SoftKeys::new()));
    let (_term, rx) = f.connect(with_key, |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text("not-this-one"),
        _ => Answer::Cancel,
    });
    let other = outcome(&rx).0;

    f.app.set_security_keys(Arc::new(Unplugged));
    let mut either = vec![path.display().to_string()];
    either.extend(f.key("id_ed25519").unwrap());
    let with_either = f.host(
        "with-either-key",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(either),
            identities_only: Some(true),
            agent: Some(vaelik_app::vault::proto::Agent::Off),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let mut unplugged = f.pane(with_either);
    unplugged.until(|p| p.up.is_some() || p.closed.is_some());

    if let Some(bytes) = &original {
        let next = format!("{file}.restore");
        block_on(remote.write_all(&next, bytes, 0o600)).unwrap();
        block_on(remote.rename(&next, file, true)).unwrap();
    }
    assert!(added.unwrap(), "the key went in");
    logged_in.unwrap();
    assert!(touched, "the touch was asked for");
    assert!(!unplugged.is_up().shared);
    assert!(
        matches!(
            other,
            Err(Some(Failure::AuthFailed {
                security_key: Some(SecurityKeyProblem::NotThisKey),
                ..
            }))
        ),
        "{other:?}"
    );
}

/// A key only accepted through its certificate, with one that ran out
/// yesterday: it is not offered, and the failure says it was the reason.
#[test]
fn an_expired_certificate_is_why_the_login_fails() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let key = dir.path().join("id_cert");
    std::fs::copy(f.fx.join("id_cert"), &key).unwrap();
    std::fs::copy(f.fx.join("id_cert.pub"), dir.path().join("id_cert.pub")).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&key, std::fs::Permissions::from_mode(0o600)).unwrap();
    }
    let signed = std::process::Command::new("ssh-keygen")
        .args(["-q", "-s"])
        .arg(f.fx.join("user_ca"))
        .args(["-I", "s2-old", "-n", "demo", "-V", "-2d:-1d"])
        .arg(dir.path().join("id_cert.pub"))
        .status()
        .unwrap();
    assert!(signed.success());
    let cert = dir.path().join("id_cert-cert.pub");
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![key.display().to_string()]),
            identities_only: Some(true),
            agent: Some(vaelik_app::vault::proto::Agent::Off),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    // Wrong passwords, so that it ends as a failed login.
    let (_term, rx) = f.connect(host, |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text("not-this-one"),
        _ => Answer::Cancel,
    });
    match outcome(&rx).0 {
        Err(Some(Failure::AuthFailed {
            expired_certificate: Some(path),
            ..
        })) => assert_eq!(std::path::Path::new(&path), cert),
        other => panic!("not a failed login because of the certificate: {other:?}"),
    }
}

/// `ssh-keygen` signs `<key>.pub` for `demo` with the test's authority, into
/// `<key>-cert.pub`.
#[cfg(unix)]
fn certify(f: &Fixture, key: &Path, name: &str, validity: &str) {
    certify_by(&f.fx.join("user_ca"), key, name, validity);
}

/// The same with the authority at `ca`.
#[cfg(unix)]
fn certify_by(ca: &Path, key: &Path, name: &str, validity: &str) {
    let signed = std::process::Command::new("ssh-keygen")
        .args(["-q", "-s"])
        .arg(ca)
        .args(["-I", name, "-n", "demo", "-V", validity])
        .arg(with_suffix(key, ".pub"))
        .status()
        .unwrap();
    assert!(signed.success());
}

#[cfg(unix)]
fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
    PathBuf::from(format!("{}{suffix}", path.display()))
}

/// A key of its own in `dir`, not in any `authorized_keys`.
#[cfg(unix)]
fn new_key(dir: &Path, name: &str, kind: &[&str]) -> PathBuf {
    let key = dir.join(name);
    let made = std::process::Command::new("ssh-keygen")
        .args(["-q", "-N", "", "-C", name, "-t"])
        .args(kind)
        .arg("-f")
        .arg(&key)
        .status()
        .unwrap();
    assert!(made.success());
    key
}

/// A host of the bastion for `demo` with nothing but these.
#[cfg(unix)]
fn only_with(f: &Fixture, label: &str, keys: &[&Path], certificates: &[&Path]) -> ItemId {
    let paths = |of: &[&Path]| Some(of.iter().map(|p| p.display().to_string()).collect());
    f.host(
        label,
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: paths(keys),
            certificate_files: paths(certificates),
            identities_only: Some(true),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    )
}

/// CX-105: a key only accepted through its certificate, which is in a file,
/// and that only the agent has: named by its public half next to where it
/// was, by that half itself, or by its certificate alone.
#[cfg(unix)]
#[test]
fn the_agent_signs_for_a_certificate_in_a_file() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    for kind in [&["ed25519"][..], &["rsa", "-b", "2048"][..], &["ecdsa"][..]] {
        let home = dir.path().join(kind[0]);
        std::fs::create_dir(&home).unwrap();
        let key = new_key(&home, "id", kind);
        certify(&f, &key, "s2-file", "-5m:+1d");
        let (public, cert) = (with_suffix(&key, ".pub"), with_suffix(&key, "-cert.pub"));
        let agent = OpenSshAgent::start(&home);
        // Without its certificate.
        agent.add(&["-k"], &key);

        let logs_in = |label: &str, keys: &[&Path], certificates: &[&Path]| {
            let host = only_with(&f, &format!("{label}-{}", kind[0]), keys, certificates);
            use_agent(&f, host, &agent.socket);
            let (_term, rx) = f.connect(host, |_| Answer::Cancel);
            let (result, prompts) = outcome(&rx);
            assert!(result.is_ok(), "{label}, {kind:?}: {result:?}");
            assert!(prompts.is_empty(), "{label}, {kind:?}: {prompts:?}");
        };
        // With the private half there too, as `ssh-add` leaves it.
        logs_in("both", &[&key], &[]);
        std::fs::remove_file(&key).unwrap();
        logs_in("no-private", &[&key], &[]);
        logs_in("public", &[&public], &[&cert]);
        logs_in("certificate", &[], &[&cert]);
    }
}

/// A certificate that the agent itself holds logs in, with its key next to
/// it or not, whether the host names the key or not.
#[cfg(unix)]
#[test]
fn a_certificate_held_by_the_agent_logs_in() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    for (kind, alone) in [
        (&["ed25519"][..], false),
        (&["ed25519"][..], true),
        (&["rsa", "-b", "2048"][..], true),
    ] {
        let name = format!("{}-{alone}", kind[0]);
        let home = dir.path().join(&name);
        std::fs::create_dir(&home).unwrap();
        let key = new_key(&home, "id", kind);
        certify(&f, &key, "s2-agent", "-5m:+1d");
        let agent = OpenSshAgent::start(&home);
        agent.add(&[], &key);
        if alone {
            // Of the two, only the one without a certificate.
            agent.add(&["-k", "-d"], &key);
        }
        std::fs::remove_file(with_suffix(&key, "-cert.pub")).unwrap();
        std::fs::remove_file(&key).unwrap();

        let host = only_with(&f, &format!("named-{name}"), &[&key], &[]);
        use_agent(&f, host, &agent.socket);
        let (_term, rx) = f.connect(host, |_| Answer::Cancel);
        let (result, prompts) = outcome(&rx);
        assert!(result.is_ok(), "named, {name}: {result:?}");
        assert!(prompts.is_empty(), "{prompts:?}");

        let host = f.host(
            &format!("any-{name}"),
            "127.0.0.1",
            BASTION,
            Settings {
                user: Some("demo".into()),
                identity_files: Some(vec![]),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Settings::default()
            },
        );
        use_agent(&f, host, &agent.socket);
        let (_term, rx) = f.connect(host, |_| Answer::Cancel);
        let (result, prompts) = outcome(&rx);
        assert!(result.is_ok(), "any, {name}: {result:?}");
        assert!(prompts.is_empty(), "{prompts:?}");
    }
}

/// `count` keys of their own with a certificate that the server does not
/// trust, in an agent that has both.
#[cfg(unix)]
fn with_other_certificates(dir: &Path, count: usize) -> (OpenSshAgent, Vec<PathBuf>) {
    let ca = new_key(dir, "other_ca", &["ed25519"]);
    let agent = OpenSshAgent::start(dir);
    let keys = (0..count).map(|i| {
        let key = new_key(dir, &format!("id{i}"), &["ed25519"]);
        certify_by(&ca, &key, "s2-other", "-5m:+1d");
        agent.add(&[], &key);
        key
    });
    let keys = keys.collect();
    (agent, keys)
}

/// A certificate that is in the agent and next to its key is one, and goes
/// once, also when nothing says whose key the file is: with two keys that
/// the server refuses there are two tries left for the password, of the six
/// it gives (`MaxAuthTries`).
#[cfg(unix)]
#[test]
fn a_certificate_in_the_agent_and_in_a_file_goes_once() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let (agent, keys) = with_other_certificates(dir.path(), 2);
    let paths = keys.iter().map(|k| k.display().to_string()).collect();
    let host = f.host(
        "once",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(paths),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    use_agent(&f, host, &agent.socket);
    for with_public in [true, false] {
        if !with_public {
            for key in &keys {
                std::fs::remove_file(with_suffix(key, ".pub")).unwrap();
            }
        }
        let password = f.password("demo");
        let (term, rx) = f.connect(host, move |p| match p {
            Prompt::KeyboardInteractive { retry: false, .. } => text("wrong"),
            Prompt::KeyboardInteractive { .. } => text(&password),
            _ => Answer::Cancel,
        });
        let (result, prompts) = outcome(&rx);
        assert!(result.is_ok(), "{with_public}: {result:?}");
        assert_eq!(prompts.len(), 2, "{with_public}: {prompts:?}");
        // The next one would go over this one.
        drop(term);
        until_gone(&rx);
    }
}

/// The certificates of the agent's keys that the host does not name leave a
/// try for the key that it does, encrypted or not, and for the password. They
/// do not wait for a passphrase to be asked for if there are tries for all.
#[cfg(unix)]
#[test]
fn the_agent_s_other_certificates_leave_a_try_for_the_host_s_key() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let (agent, _) = with_other_certificates(dir.path(), 3);
    let settings = |identity_files| Settings {
        user: Some("demo".into()),
        identity_files,
        host_key_policy: Some(HostKeyPolicy::AcceptNew),
        ..Settings::default()
    };
    let lock = |key: &Path| {
        let done = std::process::Command::new("ssh-keygen")
            .args(["-q", "-p", "-P", "", "-N", "s2-passphrase", "-f"])
            .arg(key)
            .stdout(std::process::Stdio::null())
            .status()
            .unwrap();
        assert!(done.success());
        Some(vec![key.display().to_string()])
    };
    let locked = dir.path().join("locked");
    std::fs::copy(f.fx.join("id_ed25519"), &locked).unwrap();
    let password = f.password("demo");
    for (label, identity_files, asked) in [
        ("open", f.key("id_ed25519"), 0),
        ("locked", lock(&locked), 1),
        // Also after a wrong one.
        ("password", Some(vec![]), 2),
    ] {
        let host = f.host(label, "127.0.0.1", BASTION, settings(identity_files));
        use_agent(&f, host, &agent.socket);
        let password = password.clone();
        let (_term, rx) = f.connect(host, move |p| match p {
            Prompt::Passphrase { .. } => text("s2-passphrase"),
            Prompt::KeyboardInteractive { retry: false, .. } if label == "password" => {
                text("wrong")
            }
            Prompt::KeyboardInteractive { .. } if label == "password" => text(&password),
            _ => Answer::Cancel,
        });
        let (result, prompts) = outcome(&rx);
        assert!(result.is_ok(), "{label}: {result:?}");
        assert_eq!(prompts.len(), asked, "{label}: {prompts:?}");
    }

    let home = dir.path().join("trusted");
    std::fs::create_dir(&home).unwrap();
    let key = new_key(&home, "id", &["ed25519"]);
    certify(&f, &key, "s2-agent", "-5m:+1d");
    let agent = OpenSshAgent::start(&home);
    agent.add(&[], &key);
    let locked = lock(&new_key(&home, "locked", &["ed25519"]));
    let host = f.host("not-asked", "127.0.0.1", BASTION, settings(locked));
    use_agent(&f, host, &agent.socket);
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (result, prompts) = outcome(&rx);
    assert!(result.is_ok(), "{result:?}");
    assert!(prompts.is_empty(), "{prompts:?}");
}

/// The certificate of a security key's key, which is not accepted without
/// it, and its PIN, asked for once. (A key in software, as in the other.)
#[cfg(unix)]
#[test]
fn a_security_key_logs_in_with_its_certificate_and_its_pin() {
    use std::os::unix::fs::PermissionsExt;
    use vaelik_fido::{Kind, soft::SoftKeys};
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let soft = Arc::new(SoftKeys::with_pin("1234"));
    f.app.set_security_keys(soft.clone());
    for kind in [Kind::Ed25519, Kind::Ecdsa] {
        let path = dir.path().join(format!("id_{kind:?}_sk"));
        let key = vaelik_fido::new_key(&*soft, kind, "s2-sk", Some("1234"), true).unwrap();
        let ending = vaelik_ssh::russh::keys::ssh_key::LineEnding::LF;
        std::fs::write(&path, key.to_openssh(ending).unwrap().as_bytes()).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
        let public = key.public_key().to_openssh().unwrap();
        std::fs::write(with_suffix(&path, ".pub"), public + "\n").unwrap();
        certify(&f, &path, "s2-sk", "-5m:+1d");

        let host = only_with(&f, &format!("sk-{kind:?}"), &[&path], &[]);
        let (_term, rx) = f.connect(host, |p| match p {
            Prompt::SecurityKeyPin { .. } => text("1234"),
            _ => Answer::Cancel,
        });
        let (result, prompts) = outcome(&rx);
        assert!(result.is_ok(), "{kind:?}: {result:?}");
        assert!(
            matches!(prompts[..], [Prompt::SecurityKeyPin { retry: false, .. }]),
            "{prompts:?}"
        );
    }
}

/// One that ran out is said, wherever it is, if the host names its key.
#[cfg(unix)]
#[test]
fn an_expired_certificate_of_a_key_in_the_agent_is_said() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let key = new_key(dir.path(), "id", &["ed25519"]);
    certify(&f, &key, "s2-old", "-2d:-1d");
    let cert = with_suffix(&key, "-cert.pub");
    let private = PrivateKey::read_openssh_file(&key).unwrap();
    std::fs::remove_file(&key).unwrap();
    let socket = dir.path().join("agent.sock");
    test_agent(&socket, vec![private], false);
    let host = only_with(&f, "expired", &[&key], &[]);
    use_agent(&f, host, &socket);
    let (_term, rx) = f.connect(host, |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text("not-this-one"),
        _ => Answer::Cancel,
    });
    match outcome(&rx).0 {
        Err(Some(Failure::AuthFailed {
            expired_certificate: Some(path),
            ..
        })) => assert_eq!(Path::new(&path), cert),
        other => panic!("not a failed login because of the certificate: {other:?}"),
    }
}

/// An RSA key's certificate is signed with SHA-2, as today's servers ask.
#[cfg(unix)]
#[test]
fn an_rsa_certificate_in_a_file_logs_in() {
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let key = new_key(dir.path(), "id", &["rsa", "-b", "2048"]);
    certify(&f, &key, "s2-rsa", "-5m:+1d");
    let host = only_with(&f, "rsa", &[&key], &[]);
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert!(prompts.is_empty(), "{prompts:?}");
}

/// CX-112: an encrypted PKCS#8 key asks for its passphrase, again if it was
/// not that one, and logs in.
#[cfg(unix)]
#[test]
fn an_encrypted_pkcs8_key_asks_for_its_passphrase() {
    use vaelik_ssh::russh::keys::encode_pkcs8_pem_encrypted;
    let f = Fixture::new(servers!());
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("id_pkcs8");
    // About one in 512 of those has a scalar that `ssh-key` alone refuses.
    let key = vaelik_ssh::keyfile::from_openssh(f.read("id_ecdsa")).unwrap();
    let mut pem = Vec::new();
    encode_pkcs8_pem_encrypted(&key, b"s2-passphrase", 1000, &mut pem).unwrap();
    std::fs::write(&path, pem).unwrap();
    let host = only_with(&f, "pkcs8", &[&path], &[]);
    let (_term, rx) = f.connect(host, |p| match p {
        Prompt::Passphrase { retry, .. } => text(if *retry { "s2-passphrase" } else { "wrong" }),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert_eq!(prompts.len(), 2, "{prompts:?}");
}

/// A key that no passphrase opens here is not asked for one: the failure
/// says which key and why.
#[test]
fn a_key_that_is_not_supported_is_said_in_the_failure() {
    let f = Fixture::new(servers!());
    let key = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../vaelik-ssh/tests/fixtures/formats/rsa-des.openssl");
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![key.display().to_string()]),
            identities_only: Some(true),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(host, |p| match p {
        Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => text("not-this-one"),
        p => panic!("asked: {p:?}"),
    });
    match outcome(&rx).0 {
        Err(Some(Failure::AuthFailed {
            unread_key: Some(unread),
            ..
        })) => {
            assert_eq!(Path::new(&unread.path), key);
            assert_eq!(unread.unsupported.as_deref(), Some("DES-CBC"));
        }
        other => panic!("not a failed login that names the key: {other:?}"),
    }
}

/// The user, key and certificate come from the identity of the host's
/// group: the key is only accepted through its certificate.
#[test]
fn an_identity_of_the_group_logs_in_with_its_certificate() {
    let f = Fixture::new(servers!());
    let identity = f
        .app
        .vault()
        .create(Data::Identity(Identity {
            label: "demo con certificado".into(),
            settings: Settings {
                user: Some("demo".into()),
                identity_files: f.key("id_cert"),
                certificate_files: f.key("id_cert-cert.pub"),
                identities_only: Some(true),
                ..Settings::default()
            },
            ..Identity::default()
        }))
        .unwrap();
    let group = f
        .app
        .vault()
        .create(Data::Group(Group {
            name: "s2".into(),
            settings: Settings {
                user: Some("nobody-else".into()),
                identity: Some(UseIdentity::Id(identity)),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Settings::default()
            },
            ..Group::default()
        }))
        .unwrap();
    let host = f.host("bastion", "127.0.0.1", BASTION, Settings::default());
    {
        let mut vault = f.app.vault();
        let Data::Host(mut h) = vault.get(host).unwrap().body.data.clone() else {
            unreachable!()
        };
        h.group = Some(group);
        vault.update(host, 1, Data::Host(h)).unwrap();
    }
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, prompts) = outcome(&rx);
    connected.unwrap();
    assert!(prompts.is_empty(), "{prompts:?}");
    term.text("echo who-$(whoami)-end\n");
    wait_for(&term, "who-demo-end");
}

/// A host key marked `@revoked` in `~/.ssh/known_hosts` is refused, even
/// after Vaelik trusted it.
#[test]
fn a_revoked_host_key_is_refused() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    term.close();
    let trusted = f.app.vault().known_hosts_text();
    let key = trusted
        .split_whitespace()
        .skip(1)
        .take(2)
        .collect::<Vec<_>>()
        .join(" ");
    let ssh = f.app.local().ssh_dir.clone();
    std::fs::create_dir_all(&ssh).unwrap();
    std::fs::write(ssh.join("known_hosts"), format!("@revoked * {key}\n")).unwrap();

    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    match outcome(&rx).0 {
        Err(Some(Failure::HostKeyRevoked { fingerprint, .. })) => {
            assert!(fingerprint.starts_with("SHA256:"), "{fingerprint}");
        }
        other => panic!("not refused as revoked: {other:?}"),
    }
}

/// A host certificate of a CA that is not trusted falls back to the plain
/// key, as in OpenSSH: here known.
#[test]
fn a_certificate_of_another_ca_falls_back_to_the_known_key() {
    let f = Fixture::new(servers!());
    let scan = std::process::Command::new("ssh-keyscan")
        .args(["-t", "ed25519", "-p", &BASTION.to_string(), "127.0.0.1"])
        .output()
        .unwrap();
    let plain = String::from_utf8(scan.stdout).unwrap();
    assert!(plain.contains("ssh-ed25519"), "{plain}");
    // The users' CA: it signs no host.
    let other_ca = f.read("user_ca.pub");
    let ssh = f.app.local().ssh_dir.clone();
    std::fs::create_dir_all(&ssh).unwrap();
    std::fs::write(
        ssh.join("known_hosts"),
        format!("@cert-authority * {other_ca}\n{plain}"),
    )
    .unwrap();
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, prompts) = outcome(&rx);
    assert!(prompts.is_empty(), "asked: {prompts:?}");
    assert_eq!(connected.unwrap().trust, Trust::Known);

    // Not known by the plain key either: the certificate's fault is told.
    std::fs::write(
        ssh.join("known_hosts"),
        format!("@cert-authority * {other_ca}\n"),
    )
    .unwrap();
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    match outcome(&rx).0 {
        Err(Some(Failure::BadCertificate {
            problem: CertProblem::Untrusted,
            ..
        })) => {}
        other => panic!("not a bad certificate: {other:?}"),
    }
}

/// The system's `known_hosts` (`/etc/ssh/ssh_known_hosts`) is trusted as
/// OpenSSH trusts it, `@cert-authority` lines too.
#[test]
fn the_system_known_hosts_is_trusted() {
    let f = Fixture::new(servers!());
    let system = f.app.local().system_ssh_dir.clone();
    std::fs::create_dir_all(&system).unwrap();
    std::fs::copy(f.fx.join("known_hosts_ca"), system.join("ssh_known_hosts")).unwrap();
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::Strict),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, prompts) = outcome(&rx);
    assert!(prompts.is_empty(), "asked: {prompts:?}");
    assert!(
        matches!(connected.unwrap().trust, Trust::Certified { .. }),
        "not by the system's CA"
    );
}

/// A host known in `~/.ssh/known_hosts` only by its ECDSA key is checked
/// against that key, not taken for a new host because it also has an
/// Ed25519 one.
#[test]
fn a_host_known_by_another_key_type_is_checked_against_it() {
    let f = Fixture::new(servers!());
    let scan = std::process::Command::new("ssh-keyscan")
        .args(["-t", "ecdsa", "-p", &BASTION.to_string(), "127.0.0.1"])
        .output()
        .unwrap();
    let ecdsa = String::from_utf8(scan.stdout).unwrap();
    assert!(ecdsa.contains("ecdsa-sha2-nistp256"), "{ecdsa}");
    let ssh = f.app.local().ssh_dir.clone();
    std::fs::create_dir_all(&ssh).unwrap();
    std::fs::write(ssh.join("known_hosts"), &ecdsa).unwrap();
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (connected, prompts) = outcome(&rx);
    assert!(prompts.is_empty(), "asked: {prompts:?}");
    assert_eq!(connected.unwrap().trust, Trust::Known);
}

/// A host known only by keys of a type its server does not offer is asked
/// about, saying which types are known, even where new hosts are accepted.
#[test]
fn keys_of_another_type_are_asked_about_even_with_accept_new() {
    let f = Fixture::new(servers!());
    // A security key's host key: no server here offers that type.
    let sk = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gAAAABHNzaDo=";
    let ssh = f.app.local().ssh_dir.clone();
    std::fs::create_dir_all(&ssh).unwrap();
    std::fs::write(
        ssh.join("known_hosts"),
        format!("[127.0.0.1]:{BASTION} {sk}\n"),
    )
    .unwrap();
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (_term, rx) = f.connect(host, |_| Answer::Cancel);
    let (closed, prompts) = outcome(&rx);
    match prompts.as_slice() {
        [Prompt::HostKey { known_types, .. }] => {
            assert_eq!(known_types, &["sk-ssh-ed25519@openssh.com"]);
        }
        other => panic!("not asked about the other type: {other:?}"),
    }
    assert!(
        matches!(closed, Err(Some(Failure::HostKeyRejected { .. }))),
        "{closed:?}"
    );
    assert!(f.app.vault().known_hosts().is_empty(), "not trusted");
}

/// Waits for the session to end, as the shell's exit ends it.
fn closed(rx: &Receiver<Event>) -> (Option<u32>, Option<Failure>) {
    loop {
        if let Event::Closed {
            exit_code, failure, ..
        } = rx
            .recv_timeout(Duration::from_secs(10))
            .expect("no end in 10 s")
        {
            return (exit_code, failure);
        }
    }
}

fn recorded_output(logs: &vaelik_app::Logs, id: &str) -> String {
    logs.read(id)
        .unwrap()
        .events
        .into_iter()
        .filter_map(|(_, e)| match e {
            vaelik_app::logs::cast::Event::Output(s) => Some(s),
            _ => None,
        })
        .collect()
}

/// What came out is in the session log, and a password typed with the
/// echo off (as `sudo` and `read -s` ask for them) never is.
#[test]
fn a_session_log_keeps_what_was_seen_never_a_hidden_password() {
    let f = Fixture::new(servers!());
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            session_log: Some(true),
            ..Settings::default()
        },
    );
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let state = term.log_state().expect("a log from the start");
    assert!(state.recording && !state.paused);

    term.log_command("echo visible-$((6*7))");
    term.text("echo visible-$((6*7))\n");
    wait_for(&term, "visible-42");
    term.text("stty -echo; echo ready-$((1+1)); read -r s; stty echo; echo got-${#s}\n");
    wait_for(&term, "ready-2");
    term.text("hunter2-secret\n");
    wait_for(&term, "got-14");
    term.text("exit\n");
    assert_eq!(closed(&rx), (Some(0), None));
    assert!(term.log_state().is_none());

    let logs = f.app.logs();
    logs.settle();
    let [entry] = logs.list().try_into().unwrap();
    assert_eq!(Some(&entry.id), state.id.as_ref());
    assert_eq!(entry.end, vaelik_app::logs::End::Closed);
    assert_eq!(entry.label, "bastion");
    assert_eq!(entry.address, format!("demo@127.0.0.1:{BASTION}"));
    assert_eq!(entry.commands, 1);
    assert!(entry.recorded && entry.bytes > 0);
    let out = recorded_output(logs, &entry.id);
    assert!(
        out.contains("visible-42") && out.contains("got-14"),
        "{out}"
    );
    assert!(!out.contains("hunter2"), "the hidden password was recorded");
    let text: Vec<String> = logs
        .text(&entry.id)
        .unwrap()
        .into_iter()
        .map(|(_, l)| l)
        .collect();
    assert!(text.iter().any(|l| l == "visible-42"), "{text:?}");
    assert!(!text.iter().any(|l| l.contains("hunter2")));
}

/// Hosts record when they or their defaults say so: by default only the
/// entry is kept; «everywhere» on this device turns it on, and a host
/// that says no keeps saying no.
#[test]
fn a_host_records_when_its_settings_say_so() {
    let f = Fixture::new(servers!());
    let plain = bastion_host(&f, None);
    let never = f.host(
        "never",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            session_log: Some(false),
            ..Settings::default()
        },
    );
    let session = |host| {
        let (term, rx) = f.connect(host, |_| Answer::Cancel);
        outcome(&rx).0.unwrap();
        let id = term.log_state().unwrap().id.unwrap();
        term.text("echo hola-$((2+3)); exit\n");
        assert_eq!(closed(&rx).1, None);
        f.app.logs().settle();
        f.app.logs().entry(&id).unwrap()
    };
    assert!(!session(plain).recorded);
    f.app.set_read_os_release_everywhere(true);
    f.app.set_session_log_everywhere(true);
    let entry = session(plain);
    assert!(entry.recorded);
    assert!(recorded_output(f.app.logs(), &entry.id).contains("hola-5"));
    assert!(!session(never).recorded);
    // The other device default stays.
    assert_eq!(f.app.vault().device_defaults().read_os_release, Some(true));
    assert_eq!(f.app.logs().list().len(), 3);
}

/// A host records because its group says so; a cut leaves its one log
/// whole on both sides, marked where it was lost and where it came back.
#[test]
fn a_cut_keeps_the_log_whole_on_both_sides() {
    let f = Fixture::new(servers!());
    let group = f
        .app
        .vault()
        .create(Data::Group(Group {
            name: "prod".into(),
            settings: Settings {
                session_log: Some(true),
                ..Settings::default()
            },
            ..Group::default()
        }))
        .unwrap();
    let host = bastion_host(&f, None);
    {
        let mut vault = f.app.vault();
        let mut h = vault.host(host).unwrap().clone();
        h.group = Some(group);
        let rev = vault.get(host).map_or(0, |i| i.rev);
        vault.update(host, rev, Data::Host(h)).unwrap();
    }
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    outcome(&rx).0.unwrap();
    let state = term.log_state().expect("a log, from the group");
    assert!(state.recording);
    term.text("echo before-$((6*7))\n");
    wait_for(&term, "\nbefore-42");
    cut_bastion(&term);
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left).expect("no reconnection") {
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("gave up: {failure:?}"),
            _ => {}
        }
    }
    assert_eq!(term.log_state().unwrap().id, state.id, "the same log");
    term.text("echo after-$((2*2))\n");
    wait_for(&term, "\nafter-4");
    term.text("exit\n");
    assert_eq!(closed(&rx).1, None);

    let logs = f.app.logs();
    logs.settle();
    let [entry] = logs.list().try_into().unwrap();
    assert_eq!(Some(&entry.id), state.id.as_ref());
    assert!(entry.recorded);
    assert_eq!(entry.end, vaelik_app::logs::End::Closed);
    let out = recorded_output(logs, &entry.id);
    assert!(
        out.contains("before-42") && out.contains("after-4"),
        "{out}"
    );
    let marks: Vec<String> = logs
        .read(&entry.id)
        .unwrap()
        .events
        .into_iter()
        .filter_map(|(_, e)| match e {
            vaelik_app::logs::cast::Event::Marker(m) if !m.starts_with('$') => Some(m),
            _ => None,
        })
        .collect();
    assert_eq!(marks, ["lost", "back"]);
}

/// A local terminal is recorded only when this device asks for it. With
/// `sh`: PowerShell on Windows is tried by hand, in docs/plan/prueba-v0.3.md.
#[cfg(unix)]
#[test]
fn a_local_shell_is_recorded_when_asked() {
    let dir = tempfile::tempdir().unwrap();
    let app = App::open_as(&dir.path().join("data"), Local::from_env()).unwrap();
    let run = |echo: &str| {
        let (tx, rx) = channel();
        let ui = Arc::new(Ui {
            app: OnceLock::new(),
            tx: Mutex::new(tx),
            reply: Box::new(|_| Answer::Cancel),
        });
        let term = app.terminal(80, 24, 1000);
        app.open_local(&term, Some("/bin/sh".into()), ui).unwrap();
        let id = term.log_state().unwrap().id.unwrap();
        term.text(&format!("echo {echo}-$((40+2)); exit 3\n"));
        assert_eq!(closed(&rx), (Some(3), None));
        app.logs().settle();
        app.logs().entry(&id).unwrap()
    };
    let entry = run("off");
    assert_eq!(entry.place, vaelik_app::logs::Place::Local);
    assert!(!entry.recorded);
    app.logs().set_config(vaelik_app::logs::Config {
        record_local: true,
        ..app.logs().config()
    });
    let entry = run("on");
    assert!(entry.recorded);
    assert_eq!(entry.end, vaelik_app::logs::End::Closed);
    assert!(recorded_output(app.logs(), &entry.id).contains("on-42"));
}

// D6: exercise consent and reuse against actual SSH authentication, not a mock.
fn encrypt_fixture(f: &Fixture) {
    let setup = f
        .app
        .security()
        .prepare_setup(Zeroizing::new(
            "Meteor-7-Parchment-Unfurl-Quartz-92!".into(),
        ))
        .unwrap();
    let groups: Vec<_> = setup.kit.split('-').collect();
    f.app
        .security()
        .complete_setup(groups[3], groups[12])
        .unwrap();
}
/// A terminal and the SFTP browser on its connection, cut with the vault
/// locked: both wait for it, spending no attempt, and are back once it opens.
#[test]
fn a_cut_with_the_vault_locked_waits_for_it_in_the_terminal_and_sftp() {
    let f = Fixture::new(servers!());
    encrypt_fixture(&f);
    let host = f.host(
        "bastion",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: f.key("id_ed25519"),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    let (term, shell) = f.connect(host, |_| Answer::Cancel);
    outcome(&shell).0.unwrap();
    let (_sftp, files) = f.sftp(host, |_| Answer::Cancel);
    outcome(&files).0.unwrap();
    // The core still takes input: it is the UI that is held back.
    f.app.lock_vault().unwrap();
    cut_bastion(&term);
    let until = |rx: &Receiver<Event>, wanted: fn(&Event) -> bool| {
        let deadline = Instant::now() + Duration::from_secs(20);
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            let event = rx.recv_timeout(left).expect("nothing in 20 s");
            if wanted(&event) {
                return;
            }
            assert!(
                !matches!(event, Event::Closed { .. } | Event::Reconnecting { .. }),
                "{event:?}"
            );
        }
    };
    for rx in [&shell, &files] {
        until(rx, |e| matches!(e, Event::AwaitingUnlock { .. }));
    }
    std::thread::sleep(Duration::from_secs(3));
    for rx in [&shell, &files] {
        let more: Vec<_> = rx.try_iter().collect();
        assert!(more.is_empty(), "tried while locked: {more:?}");
    }
    f.app
        .security()
        .unlock(b"Meteor-7-Parchment-Unfurl-Quartz-92!")
        .unwrap();
    for rx in [&shell, &files] {
        until(rx, |e| matches!(e, Event::Connected(_)));
    }
    term.text("echo back-$((6*7))\n");
    wait_for(&term, "back-42");
}

fn remember(value: &str) -> Answer {
    Answer::Remember(vec![Zeroizing::new(value.into())])
}
#[test]
fn vault_passwords_require_consent_and_success_then_reuse_without_a_prompt() {
    let f = Fixture::new(servers!());
    encrypt_fixture(&f);
    for port in [22200, BASTION] {
        let host = f.host(
            "D6 password",
            "127.0.0.1",
            port,
            Settings {
                user: Some("demo".into()),
                identity_files: Some(vec![]),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Default::default()
            },
        );
        let password = f.password("demo");
        let (term, rx) = f.connect(host, move |p| match p {
            Prompt::Password { retry, .. } | Prompt::KeyboardInteractive { retry, .. } => {
                if *retry {
                    text(&password)
                } else {
                    remember("wrong-TEST")
                }
            }
            _ => Answer::Cancel,
        });
        outcome(&rx).0.unwrap();
        term.close();
        until_gone(&rx);
        assert!(
            f.app.vault().secret_infos().unwrap().is_empty(),
            "neither failed consent nor successful unconsented answers may persist"
        );
        let password = f.password("demo");
        let (term, rx) = f.connect(host, move |p| match p {
            Prompt::Password { .. } | Prompt::KeyboardInteractive { .. } => remember(&password),
            _ => Answer::Cancel,
        });
        outcome(&rx).0.unwrap();
        term.close();
        until_gone(&rx);
        let secrets = f.app.vault().secret_infos().unwrap();
        assert_eq!(secrets.len(), 1);
        let (term, rx) = f.connect(host, |_| Answer::Cancel);
        let (result, prompts) = outcome(&rx);
        result.unwrap();
        assert!(prompts.is_empty());
        term.close();
        until_gone(&rx);
        f.app.vault().delete_secret(&secrets[0].id).unwrap();
        let (term, rx) = f.connect(host, |_| Answer::Cancel);
        assert!(outcome(&rx).0.is_err());
        term.close();
        until_gone(&rx);
    }
}
#[test]
fn encrypted_vault_key_references_authenticate_and_only_valid_passphrases_are_saved() {
    let f = Fixture::new(servers!());
    encrypt_fixture(&f);
    let original = f.read("id_ed25519_pass");
    let saved =
        vaelik_app::vault_keys::import(f.app.security(), "D6 SSH key", &original, None).unwrap();
    let host = f.host(
        "D6 key",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![saved.path]),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Default::default()
        },
    );
    let (term, rx) = f.connect(host, |p| match p {
        Prompt::Passphrase { retry: false, .. } => remember("wrong"),
        Prompt::Passphrase { retry: true, .. } => remember("s2-passphrase"),
        _ => Answer::Cancel,
    });
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert_eq!(prompts.len(), 2);
    term.close();
    until_gone(&rx);
    let infos = f.app.vault().secret_infos().unwrap();
    assert_eq!(
        infos
            .iter()
            .filter(|i| i.kind == vaelik_vault::SecretKind::Passphrase)
            .count(),
        1
    );
    let (term, rx) = f.connect(host, |_| Answer::Cancel);
    let (result, prompts) = outcome(&rx);
    result.unwrap();
    assert!(prompts.is_empty());
    term.close();
}

/// The Secure Enclave adapter's complete SSH path, against real OpenSSH.
/// Only the device backend is replaced; DER conversion and russh are real.
#[test]
fn enclave_identity_authenticates_and_cancellation_or_missing_key_never_falls_back() {
    use signature::Signer;
    use vaelik_app::enclave::{self, Backend, Error};
    use vaelik_ssh::russh::keys::PublicKey;
    type Pause = (Sender<()>, Receiver<()>);
    struct Device {
        key: p256::ecdsa::SigningKey,
        fail: Mutex<Option<Error>>,
        pause: Mutex<Option<Pause>>,
    }
    impl Backend for Device {
        fn create(&self, _: &str) -> Result<PublicKey, Error> {
            Ok(PublicKey::new(
                ssh_key::public::EcdsaPublicKey::from(self.key.verifying_key()).into(),
                "",
            ))
        }
        fn sign(&self, _: &str, _: &PublicKey, msg: &[u8]) -> Result<Vec<u8>, Error> {
            if let Some(e) = self.fail.lock().unwrap().clone() {
                return Err(e);
            }
            let pause = self.pause.lock().unwrap().take();
            if let Some((entered, resume)) = pause {
                entered.send(()).unwrap();
                resume.recv_timeout(Duration::from_secs(15)).unwrap();
            }
            let sig: p256::ecdsa::Signature = self.key.sign(msg);
            Ok(sig.to_der().as_bytes().to_vec())
        }
        fn remove(&self, _: &str, _: &PublicKey) -> Result<(), Error> {
            Ok(())
        }
    }
    let f = Fixture::new(servers!());
    encrypt_fixture(&f);
    let fixture_key = vaelik_ssh::keyfile::from_openssh(f.read("id_ecdsa")).unwrap();
    let material = fixture_key.key_data().ecdsa().unwrap().private_key_bytes();
    let device = Arc::new(Device {
        key: p256::ecdsa::SigningKey::from_slice(material).unwrap(),
        fail: Mutex::default(),
        pause: Mutex::default(),
    });
    f.app.set_enclave(device.clone());
    let made =
        enclave::generate(f.app.security(), &*device, "S2 Enclave", "synthetic CI key").unwrap();
    let host = f.host(
        "enclave-auth",
        "127.0.0.1",
        BASTION,
        Settings {
            user: Some("demo".into()),
            identity_files: Some(vec![made.path]),
            identities_only: Some(true),
            host_key_policy: Some(HostKeyPolicy::AcceptNew),
            ..Settings::default()
        },
    );
    #[cfg(unix)]
    {
        // Even an agent that can sign the same fixture key must not bypass
        // the selected Secure Enclave identity's cancellation/missing state.
        let socket = f._dir.path().join("enclave-agent.sock");
        test_agent(&socket, vec![fixture_key], false);
        let mut vault = f.app.vault();
        let item = vault.get(host).unwrap();
        let rev = item.rev;
        let Data::Host(mut h) = item.body.data.clone() else {
            unreachable!()
        };
        h.settings.agent = Some(Agent::Socket(socket.display().to_string()));
        vault.update(host, rev, Data::Host(h)).unwrap();
    }
    let (term, events) = f.connect(host, |p| panic!("unexpected fallback prompt {p:?}"));
    let mut touched = false;
    loop {
        match events.recv_timeout(Duration::from_secs(30)).unwrap() {
            Event::Stage {
                stage: Stage::TouchId,
                label,
                ..
            } => {
                assert_eq!(
                    label, "S2 Enclave",
                    "the UI must show the key name, not its opaque reference"
                );
                touched = true;
            }
            Event::Connected(_) => break,
            Event::Closed { failure, .. } => panic!("enclave login failed: {failure:?}"),
            _ => {}
        }
    }
    assert!(touched);
    term.close();
    until_gone(&events);
    for error in [Error::Cancelled, Error::Missing, Error::Unavailable] {
        *device.fail.lock().unwrap() = Some(error.clone());
        let (_term, events) = f.connect(host, |p| panic!("unexpected hardware fallback {p:?}"));
        let failure = loop {
            match events.recv_timeout(Duration::from_secs(30)).unwrap() {
                Event::Connected(_) => panic!("hardware failure authenticated"),
                Event::Closed { failure, .. } => break failure,
                _ => {}
            }
        };
        if error == Error::Cancelled {
            assert_eq!(failure, Some(Failure::Cancelled));
        } else {
            assert!(matches!(failure, Some(Failure::Other(_))));
        }
    }
    // A signature that completes after locking must not reach authentication.
    *device.fail.lock().unwrap() = None;
    let (entered, waiting) = channel();
    let (resume, paused) = channel();
    *device.pause.lock().unwrap() = Some((entered, paused));
    let (_term, events) = f.connect(host, |p| panic!("late signature fallback: {p:?}"));
    waiting.recv_timeout(Duration::from_secs(15)).unwrap();
    f.app.lock_vault().unwrap();
    resume.send(()).unwrap();
    let (result, prompts) = outcome(&events);
    assert_eq!(result.unwrap_err(), Some(Failure::Cancelled));
    assert!(prompts.is_empty());
}

// ------------------------------------------------ the system's own sshd

/// What people with a Windows server have: its OpenSSH, as a service, with
/// `cmd.exe` behind it. `.github/scripts/windows-sshd.ps1` starts it in the
/// CI; where it has not, these are skipped, unless
/// `VAELIK_REQUIRE_SYSTEM_SSHD` is set.
#[cfg(windows)]
mod system_sshd {
    use super::*;
    use vaelik_app::files::{Direction, JobState, OnConflict, Request};

    /// How long the server's console may take, over a busy runner where the
    /// first one needs tens of seconds. Only a hang spends it.
    const PATIENCE: Duration = Duration::from_secs(120);

    struct Sshd {
        /// The folder with the key it lets in.
        keys: PathBuf,
        port: u16,
        user: String,
    }

    fn set(name: &str) -> Option<String> {
        std::env::var(name).ok().filter(|v| !v.is_empty())
    }

    fn find() -> Option<Sshd> {
        let sshd = Sshd {
            keys: set("VAELIK_SYSTEM_SSHD")?.into(),
            port: set("VAELIK_SYSTEM_SSHD_PORT")?.parse().ok()?,
            user: set("VAELIK_SYSTEM_SSHD_USER")?,
        };
        let up = std::net::TcpStream::connect(("127.0.0.1", sshd.port)).is_ok();
        up.then_some(sshd)
    }

    fn sshd() -> Option<Sshd> {
        let found = find();
        if found.is_none() {
            assert!(
                set("VAELIK_REQUIRE_SYSTEM_SSHD").is_none(),
                "the system's sshd is not running (.github/scripts/windows-sshd.ps1)"
            );
            skipped("the system's sshd is not running");
        }
        found
    }

    /// An app with that server as a host.
    fn with_host(sshd: &Sshd) -> (Fixture, ItemId) {
        let f = Fixture::new(sshd.keys.clone());
        let host = f.host(
            "windows",
            "127.0.0.1",
            sshd.port,
            Settings {
                user: Some(sshd.user.clone()),
                identity_files: f.key("id_ed25519"),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                ..Settings::default()
            },
        );
        (f, host)
    }

    /// Whether `mode con` has said that the console is `cols` by `rows`. Its
    /// words are in the system's language: only the numbers are looked at.
    fn says_size(screen: &str, cols: &str, rows: &str) -> bool {
        let ends_with = |n| {
            screen
                .lines()
                .any(|l| l.contains(':') && l.split_whitespace().last() == Some(n))
        };
        ends_with(cols) && ends_with(rows)
    }

    #[test]
    fn the_system_s_sshd_runs_a_shell() {
        let Some(sshd) = sshd() else { return };
        let (f, host) = with_host(&sshd);
        let (term, rx) = f.connect(host, |_| Answer::Cancel);
        let (connected, prompts) = outcome(&rx);
        let connected = connected.unwrap();
        assert!(prompts.is_empty(), "{prompts:?}");
        assert_eq!(connected.user, Some(sshd.user.clone()));
        assert_eq!(connected.trust, Trust::New);
        let system = system_of(&f, host);
        assert_eq!(
            (system.code.as_str(), system.name.as_str()),
            ("win", "Windows")
        );

        // `set` leaves its result without a line break. What is typed does
        // not have the two together, nor does the version cmd greets with.
        term.text("set /a 6*7&echo -app\r");
        let deadline = Instant::now() + PATIENCE;
        while !term.screen_text().contains("42-app") {
            assert!(
                Instant::now() < deadline,
                "no answer:\n{}",
                term.screen_text()
            );
            std::thread::sleep(Duration::from_millis(20));
        }

        // The new size and what is typed reach the console by different
        // pipes, so it is asked until it has it.
        term.resize(100, 30);
        let deadline = Instant::now() + PATIENCE;
        let mut ask = Instant::now();
        while !says_size(&term.screen_text(), "100", "30") {
            let now = Instant::now();
            assert!(now < deadline, "not resized:\n{}", term.screen_text());
            if now >= ask {
                term.text("mode con\r");
                ask = now + Duration::from_secs(2);
            }
            std::thread::sleep(Duration::from_millis(20));
        }

        term.text("exit 5\r");
        let closed = loop {
            if let Event::Closed {
                exit_code, failure, ..
            } = rx.recv_timeout(PATIENCE).unwrap()
            {
                break (exit_code, failure);
            }
        };
        // Not which one: with a console of its own in between, this server
        // (Windows Server 2025) answers 0 to an `exit 5`.
        assert!(matches!(closed, (Some(_), None)), "{closed:?}");

        let (_term, rx) = f.connect(host, |_| Answer::Cancel);
        assert_eq!(outcome(&rx).0.unwrap().trust, Trust::Known);
    }

    /// Copies `from` into `to`, and waits until all of it is there.
    fn copy(f: &Fixture, sftp: &vaelik_app::Sftp, way: Direction, from: &str, to: &str) {
        let request = Request::one(way, from, to, OnConflict::Replace);
        let id = f.app.transfer(&sftp.site(), request);
        let job = block_on(f.app.transfers().wait(id)).unwrap();
        assert_eq!(job.state, JobState::Done, "{from}: {:?}", job.error);
        assert_eq!(job.uncopied, 0, "{from}: {:?}", job.uncopied_why);
    }

    fn names(sftp: &vaelik_app::Sftp, dir: &str) -> Vec<String> {
        let entries = block_on(sftp.site().list(dir.to_owned())).unwrap();
        let mut names: Vec<String> = entries.into_iter().map(|e| e.name).collect();
        names.sort();
        names
    }

    #[test]
    fn files_go_to_the_system_s_sshd_and_back() {
        const SPACED: &str = "con espacio y ñ.txt";
        let Some(sshd) = sshd() else { return };
        let (f, host) = with_host(&sshd);
        let (sftp, events) = f.sftp(host, |_| Answer::Cancel);
        outcome(&events).0.unwrap();
        let home = block_on(sftp.site().home()).unwrap();
        assert!(
            matches!(home.as_bytes(), [b'/', drive, b':', b'/', _, ..] if drive.is_ascii_alphabetic()),
            "{home}"
        );
        let there = format!("{home}/vk-app-windows-{}", std::process::id());
        block_on(sftp.site().remove(vec![there.clone()])).unwrap();
        block_on(sftp.site().mkdir(there.clone())).unwrap();

        // No two stretches alike, so that one out of its place is seen.
        let big: Vec<u8> = (0..5u32 << 18)
            .flat_map(|i| i.wrapping_mul(0x9e37_79b1).to_le_bytes())
            .collect();
        let local = tempfile::tempdir().unwrap();
        let up = local.path().join("up");
        let tree = up.join("tree");
        std::fs::create_dir_all(tree.join("inner")).unwrap();
        std::fs::write(up.join("data.bin"), &big).unwrap();
        std::fs::write(tree.join(SPACED), b"a name").unwrap();
        std::fs::write(tree.join("inner").join("deep.txt"), b"deep").unwrap();
        for name in ["data.bin", "tree"] {
            let from = up.join(name).display().to_string();
            copy(&f, &sftp, Direction::Upload, &from, &there);
        }
        assert_eq!(names(&sftp, &there), ["data.bin", "tree"]);
        assert_eq!(names(&sftp, &format!("{there}/tree")), [SPACED, "inner"]);

        let back = |to: &str| {
            let down = local.path().join(to);
            std::fs::create_dir(&down).unwrap();
            let dest = down.display().to_string();
            for name in ["data.bin", "tree"] {
                let from = format!("{there}/{name}");
                copy(&f, &sftp, Direction::Download, &from, &dest);
            }
            down
        };
        let down = back("down");
        // Not `assert_eq`: it would print the 5 MiB.
        assert!(std::fs::read(down.join("data.bin")).unwrap() == big);
        let tree = down.join("tree");
        assert_eq!(std::fs::read(tree.join(SPACED)).unwrap(), b"a name");
        let deep = tree.join("inner").join("deep.txt");
        assert_eq!(std::fs::read(deep).unwrap(), b"deep");

        // One that is there already, by a shorter one: nothing of it is left.
        std::fs::write(up.join("data.bin"), b"replaced").unwrap();
        let from = up.join("data.bin").display().to_string();
        copy(&f, &sftp, Direction::Upload, &from, &there);
        assert_eq!(names(&sftp, &there), ["data.bin", "tree"]);
        let down = back("again");
        assert_eq!(std::fs::read(down.join("data.bin")).unwrap(), b"replaced");

        block_on(sftp.site().remove(vec![there.clone()])).unwrap();
        assert!(block_on(sftp.site().stat(there)).unwrap().is_none());
    }

    #[test]
    fn a_tunnel_through_the_system_s_sshd() {
        let Some(sshd) = sshd() else { return };
        let (f, host) = with_host(&sshd);
        let port = free_port();
        let dest = Some(("127.0.0.1", sshd.port));
        let tunnel = f.tunnel(host, ForwardKind::Local, port, dest, false);
        let rx = f.open_tunnel(tunnel, |_| Answer::Cancel);
        outcome(&rx).0.unwrap();
        assert!(is_open(&f.state(tunnel)));
        let mut s = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
        let said = banner(&mut s);
        assert!(said.starts_with("SSH-2.0-OpenSSH_for_Windows"), "{said}");
        drop(s);

        f.app.close_tunnel(tunnel);
        assert_eq!(f.state(tunnel), TunnelState::Closed);
        let deadline = Instant::now() + Duration::from_secs(5);
        while !is_free(port) {
            assert!(Instant::now() < deadline, "still listening");
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}
