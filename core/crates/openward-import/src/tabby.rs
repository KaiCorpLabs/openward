//! Tabby's `config.yaml`, read where Tabby keeps it: no export needed.
//!
//! Profiles of type `ssh`, `telnet` and `serial` become hosts, `groups` (nested through
//! `parentGroupId`) groups. A jump is another profile's id. Keys go by
//! `file://` URL, or live in Tabby's vault, which is not read. Tabby's
//! default user is `root`, so a profile without one keeps `root`. Its
//! forwarded ports come as tunnels that wait to be started, not opened on
//! connect as in Tabby.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

use openward_proto::{
    FlowControl, ForwardKind, Parity, Protocol, Proxy, ProxyServer, SerialLine, Settings,
};
use yaml_rust2::parser::{Event, Parser};
use yaml_rust2::{Yaml, YamlLoader};

use crate::bundle::{
    Bundle, Group, Host, Ids, JumpRef, KeyRef, Missing, Tunnel, Warning, WarningKind,
};
use crate::text;

/// Where Tabby keeps its configuration on this system.
pub fn config_path(home: &Path) -> PathBuf {
    if cfg!(target_os = "macos") {
        home.join("Library/Application Support/tabby/config.yaml")
    } else if cfg!(windows) {
        std::env::var_os("APPDATA")
            .map(PathBuf::from)
            .unwrap_or_else(|| home.join("AppData/Roaming"))
            .join("tabby/config.yaml")
    } else {
        home.join(".config/tabby/config.yaml")
    }
}

/// Whether the text looks like Tabby's configuration.
pub fn sniff(text: &str) -> bool {
    text.lines().any(|l| l.starts_with("profiles:"))
        && (text.contains("type: ssh") || text.contains("version:"))
}

/// The most nodes a configuration may have, aliases expanded; a long text
/// counts as several, one more for each [`NODE_TEXT`].
const MAX_NODES: u64 = 1_000_000;
const NODE_TEXT: usize = 64;
/// How deep a configuration may nest; Tabby's own goes six levels down.
const MAX_DEPTH: usize = 64;

/// Checks that the file is not made to exhaust the app, before the YAML
/// loader sees it: how many nodes it would build, or why it is refused.
///
/// The loader calls itself at every level, and copies what an alias points
/// to: a line of `- - - …` can run out of stack, and a few lines of aliases
/// of aliases, or of aliases of one long text, stand for more than fits in
/// memory. So both are counted from the parser's events, which come one by
/// one.
fn check(text: &str) -> Result<u64, String> {
    /// A sequence or mapping not closed yet.
    struct Open {
        anchor: usize,
        /// The nodes before it.
        before: u64,
        /// The levels inside it so far.
        levels: usize,
    }
    let mut parser = Parser::new_from_str(text);
    let mut nodes: u64 = 0;
    let mut open: Vec<Open> = Vec::new();
    // What each anchor stands for: its nodes and its levels.
    let mut anchored: HashMap<usize, (u64, usize)> = HashMap::new();
    loop {
        // The levels it has below the ones still open.
        let levels = match parser.next_token().map_err(|e| e.to_string())?.0 {
            Event::StreamEnd => return Ok(nodes),
            Event::Scalar(value, _, anchor, _) => {
                let size = 1 + (value.len() / NODE_TEXT) as u64;
                nodes += size;
                if anchor > 0 {
                    anchored.insert(anchor, (size, 0));
                }
                0
            }
            Event::SequenceStart(anchor, _) | Event::MappingStart(anchor, _) => {
                open.push(Open {
                    anchor,
                    before: nodes,
                    levels: 0,
                });
                nodes += 1;
                0
            }
            Event::SequenceEnd | Event::MappingEnd => {
                let Some(closed) = open.pop() else { continue };
                let levels = closed.levels + 1;
                if closed.anchor > 0 {
                    anchored.insert(closed.anchor, (nodes - closed.before, levels));
                }
                levels
            }
            Event::Alias(id) => {
                let (size, levels) = anchored.get(&id).copied().unwrap_or((1, 0));
                nodes = nodes.saturating_add(size);
                levels
            }
            _ => 0,
        };
        if open.len() + levels > MAX_DEPTH {
            return Err("nested too deep".into());
        }
        if nodes > MAX_NODES {
            return Err("too many nodes once its aliases are expanded".into());
        }
        if let Some(parent) = open.last_mut() {
            parent.levels = parent.levels.max(levels);
        }
    }
}

pub fn parse(bytes: &[u8]) -> Result<Bundle, String> {
    let text = text::decode(bytes);
    check(&text)?;
    let docs = YamlLoader::load_from_str(&text).map_err(|e| e.to_string())?;
    let doc = docs.first().ok_or("an empty file")?;
    if doc["encrypted"].as_bool() == Some(true) {
        return Err(
            "Tabby's configuration is encrypted: turn off its vault's encryption first".into(),
        );
    }
    let mut out = Bundle::default();
    let s = |y: &Yaml| {
        y.as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
    };
    let n = |y: &Yaml| y.as_i64().or_else(|| y.as_str()?.trim().parse().ok());

    let mut by_name: HashMap<String, String> = HashMap::new();
    for g in doc["groups"].as_vec().into_iter().flatten() {
        let (Some(id), Some(name)) = (s(&g["id"]), s(&g["name"])) else {
            continue;
        };
        by_name.insert(name.clone(), id.clone());
        out.groups.push(Group {
            id,
            name,
            parent: s(&g["parentGroupId"]),
            ..Group::default()
        });
    }

    let mut ids = Ids::default();
    for p in doc["profiles"].as_vec().into_iter().flatten() {
        if p["isBuiltin"].as_bool() == Some(true) || p["isTemplate"].as_bool() == Some(true) {
            continue;
        }
        let kind = s(&p["type"]).unwrap_or_default();
        let (Some(id), Some(name)) = (s(&p["id"]), s(&p["name"])) else {
            continue;
        };
        let o = &p["options"];
        if !matches!(kind.as_str(), "ssh" | "telnet" | "serial") {
            continue;
        }
        let id = ids.unique(id);
        // Since config version 5 a profile names its group by id; before,
        // by name.
        let group = s(&p["group"]).map(|g| {
            if out.groups.iter().any(|x| x.id == g) {
                g
            } else if let Some(id) = by_name.get(&g) {
                id.clone()
            } else {
                out.groups.push(Group {
                    id: g.clone(),
                    name: g.clone(),
                    ..Group::default()
                });
                by_name.insert(g.clone(), g.clone());
                g
            }
        });
        if kind == "telnet" {
            out.hosts.push(Host {
                id,
                label: name,
                address: s(&o["host"]).unwrap_or_default(),
                group,
                settings: Settings {
                    protocol: Some(Protocol::Telnet),
                    port: n(&o["port"])
                        .and_then(|p| u16::try_from(p).ok())
                        .filter(|&p| p > 0),
                    ..Settings::default()
                },
                ..Host::default()
            });
            continue;
        }
        if kind == "serial" {
            let mut line = SerialLine::default();
            if let Some(baud) = n(&o["baudrate"])
                .and_then(|b| u32::try_from(b).ok())
                .filter(|&b| b > 0)
            {
                line.baud = baud;
            }
            if let Some(bits) = n(&o["databits"]).and_then(|b| u8::try_from(b).ok()) {
                line.data_bits = bits;
            }
            if let Some(bits) = n(&o["stopbits"]).and_then(|b| u8::try_from(b).ok()) {
                line.stop_bits = bits;
            }
            match s(&o["parity"]).as_deref() {
                None | Some("none") => {}
                Some("odd") => line.parity = Parity::Odd,
                Some("even") => line.parity = Parity::Even,
                Some(other) => out.warnings.push(Warning::about(
                    &id,
                    &name,
                    WarningKind::BadValue {
                        field: "parity".into(),
                        value: other.into(),
                    },
                )),
            }
            if o["rtscts"].as_bool() == Some(true) {
                line.flow = FlowControl::Hardware;
            } else if o["xon"].as_bool() == Some(true) || o["xoff"].as_bool() == Some(true) {
                line.flow = FlowControl::Software;
            }
            out.hosts.push(Host {
                id,
                label: name,
                address: s(&o["port"]).unwrap_or_default(),
                group,
                settings: Settings {
                    protocol: Some(Protocol::Serial),
                    serial: Some(line),
                    ..Settings::default()
                },
                ..Host::default()
            });
            continue;
        }
        let mut settings = Settings {
            user: Some(s(&o["user"]).unwrap_or_else(|| "root".into())),
            ..Settings::default()
        };
        if let Some(port) = n(&o["port"]) {
            match u16::try_from(port) {
                Ok(22) => {}
                Ok(p) if p > 0 => settings.port = Some(p),
                _ => out.warnings.push(Warning::about(
                    &id,
                    &name,
                    WarningKind::BadValue {
                        field: "port".into(),
                        value: port.to_string(),
                    },
                )),
            }
        }
        let mut keys = Vec::new();
        for k in o["privateKeys"]
            .as_vec()
            .into_iter()
            .flatten()
            .filter_map(s)
        {
            if let Some(path) = k.strip_prefix("file://") {
                keys.push(KeyRef::Path(text::percent_decode(path)));
            } else {
                out.warnings.push(Warning::about(
                    &id,
                    &name,
                    WarningKind::Unsupported(Missing::TabbyVaultKey),
                ));
            }
        }
        if o["agentForward"].as_bool() == Some(true) {
            settings.agent_forward = Some(true);
        }
        if o["x11"].as_bool() == Some(true) {
            out.warnings.push(Warning::about(
                &id,
                &name,
                WarningKind::Unsupported(Missing::X11),
            ));
        }
        if let Some(cmd) = s(&o["proxyCommand"]) {
            out.warnings
                .push(Warning::about(&id, &name, WarningKind::ProxyCommand(cmd)));
        }
        let server = |host: &str, port: &str, default: u16| {
            s(&o[host]).map(|host| ProxyServer {
                host,
                port: n(&o[port])
                    .and_then(|p| u16::try_from(p).ok())
                    .unwrap_or(default),
                user: None,
                extra: Default::default(),
            })
        };
        if let Some(socks) = server("socksProxyHost", "socksProxyPort", 1080) {
            settings.proxy = Some(Proxy::Socks5(socks));
        } else if let Some(http) = server("httpProxyHost", "httpProxyPort", 8080) {
            settings.proxy = Some(Proxy::Http(http));
        }
        if o["scripts"].as_vec().is_some_and(|v| !v.is_empty()) {
            out.warnings
                .push(Warning::about(&id, &name, WarningKind::StartupCommand));
        }
        if s(&o["password"]).is_some() {
            out.passwords += 1;
        }
        for f in o["forwardedPorts"].as_vec().into_iter().flatten() {
            let kind = s(&f["type"]).unwrap_or_default().to_ascii_lowercase();
            let known = match kind.as_str() {
                "remote" => Some(ForwardKind::Remote),
                "dynamic" => Some(ForwardKind::Dynamic),
                "local" | "" => Some(ForwardKind::Local),
                _ => None,
            };
            let port = n(&f["port"]).and_then(|p| u16::try_from(p).ok());
            // Without a port, [`Bundle::normalize`] leaves it out and says
            // so: it is not to come in as something else.
            let port = known.and(port).unwrap_or(0);
            let kind = known.unwrap_or(ForwardKind::Local);
            let dynamic = kind == ForwardKind::Dynamic;
            out.tunnels.push(Tunnel {
                host: id.clone(),
                label: s(&f["description"]).unwrap_or_default(),
                kind,
                listen_address: s(&f["host"]).filter(|h| h != "127.0.0.1" && h != "localhost"),
                listen_port: port,
                dest_host: (!dynamic).then(|| s(&f["targetAddress"])).flatten(),
                dest_port: (!dynamic)
                    .then(|| n(&f["targetPort"]).and_then(|p| u16::try_from(p).ok()))
                    .flatten(),
                autostart: true,
            });
        }
        out.hosts.push(Host {
            id,
            label: name,
            address: s(&o["host"]).unwrap_or_default(),
            group,
            settings,
            jumps: s(&o["jumpHost"]).map(JumpRef::Host).into_iter().collect(),
            keys,
            ..Host::default()
        });
    }
    // A jump to a profile that is not there (or not SSH) cannot be kept.
    let ids: HashSet<String> = out.hosts.iter().map(|h| h.id.clone()).collect();
    for h in &mut out.hosts {
        let before = h.jumps.len();
        h.jumps
            .retain(|j| matches!(j, JumpRef::Host(id) if ids.contains(id)));
        if h.jumps.len() < before {
            out.warnings.push(Warning::about(
                &h.id,
                &h.label,
                WarningKind::Unsupported(Missing::JumpNotSsh),
            ));
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Aliases of aliases (the «billion laughs») fail before they are
    /// expanded; a few, as anyone writes them, pass.
    #[test]
    fn alias_bombs_are_refused() {
        let mut bomb = String::from("a: &a [x, x, x, x, x, x, x, x, x, x]\n");
        for (prev, name) in ["a", "b", "c", "d", "e", "f", "g", "h"]
            .iter()
            .zip(["b", "c", "d", "e", "f", "g", "h", "i"])
        {
            let refs = vec![format!("*{prev}"); 10].join(", ");
            bomb.push_str(&format!("{name}: &{name} [{refs}]\n"));
        }
        bomb.push_str("profiles: []\nversion: 1\n");
        let err = parse(bomb.as_bytes()).unwrap_err();
        assert!(err.contains("aliases"), "{err}");

        // One text a thousand times: few nodes, and too much to copy.
        let copies = |n: usize| {
            let (text, refs) = ("x".repeat(100_000), vec!["*a"; n].join(", "));
            format!("a: &a {text}\nb: [{refs}]\nprofiles: []\nversion: 1\n")
        };
        assert!(parse(copies(10).as_bytes()).is_ok());
        let err = parse(copies(1000).as_bytes()).unwrap_err();
        assert!(err.contains("aliases"), "{err}");

        let fine = "base: &base {type: ssh}\nprofiles:\n  - <<: *base\n    name: a\n  - name: b\n    options: *base\nversion: 1\n";
        assert!(check(fine).unwrap() < 40);
        assert!(parse(fine.as_bytes()).is_ok());
    }

    /// The levels an alias brings count too: a few lines of them nest as
    /// deep as anyone likes.
    #[test]
    fn nesting_has_a_limit() {
        let nested = |n: usize, inside: &str| format!("{}{inside}{}", "[".repeat(n), "]".repeat(n));
        // Inside the mapping, which is the first level.
        let at = |n: usize| format!("profiles: {}\nversion: 1\n", nested(n - 1, "a"));
        assert!(parse(at(MAX_DEPTH).as_bytes()).is_ok());
        let err = parse(at(MAX_DEPTH + 1).as_bytes()).unwrap_err();
        assert!(err.contains("deep"), "{err}");
        // As blocks, and closed again before the next.
        let block = |n: usize| {
            let one = format!("  - {}a\n", "- ".repeat(n - 2));
            format!("profiles:\n{}version: 1\n", one.repeat(3))
        };
        assert!(parse(block(MAX_DEPTH).as_bytes()).is_ok());
        assert!(parse(block(MAX_DEPTH + 1).as_bytes()).is_err());

        let aliases = |n: usize| {
            let (first, second) = (nested(n, "x"), nested(n, "*a"));
            format!("a: &a {first}\nb: &b {second}\nprofiles: *b\nversion: 1\n")
        };
        assert!(parse(aliases(30).as_bytes()).is_ok());
        let err = parse(aliases(40).as_bytes()).unwrap_err();
        assert!(err.contains("deep"), "{err}");
    }

    /// A tunnel is not lost without a word because of its port, nor taken
    /// for another kind.
    #[test]
    fn a_tunnel_that_cannot_be_read_is_said() {
        let forward = |name: &str, kind: &str, port: &str| {
            format!(
                "      - {{type: {kind}, host: 127.0.0.1, port: {port}, targetAddress: db, \
                 targetPort: 5432, description: {name}}}\n"
            )
        };
        let config = String::from(
            "version: 8\nprofiles:\n- id: 'ssh:custom:web:1'\n  type: ssh\n  name: web\n  \
             options:\n    host: web.example.com\n    forwardedPorts:\n",
        ) + &forward("ok", "Remote", "8080")
            + &forward("lower", "remote", "8081")
            + &forward("big", "Remote", "70000")
            + &forward("none", "Remote", "null")
            + &forward("other", "Sideways", "8082");
        let mut b = parse(config.as_bytes()).unwrap();
        b.normalize();
        let brought: Vec<_> = b
            .tunnels
            .iter()
            .map(|t| (t.label.as_str(), t.kind))
            .collect();
        let remote = |name| (name, ForwardKind::Remote);
        assert_eq!(brought, ["ok", "lower"].map(remote));
        let id = &b.hosts[0].id;
        let broken = |name: &str| Warning::about(id, name, WarningKind::BrokenTunnel);
        assert_eq!(b.warnings, ["big", "none", "other"].map(broken));
    }

    const CONFIG: &str = r#"version: 8
groups:
  - id: g1
    name: Production
  - id: g2
    name: Databases
    parentGroupId: g1
profiles:
  - id: ssh:custom:bastion:aaaa
    type: ssh
    name: bastion
    group: g1
    options:
      host: bastion.example.com
      user: ana
  - id: ssh:custom:db-01:bbbb
    type: ssh
    name: db-01
    group: g2
    options:
      host: db01.example.com
      port: 2222
      privateKeys:
        - file:///home/ana/.ssh/id%20ed25519
        - vault://abc
      jumpHost: ssh:custom:bastion:aaaa
      agentForward: true
      socksProxyHost: socks.example.com
      forwardedPorts:
        - type: Local
          host: 127.0.0.1
          port: 5432
          targetAddress: localhost
          targetPort: 5432
          description: pg
        - type: Dynamic
          host: 0.0.0.0
          port: 1080
          targetAddress: ''
          targetPort: 0
  - id: local:zsh
    type: local
    name: zsh
  - id: old
    type: ssh
    name: legacy
    group: Old
    options:
      host: old.example.com
      user: root
  - id: telnet:sw
    type: telnet
    name: switch
    group: g1
    options:
      host: 10.0.9.2
      port: 23
  - id: serial:console
    type: serial
    name: console
    options:
      port: /dev/ttyUSB0
      baudrate: 115200
      databits: 8
      stopbits: 1
      parity: even
      rtscts: true
"#;

    /// A profile copied by hand keeps its id.
    #[test]
    fn twins_keep_their_own_tunnels() {
        let config = r#"
version: 8
profiles:
  - id: x
    type: ssh
    name: web
    options:
      host: a.example.com
      forwardedPorts: [{type: Dynamic, port: 1111}]
  - id: x
    type: ssh
    name: web copy
    options:
      host: b.example.com
      jumpHost: x
      forwardedPorts: [{type: Dynamic, port: 2222}]
"#;
        let b = parse(config.as_bytes()).unwrap();
        let hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.id.as_str(), h.address.as_str()))
            .collect();
        assert_eq!(hosts, [("x", "a.example.com"), ("x#2", "b.example.com")]);
        let tunnels: Vec<_> = b
            .tunnels
            .iter()
            .map(|t| (t.host.as_str(), t.listen_port))
            .collect();
        assert_eq!(tunnels, [("x", 1111), ("x#2", 2222)]);
        assert_eq!(b.hosts[1].jumps, [JumpRef::Host("x".into())]);
    }

    #[test]
    fn profiles_groups_jumps_and_forwards() {
        assert!(sniff(CONFIG));
        let b = parse(CONFIG.as_bytes()).unwrap();
        assert_eq!(b.hosts.len(), 5);
        let switch = &b.hosts[3];
        assert_eq!(switch.unsupported, None);
        assert_eq!(switch.group.as_deref(), Some("g1"));
        assert_eq!(switch.settings.protocol, Some(Protocol::Telnet));
        assert_eq!(switch.settings.port, Some(23));
        let console = &b.hosts[4];
        assert_eq!(console.address, "/dev/ttyUSB0");
        assert_eq!(
            console.settings.serial,
            Some(SerialLine {
                baud: 115_200,
                parity: Parity::Even,
                flow: FlowControl::Hardware,
                ..SerialLine::default()
            })
        );
        let db = &b.hosts[1];
        assert_eq!(db.group.as_deref(), Some("g2"));
        assert_eq!(db.settings.user.as_deref(), Some("root"));
        assert_eq!(db.settings.port, Some(2222));
        assert_eq!(db.keys, [KeyRef::Path("/home/ana/.ssh/id ed25519".into())]);
        assert_eq!(db.jumps, [JumpRef::Host("ssh:custom:bastion:aaaa".into())]);
        assert!(matches!(&db.settings.proxy, Some(Proxy::Socks5(p)) if p.port == 1080));
        assert_eq!(b.tunnels.len(), 2);
        assert_eq!(b.tunnels[1].listen_address.as_deref(), Some("0.0.0.0"));
        assert!(b.tunnels.iter().all(|t| t.autostart));
        // A group named, as before config version 5.
        assert_eq!(b.hosts[2].group.as_deref(), Some("Old"));
        assert!(b.groups.iter().any(|g| g.id == "Old"));
        assert_eq!(b.groups[1].parent.as_deref(), Some("g1"));
    }

    /// A ProxyCommand from another program's file is not taken: it would
    /// run here. The report says it, with the command.
    #[test]
    fn a_proxy_command_is_left_out_and_said() {
        let config = "version: 5\nprofiles:\n  - id: p\n    type: ssh\n    name: edge\n    options:\n      host: edge.example.com\n      proxyCommand: nc -X connect -x proxy:3128 %h %p\n";
        let b = parse(config.as_bytes()).unwrap();
        assert_eq!(b.hosts[0].settings.route, None);
        assert!(b.warnings.contains(&Warning::about(
            "p",
            "edge",
            WarningKind::ProxyCommand("nc -X connect -x proxy:3128 %h %p".into())
        )));
    }

    #[test]
    fn an_encrypted_config_is_refused() {
        let err = parse(b"encrypted: true\nvault:\n  contents: abc\n").unwrap_err();
        assert!(err.contains("encrypted"), "{err}");
    }
}
