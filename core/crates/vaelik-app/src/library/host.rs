//! Hosts: creating, editing, and which are favorites.

use vaelik_vault::proto::{Data, Host, ItemId, Settings, System, SystemSource, pick};
use vaelik_vault::{Result, Vault};

use super::{rebase, revision, settings};

/// What an editor says of a host.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct HostEdit {
    pub label: String,
    pub address: String,
    pub group: Option<ItemId>,
    pub tags: Vec<String>,
    pub notes: Option<String>,
    /// Only what this version knows ([`Settings::known`]).
    pub settings: Settings,
    /// Among the favorites; a new one goes last.
    pub favorite: bool,
    /// The system's code, chosen by hand; `None` leaves it to what
    /// connecting tells.
    pub system_code: Option<String>,
}

impl HostEdit {
    pub fn of(h: &Host) -> Self {
        Self {
            label: h.label.clone(),
            address: h.address.clone(),
            group: h.group,
            tags: h.tags.clone(),
            notes: h.notes.clone(),
            settings: h.settings.known(),
            favorite: h.favorite.is_some(),
            system_code: h
                .system
                .as_ref()
                .filter(|s| s.source == SystemSource::Manual)
                .map(|s| s.code.clone()),
        }
    }

    /// [`pick`] field by field, and the settings by [`Settings::merge`].
    fn merge(base: &Self, mine: Self, theirs: Self) -> Option<Self> {
        Some(Self {
            label: pick(&base.label, mine.label, theirs.label)?,
            address: pick(&base.address, mine.address, theirs.address)?,
            group: pick(&base.group, mine.group, theirs.group)?,
            tags: pick(&base.tags, mine.tags, theirs.tags)?,
            notes: pick(&base.notes, mine.notes, theirs.notes)?,
            settings: Settings::merge(&base.settings, mine.settings, theirs.settings)?,
            favorite: pick(&base.favorite, mine.favorite, theirs.favorite)?,
            system_code: pick(&base.system_code, mine.system_code, theirs.system_code)?,
        })
    }

    /// `next_favorite`: the place a host that becomes a favorite takes.
    fn apply(self, h: &mut Host, next_favorite: u32) -> Result<()> {
        h.label = self.label.trim().to_owned();
        h.address = self.address.trim().to_owned();
        h.group = self.group;
        h.tags = self.tags;
        h.notes = self.notes.filter(|n| !n.is_empty());
        h.favorite = self.favorite.then(|| h.favorite.unwrap_or(next_favorite));
        let manual = h
            .system
            .as_ref()
            .is_some_and(|s| s.source == SystemSource::Manual);
        match self.system_code {
            Some(code) => {
                if !manual || h.system.as_ref().is_none_or(|s| s.code != code) {
                    h.system = Some(System {
                        code,
                        name: String::new(),
                        source: SystemSource::Manual,
                        evidence: String::new(),
                        extra: h.system.take().map(|s| s.extra).unwrap_or_default(),
                    });
                }
            }
            // Back to what connecting tells, next time.
            None if manual => h.system = None,
            None => {}
        }
        settings::apply(self.settings, &mut h.settings)
    }
}

/// After the last favorite.
fn next_favorite(vault: &Vault) -> u32 {
    vault
        .hosts()
        .iter()
        .filter_map(|(_, h)| h.favorite)
        .max()
        .map_or(0, |m| m + 1)
}

pub fn create_host(vault: &mut Vault, edit: HostEdit) -> Result<ItemId> {
    let mut h = Host::default();
    edit.apply(&mut h, next_favorite(vault))?;
    vault.create(Data::Host(h))
}

/// Saves `edit` over host `id` as read at `rev`, and returns its new
/// revision. If it changed meanwhile (connecting learned its system,
/// another window) and `base` is what was read, what this edit changed goes
/// over what is there now: only what both changed is a conflict.
pub fn update_host(
    vault: &mut Vault,
    id: ItemId,
    rev: u64,
    edit: HostEdit,
    base: Option<HostEdit>,
) -> Result<u64> {
    let next = next_favorite(vault);
    let mut h = vault.host(id)?.clone();
    let (edit, rev) = rebase(vault, id, rev, edit, base, |base, mine| {
        HostEdit::merge(base, mine, HostEdit::of(&h))
    })?;
    edit.apply(&mut h, next)?;
    vault.update(id, rev, Data::Host(h))
}

/// Makes a host a favorite (the last one) or not.
pub fn set_favorite(vault: &mut Vault, id: ItemId, favorite: bool) -> Result<()> {
    let next = next_favorite(vault);
    let mut h = vault.host(id)?.clone();
    if h.favorite.is_some() == favorite {
        return Ok(());
    }
    h.favorite = favorite.then_some(next);
    let rev = revision(vault, id);
    vault.update(id, rev, Data::Host(h))?;
    Ok(())
}

/// Puts the favorites in this order; the ones left out keep theirs, after
/// these.
pub fn order_favorites(vault: &mut Vault, ids: &[ItemId]) -> Result<()> {
    let mut rest: Vec<_> = vault
        .hosts()
        .into_iter()
        .filter(|(id, h)| h.favorite.is_some() && !ids.contains(id))
        .map(|(id, h)| (h.favorite, id))
        .collect();
    rest.sort();
    let order = ids
        .iter()
        .copied()
        .chain(rest.into_iter().map(|(_, id)| id));
    // All the places at once: a failure leaves the order as it was.
    let mut changes = Vec::new();
    for (at, id) in order.enumerate() {
        let mut h = vault.host(id)?.clone();
        if h.favorite == Some(at as u32) {
            continue;
        }
        h.favorite = Some(at as u32);
        changes.push((id, revision(vault, id), Data::Host(h)));
    }
    vault.update_all(changes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use vaelik_vault::Error;
    use vaelik_vault::proto::{Extra, Jump, Proxy, ProxyServer, Route};

    fn future() -> Extra {
        let mut extra = Extra::new();
        extra.insert("future".into(), true.into());
        extra
    }

    fn named(label: &str) -> HostEdit {
        HostEdit {
            label: label.into(),
            address: format!("{label}.example.com"),
            ..HostEdit::default()
        }
    }

    /// The favorites' labels, in their order.
    fn favorites(vault: &Vault) -> Vec<String> {
        let mut found: Vec<_> = vault
            .hosts()
            .into_iter()
            .filter_map(|(_, h)| Some((h.favorite?, h.label.clone())))
            .collect();
        found.sort();
        found.into_iter().map(|(_, label)| label).collect()
    }

    /// An edit over a host that changed meanwhile: what each side changed
    /// stays; the same field changed both ways is a conflict.
    #[test]
    fn edits_merge_three_ways() {
        let base = HostEdit {
            settings: Settings {
                port: Some(22),
                ..Settings::default()
            },
            ..named("web")
        };
        let mut mine = base.clone();
        mine.label = "web-1".into();
        mine.settings.user = Some("ops".into());
        let mut theirs = base.clone();
        theirs.favorite = true;
        theirs.settings.port = Some(2222);
        let merged = HostEdit::merge(&base, mine.clone(), theirs.clone()).unwrap();
        assert_eq!(merged.label, "web-1");
        assert_eq!(merged.settings.user.as_deref(), Some("ops"));
        assert_eq!(merged.settings.port, Some(2222));
        assert!(merged.favorite);

        theirs.label = "web-2".into();
        assert_eq!(
            HostEdit::merge(&base, mine, theirs),
            None,
            "both renamed it"
        );
        // A route and its command go as one.
        let mut mine = base.clone();
        mine.settings.route = Some(Route::Command("nc %h %p".into()));
        let mut theirs = base.clone();
        theirs.settings.route = Some(Route::Command("ssh -W %h:%p bastion".into()));
        assert_eq!(HostEdit::merge(&base, mine, theirs), None);
    }

    #[test]
    fn an_edit_over_a_changed_host_needs_what_it_read() {
        let mut vault = Vault::open_in_memory().unwrap();
        let id = create_host(&mut vault, named("web")).unwrap();
        let rev = revision(&vault, id);
        let base = HostEdit::of(vault.host(id).unwrap());
        set_favorite(&mut vault, id, true).unwrap();
        let current = revision(&vault, id);

        let conflict = |e: Error| {
            matches!(e, Error::Conflict { id: i, expected, current: c }
                if (i, expected, c) == (id, rev, current))
        };
        let e = update_host(&mut vault, id, rev, named("web-1"), None).unwrap_err();
        assert!(conflict(e));
        // As in the editor, `named` is no favorite: the star is theirs.
        let edit = named("web-1");
        let saved = update_host(&mut vault, id, rev, edit, Some(base.clone())).unwrap();
        assert_eq!(saved, current + 1);
        let h = vault.host(id).unwrap();
        assert_eq!((h.label.as_str(), h.favorite), ("web-1", Some(0)));

        let e = update_host(&mut vault, id, rev, named("web-2"), Some(base)).unwrap_err();
        assert!(
            matches!(e, Error::Conflict { expected, .. } if expected == rev),
            "both renamed it: {e}"
        );
        assert_eq!(vault.host(id).unwrap().label, "web-1");
    }

    /// The editor cannot give back what a newer version wrote: that it is
    /// there is no change of the other side's, and saving keeps it.
    #[test]
    fn what_a_newer_version_wrote_is_no_conflict_and_stays() {
        let mut vault = Vault::open_in_memory().unwrap();
        let server = |port| ProxyServer {
            host: "proxy".into(),
            port,
            user: None,
            extra: future(),
        };
        let jump = || Jump::Address {
            host: "bastion".into(),
            user: None,
            port: None,
            extra: future(),
        };
        let stored = Host {
            label: "web".into(),
            address: "web.example.com".into(),
            settings: Settings {
                route: Some(Route::Jump(vec![jump()])),
                proxy: Some(Proxy::Http(server(8080))),
                known_hosts_files: Some(vec!["~/.ssh/lab".into()]),
                extra: future(),
                ..Settings::default()
            },
            system: Some(System {
                code: "deb".into(),
                name: "Debian 12".into(),
                source: SystemSource::Banner,
                evidence: "OpenSSH Debian".into(),
                extra: future(),
            }),
            extra: future(),
            ..Host::default()
        };
        let id = vault.create(Data::Host(stored.clone())).unwrap();
        let rev = revision(&vault, id);
        let mut base = HostEdit::of(&stored);
        // No editor knows of it.
        base.settings.known_hosts_files = None;
        set_favorite(&mut vault, id, true).unwrap();

        let mut mine = base.clone();
        let Some(Proxy::Http(edited)) = &mut mine.settings.proxy else {
            panic!("no proxy")
        };
        assert!(edited.extra.is_empty());
        edited.port = 3128;
        mine.system_code = Some("ubu".into());
        update_host(&mut vault, id, rev, mine, Some(base)).unwrap();

        let mut expected = stored;
        expected.settings.proxy = Some(Proxy::Http(server(3128)));
        expected.favorite = Some(0);
        expected.system = Some(System {
            code: "ubu".into(),
            name: String::new(),
            source: SystemSource::Manual,
            evidence: String::new(),
            extra: future(),
        });
        assert_eq!(*vault.host(id).unwrap(), expected);
    }

    #[test]
    fn a_new_favorite_goes_last() {
        let mut vault = Vault::open_in_memory().unwrap();
        let star = |label| HostEdit {
            favorite: true,
            ..named(label)
        };
        let c = create_host(&mut vault, star("c")).unwrap();
        let b = create_host(&mut vault, named("b")).unwrap();
        create_host(&mut vault, star("a")).unwrap();
        assert_eq!(favorites(&vault), ["c", "a"]);
        set_favorite(&mut vault, b, true).unwrap();
        assert_eq!(favorites(&vault), ["c", "a", "b"]);

        // One that already is keeps its place, and nothing is written.
        let rev = revision(&vault, c);
        set_favorite(&mut vault, c, true).unwrap();
        assert_eq!(revision(&vault, c), rev);
        update_host(&mut vault, c, rev, star("c"), None).unwrap();
        assert_eq!(favorites(&vault), ["c", "a", "b"]);
        // Out and in again, it is the last.
        set_favorite(&mut vault, c, false).unwrap();
        assert_eq!(favorites(&vault), ["a", "b"]);
        set_favorite(&mut vault, c, true).unwrap();
        assert_eq!(favorites(&vault), ["a", "b", "c"]);
    }

    #[test]
    fn ordering_favorites_is_all_or_nothing() {
        let mut vault = Vault::open_in_memory().unwrap();
        let [a, b, c, d] = ["a", "b", "c", "d"].map(|label| {
            let edit = HostEdit {
                favorite: true,
                ..named(label)
            };
            create_host(&mut vault, edit).unwrap()
        });
        order_favorites(&mut vault, &[d, b]).unwrap();
        assert_eq!(favorites(&vault), ["d", "b", "a", "c"], "the rest, after");

        let revs = |vault: &Vault| [a, b, c, d].map(|id| revision(vault, id));
        let before = revs(&vault);
        let e = order_favorites(&mut vault, &[c, a, ItemId::new()]).unwrap_err();
        assert!(matches!(e, Error::NotFound(_)), "{e}");
        assert_eq!(favorites(&vault), ["d", "b", "a", "c"]);
        assert_eq!(revs(&vault), before);
    }

    #[test]
    fn a_host_is_saved_tidied_up() {
        let mut vault = Vault::open_in_memory().unwrap();
        let edit = HostEdit {
            label: " web ".into(),
            address: " web.example.com ".into(),
            notes: Some(String::new()),
            system_code: Some("deb".into()),
            ..HostEdit::default()
        };
        let id = create_host(&mut vault, edit).unwrap();
        let h = vault.host(id).unwrap();
        assert_eq!(
            (h.label.as_str(), h.address.as_str(), &h.notes),
            ("web", "web.example.com", &None)
        );
        assert_eq!(h.system.as_ref().unwrap().source, SystemSource::Manual);
        // No longer chosen by hand: what connecting tells, next time.
        let rev = revision(&vault, id);
        update_host(&mut vault, id, rev, named("web"), None).unwrap();
        assert_eq!(vault.host(id).unwrap().system, None);
    }
}
