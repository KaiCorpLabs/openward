//! Connection settings that groups and hosts set partially and inherit.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::{Extra, ItemId};

/// The fields an identity sets; the rest are a host's or a group's.
pub const IDENTITY_FIELDS: &[&str] = &[
    "user",
    "identity_files",
    "certificate_files",
    "identities_only",
    "agent",
];

/// Three ways: what an edit changed from what it read (`base`) goes over
/// what is there now (`theirs`); what both changed, each its own way, is a
/// conflict (`None`).
pub fn pick<T: PartialEq>(base: &T, mine: T, theirs: T) -> Option<T> {
    if mine == *base || mine == theirs {
        Some(theirs)
    } else if theirs == *base {
        Some(mine)
    } else {
        None
    }
}

/// A setting without what a newer version wrote inside it. Each type says
/// it, so that one with an `extra` cannot be forgotten.
trait Known: Sized {
    fn known(self) -> Self {
        self
    }
}

impl Known for String {}
impl Known for bool {}
impl Known for u16 {}
impl Known for u32 {}
impl Known for Vec<String> {}
impl Known for BTreeMap<String, String> {}
impl Known for Agent {}
impl Known for Backspace {}
impl Known for HostKeyPolicy {}
impl Known for Protocol {}
impl Known for UseIdentity {}

impl Known for Route {
    fn known(mut self) -> Self {
        if let Self::Jump(jumps) = &mut self {
            for jump in jumps {
                match jump {
                    Jump::Host(_) => {}
                    Jump::Address { extra, .. } => extra.clear(),
                }
            }
        }
        self
    }
}

impl Known for Proxy {
    fn known(mut self) -> Self {
        if let Self::Http(server) | Self::Socks5(server) = &mut self {
            server.extra.clear();
        }
        self
    }
}

impl Known for Environment {
    fn known(mut self) -> Self {
        if let Self::Mark(mark) = &mut self {
            mark.extra.clear();
        }
        self
    }
}

impl Known for SerialLine {
    fn known(mut self) -> Self {
        self.extra.clear();
        self
    }
}

/// Declares the settings once: the struct, its field names, the overlay
/// that inheritance is built on and the merge of an edit.
macro_rules! settings {
    ($( $(#[doc = $doc:literal])* $name:ident: $ty:ty, )*) => {
        /// Every field is optional: `None` means "inherit".
        #[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
        pub struct Settings {
            $(
                $(#[doc = $doc])*
                #[serde(default, skip_serializing_if = "Option::is_none")]
                pub $name: Option<$ty>,
            )*
            #[serde(flatten)]
            pub extra: Extra,
        }

        impl Settings {
            /// Field names, as encoded and as [`Settings::overlay`] reports them.
            pub const FIELDS: &[&str] = &[$(stringify!($name)),*];

            pub fn is_empty(&self) -> bool {
                $(self.$name.is_none() &&)* self.extra.is_empty()
            }

            /// Copies what `layer` sets over `self` and calls `set` with the
            /// name of each field it took. Unknown fields are not inherited.
            pub fn overlay(&mut self, layer: &Settings, mut set: impl FnMut(&'static str)) {
                $(
                    if let Some(value) = &layer.$name {
                        self.$name = Some(value.clone());
                        set(stringify!($name));
                    }
                )*
            }

            /// [`pick`] setting by setting, each as a whole: an agent goes
            /// with its socket, a route with its jumps. Compare what is
            /// [`Settings::known`] when an edit cannot carry the rest.
            pub fn merge(base: &Settings, mine: Settings, theirs: Settings) -> Option<Settings> {
                Some(Settings {
                    $($name: pick(&base.$name, mine.$name, theirs.$name)?,)*
                    extra: pick(&base.extra, mine.extra, theirs.extra)?,
                })
            }

            /// These settings without what a newer version wrote, here or
            /// inside one of them: what an editor can show and give back.
            pub fn known(&self) -> Settings {
                Settings {
                    $($name: self.$name.clone().map(Known::known),)*
                    extra: Extra::new(),
                }
            }

            /// Takes one setting from `from`, set there or not.
            #[cfg(test)]
            fn take(&mut self, name: &str, from: &Settings) {
                $(
                    if name == stringify!($name) {
                        self.$name = from.$name.clone();
                    }
                )*
            }
        }
    };
}

settings! {
    /// Login name.
    user: String,
    port: u16,
    /// Private keys by path, tried in order. OpenSSH tokens (`~`, `%d`,
    /// `%h`, `%r`, `%u`) are expanded when connecting.
    identity_files: Vec<String>,
    /// Certificates by path, paired with the identity files.
    certificate_files: Vec<String>,
    /// Offer only the identity files, not every key in the agent.
    identities_only: bool,
    agent: Agent,
    /// How to reach the host.
    route: Route,
    /// A proxy in front of the first hop (not with a `ProxyCommand`).
    proxy: Proxy,
    /// Seconds between keepalives; 0 turns them off.
    keepalive_secs: u32,
    /// Seconds the server has to set up the connection and to answer each
    /// step of logging in (OpenSSH's `ConnectTimeout`).
    connect_timeout_secs: u32,
    /// Forward the agent to the server.
    agent_forward: bool,
    /// Run the shell inside tmux on the server, to find it as it was after
    /// a connection that came back.
    persistent_session: bool,
    /// `TERM` for the remote shell.
    term: String,
    /// Variables sent with the session (`SetEnv`).
    env: BTreeMap<String, String>,
    host_key_policy: HostKeyPolicy,
    /// OpenSSH `known_hosts` files trusted as well, in place of
    /// `~/.ssh/known_hosts` and `known_hosts2` (`UserKnownHostsFile`).
    /// Expanded like an identity file.
    known_hosts_files: Vec<String>,
    /// The system's, in place of `/etc/ssh/ssh_known_hosts` and
    /// `ssh_known_hosts2` (`GlobalKnownHostsFile`).
    global_known_hosts_files: Vec<String>,
    /// Allow `ssh-rsa` signatures (SHA-1), for servers older than OpenSSH
    /// 7.2 that know no other: of their host key and, since 0.4, of the
    /// user's RSA keys. Off by default, as in OpenSSH since 8.8.
    legacy_host_keys: bool,
    /// The identity whose user, keys and agent apply (below the host's
    /// own settings).
    identity: UseIdentity,
    /// A color and a short name ("prod") on the host's tabs and terminals,
    /// so as not to mistake one server for another.
    environment: Environment,
    /// Read `/etc/os-release` after connecting, to tell the system better
    /// than the server's banner does. It runs a command on the server.
    read_os_release: bool,
    /// Record what comes out on the screen (never what is typed) in the
    /// session log, to watch it again, search it and export it.
    session_log: bool,
    /// How the host is reached: SSH when not set.
    protocol: Protocol,
    /// How a serial port talks, for hosts reached over one (the host's
    /// address is the port: `/dev/cu.usbserial-1410`, `COM3`).
    serial: SerialLine,
    /// The shell over Mosh: SSH starts `mosh-server`, and the installed
    /// `mosh-client` carries the session over UDP, roaming across networks.
    /// Without it, or without UDP, the session goes on over SSH.
    mosh: bool,
    /// What starts the server, when `mosh-server` is not on the server's
    /// `PATH` (`/opt/homebrew/bin/mosh-server`).
    mosh_server: String,
    /// How the host writes text: `utf-8` unless it says otherwise
    /// (`iso-8859-1`, `cp437`, `shift_jis`, as `encoding_rs` names them).
    /// Old network gear and old systems need it; Mosh is always UTF-8.
    encoding: String,
    /// What the Backspace key sends.
    backspace: Backspace,
    /// The terminal's colors for this host: a scheme's name (the
    /// gallery's or one imported). The app's own when none.
    terminal_scheme: String,
    /// A snippet (by id) typed in each new shell once it is up: not in a
    /// persistent session found again as it was. Empty for none.
    startup_snippet: String,
}

/// What the Backspace key sends: DEL, as systems of today expect, or
/// Control-H, as some old ones and some network gear do. New choices go
/// in fields of their own, as with [`Protocol`].
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Backspace {
    /// `^?` (0x7f).
    Delete,
    /// `^H` (0x08).
    ControlH,
}

/// How a host is reached. New ways go in fields of their own: a variant an
/// older version does not know would make it fail to read the host.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Protocol {
    Ssh,
    /// Unencrypted: network gear and old systems. Through the SSH jump
    /// hosts of the route, if it has any.
    Telnet,
    /// A serial port of this computer, such as a console cable's.
    Serial,
}

/// A serial port's settings: 9600 8N1 without flow control by default.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SerialLine {
    /// Bits per second.
    pub baud: u32,
    /// 5 to 8.
    pub data_bits: u8,
    pub parity: Parity,
    /// 1 or 2.
    pub stop_bits: u8,
    pub flow: FlowControl,
    #[serde(flatten)]
    pub extra: Extra,
}

impl Default for SerialLine {
    fn default() -> Self {
        Self {
            baud: 9600,
            data_bits: 8,
            parity: Parity::None,
            stop_bits: 1,
            flow: FlowControl::None,
            extra: Extra::new(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Parity {
    None,
    Odd,
    Even,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FlowControl {
    None,
    /// XON/XOFF.
    Software,
    /// RTS/CTS.
    Hardware,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Agent {
    /// Do not use an agent.
    Off,
    /// The system agent: `SSH_AUTH_SOCK`, or OpenSSH's pipe on Windows.
    System,
    /// Another agent's socket, such as a password manager's. Expanded like
    /// an identity file.
    Socket(String),
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Route {
    /// A TCP connection to the address.
    Direct,
    /// Through these hosts, first to last (`ProxyJump`).
    Jump(Vec<Jump>),
    /// Through a command's stdin and stdout (`ProxyCommand`). OpenSSH tokens
    /// (`%h`, `%p`, `%r`, `%n`) are expanded when connecting.
    Command(String),
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Jump {
    /// A saved host, with its own settings.
    Host(ItemId),
    /// A bare `[user@]host[:port]`.
    Address {
        host: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        user: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        port: Option<u16>,
        #[serde(flatten)]
        extra: Extra,
    },
}

/// An HTTP or SOCKS proxy that the connection to the first hop goes
/// through. Its password is never stored: it is asked for when needed.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Proxy {
    /// No proxy, even if a group sets one.
    None,
    /// `CONNECT` through an HTTP proxy.
    Http(ProxyServer),
    Socks5(ProxyServer),
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ProxyServer {
    pub host: String,
    pub port: u16,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub user: Option<String>,
    #[serde(flatten)]
    pub extra: Extra,
}

/// Which identity a group or host uses.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UseIdentity {
    /// None, even if a group sets one.
    None,
    Id(ItemId),
}

/// How a group or host is marked.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Environment {
    /// None, even if a group sets one.
    None,
    Mark(EnvironmentMark),
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct EnvironmentMark {
    /// What it is called ("Producción").
    pub name: String,
    /// On tabs and in the sidebar ("prod").
    pub short: String,
    /// A color of the palette by name (`red`, `orange`, `yellow`, `green`,
    /// `blue`, `violet`, `pink`, `gray`): each theme draws it its way.
    pub color: String,
    #[serde(flatten)]
    pub extra: Extra,
}

/// What to do with a host key that is not known yet. A key that changed is
/// refused under every policy until the user trusts the new one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HostKeyPolicy {
    /// Show the fingerprint and let the user decide.
    Ask,
    /// Trust it on first use without asking (`accept-new`).
    AcceptNew,
    /// Refuse it: only known keys and certified hosts get in.
    Strict,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn future() -> Extra {
        [("future".to_owned(), ciborium::Value::Bool(true))].into()
    }

    /// Every setting set. No `..default()`: a new one has to come here.
    fn full() -> Settings {
        Settings {
            user: Some("ops".into()),
            port: Some(2222),
            identity_files: Some(vec!["~/.ssh/ops".into()]),
            certificate_files: Some(vec!["~/.ssh/ops-cert.pub".into()]),
            identities_only: Some(true),
            agent: Some(Agent::Socket("~/agent.sock".into())),
            route: Some(Route::Jump(vec![
                Jump::Host(ItemId::from_bytes([7; 16])),
                Jump::Address {
                    host: "bastion".into(),
                    user: None,
                    port: Some(22),
                    extra: Extra::new(),
                },
            ])),
            proxy: Some(Proxy::Http(ProxyServer {
                host: "proxy".into(),
                port: 8080,
                user: None,
                extra: Extra::new(),
            })),
            keepalive_secs: Some(30),
            connect_timeout_secs: Some(10),
            agent_forward: Some(true),
            persistent_session: Some(true),
            term: Some("xterm".into()),
            env: Some([("LANG".to_owned(), "C".to_owned())].into()),
            host_key_policy: Some(HostKeyPolicy::Strict),
            known_hosts_files: Some(vec!["~/.ssh/known".into()]),
            global_known_hosts_files: Some(vec!["/etc/ssh/known".into()]),
            legacy_host_keys: Some(true),
            identity: Some(UseIdentity::Id(ItemId::from_bytes([9; 16]))),
            environment: Some(Environment::Mark(EnvironmentMark {
                name: "Producción".into(),
                short: "prod".into(),
                color: "red".into(),
                extra: Extra::new(),
            })),
            read_os_release: Some(true),
            session_log: Some(true),
            protocol: Some(Protocol::Telnet),
            serial: Some(SerialLine::default()),
            mosh: Some(true),
            mosh_server: Some("/opt/mosh-server".into()),
            encoding: Some("cp437".into()),
            backspace: Some(Backspace::ControlH),
            terminal_scheme: Some("Nord".into()),
            startup_snippet: Some("one".into()),
            extra: Extra::new(),
        }
    }

    /// Every setting set to something else.
    fn other() -> Settings {
        Settings {
            user: Some("root".into()),
            port: Some(22),
            identity_files: Some(vec![]),
            certificate_files: Some(vec![]),
            identities_only: Some(false),
            agent: Some(Agent::Off),
            route: Some(Route::Command("nc %h %p".into())),
            proxy: Some(Proxy::None),
            keepalive_secs: Some(0),
            connect_timeout_secs: Some(60),
            agent_forward: Some(false),
            persistent_session: Some(false),
            term: Some("vt100".into()),
            env: Some(BTreeMap::new()),
            host_key_policy: Some(HostKeyPolicy::Ask),
            known_hosts_files: Some(vec![]),
            global_known_hosts_files: Some(vec![]),
            legacy_host_keys: Some(false),
            identity: Some(UseIdentity::None),
            environment: Some(Environment::None),
            read_os_release: Some(false),
            session_log: Some(false),
            protocol: Some(Protocol::Ssh),
            serial: Some(SerialLine {
                baud: 115_200,
                ..SerialLine::default()
            }),
            mosh: Some(false),
            mosh_server: Some("/usr/bin/mosh-server".into()),
            encoding: Some("utf-8".into()),
            backspace: Some(Backspace::Delete),
            terminal_scheme: Some(String::new()),
            startup_snippet: Some(String::new()),
            extra: Extra::new(),
        }
    }

    /// For each setting: what one side changed stays with what the other
    /// did, and both changing it is a conflict unless they agree.
    #[test]
    fn each_setting_merges_three_ways() {
        let (none, full, other) = (Settings::default(), full(), other());
        for name in Settings::FIELDS {
            let only = |from: &Settings| {
                let mut s = Settings::default();
                s.take(name, from);
                s
            };
            let without = |from: &Settings| {
                let mut s = from.clone();
                s.take(name, &none);
                s
            };
            let (mine, theirs) = (only(&full), only(&other));
            assert_ne!(mine, none, "{name}");
            assert_ne!(mine, theirs, "{name}");
            // Set here, and the rest there; then the other way around.
            let rest = without(&full);
            for (mine, theirs) in [(&mine, &rest), (&rest, &mine)] {
                assert_eq!(
                    Settings::merge(&none, mine.clone(), theirs.clone()).as_ref(),
                    Some(&full),
                    "{name}"
                );
            }
            // Back to inheriting it is a change too.
            assert_eq!(
                Settings::merge(&full, rest.clone(), full.clone()),
                Some(rest),
                "{name}"
            );
            assert_eq!(
                Settings::merge(&none, mine.clone(), mine.clone()).as_ref(),
                Some(&mine),
                "{name}"
            );
            assert_eq!(Settings::merge(&none, mine, theirs), None, "{name}");
        }
    }

    #[test]
    fn known_leaves_out_what_a_newer_version_wrote() {
        let mut newer = full();
        newer.extra = future();
        let Some(Route::Jump(jumps)) = &mut newer.route else {
            panic!("no jumps")
        };
        let Jump::Address { extra, .. } = &mut jumps[1] else {
            panic!("no address")
        };
        *extra = future();
        let Some(Proxy::Http(server)) = &mut newer.proxy else {
            panic!("no proxy")
        };
        server.extra = future();
        let Some(Environment::Mark(mark)) = &mut newer.environment else {
            panic!("no mark")
        };
        mark.extra = future();
        newer.serial.as_mut().unwrap().extra = future();
        assert_eq!(newer.known(), full());

        let socks = |extra| Settings {
            proxy: Some(Proxy::Socks5(ProxyServer {
                host: "proxy".into(),
                port: 1080,
                user: None,
                extra,
            })),
            ..Settings::default()
        };
        assert_eq!(socks(future()).known(), socks(Extra::new()));
    }

    /// What only the stored side has is not lost by merging.
    #[test]
    fn merging_keeps_what_a_newer_version_wrote() {
        let newer = Settings {
            extra: future(),
            ..full()
        };
        let mut mine = full();
        mine.port = Some(1);
        let merged = Settings::merge(&full(), mine, newer).unwrap();
        assert_eq!((merged.port, merged.extra), (Some(1), future()));
    }
}
