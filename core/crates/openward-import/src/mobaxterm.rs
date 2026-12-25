//! MobaXterm's sessions: a `.mxtsessions` file from "Export all sessions
//! to file", or the `[Bookmarks…]` sections of `MobaXterm.ini`.
//!
//! Each `[Bookmarks_N]` section is a folder (`SubRep=` its path, nested
//! with `\`) and holds one line per session: `name=` and `#`-separated
//! parts, the third one the connection, `%`-separated, whose first field
//! is the kind of session (0 is SSH). Text in those fields is escaped with
//! tokens such as `__PIPE__`, and paths start with `_CurrentDrive_`.
//! MobaXterm's tunnels (MobaSSHTunnel) are kept elsewhere and not read.
//!
//! Telnet sessions (1) bring their address, port and user; serial ones
//! (8) their port and its speed, the rest of the line as OpenWard's
//! defaults (8N1): MobaXterm keeps those as numbers of its own.

use std::collections::BTreeMap;

use openward_proto::{Agent, Protocol, Proxy, ProxyServer, SerialLine, Settings};

use crate::bundle::{
    Bundle, Group, Host, Ids, JumpRef, KeyRef, MAX_FOLDER_PATH, MAX_FOLDERS, Missing, Warning,
    WarningKind, folder_left_out, folders_kept,
};
use crate::text;

/// Whether the text looks like MobaXterm's sessions.
pub fn sniff(text: &str) -> bool {
    text.lines().any(|l| {
        let l = l.trim();
        l == "[Bookmarks]" || (l.starts_with("[Bookmarks_") && l.ends_with(']'))
    }) && text.contains("=#")
}

const SSH: usize = 0;
const TELNET: usize = 1;
const SERIAL: usize = 8;

/// The speeds a serial port is set to: a number outside these is not one.
const BAUDS: [u32; 18] = [
    300, 600, 1200, 1800, 2400, 4800, 9600, 14400, 19200, 28800, 38400, 57600, 76800, 115_200,
    230_400, 460_800, 500_000, 921_600,
];

const KINDS: [&str; 15] = [
    "ssh", "telnet", "rsh", "xdmcp", "rdp", "vnc", "ftp", "sftp", "serial", "file", "shell",
    "browser", "mosh", "aws s3", "wsl",
];

pub fn parse(bytes: &[u8]) -> Bundle {
    let text = text::decode(bytes);
    let mut out = Bundle::default();
    struct Line {
        folder: String,
        name: String,
        value: String,
    }
    let mut lines = Vec::new();
    let mut folder: Option<String> = None;
    let mut in_bookmarks = false;
    for raw in text.lines() {
        let l = raw.trim_end_matches('\r');
        if let Some(section) = l.trim().strip_prefix('[').and_then(|s| s.strip_suffix(']')) {
            in_bookmarks = section == "Bookmarks" || section.starts_with("Bookmarks_");
            folder = Some(String::new());
            continue;
        }
        if !in_bookmarks {
            continue;
        }
        let Some((key, value)) = l.split_once('=') else {
            continue;
        };
        match key {
            "SubRep" => {
                let path = value.trim();
                let all = path.split('\\').filter(|p| !p.is_empty());
                let parts: Vec<&str> = all.take(MAX_FOLDERS + 1).collect();
                let kept = folders_kept(&parts);
                let left_out = parts.get(kept).copied();
                out.warnings.extend(left_out.map(folder_left_out));
                folder = Some(if left_out.is_none() && path.len() <= MAX_FOLDER_PATH {
                    path.to_owned()
                } else {
                    parts[..kept].join("\\")
                });
            }
            "ImgNum" => {}
            _ if value.starts_with('#') => lines.push(Line {
                folder: folder.clone().unwrap_or_default(),
                name: key.to_owned(),
                value: value.to_owned(),
            }),
            _ => {}
        }
    }

    // Folders, and their parents even when they hold no session.
    let mut groups: BTreeMap<String, ()> = BTreeMap::new();
    for l in &lines {
        let parts: Vec<&str> = l.folder.split('\\').filter(|p| !p.is_empty()).collect();
        for depth in 1..=parts.len() {
            let path = parts[..depth].join("\\");
            if groups.insert(path.clone(), ()).is_none() {
                out.groups.push(Group {
                    id: path,
                    name: parts[depth - 1].to_owned(),
                    parent: (depth > 1).then(|| parts[..depth - 1].join("\\")),
                    ..Group::default()
                });
            }
        }
    }

    // Addresses of the SSH sessions, to point jumps at them.
    let mut by_address: BTreeMap<(String, u16, Option<String>), String> = BTreeMap::new();
    let mut parsed = Vec::new();
    let mut ids = Ids::default();
    for l in lines {
        let parts: Vec<String> = l.value.split('#').map(str::to_owned).collect();
        let conn: Vec<String> = parts
            .get(2)
            .map(|c| c.split('%').map(unescape).collect())
            .unwrap_or_default();
        let field = |i: usize| conn.get(i).map(String::as_str).unwrap_or("").trim();
        let id = ids.unique(if l.folder.is_empty() {
            l.name.clone()
        } else {
            format!("{}\\{}", l.folder, l.name)
        });
        let kind: usize = field(0).parse().unwrap_or(usize::MAX);
        let port = field(2).parse().ok().filter(|&p: &u16| p > 0);
        let user = user(field(3));
        if kind == SSH {
            by_address.insert(
                (field(1).to_owned(), port.unwrap_or(22), user.clone()),
                id.clone(),
            );
        }
        parsed.push((l, id, kind, conn.clone(), port, user, parts));
    }

    for (l, id, kind, conn, port, user, parts) in parsed {
        let field = |i: usize| conn.get(i).map(String::as_str).unwrap_or("").trim();
        let on = |i: usize| field(i) == "-1";
        let name = l.name.clone();
        let mut settings = Settings {
            user: user.clone(),
            port: port.filter(|&p| p != 22),
            ..Settings::default()
        };
        if port.is_none() && !field(2).is_empty() && [SSH, TELNET].contains(&kind) {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::BadValue {
                    field: "port".into(),
                    value: field(2).to_owned(),
                },
            ));
        }
        let mut address = field(1).to_owned();
        match kind {
            TELNET => settings.protocol = Some(Protocol::Telnet),
            // `COM3  (USB Serial Port (COM3))`: the port, then what it is.
            SERIAL => {
                settings = Settings {
                    protocol: Some(Protocol::Serial),
                    ..Settings::default()
                };
                address = field(1)
                    .split_whitespace()
                    .next()
                    .unwrap_or_default()
                    .to_owned();
                let mut line = SerialLine::default();
                match field(2).parse::<u32>() {
                    Ok(baud) if BAUDS.contains(&baud) => line.baud = baud,
                    _ => out.warnings.push(Warning::about(
                        &id,
                        &name,
                        WarningKind::BadValue {
                            field: "speed".into(),
                            value: field(2).to_owned(),
                        },
                    )),
                }
                settings.serial = Some(line);
            }
            _ => {}
        }
        let ssh = kind == SSH;
        if ssh && field(3).starts_with('[') {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::MobaCredential),
            ));
        }
        if ssh && on(5) {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::X11),
            ));
        }
        if ssh && !field(7).is_empty() {
            out.warnings
                .push(Warning::about(&id, &name, WarningKind::StartupCommand));
        }
        // Jump hosts: parallel lists of hosts, ports and users.
        let list = |i: usize| -> Vec<String> {
            field(i)
                .split("__PIPE__")
                .map(|s| s.trim().to_owned())
                .collect()
        };
        let (hosts, ports, users) = (list(8), list(9), list(10));
        let mut jumps = Vec::new();
        for (i, h) in hosts
            .iter()
            .enumerate()
            .filter(|(_, h)| ssh && !h.is_empty())
        {
            let p: u16 = ports.get(i).and_then(|p| p.parse().ok()).unwrap_or(22);
            let u = users.get(i).map(String::as_str).and_then(user_of);
            jumps.push(match by_address.get(&(h.clone(), p, u.clone())) {
                Some(target) if *target != id => JumpRef::Host(target.clone()),
                _ => JumpRef::Address {
                    host: h.clone(),
                    user: u,
                    port: (p != 22).then_some(p),
                },
            });
        }
        let keys: Vec<KeyRef> = Some(field(14))
            .filter(|k| ssh && !k.is_empty())
            .map(|k| KeyRef::Path(path(k)))
            .into_iter()
            .collect();
        let proxy_port = field(21).parse().unwrap_or(1080);
        let server = || ProxyServer {
            host: field(20).to_owned(),
            port: proxy_port,
            user: user_of(field(22)),
            extra: Default::default(),
        };
        match field(19) {
            _ if !ssh => {}
            "" | "0" => {}
            "2" if !field(20).is_empty() => settings.proxy = Some(Proxy::Socks5(server())),
            "3" if !field(20).is_empty() => settings.proxy = Some(Proxy::Http(server())),
            "5" if !field(26).is_empty() => out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::ProxyCommand(field(26).to_owned()),
            )),
            "1" => out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::Socks4Proxy),
            )),
            other => out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::Proxy(other.to_owned())),
            )),
        }
        if ssh && field(33) == "0" {
            settings.agent = Some(Agent::Off);
        }
        if ssh && on(34) {
            settings.agent_forward = Some(true);
        }
        let notes = parts
            .get(5)
            .map(|c| unescape(c).trim().to_owned())
            .filter(|c| !c.is_empty());
        out.hosts.push(Host {
            id,
            label: name,
            address,
            group: (!l.folder.is_empty()).then(|| {
                l.folder
                    .split('\\')
                    .filter(|p| !p.is_empty())
                    .collect::<Vec<_>>()
                    .join("\\")
            }),
            settings,
            keys,
            jumps,
            notes,
            unsupported: (![SSH, TELNET, SERIAL].contains(&kind)).then(|| {
                KINDS
                    .get(kind)
                    .map(|k| (*k).to_owned())
                    .unwrap_or_else(|| format!("session type {}", field(0)))
            }),
            ..Host::default()
        });
    }
    out
}

fn user(field: &str) -> Option<String> {
    user_of(field.trim_start_matches('[').trim_end_matches(']'))
}

/// `<default>` is MobaXterm's default login, the computer's user.
fn user_of(field: &str) -> Option<String> {
    let f = field.trim();
    (!f.is_empty() && f != "<default>").then(|| f.to_owned())
}

fn unescape(s: &str) -> String {
    s.replace("__PTVIRG__", ";")
        .replace("__DIEZE__", "#")
        .replace("__PERCENT__", "%")
        .replace("__DBLQUO__", "\"")
        .replace("__EQUAL__", "=")
        .replace("__DBLDOT__", ":")
}

/// `_CurrentDrive_:\…` is `C:\…`; `_ProfileDir_\…` the user's folder.
fn path(p: &str) -> String {
    if let Some(rest) = p.strip_prefix("_CurrentDrive_") {
        format!("C:{}", rest.strip_prefix(':').unwrap_or(rest))
    } else if let Some(rest) = p.strip_prefix("_ProfileDir_") {
        format!("~{rest}")
    } else {
        p.to_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FILE: &str = "[Bookmarks]\r\nSubRep=\r\nImgNum=42\r\n\
bastion=#109#0%bastion.example.com%22%ana%%-1%-1%%%%%0%0%0%%%-1%0%0%0%%1080%%0%0%1#MobaFont%10#0# #-1\r\n\
[Bookmarks_1]\r\nSubRep=Production\r\nImgNum=41\r\n\
web-01=#109#0%web01.example.com%22%deploy%%0%-1%%bastion.example.com%22%ana%0%0%0%_CurrentDrive_:\\Users\\ana\\.ssh\\id_ed25519%%-1%0%0%2%socks.example.com%1081%%0%0%1#MobaFont%10#0#Web tier __DIEZE__1#-1\r\n\
[Bookmarks_2]\r\nSubRep=Production\\Databases\r\nImgNum=41\r\n\
db-01=#109#0%db01.example.com%2222%<default>%%-1%-1%ls __PTVIRG__ pwd%gw1.example.com__PIPE__gw2.example.com%22__PIPE__2200%u1__PIPE__u2%0%-1%0%%%-1%0%0%0%%1080%%0%0%1#MobaFont%10#0# #-1\r\n\
desktop=#91#4%win.example.com%3389%admin%%0%0%%%%#MobaFont#0# #-1\r\n\
switch=#98#1%10.0.9.2%23%admin%%2%%%%%#MobaFont%10#0# #-1\r\n\
console=#131#8%COM3  (USB Serial Port (COM3))%115200%3%0%0%1%2%%#MobaFont%10#0# #-1\r\n";

    #[test]
    fn folders_jumps_keys_and_a_proxy() {
        assert!(sniff(FILE));
        let b = parse(FILE.as_bytes());
        let groups: Vec<(&str, Option<&str>)> = b
            .groups
            .iter()
            .map(|g| (g.name.as_str(), g.parent.as_deref()))
            .collect();
        assert_eq!(
            groups,
            [("Production", None), ("Databases", Some("Production"))]
        );

        let web = &b.hosts[1];
        assert_eq!(web.label, "web-01");
        assert_eq!(web.group.as_deref(), Some("Production"));
        assert_eq!(web.jumps, [JumpRef::Host("bastion".into())]);
        assert_eq!(
            web.keys,
            [KeyRef::Path(r"C:\Users\ana\.ssh\id_ed25519".into())]
        );
        assert!(
            matches!(&web.settings.proxy, Some(Proxy::Socks5(p)) if p.host == "socks.example.com" && p.port == 1081)
        );
        assert_eq!(web.notes.as_deref(), Some("Web tier #1"));

        let db = &b.hosts[2];
        assert_eq!(db.group.as_deref(), Some("Production\\Databases"));
        assert_eq!(db.settings.port, Some(2222));
        assert_eq!(db.settings.user, None);
        assert_eq!(
            db.jumps,
            [
                JumpRef::Address {
                    host: "gw1.example.com".into(),
                    user: Some("u1".into()),
                    port: None
                },
                JumpRef::Address {
                    host: "gw2.example.com".into(),
                    user: Some("u2".into()),
                    port: Some(2200)
                },
            ]
        );
        assert!(b.warnings.contains(&Warning::about(
            &db.id,
            "db-01",
            WarningKind::StartupCommand
        )));
        assert_eq!(b.hosts[3].unsupported.as_deref(), Some("rdp"));

        let switch = &b.hosts[4];
        assert_eq!(switch.unsupported, None);
        assert_eq!(switch.settings.protocol, Some(Protocol::Telnet));
        assert_eq!(
            (switch.address.as_str(), switch.settings.port),
            ("10.0.9.2", Some(23))
        );
        assert!(switch.jumps.is_empty() && switch.keys.is_empty());
        let console = &b.hosts[5];
        assert_eq!(console.unsupported, None);
        assert_eq!(console.address, "COM3");
        assert_eq!(console.settings.protocol, Some(Protocol::Serial));
        assert_eq!(console.settings.serial.as_ref().unwrap().baud, 115_200);
        assert_eq!(console.settings.port, None);
    }

    /// The jump says where to go by its address, which tells them apart.
    #[test]
    fn a_jump_reaches_the_right_twin() {
        let file = "[Bookmarks]\r\nSubRep=\r\nImgNum=42\r\n\
gate=#109#0%a.example.com%22%ana%#x#0# #-1\r\n\
gate=#109#0%b.example.com%22%ana%#x#0# #-1\r\n\
web=#109#0%web.example.com%22%ana%%%%%b.example.com%22%ana%#x#0# #-1\r\n";
        let b = parse(file.as_bytes());
        let ids: Vec<_> = b.hosts.iter().map(|h| h.id.as_str()).collect();
        assert_eq!(ids, ["gate", "gate#2", "web"]);
        assert_eq!(b.hosts[2].jumps, [JumpRef::Host("gate#2".into())]);
    }

    /// Each of its sessions would carry a name of megabytes.
    #[test]
    fn a_folder_with_an_endless_name_is_left_out() {
        let endless = "x".repeat(100_000);
        let session = |name: &str| format!("{name}=#109#0%{name}.example.com%22%ana%#x#0# #-1\r\n");
        let folder = |n: usize, path: &str, inside: &str| {
            format!("[Bookmarks_{n}]\r\nSubRep={path}\r\nImgNum=41\r\n{inside}")
        };
        let deep = vec!["f"; MAX_FOLDERS + 1].join("\\");
        let file = [
            folder(1, "Prod\\Web", &session("a")),
            folder(
                2,
                &format!("Prod\\{endless}\\Web"),
                &(session("b") + &session("c")),
            ),
            folder(3, &endless, &session("d")),
            folder(4, &deep, &session("e")),
            folder(5, &"\\".repeat(5000), &session("f")),
        ];
        let b = parse(file.concat().as_bytes());
        let hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.id.as_str(), h.group.as_deref()))
            .collect();
        let at_most = vec!["f"; MAX_FOLDERS].join("\\");
        assert_eq!(
            hosts,
            [
                ("Prod\\Web\\a", Some("Prod\\Web")),
                ("Prod\\b", Some("Prod")),
                ("Prod\\c", Some("Prod")),
                ("d", None),
                (format!("{at_most}\\e").as_str(), Some(at_most.as_str())),
                ("f", None),
            ]
        );
        let said = [endless.as_str(), &endless, "f"].map(folder_left_out);
        assert_eq!(b.warnings, said);
    }

    /// Not the default without a word, nor a port 0 that nothing answers.
    #[test]
    fn a_port_that_is_not_one_is_said() {
        let file = "[Bookmarks]\r\nSubRep=\r\nImgNum=42\r\n\
a=#109#0%a.example.com%70000%ana%#x#0# #-1\r\n\
b=#109#0%b.example.com%0%ana%#x#0# #-1\r\n\
c=#98#1%c.example.com%telnet%ana%#x#0# #-1\r\n\
d=#109#0%d.example.com%%ana%#x#0# #-1\r\n\
e=#109#0%e.example.com%2222%ana%#x#0# #-1\r\n";
        let b = parse(file.as_bytes());
        let ports: Vec<_> = b.hosts.iter().map(|h| h.settings.port).collect();
        assert_eq!(ports, [None, None, None, None, Some(2222)]);
        let said: Vec<_> = b
            .warnings
            .iter()
            .map(|w| (w.subject.as_deref(), &w.kind))
            .collect();
        let bad = |value: &str| WarningKind::BadValue {
            field: "port".into(),
            value: value.into(),
        };
        assert_eq!(
            said,
            [
                (Some("a"), &bad("70000")),
                (Some("b"), &bad("0")),
                (Some("c"), &bad("telnet")),
            ]
        );
    }
}
