//! Importing `~/.ssh/config` into the vault, in a group of its own.
//!
//! Aliases imported before are left alone, so edits made in Vaelik
//! survive a second import; only new aliases come in. Jumps to an alias
//! imported earlier point at that host.
//!
//! [`preview`] shows what an import would bring without touching the
//! vault, so the user can pick; picking a host brings the hosts it jumps
//! through along.
//!
//! Forwards come in as tunnels of their host, also for hosts imported
//! before (from a Vaelik without tunnels): a tunnel of the same alias,
//! kind and port is not brought twice.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

use vaelik_import::ssh_config::{self, Paths, SshConfig, Warning};
use vaelik_vault::Vault;
use vaelik_vault::proto::{
    Agent, Data, ForwardKind, Group, Host, ItemId, Jump, PortForward, Route, Source,
};

use crate::App;

/// The group imported hosts go to, at the top level.
pub const GROUP: &str = "~/.ssh/config";

#[derive(Debug)]
pub struct Report {
    pub group: ItemId,
    pub created: usize,
    /// Aliases already in the vault from an earlier import.
    pub skipped: usize,
    /// Tunnels created.
    pub tunnels: usize,
    /// Of those created, the hosts that forward the agent: their servers
    /// can use the user's keys. The file is the user's own, so it is
    /// honoured, and said.
    pub agent_forwards: usize,
    pub warnings: Vec<Warning>,
}

/// One alias as an import would bring it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Preview {
    pub alias: String,
    pub address: String,
    pub user: Option<String>,
    pub port: Option<u16>,
    /// What it jumps through, in order: aliases of the same file, or
    /// addresses.
    pub jumps: Vec<String>,
    /// Imported before: importing again leaves it as it is.
    pub existing: bool,
    /// Tunnels it would bring that are not in the vault yet.
    pub tunnels: usize,
    /// It would forward the agent to its server.
    pub agent_forward: bool,
}

/// Whether the host gives its server the use of the agent.
fn forwards_agent(h: &Host) -> bool {
    h.settings.agent_forward == Some(true) && h.settings.agent != Some(Agent::Off)
}

/// What [`ssh_config`] would bring in, in the file's order.
pub fn preview(vault: &Vault, config: &SshConfig) -> Vec<Preview> {
    let imported = ssh_config::import(config);
    let existing = existing_aliases(vault);
    let have = existing_tunnels(vault);
    let labels: HashMap<ItemId, &str> = imported
        .hosts
        .iter()
        .map(|(id, h)| (*id, h.label.as_str()))
        .collect();
    imported
        .hosts
        .iter()
        .map(|(_, h)| Preview {
            alias: h.label.clone(),
            address: h.address.clone(),
            user: h.settings.user.clone(),
            port: h.settings.port,
            jumps: match &h.settings.route {
                Some(Route::Jump(jumps)) => jumps
                    .iter()
                    .map(|j| match j {
                        Jump::Host(id) => labels.get(id).copied().unwrap_or_default().to_owned(),
                        Jump::Address { host, .. } => host.clone(),
                    })
                    .collect(),
                _ => Vec::new(),
            },
            existing: existing.contains_key(&h.label.to_lowercase()),
            tunnels: imported
                .forwards
                .iter()
                .filter(|f| labels.get(&f.host) == Some(&h.label.as_str()))
                .filter(|f| !have.contains(&tunnel_key(f)))
                .count(),
            agent_forward: forwards_agent(h),
        })
        .collect()
}

/// Imports `file`; with `only`, just those aliases (any case) and the
/// imported hosts they jump through.
pub fn ssh_config(
    vault: &mut Vault,
    config: &SshConfig,
    only: Option<&[String]>,
) -> vaelik_vault::Result<Report> {
    let mut imported = ssh_config::import(config);
    if let Some(only) = only {
        imported.hosts = select(imported.hosts, only);
        let kept: HashSet<String> = imported
            .hosts
            .iter()
            .map(|(_, h)| h.label.to_lowercase())
            .collect();
        imported.warnings.retain(|w| match w {
            Warning::JumpLossy { alias, .. } | Warning::JumpItself { alias } => {
                kept.contains(&alias.to_lowercase())
            }
            _ => true,
        });
    }

    let existing = existing_aliases(vault);
    // Fresh ids of aliases that already exist → the existing host.
    let remap: HashMap<ItemId, ItemId> = imported
        .hosts
        .iter()
        .filter_map(|(id, h)| existing.get(&h.label.to_lowercase()).map(|old| (*id, *old)))
        .collect();

    let found = vault
        .groups()
        .into_iter()
        .find(|(_, g)| g.parent.is_none() && g.name == GROUP)
        .map(|(id, _)| id);
    let group = found.unwrap_or_else(ItemId::new);
    let mut items = Vec::new();
    if found.is_none() {
        items.push((
            group,
            Data::Group(Group {
                name: GROUP.into(),
                ..Group::default()
            }),
        ));
    }
    let mut skipped = 0;
    let mut agent_forwards = 0;
    let kept: HashSet<ItemId> = imported.hosts.iter().map(|(id, _)| *id).collect();
    let mut have = existing_tunnels(vault);
    let mut tunnels = 0;
    for mut f in std::mem::take(&mut imported.forwards) {
        if !kept.contains(&f.host) || !have.insert(tunnel_key(&f)) {
            continue;
        }
        if let Some(old) = remap.get(&f.host) {
            f.host = *old;
        }
        items.push((ItemId::new(), Data::PortForward(f)));
        tunnels += 1;
    }
    for (id, mut host) in imported.hosts {
        if remap.contains_key(&id) {
            skipped += 1;
            continue;
        }
        host.group = Some(group);
        agent_forwards += usize::from(forwards_agent(&host));
        if let Some(Route::Jump(jumps)) = &mut host.settings.route {
            for jump in jumps {
                if let Jump::Host(target) = jump
                    && let Some(old) = remap.get(target)
                {
                    *target = *old;
                }
            }
        }
        items.push((id, Data::Host(host)));
    }
    let created = items.len() - usize::from(found.is_none()) - tunnels;
    if created + tunnels > 0 {
        vault.create_all(items)?;
    }
    Ok(Report {
        group,
        created,
        skipped,
        tunnels,
        agent_forwards,
        warnings: imported.warnings,
    })
}

/// An imported tunnel's alias, kind and port: one of each comes in once.
fn tunnel_key(f: &PortForward) -> (String, ForwardKind, u16) {
    let alias = match &f.source {
        Some(Source::SshConfig { alias, .. }) => alias.to_lowercase(),
        None => String::new(),
    };
    (alias, f.kind, f.listen_port)
}

/// Tunnels imported before.
fn existing_tunnels(vault: &Vault) -> HashSet<(String, ForwardKind, u16)> {
    vault
        .port_forwards()
        .into_iter()
        .filter(|(_, f)| f.source.is_some())
        .map(|(_, f)| tunnel_key(f))
        .collect()
}

/// Aliases imported before (lowercased) → their host.
fn existing_aliases(vault: &Vault) -> HashMap<String, ItemId> {
    vault
        .hosts()
        .into_iter()
        .filter_map(|(id, h)| match &h.source {
            Some(Source::SshConfig { alias, .. }) => Some((alias.to_lowercase(), id)),
            _ => None,
        })
        .collect()
}

/// The hosts named in `only` and, all the way down, the hosts they jump
/// through.
fn select(hosts: Vec<(ItemId, Host)>, only: &[String]) -> Vec<(ItemId, Host)> {
    let keep = {
        let by_id: HashMap<ItemId, &Host> = hosts.iter().map(|(id, h)| (*id, h)).collect();
        let mut keep: HashSet<ItemId> = hosts
            .iter()
            .filter(|(_, h)| only.iter().any(|a| a.eq_ignore_ascii_case(&h.label)))
            .map(|(id, _)| *id)
            .collect();
        let mut queue: Vec<ItemId> = keep.iter().copied().collect();
        while let Some(id) = queue.pop() {
            if let Some(Route::Jump(jumps)) = &by_id[&id].settings.route {
                for jump in jumps {
                    if let Jump::Host(target) = jump
                        && by_id.contains_key(target)
                        && keep.insert(*target)
                    {
                        queue.push(*target);
                    }
                }
            }
        }
        keep
    };
    hosts
        .into_iter()
        .filter(|(id, _)| keep.contains(id))
        .collect()
}

impl App {
    /// What importing `file` (or `~/.ssh/config`) would bring.
    pub fn preview_ssh_config(&self, file: Option<&Path>) -> Vec<Preview> {
        let (paths, file) = self.ssh_config_file(file);
        // Read before taking the vault: the file and its Includes.
        let config = SshConfig::load(&file, &paths);
        preview(&self.vault(), &config)
    }

    /// Imports `file`, or `~/.ssh/config`; with `only`, just those aliases
    /// and the hosts they jump through.
    pub fn import_ssh_config(
        &self,
        file: Option<&Path>,
        only: Option<&[String]>,
    ) -> vaelik_vault::Result<Report> {
        let (paths, file) = self.ssh_config_file(file);
        let config = SshConfig::load(&file, &paths);
        ssh_config(&mut self.vault(), &config, only)
    }

    fn ssh_config_file(&self, file: Option<&Path>) -> (Paths, PathBuf) {
        let paths = Paths {
            home: self.local.home.clone(),
            ssh_dir: self.local.ssh_dir.clone(),
        };
        let file = file.map_or_else(|| paths.user_config(), Path::to_owned);
        (paths, file)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_second_import_brings_only_new_aliases() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(&paths.ssh_dir).unwrap();
        let file = paths.user_config();
        std::fs::write(
            &file,
            "Host bastion\n  User ops\nHost web\n  ProxyJump bastion\n",
        )
        .unwrap();

        let mut vault = Vault::open_in_memory().unwrap();
        let first = ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();
        assert_eq!((first.created, first.skipped), (2, 0));

        // Edited in Vaelik: must survive the next import.
        let (bastion, _) = vault
            .hosts()
            .into_iter()
            .find(|(_, h)| h.label == "bastion")
            .unwrap();
        let Data::Host(mut h) = vault.get(bastion).unwrap().body.data.clone() else {
            unreachable!()
        };
        h.address = "bastion.example.com".into();
        vault.update(bastion, 1, Data::Host(h)).unwrap();

        std::fs::write(
            &file,
            "Host bastion\n  User ops\nHost web\n  ProxyJump bastion\nHost db\n  ProxyJump bastion\n",
        )
        .unwrap();
        let second = ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();
        assert_eq!((second.created, second.skipped), (1, 2));
        assert_eq!(second.group, first.group);
        assert_eq!(vault.host(bastion).unwrap().address, "bastion.example.com");
        let (db, _) = vault
            .hosts()
            .into_iter()
            .find(|(_, h)| h.label == "db")
            .unwrap();
        assert_eq!(vault.jump_users(bastion).len(), 2);
        assert_eq!(vault.host(db).unwrap().group, Some(first.group));
    }

    #[test]
    fn picking_a_host_brings_the_hosts_it_jumps_through() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(&paths.ssh_dir).unwrap();
        let file = paths.user_config();
        std::fs::write(
            &file,
            "Host bastion\n  HostName bastion.example.com\n  User ops\n\
             Host web\n  ProxyJump bastion\n  Port 2222\n\
             Host old\n  ProxyJump gone.example.com\n\
             Host db\n",
        )
        .unwrap();

        let mut vault = Vault::open_in_memory().unwrap();
        let first = preview(&vault, &SshConfig::load(&file, &paths));
        let web = first.iter().find(|p| p.alias == "web").unwrap();
        assert_eq!(web.jumps, ["bastion"]);
        assert_eq!(web.port, Some(2222));
        let bastion = first.iter().find(|p| p.alias == "bastion").unwrap();
        assert_eq!(
            (bastion.address.as_str(), bastion.user.as_deref()),
            ("bastion.example.com", Some("ops"))
        );
        assert!(first.iter().all(|p| !p.existing));

        let report = ssh_config(
            &mut vault,
            &SshConfig::load(&file, &paths),
            Some(&["WEB".into()]),
        )
        .unwrap();
        assert_eq!(report.created, 2);
        let mut labels: Vec<String> = vault
            .hosts()
            .into_iter()
            .map(|(_, h)| h.label.clone())
            .collect();
        labels.sort();
        assert_eq!(labels, ["bastion", "web"]);
        // Warnings about hosts left out are left out too.
        assert!(
            !report
                .warnings
                .iter()
                .any(|w| matches!(w, Warning::JumpLossy { alias, .. } if alias == "old"))
        );

        let again = preview(&vault, &SshConfig::load(&file, &paths));
        let existing: Vec<&str> = again
            .iter()
            .filter(|p| p.existing)
            .map(|p| p.alias.as_str())
            .collect();
        assert_eq!(existing, ["bastion", "web"]);
    }

    #[test]
    fn forwards_come_in_once_also_for_hosts_imported_before() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(&paths.ssh_dir).unwrap();
        let file = paths.user_config();
        // Imported by a Vaelik without tunnels.
        std::fs::write(&file, "Host db\n  User ops\n").unwrap();
        let mut vault = Vault::open_in_memory().unwrap();
        ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();

        std::fs::write(
            &file,
            "Host db\n  User ops\n  LocalForward 5433 10.0.4.21:5432\n  DynamicForward 1080\n\
             Host web\n  RemoteForward 8080 localhost:5173\n",
        )
        .unwrap();
        let preview = preview(&vault, &SshConfig::load(&file, &paths));
        let counts: Vec<_> = preview
            .iter()
            .map(|p| (p.alias.as_str(), p.existing, p.tunnels))
            .collect();
        assert_eq!(counts, [("db", true, 2), ("web", false, 1)]);

        let second = ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();
        assert_eq!((second.created, second.skipped, second.tunnels), (1, 1, 3));
        let (db, _) = vault
            .hosts()
            .into_iter()
            .find(|(_, h)| h.label == "db")
            .unwrap();
        let on_db: Vec<_> = vault
            .port_forwards()
            .into_iter()
            .filter(|(_, f)| f.host == db)
            .map(|(_, f)| (f.kind, f.listen_port, f.autostart))
            .collect();
        assert_eq!(
            on_db,
            [
                (ForwardKind::Local, 5433, true),
                (ForwardKind::Dynamic, 1080, true)
            ]
        );

        // Once is enough.
        let third = ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();
        assert_eq!((third.created, third.tunnels), (0, 0));
        assert_eq!(vault.port_forwards().len(), 3);
        assert!(preview_tunnels(&vault, &file, &paths) == 0);
    }

    /// The preview says which hosts forward the agent, and the report how
    /// many of those that came in now: not one that was here already, nor
    /// one without an agent to forward.
    #[test]
    fn the_report_counts_the_hosts_that_forward_the_agent() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(&paths.ssh_dir).unwrap();
        let file = paths.user_config();
        let mut vault = Vault::open_in_memory().unwrap();
        std::fs::write(&file, "Host old\n  ForwardAgent yes\n").unwrap();
        let first = ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();
        assert_eq!((first.created, first.agent_forwards), (1, 1));

        std::fs::write(
            &file,
            "Host old\n  User ops\n\
             Host web db\n  User ops\n\
             Host alone\n  ForwardAgent no\n\
             Host closed\n  IdentityAgent none\n\
             Host *\n  ForwardAgent yes\n",
        )
        .unwrap();
        let config = SshConfig::load(&file, &paths);
        let forwards: Vec<_> = preview(&vault, &config)
            .into_iter()
            .map(|p| (p.alias, p.agent_forward))
            .collect();
        let expected = [
            ("old", true),
            ("web", true),
            ("db", true),
            ("alone", false),
            ("closed", false),
        ];
        assert_eq!(forwards, expected.map(|(alias, on)| (alias.to_owned(), on)));

        let second = ssh_config(&mut vault, &config, Some(&["web".into()])).unwrap();
        assert_eq!((second.created, second.agent_forwards), (1, 1));
        let third = ssh_config(&mut vault, &config, None).unwrap();
        assert_eq!((third.created, third.skipped), (3, 2));
        assert_eq!(third.agent_forwards, 1, "only db");
    }

    /// DT-101: `Host *` with a `ProxyJump` also reaches the bastion it
    /// names, which cannot jump through itself; and a forward that leads
    /// nowhere is not a tunnel. Neither stops the rest.
    #[test]
    fn a_jump_through_itself_does_not_stop_the_import() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(&paths.ssh_dir).unwrap();
        let file = paths.user_config();
        std::fs::write(
            &file,
            "Host bastion\n  HostName 10.0.0.1\n\
             Host web\n  HostName 10.0.0.2\n  LocalForward 5433 db:0\n  LocalForward 5434 :5432\n\
             Host *\n  ProxyJump bastion\n",
        )
        .unwrap();
        let mut vault = Vault::open_in_memory().unwrap();
        let report = ssh_config(&mut vault, &SshConfig::load(&file, &paths), None).unwrap();
        assert_eq!((report.created, report.tunnels), (2, 0));
        assert!(
            report
                .warnings
                .iter()
                .any(|w| matches!(w, Warning::JumpItself { alias } if alias == "bastion"))
        );
        let bad = report
            .warnings
            .iter()
            .filter(|w| matches!(w, Warning::BadValue { keyword, .. } if keyword == "LocalForward"))
            .count();
        assert_eq!(bad, 2, "{:?}", report.warnings);
        let hosts = vault.hosts();
        let by = |label: &str| hosts.iter().find(|(_, h)| h.label == label).unwrap();
        let (bastion, b) = by("bastion");
        assert_eq!(b.settings.route, Some(Route::Direct));
        assert_eq!(
            by("web").1.settings.route,
            Some(Route::Jump(vec![Jump::Host(*bastion)]))
        );
    }

    fn preview_tunnels(vault: &Vault, file: &std::path::Path, paths: &Paths) -> usize {
        preview(vault, &SshConfig::load(file, paths))
            .iter()
            .map(|p| p.tunnels)
            .sum()
    }
}
