//! What a session tells the UI, and the questions it waits on.
//!
//! A connection that needs something from the user (trusting a host key, a
//! passphrase, a password, a 2FA code) sends a [`Prompt`] with an id and
//! waits; the UI answers through [`crate::App::answer`]. Secrets in answers
//! are wiped from memory when dropped.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use tokio::sync::oneshot;
pub use vaelik_ssh::known_hosts::CertProblem;
use vaelik_vault::Doubt;
pub use vaelik_vault::proto::Protocol;
use zeroize::Zeroizing;

/// Where a session's events go (a stream to Dart, a channel in tests).
pub trait EventSink: Send + Sync {
    fn send(&self, event: Event);
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    /// The hops this connection goes through, jump hosts first and the
    /// target last; sent before the first [`Event::Stage`].
    Route {
        hops: Vec<String>,
    },
    /// Connection progress, hop by hop (`hop` counts from 0).
    Stage {
        hop: usize,
        hops: usize,
        label: String,
        stage: Stage,
    },
    /// What the server of hop `label` says before it lets anyone in (a legal
    /// notice, why it will not): all of it so far, as text. The server's
    /// words, whoever it is: to show as such. It goes with the next
    /// [`Stage::Connecting`].
    Banner {
        label: String,
        text: String,
    },
    Prompt {
        id: u64,
        prompt: Prompt,
    },
    /// Question `id` waits for no answer any more: another session of the
    /// same host, waiting for the same login, gave it.
    PromptGone {
        id: u64,
    },
    /// How many sessions of the host wait for the login that goes on: what is
    /// answered in one does for them all. Sent when it changes; 1 once there
    /// is nothing to share.
    Together {
        waiting: usize,
    },
    Connected(Connected),
    /// An established connection was lost; it is tried again after
    /// `delay_ms`, or before if the network changes. The screen stays;
    /// [`crate::terminal::Terminal::retry_now`] does not wait, and closing the
    /// terminal gives up.
    Reconnecting {
        attempt: u32,
        delay_ms: u64,
        reason: Failure,
    },
    /// An established connection was lost, for `reason`, and the vault is
    /// locked: what it takes to connect is in there. It goes on by itself
    /// once it is unlocked, without spending an attempt.
    AwaitingUnlock {
        reason: Failure,
    },
    /// How a live connection is doing (see [`crate::alive`]).
    Health(Health),
    /// The round trip from here to each jump host, in route order, when
    /// the connection goes through any; None for one that did not answer
    /// in time. Sent with each check, beside [`Event::Health`].
    Hops {
        rtt_ms: Vec<Option<u32>>,
    },
    /// Saved hosts changed under the UI (connecting told their system):
    /// it should read them again. `unknown`: the ones just found not to
    /// tell their system, which do not read `/etc/os-release`.
    HostsChanged {
        unknown: Vec<vaelik_vault::proto::ItemId>,
    },
    /// The shell of a host with a persistent session: its tmux session,
    /// found again or new, or an ordinary shell (no tmux on the server, or
    /// no way to know).
    Persistent {
        session: String,
        state: Persistence,
    },
    /// `mosh-client` has heard from its server: what is typed gets to the
    /// shell. After its [`Event::Connected`], which only says that it runs.
    MoshUp,
    /// Mosh was asked for and could not be: the session goes on over SSH
    /// (in tmux, to come back to it), for this reason.
    MoshFallback {
        reason: MoshFallback,
    },
    /// The session's log is not as it was, for a reason of its own: it
    /// stopped, it left something out, or it was deleted
    /// ([`crate::terminal::Terminal::log_state`]).
    LogChanged,
    /// A local program is running: input goes to it from now on.
    Started {
        program: String,
    },
    /// The program ended, the connection dropped or it never came up.
    Closed {
        exit_code: Option<u32>,
        /// The signal that ended the program on the server, by its name in
        /// SSH (`KILL`, `SEGV`…): it did not end by itself.
        signal: Option<String>,
        failure: Option<Failure>,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Health {
    /// The server answered; after `rtt_ms` when it was a question's answer.
    Answered { rtt_ms: Option<u32> },
    /// No answer for `silent_ms` so far: it may come back, or be lost.
    Stalled { silent_ms: u64 },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Persistence {
    /// A new tmux session.
    New,
    /// The session from before the cut, as it was.
    Resumed,
    /// No tmux on the server: an ordinary shell, that a cut ends.
    NoTmux,
    /// The server did not say whether it has tmux (it is busy, or runs no
    /// commands): an ordinary shell too.
    Unknown,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stage {
    Connecting,
    Authenticating,
    /// Waiting for the security key of `label`'s key file to be touched.
    TouchKey,
    /// Waiting for the OS to authorize a Secure Enclave SSH signature.
    TouchId,
    OpeningShell,
    OpeningSftp,
}

/// What the status bar shows about a live connection.
#[derive(Clone, Debug, PartialEq)]
pub struct Connected {
    /// The account actually selected by the connection plan, including
    /// inherited/OpenSSH settings. Unknown for interactive Telnet/serial.
    pub user: Option<String>,
    /// SSH, Telnet (nothing encrypted: the SSH fields are empty) or a
    /// serial port (`host` is the port, `port` 0).
    pub protocol: Protocol,
    /// The shell goes over Mosh: SSH only started it (its fields are those
    /// of that SSH connection).
    pub mosh: bool,
    /// The server can use this computer's agent while the shell is open.
    /// Never over Mosh, which does not carry it.
    pub agent_forward: bool,
    /// The target, as the vault has it.
    pub host: String,
    pub port: u16,
    pub kex: String,
    pub post_quantum: bool,
    pub cipher: String,
    pub host_key_algorithm: String,
    /// `SHA256:…` of the target's host key.
    pub fingerprint: String,
    pub trust: Trust,
    pub hops: usize,
    pub connect_ms: f64,
    /// The host's sessions go over this one connection: its login asks the
    /// person something, and is not made once for each.
    pub shared: bool,
}

/// How the target's host key was trusted.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Trust {
    Known,
    /// Signed by a trusted CA.
    Certified {
        ca: String,
    },
    /// Trusted just now (TOFU) and saved.
    New,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Prompt {
    /// A host seen for the first time, or one known only by keys of other
    /// types. Accepting saves the key.
    HostKey {
        label: String,
        host: String,
        port: u16,
        algorithm: String,
        /// `SHA256:…`, as OpenSSH shows it.
        fingerprint: String,
        /// The types of the keys already known for the host: empty for a
        /// new host. Otherwise the server did not offer the key that is
        /// known, which may be someone else answering.
        known_types: Vec<String>,
        /// Records of the vault cannot be read, and one could be this
        /// host's: its key known, changed or revoked. A key trusted
        /// elsewhere (`~/.ssh/known_hosts`, a CA) is asked about then, too.
        in_doubt: Option<Doubt>,
    },
    Passphrase {
        key: String,
        retry: bool,
    },
    /// The PIN of the security key that holds `key` (a key made with
    /// `verify-required`). Not kept.
    SecurityKeyPin {
        key: String,
        retry: bool,
    },
    Password {
        user: String,
        host: String,
        retry: bool,
        /// Why an RSA key did not do before, likely: see
        /// [`Failure::AuthFailed`].
        old_rsa: bool,
    },
    /// The proxy in front of the first hop wants to log in. With `user`
    /// empty, the answer is the user and then the password; otherwise just
    /// the password. Neither is kept.
    ProxyLogin {
        /// `host:port`.
        proxy: String,
        user: String,
        retry: bool,
    },
    /// Keyboard-interactive (2FA and the like): one answer per question.
    KeyboardInteractive {
        user: String,
        host: String,
        name: String,
        instructions: String,
        questions: Vec<Question>,
        retry: bool,
        /// As in [`Prompt::Password`].
        old_rsa: bool,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Question {
    pub text: String,
    /// The answer may be shown while typed (it is not a secret).
    pub echo: bool,
}

pub enum Answer {
    /// Yes to a host key.
    Accept,
    /// One text per question: passphrase, password, or 2FA answers.
    Text(Vec<Zeroizing<String>>),
    /// Explicit consent, honored only for validated reusable credentials.
    Remember(Vec<Zeroizing<String>>),
    Cancel,
}

impl Answer {
    pub(crate) fn texts(self) -> Option<(Vec<Zeroizing<String>>, bool)> {
        match self {
            Self::Text(t) => Some((t, false)),
            Self::Remember(t) => Some((t, true)),
            _ => None,
        }
    }
}

/// A host key that differs from the one trusted.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChangedKey {
    pub label: String,
    pub host: String,
    pub port: u16,
    pub algorithm: String,
    pub fingerprint: String,
    /// The offered key, OpenSSH format.
    pub key: String,
    /// The keys trusted so far for this host and key type.
    pub previous: Vec<PreviousKey>,
}

/// A key that was trusted for a host before it changed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PreviousKey {
    pub fingerprint: String,
    pub source: KeySource,
    /// Canonical OpenSSH text to revoke this exact key when rotating.
    pub key: String,
}

/// Where a trusted key is written down.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeySource {
    /// Vaelik's vault: trusting the new key replaces it.
    Vaelik,
    /// `~/.ssh/known_hosts`: Vaelik never writes there, so OpenSSH keeps
    /// warning until the user updates it.
    OpenSsh,
}

/// Why a connection did not come up or went away.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Failure {
    /// The host key differs from the one trusted: possibly an attack. The
    /// new key is only trusted by an explicit action
    /// ([`crate::App::trust_host_key`]).
    HostKeyChanged(Box<ChangedKey>),
    /// Unknown key refused: by the user, or by a strict policy.
    HostKeyRejected {
        label: String,
    },
    /// The key is marked `@revoked` in a `known_hosts`.
    HostKeyRevoked {
        label: String,
        fingerprint: String,
    },
    BadCertificate {
        label: String,
        problem: CertProblem,
    },
    AuthFailed {
        label: String,
        user: String,
        /// What the server would still accept.
        methods: Vec<String>,
        /// A certificate that went with one of the keys had run out, and
        /// was not offered: likely why (its path).
        expired_certificate: Option<String>,
        /// A security key's file was among the keys and its key did not
        /// sign: why (not plugged in, not touched…).
        security_key: Option<SecurityKeyProblem>,
        /// One of the keys could not be read, and was not offered.
        unread_key: Option<Box<UnreadKey>>,
        /// An RSA key did not do, and the server may be one that only takes
        /// it signed with SHA-1, which the host does not allow.
        old_rsa: bool,
    },
    Cancelled,
    /// The server has no SFTP (a Dropbear without `sftp-server`, a router).
    NoSftp {
        label: String,
    },
    /// The saved host was deleted while its connection was down.
    HostDeleted {
        label: String,
    },
    /// What the connection needs is a record of the vault that is damaged
    /// (its host, a jump, its identity).
    Damaged {
        label: String,
    },
    /// A serial port that did not open, or went (the cable was pulled).
    Serial {
        port: String,
        problem: SerialProblem,
    },
    /// Could not reach the host, or the connection broke.
    Network {
        label: String,
        /// In English, for logs and «Detalles».
        message: String,
        /// What it was, for the UI to say it in its words.
        cause: NetCause,
    },
    Other(String),
}

/// A key file that Vaelik could not read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UnreadKey {
    pub path: String,
    /// It is a key, protected or made with this, which is not supported.
    pub unsupported: Option<String>,
    /// In English, for logs and «Detalles».
    pub message: String,
}

/// Why a security key did not sign or make a key.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SecurityKeyProblem {
    /// None is plugged in.
    NoKey,
    /// More than one: which is not clear.
    TooManyKeys,
    /// Its PIN is needed (and was not given).
    PinRequired,
    /// It has none, and the key to make asks for it.
    PinNotSet,
    WrongPin,
    /// Too many wrong PINs.
    Locked,
    NotTouched,
    /// The key plugged in is not the one this file is for.
    NotThisKey,
    /// The system does not let Vaelik talk to it (Windows, without
    /// administrator rights: use the agent of Windows' OpenSSH).
    NoAccess,
    /// It cannot make a key that always asks for its PIN.
    CannotVerify,
    Other,
}

impl SecurityKeyProblem {
    pub fn of(e: &vaelik_fido::FidoError) -> Self {
        use vaelik_fido::FidoError as F;
        match e {
            F::NoKey => Self::NoKey,
            F::TooManyKeys => Self::TooManyKeys,
            F::PinRequired => Self::PinRequired,
            F::PinNotSet => Self::PinNotSet,
            F::WrongPin => Self::WrongPin,
            F::Locked => Self::Locked,
            F::NotTouched => Self::NotTouched,
            F::NotThisKey => Self::NotThisKey,
            F::NoAccess => Self::NoAccess,
            F::CannotVerify => Self::CannotVerify,
            F::Other(_) => Self::Other,
        }
    }
}

/// Why a session asked to go over Mosh goes over SSH instead.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum MoshFallback {
    /// `mosh-client` is not installed on this computer.
    NoClient,
    /// The server has no `mosh-server` (where it was looked for).
    NoServer,
    /// The server's UDP did not get through (a firewall, a NAT, a jump).
    NoUdp,
    /// `mosh-server` did not start: what it said.
    Other(String),
}

/// What went wrong with a serial port.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SerialProblem {
    /// There is no such port (now): unplugged, or another name.
    Missing,
    /// Another program (or tab) has it open.
    Busy,
    /// This user may not open it (on Linux, not in `dialout`).
    Denied,
    /// The port does not take these settings.
    Settings(String),
    /// It went while open: the cable or the adapter was pulled.
    Gone,
    Other(String),
}

impl SerialProblem {
    pub fn of(e: &vaelik_serial::OpenError) -> Self {
        use vaelik_serial::OpenError as E;
        match e {
            E::Missing(_) => Self::Missing,
            E::Busy(_) => Self::Busy,
            E::Denied(_) => Self::Denied,
            E::Settings(_, why) => Self::Settings(why.clone()),
            E::Other(_, why) => Self::Other(why.clone()),
        }
    }
}

/// What kind of network trouble a [`Failure::Network`] is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NetCause {
    /// Nothing listens there: the connection was refused.
    Refused,
    /// Its name does not resolve.
    NotFound,
    /// No route to it: off, on another network, or (macOS) without the
    /// Local Network permission.
    Unreachable,
    /// It did not answer in time: for so many seconds, or (0) the system
    /// gave up on its own.
    Silent(u32),
    /// The connection went away.
    Lost,
    /// The ProxyCommand failed, and wrote these lines before it went.
    ProxyCommand(Vec<String>),
    /// OpenSSH's known hosts could not be read. Not the network, but like it
    /// in that it passes: with too many files open, or one that another
    /// program holds.
    KnownHosts,
    Other,
}

impl NetCause {
    /// What `e` says went wrong: by its type where it tells; a name that does
    /// not resolve only says so in words.
    pub fn of(e: &vaelik_ssh::Error) -> Self {
        use vaelik_ssh::Error as E;
        // All of them: one that is new has to be given its words.
        let told = match e {
            // What it wrote says more than the error it went with.
            E::ProxyCommand { said, .. } => Some(Self::ProxyCommand(said.clone())),
            E::NoAnswer(silent) => Some(Self::Silent(silent.as_secs() as u32)),
            E::Io(io) | E::IoWhile { source: io, .. } => Self::of_io(io),
            E::Ssh(ssh) | E::Jump(ssh) => Self::of_ssh(ssh),
            // An HTTP proxy says in words why it did not get there.
            E::Other(_) => None,
            E::UntrustedHost(_)
            | E::ProxyAuthRequired
            | E::AgentRefused(_)
            | E::NoSftp
            | E::NoMoreSessions
            | E::Signing(_) => Some(Self::Other),
        };
        told.unwrap_or_else(|| Self::in_words(&e.full()))
    }

    fn in_words(text: &str) -> Self {
        let text = text.to_lowercase();
        let says = |words: &[&str]| words.iter().any(|w| text.contains(w));
        if says(&[
            "failed to lookup address",
            "nodename nor servname",
            "name or service not known",
            "no such host",
        ]) {
            Self::NotFound
        } else if says(&["no route to host", "host is unreachable"]) {
            Self::Unreachable
        } else {
            Self::Other
        }
    }

    fn of_ssh(e: &vaelik_ssh::russh::Error) -> Option<Self> {
        use vaelik_ssh::russh::{ChannelOpenFailure, Error as Ssh};
        match e {
            Ssh::IO(io) => Self::of_io(io),
            Ssh::Disconnect | Ssh::HUP | Ssh::SendError | Ssh::RecvError => Some(Self::Lost),
            Ssh::ConnectionTimeout
            | Ssh::KeepaliveTimeout
            | Ssh::InactivityTimeout
            | Ssh::Elapsed(_) => Some(Self::Silent(0)),
            // A jump host that could not get to the next one.
            Ssh::ChannelOpenFailure(ChannelOpenFailure::ConnectFailed) => Some(Self::Unreachable),
            _ => None,
        }
    }

    fn of_io(io: &std::io::Error) -> Option<Self> {
        use std::io::ErrorKind as K;
        Some(match io.kind() {
            K::ConnectionRefused => Self::Refused,
            K::TimedOut => Self::Silent(0),
            K::HostUnreachable | K::NetworkUnreachable | K::NetworkDown | K::AddrNotAvailable => {
                Self::Unreachable
            }
            K::ConnectionReset
            | K::ConnectionAborted
            | K::BrokenPipe
            | K::UnexpectedEof
            | K::NotConnected => Self::Lost,
            _ => return io.raw_os_error().and_then(Self::of_os),
        })
    }

    /// What the system says with a number and Rust has no kind for: on
    /// Windows its words are in the user's language.
    fn of_os(code: i32) -> Option<Self> {
        /// EHOSTDOWN: a neighbor of this network that is off.
        const HOST_DOWN: i32 = if cfg!(windows) {
            10064
        } else if cfg!(target_vendor = "apple") {
            64
        } else {
            112
        };
        match code {
            HOST_DOWN => Some(Self::Unreachable),
            // WSAHOST_NOT_FOUND, WSATRY_AGAIN and WSANO_DATA.
            11001 | 11002 | 11004 if cfg!(windows) => Some(Self::NotFound),
            _ => None,
        }
    }
}

impl Failure {
    /// The network failed `label`, as `e` says.
    pub fn network(label: String, e: &vaelik_ssh::Error) -> Self {
        Self::Network {
            label,
            message: e.full(),
            cause: NetCause::of(e),
        }
    }

    /// The connection to `label` went away.
    pub fn lost(label: String) -> Self {
        Self::Network {
            label,
            message: "connection lost".into(),
            cause: NetCause::Lost,
        }
    }

    /// `label` stopped answering for `silent`.
    pub fn silent(label: String, silent: std::time::Duration) -> Self {
        Self::Network {
            label,
            message: crate::no_answer(silent),
            cause: NetCause::Silent(silent.as_secs() as u32),
        }
    }
}

impl std::fmt::Display for Failure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::HostKeyChanged(c) => {
                write!(f, "{}: host key changed (now {})", c.label, c.fingerprint)
            }
            Self::HostKeyRejected { label } => write!(f, "{label}: host key not trusted"),
            Self::HostKeyRevoked { label, fingerprint } => {
                write!(f, "{label}: host key {fingerprint} is revoked")
            }
            Self::BadCertificate { label, problem } => {
                write!(f, "{label}: bad host certificate ({problem})")
            }
            Self::AuthFailed {
                label,
                user,
                methods,
                unread_key,
                old_rsa,
                ..
            } => {
                write!(
                    f,
                    "{label}: authentication failed for {user} (server accepts {})",
                    methods.join(", ")
                )?;
                if let Some(key) = unread_key {
                    write!(f, "; {} was not read: {}", key.path, key.message)?;
                }
                if *old_rsa {
                    write!(f, "; it may only take RSA keys signed with SHA-1")?;
                }
                Ok(())
            }
            Self::Cancelled => write!(f, "cancelled"),
            Self::NoSftp { label } => write!(f, "{label}: the server has no SFTP"),
            Self::HostDeleted { label } => write!(f, "{label}: the host is not saved any more"),
            Self::Damaged { label } => {
                write!(f, "{label}: a record of the vault it needs is damaged")
            }
            Self::Serial { port, problem } => match problem {
                SerialProblem::Missing => write!(f, "{port}: no such serial port"),
                SerialProblem::Busy => write!(f, "{port} is in use by another program"),
                SerialProblem::Denied => write!(f, "not allowed to open {port}"),
                SerialProblem::Settings(why) => write!(f, "{port}: {why}"),
                SerialProblem::Gone => write!(f, "{port} went away"),
                SerialProblem::Other(why) => write!(f, "{port}: {why}"),
            },
            Self::Network { label, message, .. } => write!(f, "{label}: {message}"),
            Self::Other(message) => write!(f, "{message}"),
        }
    }
}

/// Questions waiting for an answer, across every session.
#[derive(Default)]
pub(crate) struct Prompts {
    next: AtomicU64,
    pending: Mutex<HashMap<u64, oneshot::Sender<Answer>>>,
}

/// A question on screen. It is forgotten when its asker goes away (its
/// session was closed).
pub(crate) struct Asked {
    prompts: Arc<Prompts>,
    id: u64,
    answer: oneshot::Receiver<Answer>,
}

impl Asked {
    pub fn id(&self) -> u64 {
        self.id
    }

    /// Waits for the answer: once.
    pub async fn answer(&mut self) -> Answer {
        (&mut self.answer).await.unwrap_or(Answer::Cancel)
    }
}

impl Drop for Asked {
    fn drop(&mut self) {
        self.prompts.lock().remove(&self.id);
    }
}

impl Prompts {
    fn lock(&self) -> std::sync::MutexGuard<'_, HashMap<u64, oneshot::Sender<Answer>>> {
        self.pending.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Registers the prompt while holding permission, before a lock can drain
    /// it. The permission guard is never held across the user's answer. `None`
    /// if the vault is locked.
    pub fn put(
        self: &Arc<Self>,
        sink: &Arc<dyn EventSink>,
        prompt: Prompt,
        gate: &crate::security::AccessGate,
    ) -> Option<Asked> {
        let _permission = gate.read().ok()?;
        let id = self.next.fetch_add(1, Ordering::Relaxed) + 1;
        let (tx, answer) = oneshot::channel();
        self.lock().insert(id, tx);
        let asked = Asked {
            prompts: Arc::clone(self),
            id,
            answer,
        };
        sink.send(Event::Prompt { id, prompt });
        Some(asked)
    }

    /// As [`Prompts::put`], waiting for the answer.
    pub async fn ask_permitted(
        self: &Arc<Self>,
        sink: &Arc<dyn EventSink>,
        prompt: Prompt,
        gate: &crate::security::AccessGate,
    ) -> Answer {
        match self.put(sink, prompt, gate) {
            Some(mut asked) => asked.answer().await,
            None => Answer::Cancel,
        }
    }

    pub fn cancel_all(&self) {
        self.lock().clear();
    }

    /// False if nothing waits on `id` any more.
    pub fn answer(&self, id: u64, answer: Answer) -> bool {
        match self.lock().remove(&id) {
            Some(tx) => tx.send(answer).is_ok(),
            None => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use std::io;
    use std::time::Duration;

    use vaelik_ssh::Error;
    use vaelik_ssh::client::AgentRefused;
    use vaelik_ssh::known_hosts::Verdict;
    use vaelik_ssh::russh::{ChannelOpenFailure, Error as Ssh};

    use super::{Failure, NetCause};

    fn connecting(source: io::Error) -> Error {
        Error::IoWhile {
            doing: "connecting to db.example:22".into(),
            source,
        }
    }

    fn io(kind: io::ErrorKind) -> Error {
        connecting(kind.into())
    }

    #[test]
    fn network_trouble_goes_by_type() {
        assert_eq!(
            NetCause::of(&io(io::ErrorKind::ConnectionRefused)),
            NetCause::Refused
        );
        assert_eq!(
            NetCause::of(&io(io::ErrorKind::TimedOut)),
            NetCause::Silent(0)
        );
        assert_eq!(
            NetCause::of(&io(io::ErrorKind::HostUnreachable)),
            NetCause::Unreachable
        );
        assert_eq!(
            NetCause::of(&io(io::ErrorKind::ConnectionReset)),
            NetCause::Lost
        );
        for down in [io::ErrorKind::NetworkDown, io::ErrorKind::AddrNotAvailable] {
            assert_eq!(NetCause::of(&io(down)), NetCause::Unreachable);
        }
        let os = |code| connecting(io::Error::from_raw_os_error(code));
        let host_down = if cfg!(windows) {
            10064
        } else if cfg!(target_vendor = "apple") {
            64
        } else {
            112
        };
        assert_eq!(NetCause::of(&os(host_down)), NetCause::Unreachable);
        if cfg!(windows) {
            assert_eq!(NetCause::of(&os(11001)), NetCause::NotFound);
        }
        // Behind a jump host, one that is off and one that is not allowed.
        let jump = |why| Error::Jump(Ssh::ChannelOpenFailure(why));
        assert_eq!(
            NetCause::of(&jump(ChannelOpenFailure::ConnectFailed)),
            NetCause::Unreachable
        );
        assert_eq!(
            NetCause::of(&jump(ChannelOpenFailure::AdministrativelyProhibited)),
            NetCause::Other
        );
        let silent = Error::NoAnswer(Duration::from_secs(7));
        assert_eq!(NetCause::of(&silent), NetCause::Silent(7));
        let gone = Error::Ssh(Ssh::Disconnect);
        assert_eq!(NetCause::of(&gone), NetCause::Lost);
        // Within russh's own.
        let refused = Error::Ssh(Ssh::IO(io::ErrorKind::ConnectionRefused.into()));
        assert_eq!(NetCause::of(&refused), NetCause::Refused);
    }

    /// Each cause: what the UI says it was, and the text of «Detalles».
    #[test]
    fn what_is_said_of_each_cause() {
        let of_kind: fn(io::ErrorKind) -> io::Error = io::Error::from;
        let in_words = |words: &str| io::Error::other(words.to_owned());
        let while_doing = |source| Error::IoWhile {
            doing: "proxy px:3128".into(),
            source,
        };
        let lookup = "failed to lookup address information: Name or service not known";
        let closed = || Ssh::ChannelOpenFailure(ChannelOpenFailure::ConnectFailed);
        let banned = || Ssh::ChannelOpenFailure(ChannelOpenFailure::AdministrativelyProhibited);
        let silent = Duration::from_secs(120);
        for (error, cause, message) in [
            (
                Error::Io(of_kind(io::ErrorKind::ConnectionRefused)),
                NetCause::Refused,
                "connection refused",
            ),
            (Error::Io(in_words(lookup)), NetCause::NotFound, lookup),
            (
                while_doing(of_kind(io::ErrorKind::TimedOut)),
                NetCause::Silent(0),
                "proxy px:3128: timed out",
            ),
            (
                while_doing(in_words("No route to host")),
                NetCause::Unreachable,
                "proxy px:3128: No route to host",
            ),
            (
                Error::NoAnswer(Duration::from_secs(7)),
                NetCause::Silent(7),
                "no answer for 7 s",
            ),
            (
                Error::Jump(closed()),
                NetCause::Unreachable,
                "direct-tcpip through the jump host: Failed to open channel (ConnectFailed)",
            ),
            (
                Error::Jump(banned()),
                NetCause::Other,
                "direct-tcpip through the jump host: \
                 Failed to open channel (AdministrativelyProhibited)",
            ),
            (Error::Ssh(Ssh::Disconnect), NetCause::Lost, "Disconnected"),
            (
                Error::Ssh(Ssh::KeepaliveTimeout),
                NetCause::Silent(0),
                "Keepalive timeout",
            ),
            (
                Error::Ssh(Ssh::IO(of_kind(io::ErrorKind::ConnectionReset))),
                NetCause::Lost,
                "connection reset",
            ),
            (Error::Ssh(Ssh::Kex), NetCause::Other, "Key exchange failed"),
            (
                Error::Other("proxy px:3128: HTTP/1.1 502 Bad Gateway".into()),
                NetCause::Other,
                "proxy px:3128: HTTP/1.1 502 Bad Gateway",
            ),
            (
                Error::Other("proxy px:3128: HTTP/1.1 502 No such host".into()),
                NetCause::NotFound,
                "proxy px:3128: HTTP/1.1 502 No such host",
            ),
            (
                Error::ProxyAuthRequired,
                NetCause::Other,
                "the proxy asks for a user and password",
            ),
            (
                Error::UntrustedHost(Verdict::Changed),
                NetCause::Other,
                "host key not trusted: Changed",
            ),
            (
                Error::AgentRefused(AgentRefused::Silent(silent)),
                NetCause::Other,
                "the agent did not sign: no answer for 120 s",
            ),
            (
                Error::NoSftp,
                NetCause::Other,
                "the server has no SFTP subsystem",
            ),
            (
                Error::NoMoreSessions,
                NetCause::Other,
                "the server lets no more sessions in on this connection",
            ),
            (
                Error::Signing("another login has it touched".into()),
                NetCause::Other,
                "another login has it touched",
            ),
        ] {
            let said = Failure::Network {
                label: "db".into(),
                message: message.into(),
                cause,
            };
            assert_eq!(Failure::network("db".into(), &error), said);
        }
    }

    /// What a ProxyCommand wrote goes before the error that it failed with,
    /// whatever that one would say.
    #[test]
    fn a_proxy_command_is_told_by_what_it_wrote() {
        let failed = Error::ProxyCommand {
            said: vec!["command not found".into()],
            source: Box::new(Error::Ssh(Ssh::IO(io::ErrorKind::UnexpectedEof.into()))),
        };
        assert_eq!(
            Failure::network("db".into(), &failed),
            Failure::Network {
                label: "db".into(),
                message: "ProxyCommand: command not found: unexpected end of file".into(),
                cause: NetCause::ProxyCommand(vec!["command not found".into()]),
            }
        );
    }

    #[test]
    fn a_name_that_does_not_resolve_is_not_found() {
        // What the resolver says, on macOS and on Linux.
        for words in [
            "failed to lookup address information: nodename nor servname provided, or not known",
            "failed to lookup address information: Name or service not known",
        ] {
            let e = connecting(io::Error::other(words));
            assert_eq!(NetCause::of(&e), NetCause::NotFound);
        }
        assert_eq!(
            NetCause::of(&Error::Other("something else".into())),
            NetCause::Other
        );
    }
}
