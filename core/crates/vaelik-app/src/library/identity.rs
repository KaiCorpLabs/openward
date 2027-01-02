//! Identities: creating and editing.

use vaelik_vault::proto::{Agent, Data, Identity, ItemId, Settings, pick};
use vaelik_vault::{Result, Vault};

use super::rebase;

/// What an editor says of an identity. It shows a default where the
/// identity sets no agent or does not say whether only its keys go.
#[derive(Clone, Debug, PartialEq)]
pub struct IdentityEdit {
    pub label: String,
    pub user: Option<String>,
    pub identity_files: Vec<String>,
    pub certificate_files: Vec<String>,
    pub identities_only: bool,
    pub agent: Agent,
}

impl IdentityEdit {
    pub fn of(i: &Identity) -> Self {
        let s = &i.settings;
        Self {
            label: i.label.clone(),
            user: s.user.clone(),
            identity_files: s.identity_files.clone().unwrap_or_default(),
            certificate_files: s.certificate_files.clone().unwrap_or_default(),
            identities_only: s.identities_only.unwrap_or(false),
            agent: s.agent.clone().unwrap_or(Agent::System),
        }
    }

    /// [`pick`] field by field.
    fn merge(base: &Self, mine: Self, theirs: Self) -> Option<Self> {
        Some(Self {
            label: pick(&base.label, mine.label, theirs.label)?,
            user: pick(&base.user, mine.user, theirs.user)?,
            identity_files: pick(
                &base.identity_files,
                mine.identity_files,
                theirs.identity_files,
            )?,
            certificate_files: pick(
                &base.certificate_files,
                mine.certificate_files,
                theirs.certificate_files,
            )?,
            identities_only: pick(
                &base.identities_only,
                mine.identities_only,
                theirs.identities_only,
            )?,
            agent: pick(&base.agent, mine.agent, theirs.agent)?,
        })
    }

    fn apply(self, i: &mut Identity) {
        let shown = Self::of(i);
        i.label = self.label.trim().to_owned();
        let s = &mut i.settings;
        s.user = self
            .user
            .as_deref()
            .map(str::trim)
            .filter(|u| !u.is_empty())
            .map(str::to_owned);
        s.identity_files = paths(&self.identity_files);
        s.certificate_files = paths(&self.certificate_files);
        // A default given back as it was shown is nobody's choice: written
        // down, it would go over what the groups of its hosts set.
        if self.identities_only != shown.identities_only {
            s.identities_only = Some(self.identities_only);
        }
        let agent = match self.agent {
            Agent::Socket(path) => Agent::Socket(path.trim().to_owned()),
            other => other,
        };
        if agent != shown.agent {
            s.agent = Some(agent);
        }
    }
}

/// Without the blank ones; no paths is no setting.
fn paths(typed: &[String]) -> Option<Vec<String>> {
    let paths: Vec<String> = typed
        .iter()
        .map(|p| p.trim().to_owned())
        .filter(|p| !p.is_empty())
        .collect();
    Some(paths).filter(|p| !p.is_empty())
}

pub fn create_identity(vault: &mut Vault, edit: IdentityEdit) -> Result<ItemId> {
    // In a new one the agent is chosen, also when it is the system's.
    let mut i = Identity {
        settings: Settings {
            identities_only: Some(edit.identities_only),
            agent: Some(edit.agent.clone()),
            ..Settings::default()
        },
        ..Identity::default()
    };
    edit.apply(&mut i);
    vault.create(Data::Identity(i))
}

/// Saves `edit` over identity `id` as read at `rev`, and returns its new
/// revision; over one that changed meanwhile, as
/// [`update_host`](super::update_host) does.
pub fn update_identity(
    vault: &mut Vault,
    id: ItemId,
    rev: u64,
    edit: IdentityEdit,
    base: Option<IdentityEdit>,
) -> Result<u64> {
    let mut i = vault.identity(id)?.clone();
    let (edit, rev) = rebase(vault, id, rev, edit, base, |base, mine| {
        IdentityEdit::merge(base, mine, IdentityEdit::of(&i))
    })?;
    edit.apply(&mut i);
    vault.update(id, rev, Data::Identity(i))
}

#[cfg(test)]
mod tests {
    use super::super::revision;
    use super::*;
    use vaelik_vault::Error;
    use vaelik_vault::proto::{Extra, Group, Host, Imported, UseIdentity};

    fn named(label: &str) -> IdentityEdit {
        IdentityEdit {
            label: label.into(),
            user: None,
            identity_files: vec![],
            certificate_files: vec![],
            identities_only: false,
            agent: Agent::System,
        }
    }

    fn deploy() -> IdentityEdit {
        IdentityEdit {
            label: "deploy".into(),
            user: Some("deploy".into()),
            identity_files: vec!["~/.ssh/deploy".into(), "~/.ssh/old".into()],
            certificate_files: vec!["~/.ssh/deploy-cert.pub".into()],
            identities_only: true,
            agent: Agent::Socket("~/.agent/agent.sock".into()),
        }
    }

    #[test]
    fn an_identity_is_saved_tidied_up() {
        let mut vault = Vault::open_in_memory().unwrap();
        let typed = IdentityEdit {
            label: " deploy ".into(),
            user: Some(" deploy ".into()),
            identity_files: vec![" ~/.ssh/deploy ".into(), " ".into(), "~/.ssh/old".into()],
            agent: Agent::Socket(" ~/.agent/agent.sock ".into()),
            ..deploy()
        };
        let id = create_identity(&mut vault, typed).unwrap();
        assert_eq!(IdentityEdit::of(vault.identity(id).unwrap()), deploy());

        // Blank entries are dropped; no keys is no setting.
        let blank = IdentityEdit {
            user: Some(" ".into()),
            identity_files: vec![" ".into()],
            ..deploy()
        };
        let rev = revision(&vault, id);
        update_identity(&mut vault, id, rev, blank, None).unwrap();
        let s = &vault.identity(id).unwrap().settings;
        assert_eq!((&s.user, &s.identity_files), (&None, &None));
    }

    /// An imported identity says nothing of the agent. Renaming it must not
    /// take its hosts from their group's agent to the system's.
    #[test]
    fn a_default_the_editor_showed_stays_unset() {
        let mut vault = Vault::open_in_memory().unwrap();
        let imported = Identity {
            label: "deploy".into(),
            imported: Some(Imported::new("putty", "deploy")),
            ..Identity::default()
        };
        let id = vault.create(Data::Identity(imported)).unwrap();
        let agent = Agent::Socket("~/.agent/agent.sock".into());
        let group = vault
            .create(Data::Group(Group {
                name: "web".into(),
                settings: Settings {
                    agent: Some(agent.clone()),
                    identities_only: Some(true),
                    identity: Some(UseIdentity::Id(id)),
                    ..Settings::default()
                },
                ..Group::default()
            }))
            .unwrap();
        let host = vault
            .create(Data::Host(Host {
                label: "web".into(),
                address: "web.example.com".into(),
                group: Some(group),
                ..Host::default()
            }))
            .unwrap();

        let mut edit = IdentityEdit::of(vault.identity(id).unwrap());
        assert_eq!(edit, named("deploy"), "shown as the defaults");
        edit.label = "deploy-1".into();
        let rev = revision(&vault, id);
        let rev = update_identity(&mut vault, id, rev, edit.clone(), None).unwrap();
        let i = vault.identity(id).unwrap();
        assert_eq!(i.label, "deploy-1");
        assert_eq!(
            (&i.settings.agent, i.settings.identities_only),
            (&None, None)
        );
        let used = vault.effective(host).unwrap().settings;
        assert_eq!(
            (used.agent, used.identities_only),
            (Some(agent), Some(true))
        );

        // What is changed is written, also back to the default.
        edit.agent = Agent::Off;
        edit.identities_only = true;
        let rev = update_identity(&mut vault, id, rev, edit.clone(), None).unwrap();
        let s = &vault.identity(id).unwrap().settings;
        assert_eq!(
            (&s.agent, s.identities_only),
            (&Some(Agent::Off), Some(true))
        );
        edit.agent = Agent::System;
        edit.identities_only = false;
        let rev = update_identity(&mut vault, id, rev, edit.clone(), None).unwrap();
        let chosen = (&Some(Agent::System), Some(false));
        let s = &vault.identity(id).unwrap().settings;
        assert_eq!((&s.agent, s.identities_only), chosen);
        // And a default that was chosen stays chosen.
        edit.label = "deploy-2".into();
        update_identity(&mut vault, id, rev, edit, None).unwrap();
        let s = &vault.identity(id).unwrap().settings;
        assert_eq!((&s.agent, s.identities_only), chosen);
    }

    #[test]
    fn a_new_identity_keeps_the_agent_it_was_given() {
        let mut vault = Vault::open_in_memory().unwrap();
        let id = create_identity(&mut vault, named("deploy")).unwrap();
        let s = &vault.identity(id).unwrap().settings;
        assert_eq!(
            (&s.agent, s.identities_only),
            (&Some(Agent::System), Some(false))
        );
    }

    #[test]
    fn an_identity_merges_three_ways() {
        let mut vault = Vault::open_in_memory().unwrap();
        let id = create_identity(&mut vault, deploy()).unwrap();
        let rev = revision(&vault, id);
        let base = IdentityEdit::of(vault.identity(id).unwrap());
        let theirs = IdentityEdit {
            user: Some("ops".into()),
            agent: Agent::Off,
            ..base.clone()
        };
        let current = update_identity(&mut vault, id, rev, theirs, None).unwrap();

        let mine = IdentityEdit {
            label: "deploy-1".into(),
            identity_files: vec!["~/.ssh/new".into()],
            certificate_files: vec![],
            identities_only: false,
            ..base.clone()
        };
        let e = update_identity(&mut vault, id, rev, mine.clone(), None).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "{e}");
        let saved = update_identity(&mut vault, id, rev, mine.clone(), Some(base.clone())).unwrap();
        assert_eq!(saved, current + 1);
        let expected = IdentityEdit {
            user: Some("ops".into()),
            agent: Agent::Off,
            ..mine
        };
        assert_eq!(IdentityEdit::of(vault.identity(id).unwrap()), expected);

        let mine = IdentityEdit {
            agent: Agent::System,
            ..base.clone()
        };
        let e = update_identity(&mut vault, id, rev, mine, Some(base)).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "both changed it: {e}");
    }

    #[test]
    fn saving_an_identity_keeps_what_the_editor_does_not_know() {
        let mut extra = Extra::new();
        extra.insert("future".into(), true.into());
        let stored = Identity {
            label: "deploy".into(),
            settings: Settings {
                extra: extra.clone(),
                ..Settings::default()
            },
            imported: Some(Imported::new("putty", "deploy")),
            extra,
        };
        let mut vault = Vault::open_in_memory().unwrap();
        let id = vault.create(Data::Identity(stored.clone())).unwrap();
        let rev = revision(&vault, id);
        update_identity(&mut vault, id, rev, named("deploy-1"), None).unwrap();
        let expected = Identity {
            label: "deploy-1".into(),
            ..stored
        };
        assert_eq!(*vault.identity(id).unwrap(), expected);

        // Nor is it lost by putting an edit over a change of meanwhile.
        let late = IdentityEdit {
            user: Some("ops".into()),
            ..named("deploy")
        };
        update_identity(&mut vault, id, rev, late, Some(named("deploy"))).unwrap();
        let mut expected = expected;
        expected.settings.user = Some("ops".into());
        assert_eq!(*vault.identity(id).unwrap(), expected);
    }
}
