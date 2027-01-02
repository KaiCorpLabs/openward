//! Snippets: creating and editing.

use std::collections::BTreeMap;

use vaelik_vault::proto::{Data, ItemId, Snippet, pick};
use vaelik_vault::{Result, Vault};

use super::rebase;

/// What an editor says of a snippet.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SnippetEdit {
    pub label: String,
    pub script: String,
    /// By variable; an empty one is none.
    pub defaults: BTreeMap<String, String>,
    pub type_only: bool,
}

impl SnippetEdit {
    pub fn of(s: &Snippet) -> Self {
        Self {
            label: s.label.clone(),
            script: s.script.clone(),
            defaults: s.defaults.clone(),
            type_only: s.type_only,
        }
    }

    /// [`pick`] field by field. What it types and whether that runs at once
    /// are one: that it may was said of the command on show, not of another.
    fn merge(base: &Self, mine: Self, theirs: Self) -> Option<Self> {
        let (script, type_only) = pick(
            &(base.script.clone(), base.type_only),
            (mine.script, mine.type_only),
            (theirs.script, theirs.type_only),
        )?;
        Some(Self {
            label: pick(&base.label, mine.label, theirs.label)?,
            script,
            defaults: pick(&base.defaults, mine.defaults, theirs.defaults)?,
            type_only,
        })
    }

    /// Where it was imported from stays: it is still to be reviewed before
    /// it runs, however much it is edited.
    fn apply(self, s: &mut Snippet) {
        s.label = self.label.trim().to_owned();
        s.script = self.script.trim_end_matches(['\n', '\r', ' ']).to_owned();
        s.defaults = self.defaults;
        s.defaults.retain(|_, value| !value.is_empty());
        s.type_only = self.type_only;
    }
}

pub fn create_snippet(vault: &mut Vault, edit: SnippetEdit) -> Result<ItemId> {
    let mut s = Snippet::default();
    edit.apply(&mut s);
    vault.create(Data::Snippet(s))
}

/// Saves `edit` over snippet `id` as read at `rev`, and returns its new
/// revision; over one that changed meanwhile, as
/// [`update_host`](super::update_host) does.
pub fn update_snippet(
    vault: &mut Vault,
    id: ItemId,
    rev: u64,
    edit: SnippetEdit,
    base: Option<SnippetEdit>,
) -> Result<u64> {
    let mut s = vault.snippet(id)?.clone();
    let (edit, rev) = rebase(vault, id, rev, edit, base, |base, mine| {
        SnippetEdit::merge(base, mine, SnippetEdit::of(&s))
    })?;
    edit.apply(&mut s);
    vault.update(id, rev, Data::Snippet(s))
}

#[cfg(test)]
mod tests {
    use super::super::revision;
    use super::*;
    use vaelik_vault::Error;
    use vaelik_vault::proto::{Extra, Imported};

    fn logs() -> SnippetEdit {
        SnippetEdit {
            label: "Logs".into(),
            script: "journalctl -u {{unit}} -n {{lines}}".into(),
            defaults: [("lines".into(), "20".into())].into(),
            type_only: true,
        }
    }

    #[test]
    fn a_snippet_is_saved_tidied_up() {
        let mut vault = Vault::open_in_memory().unwrap();
        let mut typed = logs();
        typed.label = " Logs ".into();
        typed.script.push_str(" \r\n\n");
        typed.defaults.insert("unit".into(), String::new());
        let id = create_snippet(&mut vault, typed).unwrap();
        assert_eq!(SnippetEdit::of(vault.snippet(id).unwrap()), logs());
    }

    #[test]
    fn a_snippet_merges_three_ways() {
        let mut vault = Vault::open_in_memory().unwrap();
        let id = create_snippet(&mut vault, logs()).unwrap();
        let rev = revision(&vault, id);
        let base = SnippetEdit::of(vault.snippet(id).unwrap());
        let theirs = SnippetEdit {
            script: "journalctl -f -u {{unit}}".into(),
            defaults: BTreeMap::new(),
            ..base.clone()
        };
        let current = update_snippet(&mut vault, id, rev, theirs.clone(), None).unwrap();

        let mine = SnippetEdit {
            label: "Follow".into(),
            ..base.clone()
        };
        let e = update_snippet(&mut vault, id, rev, mine.clone(), None).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "{e}");
        let saved = update_snippet(&mut vault, id, rev, mine.clone(), Some(base.clone())).unwrap();
        assert_eq!(saved, current + 1);
        let expected = SnippetEdit {
            label: mine.label,
            ..theirs
        };
        assert_eq!(SnippetEdit::of(vault.snippet(id).unwrap()), expected);

        // Another command; or running at once the one that was there.
        let changes: [fn(&mut SnippetEdit); 2] = [
            |e| e.script = "dmesg".into(),
            |e| e.type_only = !e.type_only,
        ];
        for change in changes {
            let mut mine = base.clone();
            change(&mut mine);
            let e =
                update_snippet(&mut vault, id, rev, mine.clone(), Some(base.clone())).unwrap_err();
            assert!(matches!(e, Error::Conflict { .. }), "{mine:?}: {e}");
        }
    }

    #[test]
    fn saving_a_snippet_keeps_what_the_editor_does_not_know() {
        let mut extra = Extra::new();
        extra.insert("future".into(), true.into());
        let stored = Snippet {
            label: "Own".into(),
            script: "echo ok; unexpected-command".into(),
            imported: Some(Imported::new("putty", "source-id")),
            extra,
            ..Snippet::default()
        };
        let mut vault = Vault::open_in_memory().unwrap();
        let id = vault.create(Data::Snippet(stored.clone())).unwrap();
        let read = SnippetEdit::of(&stored);
        let rev = revision(&vault, id);
        let edit = SnippetEdit {
            script: "echo ok".into(),
            ..read.clone()
        };
        update_snippet(&mut vault, id, rev, edit, None).unwrap();
        let expected = Snippet {
            script: "echo ok".into(),
            ..stored
        };
        assert_eq!(*vault.snippet(id).unwrap(), expected);

        // Nor is it lost by putting an edit over a change of meanwhile.
        let late = SnippetEdit {
            label: "Check".into(),
            ..read.clone()
        };
        update_snippet(&mut vault, id, rev, late, Some(read)).unwrap();
        let expected = Snippet {
            label: "Check".into(),
            ..expected
        };
        assert_eq!(*vault.snippet(id).unwrap(), expected);
    }
}
