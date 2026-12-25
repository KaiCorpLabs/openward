//! Importing from other programs (Termius, PuTTY, KiTTY, MobaXterm,
//! Tabby, SecureCRT) and CSV files of hosts, as Dart sees it: what is on this computer, what a
//! file or folder holds, and the import itself.
//!
//! Reading keeps what was read in a [`ProgramData`], so Termius's key is
//! asked for once: the preview and the import use that.

use std::path::PathBuf;

use flutter_rust_bridge::frb;
use openward_app::programs::{Choice, KeyMatch, Preview, PreviewItem, Read, Report};
use openward_import::bundle::{Missing, Program, Warning, WarningKind};
use openward_import::detect::{self, TermiusKey};
use openward_import::termius;

use super::app::OpenWard;
use super::vault::{VaultError, VaultErrorKind};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProgramKind {
    Termius,
    Putty,
    Kitty,
    MobaXterm,
    Tabby,
    SecureCrt,
    Csv,
}

impl From<Program> for ProgramKind {
    fn from(p: Program) -> Self {
        match p {
            Program::Termius => Self::Termius,
            Program::Putty => Self::Putty,
            Program::Kitty => Self::Kitty,
            Program::MobaXterm => Self::MobaXterm,
            Program::Tabby => Self::Tabby,
            Program::SecureCrt => Self::SecureCrt,
            Program::Csv => Self::Csv,
        }
    }
}

/// A program's data on this computer.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FoundProgram {
    pub program: ProgramKind,
    pub path: String,
}

/// What was read, kept for the preview and the import.
#[frb(opaque)]
pub struct ProgramData {
    read: Read,
}

impl ProgramData {
    #[frb(sync, getter)]
    pub fn program(&self) -> ProgramKind {
        self.read.program.into()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReadFailureKind {
    /// Not a file of any program OpenWard imports from.
    NotRecognized,
    /// The file or folder could not be read.
    Unreadable,
    /// The program's file, but not as expected (`message` says how).
    Format,
    /// No Termius data there.
    TermiusNotFound,
    /// The keychain was not asked, or said no.
    TermiusKeychain,
    /// Termius's key is not in the keychain.
    TermiusNoKey,
    /// The keychain's key does not open Termius's data.
    TermiusWrongKey,
    /// Termius's data, and the user has not said to read it: nothing was
    /// opened. Ask, and read it again with `termius_confirmed`.
    TermiusUnconfirmed,
    /// Linux without `secret-tool`, which asks the keychain.
    TermiusNoSecretTool,
    /// More data than an import may take: nothing was read.
    TermiusTooBig,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReadFailure {
    pub kind: ReadFailureKind,
    pub program: Option<ProgramKind>,
    pub message: String,
}

pub struct ProgramRead {
    pub data: Option<ProgramData>,
    pub failure: Option<ReadFailure>,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramItem {
    pub id: String,
    pub is_group: bool,
    pub label: String,
    /// `user@address`, for hosts.
    pub address: String,
    pub parent: Option<String>,
    /// Imported before: it stays as it is, but for its new `tunnels` and
    /// what `completes` says.
    pub existing: bool,
    /// Why it cannot come: a protocol (`rdp`, `aws s3`…), or `no-address`.
    pub unsupported: Option<String>,
    /// The labels of what it jumps through.
    pub jumps: Vec<String>,
    /// The ids of those that are in this list, in the same order: two
    /// hosts can have one label.
    #[frb(default = "const []")]
    pub jump_ids: Vec<String>,
    /// New ones it would bring.
    pub tunnels: u32,
    pub tags: Vec<String>,
    /// Part of it could not be read this time.
    #[frb(default = "false")]
    pub incomplete: bool,
    /// A host that came incomplete and has now been read whole: importing
    /// it again fills in what it lacks, and changes nothing else.
    #[frb(default = "false")]
    pub completes: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramKey {
    pub id: String,
    pub label: String,
    pub algorithm: Option<String>,
    pub fingerprint: Option<String>,
    /// The same key in `~/.ssh`.
    pub found: Option<String>,
    /// Where saving it would write it.
    pub save_as: String,
    pub used_by: u32,
    /// Behind a passphrase; if not, the file saved is the key.
    pub encrypted: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProgramWarningKind {
    /// Mosh: it comes in as SSH.
    Mosh,
    /// A command run on connect.
    StartupCommand,
    /// A `ProxyCommand` left out (it would run a program here); `detail`
    /// is the command.
    ProxyCommand,
    /// The agent forwarded to the server, left out (that server could sign
    /// with your keys).
    AgentForward,
    /// A tunnel open to other computers, brought in on loopback; `detail`
    /// is where it listened.
    OpenTunnel,
    /// An imported tunnel's automatic startup was disabled.
    TunnelAutostart,
    /// A tunnel without a destination or a port, left out.
    BrokenTunnel,
    /// Something OpenWard does not have: `missing`; `detail` is its
    /// name, when it has one.
    Unsupported,
    /// `detail` is `field=value`.
    BadValue,
    /// Items of a team's shared vault; `detail` is how many.
    Shared,
    /// Termius's host chains.
    HostChain,
    /// Part of the data could not be read; `detail` is how many items.
    Unreadable,
    /// A host that came without something the program has and could not be
    /// read: its port, its user, its key…
    Incomplete,
    /// A group inside itself, which is at the top now.
    GroupCycle,
}

/// With [`ProgramWarningKind::Unsupported`]: what it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MissingKind {
    X11,
    Socks4Proxy,
    TelnetProxy,
    /// Of the type in `detail`.
    Proxy,
    IncompleteProxy,
    HardwareKey,
    TabbyVaultKey,
    SecureCrtGlobalKey,
    MobaCredential,
    JumpNotSsh,
    /// Through the session in `detail`.
    JumpThrough,
    /// Of a host through itself.
    JumpItself,
    /// The firewall in `detail`.
    Firewall,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramWarning {
    /// The [`ProgramItem`] it is about, by id (a tunnel's is its host);
    /// none if it is about the whole file, or something else in it.
    pub item: Option<String>,
    pub subject: Option<String>,
    pub kind: ProgramWarningKind,
    pub detail: String,
    pub missing: Option<MissingKind>,
}

fn warning(w: &Warning) -> ProgramWarning {
    let mut missing = None;
    let (kind, detail) = match &w.kind {
        WarningKind::Mosh => (ProgramWarningKind::Mosh, String::new()),
        WarningKind::StartupCommand => (ProgramWarningKind::StartupCommand, String::new()),
        WarningKind::ProxyCommand(command) => (ProgramWarningKind::ProxyCommand, command.clone()),
        WarningKind::AgentForward => (ProgramWarningKind::AgentForward, String::new()),
        WarningKind::OpenTunnel(address) => (ProgramWarningKind::OpenTunnel, address.clone()),
        WarningKind::TunnelAutostart => (ProgramWarningKind::TunnelAutostart, String::new()),
        WarningKind::BrokenTunnel => (ProgramWarningKind::BrokenTunnel, String::new()),
        WarningKind::Unsupported(what) => {
            let (kind, name) = match what {
                Missing::X11 => (MissingKind::X11, None),
                Missing::Socks4Proxy => (MissingKind::Socks4Proxy, None),
                Missing::TelnetProxy => (MissingKind::TelnetProxy, None),
                Missing::Proxy(kind) => (MissingKind::Proxy, Some(kind)),
                Missing::IncompleteProxy => (MissingKind::IncompleteProxy, None),
                Missing::HardwareKey => (MissingKind::HardwareKey, None),
                Missing::TabbyVaultKey => (MissingKind::TabbyVaultKey, None),
                Missing::SecureCrtGlobalKey => (MissingKind::SecureCrtGlobalKey, None),
                Missing::MobaCredential => (MissingKind::MobaCredential, None),
                Missing::JumpNotSsh => (MissingKind::JumpNotSsh, None),
                Missing::JumpThrough(to) => (MissingKind::JumpThrough, Some(to)),
                Missing::JumpItself => (MissingKind::JumpItself, None),
                Missing::Firewall(name) => (MissingKind::Firewall, Some(name)),
            };
            missing = Some(kind);
            (
                ProgramWarningKind::Unsupported,
                name.cloned().unwrap_or_default(),
            )
        }
        WarningKind::BadValue { field, value } => {
            (ProgramWarningKind::BadValue, format!("{field}={value}"))
        }
        WarningKind::Shared { count } => (ProgramWarningKind::Shared, count.to_string()),
        WarningKind::HostChain => (ProgramWarningKind::HostChain, String::new()),
        WarningKind::GroupCycle => (ProgramWarningKind::GroupCycle, String::new()),
        WarningKind::Incomplete => (ProgramWarningKind::Incomplete, String::new()),
        WarningKind::Unreadable { count, .. } => {
            (ProgramWarningKind::Unreadable, count.to_string())
        }
    };
    ProgramWarning {
        item: w.item.clone(),
        subject: w.subject.clone(),
        kind,
        detail,
        missing,
    }
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramPreview {
    pub program: ProgramKind,
    /// The group an earlier import made, which this one goes into.
    pub group: Option<String>,
    /// Groups (parents first), then hosts, in the program's order.
    pub items: Vec<ProgramItem>,
    pub identities: u32,
    pub new_identities: u32,
    pub new_tunnels: u32,
    pub new_snippets: u32,
    pub new_known_hosts: u32,
    #[frb(default = "const []")]
    pub known_hosts: Vec<ProgramKnownHost>,
    pub keys: Vec<ProgramKey>,
    pub warnings: Vec<ProgramWarning>,
    /// Saved passwords and key passphrases, never imported.
    pub passwords: u32,
    pub passphrases: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramKnownHost {
    pub id: String,
    pub line: String,
    pub fingerprint: String,
}

fn item(i: PreviewItem) -> ProgramItem {
    ProgramItem {
        id: i.id,
        is_group: i.is_group,
        label: i.label,
        address: i.address,
        parent: i.parent,
        existing: i.existing,
        unsupported: i.unsupported,
        jumps: i.jumps,
        tunnels: i.tunnels as u32,
        tags: i.tags,
        jump_ids: i.jump_ids,
        incomplete: i.incomplete,
        completes: i.completes,
    }
}

fn key(k: KeyMatch) -> ProgramKey {
    ProgramKey {
        id: k.id,
        label: k.label,
        algorithm: k.algorithm,
        fingerprint: k.fingerprint,
        found: k.found,
        save_as: k.save_as,
        used_by: k.used_by as u32,
        encrypted: k.encrypted,
    }
}

impl From<Preview> for ProgramPreview {
    fn from(p: Preview) -> Self {
        Self {
            program: p.program.into(),
            group: p.group,
            items: p.items.into_iter().map(item).collect(),
            identities: p.identities as u32,
            new_identities: p.new_identities as u32,
            new_tunnels: p.new_tunnels as u32,
            new_snippets: p.new_snippets as u32,
            new_known_hosts: p.new_known_hosts as u32,
            known_hosts: p
                .known_hosts
                .into_iter()
                .map(|k| ProgramKnownHost {
                    id: k.id,
                    line: k.line,
                    fingerprint: k.fingerprint,
                })
                .collect(),
            keys: p.keys.into_iter().map(key).collect(),
            warnings: p.warnings.iter().map(warning).collect(),
            passwords: p.passwords as u32,
            passphrases: p.passphrases as u32,
        }
    }
}

/// What the user picked.
#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramChoice {
    /// Hosts to bring, by the program's id; the hosts they jump through
    /// come along.
    pub hosts: Vec<String>,
    /// The top-level group's name, if it is made now.
    pub group_name: String,
    /// Stored keys to write to `~/.ssh`, by id.
    pub save_keys: Vec<String>,
    #[frb(default = "const []")]
    pub known_hosts: Vec<String>,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramReport {
    pub group_id: Option<String>,
    pub hosts: u32,
    /// Hosts that had come incomplete, and are not any more.
    #[frb(default = "0")]
    pub completed: u32,
    pub groups: u32,
    pub identities: u32,
    pub tunnels: u32,
    pub snippets: u32,
    pub known_hosts: u32,
    pub skipped: u32,
    pub saved_keys: Vec<String>,
    /// Those of them that others can read here.
    pub exposed_keys: Vec<String>,
    pub without_key: Vec<String>,
    pub warnings: Vec<ProgramWarning>,
}

impl From<Report> for ProgramReport {
    fn from(r: Report) -> Self {
        Self {
            group_id: r.group.map(|g| g.to_string()),
            hosts: r.hosts as u32,
            completed: r.completed as u32,
            groups: r.groups as u32,
            identities: r.identities as u32,
            tunnels: r.tunnels as u32,
            snippets: r.snippets as u32,
            known_hosts: r.known_hosts as u32,
            skipped: r.skipped as u32,
            saved_keys: r.saved_keys,
            exposed_keys: r.exposed_keys,
            without_key: r.without_key,
            warnings: r.warnings.iter().map(warning).collect(),
        }
    }
}

/// An import that did not come in; thrown in Dart. All or nothing:
/// nothing was written.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProgramImportError {
    pub kind: VaultErrorKind,
    /// What it stopped at, by its name, when it was one item.
    pub item: Option<String>,
    /// In English, for «Detalles» and for the logs.
    pub message: String,
}

impl From<openward_app::vault::Error> for ProgramImportError {
    fn from(e: openward_app::vault::Error) -> Self {
        let VaultError { kind, message } = e.into();
        Self {
            kind,
            item: None,
            message,
        }
    }
}

impl From<openward_app::programs::Error> for ProgramImportError {
    fn from(e: openward_app::programs::Error) -> Self {
        use openward_app::programs::Error as E;
        let message = e.to_string();
        match e {
            E::Vault(v) => v.into(),
            E::Item { item, error } => Self {
                item: Some(item).filter(|i| !i.trim().is_empty()),
                message,
                ..error.into()
            },
            E::Key { .. } => Self {
                kind: VaultErrorKind::Storage,
                item: None,
                message,
            },
        }
    }
}

fn failure(e: detect::Error) -> ReadFailure {
    let message = e.to_string();
    let (kind, program) = match e {
        detect::Error::NotRecognized => (ReadFailureKind::NotRecognized, None),
        detect::Error::TermiusUnconfirmed => (
            ReadFailureKind::TermiusUnconfirmed,
            Some(ProgramKind::Termius),
        ),
        detect::Error::Io(_) => (ReadFailureKind::Unreadable, None),
        detect::Error::Format { program, .. } => (ReadFailureKind::Format, Some(program.into())),
        detect::Error::Termius(t) => (
            match t {
                termius::Error::NotFound => ReadFailureKind::TermiusNotFound,
                termius::Error::Io(_) => ReadFailureKind::Unreadable,
                termius::Error::Keychain(_) => ReadFailureKind::TermiusKeychain,
                termius::Error::NoKey => ReadFailureKind::TermiusNoKey,
                termius::Error::WrongKey => ReadFailureKind::TermiusWrongKey,
                termius::Error::NoSecretTool => ReadFailureKind::TermiusNoSecretTool,
                termius::Error::TooBig => ReadFailureKind::TermiusTooBig,
            },
            Some(ProgramKind::Termius),
        ),
    };
    ReadFailure {
        kind,
        program,
        message,
    }
}

impl OpenWard {
    /// Other programs' data on this computer: Termius, Tabby, PuTTY's
    /// sessions, SecureCRT's, MobaXterm's. Off the UI thread: it looks in
    /// their folders, which macOS may ask the user about.
    pub fn installed_programs(&self) -> Vec<FoundProgram> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            self.app
                .installed_programs()
                .into_iter()
                .map(|f| FoundProgram {
                    program: f.program.into(),
                    path: f.path.display().to_string(),
                })
                .collect()
        })
        .unwrap_or_default()
    }

    /// Reads a file or folder of another program, recognizing whose it
    /// is. Termius's data only if the user has said so: if not, it fails
    /// with [`ReadFailureKind::TermiusUnconfirmed`] having opened nothing.
    /// Then Termius's key comes from the keychain, which only on macOS asks
    /// them too: Windows and an open Linux keyring just give it.
    pub fn read_program(
        &self,
        path: String,
        termius_confirmed: bool,
    ) -> Result<ProgramRead, VaultError> {
        let key = if termius_confirmed {
            TermiusKey::Keychain
        } else {
            TermiusKey::Unconfirmed
        };
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || self.read(path, key)).map_err(Into::into)
    }

    /// As [`Self::read_program`], with Termius's key given (tests). A
    /// release build does not take it (see `for_tests`), nor reads
    /// Termius's data this way: the keychain is only asked by who asks for
    /// it.
    pub fn read_program_with_key(
        &self,
        path: String,
        termius_key: Vec<u8>,
        termius_confirmed: bool,
    ) -> Result<ProgramRead, VaultError> {
        let termius_key = zeroize::Zeroizing::new(termius_key);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            if crate::api::app::for_tests("read_program_with_key").is_err() || !termius_confirmed {
                return self.read(path, TermiusKey::Unconfirmed);
            }
            let key: Option<[u8; 32]> = termius_key.as_slice().try_into().ok();
            self.read(path, TermiusKey::Given(key.into_iter().collect()))
        })
        .map_err(Into::into)
    }

    fn read(&self, path: String, termius: TermiusKey) -> ProgramRead {
        match self.app.read_program(&PathBuf::from(path), termius) {
            Ok(read) => ProgramRead {
                data: Some(ProgramData { read }),
                failure: None,
            },
            Err(e) => ProgramRead {
                data: None,
                failure: Some(failure(e)),
            },
        }
    }

    /// What importing it would bring, and what is there already. Off the
    /// UI thread: an inventory may have thousands of hosts, and each is
    /// looked for in the vault.
    pub fn preview_program(&self, data: &ProgramData) -> Result<ProgramPreview, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || self.app.preview_program(&data.read).into())
            .map_err(Into::into)
    }

    pub fn import_program_selection(
        &self,
        data: &ProgramData,
        choice: ProgramChoice,
    ) -> Result<ProgramReport, ProgramImportError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let choice = Choice {
                hosts: choice.hosts,
                group_name: choice.group_name,
                save_keys: choice.save_keys,
                known_hosts: choice.known_hosts,
            };
            Ok(self.app.import_program(&data.read, &choice)?.into())
        })?
    }
}
