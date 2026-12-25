//! SecureCRT's sessions: the XML of Tools › Export Settings, or the
//! `Config/Sessions` folder, one `.ini` file per session.
//!
//! Both hold the same values: `Hostname`, `Username`, `[SSH2] Port`,
//! `Identity Filename V2`, the port forward tables and so on; in the XML
//! as `<string>`, `<dword>` (decimal) and `<array>`, in the `.ini` files as
//! `S:"…"=`, `D:"…"=` (eight hex digits) and `Z:"…"=` (a count, then one
//! indented line each). Folders become groups. A firewall `Session:…`
//! names another session to jump through; a global firewall is SecureCRT's
//! own and not read. Port forwards come as tunnels that wait to be started,
//! not opened on connect as in SecureCRT.

use std::collections::{BTreeMap, HashSet};
use std::io;
use std::path::Path;

use openward_proto::{FlowControl, ForwardKind, Parity, Protocol, SerialLine, Settings};
use quick_xml::events::Event;
use quick_xml::{Reader, XmlVersion};

use crate::bundle::{
    Bundle, Group, Host, Ids, JumpRef, KeyRef, Missing, Tunnel, Warning, WarningKind,
    folder_left_out, folders_kept,
};
use crate::text;

#[derive(Clone, Debug, PartialEq)]
enum Val {
    Text(String),
    Number(u64),
    List(Vec<String>),
}

type Session = BTreeMap<String, Val>;

/// Whether these values are a session's, and not a folder's or those of a
/// file that is something else.
fn is_session(s: &Session) -> bool {
    matches!(s.get("Is Session"), Some(Val::Number(1))) || s.contains_key("Hostname")
}

/// Whether the text is SecureCRT's XML export.
pub fn sniff_xml(text: &str) -> bool {
    text.contains("<VanDyke")
}

/// How deep `<key>`s may nest: folders of folders of sessions.
const MAX_KEY_DEPTH: usize = 64;

/// Sessions from the XML export.
pub fn from_xml(bytes: &[u8]) -> Result<Bundle, String> {
    let xml = text::decode(bytes);
    let mut reader = Reader::from_str(&xml);
    reader.config_mut().trim_text(true);
    // The path of `<key>` names, and the sessions found.
    let mut path: Vec<String> = Vec::new();
    let mut values: Vec<Session> = Vec::new();
    let mut sessions: Vec<(Vec<String>, Session)> = Vec::new();
    // The value being read: its element, name and text (or list items).
    let mut value: Option<(String, String, String)> = None;
    let mut list: Option<(String, Vec<String>)> = None;
    // The folders left out, and where on the path the one being read is.
    let mut left_out = Vec::new();
    let mut leaving: Option<usize> = None;
    loop {
        match reader.read_event().map_err(|e| e.to_string())? {
            // An empty folder may close itself (`<key name="…"/>`): nothing
            // is in it and no end comes for it, so it is not on the path.
            Event::Start(e) if e.name().as_ref() == "key" => {
                // Folders inside folders, far deeper than anyone keeps
                // sessions: not an export.
                if path.len() >= MAX_KEY_DEPTH {
                    return Err("keys nested too deep".into());
                }
                path.push(attr(&e, "name"));
                values.push(Session::new());
            }
            Event::End(e) if e.name().as_ref() == "key" => {
                let s = values.pop().unwrap_or_default();
                let in_sessions = path.first().is_some_and(|p| p == "Sessions")
                    || path.get(1).is_some_and(|p| p == "Sessions");
                if in_sessions && is_session(&s) {
                    // The path inside `Sessions`.
                    let start = path
                        .iter()
                        .position(|x| x == "Sessions")
                        .map_or(0, |i| i + 1);
                    let inside = &path[start..];
                    let folders = &inside[..inside.len().saturating_sub(1)];
                    let kept = folders_kept(folders);
                    if kept < folders.len() && leaving.is_none() {
                        leaving = Some(start + kept);
                        left_out.push(folder_left_out(&folders[kept]));
                    }
                    let mut full = folders[..kept].to_vec();
                    full.extend(inside.last().cloned());
                    sessions.push((full, s));
                }
                path.pop();
                leaving = leaving.filter(|&at| at < path.len());
            }
            Event::Start(e) if matches!(e.name().as_ref(), "string" | "dword") => {
                let tag = e.name().as_ref().to_owned();
                let name = attr(&e, "name");
                if list.is_some() {
                    value = Some((tag, String::new(), String::new()));
                } else {
                    value = Some((tag, name, String::new()));
                }
            }
            Event::Empty(e) if matches!(e.name().as_ref(), "string" | "dword") => {
                if let Some(s) = values.last_mut()
                    && list.is_none()
                {
                    s.insert(attr(&e, "name"), Val::Text(String::new()));
                }
            }
            Event::Start(e) if e.name().as_ref() == "array" => {
                list = Some((attr(&e, "name"), Vec::new()));
            }
            Event::Text(t) => {
                if let Some((_, _, text)) = value.as_mut() {
                    text.push_str(&t.xml10_content());
                }
            }
            // `&amp;` and the like come as events of their own.
            Event::GeneralRef(r) => {
                if let Some((_, _, text)) = value.as_mut() {
                    match r.resolve_char_ref().map_err(|e| e.to_string())? {
                        Some(c) => text.push(c),
                        None => text.push_str(match r.as_ref() {
                            "amp" => "&",
                            "lt" => "<",
                            "gt" => ">",
                            "quot" => "\"",
                            "apos" => "'",
                            _ => "",
                        }),
                    }
                }
            }
            Event::End(e) if matches!(e.name().as_ref(), "string" | "dword") => {
                let Some((tag, name, text)) = value.take() else {
                    continue;
                };
                if let Some((_, items)) = list.as_mut() {
                    items.push(text);
                } else if let Some(s) = values.last_mut() {
                    let v = if tag == "dword" {
                        text.trim()
                            .parse()
                            .map(Val::Number)
                            .unwrap_or(Val::Text(text))
                    } else {
                        Val::Text(text)
                    };
                    s.insert(name, v);
                }
            }
            Event::End(e) if e.name().as_ref() == "array" => {
                if let (Some((name, items)), Some(s)) = (list.take(), values.last_mut()) {
                    s.insert(name, Val::List(items));
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }
    let mut out = bundle(sessions);
    out.warnings.extend(left_out);
    Ok(out)
}

fn attr(e: &quick_xml::events::BytesStart, name: &str) -> String {
    e.attributes()
        .flatten()
        .find(|a| a.key.as_ref() == name)
        .and_then(|a| {
            a.normalized_value(XmlVersion::Implicit1_0)
                .ok()
                .map(|v| v.into_owned())
        })
        .unwrap_or_default()
}

/// Sessions from a `Sessions` folder of `.ini` files; none if no `.ini` in
/// it is one.
pub fn from_dir(dir: &Path) -> io::Result<Option<Bundle>> {
    let mut walk = Walk::default();
    walk.dir(dir, &mut Vec::new())?;
    if walk.found.is_empty() {
        return Ok(None);
    }
    let mut out = bundle(walk.found);
    out.unread_files(walk.unread);
    Ok(Some(out))
}

#[derive(Default)]
struct Walk {
    /// Entries of all the folders so far.
    seen: usize,
    found: Vec<(Vec<String>, Session)>,
    /// Files and folders that could not be read.
    unread: usize,
}

impl Walk {
    fn dir(&mut self, dir: &Path, path: &mut Vec<String>) -> io::Result<()> {
        for entry in crate::files::entries(dir, &mut self.seen)? {
            let name = entry.name;
            if entry.dir {
                if path.len() < crate::files::MAX_DEPTH {
                    path.push(name);
                    if self.dir(&entry.path, path).is_err() {
                        self.unread += 1;
                    }
                    path.pop();
                }
            } else if let Some(stem) = name.strip_suffix(".ini") {
                if stem == "__FolderData__" {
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
                let session = parse_ini(&text::decode(&bytes));
                if is_session(&session) {
                    let mut full = path.clone();
                    full.push(stem.to_owned());
                    self.found.push((full, session));
                }
            }
        }
        Ok(())
    }
}

fn parse_ini(text: &str) -> Session {
    let mut s = Session::new();
    let mut lines = text.lines().peekable();
    while let Some(line) = lines.next() {
        let line = line.trim_end_matches('\r');
        let Some((kind, rest)) = line.split_once(":\"") else {
            continue;
        };
        let Some((name, value)) = rest.split_once("\"=") else {
            continue;
        };
        let v = match kind {
            "S" => Val::Text(value.to_owned()),
            "D" => match u64::from_str_radix(value.trim(), 16) {
                Ok(n) => Val::Number(n),
                Err(_) => continue,
            },
            "Z" => {
                let count = usize::from_str_radix(value.trim(), 16).unwrap_or(0);
                let mut items = Vec::new();
                while items.len() < count
                    && let Some(next) = lines.next_if(|l| l.starts_with(' '))
                {
                    items.push(next.trim_end_matches('\r')[1..].to_owned());
                }
                Val::List(items)
            }
            "B" => {
                // Binary: a length, then hex lines. Not used here.
                while lines.next_if(|l| l.starts_with(' ')).is_some() {}
                continue;
            }
            _ => continue,
        };
        s.insert(name.to_owned(), v);
    }
    s
}

fn bundle(sessions: Vec<(Vec<String>, Session)>) -> Bundle {
    let mut out = Bundle::default();
    let mut groups: BTreeMap<String, ()> = BTreeMap::new();
    let names: HashSet<String> = sessions.iter().map(|(p, _)| p.join("/")).collect();
    let mut ids = Ids::default();
    for (path, s) in sessions {
        let name = path.last().cloned().unwrap_or_default();
        if path.len() == 1 && name == "Default" {
            continue;
        }
        let id = ids.unique(path.join("/"));
        let folder = &path[..path.len().saturating_sub(1)];
        for depth in 1..=folder.len() {
            let id = folder[..depth].join("/");
            if groups.insert(id.clone(), ()).is_none() {
                out.groups.push(Group {
                    id,
                    name: folder[depth - 1].clone(),
                    parent: (depth > 1).then(|| folder[..depth - 1].join("/")),
                    ..Group::default()
                });
            }
        }
        let text = |k: &str| match s.get(k) {
            Some(Val::Text(t)) if !t.trim().is_empty() => Some(t.trim().to_owned()),
            _ => None,
        };
        let num = |k: &str| match s.get(k) {
            Some(Val::Number(n)) => Some(*n),
            Some(Val::Text(t)) => t.trim().parse().ok(),
            _ => None,
        };
        let list = |k: &str| match s.get(k) {
            Some(Val::List(l)) => l.clone(),
            _ => Vec::new(),
        };
        let protocol = text("Protocol Name").unwrap_or_else(|| "SSH2".into());
        let mut settings = Settings {
            user: text("Username"),
            ..Settings::default()
        };
        match num("[SSH2] Port") {
            Some(22) | None => {}
            Some(p) => match u16::try_from(p) {
                Ok(p) if p > 0 => settings.port = Some(p),
                _ => out.warnings.push(Warning::about(
                    &id,
                    &name,
                    WarningKind::BadValue {
                        field: "[SSH2] Port".into(),
                        value: p.to_string(),
                    },
                )),
            },
        }
        let mut address = text("Hostname").unwrap_or_default();
        let mut odd = |field: &str, value: Option<u64>| {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::BadValue {
                    field: field.into(),
                    value: value.map(|v| v.to_string()).unwrap_or_default(),
                },
            ));
        };
        if protocol.eq_ignore_ascii_case("Telnet") {
            settings.protocol = Some(Protocol::Telnet);
            settings.port = num("[Telnet] Port")
                .and_then(|p| u16::try_from(p).ok())
                .filter(|&p| p > 0);
        } else if protocol.eq_ignore_ascii_case("Serial") {
            // The port is the host's address.
            settings.protocol = Some(Protocol::Serial);
            settings.port = None;
            address = text("[Serial] Com Port").unwrap_or_default();
            let mut line = SerialLine::default();
            if let Some(baud) = num("[Serial] Baud Rate")
                .and_then(|b| u32::try_from(b).ok())
                .filter(|&b| b > 0)
            {
                line.baud = baud;
            }
            match num("[Serial] Data Bits") {
                Some(b @ 5..=8) => line.data_bits = b as u8,
                None => {}
                other => odd("[Serial] Data Bits", other),
            }
            match num("[Serial] Parity") {
                Some(0) | None => {}
                Some(1) => line.parity = Parity::Odd,
                Some(2) => line.parity = Parity::Even,
                other => odd("[Serial] Parity", other),
            }
            // 0 is one, 2 two; 1 (one and a half) is not to be had here.
            match num("[Serial] Stop Bits") {
                Some(0) | None => {}
                Some(2) => line.stop_bits = 2,
                other => odd("[Serial] Stop Bits", other),
            }
            if num("[Serial] CTS Flow") == Some(1) {
                line.flow = FlowControl::Hardware;
            } else if num("[Serial] XON Flow") == Some(1) {
                line.flow = FlowControl::Software;
            }
            settings.serial = Some(line);
        }
        let mut keys = Vec::new();
        if num("Use Global Public Key") == Some(1) {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::SecureCrtGlobalKey),
            ));
        } else if let Some(file) =
            text("Identity Filename V2").or_else(|| text("Identity Filename"))
        {
            // `path::rawkey`, and the public key's path for the private one.
            let file = file.split("::").next().unwrap_or_default();
            let file = file.strip_suffix(".pub").unwrap_or(file);
            if !file.is_empty() {
                keys.push(KeyRef::Path(file.to_owned()));
            }
        }
        if num("Forward X11") == Some(1) {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::X11),
            ));
        }
        if num("Enable Agent Forwarding") == Some(1) {
            settings.agent_forward = Some(true);
        }
        if text("Password V2").or_else(|| text("Password")).is_some() {
            out.passwords += 1;
        }
        let mut jumps = Vec::new();
        match text("Firewall Name").as_deref() {
            None | Some("None") => {}
            Some(fw) => match fw.strip_prefix("Session:") {
                Some(target) => {
                    let target = target.trim_matches('/').replace('\\', "/");
                    if names.contains(&target) {
                        jumps.push(JumpRef::Host(target));
                    } else {
                        out.warnings.push(Warning::about(
                            &id,
                            &name,
                            WarningKind::Unsupported(Missing::JumpThrough(target.to_string())),
                        ));
                    }
                }
                None => out.warnings.push(Warning::about(
                    &id,
                    &name,
                    WarningKind::Unsupported(Missing::Firewall(fw.to_string())),
                )),
            },
        }
        for (table, kind) in [
            ("Port Forward Table V2", ForwardKind::Local),
            ("Reverse Forward Table V2", ForwardKind::Remote),
        ] {
            for entry in list(table) {
                if let Some(t) = forward(&entry, kind, &id) {
                    out.tunnels.push(t);
                }
            }
        }
        let description = list("Description").join("\n");
        out.hosts.push(Host {
            id,
            label: name,
            address,
            group: (!folder.is_empty()).then(|| folder.join("/")),
            settings,
            keys,
            jumps,
            notes: (!description.trim().is_empty()).then(|| description.trim().to_owned()),
            unsupported: (!["SSH2", "Telnet", "Serial"]
                .iter()
                .any(|p| protocol.eq_ignore_ascii_case(p)))
            .then(|| protocol.to_lowercase()),
            ..Host::default()
        });
    }
    out
}

/// `Name|[ListenHost,]ListenPort|TargetDiffers|TargetHost|TargetPort|…`;
/// a dynamic one has `socks,` for its target host. One whose port is not
/// one has 0, for [`Bundle::normalize`] to say so.
fn forward(entry: &str, kind: ForwardKind, host: &str) -> Option<Tunnel> {
    if entry.trim().is_empty() {
        return None;
    }
    let f: Vec<&str> = entry.split('|').collect();
    let listen = f.get(1).copied().unwrap_or_default();
    let (listen_address, port) = match listen.split_once(',') {
        Some((a, p)) => (Some(a.trim().to_owned()).filter(|a| !a.is_empty()), p),
        None => (None, listen),
    };
    let listen_port = port.trim().parse().unwrap_or(0);
    let target = f.get(3).copied().unwrap_or("").trim();
    // With its comma: a server may be called `socks.example.com`.
    let dynamic = target.starts_with("socks,");
    Some(Tunnel {
        host: host.to_owned(),
        label: f.first()?.trim().to_owned(),
        kind: if dynamic { ForwardKind::Dynamic } else { kind },
        listen_address: listen_address.filter(|a| a != "127.0.0.1" && a != "localhost"),
        listen_port,
        dest_host: (!dynamic).then(|| {
            if target.is_empty() {
                "localhost".to_owned()
            } else {
                target.to_owned()
            }
        }),
        dest_port: (!dynamic)
            .then(|| f.get(4).and_then(|p| p.trim().parse().ok()))
            .flatten(),
        autostart: true,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    const XML: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<VanDyke version="3.0">
  <key name="Sessions">
    <key name="Default">
      <string name="Hostname"></string>
    </key>
    <key name="Production">
      <key name="bastion">
        <dword name="Is Session">1</dword>
        <string name="Protocol Name">SSH2</string>
        <string name="Hostname">bastion.example.com</string>
        <string name="Username">ana</string>
        <dword name="[SSH2] Port">22</dword>
        <string name="Firewall Name">None</string>
      </key>
      <key name="web-01">
        <dword name="Is Session">1</dword>
        <string name="Protocol Name">SSH2</string>
        <string name="Hostname">web01.example.com</string>
        <string name="Username">deploy</string>
        <dword name="[SSH2] Port">2222</dword>
        <string name="Firewall Name">Session:Production/bastion</string>
        <string name="Identity Filename V2">/home/ana/.ssh/deploy.pub::rawkey</string>
        <dword name="Enable Agent Forwarding">1</dword>
        <array name="Port Forward Table V2">
          <string>web|127.0.0.1,8080|1|localhost|80||</string>
          <string>socks|1080|0|socks,|1080||</string>
        </array>
        <array name="Description">
          <string>Web tier</string>
        </array>
      </key>
    </key>
    <key name="switch">
      <dword name="Is Session">1</dword>
      <string name="Protocol Name">Telnet</string>
      <string name="Hostname">10.0.9.2</string>
    </key>
    <key name="console">
      <dword name="Is Session">1</dword>
      <string name="Protocol Name">Serial</string>
      <string name="[Serial] Com Port">COM4</string>
      <dword name="[Serial] Baud Rate">115200</dword>
      <dword name="[Serial] Data Bits">8</dword>
      <dword name="[Serial] Parity">0</dword>
      <dword name="[Serial] Stop Bits">0</dword>
      <dword name="[Serial] CTS Flow">1</dword>
    </key>
    <key name="dialup">
      <dword name="Is Session">1</dword>
      <string name="Protocol Name">TAPI</string>
    </key>
  </key>
</VanDyke>
"#;

    #[test]
    fn an_xml_export() {
        assert!(sniff_xml(XML));
        let b = from_xml(XML.as_bytes()).unwrap();
        assert_eq!(b.groups.len(), 1);
        let labels: Vec<&str> = b.hosts.iter().map(|h| h.label.as_str()).collect();
        assert_eq!(labels, ["bastion", "web-01", "switch", "console", "dialup"]);
        let web = &b.hosts[1];
        assert_eq!(web.group.as_deref(), Some("Production"));
        assert_eq!(web.settings.port, Some(2222));
        assert_eq!(web.jumps, [JumpRef::Host("Production/bastion".into())]);
        assert_eq!(web.keys, [KeyRef::Path("/home/ana/.ssh/deploy".into())]);
        assert_eq!(web.settings.agent_forward, Some(true));
        assert_eq!(web.notes.as_deref(), Some("Web tier"));
        let switch = &b.hosts[2];
        assert_eq!(switch.unsupported, None);
        assert_eq!(switch.settings.protocol, Some(Protocol::Telnet));
        assert_eq!(switch.settings.port, None, "Telnet's own, 23");
        let console = &b.hosts[3];
        assert_eq!(console.address, "COM4");
        assert_eq!(console.settings.protocol, Some(Protocol::Serial));
        assert_eq!(
            console.settings.serial,
            Some(SerialLine {
                baud: 115_200,
                flow: FlowControl::Hardware,
                ..SerialLine::default()
            })
        );
        assert_eq!(b.hosts[4].unsupported.as_deref(), Some("tapi"));
        let t: Vec<(ForwardKind, u16, Option<&str>)> = b
            .tunnels
            .iter()
            .map(|t| (t.kind, t.listen_port, t.dest_host.as_deref()))
            .collect();
        assert_eq!(
            t,
            [
                (ForwardKind::Local, 8080, Some("localhost")),
                (ForwardKind::Dynamic, 1080, None)
            ]
        );
    }

    #[test]
    fn an_empty_folder_closes_itself() {
        let b = from_xml(
            br#"<?xml version="1.0" encoding="UTF-8"?>
<VanDyke version="3.0">
  <key name="Buttons"/>
  <key name="Hosts"/>
  <key name="Sessions">
    <key name="Antiguos"/>
    <key name="Production">
      <key name="Vacia"/>
      <key name="web">
        <string name="Hostname">web.example.com</string>
      </key>
    </key>
  </key>
</VanDyke>
"#,
        )
        .unwrap();
        let ids: Vec<&str> = b.hosts.iter().map(|h| h.id.as_str()).collect();
        assert_eq!(ids, ["Production/web"]);
        assert_eq!(b.hosts[0].group.as_deref(), Some("Production"));
        assert_eq!(b.groups.len(), 1);
    }

    #[test]
    fn twins_keep_their_own_tunnels() {
        let session = |address: &str, port: u16| {
            format!(
                "<key name=\"web\"><string name=\"Hostname\">{address}</string>\
<array name=\"Port Forward Table V2\"><string>proxy|{port}|1|socks,|0||</string></array></key>"
            )
        };
        let xml = format!(
            "<?xml version=\"1.0\"?><VanDyke version=\"3.0\"><key name=\"Sessions\"><key name=\"Prod\">{}{}</key></key></VanDyke>",
            session("a.example.com", 1111),
            session("b.example.com", 2222)
        );
        let b = from_xml(xml.as_bytes()).unwrap();
        let hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.id.as_str(), h.address.as_str(), h.label.as_str()))
            .collect();
        assert_eq!(
            hosts,
            [
                ("Prod/web", "a.example.com", "web"),
                ("Prod/web#2", "b.example.com", "web")
            ]
        );
        let tunnels: Vec<_> = b
            .tunnels
            .iter()
            .map(|t| (t.host.as_str(), t.listen_port))
            .collect();
        assert_eq!(tunnels, [("Prod/web", 1111), ("Prod/web#2", 2222)]);
    }

    /// A tunnel is not lost without a word because of its port.
    #[test]
    fn a_tunnel_without_a_port_that_is_one_is_said() {
        let entries = [
            "ok|8080|1|localhost|80||",
            "big|70000|1|localhost|80||",
            "word|127.0.0.1,http|1|localhost|80||",
            "none",
            " ",
        ];
        let entries = entries.map(|e| format!("<string>{e}</string>")).concat();
        let xml = format!(
            "<?xml version=\"1.0\"?><VanDyke version=\"3.0\"><key name=\"Sessions\"><key name=\"web\">\
<string name=\"Hostname\">web.example.com</string>\
<array name=\"Reverse Forward Table V2\">{entries}</array></key></key></VanDyke>"
        );
        let mut b = from_xml(xml.as_bytes()).unwrap();
        b.normalize();
        let brought: Vec<_> = b.tunnels.iter().map(|t| t.label.as_str()).collect();
        assert_eq!(brought, ["ok"]);
        let broken = |name: &str| Warning::about("web", name, WarningKind::BrokenTunnel);
        assert_eq!(b.warnings, ["big", "word", "none"].map(broken));
    }

    /// Each of its sessions would carry a name of megabytes.
    #[test]
    fn a_folder_with_an_endless_name_is_left_out() {
        let session = |name: &str| {
            format!(
                "<key name=\"{name}\"><string name=\"Hostname\">{name}.example.com</string></key>"
            )
        };
        let folder = |name: &str, inside: &str| format!("<key name=\"{name}\">{inside}</key>");
        let endless = "x".repeat(100_000);
        let inside = [
            folder(&endless, &(session("a") + &session("b"))),
            folder(&endless, &folder("Web", &session("c"))),
            session("d"),
        ];
        let sessions = folder("Prod", &inside.concat()) + &folder(&"y".repeat(500), &session("e"));
        let xml = format!(
            "<?xml version=\"1.0\"?><VanDyke version=\"3.0\">{}</VanDyke>",
            folder("Sessions", &sessions)
        );
        let b = from_xml(xml.as_bytes()).unwrap();
        let hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.label.as_str(), h.group.as_deref().unwrap()))
            .collect();
        let long = "y".repeat(500);
        let prod = |name| (name, "Prod");
        assert_eq!(
            hosts,
            [
                prod("a"),
                prod("b"),
                prod("c"),
                prod("d"),
                ("e", long.as_str())
            ]
        );
        // Once for each folder, and briefly.
        assert_eq!(
            b.warnings,
            [folder_left_out(&endless), folder_left_out(&endless)]
        );
        assert!(b.warnings[0].subject.as_ref().unwrap().len() < 50);
    }

    #[test]
    fn a_host_called_socks_something_is_a_destination() {
        let t = |target: &str| {
            let entry = format!("proxy|1080|1|{target}|1080||");
            forward(&entry, ForwardKind::Local, "web").unwrap()
        };
        let named = t("socks.example.com");
        assert_eq!(named.kind, ForwardKind::Local);
        assert_eq!(named.dest_host.as_deref(), Some("socks.example.com"));
        assert_eq!(named.dest_port, Some(1080));
        assert_eq!(t("socks,").kind, ForwardKind::Dynamic);
        assert_eq!(t("socks,").dest_host, None);
    }

    #[test]
    fn ini_session_files() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("Production")).unwrap();
        fs::write(
            dir.path().join("Production/web-01.ini"),
            "\u{feff}D:\"Is Session\"=00000001\r\nS:\"Protocol Name\"=SSH2\r\nS:\"Hostname\"=web01.example.com\r\nS:\"Username\"=deploy\r\nD:\"[SSH2] Port\"=00000016\r\nZ:\"Port Forward Table V2\"=00000001\r\n web|127.0.0.1,8080|1|localhost|80||\r\nZ:\"Description\"=00000001\r\n Web tier\r\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("Production/__FolderData__.ini"),
            "S:\"x\"=y\r\n",
        )
        .unwrap();
        let b = from_dir(dir.path()).unwrap().unwrap();
        assert_eq!(b.hosts.len(), 1);
        let web = &b.hosts[0];
        assert_eq!(web.settings.port, None);
        assert_eq!(web.notes.as_deref(), Some("Web tier"));
        assert_eq!(b.tunnels[0].listen_port, 8080);
    }
}
