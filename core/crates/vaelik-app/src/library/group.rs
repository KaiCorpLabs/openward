//! Groups: creating and editing.

use vaelik_vault::proto::{Data, Group, ItemId, Settings, pick};
use vaelik_vault::{Result, Vault};

use super::{rebase, settings};

/// What an editor says of a group.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct GroupEdit {
    pub name: String,
    pub parent: Option<ItemId>,
    /// Only what this version knows ([`Settings::known`]).
    pub settings: Settings,
}

impl GroupEdit {
    pub fn of(g: &Group) -> Self {
        Self {
            name: g.name.clone(),
            parent: g.parent,
            settings: g.settings.known(),
        }
    }

    /// [`pick`] field by field, and the settings by [`Settings::merge`].
    fn merge(base: &Self, mine: Self, theirs: Self) -> Option<Self> {
        Some(Self {
            name: pick(&base.name, mine.name, theirs.name)?,
            parent: pick(&base.parent, mine.parent, theirs.parent)?,
            settings: Settings::merge(&base.settings, mine.settings, theirs.settings)?,
        })
    }

    fn apply(self, g: &mut Group) -> Result<()> {
        g.name = self.name.trim().to_owned();
        g.parent = self.parent;
        settings::apply(self.settings, &mut g.settings)
    }
}

pub fn create_group(vault: &mut Vault, edit: GroupEdit) -> Result<ItemId> {
    let mut g = Group::default();
    edit.apply(&mut g)?;
    vault.create(Data::Group(g))
}

/// Saves `edit` over group `id` as read at `rev`, and returns its new
/// revision; over one that changed meanwhile, as
/// [`update_host`](super::update_host) does.
pub fn update_group(
    vault: &mut Vault,
    id: ItemId,
    rev: u64,
    edit: GroupEdit,
    base: Option<GroupEdit>,
) -> Result<u64> {
    let mut g = vault.group(id)?.clone();
    let (edit, rev) = rebase(vault, id, rev, edit, base, |base, mine| {
        GroupEdit::merge(base, mine, GroupEdit::of(&g))
    })?;
    edit.apply(&mut g)?;
    vault.update(id, rev, Data::Group(g))
}

#[cfg(test)]
mod tests {
    use super::super::revision;
    use super::*;
    use vaelik_vault::Error;
    use vaelik_vault::proto::{Extra, Imported};

    fn named(name: &str) -> GroupEdit {
        GroupEdit {
            name: name.into(),
            ..GroupEdit::default()
        }
    }

    #[test]
    fn a_group_merges_three_ways() {
        let mut vault = Vault::open_in_memory().unwrap();
        let parent = create_group(&mut vault, named("all")).unwrap();
        let id = create_group(&mut vault, named(" web ")).unwrap();
        let rev = revision(&vault, id);
        let base = GroupEdit::of(vault.group(id).unwrap());
        assert_eq!(base, named("web"));

        let mut theirs = base.clone();
        theirs.parent = Some(parent);
        theirs.settings.port = Some(2222);
        let current = update_group(&mut vault, id, rev, theirs, None).unwrap();

        let mut mine = named("web-1");
        mine.settings.user = Some("ops".into());
        let e = update_group(&mut vault, id, rev, mine.clone(), None).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "{e}");
        let saved = update_group(&mut vault, id, rev, mine, Some(base.clone())).unwrap();
        assert_eq!(saved, current + 1);
        let g = vault.group(id).unwrap();
        assert_eq!((g.name.as_str(), g.parent), ("web-1", Some(parent)));
        assert_eq!(g.settings.user.as_deref(), Some("ops"));
        assert_eq!(g.settings.port, Some(2222));

        let mut mine = base.clone();
        mine.settings.port = Some(22);
        let e = update_group(&mut vault, id, rev, mine, Some(base)).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "both changed it: {e}");
    }

    #[test]
    fn saving_a_group_keeps_what_the_editor_does_not_know() {
        let mut extra = Extra::new();
        extra.insert("future".into(), true.into());
        let stored = Group {
            name: "web".into(),
            settings: Settings {
                global_known_hosts_files: Some(vec![]),
                extra: extra.clone(),
                ..Settings::default()
            },
            imported: Some(Imported::new("putty", "web")),
            extra,
            ..Group::default()
        };
        let mut vault = Vault::open_in_memory().unwrap();
        let id = vault.create(Data::Group(stored.clone())).unwrap();
        let rev = revision(&vault, id);
        update_group(&mut vault, id, rev, named("web-1"), None).unwrap();
        let expected = Group {
            name: "web-1".into(),
            ..stored
        };
        assert_eq!(*vault.group(id).unwrap(), expected);

        // Nor is it lost by putting an edit over a change of meanwhile.
        let mut late = named("web");
        late.settings.port = Some(2222);
        update_group(&mut vault, id, rev, late, Some(named("web"))).unwrap();
        let mut expected = expected;
        expected.settings.port = Some(2222);
        assert_eq!(*vault.group(id).unwrap(), expected);
    }
}
