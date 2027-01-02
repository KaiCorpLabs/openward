//! Hosts and groups as Dart sees them: plain values, ids as strings.
//!
//! Editing goes through specs that carry only the fields Vaelik knows;
//! `vaelik_app::library` saves them over the stored item, so fields written
//! by a newer version survive.

use std::str::FromStr;

use flutter_rust_bridge::frb;
use vaelik_app::library::{GroupEdit, HostEdit};
use vaelik_app::vault::Origin;
use vaelik_app::vault::proto::{
    Agent, Backspace, Environment, EnvironmentMark, Extra, FlowControl, HostKeyPolicy, ItemId,
    Jump, Parity, Protocol, Proxy, ProxyServer, Route, SerialLine, Settings, System, SystemSource,
    UseIdentity,
};

/// What went wrong with a change to the vault, for the app to say it in
/// its own words.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VaultErrorKind {
    /// The vault was locked; the operation must be retried after unlocking.
    Locked,
    /// It changed meanwhile (connecting learned the system, another
    /// window): read it again.
    Conflict,
    /// It is gone.
    NotFound,
    /// It is there but does not open: it was set aside.
    Damaged,
    /// The password or the recovery kit is not the right one.
    Credential,
    /// Other hosts jump through it.
    InUse,
    /// A group inside itself.
    Cycle,
    /// What was asked does not hold together (a field missing, a wrong id).
    Invalid,
    /// Written by a newer version of Vaelik.
    NewerFormat,
    /// 0.4 or before encrypted it, and only a copy in JSON comes over.
    BeforeRename,
    /// Another Vaelik has it open.
    OpenElsewhere,
    /// A file that was shown changed before the change (`known_hosts`).
    FileChanged,
    /// There is already a file with that name.
    Exists,
    /// The master password is weaker than what is asked of one.
    WeakPassword,
    /// The groups are not the ones of the kit that was prepared: it is
    /// still waiting.
    KitGroups,
    /// The kit that was prepared is gone: start again with another.
    SetupExpired,
    /// This vault is from before the kit was kept: a new one comes first.
    KitMissing,
    /// Sessions being recorded keep the vault from being encrypted.
    SessionsOpen,
    /// Another change of the vault's security is in progress.
    Busy,
    /// The system does not give the key it keeps.
    SystemKey,
    /// The file is not a copy of Vaelik's, or it is damaged.
    NotABackup,
    /// It is not the copy that was looked at.
    BackupChanged,
    /// A copy goes only into an empty vault.
    NotEmpty,
    /// The disk would not take it.
    Storage,
    Other,
}

/// What went wrong with a change to the vault; thrown in Dart.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VaultError {
    pub kind: VaultErrorKind,
    /// In English, for «Detalles» and for the logs.
    pub message: String,
}

impl From<anyhow::Error> for VaultError {
    fn from(e: anyhow::Error) -> Self {
        use vaelik_app::vault::{Error as E, Refusal as R};
        let kind = if let Some(v) = e.downcast_ref::<E>() {
            match v {
                E::Conflict { .. } => VaultErrorKind::Conflict,
                E::NotFound(_) | E::WrongType { .. } => VaultErrorKind::NotFound,
                E::SetAside(_) => VaultErrorKind::Damaged,
                E::Crypto(vaelik_app::vault::CryptoError::Credential) => VaultErrorKind::Credential,
                E::InUse(..) => VaultErrorKind::InUse,
                E::Cycle => VaultErrorKind::Cycle,
                E::Refused(why) => match why {
                    R::WeakPassword => VaultErrorKind::WeakPassword,
                    R::KitGroups => VaultErrorKind::KitGroups,
                    R::SetupExpired => VaultErrorKind::SetupExpired,
                    R::KitMissing => VaultErrorKind::KitMissing,
                    R::SessionsOpen => VaultErrorKind::SessionsOpen,
                    R::Busy => VaultErrorKind::Busy,
                    R::SystemKey(_) => VaultErrorKind::SystemKey,
                    R::NotABackup(_) => VaultErrorKind::NotABackup,
                    R::BackupChanged => VaultErrorKind::BackupChanged,
                    R::NotEmpty => VaultErrorKind::NotEmpty,
                },
                E::Invalid(_) => VaultErrorKind::Invalid,
                E::NewerFormat(_) | E::Crypto(vaelik_app::vault::CryptoError::Version(_)) => {
                    VaultErrorKind::NewerFormat
                }
                E::BeforeRename => VaultErrorKind::BeforeRename,
                E::OpenElsewhere => VaultErrorKind::OpenElsewhere,
                E::Io(e) if e.kind() == std::io::ErrorKind::AlreadyExists => VaultErrorKind::Exists,
                E::Io(e) if e.kind() == std::io::ErrorKind::NotFound => VaultErrorKind::NotFound,
                E::Sql(_) | E::Io(_) | E::Crypto(_) | E::MigrationInstalled(_) => {
                    VaultErrorKind::Storage
                }
                // D4 introduces the unlock UI; retain the Rust error message
                // without changing the generated Dart contract in D3.
                E::Locked => VaultErrorKind::Locked,
            }
        } else if let Some(f) = e.downcast_ref::<vaelik_app::known::ForgetError>() {
            match f {
                vaelik_app::known::ForgetError::Changed(_) => VaultErrorKind::FileChanged,
                vaelik_app::known::ForgetError::Io(_) => VaultErrorKind::Storage,
            }
        } else {
            VaultErrorKind::Other
        };
        Self {
            kind,
            message: format!("{e:#}"),
        }
    }
}

impl From<vaelik_app::vault::Error> for VaultError {
    fn from(e: vaelik_app::vault::Error) -> Self {
        anyhow::Error::from(e).into()
    }
}

/// A plan that cannot run: what the vault says (a host that is gone), or
/// settings that do not hold together (jumps in a loop, a ProxyCommand
/// that would run what a name says).
impl From<vaelik_app::plan::PlanError> for VaultError {
    fn from(e: vaelik_app::plan::PlanError) -> Self {
        match e {
            vaelik_app::plan::PlanError::Vault(v) => v.into(),
            other => Self {
                kind: VaultErrorKind::Invalid,
                message: other.to_string(),
            },
        }
    }
}

pub(crate) fn id(text: &str) -> anyhow::Result<ItemId> {
    ItemId::from_str(text).map_err(|e| {
        anyhow::Error::new(vaelik_app::vault::Error::Invalid("not an item id"))
            .context(format!("bad id {text:?}: {e}"))
    })
}

pub(crate) fn opt_id(text: &Option<String>) -> anyhow::Result<Option<ItemId>> {
    text.as_deref().map(id).transpose()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AgentKind {
    Off,
    System,
    Socket,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RouteKind {
    Direct,
    Jump,
    Command,
}

/// A proxy in front of the first hop; `Off` overrides one inherited.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProxyKind {
    Off,
    Http,
    Socks5,
}

/// How a host is reached.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProtocolKind {
    Ssh,
    /// Unencrypted.
    Telnet,
    /// A serial port of this computer: the host's address is the port.
    Serial,
}

/// What the Backspace key sends.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BackspaceKind {
    /// `^?`, as systems of today expect.
    Delete,
    /// `^H`, for old systems and some network gear.
    ControlH,
}

impl BackspaceKind {
    pub(crate) fn of(b: Backspace) -> Self {
        match b {
            Backspace::Delete => Self::Delete,
            Backspace::ControlH => Self::ControlH,
        }
    }

    pub(crate) fn proto(self) -> Backspace {
        match self {
            Self::Delete => Backspace::Delete,
            Self::ControlH => Backspace::ControlH,
        }
    }
}

impl ProtocolKind {
    pub(crate) fn of(p: Protocol) -> Self {
        match p {
            Protocol::Ssh => Self::Ssh,
            Protocol::Telnet => Self::Telnet,
            Protocol::Serial => Self::Serial,
        }
    }

    pub(crate) fn proto(self) -> Protocol {
        match self {
            Self::Ssh => Protocol::Ssh,
            Self::Telnet => Protocol::Telnet,
            Self::Serial => Protocol::Serial,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ParityKind {
    None,
    Odd,
    Even,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FlowKind {
    None,
    /// XON/XOFF.
    Software,
    /// RTS/CTS.
    Hardware,
}

/// A serial port's settings.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SerialLineSpec {
    pub baud: u32,
    /// 5 to 8.
    pub data_bits: u8,
    pub parity: ParityKind,
    /// 1 or 2.
    pub stop_bits: u8,
    pub flow: FlowKind,
}

impl SerialLineSpec {
    pub(crate) fn of(l: &SerialLine) -> Self {
        Self {
            baud: l.baud,
            data_bits: l.data_bits,
            parity: match l.parity {
                Parity::None => ParityKind::None,
                Parity::Odd => ParityKind::Odd,
                Parity::Even => ParityKind::Even,
            },
            stop_bits: l.stop_bits,
            flow: match l.flow {
                FlowControl::None => FlowKind::None,
                FlowControl::Software => FlowKind::Software,
                FlowControl::Hardware => FlowKind::Hardware,
            },
        }
    }

    /// As the vault keeps it.
    pub(crate) fn line(&self) -> SerialLine {
        SerialLine {
            baud: self.baud,
            data_bits: self.data_bits,
            parity: match self.parity {
                ParityKind::None => Parity::None,
                ParityKind::Odd => Parity::Odd,
                ParityKind::Even => Parity::Even,
            },
            stop_bits: self.stop_bits,
            flow: match self.flow {
                FlowKind::None => FlowControl::None,
                FlowKind::Software => FlowControl::Software,
                FlowKind::Hardware => FlowControl::Hardware,
            },
            extra: Extra::new(),
        }
    }
}

/// How a group or host is marked; `None` overrides a mark inherited.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnvironmentKind {
    None,
    /// The one in `environment_name`, `environment_short` and
    /// `environment_color`.
    Mark,
}

/// A mark: «Producción», «prod» and a color of the palette by name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EnvironmentView {
    pub name: String,
    pub short: String,
    pub color: String,
}

impl EnvironmentView {
    pub(crate) fn of(e: &Option<Environment>) -> Option<Self> {
        match e {
            Some(Environment::Mark(m)) => Some(Self {
                name: m.name.clone(),
                short: m.short.clone(),
                color: m.color.clone(),
            }),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SystemKind {
    /// Told from the server's banner.
    Banner,
    /// Read from `/etc/os-release`.
    OsRelease,
    /// Chosen by hand.
    Manual,
}

/// What a server runs.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemView {
    /// `deb`, `ubu`, `fed`, `mint`… (four letters at most, the app knows
    /// their logos), `lnx` for an unknown Linux, or `?`.
    pub code: String,
    /// «Debian 12»; empty when unknown.
    pub name: String,
    pub kind: SystemKind,
    /// The banner or the `PRETTY_NAME` it was told from.
    pub evidence: String,
}

impl SystemView {
    pub(crate) fn of(s: &System) -> Self {
        Self {
            code: s.code.clone(),
            name: s.name.clone(),
            kind: match s.source {
                SystemSource::Banner => SystemKind::Banner,
                SystemSource::OsRelease => SystemKind::OsRelease,
                SystemSource::Manual => SystemKind::Manual,
            },
            evidence: s.evidence.clone(),
        }
    }
}

/// Which identity applies; `None` overrides one inherited.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IdentityChoice {
    None,
    /// The one in `identity_id`.
    Use,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyPolicy {
    Ask,
    AcceptNew,
    Strict,
}

/// One jump: a saved host (`host_id`) or a bare `address`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct JumpSpec {
    pub host_id: Option<String>,
    pub address: Option<String>,
    pub user: Option<String>,
    pub port: Option<u16>,
}

impl JumpSpec {
    fn into_jump(self) -> anyhow::Result<Jump> {
        match (self.host_id, self.address) {
            (Some(host), _) => Ok(Jump::Host(id(&host)?)),
            (None, Some(host)) => Ok(Jump::Address {
                host,
                user: self.user,
                port: self.port,
                extra: Extra::new(),
            }),
            (None, None) => Err(anyhow::Error::new(vaelik_app::vault::Error::Invalid(
                "a jump needs a host or an address",
            ))),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EnvVar {
    pub name: String,
    pub value: String,
}

/// Settings a group or host sets; `None` inherits.
// `frb` on the struct lets it read the `#[frb(default)]` of the fields.
#[frb(non_opaque)]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SettingsSpec {
    pub user: Option<String>,
    pub port: Option<u16>,
    pub identity_files: Option<Vec<String>>,
    pub certificate_files: Option<Vec<String>>,
    pub identities_only: Option<bool>,
    pub agent: Option<AgentKind>,
    /// With [`AgentKind::Socket`].
    #[frb(default = "")]
    pub agent_socket: String,
    pub route: Option<RouteKind>,
    /// With [`RouteKind::Jump`], first to last.
    #[frb(default = "const []")]
    pub jumps: Vec<JumpSpec>,
    /// With [`RouteKind::Command`].
    #[frb(default = "")]
    pub proxy_command: String,
    pub proxy: Option<ProxyKind>,
    /// With an HTTP or SOCKS5 proxy.
    #[frb(default = "")]
    pub proxy_host: String,
    #[frb(default = "0")]
    pub proxy_port: u16,
    /// Optional; the password is asked for when connecting.
    #[frb(default = "")]
    pub proxy_user: String,
    pub keepalive_secs: Option<u32>,
    /// Seconds the server has to answer while connecting.
    #[frb(default = "null")]
    pub connect_timeout_secs: Option<u32>,
    pub agent_forward: Option<bool>,
    /// The shell inside tmux on the server, to come back to it.
    #[frb(default = "null")]
    pub persistent_session: Option<bool>,
    pub term: Option<String>,
    pub env: Option<Vec<EnvVar>>,
    pub host_key_policy: Option<KeyPolicy>,
    /// Allow `ssh-rsa` signatures, made with SHA-1, of the host's key and of
    /// the user's (old servers).
    #[frb(default = "null")]
    pub legacy_host_keys: Option<bool>,
    pub identity: Option<IdentityChoice>,
    /// With [`IdentityChoice::Use`].
    #[frb(default = "")]
    pub identity_id: String,
    #[frb(default = "null")]
    pub environment: Option<EnvironmentKind>,
    /// With [`EnvironmentKind::Mark`].
    #[frb(default = "")]
    pub environment_name: String,
    #[frb(default = "")]
    pub environment_short: String,
    #[frb(default = "")]
    pub environment_color: String,
    /// Read `/etc/os-release` after connecting (it runs a command).
    #[frb(default = "null")]
    pub read_os_release: Option<bool>,
    /// Record what comes out on the screen in the session log.
    #[frb(default = "null")]
    pub session_log: Option<bool>,
    /// SSH, Telnet or a serial port.
    #[frb(default = "null")]
    pub protocol: Option<ProtocolKind>,
    /// With a serial port.
    #[frb(default = "null")]
    pub serial: Option<SerialLineSpec>,
    /// The shell over Mosh (SSH only).
    #[frb(default = "null")]
    pub mosh: Option<bool>,
    /// What starts `mosh-server`, when it is not on the server's `PATH`.
    #[frb(default = "null")]
    pub mosh_server: Option<String>,
    /// The host's character set, as `encoding_rs` names it (`utf-8`,
    /// `iso-8859-1`, `cp437`…).
    #[frb(default = "null")]
    pub encoding: Option<String>,
    #[frb(default = "null")]
    pub backspace: Option<BackspaceKind>,
    /// The terminal's colors: a scheme's name.
    #[frb(default = "null")]
    pub terminal_scheme: Option<String>,
    /// A snippet's id, typed in each new shell; empty here for none, over
    /// a group's.
    #[frb(default = "null")]
    pub startup_snippet: Option<String>,
}

/// The `identity` setting of a spec.
pub(crate) fn identity_choice(
    choice: Option<IdentityChoice>,
    identity_id: &str,
) -> anyhow::Result<Option<UseIdentity>> {
    Ok(match choice {
        None => None,
        Some(IdentityChoice::None) => Some(UseIdentity::None),
        Some(IdentityChoice::Use) => Some(UseIdentity::Id(id(identity_id)?)),
    })
}

impl SettingsSpec {
    pub(crate) fn from_settings(s: &Settings) -> Self {
        let (agent, agent_socket) = match &s.agent {
            None => (None, String::new()),
            Some(Agent::Off) => (Some(AgentKind::Off), String::new()),
            Some(Agent::System) => (Some(AgentKind::System), String::new()),
            Some(Agent::Socket(p)) => (Some(AgentKind::Socket), p.clone()),
        };
        let (route, jumps, proxy_command) = match &s.route {
            None => (None, Vec::new(), String::new()),
            Some(Route::Direct) => (Some(RouteKind::Direct), Vec::new(), String::new()),
            Some(Route::Command(c)) => (Some(RouteKind::Command), Vec::new(), c.clone()),
            Some(Route::Jump(jumps)) => (
                Some(RouteKind::Jump),
                jumps
                    .iter()
                    .map(|j| match j {
                        Jump::Host(id) => JumpSpec {
                            host_id: Some(id.to_string()),
                            ..JumpSpec::default()
                        },
                        Jump::Address {
                            host, user, port, ..
                        } => JumpSpec {
                            host_id: None,
                            address: Some(host.clone()),
                            user: user.clone(),
                            port: *port,
                        },
                    })
                    .collect(),
                String::new(),
            ),
        };
        let (proxy, server) = match &s.proxy {
            None => (None, None),
            Some(Proxy::None) => (Some(ProxyKind::Off), None),
            Some(Proxy::Http(server)) => (Some(ProxyKind::Http), Some(server)),
            Some(Proxy::Socks5(server)) => (Some(ProxyKind::Socks5), Some(server)),
        };
        let (identity, identity_id) = match s.identity {
            None => (None, String::new()),
            Some(UseIdentity::None) => (Some(IdentityChoice::None), String::new()),
            Some(UseIdentity::Id(i)) => (Some(IdentityChoice::Use), i.to_string()),
        };
        let (environment, mark) = match &s.environment {
            None => (None, None),
            Some(Environment::None) => (Some(EnvironmentKind::None), None),
            Some(Environment::Mark(m)) => (Some(EnvironmentKind::Mark), Some(m)),
        };
        Self {
            identity,
            identity_id,
            environment,
            environment_name: mark.map(|m| m.name.clone()).unwrap_or_default(),
            environment_short: mark.map(|m| m.short.clone()).unwrap_or_default(),
            environment_color: mark.map(|m| m.color.clone()).unwrap_or_default(),
            read_os_release: s.read_os_release,
            session_log: s.session_log,
            protocol: s.protocol.map(ProtocolKind::of),
            serial: s.serial.as_ref().map(SerialLineSpec::of),
            mosh: s.mosh,
            mosh_server: s.mosh_server.clone(),
            encoding: s.encoding.clone(),
            backspace: s.backspace.map(BackspaceKind::of),
            terminal_scheme: s.terminal_scheme.clone(),
            startup_snippet: s.startup_snippet.clone(),
            legacy_host_keys: s.legacy_host_keys,
            proxy,
            proxy_host: server.map(|s| s.host.clone()).unwrap_or_default(),
            proxy_port: server.map_or(0, |s| s.port),
            proxy_user: server.and_then(|s| s.user.clone()).unwrap_or_default(),
            user: s.user.clone(),
            port: s.port,
            identity_files: s.identity_files.clone(),
            certificate_files: s.certificate_files.clone(),
            identities_only: s.identities_only,
            agent,
            agent_socket,
            route,
            jumps,
            proxy_command,
            keepalive_secs: s.keepalive_secs,
            connect_timeout_secs: s.connect_timeout_secs,
            agent_forward: s.agent_forward,
            persistent_session: s.persistent_session,
            term: s.term.clone(),
            env: s.env.as_ref().map(|env| {
                env.iter()
                    .map(|(name, value)| EnvVar {
                        name: name.clone(),
                        value: value.clone(),
                    })
                    .collect()
            }),
            host_key_policy: s.host_key_policy.map(|p| match p {
                HostKeyPolicy::Ask => KeyPolicy::Ask,
                HostKeyPolicy::AcceptNew => KeyPolicy::AcceptNew,
                HostKeyPolicy::Strict => KeyPolicy::Strict,
            }),
        }
    }

    /// As the vault keeps them, for an edit: saving it tidies them up.
    pub(crate) fn into_settings(self) -> anyhow::Result<Settings> {
        let identity = identity_choice(self.identity, &self.identity_id)?;
        let server = ProxyServer {
            host: self.proxy_host,
            port: self.proxy_port,
            user: Some(self.proxy_user).filter(|u| !u.is_empty()),
            extra: Extra::new(),
        };
        // No `..default()`: a new setting has to come here, or no editor
        // would keep it.
        Ok(Settings {
            user: self.user,
            port: self.port,
            identity_files: self.identity_files,
            certificate_files: self.certificate_files,
            identities_only: self.identities_only,
            agent: self.agent.map(|a| match a {
                AgentKind::Off => Agent::Off,
                AgentKind::System => Agent::System,
                AgentKind::Socket => Agent::Socket(self.agent_socket),
            }),
            route: match self.route {
                None => None,
                Some(RouteKind::Direct) => Some(Route::Direct),
                Some(RouteKind::Command) => Some(Route::Command(self.proxy_command)),
                Some(RouteKind::Jump) => Some(Route::Jump(
                    self.jumps
                        .into_iter()
                        .map(JumpSpec::into_jump)
                        .collect::<anyhow::Result<_>>()?,
                )),
            },
            proxy: self.proxy.map(|p| match p {
                ProxyKind::Off => Proxy::None,
                ProxyKind::Http => Proxy::Http(server),
                ProxyKind::Socks5 => Proxy::Socks5(server),
            }),
            keepalive_secs: self.keepalive_secs,
            connect_timeout_secs: self.connect_timeout_secs,
            agent_forward: self.agent_forward,
            persistent_session: self.persistent_session,
            term: self.term,
            env: self
                .env
                .map(|env| env.into_iter().map(|v| (v.name, v.value)).collect()),
            host_key_policy: self.host_key_policy.map(|p| match p {
                KeyPolicy::Ask => HostKeyPolicy::Ask,
                KeyPolicy::AcceptNew => HostKeyPolicy::AcceptNew,
                KeyPolicy::Strict => HostKeyPolicy::Strict,
            }),
            // No editor shows these two: saving keeps the stored ones.
            known_hosts_files: None,
            global_known_hosts_files: None,
            legacy_host_keys: self.legacy_host_keys,
            identity,
            environment: self.environment.map(|e| match e {
                EnvironmentKind::None => Environment::None,
                EnvironmentKind::Mark => Environment::Mark(EnvironmentMark {
                    name: self.environment_name,
                    short: self.environment_short,
                    color: self.environment_color,
                    extra: Extra::new(),
                }),
            }),
            read_os_release: self.read_os_release,
            session_log: self.session_log,
            protocol: self.protocol.map(ProtocolKind::proto),
            serial: self.serial.map(|l| l.line()),
            mosh: self.mosh,
            mosh_server: self.mosh_server,
            encoding: self.encoding,
            backspace: self.backspace.map(BackspaceKind::proto),
            terminal_scheme: self.terminal_scheme,
            startup_snippet: self.startup_snippet,
            extra: Extra::new(),
        })
    }
}

/// A row of the host list.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HostView {
    pub id: String,
    pub label: String,
    pub address: String,
    pub group_id: Option<String>,
    pub tags: Vec<String>,
    /// Effective user and port, for `user@address:port`.
    pub user: String,
    pub port: u16,
    /// The `~/.ssh/config` alias it was imported from.
    pub imported_alias: Option<String>,
    /// Its mark, its own or its groups'.
    pub environment: Option<EnvironmentView>,
    pub system: Option<SystemView>,
    /// Its place among the favorites (lower first), if it is one.
    pub favorite: Option<u32>,
    /// How it is reached, its own or its groups'.
    pub protocol: ProtocolKind,
    /// With a serial port: its settings.
    pub serial: Option<SerialLineSpec>,
    /// Its terminal's scheme, its own or its groups'; empty for the app's.
    pub terminal_scheme: String,
    /// The snippet typed in each new shell, its own or its groups'; empty
    /// for none.
    pub startup_snippet: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GroupView {
    pub id: String,
    pub name: String,
    pub parent_id: Option<String>,
    /// Its mark, its own or its parents'.
    pub environment: Option<EnvironmentView>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagCount {
    pub tag: String,
    pub hosts: u32,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct HostSpec {
    pub label: String,
    pub address: String,
    pub group_id: Option<String>,
    #[frb(default = "const []")]
    pub tags: Vec<String>,
    pub notes: Option<String>,
    #[frb(default = "const SettingsSpec()")]
    pub settings: SettingsSpec,
    /// Among the favorites; a new one goes last.
    #[frb(default = "false")]
    pub favorite: bool,
    /// The system's code, chosen by hand; null leaves it to what
    /// connecting tells.
    #[frb(default = "null")]
    pub system_code: Option<String>,
}

impl HostSpec {
    pub(crate) fn of(edit: HostEdit) -> Self {
        Self {
            label: edit.label,
            address: edit.address,
            group_id: edit.group.map(|g| g.to_string()),
            tags: edit.tags,
            notes: edit.notes,
            settings: SettingsSpec::from_settings(&edit.settings),
            favorite: edit.favorite,
            system_code: edit.system_code,
        }
    }

    pub(crate) fn into_edit(self) -> anyhow::Result<HostEdit> {
        Ok(HostEdit {
            label: self.label,
            address: self.address,
            group: opt_id(&self.group_id)?,
            tags: self.tags,
            notes: self.notes,
            settings: self.settings.into_settings()?,
            favorite: self.favorite,
            system_code: self.system_code,
        })
    }
}

#[frb(non_opaque)]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GroupSpec {
    pub name: String,
    pub parent_id: Option<String>,
    #[frb(default = "const SettingsSpec()")]
    pub settings: SettingsSpec,
}

impl GroupSpec {
    pub(crate) fn of(edit: GroupEdit) -> Self {
        Self {
            name: edit.name,
            parent_id: edit.parent.map(|p| p.to_string()),
            settings: SettingsSpec::from_settings(&edit.settings),
        }
    }

    pub(crate) fn into_edit(self) -> anyhow::Result<GroupEdit> {
        Ok(GroupEdit {
            name: self.name,
            parent: opt_id(&self.parent_id)?,
            settings: self.settings.into_settings()?,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OriginKind {
    /// Nothing sets it; the connection decides (local user, default keys).
    Unset,
    Default,
    Group,
    /// The identity in `identity_id`.
    Identity,
    Host,
}

/// Where an effective setting comes from.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FieldOrigin {
    /// A field of [`SettingsSpec`] (`agent` covers `agent_socket`, `route`
    /// covers `jumps` and `proxy_command`, `identity` covers
    /// `identity_id`).
    pub field: String,
    pub origin: OriginKind,
    pub group_id: Option<String>,
    pub identity_id: Option<String>,
}

pub(crate) fn origin(field: &str, o: Option<Origin>) -> FieldOrigin {
    let (origin, group_id, identity_id) = match o {
        None => (OriginKind::Unset, None, None),
        Some(Origin::Default) => (OriginKind::Default, None, None),
        Some(Origin::Host) => (OriginKind::Host, None, None),
        Some(Origin::Group(g)) => (OriginKind::Group, Some(g.to_string()), None),
        Some(Origin::Identity(i)) => (OriginKind::Identity, None, Some(i.to_string())),
    };
    FieldOrigin {
        field: field.to_owned(),
        origin,
        group_id,
        identity_id,
    }
}

/// A host to edit: what it sets itself, what it ends up with, and why.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HostDetail {
    pub id: String,
    /// Pass back to `update_host`.
    pub rev: u64,
    pub spec: HostSpec,
    pub effective: SettingsSpec,
    pub origins: Vec<FieldOrigin>,
    /// What connecting told (or what was chosen), for the editor.
    pub system: Option<SystemView>,
}

/// What a host or group placed in a group gets before its own settings.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InheritedView {
    pub effective: SettingsSpec,
    pub origins: Vec<FieldOrigin>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GroupDetail {
    pub id: String,
    pub rev: u64,
    pub spec: GroupSpec,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImportWarningKind {
    Unsupported,
    Match,
    BadValue,
    Stricter,
    IncludeTooDeep,
    /// A file that could not be read; `subject` says why, in English.
    Unreadable,
    /// A file without permission to read it.
    Denied,
    JumpLossy,
    /// The alias jumped through itself; it comes without that jump.
    JumpItself,
}

/// Something that did not carry over; the UI words it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImportWarning {
    pub kind: ImportWarningKind,
    pub file: String,
    pub line: u32,
    /// The keyword, the alias, or the error.
    pub subject: String,
    /// The value, or the jump.
    pub detail: String,
}

/// One alias as an import would bring it.
#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImportPreview {
    pub alias: String,
    pub address: String,
    pub user: Option<String>,
    pub port: Option<u16>,
    /// What it jumps through, in order: aliases of the same file, or
    /// addresses. Importing it brings those aliases along.
    pub jumps: Vec<String>,
    /// Imported before: importing again leaves it as it is.
    pub existing: bool,
    /// Tunnels (its forwards) it would bring that are not in Vaelik yet.
    pub tunnels: u32,
    /// It would forward the agent: its server could use the user's keys.
    #[frb(default = "false")]
    pub agent_forward: bool,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImportReport {
    pub group_id: String,
    pub created: u32,
    pub skipped: u32,
    pub tunnels: u32,
    /// Of those created, the hosts that forward the agent.
    #[frb(default = "0")]
    pub agent_forwards: u32,
    pub warnings: Vec<ImportWarning>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settings_round_trip_through_the_spec() {
        let settings = Settings {
            user: Some("ops".into()),
            agent: Some(Agent::Socket("~/agent.sock".into())),
            route: Some(Route::Jump(vec![
                Jump::Host(ItemId::new()),
                Jump::Address {
                    host: "10.0.0.1".into(),
                    user: None,
                    port: Some(2222),
                    extra: Default::default(),
                },
            ])),
            env: Some([("LANG".to_owned(), "C".to_owned())].into()),
            host_key_policy: Some(HostKeyPolicy::Strict),
            identity: Some(UseIdentity::Id(ItemId::new())),
            environment: Some(Environment::Mark(EnvironmentMark {
                name: "Producción".into(),
                short: "prod".into(),
                color: "red".into(),
                extra: Default::default(),
            })),
            read_os_release: Some(true),
            session_log: Some(true),
            ..Settings::default()
        };
        let spec = SettingsSpec::from_settings(&settings);
        assert_eq!(spec.into_settings().unwrap(), settings);
    }

    /// Every setting an editor shows comes back as it went, and so does the
    /// rest of a host and of a group.
    #[test]
    fn hosts_and_groups_round_trip_through_their_specs() {
        let settings = SettingsSpec {
            user: Some("ops".into()),
            port: Some(2222),
            identity_files: Some(vec!["~/.ssh/ops".into()]),
            certificate_files: Some(vec![]),
            identities_only: Some(true),
            agent: Some(AgentKind::System),
            agent_socket: String::new(),
            route: Some(RouteKind::Command),
            jumps: vec![],
            proxy_command: "nc %h %p".into(),
            proxy: Some(ProxyKind::Socks5),
            proxy_host: "proxy".into(),
            proxy_port: 1080,
            proxy_user: "ana".into(),
            keepalive_secs: Some(30),
            connect_timeout_secs: Some(10),
            agent_forward: Some(true),
            persistent_session: Some(true),
            term: Some("xterm".into()),
            env: Some(vec![EnvVar {
                name: "LANG".into(),
                value: "C".into(),
            }]),
            host_key_policy: Some(KeyPolicy::AcceptNew),
            legacy_host_keys: Some(true),
            identity: Some(IdentityChoice::None),
            identity_id: String::new(),
            environment: Some(EnvironmentKind::Mark),
            environment_name: "Producción".into(),
            environment_short: "prod".into(),
            environment_color: "red".into(),
            read_os_release: Some(true),
            session_log: Some(false),
            protocol: Some(ProtocolKind::Telnet),
            serial: Some(SerialLineSpec {
                baud: 115_200,
                data_bits: 7,
                parity: ParityKind::Even,
                stop_bits: 2,
                flow: FlowKind::Hardware,
            }),
            mosh: Some(true),
            mosh_server: Some("/opt/mosh-server".into()),
            encoding: Some("cp437".into()),
            backspace: Some(BackspaceKind::ControlH),
            terminal_scheme: Some("Nord".into()),
            startup_snippet: Some(String::new()),
        };
        let host = HostSpec {
            label: "web".into(),
            address: "web.example.com".into(),
            group_id: Some(ItemId::new().to_string()),
            tags: vec!["prod".into()],
            notes: Some("rack 4".into()),
            settings: settings.clone(),
            favorite: true,
            system_code: Some("deb".into()),
        };
        assert_eq!(HostSpec::of(host.clone().into_edit().unwrap()), host);
        let group = GroupSpec {
            name: "web".into(),
            parent_id: Some(ItemId::new().to_string()),
            settings,
        };
        assert_eq!(GroupSpec::of(group.clone().into_edit().unwrap()), group);
    }

    /// The core's errors reach the app by kind, with their text for
    /// «Detalles», through the context they gathered on the way.
    #[test]
    fn vault_errors_go_by_kind() {
        use vaelik_app::vault::Error as E;
        let kind = |e: anyhow::Error| VaultError::from(e).kind;
        let conflict = E::Conflict {
            id: ItemId::new(),
            expected: 1,
            current: 2,
        };
        assert_eq!(kind(conflict.into()), VaultErrorKind::Conflict);
        let cycle = anyhow::Error::new(E::Cycle).context("saving the group");
        let e = VaultError::from(cycle);
        assert_eq!(e.kind, VaultErrorKind::Cycle);
        assert_eq!(
            e.message,
            "saving the group: a group cannot be inside itself"
        );
        assert_eq!(
            VaultError::from(id("nope").unwrap_err()).kind,
            VaultErrorKind::Invalid
        );
        assert_eq!(
            kind(E::InUse(ItemId::new(), vec![]).into()),
            VaultErrorKind::InUse
        );
        assert_eq!(
            kind(E::SetAside(ItemId::new()).into()),
            VaultErrorKind::Damaged
        );
        // What saving an edit says of one that misses something.
        let invalid = VaultError::from(E::Invalid("a proxy needs a host and a port"));
        assert_eq!(invalid.kind, VaultErrorKind::Invalid);
        assert_eq!(invalid.message, "a proxy needs a host and a port");
        assert_eq!(kind(E::BeforeRename.into()), VaultErrorKind::BeforeRename);
        assert_eq!(kind(anyhow::anyhow!("other")), VaultErrorKind::Other);
        let locked = VaultError::from(E::Locked);
        assert_eq!(locked.kind, VaultErrorKind::Locked);
        assert!(locked.message.contains("must be unlocked"));
        let installed = VaultError::from(E::MigrationInstalled("directory sync failed".into()));
        assert_eq!(installed.kind, VaultErrorKind::Storage);
        assert!(installed.message.contains("was installed; reopen"));
    }

    /// The core has no way to say it, so it is caught on the way in.
    #[test]
    fn a_jump_to_nowhere_is_invalid() {
        let jump = SettingsSpec {
            route: Some(RouteKind::Jump),
            jumps: vec![JumpSpec::default()],
            ..SettingsSpec::default()
        };
        let e = VaultError::from(jump.into_settings().unwrap_err());
        assert_eq!(e.kind, VaultErrorKind::Invalid);
        assert_eq!(e.message, "a jump needs a host or an address");
    }

    /// A wrong password or kit is told apart from data that is damaged:
    /// the app says so instead of sending the user to repair a disk.
    #[test]
    fn a_wrong_credential_is_not_damaged_data() {
        use vaelik_app::vault::Error as E;
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        drop(vaelik_app::vault::Vault::open(&path).unwrap());
        drop(
            vaelik_app::vault::Vault::migrate_with_recovery(
                &path,
                b"public password",
                vaelik_crypto::password::KdfParams::new(65536, 1).unwrap(),
                &vaelik_crypto::unlock::RecoveryKit::generate().unwrap(),
            )
            .unwrap(),
        );
        let session = vaelik_app::security::VaultSession::open(&path).unwrap();
        let other = vaelik_crypto::unlock::RecoveryKit::generate().unwrap();
        for wrong in [
            session.unlock(b"wrong password").unwrap_err(),
            session.recover(&other.text()).unwrap_err(),
            session.recover("not a kit").unwrap_err(),
        ] {
            assert_eq!(VaultError::from(wrong).kind, VaultErrorKind::Credential);
        }
        session.unlock(b"public password").unwrap();
        // Also where it is asked again, and for a backup.
        let vault = session.vault();
        let mut vault = vault.lock().unwrap();
        let kind = |e: E| VaultError::from(e).kind;
        assert_eq!(
            kind(
                vault
                    .credentials()
                    .unwrap()
                    .verify_password(b"wrong password")
                    .err()
                    .unwrap()
            ),
            VaultErrorKind::Credential
        );
        let copy = vault
            .export_backup(vaelik_app::vault::backup::Opens::PasswordOrKit)
            .unwrap()
            .data;
        let open = |bytes: &[u8], password: &[u8]| {
            vaelik_app::vault::backup::Snapshot::open(bytes, password, false)
                .err()
                .map(kind)
        };
        assert_eq!(open(&copy, b"public password"), None);
        assert_eq!(
            open(&copy, b"wrong password"),
            Some(VaultErrorKind::Credential)
        );
        // The right password over a copy that is damaged: the copy's fault.
        let mut damaged = copy.clone();
        *damaged.last_mut().unwrap() ^= 1;
        assert_eq!(
            open(&damaged, b"public password"),
            Some(VaultErrorKind::Storage)
        );
    }
}
