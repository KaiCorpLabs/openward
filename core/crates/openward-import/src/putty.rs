//! PuTTY's and KiTTY's saved sessions.
//!
//! On Windows they live in the registry (`HKCU\Software\SimonTatham\PuTTY
//! \Sessions`, or `9bis.com\KiTTY` for KiTTY), and people bring them as a
//! `.reg` file from `reg export` or regedit: UTF-16 text, one section per
//! session. PuTTY on Linux or macOS keeps one file per session in
//! `~/.putty/sessions` (or `~/.config/putty/sessions`), `Key=Value` lines;
//! portable KiTTY keeps `Sessions/` files with `Key\value\` lines.
//!
//! SSH, Telnet and serial sessions come in. PuTTY has no groups; KiTTY's
//! folders are. A jump through "SSH proxy" names another saved session or
//! an address. Port forwards come as tunnels that wait to be started, not
//! opened on connect as in PuTTY.

use std::collections::hash_map::Entry;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::io;
use std::ops::Range;
use std::path::Path;

use openward_proto::{
    Agent, Backspace, FlowControl, ForwardKind, Parity, Protocol, Proxy, ProxyServer, SerialLine,
    Settings,
};

use crate::bundle::{
    Bundle, Group, Host, Ids, JumpRef, KeyRef, Missing, Program, Tunnel, Warning, WarningKind,
};
use crate::text;

#[derive(Clone, Debug, PartialEq)]
enum Val {
    Text(String),
    Number(u32),
}

impl Val {
    fn text(&self) -> String {
        match self {
            Val::Text(s) => s.clone(),
            Val::Number(n) => n.to_string(),
        }
    }

    fn number(&self) -> Option<u32> {
        match self {
            Val::Number(n) => Some(*n),
            Val::Text(s) => s.trim().parse().ok(),
        }
    }
}

type Session = BTreeMap<String, Val>;

struct Found {
    name: String,
    /// The folders it is in, KiTTY's: outermost first.
    folder: Vec<String>,
    values: Session,
}

/// Whether a `.reg` file holds PuTTY's or KiTTY's sessions.
pub fn sniff_reg(text: &str) -> Option<Program> {
    let head = text.trim_start_matches('\u{feff}').trim_start();
    if !(head.starts_with("Windows Registry Editor") || head.starts_with("REGEDIT4")) {
        return None;
    }
    let lower = text.to_ascii_lowercase();
    if lower.contains("\\9bis.com\\kitty\\sessions\\") {
        Some(Program::Kitty)
    } else if lower.contains("\\simontatham\\putty\\sessions\\") {
        Some(Program::Putty)
    } else {
        None
    }
}

/// Sessions from a `.reg` export.
pub fn from_reg(bytes: &[u8]) -> Result<(Program, Bundle), String> {
    let text = text::decode(bytes);
    let program = sniff_reg(&text).ok_or("not a PuTTY or KiTTY registry export")?;
    let mut sessions: Vec<Found> = Vec::new();
    let mut current: Option<usize> = None;
    let mut lines = text.lines().peekable();
    while let Some(line) = lines.next() {
        let mut line = line.trim_end_matches('\r').to_owned();
        // A long value goes on over lines ending in `\`.
        while line.ends_with('\\') && !line.starts_with('[') {
            line.pop();
            match lines.next() {
                Some(next) => line.push_str(next.trim()),
                None => break,
            }
        }
        let line = line.trim();
        if let Some(section) = line.strip_prefix('[').and_then(|l| l.strip_suffix(']')) {
            current = None;
            if section.starts_with('-') {
                continue;
            }
            let lower = section.to_ascii_lowercase();
            if let Some(at) = lower.find("\\sessions\\") {
                let escaped = &section[at + "\\sessions\\".len()..];
                if !escaped.contains('\\') {
                    sessions.push(Found {
                        name: unescape(escaped),
                        folder: Vec::new(),
                        values: Session::new(),
                    });
                    current = Some(sessions.len() - 1);
                }
            }
            continue;
        }
        let (Some(i), Some(rest)) = (current, line.strip_prefix('"')) else {
            continue;
        };
        let Some((name, value)) = rest.split_once("\"=") else {
            continue;
        };
        let value = if let Some(hex) = value.strip_prefix("dword:") {
            match u32::from_str_radix(hex.trim(), 16) {
                Ok(n) => Val::Number(n),
                Err(_) => continue,
            }
        } else if let Some(s) = value.strip_prefix('"').and_then(|v| v.strip_suffix('"')) {
            Val::Text(
                s.replace("\\\\", "\u{0}")
                    .replace("\\\"", "\"")
                    .replace('\u{0}', "\\"),
            )
        } else {
            continue;
        };
        sessions[i].values.insert(name.to_owned(), value);
    }
    Ok((program, bundle(sessions)))
}

/// Sessions from a folder: PuTTY's `sessions` (Unix), or KiTTY's portable
/// `Sessions`, whose subfolders become groups. None if no file in it is
/// one.
pub fn from_dir(dir: &Path) -> io::Result<Option<(Program, Bundle)>> {
    let mut walk = Walk::default();
    walk.dir(dir, &mut Vec::new())?;
    if walk.found.is_empty() {
        return Ok(None);
    }
    let program = if walk.kitty {
        Program::Kitty
    } else {
        Program::Putty
    };
    let mut out = bundle(walk.found);
    out.unread_files(walk.unread);
    Ok(Some((program, out)))
}

#[derive(Default)]
struct Walk {
    /// Entries of all the folders so far.
    seen: usize,
    found: Vec<Found>,
    /// Whether any session is written KiTTY's way.
    kitty: bool,
    /// Files and folders that could not be read.
    unread: usize,
}

impl Walk {
    fn dir(&mut self, dir: &Path, path: &mut Vec<String>) -> io::Result<()> {
        for entry in crate::files::entries(dir, &mut self.seen)? {
            let name = entry.name;
            if name.starts_with('.') {
                continue;
            }
            if entry.dir {
                if path.len() < crate::files::MAX_DEPTH {
                    path.push(unescape(&name));
                    if self.dir(&entry.path, path).is_err() {
                        self.unread += 1;
                    }
                    path.pop();
                }
                continue;
            }
            let bytes = match crate::files::read_session(&entry.path) {
                Ok(Some(bytes)) => bytes,
                Ok(None) => continue,
                Err(_) => {
                    self.unread += 1;
                    continue;
                }
            };
            let Some((values, kitty)) = parse_file(&text::decode(&bytes)) else {
                continue;
            };
            self.kitty |= kitty;
            self.found.push(Found {
                name: unescape(name.strip_suffix(".ktx").unwrap_or(&name)),
                folder: path.clone(),
                values,
            });
        }
        Ok(())
    }
}

/// A session's file, and whether it is written KiTTY's way. None if it has
/// neither an address nor a protocol: an empty one counts, a serial
/// session has no address.
fn parse_file(text: &str) -> Option<(Session, bool)> {
    const OWN: [&str; 2] = ["HostName", "Protocol"];
    let mut session = Session::new();
    let mut kitty = false;
    for line in text.lines() {
        let line = line.trim_end_matches('\r');
        // KiTTY: `Key\value\`, the value %-escaped.
        if let Some(rest) = line.strip_suffix('\\')
            && let Some((k, v)) = rest.split_once('\\')
        {
            kitty |= OWN.contains(&k);
            session.insert(k.to_owned(), Val::Text(unescape(v)));
        } else if let Some((k, v)) = line.split_once('=') {
            session.insert(k.to_owned(), Val::Text(v.to_owned()));
        }
    }
    OWN.iter()
        .any(|k| session.contains_key(*k))
        .then_some((session, kitty))
}

/// `%XX` escapes, as PuTTY writes session names (and KiTTY values).
fn unescape(s: &str) -> String {
    text::percent_decode(s)
}

fn bundle(mut sessions: Vec<Found>) -> Bundle {
    let mut out = Bundle::default();
    sessions.retain(|s| s.name != "Default Settings");
    // Groups from KiTTY's folders, nested by path.
    let mut groups: HashSet<String> = HashSet::new();
    for Found { folder, .. } in &sessions {
        for depth in 1..=folder.len() {
            let id = folder[..depth].join("/");
            if groups.insert(id.clone()) {
                out.groups.push(Group {
                    id,
                    name: folder[depth - 1].clone(),
                    parent: (depth > 1).then(|| folder[..depth - 1].join("/")),
                    ..Group::default()
                });
            }
        }
    }
    // A name is only unique in its folder, so it goes with it in the id.
    let mut ids = Ids::default();
    let ids: Vec<String> = sessions
        .iter()
        .map(|s| {
            let mut path = s.folder.clone();
            path.push(s.name.clone());
            ids.unique(path.join("/"))
        })
        .collect();
    // The sessions of each name, to find the one a jump means.
    let mut named: HashMap<String, Vec<usize>> = HashMap::new();
    for (n, s) in sessions.iter().enumerate() {
        named.entry(s.name.clone()).or_default().push(n);
    }
    let folders: Vec<Vec<String>> = sessions.iter().map(|s| s.folder.clone()).collect();
    // The first host of each name in each folder, and its tunnels.
    let mut made: HashMap<(String, String), (usize, Range<usize>)> = HashMap::new();
    for (n, found) in sessions.into_iter().enumerate() {
        let (id, name, s) = (ids[n].clone(), found.name, found.values);
        let mut warnings = Vec::new();
        let mut tunnels = Vec::new();
        let get = |k: &str| s.get(k);
        let text = |k: &str| get(k).map(Val::text).filter(|t| !t.is_empty());
        let num = |k: &str| get(k).and_then(Val::number);
        let flag = |k: &str| num(k).map(|n| n != 0);

        let protocol = text("Protocol").unwrap_or_else(|| "ssh".into());
        let mut host = text("HostName").unwrap_or_default();
        let mut user = text("UserName").filter(|_| flag("UserNameFromEnvironment") != Some(true));
        // `user@host` in the address: that user goes first, as in PuTTY.
        if let Some((u, h)) = host.rsplit_once('@') {
            if !u.is_empty() {
                user = Some(u.to_owned());
            }
            host = h.to_owned();
        }
        let mut settings = Settings {
            user,
            ..Settings::default()
        };
        match num("PortNumber") {
            Some(22) | None => {}
            Some(p) => match u16::try_from(p) {
                Ok(p) if p > 0 => settings.port = Some(p),
                _ => warnings.push(WarningKind::BadValue {
                    field: "PortNumber".into(),
                    value: p.to_string(),
                }),
            },
        }
        let keys: Vec<KeyRef> = text("PublicKeyFile")
            .map(KeyRef::Path)
            .into_iter()
            .collect();
        match protocol.as_str() {
            "telnet" => settings.protocol = Some(Protocol::Telnet),
            // The port is the host's address; its settings are PuTTY's own
            // numbers.
            "serial" => {
                settings.protocol = Some(Protocol::Serial);
                settings.port = None;
                host = text("SerialLine").unwrap_or_default();
                let mut odd = |field: &str, value: Option<u32>| {
                    warnings.push(WarningKind::BadValue {
                        field: field.into(),
                        value: value.map(|v| v.to_string()).unwrap_or_default(),
                    });
                };
                let mut line = SerialLine::default();
                if let Some(baud) = num("SerialSpeed").filter(|&b| b > 0) {
                    line.baud = baud;
                }
                match num("SerialDataBits") {
                    Some(b @ 5..=8) => line.data_bits = b as u8,
                    None => {}
                    other => odd("SerialDataBits", other),
                }
                // In halves: 2 is one, 4 is two; 3 (one and a half) is not
                // to be had here.
                match num("SerialStopHalfbits") {
                    Some(2) | None => {}
                    Some(4) => line.stop_bits = 2,
                    other => odd("SerialStopHalfbits", other),
                }
                match num("SerialParity") {
                    Some(0) | None => {}
                    Some(1) => line.parity = Parity::Odd,
                    Some(2) => line.parity = Parity::Even,
                    other => odd("SerialParity", other),
                }
                match num("SerialFlowControl") {
                    Some(0) => {}
                    // PuTTY's default.
                    Some(1) | None => line.flow = FlowControl::Software,
                    Some(2) => line.flow = FlowControl::Hardware,
                    other => odd("SerialFlowControl", other),
                }
                settings.serial = Some(line);
            }
            _ => {}
        }
        if let Some(cert) = text("DetachedCertificate") {
            settings.certificate_files = Some(vec![cert]);
        }
        // Its character set and Backspace, for old gear.
        settings.encoding = text("LineCodePage").and_then(|c| code_page(&c));
        if flag("BksIsDel") == Some(false) {
            settings.backspace = Some(Backspace::ControlH);
        }
        if flag("AgentFwd") == Some(true) {
            settings.agent_forward = Some(true);
        }
        if flag("TryAgent") == Some(false) {
            settings.agent = Some(Agent::Off);
        }
        if flag("X11Forward") == Some(true) {
            warnings.push(WarningKind::Unsupported(Missing::X11));
        }
        if text("RemoteCommand").is_some() {
            warnings.push(WarningKind::StartupCommand);
        }
        let password = text("ProxyPassword").is_some() || text("Password").is_some();

        // Proxies, and jumps through "SSH proxy".
        let mut jumps = Vec::new();
        let proxy_host = text("ProxyHost");
        let proxy_port = num("ProxyPort").and_then(|p| u16::try_from(p).ok());
        let proxy_user = text("ProxyUsername");
        let server = || {
            proxy_host.clone().map(|host| ProxyServer {
                host,
                port: proxy_port.unwrap_or(1080),
                user: proxy_user.clone(),
                extra: Default::default(),
            })
        };
        let method = match (num("ProxyMethod"), num("ProxyType")) {
            (Some(m), _) => m,
            // Before 0.77: 1 HTTP, 2 SOCKS (4 or 5), 3 telnet, 4 command.
            (None, Some(1)) => 3,
            (None, Some(2)) if num("ProxySOCKSVersion") == Some(4) => 1,
            (None, Some(2)) => 2,
            (None, Some(3)) => 4,
            (None, Some(4)) => 5,
            _ => 0,
        };
        match method {
            0 => {}
            2 => settings.proxy = server().map(Proxy::Socks5),
            3 => settings.proxy = server().map(Proxy::Http),
            5 => {
                if let Some(cmd) = text("ProxyTelnetCommand") {
                    warnings.push(WarningKind::ProxyCommand(
                        cmd.replace("%host", "%h").replace("%port", "%p"),
                    ));
                }
            }
            6..=8 => {
                if let Some(target) = proxy_host.clone() {
                    // By its name: the one in this same folder first.
                    let saved = named.get(&target).and_then(|all| {
                        let near = all.iter().find(|&&m| folders[m] == found.folder);
                        near.or(all.first())
                    });
                    jumps.push(match saved {
                        Some(&m) => JumpRef::Host(ids[m].clone()),
                        None => JumpRef::Address {
                            host: target,
                            user: proxy_user.clone(),
                            port: proxy_port.filter(|p| *p != 22),
                        },
                    });
                }
            }
            1 => warnings.push(WarningKind::Unsupported(Missing::Socks4Proxy)),
            _ => warnings.push(WarningKind::Unsupported(Missing::TelnetProxy)),
        }

        if let Some(spec) = text("PortForwardings") {
            let all_local = flag("LocalPortAcceptAll") == Some(true);
            let all_remote = flag("RemotePortAcceptAll") == Some(true);
            for entry in port_forwardings(&spec) {
                let Some(mut t) = port_forwarding(&entry, &id) else {
                    warnings.push(WarningKind::BadValue {
                        field: "PortForwardings".into(),
                        value: entry,
                    });
                    continue;
                };
                if t.listen_address.is_none()
                    && ((t.kind == ForwardKind::Remote && all_remote)
                        || (t.kind != ForwardKind::Remote && all_local))
                {
                    t.listen_address = Some("0.0.0.0".into());
                }
                tunnels.push(t);
            }
        }

        // KiTTY also names a session's folder in a value.
        let group = if found.folder.is_empty() {
            text("Folder").filter(|f| f != "Default")
        } else {
            Some(found.folder.join("/"))
        };
        if let Some(id) = &group
            && groups.insert(id.clone())
        {
            out.groups.push(Group {
                id: id.clone(),
                name: id.clone(),
                ..Group::default()
            });
        }
        let host = Host {
            // Its name alone was its id once, whatever its folder. Of two
            // with that name, there is no telling which it was.
            former: (!found.folder.is_empty() && named[&name].len() == 1).then(|| name.clone()),
            id,
            label: name.clone(),
            address: host,
            group,
            settings,
            keys,
            jumps,
            unsupported: (!matches!(protocol.as_str(), "ssh" | "telnet" | "serial"))
                .then_some(protocol),
            ..Host::default()
        };
        // An export of the registry may hold PuTTY's sessions and the copy
        // KiTTY makes of them, with values of its own: what they say of the
        // host tells whether they are one.
        match made.entry((found.folder.join("/"), name.clone())) {
            Entry::Occupied(e) => {
                let (first, its) = e.get();
                let first = &mut out.hosts[*first];
                if same_host(first, &host) && same_tunnels(&out.tunnels[its.clone()], &tunnels) {
                    if first.group.is_none() {
                        first.group = host.group;
                    }
                    continue;
                }
            }
            Entry::Vacant(e) => {
                let start = out.tunnels.len();
                e.insert((out.hosts.len(), start..start + tunnels.len()));
            }
        }
        out.passwords += usize::from(password);
        out.warnings.extend(
            warnings
                .into_iter()
                .map(|w| Warning::about(&host.id, &host.label, w)),
        );
        out.tunnels.extend(tunnels);
        out.hosts.push(host);
    }
    out
}

/// Whether two sessions of one name are the same, wherever they are kept.
fn same_host(a: &Host, b: &Host) -> bool {
    let bare = |h: &Host| Host {
        id: String::new(),
        group: None,
        ..h.clone()
    };
    bare(a) == bare(b)
}

fn same_tunnels(a: &[Tunnel], b: &[Tunnel]) -> bool {
    a.len() == b.len()
        && a.iter().zip(b).all(|(a, b)| {
            *a == Tunnel {
                host: a.host.clone(),
                ..b.clone()
            }
        })
}

/// The entries of `PortForwardings`, separated by commas. `\` escapes `=`,
/// `,` and itself.
fn port_forwardings(spec: &str) -> Vec<String> {
    let mut items = Vec::new();
    let mut current = String::new();
    let mut chars = spec.chars();
    while let Some(c) = chars.next() {
        match c {
            '\\' => {
                if let Some(n) = chars.next() {
                    current.push(n);
                }
            }
            ',' => items.push(std::mem::take(&mut current)),
            _ => current.push(c),
        }
    }
    items.push(current);
    items.retain(|i| !i.trim().is_empty());
    items
}

/// `L8080=localhost:80`, `4L127.0.0.1:5432=db:5432`, `R2222=localhost:22`
/// or `D1080=`: an optional `4`/`6`, the kind, the listening
/// `[address:]port`, and for local and remote ones where to. None if it is
/// not that: a port by its service's name, say.
fn port_forwarding(entry: &str, host: &str) -> Option<Tunnel> {
    let (key, value) = entry.split_once('=').unwrap_or((entry, ""));
    let key = key.trim_start_matches(['4', '6']);
    let mut k = key.chars();
    let kind = match k.next()? {
        'L' => ForwardKind::Local,
        'R' => ForwardKind::Remote,
        'D' => ForwardKind::Dynamic,
        _ => return None,
    };
    let source = k.as_str();
    let (listen_address, port) = match source.rsplit_once(':') {
        Some((a, p)) => (Some(a.trim_matches(['[', ']']).to_owned()), p),
        None => (None, source),
    };
    let listen_port = port.parse().ok()?;
    let (dest_host, dest_port) = if kind == ForwardKind::Dynamic {
        (None, None)
    } else {
        let (h, p) = value.rsplit_once(':')?;
        (
            Some(h.trim_matches(['[', ']']).to_owned()),
            Some(p.parse().ok()?),
        )
    };
    Some(Tunnel {
        host: host.to_owned(),
        label: String::new(),
        kind,
        listen_address,
        listen_port,
        dest_host,
        dest_port,
        autostart: true,
    })
}

/// PuTTY's name for a character set (`ISO-8859-1:1998 (Latin-1, West
/// Europe)`, `Win1252 (Western)`, `CP437`) as `encoding_rs` labels them;
/// none for UTF-8, the default, and for "Use font encoding".
fn code_page(name: &str) -> Option<String> {
    let token = name
        .split([':', '('])
        .next()
        .unwrap_or_default()
        .trim()
        .to_lowercase();
    let label = if let Some(n) = token.strip_prefix("win") {
        format!("windows-{n}")
    } else if token == "mac roman" {
        "macintosh".into()
    } else {
        token
    };
    match label.as_str() {
        "" | "utf-8" | "use font encoding" => None,
        _ => Some(label),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    const REG: &str = r#"Windows Registry Editor Version 5.00

[HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Default%20Settings]
"Present"=dword:00000001
"HostName"=""

[HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\bastion]
"Present"=dword:00000001
"HostName"="bastion.example.com"
"Protocol"="ssh"
"PortNumber"=dword:00000016
"UserName"="ana"

[HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\prod%20web]
"HostName"="web01.example.com"
"Protocol"="ssh"
"PortNumber"=dword:00000801
"UserName"="deploy"
"PublicKeyFile"="C:\\Users\\ana\\.ssh\\deploy.ppk"
"AgentFwd"=dword:00000001
"ProxyMethod"=dword:00000006
"ProxyHost"="bastion"
"ProxyPort"=dword:00000016
"ProxyPassword"="no"
"PortForwardings"="L8080=localhost:80,4L127.0.0.1:5432=db.internal.example.com:5432,R2222=localhost:22,D1080="

[HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\switch]
"HostName"="10.0.9.2"
"Protocol"="telnet"
"PortNumber"=dword:00000017
"LineCodePage"="ISO-8859-1:1998 (Latin-1, West Europe)"
"BksIsDel"=dword:00000000

[HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\console]
"HostName"=""
"Protocol"="serial"
"SerialLine"="COM3"
"SerialSpeed"=dword:00002580
"SerialDataBits"=dword:00000008
"SerialStopHalfbits"=dword:00000002
"SerialParity"=dword:00000000
"SerialFlowControl"=dword:00000000

[HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\old]
"HostName"="10.0.9.3"
"Protocol"="rlogin"
"#;

    fn utf16(text: &str) -> Vec<u8> {
        let mut out = vec![0xff, 0xfe];
        out.extend(
            text.replace('\n', "\r\n")
                .encode_utf16()
                .flat_map(|u| u.to_le_bytes()),
        );
        out
    }

    #[test]
    fn code_pages_as_encoding_rs_labels() {
        assert_eq!(
            code_page("ISO-8859-15:1999 (Latin-9, \"euro\")").as_deref(),
            Some("iso-8859-15")
        );
        assert_eq!(
            code_page("Win1251 (Cyrillic)").as_deref(),
            Some("windows-1251")
        );
        assert_eq!(code_page("CP437").as_deref(), Some("cp437"));
        assert_eq!(code_page("UTF-8"), None);
        assert_eq!(code_page("Use font encoding"), None);
    }

    #[test]
    fn a_utf16_registry_export() {
        let (program, b) = from_reg(&utf16(REG)).unwrap();
        assert_eq!(program, Program::Putty);
        let labels: Vec<&str> = b.hosts.iter().map(|h| h.label.as_str()).collect();
        assert_eq!(labels, ["bastion", "prod web", "switch", "console", "old"]);
        let web = &b.hosts[1];
        assert_eq!(web.address, "web01.example.com");
        assert_eq!(web.settings.port, Some(2049));
        assert_eq!(web.settings.user.as_deref(), Some("deploy"));
        assert_eq!(web.settings.agent_forward, Some(true));
        assert_eq!(
            web.keys,
            [KeyRef::Path(r"C:\Users\ana\.ssh\deploy.ppk".into())]
        );
        assert_eq!(web.jumps, [JumpRef::Host("bastion".into())]);
        assert_eq!(b.hosts[0].settings.port, None);
        let switch = &b.hosts[2];
        assert_eq!(switch.unsupported, None);
        assert_eq!(switch.settings.protocol, Some(Protocol::Telnet));
        assert_eq!(switch.settings.port, Some(23));
        assert_eq!(switch.settings.encoding.as_deref(), Some("iso-8859-1"));
        assert_eq!(switch.settings.backspace, Some(Backspace::ControlH));
        assert_eq!(web.settings.encoding, None);
        assert_eq!(web.settings.backspace, None);
        let console = &b.hosts[3];
        assert_eq!(console.unsupported, None);
        assert_eq!(console.address, "COM3");
        assert_eq!(console.settings.protocol, Some(Protocol::Serial));
        assert_eq!(console.settings.serial, Some(SerialLine::default()));
        assert_eq!(b.hosts[4].unsupported.as_deref(), Some("rlogin"));
        assert_eq!(b.passwords, 1);

        type Row<'a> = (
            ForwardKind,
            Option<&'a str>,
            u16,
            Option<&'a str>,
            Option<u16>,
        );
        let t: Vec<Row> = b
            .tunnels
            .iter()
            .map(|t| {
                (
                    t.kind,
                    t.listen_address.as_deref(),
                    t.listen_port,
                    t.dest_host.as_deref(),
                    t.dest_port,
                )
            })
            .collect();
        assert_eq!(
            t,
            [
                (ForwardKind::Local, None, 8080, Some("localhost"), Some(80)),
                (
                    ForwardKind::Local,
                    Some("127.0.0.1"),
                    5432,
                    Some("db.internal.example.com"),
                    Some(5432)
                ),
                (ForwardKind::Remote, None, 2222, Some("localhost"), Some(22)),
                (ForwardKind::Dynamic, None, 1080, None, None),
            ]
        );
        assert!(
            b.tunnels
                .iter()
                .all(|t| t.host == "prod web" && t.autostart)
        );
    }

    #[test]
    fn unix_session_files_and_kitty_folders() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("my%20box"),
            "HostName=box.example.com\nPortNumber=2222\nUserName=me\nPortForwardings=D1080\n",
        )
        .unwrap();
        fs::create_dir(dir.path().join("Prod")).unwrap();
        fs::write(
            dir.path().join("Prod/web"),
            "HostName\\web.example.com\\\nUserName\\deploy\\\nProtocol\\ssh\\\n",
        )
        .unwrap();
        let (program, b) = from_dir(dir.path()).unwrap().unwrap();
        assert_eq!(program, Program::Kitty);
        assert_eq!(b.groups.len(), 1);
        assert_eq!(b.groups[0].name, "Prod");
        let web = b.hosts.iter().find(|h| h.label == "web").unwrap();
        assert_eq!(web.group.as_deref(), Some("Prod"));
        assert_eq!(web.settings.user.as_deref(), Some("deploy"));
        let mine = b.hosts.iter().find(|h| h.label == "my box").unwrap();
        assert_eq!(mine.settings.port, Some(2222));
        assert_eq!(b.tunnels[0].kind, ForwardKind::Dynamic);
    }

    /// One session a line: `tree\name|key=value|…`.
    fn reg(sessions: &[&str]) -> Bundle {
        let mut out = String::from("Windows Registry Editor Version 5.00\n");
        for session in sessions {
            let mut parts = session.split('|');
            let path = parts.next().unwrap().replace('\\', "\\Sessions\\");
            out.push_str(&format!("\n[HKEY_CURRENT_USER\\Software\\{path}]\n"));
            for (k, v) in parts.map(|p| p.split_once('=').unwrap()) {
                out.push_str(&format!("\"{k}\"=\"{v}\"\n"));
            }
        }
        let out = out
            .replace("Software\\PuTTY", "Software\\SimonTatham\\PuTTY")
            .replace("Software\\KiTTY", "Software\\9bis.com\\KiTTY");
        from_reg(out.as_bytes()).unwrap().1
    }

    fn ids(b: &Bundle) -> Vec<(&str, &str)> {
        b.hosts
            .iter()
            .map(|h| (h.id.as_str(), h.address.as_str()))
            .collect()
    }

    #[test]
    fn twins_keep_their_own_tunnels() {
        let b = reg(&[
            "PuTTY\\web|HostName=a.example.com|PortForwardings=D1111",
            "KiTTY\\web|HostName=b.example.com|PortForwardings=D2222",
        ]);
        assert_eq!(
            ids(&b),
            [("web", "a.example.com"), ("web#2", "b.example.com")]
        );
        let tunnels: Vec<_> = b
            .tunnels
            .iter()
            .map(|t| (t.host.as_str(), t.listen_port))
            .collect();
        assert_eq!(tunnels, [("web", 1111), ("web#2", 2222)]);
    }

    /// KiTTY copies PuTTY's sessions to its own part of the registry, and
    /// adds values of its own.
    #[test]
    fn the_same_session_in_both_trees_is_one_host() {
        let b = reg(&[
            "PuTTY\\web|HostName=a.example.com|PortForwardings=D1111|X11Forward=1|Password=x",
            "PuTTY\\db|HostName=db.example.com",
            "KiTTY\\web|HostName=a.example.com|PortForwardings=D1111|X11Forward=1|Password=x|Folder=Prod|BCDelay=0",
            // The same but for where it leads: another host.
            "KiTTY\\db|HostName=db.example.com|PortForwardings=D1080",
        ]);
        assert_eq!(
            ids(&b),
            [
                ("web", "a.example.com"),
                ("db", "db.example.com"),
                ("db#2", "db.example.com")
            ]
        );
        assert_eq!(b.hosts[0].group.as_deref(), Some("Prod"));
        let tunnels: Vec<_> = b.tunnels.iter().map(|t| t.host.as_str()).collect();
        assert_eq!(tunnels, ["web", "db#2"]);
        assert_eq!((b.warnings.len(), b.passwords), (1, 1));
    }

    #[test]
    fn kitty_sessions_of_one_name_keep_their_folder() {
        let dir = tempfile::tempdir().unwrap();
        for (file, text) in [
            ("Dev/web", "HostName\\dev.example.com\\\n"),
            ("Prod/EU/web", "HostName\\eu.example.com\\\n"),
            (
                "Prod/EU/db",
                "HostName\\db.example.com\\\nProxyMethod\\6\\\nProxyHost\\web\\\n",
            ),
            (
                "far",
                "HostName\\far.example.com\\\nProxyMethod\\6\\\nProxyHost\\web\\\n",
            ),
        ] {
            let file = dir.path().join(file);
            fs::create_dir_all(file.parent().unwrap()).unwrap();
            fs::write(file, text).unwrap();
        }
        let (program, b) = from_dir(dir.path()).unwrap().unwrap();
        assert_eq!(program, Program::Kitty);
        let hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.id.as_str(), h.label.as_str(), h.group.as_deref()))
            .collect();
        assert_eq!(
            hosts,
            [
                ("Dev/web", "web", Some("Dev")),
                ("Prod/EU/db", "db", Some("Prod/EU")),
                ("Prod/EU/web", "web", Some("Prod/EU")),
                ("far", "far", None),
            ]
        );
        // A jump goes by name: to the one beside it, or else to the first.
        assert_eq!(b.hosts[1].jumps, [JumpRef::Host("Prod/EU/web".into())]);
        assert_eq!(b.hosts[3].jumps, [JumpRef::Host("Dev/web".into())]);
        // What it was called before, unless it says nothing.
        let former: Vec<_> = b.hosts.iter().map(|h| h.former.as_deref()).collect();
        assert_eq!(former, [None, Some("db"), None, None]);
        let groups: Vec<_> = b
            .groups
            .iter()
            .map(|g| (g.id.as_str(), g.name.as_str(), g.parent.as_deref()))
            .collect();
        assert_eq!(
            groups,
            [
                ("Dev", "Dev", None),
                ("Prod", "Prod", None),
                ("Prod/EU", "EU", Some("Prod"))
            ]
        );
    }

    /// `HostName` may hold `user@host` with a `UserName` beside it: with the
    /// `@` left in the address, the host never connects.
    #[test]
    fn the_user_in_the_address_is_split_off() {
        let dir = tempfile::tempdir().unwrap();
        for (name, text) in [
            ("a", "HostName=ana@a.example.com\nUserName=root\n"),
            ("b", "HostName=@b.example.com\nUserName=root\n"),
            ("c", "HostName=corp@ana@c.example.com\n"),
            (
                "d",
                "HostName=ana@d.example.com\nUserNameFromEnvironment=1\n",
            ),
            (
                "e",
                "HostName=e.example.com\nUserName=root\nUserNameFromEnvironment=1\n",
            ),
        ] {
            fs::write(dir.path().join(name), text).unwrap();
        }
        let (_, b) = from_dir(dir.path()).unwrap().unwrap();
        let logins: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.settings.user.as_deref(), h.address.as_str()))
            .collect();
        assert_eq!(
            logins,
            [
                (Some("ana"), "a.example.com"),
                (Some("root"), "b.example.com"),
                (Some("corp@ana"), "c.example.com"),
                (Some("ana"), "d.example.com"),
                (None, "e.example.com"),
            ]
        );
    }

    #[test]
    fn a_forward_with_a_named_port_is_said() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("db"),
            "HostName=db.example.com\nPortForwardings=L5432=localhost:postgresql,Lhttp=web:80,,D1080=,L8080=web:80\n",
        )
        .unwrap();
        let (_, b) = from_dir(dir.path()).unwrap().unwrap();
        let ports: Vec<_> = b.tunnels.iter().map(|t| t.listen_port).collect();
        assert_eq!(ports, [1080, 8080]);
        let said: Vec<_> = b
            .warnings
            .iter()
            .map(|w| (w.subject.as_deref(), &w.kind))
            .collect();
        let bad = |value: &str| WarningKind::BadValue {
            field: "PortForwardings".into(),
            value: value.into(),
        };
        assert_eq!(
            said,
            [
                (Some("db"), &bad("L5432=localhost:postgresql")),
                (Some("db"), &bad("Lhttp=web:80")),
            ]
        );
    }

    /// What did not come is told by its kind, for the app to word it.
    #[test]
    fn what_did_not_come_by_its_kind() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("old"),
            "HostName=old.example.com\nX11Forward=1\nProxyMethod=1\nProxyHost=socks.example.com\n",
        )
        .unwrap();
        let (_, b) = from_dir(dir.path()).unwrap().unwrap();
        let missing: Vec<_> = b
            .warnings
            .iter()
            .filter_map(|w| match &w.kind {
                WarningKind::Unsupported(m) => Some(m.clone()),
                _ => None,
            })
            .collect();
        assert_eq!(missing, [Missing::X11, Missing::Socks4Proxy]);
    }
}
