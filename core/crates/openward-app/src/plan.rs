//! From a saved host to the hops a connection goes through, with every
//! setting resolved and expanded.
//!
//! A host whose route jumps through other hosts gets their chains first: a
//! jump through a saved host brings that host's own route and settings
//! along. A `ProxyCommand` only applies to the first hop; further in, a host
//! is reached through the hop before it.

use std::path::{Path, PathBuf};
use std::time::Duration;

use openward_vault::proto::{Agent, HostKeyPolicy, ItemId, Jump, Protocol, Proxy, Route, Settings};
use openward_vault::{Vault, defaults};

use crate::local::{Local, Tokens};

/// More than this is a mistake, not a network.
const MAX_HOPS: usize = 16;

/// Keys OpenSSH tries when no `IdentityFile` is set, in its order (the
/// ones that exist).
const DEFAULT_KEYS: &[&str] = &["id_ed25519", "id_ecdsa", "id_rsa"];

#[derive(Clone, Debug, PartialEq)]
pub struct Hop {
    /// What the UI calls this hop: the host's label, or the address.
    pub label: String,
    pub host: Option<ItemId>,
    pub address: String,
    pub port: u16,
    pub user: String,
    /// Private keys to try, in order; missing files are skipped.
    pub identity_files: Vec<PathBuf>,
    pub certificate_files: Vec<PathBuf>,
    pub identities_only: bool,
    pub agent: Option<PathBuf>,
    /// Only on the first hop.
    pub proxy_command: Option<String>,
    /// Only on the first hop, never with a `proxy_command`.
    pub proxy: Option<openward_ssh::proxy::Proxy>,
    pub keepalive: Option<Duration>,
    /// How long the server has to answer while connecting.
    pub connect_timeout: Option<Duration>,
    pub host_key_policy: HostKeyPolicy,
    /// OpenSSH's `known_hosts` files to trust as well: the user's, then
    /// the system's. Missing ones read as empty.
    pub known_hosts: Vec<PathBuf>,
    /// Allow `ssh-rsa` signatures (SHA-1), of the host's key and the user's.
    pub legacy_host_keys: bool,
    /// Read `/etc/os-release` once connected, to tell the system.
    pub read_os_release: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    /// Jump hosts first, the target last. The jumps are always SSH.
    pub hops: Vec<Hop>,
    /// How the target is reached: SSH or Telnet. A serial host has no
    /// plan: nothing goes over a network.
    pub protocol: Protocol,
    pub term: String,
    pub env: Vec<(String, String)>,
    /// Forward the target's agent requests to the last hop's agent.
    pub agent_forward: bool,
    /// The shell goes inside tmux, to come back to it.
    pub persistent: bool,
    /// The shell goes over Mosh, started with this program (SSH only).
    pub mosh: Option<String>,
    /// The target's character set and Backspace.
    pub coding: crate::charset::Coding,
}

/// The trust and authentication authority under which an SSH connection
/// was made. Routing equivalence alone is not enough to share a session:
/// two saved hosts can name the same server while deliberately using
/// different pins, identities, agents, or proxy configuration.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct ReuseProfile {
    hops: Vec<ReuseHop>,
    agent_forward: bool,
}

#[derive(Clone, Debug, PartialEq)]
struct ReuseHop {
    host: Option<ItemId>,
    address: String,
    port: u16,
    user: String,
    identity_files: Vec<PathBuf>,
    certificate_files: Vec<PathBuf>,
    identities_only: bool,
    agent: Option<PathBuf>,
    proxy_command: Option<String>,
    proxy: Option<openward_ssh::proxy::Proxy>,
    host_key_policy: HostKeyPolicy,
    known_hosts: Vec<PathBuf>,
    legacy_host_keys: bool,
}

#[derive(Debug, thiserror::Error)]
pub enum PlanError {
    #[error(transparent)]
    Vault(#[from] openward_vault::Error),
    #[error("the jumps of {0} go round in a loop")]
    JumpLoop(String),
    #[error("too many jumps")]
    TooManyHops,
    /// The `%h`, `%r` or `%n` a `ProxyCommand` uses has characters a
    /// shell would run.
    #[error("the ProxyCommand of {label} would pass %{token} with characters a shell runs")]
    UnsafeToken { label: String, token: char },
    /// What only SSH does (files, tunnels, a jump) asked of a Telnet or
    /// serial host.
    #[error("{0} is not reached by SSH")]
    NotSsh(String),
}

impl Plan {
    /// Who connects where, and through what, for route-scoped UI state.
    /// Connection reuse additionally requires [`Self::reuse_profile`].
    pub fn key(&self) -> String {
        let key = self.ssh_key();
        match self.protocol {
            Protocol::Ssh => key,
            _ => format!("telnet {key}"),
        }
    }

    fn ssh_key(&self) -> String {
        let hops: Vec<String> = self
            .hops
            .iter()
            .map(|h| format!("{}@{}:{}", h.user, h.address, h.port))
            .collect();
        let first = self.hops.first();
        match (
            first.and_then(|h| h.proxy_command.as_deref()),
            first.and_then(|h| h.proxy.as_ref()),
        ) {
            (Some(command), _) => format!("{} via {command}", hops.join(" > ")),
            (None, Some(p)) => format!("{} via proxy {}", hops.join(" > "), p.address()),
            (None, None) => hops.join(" > "),
        }
    }

    pub(crate) fn reuse_profile(&self) -> ReuseProfile {
        ReuseProfile {
            hops: self
                .hops
                .iter()
                .map(|hop| ReuseHop {
                    host: hop.host,
                    address: hop.address.clone(),
                    port: hop.port,
                    user: hop.user.clone(),
                    identity_files: hop.identity_files.clone(),
                    certificate_files: hop.certificate_files.clone(),
                    identities_only: hop.identities_only,
                    agent: hop.agent.clone(),
                    proxy_command: hop.proxy_command.clone(),
                    proxy: hop.proxy.clone(),
                    host_key_policy: hop.host_key_policy,
                    known_hosts: hop.known_hosts.clone(),
                    legacy_host_keys: hop.legacy_host_keys,
                })
                .collect(),
            agent_forward: self.agent_forward,
        }
    }

    /// To an address that is not saved: one hop, with the default settings
    /// and the user and port given.
    pub fn for_address(
        address: &str,
        user: Option<String>,
        port: Option<u16>,
        protocol: Protocol,
        local: &Local,
    ) -> Self {
        let settings = defaults();
        let bare = Settings {
            user,
            port: port.or((protocol == Protocol::Telnet).then_some(openward_vault::TELNET_PORT)),
            ..defaults()
        };
        let target = hop(address, None, address, &bare, local, true)
            .expect("an address alone has no ProxyCommand");
        let coding = crate::charset::Coding::of(&settings);
        Self {
            term: settings.term.unwrap_or_else(|| "xterm-256color".into()),
            env: settings.env.unwrap_or_default().into_iter().collect(),
            agent_forward: settings.agent_forward.unwrap_or(false)
                && target.agent.is_some()
                && protocol == Protocol::Ssh,
            persistent: settings.persistent_session.unwrap_or(false) && protocol == Protocol::Ssh,
            hops: vec![target],
            protocol,
            mosh: None,
            coding,
        }
    }

    /// This plan, if it is SSH: for what Telnet cannot do (files,
    /// tunnels, the server's system).
    pub fn ssh(self) -> Result<Self, PlanError> {
        match self.protocol {
            Protocol::Ssh => Ok(self),
            _ => Err(PlanError::NotSsh(
                self.hops
                    .last()
                    .map(|h| h.label.clone())
                    .unwrap_or_default(),
            )),
        }
    }

    pub fn for_host(vault: &Vault, host: ItemId, local: &Local) -> Result<Self, PlanError> {
        let settings = vault.effective(host)?.settings;
        let protocol = settings.protocol.unwrap_or(Protocol::Ssh);
        if protocol == Protocol::Serial {
            return Err(PlanError::NotSsh(vault.host(host)?.label.clone()));
        }
        let mut hops = Vec::new();
        chain(vault, host, local, &mut Vec::new(), &mut hops)?;
        // The proxy goes in front of the first connection: the first hop's,
        // or else the target's (a group with a proxy whose hosts jump).
        if let Some(first) = hops.first_mut()
            && first.proxy_command.is_none()
        {
            let chosen = match first.host {
                Some(id) => vault.effective(id)?.settings.proxy,
                None => None,
            }
            .or_else(|| settings.proxy.clone());
            first.proxy = chosen.and_then(proxy_of);
        }
        let target = hops.last().expect("the chain ends with the host");
        let coding = crate::charset::Coding::of(&settings);
        Ok(Self {
            term: settings.term.unwrap_or_else(|| "xterm-256color".into()),
            env: settings.env.unwrap_or_default().into_iter().collect(),
            agent_forward: settings.agent_forward.unwrap_or(false)
                && target.agent.is_some()
                && protocol == Protocol::Ssh,
            persistent: settings.persistent_session.unwrap_or(false) && protocol == Protocol::Ssh,
            mosh: (settings.mosh == Some(true) && protocol == Protocol::Ssh).then(|| {
                settings
                    .mosh_server
                    .clone()
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or_else(|| "mosh-server".into())
            }),
            coding,
            hops,
            protocol,
        })
    }
}

fn chain(
    vault: &Vault,
    id: ItemId,
    local: &Local,
    visiting: &mut Vec<ItemId>,
    hops: &mut Vec<Hop>,
) -> Result<(), PlanError> {
    let host = vault.host(id)?;
    if visiting.contains(&id) {
        return Err(PlanError::JumpLoop(host.label.clone()));
    }
    visiting.push(id);
    let settings = vault.effective(id)?.settings;
    if let Some(Route::Jump(jumps)) = &settings.route {
        for jump in jumps {
            match jump {
                Jump::Host(jid) => {
                    let through = vault.effective(*jid)?.settings.protocol;
                    if through.is_some_and(|p| p != Protocol::Ssh) {
                        return Err(PlanError::NotSsh(vault.host(*jid)?.label.clone()));
                    }
                    chain(vault, *jid, local, visiting, hops)?;
                }
                Jump::Address {
                    host, user, port, ..
                } => {
                    let bare = Settings {
                        user: user.clone(),
                        port: *port,
                        ..defaults()
                    };
                    hops.push(hop(host, None, host, &bare, local, hops.is_empty())?);
                }
            }
            if hops.len() > MAX_HOPS {
                return Err(PlanError::TooManyHops);
            }
        }
    }
    hops.push(hop(
        &host.label,
        Some(id),
        &host.address,
        &settings,
        local,
        hops.is_empty(),
    )?);
    visiting.pop();
    Ok(())
}

fn proxy_of(p: Proxy) -> Option<openward_ssh::proxy::Proxy> {
    use openward_ssh::proxy::ProxyKind;
    let (kind, server) = match p {
        Proxy::None => return None,
        Proxy::Http(s) => (ProxyKind::Http, s),
        Proxy::Socks5(s) => (ProxyKind::Socks5, s),
    };
    Some(openward_ssh::proxy::Proxy {
        kind,
        host: server.host,
        port: server.port,
        user: server.user,
        password: None,
    })
}

/// One hop from complete settings (defaults included).
fn hop(
    label: &str,
    host: Option<ItemId>,
    address: &str,
    s: &Settings,
    local: &Local,
    first: bool,
) -> Result<Hop, PlanError> {
    let user = s.user.clone().unwrap_or_else(|| local.user.clone());
    let port = s.port.unwrap_or(22);
    let t = Tokens {
        host: address,
        port,
        user: &user,
        alias: label,
    };
    let identity_files = match &s.identity_files {
        Some(files) => files
            .iter()
            .map(|f| {
                if f.starts_with("vault:") || f.starts_with("enclave:") {
                    PathBuf::from(f)
                } else {
                    local.path(f, &t)
                }
            })
            .collect(),
        None => DEFAULT_KEYS.iter().map(|k| local.ssh_dir.join(k)).collect(),
    };
    let files = |set: &Option<Vec<String>>, dir: &Path, defaults: [&str; 2]| match set {
        Some(files) => files.iter().map(|f| local.path(f, &t)).collect(),
        None => defaults.iter().map(|f| dir.join(f)).collect::<Vec<_>>(),
    };
    let mut known_hosts = files(
        &s.known_hosts_files,
        &local.ssh_dir,
        ["known_hosts", "known_hosts2"],
    );
    known_hosts.extend(files(
        &s.global_known_hosts_files,
        &local.system_ssh_dir,
        ["ssh_known_hosts", "ssh_known_hosts2"],
    ));
    let agent = match s.agent.as_ref().unwrap_or(&Agent::System) {
        Agent::Off => None,
        Agent::System => local.agent.clone(),
        Agent::Socket(path) => Some(local.path(path, &t)),
    };
    let proxy_command = match &s.route {
        Some(Route::Command(c)) if first => {
            Some(
                local
                    .command(c, &t)
                    .map_err(|token| PlanError::UnsafeToken {
                        label: label.to_owned(),
                        token,
                    })?,
            )
        }
        _ => None,
    };
    Ok(Hop {
        label: label.to_owned(),
        host,
        address: address.to_owned(),
        port,
        identity_files,
        certificate_files: s
            .certificate_files
            .iter()
            .flatten()
            .map(|f| local.path(f, &t))
            .collect(),
        identities_only: s.identities_only.unwrap_or(false),
        agent,
        proxy_command,
        proxy: None,
        keepalive: s
            .keepalive_secs
            .filter(|&k| k > 0)
            .map(|k| Duration::from_secs(u64::from(k))),
        connect_timeout: Some(Duration::from_secs(u64::from(
            s.connect_timeout_secs.unwrap_or(15).max(1),
        ))),
        host_key_policy: s.host_key_policy.unwrap_or(HostKeyPolicy::Ask),
        known_hosts,
        legacy_host_keys: s.legacy_host_keys.unwrap_or(false),
        read_os_release: s.read_os_release.unwrap_or(false),
        user,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use openward_vault::proto::{Data, Group, Host};

    fn local() -> Local {
        Local {
            home: PathBuf::from("/home/ana"),
            user: "ana".into(),
            ssh_dir: PathBuf::from("/home/ana/.ssh"),
            system_ssh_dir: PathBuf::from("/etc/ssh"),
            agent: Some(PathBuf::from("/tmp/agent.sock")),
        }
    }

    fn host(v: &mut Vault, label: &str, group: Option<ItemId>, settings: Settings) -> ItemId {
        v.create(Data::Host(Host {
            label: label.into(),
            address: format!("{label}.example.com"),
            group,
            settings,
            ..Host::default()
        }))
        .unwrap()
    }

    #[test]
    fn an_address_gets_one_hop_with_the_defaults() {
        let plan = Plan::for_address(
            "10.0.0.7",
            Some("root".into()),
            Some(2222),
            Protocol::Ssh,
            &local(),
        );
        let [hop] = plan.hops.as_slice() else {
            panic!("one hop: {plan:?}")
        };
        assert_eq!(
            (
                hop.label.as_str(),
                hop.address.as_str(),
                hop.user.as_str(),
                hop.port
            ),
            ("10.0.0.7", "10.0.0.7", "root", 2222)
        );
        assert_eq!(hop.host, None);
        assert_eq!(
            hop.identity_files[0],
            PathBuf::from("/home/ana/.ssh/id_ed25519")
        );

        let bare = Plan::for_address("db", None, None, Protocol::Ssh, &local());
        assert_eq!((bare.hops[0].user.as_str(), bare.hops[0].port), ("ana", 22));
    }

    /// OpenSSH's `known_hosts` files: the user's and the system's, or
    /// those the settings name instead (`none` names none).
    #[test]
    fn known_hosts_files_default_to_openssh_s() {
        let mut v = Vault::open_in_memory().unwrap();
        let plain = host(&mut v, "plain", None, Settings::default());
        let hop = &Plan::for_host(&v, plain, &local()).unwrap().hops[0];
        assert_eq!(
            hop.known_hosts,
            [
                "/home/ana/.ssh/known_hosts",
                "/home/ana/.ssh/known_hosts2",
                "/etc/ssh/ssh_known_hosts",
                "/etc/ssh/ssh_known_hosts2",
            ]
            .map(PathBuf::from)
        );
        let lab = host(
            &mut v,
            "lab",
            None,
            Settings {
                known_hosts_files: Some(vec!["~/.ssh/known_hosts_%n".into()]),
                global_known_hosts_files: Some(vec![]),
                ..Settings::default()
            },
        );
        let hop = &Plan::for_host(&v, lab, &local()).unwrap().hops[0];
        assert_eq!(
            hop.known_hosts,
            [PathBuf::from("/home/ana/.ssh/known_hosts_lab")]
        );
    }

    #[test]
    fn a_direct_host_gets_defaults_and_inherited_settings() {
        let mut v = Vault::open_in_memory().unwrap();
        let g = v
            .create(Data::Group(Group {
                name: "prod".into(),
                settings: Settings {
                    user: Some("deploy".into()),
                    identity_files: Some(vec!["~/.ssh/prod_%n".into()]),
                    env: Some([("LANG".to_owned(), "C.UTF-8".to_owned())].into()),
                    agent_forward: Some(true),
                    ..Settings::default()
                },
                ..Group::default()
            }))
            .unwrap();
        let web = host(&mut v, "web", Some(g), Settings::default());
        let plan = Plan::for_host(&v, web, &local()).unwrap();
        assert_eq!(plan.hops.len(), 1);
        let hop = &plan.hops[0];
        assert_eq!((hop.address.as_str(), hop.port), ("web.example.com", 22));
        assert_eq!(hop.user, "deploy");
        assert_eq!(
            hop.identity_files,
            [PathBuf::from("/home/ana/.ssh/prod_web")]
        );
        assert_eq!(hop.agent, Some(PathBuf::from("/tmp/agent.sock")));
        assert_eq!(hop.keepalive, Some(Duration::from_secs(10)));
        assert_eq!(hop.host_key_policy, HostKeyPolicy::Ask);
        assert_eq!(plan.env, [("LANG".to_owned(), "C.UTF-8".to_owned())]);
        assert!(plan.agent_forward);
        assert_eq!(plan.term, "xterm-256color");

        let bare = host(&mut v, "bare", None, Settings::default());
        let hop = &Plan::for_host(&v, bare, &local()).unwrap().hops[0];
        assert_eq!(hop.user, "ana");
        assert_eq!(
            hop.identity_files[0],
            PathBuf::from("/home/ana/.ssh/id_ed25519")
        );
    }

    #[test]
    fn reuse_profile_separates_saved_hosts_trust_and_authentication() {
        use openward_ssh::proxy::{Proxy as SshProxy, ProxyKind};

        let mut v = Vault::open_in_memory().unwrap();
        let host_id = host(&mut v, "shared", None, Settings::default());
        let base = Plan::for_host(&v, host_id, &local()).unwrap();
        let other = host(&mut v, "other", None, Settings::default());
        let profile = base.reuse_profile();
        let separate = |plan: Plan| assert_ne!(profile, plan.reuse_profile());

        let mut changed = base.clone();
        changed.hops[0].host = Some(other);
        separate(changed);

        // What is left on its connection is of that server, and that person's.
        let mut changed = base.clone();
        changed.hops[0].address = "192.0.2.77".into();
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].port += 1;
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].user.push('2');
        separate(changed);

        let mut changed = base.clone();
        changed.hops.insert(0, changed.hops[0].clone());
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].host_key_policy = HostKeyPolicy::Strict;
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].known_hosts = vec![PathBuf::from("/strict/known_hosts")];
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].identity_files = vec![PathBuf::from("/keys/restricted")];
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].certificate_files = vec![PathBuf::from("/keys/restricted-cert.pub")];
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].identities_only = !changed.hops[0].identities_only;
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].agent = Some(PathBuf::from("/tmp/other-agent.sock"));
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].legacy_host_keys = !changed.hops[0].legacy_host_keys;
        separate(changed);

        let mut changed = base.clone();
        changed.hops[0].proxy = Some(SshProxy {
            kind: ProxyKind::Socks5,
            host: "proxy.example.com".into(),
            port: 1080,
            user: Some("ana".into()),
            password: None,
        });
        separate(changed);

        let mut changed = base.clone();
        changed.agent_forward = !changed.agent_forward;
        separate(changed);

        let mut ordinary = base.clone();
        ordinary.term = "screen".into();
        ordinary.hops[0].keepalive = Some(Duration::from_secs(60));
        ordinary.hops[0].read_os_release = !ordinary.hops[0].read_os_release;
        assert_eq!(profile, ordinary.reuse_profile());
    }

    #[test]
    fn jumps_bring_their_own_chains() {
        let mut v = Vault::open_in_memory().unwrap();
        let edge = host(
            &mut v,
            "edge",
            None,
            Settings {
                route: Some(Route::Command(
                    "cloudflared access ssh --hostname %h".into(),
                )),
                ..Settings::default()
            },
        );
        let bastion = host(
            &mut v,
            "bastion",
            None,
            Settings {
                user: Some("jump".into()),
                route: Some(Route::Jump(vec![Jump::Host(edge)])),
                ..Settings::default()
            },
        );
        let db = host(
            &mut v,
            "db",
            None,
            Settings {
                route: Some(Route::Jump(vec![
                    Jump::Host(bastion),
                    Jump::Address {
                        host: "10.0.0.9".into(),
                        user: Some("ops".into()),
                        port: Some(2200),
                        extra: Default::default(),
                    },
                ])),
                agent: Some(Agent::Off),
                agent_forward: Some(true),
                ..Settings::default()
            },
        );
        let plan = Plan::for_host(&v, db, &local()).unwrap();
        let labels: Vec<&str> = plan.hops.iter().map(|h| h.label.as_str()).collect();
        assert_eq!(labels, ["edge", "bastion", "10.0.0.9", "db"]);
        assert_eq!(
            plan.hops[0].proxy_command.as_deref(),
            Some("cloudflared access ssh --hostname edge.example.com")
        );
        assert_eq!(plan.hops[1].user, "jump");
        assert_eq!(plan.hops[1].proxy_command, None);
        assert_eq!(
            (plan.hops[2].user.as_str(), plan.hops[2].port),
            ("ops", 2200)
        );
        assert_eq!(plan.hops[3].agent, None);
        // No agent to forward.
        assert!(!plan.agent_forward);
    }

    #[test]
    fn the_proxy_goes_in_front_of_the_first_hop() {
        use openward_vault::proto::ProxyServer;
        let server = |host: &str| ProxyServer {
            host: host.into(),
            port: 3128,
            user: None,
            extra: Default::default(),
        };
        let mut v = Vault::open_in_memory().unwrap();
        let office = v
            .create(Data::Group(Group {
                name: "Oficina".into(),
                settings: Settings {
                    proxy: Some(Proxy::Http(server("proxy.oficina"))),
                    ..Settings::default()
                },
                ..Group::default()
            }))
            .unwrap();
        let plain = host(&mut v, "plain", Some(office), Settings::default());
        let plan = Plan::for_host(&v, plain, &local()).unwrap();
        let p = plan.hops[0].proxy.as_ref().unwrap();
        assert_eq!(
            (p.address(), p.kind),
            (
                "proxy.oficina:3128".into(),
                openward_ssh::proxy::ProxyKind::Http
            )
        );
        assert!(plan.key().ends_with("via proxy proxy.oficina:3128"));

        // A bastion outside the group: the target's proxy leads to it.
        let bastion = host(&mut v, "bastion", None, Settings::default());
        let jumping = host(
            &mut v,
            "web",
            Some(office),
            Settings {
                route: Some(Route::Jump(vec![Jump::Host(bastion)])),
                ..Settings::default()
            },
        );
        let plan = Plan::for_host(&v, jumping, &local()).unwrap();
        assert_eq!(plan.hops[0].label, "bastion");
        assert!(plan.hops[0].proxy.is_some());
        assert!(plan.hops[1].proxy.is_none());

        // The first hop's own choice wins, "none" included.
        let direct = host(
            &mut v,
            "inside",
            None,
            Settings {
                proxy: Some(Proxy::None),
                ..Settings::default()
            },
        );
        let via_direct = host(
            &mut v,
            "web2",
            Some(office),
            Settings {
                route: Some(Route::Jump(vec![Jump::Host(direct)])),
                ..Settings::default()
            },
        );
        assert!(
            Plan::for_host(&v, via_direct, &local()).unwrap().hops[0]
                .proxy
                .is_none()
        );

        // Never together with a ProxyCommand.
        let cmd = host(
            &mut v,
            "cmd",
            Some(office),
            Settings {
                route: Some(Route::Command("nc %h %p".into())),
                ..Settings::default()
            },
        );
        let plan = Plan::for_host(&v, cmd, &local()).unwrap();
        assert!(plan.hops[0].proxy.is_none() && plan.hops[0].proxy_command.is_some());
    }

    #[test]
    fn a_proxy_command_further_in_is_ignored() {
        let mut v = Vault::open_in_memory().unwrap();
        let cmd = host(
            &mut v,
            "cmd",
            None,
            Settings {
                route: Some(Route::Command("nc %h %p".into())),
                ..Settings::default()
            },
        );
        let target = host(
            &mut v,
            "target",
            None,
            Settings {
                route: Some(Route::Jump(vec![
                    Jump::Address {
                        host: "first".into(),
                        user: None,
                        port: None,
                        extra: Default::default(),
                    },
                    Jump::Host(cmd),
                ])),
                ..Settings::default()
            },
        );
        let plan = Plan::for_host(&v, target, &local()).unwrap();
        assert!(plan.hops.iter().all(|h| h.proxy_command.is_none()));
    }

    #[test]
    fn a_jump_loop_is_an_error() {
        let mut v = Vault::open_in_memory().unwrap();
        let a = host(&mut v, "a", None, Settings::default());
        let b = host(
            &mut v,
            "b",
            None,
            Settings {
                route: Some(Route::Jump(vec![Jump::Host(a)])),
                ..Settings::default()
            },
        );
        let Data::Host(mut ha) = v.get(a).unwrap().body.data.clone() else {
            unreachable!()
        };
        ha.settings.route = Some(Route::Jump(vec![Jump::Host(b)]));
        v.update(a, 1, Data::Host(ha)).unwrap();
        assert!(matches!(
            Plan::for_host(&v, b, &local()),
            Err(PlanError::JumpLoop(_))
        ));
    }

    /// A switch over Telnet behind an SSH bastion: the jump is SSH, the
    /// target Telnet on port 23, with nothing of SSH's that would not go.
    #[test]
    fn telnet_goes_through_ssh_jumps() {
        let mut v = Vault::open_in_memory().unwrap();
        let bastion = host(&mut v, "bastion", None, Settings::default());
        let switch = host(
            &mut v,
            "switch",
            None,
            Settings {
                protocol: Some(Protocol::Telnet),
                route: Some(Route::Jump(vec![Jump::Host(bastion)])),
                agent_forward: Some(true),
                persistent_session: Some(true),
                ..Settings::default()
            },
        );
        let plan = Plan::for_host(&v, switch, &local()).unwrap();
        assert_eq!(plan.protocol, Protocol::Telnet);
        assert_eq!(plan.hops.len(), 2);
        assert_eq!(plan.hops[0].port, 22);
        assert_eq!(plan.hops[1].port, 23);
        assert!(!plan.agent_forward && !plan.persistent);
        assert!(plan.key().starts_with("telnet "));
        assert!(matches!(plan.ssh(), Err(PlanError::NotSsh(l)) if l == "switch"));
        let quick = Plan::for_address("sw", None, None, Protocol::Telnet, &local());
        assert_eq!(quick.hops[0].port, 23);
    }

    /// Only SSH hosts are jumped through, and a serial host has no plan.
    #[test]
    fn jumps_and_plans_are_ssh_only() {
        let mut v = Vault::open_in_memory().unwrap();
        let telnet = host(
            &mut v,
            "old",
            None,
            Settings {
                protocol: Some(Protocol::Telnet),
                ..Settings::default()
            },
        );
        let behind = host(
            &mut v,
            "behind",
            None,
            Settings {
                route: Some(Route::Jump(vec![Jump::Host(telnet)])),
                ..Settings::default()
            },
        );
        assert!(matches!(
            Plan::for_host(&v, behind, &local()),
            Err(PlanError::NotSsh(l)) if l == "old"
        ));
        let console = host(
            &mut v,
            "console",
            None,
            Settings {
                protocol: Some(Protocol::Serial),
                ..Settings::default()
            },
        );
        assert!(matches!(
            Plan::for_host(&v, console, &local()),
            Err(PlanError::NotSsh(_))
        ));
        let ssh = host(&mut v, "web", None, Settings::default());
        assert!(Plan::for_host(&v, ssh, &local()).unwrap().ssh().is_ok());
    }
}
