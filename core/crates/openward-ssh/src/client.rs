//! SSH client on `russh`: generic transport, authentication, host trust and
//! the server-initiated channels (remote forwards, agent forwarding).
//!
//! Shaped like the future `core/crates/openward-ssh`: the transport is any
//! byte stream (TCP, ProxyCommand, or a `direct-tcpip` channel of another
//! session), so jumps and proxies compose without special cases.

use std::borrow::Cow;
use std::collections::VecDeque;
use std::future::Future;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use anyhow::Context;
use russh::client::{self, AuthResult, KeyboardInteractiveAuthResponse};
use russh::keys::agent::client::AgentClient;
use russh::keys::agent::client::AgentStream;
use russh::keys::ssh_key::encoding::Encode;
use russh::keys::ssh_key::private::KeypairData;
use russh::keys::{
    Algorithm, Certificate, EcdsaCurve, HashAlg, PrivateKey, PrivateKeyWithHashAlg, PublicKey,
    PublicKeyOrCertificate,
};
use russh::{
    Channel, ChannelId, ChannelMsg, ChannelOpenFailure, ChannelReadHalf, ChannelWriteHalf,
    MethodKind, Pty,
};
use tokio::io::AsyncWriteExt;
use tokio::process::{Child, Command};
use tokio::runtime::Handle;
use tokio::sync::{OnceCell, Semaphore, mpsc};

use crate::forward::{Forwards, Incoming, RemoteForward};
pub use crate::keyfile::{KeyError, load_secret_key as load_key};
use crate::known_hosts::{KnownHosts, Verdict};
#[cfg(feature = "test-auth")]
use crate::totp;
pub use russh::keys::agent::AgentIdentity;

#[derive(Clone, Debug)]
pub struct Target {
    pub host: String,
    pub port: u16,
}

impl Target {
    pub fn new(host: &str, port: u16) -> Self {
        Self {
            host: host.to_owned(),
            port,
        }
    }
}

/// How the bytes reach the target.
pub enum Hop<'a> {
    Tcp,
    /// A command whose stdin/stdout carry the connection (`nc host port`,
    /// `cloudflared access ssh`, `aws ssm …`). Desktop only.
    ProxyCommand(String),
    /// A `direct-tcpip` channel through an authenticated session (jump host).
    Via(&'a Session),
    /// An HTTP or SOCKS5 proxy. Fails with [`crate::proxy::ProxyAuthRequired`]
    /// when the proxy wants a password it was not given.
    Proxy(crate::proxy::Proxy),
}

/// One way to authenticate, its secrets at hand (spikes and tests).
#[cfg(feature = "test-auth")]
#[derive(Clone, Debug)]
pub enum Auth {
    Password(String),
    Key {
        path: PathBuf,
        passphrase: Option<String>,
    },
    /// An OpenSSH user certificate and its private key.
    Cert {
        key: PathBuf,
        cert: PathBuf,
    },
    /// Every identity of an ssh-agent (`SSH_AUTH_SOCK`).
    Agent {
        socket: PathBuf,
    },
    /// Answers prompts by their text: the password, then a TOTP code.
    KeyboardInteractive {
        password: String,
        totp_secret: Option<String>,
    },
}

/// A host key `known_hosts` does not vouch for: unknown, changed, or a
/// certificate that does not check out.
#[derive(Clone, Debug)]
pub struct HostKeyQuery {
    pub host: String,
    pub port: u16,
    pub key: PublicKey,
    pub verdict: Verdict,
    /// The types of the keys known for the host (with [`Verdict::OtherType`]).
    pub known_types: Vec<String>,
}

/// Decides on a [`HostKeyQuery`]: true to go on, which only counts where the
/// verdict [may be accepted](Verdict::may_be_accepted); it hears of the
/// others too. It may take its time, to ask the user.
pub type HostKeyHook =
    Arc<dyn Fn(HostKeyQuery) -> Pin<Box<dyn Future<Output = bool> + Send>> + Send + Sync>;

/// Hears what the server says before it lets anyone in (a legal notice, why
/// it will not): all of it so far, each time there is more.
pub type BannerHook = Arc<dyn Fn(String) + Send + Sync>;

#[derive(Clone)]
pub struct Options {
    pub user: String,
    pub known_hosts: Arc<Mutex<KnownHosts>>,
    /// Ask servers for host certificates (only useful with a trusted CA).
    pub host_certificates: bool,
    /// Allow `ssh-rsa` signatures, made with SHA-1, for servers older than
    /// OpenSSH 7.2 that know no other: of their host key, and of the user's
    /// RSA keys where the server announces nothing better. OpenSSH stopped
    /// allowing them in 8.8.
    pub legacy_host_keys: bool,
    /// How long the server has to answer: to set up the connection (up to
    /// the host key, without the time spent asking the user about it), and
    /// then each step of authentication. `None` waits for ever.
    pub connect_timeout: Option<Duration>,
    pub keepalive: Option<Duration>,
    /// Local agent that forwarded agent requests are relayed to.
    pub agent_forward: Option<PathBuf>,
    /// Asked about plain host keys that are not trusted. Without it they
    /// are refused (or learned, if `known_hosts` learns).
    pub on_untrusted: Option<HostKeyHook>,
    /// Told what the server says before login.
    pub on_banner: Option<BannerHook>,
}

/// What was negotiated and how the host was trusted.
#[derive(Clone, Debug, Default)]
pub struct Info {
    pub kex: String,
    pub cipher: String,
    pub mac: String,
    pub host_key: String,
    /// `SHA256:…` of the host key (of the key a certificate certifies).
    pub host_key_fingerprint: String,
    pub verdict: Option<Verdict>,
    /// From opening the transport to authenticated.
    pub connect_ms: f64,
    /// What the server said it runs, before anything else
    /// (`SSH-2.0-OpenSSH_9.2p1 Debian-2+deb12u3`).
    pub server_id: String,
}

impl Info {
    pub fn post_quantum(&self) -> bool {
        self.kex.starts_with("mlkem") || self.kex.starts_with("sntrup")
    }
}

struct Shared {
    info: Info,
    /// The key or certificate the server actually presented. Reusers need
    /// the full value, not only its display fingerprint, to re-evaluate it
    /// against the trust sources in force when they ask for the session.
    server_key: Option<PublicKeyOrCertificate>,
    remote_forwards: Forwards<Incoming>,
    started: Instant,
    /// The user is being asked about the host key: not the server's time.
    asking: bool,
    /// Time spent asking so far, still to add to the opening's limit.
    asked: Duration,
    /// The server said that it was hanging up, and why.
    dismissed: bool,
    /// What it said before login ([`banner_text`]).
    banner: String,
    /// A session has asked for the agent to go with it: only then may the
    /// server open a way to it. For as long as the connection lasts, as a
    /// server gives the later ones (another pane, tmux) the first one's.
    agent_asked: bool,
}

/// The most that is kept of what a server says before login.
const BANNER_CHARS: usize = 4096;
const BANNER_LINES: usize = 60;

/// What a server says before login, to show to a person: its lines, without
/// what could make them read as something else (control characters, those
/// that turn the direction of the text or are not seen).
fn banner_text(said: &str) -> String {
    let unseen = |c: char| {
        c.is_control()
            || matches!(
                c,
                '\u{061c}' | '\u{200b}' | '\u{200e}' | '\u{200f}' | '\u{feff}'
            )
            || matches!(c, '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{2069}')
    };
    let text: String = said
        .lines()
        .take(BANNER_LINES)
        .flat_map(|line| line.chars().chain(['\n']))
        .map(|c| if c == '\t' { ' ' } else { c })
        .filter(|c| *c == '\n' || !unseen(*c))
        .take(BANNER_CHARS)
        .collect();
    text.trim_start_matches('\n').trim_end().to_owned()
}

/// The server did not answer in time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NoAnswer(pub Duration);

impl std::fmt::Display for NoAnswer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "no answer for {} s", self.0.as_secs())
    }
}

impl std::error::Error for NoAnswer {}

/// What a ProxyCommand wrote before it went (its last lines of stderr):
/// why it failed, likely. The context of the error it failed with.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProxyCommandSaid(pub Vec<String>);

impl std::fmt::Display for ProxyCommandSaid {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "ProxyCommand: {}", self.0.join(" · "))
    }
}

/// An agent may wait for its user (a touch, an approval): longer than a
/// server's answer.
const AGENT_TIMEOUT: Duration = Duration::from_secs(120);

/// The least a server has to open what is asked of it once logged in: more
/// than the connection's own limit may be, as it may have to get a session
/// ready first.
const OPENS: Duration = Duration::from_secs(15);

/// How many ways to the agent, and how many connections to remote forwards,
/// a server may have open at once: far more than anyone uses, and an end to
/// what a hostile one can take up.
const AGENT_CHANNELS: usize = 64;
const FORWARD_CHANNELS: usize = 1024;

/// Opens a connection within `limit`, not counting the time spent asking
/// the user about the host key.
async fn within_limit<T>(
    fut: impl Future<Output = anyhow::Result<T>>,
    limit: Option<Duration>,
    shared: &Mutex<Shared>,
) -> anyhow::Result<T> {
    let Some(limit) = limit else {
        return fut.await;
    };
    tokio::pin!(fut);
    let mut deadline = tokio::time::Instant::now() + limit;
    loop {
        tokio::select! {
            out = &mut fut => return out,
            () = tokio::time::sleep_until(deadline) => {
                let mut s = shared.lock().unwrap();
                if s.asking {
                    deadline += Duration::from_secs(1);
                    continue;
                }
                let asked = std::mem::take(&mut s.asked);
                if asked.is_zero() {
                    return Err(NoAnswer(limit).into());
                }
                deadline += asked;
            }
        }
    }
}

pub struct Handler {
    target: Target,
    known_hosts: Arc<Mutex<KnownHosts>>,
    agent_forward: Option<PathBuf>,
    on_untrusted: Option<HostKeyHook>,
    on_banner: Option<BannerHook>,
    shared: Arc<Mutex<Shared>>,
    heard: Arc<Heard>,
    agent_channels: Arc<Semaphore>,
    forward_channels: Arc<Semaphore>,
}

/// When the server last sent something on any of its channels, or answered
/// something that was asked of it.
struct Heard {
    since: tokio::time::Instant,
    /// Milliseconds after `since`, plus one; 0 is never.
    at: AtomicU64,
}

impl Heard {
    fn new() -> Self {
        Self {
            since: tokio::time::Instant::now(),
            at: AtomicU64::new(0),
        }
    }

    fn something(&self) {
        let ms = self.since.elapsed().as_millis() as u64;
        self.at.store(ms + 1, Ordering::Relaxed);
    }

    fn last(&self) -> Option<tokio::time::Instant> {
        match self.at.load(Ordering::Relaxed) {
            0 => None,
            ms => Some(self.since + Duration::from_millis(ms - 1)),
        }
    }
}

impl client::Handler for Handler {
    type Error = anyhow::Error;

    async fn auth_banner(
        &mut self,
        said: &str,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        let all = {
            let mut shared = self.shared.lock().unwrap();
            let all = banner_text(&format!("{}\n{said}", shared.banner));
            if all == shared.banner {
                return Ok(());
            }
            shared.banner.clone_from(&all);
            all
        };
        if let Some(tell) = &self.on_banner {
            tell(all);
        }
        Ok(())
    }

    async fn data(
        &mut self,
        _channel: ChannelId,
        _data: &[u8],
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        self.heard.something();
        Ok(())
    }

    async fn extended_data(
        &mut self,
        _channel: ChannelId,
        _ext: u32,
        _data: &[u8],
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        self.heard.something();
        Ok(())
    }

    fn global_request_answered(&mut self) {
        self.heard.something();
    }

    async fn disconnected(
        &mut self,
        reason: client::DisconnectReason<Self::Error>,
    ) -> Result<(), Self::Error> {
        match reason {
            client::DisconnectReason::ReceivedDisconnect(_) => {
                self.shared.lock().unwrap().dismissed = true;
                Ok(())
            }
            client::DisconnectReason::Error(e) => Err(e),
        }
    }

    async fn check_server_key(
        &mut self,
        offered: &PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        let key = match offered {
            PublicKeyOrCertificate::PublicKey { key, .. } => key.clone(),
            PublicKeyOrCertificate::Certificate(cert) => PublicKey::from(cert.public_key().clone()),
        };
        let (host, port) = (&self.target.host, self.target.port);
        let (mut verdict, plain, known_types) = {
            let mut known = self.known_hosts.lock().unwrap();
            let verdict = known.check(host, port, offered);
            // As OpenSSH: a certificate that does not hold up falls back to
            // its plain key.
            let plain = match (&verdict, offered) {
                (Verdict::BadCertificate(_), PublicKeyOrCertificate::Certificate(_)) => {
                    let plain = PublicKeyOrCertificate::PublicKey {
                        key: key.clone(),
                        hash_alg: None,
                    };
                    Some(known.check(host, port, &plain))
                }
                _ => None,
            };
            let types = known.algorithms(host, port);
            let types = types.iter().map(ToString::to_string).collect();
            (verdict, plain, types)
        };
        {
            let mut shared = self.shared.lock().unwrap();
            shared.server_key = Some(copy_server_key(offered));
            shared.info.host_key_fingerprint =
                key.fingerprint(russh::keys::HashAlg::Sha256).to_string();
        }
        // The key's own verdict: the plain key's, after a bad certificate.
        let own = plain.clone().unwrap_or_else(|| verdict.clone());
        if own.trusted() {
            verdict = own.clone();
        }
        // A certified subject held for rotation needs the same failure
        // context as a changed plain key. The app still refuses Changed;
        // trusting it requires the separate explicit rotation flow. One to
        // be confirmed is asked about by its key, too.
        let reviewable_key = plain.is_some()
            || matches!(offered, PublicKeyOrCertificate::PublicKey { .. })
            || matches!(own, Verdict::Changed | Verdict::Unconfirmed);
        if let (false, Some(hook), true) = (own.trusted(), &self.on_untrusted, reviewable_key) {
            let query = HostKeyQuery {
                host: host.clone(),
                port,
                key,
                verdict: own.clone(),
                known_types,
            };
            let asked = Instant::now();
            self.shared.lock().unwrap().asking = true;
            let accepted = hook(query).await;
            let mut shared = self.shared.lock().unwrap();
            shared.asking = false;
            shared.asked += asked.elapsed();
            drop(shared);
            if accepted && own.may_be_accepted() {
                verdict = Verdict::Learned;
            } else if own == Verdict::Changed {
                // A changed key outweighs the certificate's fault.
                verdict = own;
            }
        }
        let trusted = verdict.trusted();
        self.shared.lock().unwrap().info.verdict = Some(verdict);
        Ok(trusted)
    }

    async fn kex_done(
        &mut self,
        _shared_secret: Option<&[u8]>,
        names: &russh::Names,
        session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        let mut shared = self.shared.lock().unwrap();
        shared.info.server_id = String::from_utf8_lossy(session.remote_sshid())
            .trim()
            .to_owned();
        shared.info.kex = names.kex.as_ref().to_owned();
        shared.info.cipher = names.cipher.as_ref().to_owned();
        shared.info.mac = names.client_mac.as_ref().to_owned();
        shared.info.host_key = names.key.to_string();
        Ok(())
    }

    async fn server_channel_open_forwarded_tcpip(
        &mut self,
        channel: Channel<client::Msg>,
        connected_address: &str,
        connected_port: u32,
        _originator_address: &str,
        _originator_port: u32,
        reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        // Too many, nobody's, or whoever asked for it is gone: dropping the
        // reply rejects the channel.
        let Ok(place) = Arc::clone(&self.forward_channels).try_acquire_owned() else {
            return Ok(());
        };
        self.shared.lock().unwrap().remote_forwards.hand(
            connected_address,
            connected_port,
            Incoming {
                channel,
                reply,
                _place: place,
            },
        );
        Ok(())
    }

    // Nothing here asks a server for any of these, and russh takes them
    // unless told otherwise: dropping the reply rejects the channel.

    async fn server_channel_open_session(
        &mut self,
        _channel: Channel<client::Msg>,
        _reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        Ok(())
    }

    async fn server_channel_open_direct_tcpip(
        &mut self,
        _channel: Channel<client::Msg>,
        _host_to_connect: &str,
        _port_to_connect: u32,
        _originator_address: &str,
        _originator_port: u32,
        _reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        Ok(())
    }

    async fn server_channel_open_direct_streamlocal(
        &mut self,
        _channel: Channel<client::Msg>,
        _socket_path: &str,
        _reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        Ok(())
    }

    async fn server_channel_open_forwarded_streamlocal(
        &mut self,
        _channel: Channel<client::Msg>,
        _socket_path: &str,
        _reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        Ok(())
    }

    async fn server_channel_open_x11(
        &mut self,
        _channel: Channel<client::Msg>,
        _originator_address: &str,
        _originator_port: u32,
        _reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        Ok(())
    }

    async fn server_channel_open_agent_forward(
        &mut self,
        channel: Channel<client::Msg>,
        reply: client::ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        // Not offered, not asked for by any session, or too many: dropping
        // the reply rejects the channel.
        let Some(socket) = self.agent_forward.clone() else {
            return Ok(());
        };
        if !self.shared.lock().unwrap().agent_asked {
            return Ok(());
        }
        let Ok(place) = Arc::clone(&self.agent_channels).try_acquire_owned() else {
            return Ok(());
        };
        tokio::spawn(async move {
            let _place = place;
            // Taken once there is an agent behind it: whoever asks at the
            // other end is told, instead of left waiting.
            let Ok(agent) = connect_agent(&socket).await else {
                return reply.reject(ChannelOpenFailure::ConnectFailed).await;
            };
            reply.accept().await;
            crate::agent::relay(channel.into_stream(), agent, AGENT_TIMEOUT).await;
        });
        Ok(())
    }
}

/// The local ssh-agent: a Unix socket, or a named pipe on Windows
/// (`\\.\pipe\openssh-ssh-agent`).
#[cfg(unix)]
async fn connect_agent(path: &std::path::Path) -> std::io::Result<tokio::net::UnixStream> {
    tokio::net::UnixStream::connect(path).await
}

#[cfg(windows)]
async fn connect_agent(
    path: &std::path::Path,
) -> std::io::Result<tokio::net::windows::named_pipe::NamedPipeClient> {
    /// Whoever came in last has the pipe, until the agent opens another for
    /// the next one: a moment, in one that works.
    const ERROR_PIPE_BUSY: i32 = 231;
    const LIMIT: Duration = Duration::from_secs(5);
    let asked = tokio::time::Instant::now();
    loop {
        match tokio::net::windows::named_pipe::ClientOptions::new().open(path) {
            Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY) && asked.elapsed() < LIMIT => {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            opened => return opened,
        }
    }
}

#[cfg(not(windows))]
fn platform_shell(command: &str) -> Command {
    let (shell, first) = openward_limits::launch("sh");
    let mut c = Command::new(shell);
    c.args(first).arg("-c").arg(command);
    c
}

/// The command as it is written: `cmd` does not read the quotes that would be
/// put around it as an argument, nor those inside once they are escaped. With
/// `/S` it takes off the first and the last ones, and runs the rest.
#[cfg(windows)]
fn platform_shell(command: &str) -> Command {
    /// A program with windows opens one more for each console program.
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let mut c = Command::new("cmd");
    c.raw_arg(format!("/S /C \"{command}\""))
        .creation_flags(CREATE_NO_WINDOW);
    c
}

/// ProxyCommand runs through the platform shell, as OpenSSH does, with
/// the `PATH` of a terminal.
async fn shell_command(command: &str) -> Command {
    let mut c = platform_shell(command);
    if let Some(login) = login_path().await {
        let own = std::env::var_os("PATH").unwrap_or_default();
        if let Some(path) = merge_paths(login, &own) {
            c.env("PATH", path);
        }
    }
    c
}

/// How long a connection waits for the login shell to say its `PATH`, and how
/// long that shell has: a slow profile (a computer that has just started)
/// answers for the next connection, if not for this one.
const PATH_WAIT: Duration = Duration::from_secs(3);
const PATH_LIMIT: Duration = Duration::from_secs(30);

/// The `PATH` of the user's login shell. An app opened from the Finder gets
/// launchd's (`/usr/bin:/bin:…`), without Homebrew's or the user's own
/// folders, where `cloudflared` or `aws` live.
async fn login_path() -> Option<&'static std::ffi::OsStr> {
    static PATH: LoginPath = LoginPath::new();
    if cfg!(windows) {
        return None;
    }
    PATH.get(&std::env::var_os("SHELL")?, PATH_WAIT, PATH_LIMIT)
        .await
}

/// What a login shell says of its `PATH`, asked until it answers.
struct LoginPath {
    /// `None` inside is an answer too: this shell does not say it.
    said: OnceCell<Option<std::ffi::OsString>>,
    /// Held while it is being asked: one at a time.
    asking: tokio::sync::Mutex<()>,
}

impl LoginPath {
    const fn new() -> Self {
        Self {
            said: OnceCell::const_new(),
            asking: tokio::sync::Mutex::const_new(()),
        }
    }

    async fn get(
        &'static self,
        shell: &std::ffi::OsStr,
        wait: Duration,
        limit: Duration,
    ) -> Option<&'static std::ffi::OsStr> {
        if self.said.get().is_none() {
            if let Ok(asking) = self.asking.try_lock() {
                let shell = shell.to_owned();
                // On its own: it goes on when nobody waits for it any more.
                tokio::spawn(async move {
                    // One that could not be asked has not answered.
                    if let Ok(Ok(said)) = tokio::time::timeout(limit, ask_path(&shell)).await {
                        let _ = self.said.set(said);
                    }
                    drop(asking);
                });
            }
            let _ = tokio::time::timeout(wait, self.asking.lock()).await;
        }
        self.said.get()?.as_deref()
    }
}

/// `None` from a shell that does not say it.
async fn ask_path(shell: &std::ffi::OsStr) -> std::io::Result<Option<std::ffi::OsString>> {
    use std::process::Stdio;
    use tokio::io::AsyncReadExt;
    const MARK: &str = "__openward_path__";
    // Between marks: a profile may print things of its own.
    // A profile may leave something running.
    let (shell, first) = openward_limits::launch(shell);
    let mut asked = Command::new(shell)
        .args(first)
        .args(["-l", "-c", &format!("printf '{MARK}%s{MARK}' \"$PATH\"")])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()?;
    let Some(mut out) = asked.stdout.take() else {
        return Ok(None);
    };
    let mut said = Vec::new();
    // Up to the second mark and not to the end, which does not come while
    // something that the profile left running has the output too.
    loop {
        let read = out.read_buf(&mut said).await?;
        let text = String::from_utf8_lossy(&said);
        let mut parts = text.split(MARK).skip(1);
        if let (Some(path), Some(_)) = (parts.next(), parts.next()) {
            return Ok((!path.is_empty()).then(|| path.into()));
        }
        if read == 0 {
            return Ok(None);
        }
    }
}

/// Where a program on this computer is (`mosh-client`): in the login
/// shell's `PATH`, the app's own, or the usual places of package managers
/// that an app opened from the Finder does not see.
pub async fn find_program(name: &str) -> Option<PathBuf> {
    let own = std::env::var_os("PATH").unwrap_or_default();
    let path = match login_path().await {
        Some(login) => merge_paths(login, &own).unwrap_or(own),
        None => own,
    };
    let mut dirs: Vec<PathBuf> = std::env::split_paths(&path).collect();
    for extra in [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/snap/bin",
        "/run/current-system/sw/bin",
    ] {
        dirs.push(PathBuf::from(extra));
    }
    if let Some(home) = std::env::var_os("HOME") {
        dirs.push(PathBuf::from(home).join(".nix-profile/bin"));
    }
    let file = if cfg!(windows) {
        format!("{name}.exe")
    } else {
        name.to_owned()
    };
    dirs.into_iter()
        .map(|d| d.join(&file))
        .find(|p| p.is_file())
}

/// The login shell's folders, then the app's own that it lacks.
fn merge_paths(login: &std::ffi::OsStr, own: &std::ffi::OsStr) -> Option<std::ffi::OsString> {
    let mut dirs: Vec<PathBuf> = std::env::split_paths(login).collect();
    for dir in std::env::split_paths(own) {
        if !dirs.contains(&dir) {
            dirs.push(dir);
        }
    }
    std::env::join_paths(dirs).ok()
}

/// Keeps the last lines a ProxyCommand writes to stderr, to tell why it
/// failed; the rest is read and let go, so that it never blocks.
async fn last_lines(stderr: tokio::process::ChildStderr, said: Arc<Mutex<VecDeque<String>>>) {
    use tokio::io::AsyncBufReadExt;
    let mut lines = tokio::io::BufReader::new(stderr).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let mut said = said.lock().unwrap();
        if said.len() == 3 {
            said.pop_front();
        }
        said.push_back(line.chars().take(300).collect());
    }
}

pub struct Session {
    pub handle: client::Handle<Handler>,
    shared: Arc<Mutex<Shared>>,
    heard: Arc<Heard>,
    /// The server's address, when the connection goes straight to it.
    peer: Option<SocketAddr>,
    /// The server has let a session in.
    let_in: AtomicBool,
    /// How long the server has for each step of authentication.
    limit: Option<Duration>,
    /// Methods tried, `none` aside.
    attempts: u32,
    /// Those of them that the server turned down.
    failures: u32,
    /// The user's RSA keys may sign with SHA-1.
    sha1: bool,
    /// What they sign with for this server, once it was asked.
    rsa: Option<Rsa>,
    /// See [`Session::may_want_sha1`].
    may_want_sha1: bool,
    /// The ProxyCommand process, killed with the session.
    _proxy: Option<Child>,
}

/// The most of a command's output [`Session::exec_short`] keeps.
pub const EXEC_OUTPUT: usize = 64 * 1024;

/// A terminal's modes, as OpenSSH sends its own: the usual control keys
/// (erase is DEL, what ⌫ sends), cooked mode, and UTF-8, so that ⌫ after
/// an «ñ» takes the whole character. The server keeps its own for the rest.
const PTY_MODES: &[(Pty, u32)] = &[
    (Pty::VINTR, 0x03),
    (Pty::VQUIT, 0x1c),
    (Pty::VERASE, 0x7f),
    (Pty::VKILL, 0x15),
    (Pty::VEOF, 0x04),
    (Pty::VSUSP, 0x1a),
    (Pty::VREPRINT, 0x12),
    (Pty::VWERASE, 0x17),
    (Pty::VLNEXT, 0x16),
    (Pty::ICRNL, 1),
    (Pty::IUTF8, 1),
    (Pty::ISIG, 1),
    (Pty::ICANON, 1),
    (Pty::IEXTEN, 1),
    (Pty::ECHO, 1),
    (Pty::ECHOE, 1),
    (Pty::ECHOK, 1),
    (Pty::ECHOCTL, 1),
    (Pty::ECHOKE, 1),
    (Pty::OPOST, 1),
    (Pty::ONLCR, 1),
    (Pty::CS8, 1),
    (Pty::TTY_OP_ISPEED, 38400),
    (Pty::TTY_OP_OSPEED, 38400),
];

/// Host key algorithms whose certificate variants we ask for.
const CERT_ALGORITHMS: &[Algorithm] = &[
    Algorithm::Ed25519,
    Algorithm::Ecdsa {
        curve: EcdsaCurve::NistP256,
    },
    Algorithm::Rsa {
        hash: Some(russh::keys::HashAlg::Sha512),
    },
];

/// The host key types to ask for, best first: those of the keys already
/// known for the host go ahead, as OpenSSH does, so that a host known by
/// its ECDSA key is checked against that key and not taken for a new host
/// when it also has an Ed25519 one. `ssh-rsa` with SHA-1 only if `legacy`.
fn host_key_order(known: &[Algorithm], legacy: bool) -> Vec<Algorithm> {
    let same_type = |a: &Algorithm, b: &Algorithm| match (a, b) {
        // One RSA key signs with any of the hashes.
        (Algorithm::Rsa { .. }, Algorithm::Rsa { .. }) => true,
        _ => a == b,
    };
    let (first, rest): (Vec<Algorithm>, Vec<Algorithm>) = russh::Preferred::DEFAULT
        .key
        .iter()
        .filter(|a| legacy || !matches!(a, Algorithm::Rsa { hash: None }))
        .cloned()
        .partition(|a| known.iter().any(|k| same_type(k, a)));
    first.into_iter().chain(rest).collect()
}

/// Opens the transport and checks the host key; the session still has to
/// authenticate (the `auth_*` methods) before it can open channels.
pub async fn open(target: &Target, hop: Hop<'_>, opts: &Options) -> anyhow::Result<Session> {
    let started = Instant::now();
    let mut config = client::Config {
        // Terminal traffic is many tiny writes: Nagle would hold keystrokes.
        nodelay: true,
        keepalive_interval: opts.keepalive,
        keepalive_max: 3,
        // What a server may send before we ask for more. russh's 2 MiB,
        // reopened by halves, caps a download at ~1 MiB per round trip
        // (about 20 MiB/s at 50 ms); SFTP needs far more in flight.
        window_size: 16 << 20,
        // Room for all of it: what one channel has not read yet does not hold
        // up the others, nor the answer to whether the server is there. Small
        // packets for one that is behind are put together.
        channel_buffer_size: 32 << 10,
        ..Default::default()
    };
    if opts.host_certificates {
        config.preferred.host_key_certificates = Cow::Borrowed(CERT_ALGORITHMS);
    }
    let known = opts
        .known_hosts
        .lock()
        .unwrap()
        .algorithms(&target.host, target.port);
    config.preferred.key = Cow::Owned(host_key_order(&known, opts.legacy_host_keys));
    let config = Arc::new(config);
    let shared = Arc::new(Mutex::new(Shared {
        info: Info::default(),
        server_key: None,
        remote_forwards: Forwards::default(),
        started,
        asking: false,
        asked: Duration::ZERO,
        dismissed: false,
        banner: String::new(),
        agent_asked: false,
    }));
    let heard = Arc::new(Heard::new());
    let handler = Handler {
        target: target.clone(),
        known_hosts: Arc::clone(&opts.known_hosts),
        agent_forward: opts.agent_forward.clone(),
        on_untrusted: opts.on_untrusted.clone(),
        on_banner: opts.on_banner.clone(),
        shared: Arc::clone(&shared),
        heard: Arc::clone(&heard),
        agent_channels: Arc::new(Semaphore::new(AGENT_CHANNELS)),
        forward_channels: Arc::new(Semaphore::new(FORWARD_CHANNELS)),
    };

    let mut proxy = None;
    let mut peer = None;
    let said = Arc::new(Mutex::new(VecDeque::new()));
    let mut reading = None;
    let opening = async {
        match hop {
            Hop::Tcp => {
                let stream = crate::net::connect(&target.host, target.port).await?;
                peer = stream.peer_addr().ok();
                client::connect_stream(config, stream, handler).await
            }
            Hop::ProxyCommand(command) => {
                let mut child = shell_command(&command)
                    .await
                    .stdin(std::process::Stdio::piped())
                    .stdout(std::process::Stdio::piped())
                    .stderr(std::process::Stdio::piped())
                    .kill_on_drop(true)
                    .spawn()
                    .with_context(|| format!("ProxyCommand {command}"))?;
                if let Some(stderr) = child.stderr.take() {
                    reading = Some(tokio::spawn(last_lines(stderr, Arc::clone(&said))));
                }
                let stream = tokio::io::join(
                    child.stdout.take().context("ProxyCommand stdout")?,
                    child.stdin.take().context("ProxyCommand stdin")?,
                );
                proxy = Some(child);
                client::connect_stream(config, stream, handler).await
            }
            Hop::Proxy(p) => {
                let stream = crate::proxy::connect(&p, &target.host, target.port).await?;
                client::connect_stream(config, stream, handler).await
            }
            Hop::Via(jump) => {
                let channel = jump
                    .handle
                    .channel_open_direct_tcpip(
                        target.host.as_str(),
                        u32::from(target.port),
                        "127.0.0.1",
                        0,
                    )
                    .await
                    .context("direct-tcpip through the jump host")?;
                client::connect_stream(config, channel.into_stream(), handler).await
            }
        }
    };
    let result = within_limit(opening, opts.connect_timeout, &shared).await;
    let handle = match result {
        Ok(handle) => handle,
        Err(e) => {
            // A refused host key surfaces as a generic error: say why.
            if let Some(v) = shared.lock().unwrap().info.verdict.clone()
                && !v.trusted()
            {
                return Err(UntrustedHost(v).into());
            }
            // What the ProxyCommand said before it went: why, likely.
            if let Some(reading) = reading {
                let _ = tokio::time::timeout(Duration::from_millis(500), reading).await;
            }
            let said = said.lock().unwrap();
            if !said.is_empty() {
                return Err(e.context(ProxyCommandSaid(said.iter().cloned().collect())));
            }
            return Err(e);
        }
    };
    Ok(Session {
        handle,
        shared,
        heard,
        peer,
        let_in: AtomicBool::new(false),
        limit: opts.connect_timeout,
        attempts: 0,
        failures: 0,
        sha1: opts.legacy_host_keys,
        rsa: None,
        may_want_sha1: false,
        _proxy: proxy,
    })
}

/// A plain byte stream, both ways.
pub trait Duplex: tokio::io::AsyncRead + tokio::io::AsyncWrite + Send + Unpin {}

impl<T: tokio::io::AsyncRead + tokio::io::AsyncWrite + Send + Unpin> Duplex for T {}

/// A connection that is not SSH (Telnet) to `target`, the way an SSH one
/// would go: straight, through a proxy or a ProxyCommand, or out of a
/// jump host. A ProxyCommand's program lives as long as the stream.
pub struct Stream {
    io: Box<dyn Duplex>,
    _proxy: Option<Child>,
}

impl tokio::io::AsyncRead for Stream {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
        buf: &mut tokio::io::ReadBuf<'_>,
    ) -> std::task::Poll<std::io::Result<()>> {
        Pin::new(&mut self.io).poll_read(cx, buf)
    }
}

impl tokio::io::AsyncWrite for Stream {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
        buf: &[u8],
    ) -> std::task::Poll<std::io::Result<usize>> {
        Pin::new(&mut self.io).poll_write(cx, buf)
    }

    fn poll_flush(
        mut self: Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<std::io::Result<()>> {
        Pin::new(&mut self.io).poll_flush(cx)
    }

    fn poll_shutdown(
        mut self: Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<std::io::Result<()>> {
        Pin::new(&mut self.io).poll_shutdown(cx)
    }
}

/// Opens a [`Stream`] within `limit`.
pub async fn open_stream(
    target: &Target,
    hop: Hop<'_>,
    limit: Option<Duration>,
) -> anyhow::Result<Stream> {
    let opening = async {
        Ok(match hop {
            Hop::Tcp => {
                let tcp = crate::net::connect(&target.host, target.port)
                    .await
                    .with_context(|| format!("connecting to {}:{}", target.host, target.port))?;
                Stream {
                    io: Box::new(tcp),
                    _proxy: None,
                }
            }
            Hop::ProxyCommand(command) => {
                let mut child = shell_command(&command)
                    .await
                    .stdin(std::process::Stdio::piped())
                    .stdout(std::process::Stdio::piped())
                    .stderr(std::process::Stdio::null())
                    .kill_on_drop(true)
                    .spawn()
                    .with_context(|| format!("ProxyCommand {command}"))?;
                let io = tokio::io::join(
                    child.stdout.take().context("ProxyCommand stdout")?,
                    child.stdin.take().context("ProxyCommand stdin")?,
                );
                Stream {
                    io: Box::new(io),
                    _proxy: Some(child),
                }
            }
            Hop::Proxy(p) => Stream {
                io: Box::new(crate::proxy::connect(&p, &target.host, target.port).await?),
                _proxy: None,
            },
            Hop::Via(jump) => {
                let channel = jump
                    .handle
                    .channel_open_direct_tcpip(
                        target.host.as_str(),
                        u32::from(target.port),
                        "127.0.0.1",
                        0,
                    )
                    .await
                    .context("direct-tcpip through the jump host")?;
                Stream {
                    io: Box::new(channel.into_stream()),
                    _proxy: None,
                }
            }
        })
    };
    match limit {
        Some(limit) => tokio::time::timeout(limit, opening)
            .await
            .map_err(|_| anyhow::Error::new(NoAnswer(limit)))?,
        None => opening.await,
    }
}

/// The host key was refused; the error carries the verdict.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UntrustedHost(pub Verdict);

impl std::fmt::Display for UntrustedHost {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "host key not trusted: {:?}", self.0)
    }
}

impl std::error::Error for UntrustedHost {}

/// The server has no SFTP subsystem.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NoSftp;

impl std::fmt::Display for NoSftp {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "the server has no SFTP subsystem")
    }
}

impl std::error::Error for NoSftp {}

/// Opens and authenticates with one method whose secrets are all at hand.
#[cfg(feature = "test-auth")]
pub async fn connect(
    target: &Target,
    hop: Hop<'_>,
    auth: &Auth,
    opts: &Options,
) -> anyhow::Result<Session> {
    let mut session = open(target, hop, opts).await?;
    authenticate(&mut session, &opts.user, auth).await?;
    Ok(session)
}

#[cfg(feature = "test-auth")]
async fn authenticate(session: &mut Session, user: &str, auth: &Auth) -> anyhow::Result<()> {
    let ok = match auth {
        Auth::Password(password) => session.auth_password(user, password).await?.success(),
        Auth::Key { path, passphrase } => {
            let key = load_key(path, passphrase.as_deref())?;
            session.auth_key(user, Arc::new(key)).await?.success()
        }
        Auth::Cert { key, cert } => {
            let key = load_key(key, None)?;
            let cert = russh::keys::load_openssh_certificate(cert)?;
            session
                .auth_cert(user, Arc::new(key), cert)
                .await?
                .success()
        }
        Auth::Agent { socket } => {
            let mut agent = Agent::connect(socket).await?;
            let mut ok = false;
            for held in agent.identities().await? {
                let offered = held.clone();
                let outcome = session.auth_agent(user, &mut agent, offered, &held).await?;
                if outcome.success() {
                    ok = true;
                    break;
                }
            }
            ok
        }
        Auth::KeyboardInteractive {
            password,
            totp_secret,
        } => {
            let mut step = session.kbd_start(user).await?;
            let mut rounds = 0;
            loop {
                match step {
                    Kbd::Done(outcome) => break outcome.success(),
                    Kbd::Questions { prompts, .. } => {
                        rounds += 1;
                        if rounds > 5 {
                            anyhow::bail!("keyboard-interactive: too many rounds");
                        }
                        let mut answers = Vec::with_capacity(prompts.len());
                        for (prompt, _echo) in &prompts {
                            let text = prompt.to_lowercase();
                            answers.push(if text.contains("password") {
                                password.clone()
                            } else if text.contains("verification") || text.contains("code") {
                                let secret = totp_secret.as_deref().context(
                                    "server asked for a code and there is no TOTP secret",
                                )?;
                                let now = std::time::SystemTime::now()
                                    .duration_since(std::time::UNIX_EPOCH)?
                                    .as_secs();
                                totp::code(secret, now)?
                            } else {
                                String::new()
                            });
                        }
                        step = session.kbd_respond(answers).await?;
                    }
                }
            }
        }
    };
    if !ok {
        anyhow::bail!("authentication failed ({})", auth_name(auth));
    }
    Ok(())
}

/// What the server said to an authentication attempt.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    Success,
    /// Not (yet) in. `partial` means the method was accepted but the server
    /// wants another one too.
    Continue {
        methods: Vec<MethodKind>,
        partial: bool,
    },
}

impl Outcome {
    pub fn success(&self) -> bool {
        matches!(self, Self::Success)
    }
}

impl From<AuthResult> for Outcome {
    fn from(r: AuthResult) -> Self {
        match r {
            AuthResult::Success => Self::Success,
            AuthResult::Failure {
                remaining_methods,
                partial_success,
            } => Self::Continue {
                methods: remaining_methods.to_vec(),
                partial: partial_success,
            },
        }
    }
}

/// A step of keyboard-interactive authentication.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Kbd {
    Done(Outcome),
    /// Answer each prompt (text, and whether the answer may be shown) with
    /// [`Session::kbd_respond`]. A round can have no prompts at all.
    Questions {
        name: String,
        instructions: String,
        prompts: Vec<(String, bool)>,
    },
}

impl From<KeyboardInteractiveAuthResponse> for Kbd {
    fn from(r: KeyboardInteractiveAuthResponse) -> Self {
        match r {
            KeyboardInteractiveAuthResponse::Success => Self::Done(Outcome::Success),
            KeyboardInteractiveAuthResponse::Failure {
                remaining_methods,
                partial_success,
            } => Self::Done(Outcome::Continue {
                methods: remaining_methods.to_vec(),
                partial: partial_success,
            }),
            KeyboardInteractiveAuthResponse::InfoRequest {
                name,
                instructions,
                prompts,
            } => Self::Questions {
                name,
                instructions,
                prompts: prompts.into_iter().map(|p| (p.prompt, p.echo)).collect(),
            },
        }
    }
}

/// The agent did not sign: another key or method may still do.
#[derive(Debug)]
pub enum AgentRefused {
    /// It said no (a denied confirmation, a locked agent).
    Refused(String),
    /// It did not answer in time (a key not touched): not to be asked
    /// again, its answer may still come.
    Silent(Duration),
}

impl std::fmt::Display for AgentRefused {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Refused(reason) => write!(f, "the agent did not sign: {reason}"),
            Self::Silent(limit) => write!(f, "the agent did not sign: {}", NoAnswer(*limit)),
        }
    }
}

impl std::error::Error for AgentRefused {}

/// The agent as russh's signer. Waiting for a signature, russh hears
/// nothing else: when the agent does not sign, the request is left unsent
/// and `refused` says why, so that the session takes the next one.
struct Signing<'a> {
    client: &'a mut AgentClient<Box<dyn AgentStream + Send + Unpin>>,
    /// What the agent is asked to sign with: it only knows what it holds,
    /// which is not what is offered when the certificate is a file's.
    held: &'a AgentIdentity,
    hash: Option<HashAlg>,
    limit: Option<Duration>,
    refused: Option<tokio::sync::oneshot::Sender<AgentRefused>>,
}

impl russh::Signer for Signing<'_> {
    type Error = russh::AgentAuthError;

    async fn auth_sign(
        &mut self,
        _offered: &AgentIdentity,
        _hash_alg: Option<HashAlg>,
        to_sign: Vec<u8>,
    ) -> Result<Vec<u8>, Self::Error> {
        let sign = self
            .client
            .sign_request(self.held, self.hash, to_sign.clone());
        let refused = |e: russh::keys::Error| AgentRefused::Refused(e.to_string());
        let signed = match self.limit {
            Some(limit) => match tokio::time::timeout(limit, sign).await {
                Ok(signed) => signed.map_err(refused),
                Err(_) => Err(AgentRefused::Silent(limit)),
            },
            None => sign.await.map_err(refused),
        };
        match signed {
            Ok(signed) => Ok(signed),
            Err(reason) => {
                if let Some(refused) = self.refused.take() {
                    let _ = refused.send(reason);
                }
                // Unchanged: russh sends nothing.
                Ok(to_sign)
            }
        }
    }
}

/// What signs with a key whose secret is elsewhere (a security key): it
/// gets the data to sign and gives SSH's signature, blocking meanwhile
/// (a touch).
pub type SignFn = Arc<dyn Fn(&[u8]) -> anyhow::Result<Vec<u8>> + Send + Sync>;

/// A key signed with by a [`SignFn`]; why it failed goes to `failed`.
struct ExternalSigning {
    sign: SignFn,
    failed: Option<tokio::sync::oneshot::Sender<anyhow::Error>>,
}

impl russh::Signer for ExternalSigning {
    type Error = russh::AgentAuthError;

    async fn auth_sign(
        &mut self,
        _offered: &AgentIdentity,
        _hash_alg: Option<HashAlg>,
        mut to_sign: Vec<u8>,
    ) -> Result<Vec<u8>, Self::Error> {
        let sign = Arc::clone(&self.sign);
        let data = to_sign.clone();
        let signed = tokio::task::spawn_blocking(move || sign(&data))
            .await
            .map_err(anyhow::Error::from)
            .and_then(|r| r);
        match signed {
            Ok(blob) => {
                to_sign.extend((blob.len() as u32).to_be_bytes());
                to_sign.extend(blob);
                Ok(to_sign)
            }
            Err(reason) => {
                if let Some(failed) = self.failed.take() {
                    let _ = failed.send(reason);
                }
                // Unchanged: russh sends nothing.
                Ok(to_sign)
            }
        }
    }
}

/// SSH's signature of `data`; `hash` is an RSA key's.
fn ssh_signature(key: &PrivateKey, hash: Option<HashAlg>, data: &[u8]) -> anyhow::Result<Vec<u8>> {
    use signature::Signer;
    let signature = match key.key_data() {
        KeypairData::Rsa(rsa) => (rsa, hash).try_sign(data)?,
        _ => key.try_sign(data)?,
    };
    Ok(signature.encode_vec()?)
}

/// The version of a server that is `name`, by what it says it runs. The
/// third number may not be there, and is the `p1` of OpenSSH.
fn version_of(name: &str, server_id: &str) -> Option<(u32, u32, u32)> {
    let (_, version) = server_id.split_once(name)?;
    // OpenSSH's may have `for_Windows_` first.
    let version = version.trim_start_matches(|c: char| !c.is_ascii_digit());
    let mut numbers = version.split(|c: char| !c.is_ascii_digit());
    let mut next = || numbers.next()?.parse::<u32>().ok();
    Some((next()?, next()?, next().unwrap_or(0)))
}

/// OpenSSH up to 7.7 says it takes SHA-2 signatures of RSA keys, and has no
/// name for their certificates with them (`rsa-sha2-512-cert-v01@…`): they
/// go by their old one, whatever the signature is.
fn names_rsa_certificates_as_before(server_id: &str) -> bool {
    version_of("OpenSSH_", server_id).is_some_and(|v| v < (7, 8, 0))
}

/// Servers that say nothing of what they take, and do not turn down a name
/// that they do not know: Paramiko hangs up, before 2.9, and libssh leaves
/// it without an answer, before 0.8.3. No password would be asked for.
fn chokes_on_sha2(server_id: &str) -> bool {
    version_of("paramiko_", server_id).is_some_and(|v| v < (2, 9, 0))
        || version_of("libssh", server_id).is_some_and(|v| v < (0, 8, 3))
}

/// What the user's RSA keys sign with for a server.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Rsa {
    /// With this: `None` is `ssh-rsa`, SHA-1.
    Signs(Option<HashAlg>),
    /// With SHA-256, to see: the server does not say what it takes, and those
    /// older than OpenSSH 7.2 take only SHA-1.
    Tries,
    /// With nothing: it only takes SHA-1, which is not allowed.
    OnlySha1,
    /// With nothing: it takes no RSA key.
    NotTaken,
}

/// `announced` is what the server at `server_id` says it takes, if it says;
/// `sha1`, whether SHA-1 is allowed.
fn rsa_signature(announced: Option<&[Algorithm]>, server_id: &str, sha1: bool) -> Rsa {
    let Some(announced) = announced else {
        // One try only: the server counts each that it turns down.
        return if sha1 {
            Rsa::Signs(None)
        } else if chokes_on_sha2(server_id) {
            Rsa::OnlySha1
        } else {
            Rsa::Tries
        };
    };
    // OpenSSH 7.4, which CentOS 7 has, takes SHA-2 and leaves it out of what
    // it says: `ssh` knows it by its version too.
    let forgets = matches!(version_of("OpenSSH_", server_id), Some((7, 4, _)));
    let takes = |hash: Option<HashAlg>| {
        announced.contains(&Algorithm::Rsa { hash }) || (forgets && hash.is_some())
    };
    let sha2 = [HashAlg::Sha512, HashAlg::Sha256].map(Some);
    match sha2.into_iter().find(|hash| takes(*hash)) {
        Some(hash) => Rsa::Signs(hash),
        None if !takes(None) => Rsa::NotTaken,
        None if sha1 => Rsa::Signs(None),
        None => Rsa::OnlySha1,
    }
}

/// How what is offered with an RSA key is named, and what it signs with.
#[derive(Clone, Copy, Default)]
struct RsaHash {
    named: Option<HashAlg>,
    signs: Option<HashAlg>,
    /// The server may not know it.
    tries: bool,
}

/// A local ssh-agent.
pub struct Agent {
    client: AgentClient<Box<dyn AgentStream + Send + Unpin>>,
}

impl Agent {
    pub async fn connect(socket: &Path) -> anyhow::Result<Self> {
        let stream = connect_agent(socket)
            .await
            .with_context(|| format!("agent at {}", socket.display()))?;
        Ok(Self {
            client: AgentClient::connect(stream).dynamic(),
        })
    }

    /// What the agent holds, in its order: keys, and keys with a
    /// certificate. One added with its certificate (`ssh-add`) is there
    /// both ways.
    pub async fn identities(&mut self) -> anyhow::Result<Vec<AgentIdentity>> {
        Ok(self.client.request_identities().await?)
    }
}

#[cfg(feature = "test-auth")]
pub fn auth_name(auth: &Auth) -> &'static str {
    match auth {
        Auth::Password(_) => "password",
        Auth::Key { .. } => "publickey",
        Auth::Cert { .. } => "certificate",
        Auth::Agent { .. } => "agent",
        Auth::KeyboardInteractive { .. } => "keyboard-interactive",
    }
}

/// Output of a command run with `exec`.
pub struct Output {
    pub stdout: Vec<u8>,
    pub status: Option<u32>,
}

impl Output {
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.stdout).trim().to_owned()
    }
}

impl Session {
    pub fn info(&self) -> Info {
        self.shared.lock().unwrap().info.clone()
    }

    /// The address of the server that this connection got to; `None` when it
    /// goes through a jump host, a proxy or a ProxyCommand.
    pub fn peer(&self) -> Option<SocketAddr> {
        self.peer
    }

    /// What the server has said before login, to show as its words.
    pub fn banner(&self) -> Option<String> {
        let shared = self.shared.lock().unwrap();
        (!shared.banner.is_empty()).then(|| shared.banner.clone())
    }

    /// The host key or certificate accepted when this transport opened.
    pub fn server_key(&self) -> Option<PublicKeyOrCertificate> {
        self.shared
            .lock()
            .unwrap()
            .server_key
            .as_ref()
            .map(copy_server_key)
    }

    fn done(&mut self, outcome: Outcome) -> Outcome {
        if self.attempts > 0 && matches!(outcome, Outcome::Continue { partial: false, .. }) {
            self.failures += 1;
        }
        if outcome.success() {
            let mut shared = self.shared.lock().unwrap();
            shared.info.connect_ms = shared.started.elapsed().as_secs_f64() * 1e3;
        }
        outcome
    }

    /// How long the server has to open what is asked of it once logged in.
    fn opening_limit(&self) -> Option<Duration> {
        self.limit.map(|limit| limit.max(OPENS))
    }

    /// The server's answer to a step, within the limit.
    async fn answer<T, E: Into<anyhow::Error>>(
        limit: Option<Duration>,
        step: impl Future<Output = Result<T, E>>,
    ) -> anyhow::Result<T> {
        match limit {
            Some(limit) => tokio::time::timeout(limit, step)
                .await
                .map_err(|_| NoAnswer(limit))?
                .map_err(Into::into),
            None => step.await.map_err(Into::into),
        }
    }

    /// The `none` method: lets in servers without authentication and
    /// otherwise lists the methods they accept.
    pub async fn auth_none(&mut self, user: &str) -> anyhow::Result<Outcome> {
        let r = Self::answer(self.limit, self.handle.authenticate_none(user)).await?;
        Ok(self.done(r.into()))
    }

    pub async fn auth_password(&mut self, user: &str, password: &str) -> anyhow::Result<Outcome> {
        self.attempts += 1;
        let r = Self::answer(
            self.limit,
            self.handle.authenticate_password(user, password),
        )
        .await?;
        Ok(self.done(r.into()))
    }

    pub async fn auth_key(&mut self, user: &str, key: Arc<PrivateKey>) -> anyhow::Result<Outcome> {
        self.attempts += 1;
        let hash = self.rsa_hash(&key.public_key().clone().into()).await?;
        let r = Self::answer(
            self.limit,
            self.handle
                .authenticate_publickey(user, PrivateKeyWithHashAlg::new(key, hash.signs)),
        )
        .await?;
        let outcome = self.done(r.into());
        Ok(self.answered(hash, outcome))
    }

    /// Whether to offer `key`, or its certificate: an RSA one that could sign
    /// with nothing that the server takes is not.
    pub async fn takes(&mut self, key: &PublicKey) -> anyhow::Result<bool> {
        Ok(!key.algorithm().is_rsa() || self.takes_rsa().await?)
    }

    /// [`takes`](Self::takes), of any RSA key.
    pub async fn takes_rsa(&mut self) -> anyhow::Result<bool> {
        Ok(match self.rsa().await? {
            Rsa::Signs(_) | Rsa::Tries => true,
            Rsa::OnlySha1 => {
                self.may_want_sha1 = true;
                false
            }
            Rsa::NotTaken => false,
        })
    }

    /// An RSA key did not do here, and it may be for want of SHA-1, which
    /// [is not allowed](Options::legacy_host_keys): the server says that it
    /// takes nothing else, or does not say what it takes.
    pub fn may_want_sha1(&self) -> bool {
        self.may_want_sha1
    }

    /// What RSA keys sign with here. The server is asked once: russh waits a
    /// second for one that does not say.
    async fn rsa(&mut self) -> anyhow::Result<Rsa> {
        if let Some(rsa) = self.rsa {
            return Ok(rsa);
        }
        let announced = self.handle.server_sig_algs().await?;
        let rsa = rsa_signature(announced.as_deref(), &self.info().server_id, self.sha1);
        self.rsa = Some(rsa);
        Ok(rsa)
    }

    /// What `offered` signs with, if it is of an RSA key.
    async fn rsa_hash(&mut self, offered: &AgentIdentity) -> anyhow::Result<RsaHash> {
        if !offered.public_key().algorithm().is_rsa() {
            return Ok(RsaHash::default());
        }
        let rsa = self.rsa().await?;
        let signs = match rsa {
            Rsa::Signs(hash) => hash,
            Rsa::Tries => Some(HashAlg::Sha256),
            Rsa::OnlySha1 | Rsa::NotTaken => {
                anyhow::bail!("the server takes no signature that an RSA key makes here")
            }
        };
        let as_before = matches!(offered, AgentIdentity::Certificate { .. })
            && names_rsa_certificates_as_before(&self.info().server_id);
        Ok(RsaHash {
            named: signs.filter(|_| !as_before),
            signs,
            tries: rsa == Rsa::Tries,
        })
    }

    /// `outcome` is the server's answer to a key, which signs with `hash`.
    /// Once it takes one, whichever, what is missing is not another.
    fn answered(&mut self, hash: RsaHash, outcome: Outcome) -> Outcome {
        self.may_want_sha1 = matches!(outcome, Outcome::Continue { partial: false, .. })
            && (self.may_want_sha1 || hash.tries);
        outcome
    }

    /// Offers a key or a certificate, which `signer` signs with if the
    /// server would take it.
    async fn offer<S: russh::Signer>(
        &mut self,
        user: &str,
        offered: AgentIdentity,
        named: Option<HashAlg>,
        signer: &mut S,
    ) -> Result<AuthResult, S::Error> {
        match offered {
            AgentIdentity::PublicKey { key, .. } => {
                self.handle
                    .authenticate_publickey_with(user, key, named, signer)
                    .await
            }
            AgentIdentity::Certificate { certificate, .. } => {
                self.handle
                    .authenticate_certificate_with(user, certificate, named, signer)
                    .await
            }
        }
    }

    /// An OpenSSH user certificate and its private key.
    pub async fn auth_cert(
        &mut self,
        user: &str,
        key: Arc<PrivateKey>,
        cert: Certificate,
    ) -> anyhow::Result<Outcome> {
        self.attempts += 1;
        let offered = AgentIdentity::from(cert);
        let hash = self.rsa_hash(&offered).await?;
        let sign: SignFn = Arc::new(move |data: &[u8]| ssh_signature(&key, hash.signs, data));
        let outcome = self
            .offer_signed(user, offered, hash.named, sign, self.limit)
            .await?;
        Ok(self.answered(hash, outcome))
    }

    /// Something offered that the agent signs with `held`, one of its
    /// [identities](Agent::identities): that same one, or a certificate it
    /// does not hold, for a key it does.
    pub async fn auth_agent(
        &mut self,
        user: &str,
        agent: &mut Agent,
        offered: AgentIdentity,
        held: &AgentIdentity,
    ) -> anyhow::Result<Outcome> {
        self.attempts += 1;
        let hash = self.rsa_hash(&offered).await?;
        let limit = self.limit;
        let (refused, refusal) = tokio::sync::oneshot::channel();
        let mut signing = Signing {
            client: &mut agent.client,
            held,
            hash: hash.signs,
            limit: limit.map(|_| AGENT_TIMEOUT),
            refused: Some(refused),
        };
        let step = async {
            tokio::select! {
                r = self.offer(user, offered, hash.named, &mut signing) => {
                    r.map_err(anyhow::Error::from)
                }
                Ok(reason) = refusal => Err(reason.into()),
            }
        };
        // The agent's time, then the server's.
        let r = Self::answer(limit.map(|l| AGENT_TIMEOUT + l), step).await?;
        let outcome = self.done(r.into());
        Ok(self.answered(hash, outcome))
    }

    /// A key whose secret is elsewhere (a security key), alone or with its
    /// certificate: `sign` signs, and may take a while (it waits for a
    /// touch). Why it could not sign is this call's error.
    pub async fn auth_signed(
        &mut self,
        user: &str,
        offered: impl Into<AgentIdentity>,
        sign: SignFn,
    ) -> anyhow::Result<Outcome> {
        self.attempts += 1;
        // The touch's time, then the server's.
        let limit = self.limit.map(|l| AGENT_TIMEOUT + l);
        let outcome = self
            .offer_signed(user, offered.into(), None, sign, limit)
            .await?;
        Ok(self.answered(RsaHash::default(), outcome))
    }

    async fn offer_signed(
        &mut self,
        user: &str,
        offered: AgentIdentity,
        named: Option<HashAlg>,
        sign: SignFn,
        limit: Option<Duration>,
    ) -> anyhow::Result<Outcome> {
        let (failed, failure) = tokio::sync::oneshot::channel();
        let mut signing = ExternalSigning {
            sign,
            failed: Some(failed),
        };
        let step = async {
            tokio::select! {
                r = self.offer(user, offered, named, &mut signing) => {
                    r.map_err(anyhow::Error::from)
                }
                Ok(reason) = failure => Err(reason),
            }
        };
        let r = Self::answer(limit, step).await?;
        Ok(self.done(r.into()))
    }

    pub async fn kbd_start(&mut self, user: &str) -> anyhow::Result<Kbd> {
        self.attempts += 1;
        let r = Self::answer(
            self.limit,
            self.handle
                .authenticate_keyboard_interactive_start(user, None),
        )
        .await?;
        Ok(self.kbd_done(r.into()))
    }

    pub async fn kbd_respond(&mut self, answers: Vec<String>) -> anyhow::Result<Kbd> {
        let r = Self::answer(
            self.limit,
            self.handle
                .authenticate_keyboard_interactive_respond(answers),
        )
        .await?;
        Ok(self.kbd_done(r.into()))
    }

    fn kbd_done(&mut self, step: Kbd) -> Kbd {
        match step {
            Kbd::Done(outcome) => Kbd::Done(self.done(outcome)),
            questions => questions,
        }
    }

    pub fn is_closed(&self) -> bool {
        self.handle.is_closed()
    }

    /// Waits until it [is closed](Self::is_closed).
    pub async fn closed(&self) {
        self.handle.closed().await;
    }

    /// The server hung up once a method was tried: it gave up on us
    /// (`MaxAuthTries`), which trying again would not change.
    pub fn gave_up(&self) -> bool {
        self.attempts > 0 && self.is_closed()
    }

    /// It hung up without a word: a login that took too long, or a cut. A
    /// server that gives up on us says so.
    pub fn went_silently(&self) -> bool {
        self.is_closed() && !self.shared.lock().unwrap().dismissed
    }

    /// How many times the server turned something down, `none` aside: what it
    /// counts for its `MaxAuthTries`.
    pub fn failures(&self) -> u32 {
        self.failures
    }

    /// It hung up for another reason than what was tried.
    pub fn forget_attempts(&mut self) {
        self.attempts = 0;
    }

    /// Runs a command, optionally with agent forwarding and environment.
    pub async fn exec_with(
        &self,
        command: &str,
        agent_forward: bool,
        env: &[(&str, &str)],
    ) -> anyhow::Result<Output> {
        self.run(command, agent_forward, env, usize::MAX).await
    }

    pub async fn exec(&self, command: &str) -> anyhow::Result<Output> {
        self.exec_with(command, false, &[]).await
    }

    /// A command whose answer is short (a name, a yes or no): at most
    /// [`EXEC_OUTPUT`] of it is kept, whatever the server sends, and past
    /// that the command is let go.
    pub async fn exec_short(&self, command: &str) -> anyhow::Result<Output> {
        self.run(command, false, &[], EXEC_OUTPUT).await
    }

    /// A short command whose answer is complete as soon as `done` says so
    /// (a line it waits for), even if something it left running keeps the
    /// channel open: what came until then, its status if it ended.
    pub async fn exec_until(
        &self,
        command: &str,
        done: impl Fn(&str) -> bool,
    ) -> anyhow::Result<Output> {
        let mut channel = self.session_channel().await?;
        channel.exec(true, command).await?;
        let mut out = Output {
            stdout: Vec::new(),
            status: None,
        };
        while let Some(msg) = channel.wait().await {
            match msg {
                ChannelMsg::Data { data } | ChannelMsg::ExtendedData { data, .. } => {
                    let room = EXEC_OUTPUT - out.stdout.len();
                    out.stdout.extend_from_slice(&data[..data.len().min(room)]);
                    if data.len() > room || done(&String::from_utf8_lossy(&out.stdout)) {
                        break;
                    }
                }
                ChannelMsg::ExitStatus { exit_status } => out.status = Some(exit_status),
                ChannelMsg::Close => break,
                _ => {}
            }
        }
        Ok(out)
    }

    async fn run(
        &self,
        command: &str,
        agent_forward: bool,
        env: &[(&str, &str)],
        max: usize,
    ) -> anyhow::Result<Output> {
        let mut channel = self.session_channel().await?;
        if agent_forward {
            self.forward_agent(&channel).await?;
        }
        for (k, v) in env {
            channel.set_env(true, *k, *v).await?;
        }
        channel.exec(true, command).await?;
        let mut out = Output {
            stdout: Vec::new(),
            status: None,
        };
        while let Some(msg) = channel.wait().await {
            match msg {
                ChannelMsg::Data { data } => {
                    let room = max - out.stdout.len();
                    out.stdout.extend_from_slice(&data[..data.len().min(room)]);
                    if data.len() > room {
                        // Enough: the rest is not read (the channel closes).
                        break;
                    }
                }
                ChannelMsg::ExitStatus { exit_status } => out.status = Some(exit_status),
                ChannelMsg::Close => break,
                _ => {}
            }
        }
        Ok(out)
    }

    /// Asks for the agent to go with a session. Noted before it is asked: the
    /// server may use it at once.
    async fn forward_agent(&self, channel: &Held) -> anyhow::Result<()> {
        self.shared.lock().unwrap().agent_asked = true;
        channel.agent_forward(false).await?;
        Ok(())
    }

    /// A new session channel, that closes when it is let go of. Fails with
    /// [`NoMoreSessions`] if the server lets no more of them in: it says so,
    /// or, having let others in, answers anything but that. With none let in
    /// yet, one that does not answer in time is [`NoAnswer`].
    async fn session_channel(&self) -> anyhow::Result<Held> {
        // A command that is about to end takes a place too: it is asked
        // again, after each of these.
        let mut again = [200, 400, 800].into_iter().map(Duration::from_millis);
        loop {
            let opened = tokio::select! {
                opened = self.handle.channel_open_session() => opened,
                () = self.is_passed_over(), if self.has_let_in() => {
                    return Err(NoMoreSessions.into());
                }
                late = self.is_late(), if !self.has_let_in() => return Err(late.into()),
            };
            match opened {
                Ok(channel) => {
                    self.let_in.store(true, Ordering::Relaxed);
                    return Ok(Held {
                        channel: Some(channel),
                        early: None,
                        runtime: Handle::current(),
                    });
                }
                Err(russh::Error::ChannelOpenFailure(_)) => match again.next() {
                    Some(wait) if self.has_let_in() => tokio::time::sleep(wait).await,
                    _ => return Err(NoMoreSessions.into()),
                },
                Err(e) => return Err(e.into()),
            }
        }
    }

    /// Until something asked for now should have had its answer: the server
    /// has had [`LETS_IN`] for it, and answers to what came after.
    async fn is_passed_over(&self) {
        loop {
            tokio::time::sleep(LETS_IN).await;
            if self.ping().await {
                return;
            }
        }
    }

    /// Until the server has had its time to open something.
    async fn is_late(&self) -> NoAnswer {
        let Some(limit) = self.opening_limit() else {
            return std::future::pending().await;
        };
        tokio::time::sleep(limit).await;
        NoAnswer(limit)
    }

    /// Whether the server has let a session in on this connection.
    pub fn has_let_in(&self) -> bool {
        self.let_in.load(Ordering::Relaxed)
    }

    /// Whether the server lets one more session in: an error if not
    /// ([`NoMoreSessions`]).
    pub async fn lets_in(&self) -> anyhow::Result<()> {
        self.session_channel().await.map(drop)
    }

    /// When the server last sent something, on any channel, or answered
    /// something.
    pub fn last_heard(&self) -> Option<tokio::time::Instant> {
        self.heard.last()
    }

    /// An interactive shell on a PTY.
    pub async fn shell(
        &self,
        term: &str,
        cols: u32,
        rows: u32,
    ) -> anyhow::Result<Channel<client::Msg>> {
        let shell = self.shell_with(term, cols, rows, &[], false).await?;
        Ok(shell.release())
    }

    /// A shell with environment variables (servers accept only those their
    /// `AcceptEnv` lists, silently dropping the rest) and, optionally, the
    /// agent forwarded.
    pub async fn shell_with(
        &self,
        term: &str,
        cols: u32,
        rows: u32,
        env: &[(String, String)],
        agent_forward: bool,
    ) -> anyhow::Result<Held> {
        let channel = self.session_channel().await?;
        if agent_forward {
            self.forward_agent(&channel).await?;
        }
        for (k, v) in env {
            channel.set_env(false, k.as_str(), v.as_str()).await?;
        }
        channel
            .request_pty(true, term, cols, rows, 0, 0, PTY_MODES)
            .await?;
        channel.request_shell(true).await?;
        Ok(channel)
    }

    /// As [`Session::shell_with`], running `command` on the PTY instead of
    /// the login shell (tmux, for a session that survives a cut).
    pub async fn command_with(
        &self,
        command: &str,
        term: &str,
        cols: u32,
        rows: u32,
        env: &[(String, String)],
        agent_forward: bool,
    ) -> anyhow::Result<Held> {
        let channel = self.session_channel().await?;
        if agent_forward {
            self.forward_agent(&channel).await?;
        }
        for (k, v) in env {
            channel.set_env(false, k.as_str(), v.as_str()).await?;
        }
        channel
            .request_pty(true, term, cols, rows, 0, 0, PTY_MODES)
            .await?;
        channel.exec(true, command).await?;
        Ok(channel)
    }

    /// Asks the server for an answer (`keepalive@openssh.com`) and waits
    /// for it. Returns false when the connection is gone.
    pub async fn ping(&self) -> bool {
        self.handle.send_ping().await.is_ok() && !self.handle.is_closed()
    }

    /// A channel running the server's SFTP subsystem, as a byte stream for
    /// an SFTP client. Fails with [`NoSftp`] when the server has none (a
    /// Dropbear without `sftp-server`, a router), and with [`NoAnswer`] when it
    /// does not say.
    pub async fn sftp(&self) -> anyhow::Result<russh::ChannelStream<client::Msg>> {
        let mut channel = self.session_channel().await?;
        let asked = async {
            channel.request_subsystem(true, "sftp").await?;
            loop {
                match channel.wait().await {
                    Some(ChannelMsg::Success) => return anyhow::Ok(()),
                    Some(ChannelMsg::Failure) | Some(ChannelMsg::Close) | None => {
                        return Err(NoSftp.into());
                    }
                    Some(_) => {}
                }
            }
        };
        Self::answer(self.opening_limit(), asked).await?;
        Ok(channel.release().into_stream())
    }

    /// Asks the server to listen on `127.0.0.1:0` and carries what comes to
    /// `local`, for as long as the session lasts. Returns the port the server
    /// picked.
    #[cfg(feature = "test-auth")]
    pub async fn remote_forward(&self, local: (&str, u16)) -> anyhow::Result<u32> {
        let mut forward = self.remote_forward_on("127.0.0.1", 0).await?;
        let (port, host, local_port) = (forward.port, local.0.to_owned(), local.1);
        tokio::spawn(async move {
            while let Some(incoming) = forward.next().await {
                let host = host.clone();
                tokio::spawn(async move { incoming.relay(&host, local_port).await });
            }
        });
        Ok(port)
    }

    /// Asks the server to listen on `address:port` (0: it picks); what comes
    /// there is the returned forward's to take. Fails if the server will not:
    /// the port is taken, or it does not allow forwarding; with [`NoAnswer`],
    /// if it does not say.
    pub async fn remote_forward_on(
        &self,
        address: &str,
        port: u32,
    ) -> anyhow::Result<RemoteForward> {
        let (forward, incoming) = mpsc::unbounded_channel();
        let asked = (address.to_owned(), port);
        let new = port != 0
            && self
                .shared
                .lock()
                .unwrap()
                .remote_forwards
                .expect(asked.clone(), &forward);
        let asking = self.handle.tcpip_forward(address, port);
        match Self::answer(self.opening_limit(), asking).await {
            Ok(got) => {
                // With a fixed port the server answers 0: the port is the one
                // asked.
                let port = if port == 0 { got } else { port };
                self.shared
                    .lock()
                    .unwrap()
                    .remote_forwards
                    .set((asked.0, port), forward);
                Ok(RemoteForward { port, incoming })
            }
            Err(e) if e.is::<NoAnswer>() => {
                drop(incoming);
                // It may still say yes: what comes then is refused, and it is
                // told to stop. Only as long as it takes to be sent.
                let cancel = self.handle.cancel_tcpip_forward(address, port);
                let _ = tokio::time::timeout(Duration::from_secs(1), cancel).await;
                Err(e)
            }
            Err(e) => {
                drop(incoming);
                if new {
                    self.shared.lock().unwrap().remote_forwards.forget(&asked);
                }
                Err(e)
            }
        }
    }

    /// The server stops listening there for us, once its [`RemoteForward`] is
    /// gone. The connections that came already are whoever took them's to end.
    pub async fn cancel_remote_forward(&self, address: &str, port: u32) {
        let cancel = self.handle.cancel_tcpip_forward(address, port);
        if Self::answer(self.opening_limit(), cancel).await.is_ok() {
            let at = (address.to_owned(), port);
            self.shared.lock().unwrap().remote_forwards.forget(&at);
        }
    }

    pub async fn disconnect(&self) {
        let _ = self
            .handle
            .disconnect(russh::Disconnect::ByApplication, "", "en")
            .await;
    }
}

fn copy_server_key(key: &PublicKeyOrCertificate) -> PublicKeyOrCertificate {
    match key {
        PublicKeyOrCertificate::PublicKey { key, hash_alg } => PublicKeyOrCertificate::PublicKey {
            key: key.clone(),
            hash_alg: *hash_alg,
        },
        PublicKeyOrCertificate::Certificate(certificate) => {
            PublicKeyOrCertificate::Certificate(certificate.clone())
        }
    }
}

/// A session channel that closes when it is let go of. russh forgets its own
/// end and says nothing: on a connection that stays up for others, what runs
/// at the other end would too.
pub struct Held {
    channel: Option<Channel<client::Msg>>,
    /// What came while waiting for something else.
    early: Option<ChannelMsg>,
    runtime: Handle,
}

impl Held {
    /// The channel itself, for something else to close.
    fn release(mut self) -> Channel<client::Msg> {
        self.channel.take().expect("held until it is let go of")
    }

    /// Waits for the server's answer to the `asked` requests made on it, that
    /// it lets them do. Some take one more session in only to turn down its
    /// shell: [`NoMoreSessions`], as well. One that does not say is taken to.
    pub async fn is_let_in(&mut self, mut asked: usize) -> anyhow::Result<()> {
        let until = tokio::time::Instant::now() + LETS_IN;
        while asked > 0 {
            let Ok(said) = tokio::time::timeout_at(until, self.wait()).await else {
                return Ok(());
            };
            match said {
                Some(ChannelMsg::Success) => asked -= 1,
                Some(ChannelMsg::Failure | ChannelMsg::Eof | ChannelMsg::Close) => {
                    return Err(NoMoreSessions.into());
                }
                Some(data @ (ChannelMsg::Data { .. } | ChannelMsg::ExtendedData { .. })) => {
                    self.early = Some(data);
                    return Ok(());
                }
                Some(_) => {}
                None => return Err(russh::Error::Disconnect.into()),
            }
        }
        Ok(())
    }

    /// Its two ends: it closes when the one that writes goes.
    pub fn split(mut self) -> (HeldReader, HeldWriter) {
        let runtime = self.runtime.clone();
        let early = self.early.take();
        let (half, write) = self.release().split();
        let write = HeldWriter {
            half: Some(write),
            runtime,
        };
        (HeldReader { early, half }, write)
    }
}

/// The end of a [`Held`] channel that reads.
pub struct HeldReader {
    early: Option<ChannelMsg>,
    half: ChannelReadHalf,
}

impl HeldReader {
    pub async fn wait(&mut self) -> Option<ChannelMsg> {
        match self.early.take() {
            Some(early) => Some(early),
            None => self.half.wait().await,
        }
    }
}

impl std::ops::Deref for Held {
    type Target = Channel<client::Msg>;

    fn deref(&self) -> &Self::Target {
        self.channel.as_ref().expect("held until it is let go of")
    }
}

impl std::ops::DerefMut for Held {
    fn deref_mut(&mut self) -> &mut Self::Target {
        self.channel.as_mut().expect("held until it is let go of")
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        if let Some(channel) = self.channel.take() {
            // To one that closed already, it is nothing.
            self.runtime.spawn(async move { channel.close().await });
        }
    }
}

/// The end of a [`Held`] channel that writes.
pub struct HeldWriter {
    half: Option<ChannelWriteHalf<client::Msg>>,
    runtime: Handle,
}

impl std::ops::Deref for HeldWriter {
    type Target = ChannelWriteHalf<client::Msg>;

    fn deref(&self) -> &Self::Target {
        self.half.as_ref().expect("held until it is let go of")
    }
}

impl Drop for HeldWriter {
    fn drop(&mut self) {
        if let Some(half) = self.half.take() {
            self.runtime.spawn(async move { half.close().await });
        }
    }
}

/// The server lets no more sessions in on the connection (`MaxSessions`),
/// which goes on.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
#[error("the server lets no more sessions in on this connection")]
pub struct NoMoreSessions;

/// How long a server may take to let one more session in.
const LETS_IN: Duration = Duration::from_secs(10);

/// Writes all of `data` to a channel.
pub async fn send(channel: &Channel<client::Msg>, data: &[u8]) -> anyhow::Result<()> {
    let mut writer = channel.make_writer();
    writer.write_all(data).await?;
    writer.flush().await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What the app raises for itself, a ProxyCommand does not see.
    #[cfg(target_os = "macos")]
    #[tokio::test]
    async fn a_proxy_command_has_the_limit_of_open_files_it_always_had() {
        const TOLD: &str = "OPENWARD_TEST_PROXY_LIMIT";
        if std::env::var_os(TOLD).is_none() {
            // As the Finder opens the app, and in a process of its own: the
            // limit is of all of it.
            let out = std::process::Command::new("/bin/sh")
                .args(["-c", "ulimit -S -n 256; exec \"$@\"", "sh"])
                .arg(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "client::tests::a_proxy_command_has_the_limit_of_open_files_it_always_had",
                    "--nocapture",
                ])
                .env(TOLD, "1")
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
            return;
        }
        openward_limits::raise_open_files();
        let command = "echo \"$(ulimit -Sn) 'as it is' $((6*7))\"";
        let out = platform_shell(command).output().await.unwrap();
        assert_eq!(String::from_utf8_lossy(&out.stdout), "256 'as it is' 42\n");
    }

    #[test]
    fn rsa_certificates_go_by_their_old_name_up_to_openssh_7_7() {
        for (server_id, before) in [
            ("SSH-2.0-OpenSSH_7.4", true),
            ("SSH-2.0-OpenSSH_7.7p1 Ubuntu-4ubuntu0.3", true),
            ("SSH-2.0-OpenSSH_6.6.1p1", true),
            ("SSH-2.0-OpenSSH_for_Windows_7.7", true),
            ("SSH-2.0-OpenSSH_7.8", false),
            ("SSH-2.0-OpenSSH_9.2p1 Debian-2+deb12u3", false),
            ("SSH-2.0-OpenSSH_10.0", false),
            ("SSH-2.0-OpenSSH_for_Windows_9.5", false),
            ("SSH-2.0-dropbear_2025.88", false),
            ("", false),
        ] {
            assert_eq!(
                names_rsa_certificates_as_before(server_id),
                before,
                "{server_id}"
            );
        }
    }

    #[tokio::test]
    async fn a_changed_certified_subject_reaches_the_rotation_callback() {
        use crate::known_hosts::Unknown;
        use russh::keys::{
            Algorithm, PrivateKey,
            ssh_key::certificate::{Builder, CertType},
        };
        let mut rng = rand::rng();
        let (old, new, ca) = (
            PrivateKey::random(&mut rng, Algorithm::Ed25519).unwrap(),
            PrivateKey::random(&mut rng, Algorithm::Ed25519).unwrap(),
            PrivateKey::random(&mut rng, Algorithm::Ed25519).unwrap(),
        );
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs();
        let mut builder = Builder::new(
            [5; 16],
            old.public_key().key_data().clone(),
            now - 60,
            now + 3600,
        )
        .unwrap();
        builder.cert_type(CertType::Host).unwrap();
        builder.valid_principal("host.example").unwrap();
        let certificate = PublicKeyOrCertificate::Certificate(builder.sign(&ca).unwrap());
        let pin = format!("host.example {}", new.public_key().to_openssh().unwrap());
        let text = format!(
            "{pin}\nhost.example {}\n@cert-authority host.example {}",
            old.public_key().to_openssh().unwrap(),
            ca.public_key().to_openssh().unwrap()
        );
        let query = Arc::new(Mutex::new(None));
        let captured = Arc::clone(&query);
        let mut handler = Handler {
            target: Target::new("host.example", 22),
            known_hosts: Arc::new(Mutex::new(
                KnownHosts::parse(&text, Unknown::Reject).with_local_pins(&pin),
            )),
            agent_forward: None,
            heard: Arc::new(Heard::new()),
            on_untrusted: Some(Arc::new(move |q| {
                *captured.lock().unwrap() = Some(q);
                Box::pin(async { false })
            })),
            on_banner: None,
            agent_channels: Arc::new(Semaphore::new(1)),
            forward_channels: Arc::new(Semaphore::new(1)),
            shared: Arc::new(Mutex::new(Shared {
                info: Info::default(),
                server_key: None,
                remote_forwards: Forwards::default(),
                started: Instant::now(),
                asking: false,
                asked: Duration::ZERO,
                dismissed: false,
                banner: String::new(),
                agent_asked: false,
            })),
        };
        assert!(
            !client::Handler::check_server_key(&mut handler, &certificate)
                .await
                .unwrap()
        );
        let q = query
            .lock()
            .unwrap()
            .take()
            .expect("changed certificate must explain the rotation");
        assert_eq!(q.verdict, Verdict::Changed);
        assert_eq!(q.key, *old.public_key());
    }

    /// CX-125: a hook that says yes to everything does not turn a key that was
    /// revoked, or that took the place of another, into a trusted one.
    #[tokio::test]
    async fn a_yes_counts_only_where_it_may() {
        use crate::known_hosts::Unknown;
        let key = |seed| {
            PrivateKey::from(russh::keys::ssh_key::private::Ed25519Keypair::from_seed(
                &[seed; 32],
            ))
        };
        let (known, offered) = (key(1), key(2));
        let line = |key: &PrivateKey| key.public_key().to_openssh().unwrap();
        let ecdsa = PrivateKey::random(
            &mut rand::rng(),
            Algorithm::Ecdsa {
                curve: EcdsaCurve::NistP256,
            },
        )
        .unwrap();
        for (text, doubt, expected) in [
            (String::new(), false, Verdict::Learned),
            (format!("h {}", line(&ecdsa)), false, Verdict::Learned),
            (format!("h {}", line(&offered)), true, Verdict::Learned),
            (format!("h {}", line(&known)), false, Verdict::Changed),
            (
                format!("@revoked * {}", line(&offered)),
                false,
                Verdict::Revoked,
            ),
        ] {
            let asked = Arc::new(AtomicBool::new(false));
            let hears = Arc::clone(&asked);
            let known_hosts = KnownHosts::parse(&text, Unknown::Reject).in_doubt(doubt);
            let mut handler = Handler {
                target: Target::new("h", 22),
                known_hosts: Arc::new(Mutex::new(known_hosts)),
                agent_forward: None,
                on_untrusted: Some(Arc::new(move |_| {
                    hears.store(true, Ordering::Relaxed);
                    Box::pin(async { true })
                })),
                on_banner: None,
                shared: Arc::new(Mutex::new(Shared {
                    info: Info::default(),
                    server_key: None,
                    remote_forwards: Forwards::default(),
                    started: Instant::now(),
                    asking: false,
                    asked: Duration::ZERO,
                    dismissed: false,
                    banner: String::new(),
                    agent_asked: false,
                })),
                heard: Arc::new(Heard::new()),
                agent_channels: Arc::new(Semaphore::new(1)),
                forward_channels: Arc::new(Semaphore::new(1)),
            };
            let presented = PublicKeyOrCertificate::PublicKey {
                key: offered.public_key().clone(),
                hash_alg: None,
            };
            let taken = client::Handler::check_server_key(&mut handler, &presented)
                .await
                .unwrap();
            assert_eq!(taken, expected == Verdict::Learned, "{text}");
            // The app hears of those too: it is how it says what happened.
            assert!(asked.load(Ordering::Relaxed), "{text}");
            let verdict = handler.shared.lock().unwrap().info.verdict.clone();
            assert_eq!(verdict, Some(expected), "{text}");
        }
    }

    #[test]
    fn a_banner_is_text_and_no_more_than_so_much() {
        assert_eq!(
            banner_text("\n\nHello\tthere \r\n  bye\r\n\n"),
            "Hello there \n  bye"
        );
        // As it goes on, what was there stays.
        let first = banner_text("one\n");
        assert_eq!(banner_text(&format!("{first}\ntwo\n")), "one\ntwo");
        assert_eq!(
            banner_text("\u{202e}\u{2066}a\u{200b}\x1b[1mb\u{7}"),
            "a[1mb"
        );
        assert_eq!(banner_text(&"ñ".repeat(9000)).chars().count(), BANNER_CHARS);
        assert_eq!(
            banner_text(&"x\n".repeat(900)).lines().count(),
            BANNER_LINES
        );
        assert_eq!(banner_text(" \r\n\t"), "");
    }

    /// CX-128: a login shell that takes its time answers for the next
    /// connection; one that does not say it is not asked again.
    #[cfg(unix)]
    #[tokio::test]
    async fn a_slow_login_shell_is_heard_later() {
        let dir = tempfile::tempdir().unwrap();
        // Written by another program: had this one the file open, so would
        // any that a test beside this starts meanwhile, and Linux does not
        // run what someone is writing.
        let shell = |name: &str, does: &str| {
            let path = dir.path().join(name);
            let written = std::process::Command::new("/bin/sh")
                .args(["-c", r#"printf '%s\n' "$2" > "$1" && chmod 755 "$1""#, "sh"])
                .arg(&path)
                .arg(format!("#!/bin/sh\n{does}"))
                .status()
                .unwrap();
            assert!(written.success());
            path.into_os_string()
        };
        let (soon, long) = (Duration::from_millis(1), Duration::from_secs(60));

        // It waits for `go`, and then runs what it was told, as a shell does.
        let go = dir.path().join("go");
        let slow = shell(
            "slow",
            &format!(
                "while [ ! -e '{}' ]; do sleep 0.05; done\nPATH=/of/the/profile; eval \"$3\"",
                go.display()
            ),
        );
        let path: &'static LoginPath = Box::leak(Box::new(LoginPath::new()));
        assert_eq!(path.get(&slow, soon, long).await, None);
        std::fs::write(&go, "").unwrap();
        let said = path.get(&slow, long, long).await;
        assert_eq!(said, Some(std::ffi::OsStr::new("/of/the/profile")));

        // Asked again after running out of time.
        let path: &'static LoginPath = Box::leak(Box::new(LoginPath::new()));
        std::fs::remove_file(&go).unwrap();
        assert_eq!(path.get(&slow, long, soon).await, None);
        std::fs::write(&go, "").unwrap();
        let said = path.get(&slow, long, long).await;
        assert_eq!(said, Some(std::ffi::OsStr::new("/of/the/profile")));

        // Or after not even starting.
        let path: &'static LoginPath = Box::leak(Box::new(LoginPath::new()));
        let late = dir.path().join("late");
        assert_eq!(path.get(late.as_os_str(), long, long).await, None);
        let late = shell("late", "PATH=/of/the/profile; eval \"$3\"");
        let said = path.get(&late, long, long).await;
        assert_eq!(said, Some(std::ffi::OsStr::new("/of/the/profile")));

        let asked = dir.path().join("asked");
        let mute = shell("mute", &format!("echo x >> '{}'", asked.display()));
        let path: &'static LoginPath = Box::leak(Box::new(LoginPath::new()));
        for _ in 0..2 {
            assert_eq!(path.get(&mute, long, long).await, None);
        }
        assert_eq!(std::fs::read_to_string(&asked).unwrap(), "x\n");

        // What its profile leaves running has the output for as long as it
        // goes on: here, until this directory goes.
        let busy = shell(
            "busy",
            &format!(
                "(while [ -e '{}' ]; do sleep 0.05; done) &\nPATH=/of/the/profile; eval \"$3\"",
                asked.display()
            ),
        );
        let path: &'static LoginPath = Box::leak(Box::new(LoginPath::new()));
        let said = path.get(&busy, long, long).await;
        assert_eq!(said, Some(std::ffi::OsStr::new("/of/the/profile")));
    }

    /// The limit is the server's time: what goes asking the user about the
    /// host key is added to it.
    #[tokio::test(start_paused = true)]
    async fn time_asking_the_user_does_not_count() {
        let shared = Mutex::new(Shared {
            info: Info::default(),
            server_key: None,
            remote_forwards: Forwards::default(),
            started: Instant::now(),
            asking: false,
            asked: Duration::from_secs(2),
            dismissed: false,
            banner: String::new(),
            agent_asked: false,
        });
        let limit = Some(Duration::from_secs(2));
        let answer_at = |secs| async move {
            tokio::time::sleep(Duration::from_secs(secs)).await;
            anyhow::Ok(())
        };
        // At 3 s, but 2 of them were the user's.
        assert!(within_limit(answer_at(3), limit, &shared).await.is_ok());
        // Without asking, 2 s is all it has.
        let err = within_limit(answer_at(3), limit, &shared)
            .await
            .unwrap_err();
        assert_eq!(
            err.downcast_ref::<NoAnswer>(),
            Some(&NoAnswer(Duration::from_secs(2)))
        );
        assert_eq!(err.to_string(), "no answer for 2 s");
    }

    /// A ProxyCommand that fails says why in the error, not just that the
    /// connection went.
    #[cfg(unix)]
    #[tokio::test]
    async fn a_failing_proxy_command_is_heard() {
        let opts = Options {
            user: "demo".into(),
            known_hosts: Arc::new(Mutex::new(KnownHosts::parse(
                "",
                crate::known_hosts::Unknown::Reject,
            ))),
            host_certificates: false,
            legacy_host_keys: false,
            connect_timeout: Some(Duration::from_secs(10)),
            keepalive: None,
            agent_forward: None,
            on_untrusted: None,
            on_banner: None,
        };
        let command = "echo 'starting' >&2; echo 'cloudflared: command not found' >&2; exit 127";
        let err = open(
            &Target::new("db.internal", 22),
            Hop::ProxyCommand(command.into()),
            &opts,
        )
        .await
        .err()
        .expect("no server behind it");
        let message = format!("{err:#}");
        assert!(
            message.starts_with("ProxyCommand: starting · cloudflared: command not found"),
            "{message}"
        );
        assert_eq!(
            err.downcast_ref::<ProxyCommandSaid>().map(|s| s.0.len()),
            Some(2)
        );
    }

    /// CX-129: with quotes, as a path in «Program Files» needs, and without.
    #[cfg(windows)]
    #[tokio::test]
    async fn a_proxy_command_keeps_its_quotes() {
        let dir = tempfile::tempdir().unwrap();
        let folder = dir.path().join("Program Files");
        std::fs::create_dir(&folder).unwrap();
        for at in [folder.as_path(), dir.path()] {
            std::fs::write(at.join("say.cmd"), "@echo %~1>&2\r\n@exit /b 1\r\n").unwrap();
        }
        let opts = Options {
            user: "demo".into(),
            known_hosts: Arc::new(Mutex::new(KnownHosts::parse(
                "",
                crate::known_hosts::Unknown::Reject,
            ))),
            host_certificates: false,
            legacy_host_keys: false,
            connect_timeout: Some(Duration::from_secs(30)),
            keepalive: None,
            agent_forward: None,
            on_untrusted: None,
            on_banner: None,
        };
        for (command, said) in [
            (
                format!("\"{}\" \"two words\"", folder.join("say.cmd").display()),
                "two words",
            ),
            (
                format!("{} one", dir.path().join("say.cmd").display()),
                "one",
            ),
        ] {
            let err = open(
                &Target::new("db.internal", 22),
                Hop::ProxyCommand(command.clone()),
                &opts,
            )
            .await
            .err()
            .expect("no server behind it");
            assert_eq!(
                err.downcast_ref::<ProxyCommandSaid>(),
                Some(&ProxyCommandSaid(vec![said.to_owned()])),
                "{command}: {err:#}"
            );
        }
    }

    // On Unix only: Windows asks no login shell, and its PATH uses `;`.
    #[cfg(unix)]
    #[test]
    fn the_login_shell_s_folders_go_first() {
        let path = merge_paths(
            "/opt/homebrew/bin:/usr/bin".as_ref(),
            "/usr/bin:/bin:/usr/sbin".as_ref(),
        )
        .unwrap();
        assert_eq!(path, "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin");
    }

    #[test]
    fn known_key_types_go_first_and_sha1_only_when_allowed() {
        let p256 = Algorithm::Ecdsa {
            curve: EcdsaCurve::NistP256,
        };
        let sha1 = Algorithm::Rsa { hash: None };
        let fresh = host_key_order(&[], false);
        assert_eq!(fresh[0], Algorithm::Ed25519);
        assert!(!fresh.contains(&sha1));
        assert!(host_key_order(&[], true).contains(&sha1));

        let ecdsa = host_key_order(std::slice::from_ref(&p256), false);
        assert_eq!(ecdsa[0], p256);
        assert_eq!(ecdsa.len(), fresh.len());

        // A known RSA key: its SHA-2 signatures first, SHA-1 still not.
        let rsa = host_key_order(std::slice::from_ref(&sha1), false);
        assert!(matches!(rsa[0], Algorithm::Rsa { hash: Some(_) }));
        assert!(matches!(rsa[1], Algorithm::Rsa { hash: Some(_) }));
        assert!(!rsa.contains(&sha1));
    }

    /// CX-126: a server that does not say what it takes gets SHA-2, and one
    /// that only takes SHA-1, no key.
    #[test]
    fn rsa_keys_sign_with_sha1_only_when_allowed() {
        let rsa = |hash| Algorithm::Rsa { hash };
        let (sha1, sha256, sha512) = (
            rsa(None),
            rsa(Some(HashAlg::Sha256)),
            rsa(Some(HashAlg::Sha512)),
        );
        let all = [Algorithm::Ed25519, sha1.clone(), sha256.clone(), sha512];
        let old = [Algorithm::Ed25519, sha1];
        let sha256_only = [sha256];
        let with256 = Rsa::Signs(Some(HashAlg::Sha256));
        let with512 = Rsa::Signs(Some(HashAlg::Sha512));
        let other = "SSH-2.0-dropbear_2019.78";
        for (server_id, announced, without, with) in [
            (other, None, Rsa::Tries, Rsa::Signs(None)),
            (other, Some(&all[..]), with512, with512),
            (other, Some(&sha256_only[..]), with256, with256),
            (other, Some(&old[..]), Rsa::OnlySha1, Rsa::Signs(None)),
            (other, Some(&old[..1]), Rsa::NotTaken, Rsa::NotTaken),
            // It takes more than it says.
            ("SSH-2.0-OpenSSH_7.4", Some(&old[..]), with512, with512),
            (
                "SSH-2.0-OpenSSH_7.4p1 Debian-10",
                Some(&old[..]),
                with512,
                with512,
            ),
            // They would not turn the try down: they hang up, or say nothing.
            (
                "SSH-2.0-paramiko_2.8.1",
                None,
                Rsa::OnlySha1,
                Rsa::Signs(None),
            ),
            ("SSH-2.0-paramiko_2.9.0", None, Rsa::Tries, Rsa::Signs(None)),
            (
                "SSH-2.0-paramiko_2.10.0",
                None,
                Rsa::Tries,
                Rsa::Signs(None),
            ),
            (
                "SSH-2.0-libssh-0.6.3",
                None,
                Rsa::OnlySha1,
                Rsa::Signs(None),
            ),
            (
                "SSH-2.0-libssh_0.8.2",
                None,
                Rsa::OnlySha1,
                Rsa::Signs(None),
            ),
            ("SSH-2.0-libssh_0.8.3", None, Rsa::Tries, Rsa::Signs(None)),
        ] {
            let signature = |sha1| rsa_signature(announced, server_id, sha1);
            assert_eq!(signature(false), without, "{server_id}: {announced:?}");
            assert_eq!(signature(true), with, "{server_id}: {announced:?}");
        }
    }
}
