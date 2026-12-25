//! What an importer read from another program, before anything is in the
//! vault: groups, hosts, identities and the rest, each with that program's
//! own id, and what could not come along.
//!
//! References between them (a host's group, a jump through another host,
//! an identity's key) use those ids too. The app turns a bundle into vault
//! items, leaving alone what an earlier import already brought.

use std::collections::{HashMap, HashSet};
use std::fmt;

use openward_proto::{ForwardKind, Marker, Settings};
use zeroize::Zeroizing;

/// The programs there is an importer for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Program {
    Termius,
    Putty,
    Kitty,
    MobaXterm,
    Tabby,
    SecureCrt,
    /// A spreadsheet of hosts (Termius's import template among them).
    Csv,
}

impl Program {
    /// The id kept in the vault's `imported.from`.
    pub fn id(self) -> &'static str {
        match self {
            Self::Termius => "termius",
            Self::Putty => "putty",
            Self::Kitty => "kitty",
            Self::MobaXterm => "mobaxterm",
            Self::Tabby => "tabby",
            Self::SecureCrt => "securecrt",
            Self::Csv => "csv",
        }
    }

    pub fn from_id(id: &str) -> Option<Self> {
        [
            Self::Termius,
            Self::Putty,
            Self::Kitty,
            Self::MobaXterm,
            Self::Tabby,
            Self::SecureCrt,
            Self::Csv,
        ]
        .into_iter()
        .find(|p| p.id() == id)
    }

    /// The name people know it by: also the group imports go into.
    pub fn name(self) -> &'static str {
        match self {
            Self::Termius => "Termius",
            Self::Putty => "PuTTY",
            Self::Kitty => "KiTTY",
            Self::MobaXterm => "MobaXterm",
            Self::Tabby => "Tabby",
            Self::SecureCrt => "SecureCRT",
            Self::Csv => "CSV",
        }
    }
}

impl fmt::Display for Program {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.name())
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Bundle {
    pub groups: Vec<Group>,
    pub hosts: Vec<Host>,
    pub identities: Vec<Identity>,
    /// Private keys the program keeps inside itself.
    pub keys: Vec<StoredKey>,
    pub tunnels: Vec<Tunnel>,
    pub snippets: Vec<Snippet>,
    pub known_hosts: Vec<KnownHost>,
    pub warnings: Vec<Warning>,
    /// Saved passwords and key passphrases, never imported.
    pub passwords: usize,
    pub passphrases: usize,
}

/// A folder, inside its parent or at the top.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Group {
    pub id: String,
    pub name: String,
    pub parent: Option<String>,
    /// Without keys or identity: those go in `keys` and `identity`.
    pub settings: Settings,
    pub identity: Option<String>,
    pub keys: Vec<KeyRef>,
    /// Part of it, or of what it points at, is in the program and could
    /// not be read.
    pub incomplete: bool,
    /// The group it is in is one of those: `parent` does not say it.
    pub unplaced: bool,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Host {
    pub id: String,
    /// The id earlier versions gave it, where that has changed: the vault
    /// may know it by that one.
    pub former: Option<String>,
    pub label: String,
    pub address: String,
    pub group: Option<String>,
    /// Without keys, identity or jumps: those go in their own fields.
    pub settings: Settings,
    pub identity: Option<String>,
    pub keys: Vec<KeyRef>,
    /// Through these, first to last.
    pub jumps: Vec<JumpRef>,
    pub tags: Vec<String>,
    pub notes: Option<String>,
    /// Why it cannot be imported (`rdp`, `aws s3`…, or [`NO_ADDRESS`]);
    /// shown, not brought.
    pub unsupported: Option<String>,
    /// As [`Group::incomplete`]; its groups' and its identity's parts are
    /// its own, since it takes them from there.
    pub incomplete: bool,
    /// As [`Group::unplaced`], of `group`.
    pub unplaced: bool,
}

/// [`Host::unsupported`] of one without an address: PuTTY's sessions that
/// only keep colours, or a draft.
pub const NO_ADDRESS: &str = "no-address";

/// A named login that several hosts or groups use.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Identity {
    pub id: String,
    pub label: String,
    pub user: Option<String>,
    pub keys: Vec<KeyRef>,
    /// As [`Group::incomplete`].
    pub incomplete: bool,
}

/// A private key, by where it is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum KeyRef {
    /// A file, as the program has it (`~` and OpenSSH tokens allowed).
    Path(String),
    /// One of the bundle's [`StoredKey`]s, by id.
    Stored(String),
}

/// A private key kept inside the other program. The vault never holds it:
/// the app looks for the same key in `~/.ssh`, or saves it there if asked.
/// Its secrets are wiped from memory when it goes.
#[derive(Clone, PartialEq, Eq)]
pub struct StoredKey {
    pub id: String,
    pub label: String,
    /// In whatever text format the program kept it (OpenSSH, PEM, PPK).
    pub private_key: Zeroizing<String>,
    pub passphrase: Option<Zeroizing<String>>,
}

impl fmt::Debug for StoredKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("StoredKey")
            .field("id", &self.id)
            .field("label", &self.label)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum JumpRef {
    /// Another host of the bundle, by id.
    Host(String),
    Address {
        host: String,
        user: Option<String>,
        port: Option<u16>,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tunnel {
    /// The host it goes over, by id.
    pub host: String,
    pub label: String,
    pub kind: ForwardKind,
    pub listen_address: Option<String>,
    pub listen_port: u16,
    pub dest_host: Option<String>,
    pub dest_port: Option<u16>,
    pub autostart: bool,
}

impl Tunnel {
    /// What to call it in a warning: its label, or its host and port.
    pub fn name(&self, host: &str) -> String {
        if self.label.trim().is_empty() {
            format!("{host} :{}", self.listen_port)
        } else {
            self.label.clone()
        }
    }

    /// Whether it has a port to listen on and, unless it is dynamic,
    /// somewhere to lead.
    fn is_whole(&self) -> bool {
        let leads = self
            .dest_host
            .as_deref()
            .is_some_and(|h| !h.trim().is_empty())
            && self.dest_port.is_some_and(|p| p > 0);
        self.listen_port > 0 && (self.kind == ForwardKind::Dynamic || leads)
    }

    /// A foreign file cannot authorize opening a listener or starting a
    /// tunnel. Used again when saving, independently of format detection.
    pub fn hold_back(&mut self, host: &str) -> Vec<Warning> {
        let address = self.listen_address.take_if(|a| !loopback(a));
        let autostart = std::mem::take(&mut self.autostart);
        if address.is_none() && !autostart {
            return Vec::new();
        }
        let name = self.name(host);
        let mut warnings = Vec::new();
        if let Some(address) = address {
            warnings.push(Warning::about(
                &self.host,
                &name,
                WarningKind::OpenTunnel(address),
            ));
        }
        if autostart {
            warnings.push(Warning::about(
                &self.host,
                &name,
                WarningKind::TunnelAutostart,
            ));
        }
        warnings
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Snippet {
    pub id: String,
    pub label: String,
    pub script: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KnownHost {
    pub id: String,
    pub hosts: String,
    pub key: String,
    pub marker: Option<Marker>,
    pub comment: Option<String>,
}

/// Something that did not come along as it was.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Warning {
    /// The host or group it is about, by its id in the bundle; a tunnel's
    /// is its host's. None if it is about the whole file, or about
    /// something else in it.
    pub item: Option<String>,
    /// The label of what it is about, when it is one thing.
    pub subject: Option<String>,
    pub kind: WarningKind,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WarningKind {
    /// Mosh: it comes in as SSH.
    Mosh,
    /// A command run on connect, which OpenWard does not do yet.
    StartupCommand,
    /// A `ProxyCommand`, left out: it would run a program on this computer
    /// on the word of another program's file. The text is the command, for
    /// the user to set it by hand if they trust it.
    ProxyCommand(String),
    /// The agent forwarded to the server, left out: that server could sign
    /// with your keys while you are connected, on the word of another
    /// program's file. See [`Bundle::hold_back`].
    AgentForward,
    /// A tunnel that listened at this address, open to other computers: it
    /// comes in listening on loopback. See [`Bundle::hold_back`].
    OpenTunnel(String),
    /// Automatic startup requested by a foreign file, left disabled.
    TunnelAutostart,
    /// A tunnel without a destination, or with port 0, which is also how
    /// the importers bring one they could not read; left out.
    BrokenTunnel,
    /// Something OpenWard does not have; the rest of the item came in.
    Unsupported(Missing),
    /// A value that made no sense (`port`, `70000`); left out.
    BadValue { field: String, value: String },
    /// Items shared from a team, encrypted with a key this computer does
    /// not have.
    Shared { count: usize },
    /// Termius's host chains, whose format is not known: the hosts come
    /// in without those jumps.
    HostChain,
    /// A group inside itself, straight or through others: it is at the top
    /// now.
    GroupCycle,
    /// A host that came without something the program has and could not be
    /// read: its port, its user, its key… See [`Host::incomplete`].
    Incomplete,
    /// Part of the data could not be read: so many items; `why` in
    /// English, for logs.
    Unreadable { count: usize, why: String },
}

/// What OpenWard does not have, of an item that came in without it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Missing {
    X11,
    Socks4Proxy,
    TelnetProxy,
    /// A proxy of another type, as the program names it.
    Proxy(String),
    /// A proxy without its address or its port.
    IncompleteProxy,
    HardwareKey,
    /// A key kept in Tabby's vault.
    TabbyVaultKey,
    SecureCrtGlobalKey,
    /// A password MobaXterm keeps.
    MobaCredential,
    /// A jump through a profile that is not SSH.
    JumpNotSsh,
    /// A jump through a session that is not there, by its name.
    JumpThrough(String),
    /// A jump of a host through itself.
    JumpItself,
    /// SecureCRT's firewall, by its name.
    Firewall(String),
}

/// Gives each host an id of its own, `web`, `web#2`, `web#3`…: two sessions
/// with one name are two hosts, and only their importer still knows which
/// tunnel is whose. The same file gives the same ids every time: they are
/// what the next import knows the hosts by.
#[derive(Default)]
pub(crate) struct Ids {
    given: HashSet<String>,
    twins: HashMap<String, usize>,
}

impl Ids {
    pub(crate) fn unique(&mut self, id: String) -> String {
        if self.given.insert(id.clone()) {
            return id;
        }
        let n = self.twins.entry(id.clone()).or_insert(1);
        loop {
            *n += 1;
            let other = format!("{id}#{n}");
            if self.given.insert(other.clone()) {
                return other;
            }
        }
    }
}

/// How many folders a session can be inside of, and how long all their
/// names together, in bytes.
pub(crate) const MAX_FOLDERS: usize = 64;
pub(crate) const MAX_FOLDER_PATH: usize = 1024;

/// How many of these folders, from the top, a session keeps. Each session
/// has the names of all of its own, so one of megabytes, which nobody has,
/// would be there as many times as sessions are in it.
pub(crate) fn folders_kept(path: &[impl AsRef<str>]) -> usize {
    let mut long = 0;
    path.iter()
        .take(MAX_FOLDERS)
        .take_while(|f| {
            long += f.as_ref().len() + 1;
            long <= MAX_FOLDER_PATH
        })
        .count()
}

/// Says that a folder was left out, and what is in it is in the one above;
/// by how its name starts.
pub(crate) fn folder_left_out(name: &str) -> Warning {
    const SHOWN: usize = 40;
    let mut short: String = name.chars().take(SHOWN).collect();
    if name.chars().nth(SHOWN).is_some() {
        short.push('…');
    }
    Warning::named(
        &short,
        WarningKind::BadValue {
            field: "folder".into(),
            value: short.clone(),
        },
    )
}

/// What an item of a program is told from the others by; see [`names`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Names<'a> {
    /// What decides.
    pub own: &'a str,
    /// What it also goes by, for where the other is not known.
    pub local: Option<&'a str>,
}

/// The names in the id of an item of `program`. Termius's are
/// `id:…|local:…`: its server's number, which only comes once the item is
/// synced, and this computer's, which another install gives to another
/// item. So the first one decides, and the second counts when either side
/// has nothing else.
pub fn names(program: Program, id: &str) -> Names<'_> {
    match id.split_once('|') {
        Some((own, local)) if program == Program::Termius => Names {
            own,
            local: Some(local),
        },
        _ => Names {
            own: id,
            local: None,
        },
    }
}

impl Warning {
    /// About a host or a group, or a tunnel of that host.
    pub fn about(item: &str, subject: &str, kind: WarningKind) -> Self {
        Self {
            item: Some(item.to_owned()),
            subject: Some(subject.to_owned()),
            kind,
        }
    }

    /// About something with a name that is neither.
    pub fn named(subject: &str, kind: WarningKind) -> Self {
        Self {
            item: None,
            subject: Some(subject.to_owned()),
            kind,
        }
    }

    pub fn general(kind: WarningKind) -> Self {
        Self {
            item: None,
            subject: None,
            kind,
        }
    }
}

impl Bundle {
    /// Says how many of a folder's files could not be read, now that it is
    /// known to be of sessions.
    pub(crate) fn unread_files(&mut self, count: usize) {
        if count > 0 {
            self.warnings
                .push(Warning::general(WarningKind::Unreadable {
                    count,
                    why: "session files".into(),
                }));
        }
    }

    /// Settles what the vault would refuse, whatever the importer: the
    /// import is all or nothing, and one bad item must not stop the rest.
    /// A host without an address stays in the preview as one that cannot
    /// come; a tunnel that leads nowhere is left out and said, as are a
    /// jump through itself or through a host without an address; groups
    /// that contain each other come apart; what has no name gets one.
    pub fn normalize(&mut self) {
        let blank = |s: &str| s.trim().is_empty();
        let mut said = Vec::new();
        // One id is one group, the first of them: its hosts and groups say
        // no more than the id.
        let mut groups = HashSet::new();
        self.groups.retain(|g| groups.insert(g.id.clone()));
        for g in &mut self.groups {
            if blank(&g.name) {
                g.name = if blank(&g.id) { "?" } else { &g.id }.to_owned();
            }
        }
        for n in cycles(&self.groups) {
            let g = &mut self.groups[n];
            g.parent = None;
            said.push(Warning::about(&g.id, &g.name, WarningKind::GroupCycle));
        }
        for i in &mut self.identities {
            if blank(&i.label) {
                let user = i.user.clone().filter(|u| !blank(u));
                i.label = user.unwrap_or_else(|| i.id.clone());
            }
        }
        // The importers give each its own id; this is for a bundle made
        // elsewhere.
        let mut ids = Ids::default();
        for h in &mut self.hosts {
            if blank(&h.label) {
                h.label = if blank(&h.address) { &h.id } else { &h.address }.clone();
            }
            if blank(&h.address) && h.unsupported.is_none() {
                h.unsupported = Some(NO_ADDRESS.into());
            }
            h.id = ids.unique(std::mem::take(&mut h.id));
        }

        // Label and whether it can be reached, by id.
        let hosts: HashMap<String, (String, bool)> = self
            .hosts
            .iter()
            .map(|h| (h.id.clone(), (h.label.clone(), !blank(&h.address))))
            .collect();
        for h in &mut self.hosts {
            let comes = h.unsupported.is_none();
            let mut missing = Vec::new();
            h.jumps.retain(|j| {
                let JumpRef::Host(to) = j else { return true };
                match hosts.get(to) {
                    _ if *to == h.id => missing.push(Missing::JumpItself),
                    Some((label, false)) => missing.push(Missing::JumpThrough(label.clone())),
                    _ => return true,
                }
                false
            });
            if comes {
                said.extend(
                    missing
                        .into_iter()
                        .map(|m| Warning::about(&h.id, &h.label, WarningKind::Unsupported(m))),
                );
            }
        }
        self.tunnels.retain(|t| {
            let whole = t.is_whole();
            if !whole {
                let kind = WarningKind::BrokenTunnel;
                said.push(match hosts.get(&t.host) {
                    Some((label, _)) => Warning::about(&t.host, &t.name(label), kind),
                    None => Warning::named(&t.name(&t.host), kind),
                });
            }
            whole
        });
        let snippets = self.snippets.len();
        self.snippets.retain(|s| !blank(&s.script));
        for s in &mut self.snippets {
            if blank(&s.label) {
                let line = s.script.lines().find(|l| !blank(l)).unwrap_or_default();
                s.label = line.trim().to_owned();
            }
        }
        let empty = snippets - self.snippets.len();
        if empty > 0 {
            said.push(Warning::general(WarningKind::Unreadable {
                count: empty,
                why: "snippets without a script".into(),
            }));
        }
        self.warnings.extend(said);
    }

    /// Leaves out what another program's file could turn against you, and
    /// says so, as with a `ProxyCommand`: the agent forwarded to a server
    /// (whoever runs it signs with your keys while you are connected) and
    /// tunnels open to the network (anyone there goes through them). The
    /// file's word is not enough for either or for automatic tunnel
    /// startup; whoever trusts it sets them
    /// by hand. An agent turned off on purpose stays off.
    pub fn hold_back(&mut self) {
        let mut said = Vec::new();
        for g in &mut self.groups {
            if g.settings.agent_forward == Some(true) {
                g.settings.agent_forward = None;
                said.push(Warning::about(&g.id, &g.name, WarningKind::AgentForward));
            }
        }
        for h in &mut self.hosts {
            if h.settings.agent_forward == Some(true) {
                h.settings.agent_forward = None;
                // One that does not come in needs no word.
                if h.unsupported.is_none() {
                    said.push(Warning::about(&h.id, &h.label, WarningKind::AgentForward));
                }
            }
        }
        let labels: HashMap<&str, &str> = self
            .hosts
            .iter()
            .map(|h| (h.id.as_str(), h.label.as_str()))
            .collect();
        for t in &mut self.tunnels {
            let host = labels.get(t.host.as_str()).copied();
            let host = host.unwrap_or(&t.host).to_owned();
            said.extend(t.hold_back(&host));
        }
        self.warnings.extend(said);
    }
}

/// The first group of every cycle, in the file's order: without its parent,
/// each group hangs from one at the top. A parent that is not there is no
/// cycle: whoever paints or saves the groups takes that one for a top one.
fn cycles(groups: &[Group]) -> Vec<usize> {
    #[derive(Clone, Copy, PartialEq)]
    enum Seen {
        No,
        /// On the walk from this group.
        From(usize),
    }
    let by_id: HashMap<&str, usize> = groups
        .iter()
        .enumerate()
        .map(|(n, g)| (g.id.as_str(), n))
        .collect();
    let parent = |n: usize| by_id.get(groups[n].parent.as_deref()?).copied();
    let mut seen = vec![Seen::No; groups.len()];
    let mut found = Vec::new();
    for start in 0..groups.len() {
        let mut at = Some(start);
        while let Some(n) = at.filter(|&n| seen[n] == Seen::No) {
            seen[n] = Seen::From(start);
            at = parent(n);
        }
        // Where this walk crosses itself; an earlier walk ended well.
        let Some(again) = at.filter(|&n| seen[n] == Seen::From(start)) else {
            continue;
        };
        let mut first = again;
        let mut n = parent(again);
        while let Some(next) = n.filter(|&n| n != again) {
            first = first.min(next);
            n = parent(next);
        }
        found.push(first);
    }
    found
}

/// Whether a tunnel listening at `address` is for this computer alone, as
/// the tunnels read it: no address, `localhost` or a loopback one.
fn loopback(address: &str) -> bool {
    let a = address.trim().trim_start_matches('[').trim_end_matches(']');
    a.is_empty()
        || a.eq_ignore_ascii_case("localhost")
        || a.parse::<std::net::IpAddr>()
            .is_ok_and(|ip| ip.is_loopback())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn host(id: &str, forward: Option<bool>) -> Host {
        let mut h = Host {
            id: id.into(),
            label: id.into(),
            address: format!("{id}.example.com"),
            ..Host::default()
        };
        h.settings.agent_forward = forward;
        h
    }

    fn tunnel(label: &str, listen: Option<&str>) -> Tunnel {
        Tunnel {
            host: "web".into(),
            label: label.into(),
            kind: ForwardKind::Local,
            listen_address: listen.map(Into::into),
            listen_port: 8080,
            dest_host: Some("db".into()),
            dest_port: Some(5432),
            autostart: true,
        }
    }

    /// Vaults keep these ids: another order or another suffix would bring
    /// every twin in again.
    #[test]
    fn a_repeated_id_is_numbered() {
        let mut ids = Ids::default();
        let given: Vec<_> = ["web", "db", "web", "web#2", "web", "web#2", "db"]
            .into_iter()
            .map(|id| ids.unique(id.into()))
            .collect();
        assert_eq!(
            given,
            ["web", "db", "web#2", "web#2#2", "web#3", "web#2#3", "db#2"]
        );
    }

    #[test]
    fn imported_tunnels_never_start_on_the_files_authority() {
        let mut b = Bundle {
            hosts: vec![host("web", None)],
            tunnels: [
                ForwardKind::Local,
                ForwardKind::Remote,
                ForwardKind::Dynamic,
            ]
            .into_iter()
            .map(|kind| Tunnel {
                kind,
                ..tunnel("database", Some("127.0.0.1"))
            })
            .collect(),
            ..Bundle::default()
        };
        b.hold_back();
        assert!(b.tunnels.iter().all(|t| !t.autostart));
        assert!(
            b.tunnels
                .iter()
                .all(|t| t.listen_address.as_deref() == Some("127.0.0.1"))
        );
        let once = b.clone();
        b.hold_back();
        assert_eq!(b, once, "filtering twice must not duplicate warnings");
    }

    /// DT-101: what the vault would refuse is settled before it gets
    /// there, and said.
    #[test]
    fn what_cannot_be_saved_is_marked_named_or_left_out() {
        let mut nowhere = host("sin dirección", None);
        nowhere.address = "  ".into();
        let mut rdp = host("rdp", None);
        rdp.address = String::new();
        rdp.unsupported = Some("rdp".into());
        let mut unnamed = host("10", None);
        unnamed.label = " ".into();
        let mut web = host("web", None);
        web.jumps = vec![
            JumpRef::Host("web".into()),
            JumpRef::Host("sin dirección".into()),
            JumpRef::Host("bastion".into()),
        ];
        let mut twin = host("web", None);
        twin.address = "web-2.example.com".into();
        let leading = |label: &str, host: Option<&str>, port: Option<u16>| Tunnel {
            dest_host: host.map(Into::into),
            dest_port: port,
            ..tunnel(label, None)
        };
        let mut b = Bundle {
            groups: vec![Group {
                id: "Servidores/".into(),
                ..Group::default()
            }],
            hosts: vec![nowhere, rdp, unnamed, web, twin, host("bastion", None)],
            identities: vec![Identity {
                id: "i1".into(),
                user: Some("deploy".into()),
                ..Identity::default()
            }],
            tunnels: vec![
                leading("entero", Some("db"), Some(5432)),
                leading("sin destino", None, None),
                leading("", Some(" "), Some(5432)),
                leading("sin puerto", Some("db"), None),
                leading("a cero", Some("db"), Some(0)),
                Tunnel {
                    listen_port: 0,
                    ..leading("en cero", Some("db"), Some(5432))
                },
                Tunnel {
                    kind: ForwardKind::Dynamic,
                    ..leading("socks", None, None)
                },
            ],
            snippets: vec![
                Snippet {
                    id: "s1".into(),
                    label: String::new(),
                    script: "\n  uptime\nwho".into(),
                },
                Snippet {
                    id: "s2".into(),
                    label: "vacío".into(),
                    script: "\n".into(),
                },
            ],
            ..Bundle::default()
        };
        b.normalize();

        let hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.id.as_str(), h.label.as_str(), h.unsupported.as_deref()))
            .collect();
        assert_eq!(
            hosts,
            [
                ("sin dirección", "sin dirección", Some(NO_ADDRESS)),
                ("rdp", "rdp", Some("rdp")),
                ("10", "10.example.com", None),
                ("web", "web", None),
                ("web#2", "web", None),
                ("bastion", "bastion", None),
            ]
        );
        assert_eq!(b.hosts[3].jumps, [JumpRef::Host("bastion".into())]);
        assert_eq!(b.groups[0].name, "Servidores/");
        assert_eq!(b.identities[0].label, "deploy");
        let tunnels: Vec<_> = b.tunnels.iter().map(|t| t.label.as_str()).collect();
        assert_eq!(tunnels, ["entero", "socks"]);
        assert_eq!(b.snippets.len(), 1);
        assert_eq!(b.snippets[0].label, "uptime");

        // A tunnel's belongs to its host.
        let about = |who: &str, kind: WarningKind| Warning::about("web", who, kind);
        assert_eq!(
            b.warnings,
            [
                about("web", WarningKind::Unsupported(Missing::JumpItself)),
                about(
                    "web",
                    WarningKind::Unsupported(Missing::JumpThrough("sin dirección".into()))
                ),
                about("sin destino", WarningKind::BrokenTunnel),
                about("web :8080", WarningKind::BrokenTunnel),
                about("sin puerto", WarningKind::BrokenTunnel),
                about("a cero", WarningKind::BrokenTunnel),
                about("en cero", WarningKind::BrokenTunnel),
                Warning::general(WarningKind::Unreadable {
                    count: 1,
                    why: "snippets without a script".into()
                }),
            ]
        );
        let once = b.clone();
        b.normalize();
        assert_eq!(b, once, "settled once, nothing more to say");
    }

    #[test]
    fn a_repeated_group_is_the_first() {
        let group = |id: &str, name: &str| Group {
            id: id.into(),
            name: name.into(),
            ..Group::default()
        };
        let mut b = Bundle {
            groups: vec![group("g", "One"), group("h", "Two"), group("g", "Three")],
            ..Bundle::default()
        };
        b.normalize();
        let names: Vec<_> = b.groups.iter().map(|g| g.name.as_str()).collect();
        assert_eq!(names, ["One", "Two"]);
    }

    /// They would hang from no group at the top, and so never be seen.
    #[test]
    fn groups_in_a_cycle_come_apart() {
        let group = |id: &str, parent: Option<&str>| Group {
            id: id.into(),
            name: id.to_uppercase(),
            parent: parent.map(Into::into),
            ..Group::default()
        };
        let mut b = Bundle {
            groups: vec![
                group("tail", Some("c")),
                group("end", Some("tail")),
                group("b", Some("c")),
                group("a", Some("b")),
                group("c", Some("a")),
                group("alone", Some("alone")),
                group("top", None),
                group("child", Some("top")),
                group("orphan", Some("gone")),
            ],
            ..Bundle::default()
        };
        b.normalize();
        let parents: Vec<_> = b
            .groups
            .iter()
            .map(|g| (g.id.as_str(), g.parent.as_deref()))
            .collect();
        assert_eq!(
            parents,
            [
                ("tail", Some("c")),
                ("end", Some("tail")),
                ("b", None),
                ("a", Some("b")),
                ("c", Some("a")),
                ("alone", None),
                ("top", None),
                ("child", Some("top")),
                ("orphan", Some("gone")),
            ]
        );
        assert_eq!(
            b.warnings,
            [
                Warning::about("b", "B", WarningKind::GroupCycle),
                Warning::about("alone", "ALONE", WarningKind::GroupCycle),
            ]
        );
        let once = b.clone();
        b.normalize();
        assert_eq!(b, once);
    }

    /// AM-8: a file that points a host at a server with your agent, or
    /// opens a tunnel to the network, brings neither.
    #[test]
    fn the_agent_and_open_tunnels_are_held_back_and_said() {
        let mut group = Group {
            id: "g".into(),
            name: "Producción".into(),
            ..Group::default()
        };
        group.settings.agent_forward = Some(true);
        let mut telnet = host("switch", Some(true));
        telnet.unsupported = Some("telnet".into());
        let mut b = Bundle {
            groups: vec![group],
            hosts: vec![
                host("web", Some(true)),
                host("off", Some(false)),
                host("plain", None),
                telnet,
            ],
            tunnels: vec![
                tunnel("abierto", Some("0.0.0.0")),
                tunnel("", Some("*")),
                tunnel("v6", Some("[::]")),
                tunnel("local", Some("127.0.0.1")),
                tunnel("local6", Some("[::1]")),
                tunnel("nombre", Some("localhost")),
                tunnel("vacío", Some(" ")),
                tunnel("ninguno", None),
            ],
            ..Bundle::default()
        };
        // This case isolates the network bind and agent policy.
        for t in &mut b.tunnels {
            t.autostart = false;
        }
        b.hold_back();

        assert_eq!(b.groups[0].settings.agent_forward, None);
        let forwards: Vec<_> = b.hosts.iter().map(|h| h.settings.agent_forward).collect();
        assert_eq!(forwards, [None, Some(false), None, None]);
        let open: Vec<_> = b
            .tunnels
            .iter()
            .map(|t| t.listen_address.as_deref())
            .collect();
        assert_eq!(
            open,
            [
                None,
                None,
                None,
                Some("127.0.0.1"),
                Some("[::1]"),
                Some("localhost"),
                Some(" "),
                None
            ]
        );
        assert_eq!(
            b.warnings,
            [
                Warning::about("g", "Producción", WarningKind::AgentForward),
                Warning::about("web", "web", WarningKind::AgentForward),
                Warning::about("web", "abierto", WarningKind::OpenTunnel("0.0.0.0".into())),
                Warning::about("web", "web :8080", WarningKind::OpenTunnel("*".into())),
                Warning::about("web", "v6", WarningKind::OpenTunnel("[::]".into())),
            ]
        );
    }
}
