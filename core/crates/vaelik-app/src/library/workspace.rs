//! Workspaces: creating, editing and renaming. An editor gives a tab's
//! panes as a list in preorder: a split, then its first part, then its
//! second.

use vaelik_vault::proto::{
    Data, Extra, ItemId, PaneLayout, PaneSplit, Target, Workspace, WorkspaceTab, pick,
};
use vaelik_vault::{Error, Result, Vault};

use super::rebase;

/// Splits inside splits: enough for any window. More is a list gone wrong.
const MAX_DEPTH: usize = 32;

/// What an editor says of a workspace.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WorkspaceEdit {
    pub name: String,
    pub tabs: Vec<TabEdit>,
    /// The tab in front, by index.
    pub active: u32,
}

/// Terminals (`panes`, in preorder) or a file browser (`sftp`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct TabEdit {
    pub title: Option<String>,
    pub panes: Vec<PaneEdit>,
    /// Without its `extra`, as the targets of the panes.
    pub sftp: Option<Target>,
}

/// A split (followed by its two parts), a pane with a target, or a pane
/// that asks what to open.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PaneEdit {
    pub split: Option<SplitEdit>,
    pub target: Option<Target>,
    /// Had the keyboard.
    pub active: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SplitEdit {
    /// One above the other; otherwise side by side.
    pub vertical: bool,
    pub ratio: f64,
}

impl WorkspaceEdit {
    pub fn of(w: &Workspace) -> Self {
        Self {
            name: w.name.clone(),
            tabs: w.tabs.iter().map(TabEdit::of).collect(),
            active: w.active,
        }
    }

    /// [`pick`] for the name. Not for the tabs, which an update always
    /// replaces: the same as they were read are still the ones to save, and
    /// over others that came meanwhile there is no telling which to keep.
    fn merge(base: &Self, mine: Self, theirs: Self) -> Option<Self> {
        let same = |a: &Self, b: &Self| a.tabs == b.tabs && a.active == b.active;
        if !same(&theirs, base) && !same(&theirs, &mine) {
            return None;
        }
        Some(Self {
            name: pick(&base.name, mine.name, theirs.name)?,
            tabs: mine.tabs,
            active: mine.active,
        })
    }

    fn apply(self, w: &mut Workspace) -> Result<()> {
        w.name = self.name.trim().to_owned();
        let mut tabs = self
            .tabs
            .into_iter()
            .map(TabEdit::into_tab)
            .collect::<Result<Vec<_>>>()?;
        // The editor does not say which tab was which: one that opens the
        // same is the same. Of several that do, its title tells them apart.
        let mut stored = std::mem::take(&mut w.tabs);
        let mut unpaired: Vec<&mut WorkspaceTab> = tabs.iter_mut().collect();
        for by_title in [true, false] {
            unpaired.retain_mut(|tab| {
                let same = stored.iter().position(|old| {
                    opens_the_same(old, tab) && (!by_title || old.title == tab.title)
                });
                if let Some(i) = same {
                    keep_extra(stored.remove(i), tab);
                }
                same.is_none()
            });
        }
        w.tabs = tabs;
        w.active = self.active.min(w.tabs.len().saturating_sub(1) as u32);
        Ok(())
    }
}

impl TabEdit {
    fn of(t: &WorkspaceTab) -> Self {
        let mut panes = Vec::new();
        if let Some(p) = &t.panes {
            flatten(p, &mut panes);
        }
        Self {
            title: t.title.clone(),
            panes,
            sftp: t.sftp.as_ref().map(known),
        }
    }

    fn into_tab(self) -> Result<WorkspaceTab> {
        Ok(WorkspaceTab {
            title: self.title.filter(|s| !s.trim().is_empty()),
            panes: if self.panes.is_empty() {
                None
            } else {
                Some(unflatten(&mut self.panes.into_iter(), 0)?)
            },
            sftp: self.sftp.map(tidy),
            extra: Extra::new(),
        })
    }
}

/// A target without what a newer version wrote in it.
fn known(t: &Target) -> Target {
    Target {
        extra: Extra::new(),
        ..t.clone()
    }
}

fn tidy(t: Target) -> Target {
    let text = |s: Option<String>| s.map(|s| s.trim().to_owned()).filter(|s| !s.is_empty());
    Target {
        host: t.host,
        address: text(t.address),
        user: text(t.user),
        port: t.port.filter(|p| *p > 0),
        extra: Extra::new(),
    }
}

fn flatten(n: &PaneLayout, out: &mut Vec<PaneEdit>) {
    out.push(PaneEdit {
        split: n.split.as_ref().map(|s| SplitEdit {
            vertical: s.vertical,
            ratio: s.ratio,
        }),
        target: if n.split.is_some() {
            None
        } else {
            n.target.as_ref().map(known)
        },
        active: n.active,
    });
    if let Some(s) = &n.split {
        flatten(&s.first, out);
        flatten(&s.second, out);
    }
}

/// The tree back from its preorder; a list cut short ends in panes that
/// ask what to open.
fn unflatten(panes: &mut std::vec::IntoIter<PaneEdit>, depth: usize) -> Result<PaneLayout> {
    let Some(p) = panes.next() else {
        return Ok(PaneLayout::default());
    };
    let mut node = PaneLayout {
        active: p.active,
        ..PaneLayout::default()
    };
    match p.split {
        Some(s) if depth < MAX_DEPTH => {
            node.split = Some(Box::new(PaneSplit {
                vertical: s.vertical,
                ratio: if s.ratio.is_finite() {
                    s.ratio.clamp(0.05, 0.95)
                } else {
                    0.5
                },
                first: unflatten(panes, depth + 1)?,
                second: unflatten(panes, depth + 1)?,
                extra: Extra::new(),
            }));
        }
        Some(_) => return Err(Error::Invalid("panes nested too deep")),
        None => node.target = p.target.map(tidy),
    }
    Ok(node)
}

/// Whether both tabs have the same places in the same panes, whatever their
/// titles, their sizes and who had the keyboard.
fn opens_the_same(a: &WorkspaceTab, b: &WorkspaceTab) -> bool {
    fn target(a: &Option<Target>, b: &Option<Target>) -> bool {
        a.as_ref().map(known) == b.as_ref().map(known)
    }
    fn pane(a: &PaneLayout, b: &PaneLayout) -> bool {
        match (&a.split, &b.split) {
            (Some(a), Some(b)) => pane(&a.first, &b.first) && pane(&a.second, &b.second),
            (None, None) => target(&a.target, &b.target),
            _ => false,
        }
    }
    target(&a.sftp, &b.sftp)
        && match (&a.panes, &b.panes) {
            (Some(a), Some(b)) => pane(a, b),
            (None, None) => true,
            _ => false,
        }
}

/// Puts in `new` what a newer version wrote in `old`, which
/// [`opens_the_same`].
fn keep_extra(old: WorkspaceTab, new: &mut WorkspaceTab) {
    fn target(old: Option<Target>, new: &mut Option<Target>) {
        if let (Some(old), Some(new)) = (old, new) {
            new.extra = old.extra;
        }
    }
    fn pane(old: PaneLayout, new: &mut PaneLayout) {
        new.extra = old.extra;
        target(old.target, &mut new.target);
        if let (Some(old), Some(new)) = (old.split, &mut new.split) {
            let old = *old;
            new.extra = old.extra;
            pane(old.first, &mut new.first);
            pane(old.second, &mut new.second);
        }
    }
    new.extra = old.extra;
    target(old.sftp, &mut new.sftp);
    if let (Some(old), Some(new)) = (old.panes, &mut new.panes) {
        pane(old, new);
    }
}

/// How many sessions it opens: its panes, and its tabs of files.
pub fn workspace_sessions(w: &Workspace) -> u32 {
    fn count(n: &PaneLayout) -> u32 {
        match &n.split {
            Some(s) => count(&s.first) + count(&s.second),
            None => 1,
        }
    }
    w.tabs
        .iter()
        .map(|t| t.panes.as_ref().map_or(1, count))
        .sum()
}

pub fn create_workspace(vault: &mut Vault, edit: WorkspaceEdit) -> Result<ItemId> {
    let mut w = Workspace::default();
    edit.apply(&mut w)?;
    vault.create(Data::Workspace(w))
}

/// Saves `edit` over workspace `id` as read at `rev`, and returns its new
/// revision. Over one that changed meanwhile it needs `base`, as
/// [`update_host`](super::update_host) does, and only a new name is no
/// conflict: the tabs of `edit` take the place of those that were read.
pub fn update_workspace(
    vault: &mut Vault,
    id: ItemId,
    rev: u64,
    edit: WorkspaceEdit,
    base: Option<WorkspaceEdit>,
) -> Result<u64> {
    let mut w = vault.workspace(id)?.clone();
    let (edit, rev) = rebase(vault, id, rev, edit, base, |base, mine| {
        WorkspaceEdit::merge(base, mine, WorkspaceEdit::of(&w))
    })?;
    edit.apply(&mut w)?;
    vault.update(id, rev, Data::Workspace(w))
}

/// Renames it, leaving its tabs as they are.
pub fn rename_workspace(vault: &mut Vault, id: ItemId, rev: u64, name: &str) -> Result<u64> {
    let mut w = vault.workspace(id)?.clone();
    w.name = name.trim().to_owned();
    vault.update(id, rev, Data::Workspace(w))
}

#[cfg(test)]
mod tests {
    use super::super::revision;
    use super::*;

    fn pane(host: Option<ItemId>) -> PaneEdit {
        PaneEdit {
            target: Some(Target {
                host,
                ..Target::default()
            }),
            ..PaneEdit::default()
        }
    }

    fn split(vertical: bool, ratio: f64) -> PaneEdit {
        PaneEdit {
            split: Some(SplitEdit { vertical, ratio }),
            ..PaneEdit::default()
        }
    }

    fn of_panes(panes: Vec<PaneEdit>) -> TabEdit {
        TabEdit {
            panes,
            ..TabEdit::default()
        }
    }

    fn future(what: &str) -> Extra {
        let mut extra = Extra::new();
        extra.insert("future".into(), what.into());
        extra
    }

    #[test]
    fn panes_go_through_their_preorder_and_back() {
        let host = ItemId::new();
        // [local | [host / empty]]
        let edit = WorkspaceEdit {
            name: " Producción ".into(),
            tabs: vec![
                TabEdit {
                    title: Some("web".into()),
                    panes: vec![
                        split(false, 0.3),
                        pane(None),
                        split(true, 0.3),
                        PaneEdit {
                            active: true,
                            ..pane(Some(host))
                        },
                        PaneEdit::default(),
                    ],
                    sftp: None,
                },
                TabEdit {
                    title: None,
                    panes: vec![],
                    sftp: Some(Target {
                        address: Some("10.0.0.5".into()),
                        user: Some("deploy".into()),
                        port: Some(2222),
                        ..Target::default()
                    }),
                },
            ],
            active: 7,
        };
        let mut w = Workspace::default();
        edit.clone().apply(&mut w).unwrap();
        assert_eq!(w.name, "Producción");
        assert_eq!(w.active, 1, "an index past the end is the last tab");
        assert_eq!(workspace_sessions(&w), 4);
        let back = WorkspaceEdit::of(&w);
        assert_eq!(back.tabs[0].panes, edit.tabs[0].panes);
        assert_eq!(back.tabs[1], edit.tabs[1]);
    }

    #[test]
    fn panes_nested_too_deep_are_invalid() {
        let nested = |depth| WorkspaceEdit {
            name: "x".into(),
            tabs: vec![of_panes(vec![split(false, 0.5); depth])],
            active: 0,
        };
        nested(32).apply(&mut Workspace::default()).unwrap();
        let e = nested(33).apply(&mut Workspace::default()).unwrap_err();
        assert!(matches!(e, Error::Invalid("panes nested too deep")), "{e}");
    }

    #[test]
    fn a_list_cut_short_ends_in_empty_panes() {
        let edit = WorkspaceEdit {
            name: "x".into(),
            tabs: vec![of_panes(vec![split(false, f64::NAN)])],
            active: 0,
        };
        let mut w = Workspace::default();
        edit.apply(&mut w).unwrap();
        let split = w.tabs[0].panes.as_ref().unwrap().split.as_ref().unwrap();
        assert_eq!(split.ratio, 0.5);
        assert_eq!(split.first, PaneLayout::default());
        assert_eq!(workspace_sessions(&w), 2);
    }

    #[test]
    fn a_workspace_is_saved_tidied_up() {
        let mut vault = Vault::open_in_memory().unwrap();
        let edit = WorkspaceEdit {
            name: "x".into(),
            tabs: vec![TabEdit {
                title: Some(" ".into()),
                panes: vec![
                    split(false, 2.0),
                    PaneEdit {
                        target: Some(Target {
                            address: Some(" 10.0.0.5 ".into()),
                            user: Some(" ".into()),
                            port: Some(0),
                            ..Target::default()
                        }),
                        ..PaneEdit::default()
                    },
                    pane(None),
                ],
                sftp: None,
            }],
            active: 0,
        };
        let id = create_workspace(&mut vault, edit).unwrap();
        let tab = &vault.workspace(id).unwrap().tabs[0];
        assert_eq!(tab.title, None);
        let split = tab.panes.as_ref().unwrap().split.as_ref().unwrap();
        assert_eq!(split.ratio, 0.95);
        let expected = Target {
            address: Some("10.0.0.5".into()),
            ..Target::default()
        };
        assert_eq!(split.first.target, Some(expected));
    }

    /// The editor cannot give back what a newer version wrote: it stays in
    /// the workspace, and in each tab that still opens the same.
    #[test]
    fn saving_a_workspace_keeps_what_the_editor_does_not_know() {
        let host = ItemId::new();
        let leaf = |host, what| PaneLayout {
            target: Some(Target {
                host,
                extra: future(what),
                ..Target::default()
            }),
            extra: future(what),
            ..PaneLayout::default()
        };
        let panes = WorkspaceTab {
            title: Some("web".into()),
            panes: Some(PaneLayout {
                split: Some(Box::new(PaneSplit {
                    vertical: false,
                    ratio: 0.5,
                    first: leaf(Some(host), "first"),
                    second: leaf(None, "second"),
                    extra: future("split"),
                })),
                extra: future("root"),
                ..PaneLayout::default()
            }),
            extra: future("panes"),
            ..WorkspaceTab::default()
        };
        let files = WorkspaceTab {
            sftp: Some(Target {
                host: Some(host),
                extra: future("target"),
                ..Target::default()
            }),
            extra: future("files"),
            ..WorkspaceTab::default()
        };
        let stored = Workspace {
            name: "Prod".into(),
            tabs: vec![panes.clone(), files.clone()],
            active: 0,
            extra: future("workspace"),
        };
        let mut vault = Vault::open_in_memory().unwrap();
        let id = vault.create(Data::Workspace(stored.clone())).unwrap();

        let rev = revision(&vault, id);
        let rev = rename_workspace(&mut vault, id, rev, " Production ").unwrap();
        let renamed = Workspace {
            name: "Production".into(),
            ..stored
        };
        assert_eq!(*vault.workspace(id).unwrap(), renamed);

        // In another order, with a new one, and the first one touched up.
        let mut edit = WorkspaceEdit::of(&renamed);
        assert_eq!(edit.tabs[1].sftp.as_ref().unwrap().extra, Extra::new());
        edit.tabs[0].title = None;
        edit.tabs[0].panes[0] = split(true, 0.3);
        edit.tabs[0].panes[2].active = true;
        edit.tabs.reverse();
        edit.tabs.insert(0, of_panes(vec![pane(Some(host))]));
        update_workspace(&mut vault, id, rev, edit, None).unwrap();

        let mut touched = panes;
        touched.title = None;
        let root = touched.panes.as_mut().unwrap().split.as_mut().unwrap();
        root.vertical = true;
        root.ratio = 0.3;
        root.second.active = true;
        let new = WorkspaceTab {
            panes: Some(PaneLayout {
                target: Some(Target {
                    host: Some(host),
                    ..Target::default()
                }),
                ..PaneLayout::default()
            }),
            ..WorkspaceTab::default()
        };
        let expected = Workspace {
            tabs: vec![new, files, touched],
            ..renamed
        };
        assert_eq!(*vault.workspace(id).unwrap(), expected);

        // Nor in one that was renamed meanwhile.
        let read = WorkspaceEdit::of(&expected);
        let rev = revision(&vault, id);
        rename_workspace(&mut vault, id, rev, "Live").unwrap();
        let mut late = read.clone();
        late.tabs.pop();
        update_workspace(&mut vault, id, rev, late, Some(read)).unwrap();
        let mut expected = Workspace {
            name: "Live".into(),
            ..expected
        };
        expected.tabs.pop();
        assert_eq!(*vault.workspace(id).unwrap(), expected);
    }

    #[test]
    fn a_workspace_merges_three_ways() {
        let mut vault = Vault::open_in_memory().unwrap();
        let base = WorkspaceEdit {
            name: "Prod".into(),
            tabs: vec![of_panes(vec![pane(None)]), of_panes(vec![pane(None)])],
            active: 0,
        };
        let id = create_workspace(&mut vault, base.clone()).unwrap();
        let rev = revision(&vault, id);
        let current = rename_workspace(&mut vault, id, rev, "Production").unwrap();

        let mine = WorkspaceEdit {
            name: "Live".into(),
            ..base.clone()
        };
        let e = update_workspace(&mut vault, id, rev, mine, Some(base.clone())).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "two names: {e}");

        // Its tabs, over a new name.
        let mine = WorkspaceEdit {
            tabs: vec![of_panes(vec![pane(Some(ItemId::new()))])],
            ..base.clone()
        };
        let saved =
            update_workspace(&mut vault, id, rev, mine.clone(), Some(base.clone())).unwrap();
        assert_eq!(saved, current + 1);
        let expected = WorkspaceEdit {
            name: "Production".into(),
            ..mine
        };
        let now = |vault: &Vault| WorkspaceEdit::of(vault.workspace(id).unwrap());
        assert_eq!(now(&vault), expected);

        // Any tabs over others, also those it had: they are what was agreed
        // to put there.
        let changes: [fn(&mut WorkspaceEdit); 3] =
            [|_| (), |e| drop(e.tabs.pop()), |e| e.active = 1];
        for change in changes {
            let mut mine = base.clone();
            change(&mut mine);
            let e = update_workspace(&mut vault, id, rev, mine.clone(), Some(base.clone()))
                .unwrap_err();
            assert!(matches!(e, Error::Conflict { .. }), "{mine:?}: {e}");
        }
        assert_eq!(now(&vault), expected, "a conflict saves nothing");
    }

    /// Two terminals on one host: what a newer version wrote in one does not
    /// end up in the other.
    #[test]
    fn tabs_on_the_same_place_go_by_their_title() {
        let tab = |title: &str| WorkspaceTab {
            title: Some(title.into()),
            panes: Some(PaneLayout {
                target: Some(Target::default()),
                ..PaneLayout::default()
            }),
            extra: future(title),
            ..WorkspaceTab::default()
        };
        let after = |change: fn(&mut Vec<TabEdit>)| {
            let mut w = Workspace {
                tabs: vec![tab("a"), tab("b")],
                ..Workspace::default()
            };
            let mut edit = WorkspaceEdit::of(&w);
            change(&mut edit.tabs);
            edit.apply(&mut w).unwrap();
            w.tabs
        };

        assert_eq!(after(|tabs| drop(tabs.remove(0))), [tab("b")]);
        assert_eq!(after(|tabs| tabs.reverse()), [tab("b"), tab("a")]);
        let renamed = WorkspaceTab {
            title: Some("c".into()),
            ..tab("b")
        };
        let swapped = after(|tabs| {
            tabs.reverse();
            tabs[0].title = Some("c".into());
        });
        assert_eq!(swapped, [renamed, tab("a")]);
    }

    #[test]
    fn a_workspace_that_changed_meanwhile_is_a_conflict() {
        let mut vault = Vault::open_in_memory().unwrap();
        let edit = WorkspaceEdit {
            name: "x".into(),
            tabs: vec![of_panes(vec![pane(None)])],
            active: 0,
        };
        let id = create_workspace(&mut vault, edit.clone()).unwrap();
        let rev = revision(&vault, id);
        assert_eq!(rename_workspace(&mut vault, id, rev, "y").unwrap(), rev + 1);
        let e = update_workspace(&mut vault, id, rev, edit, None).unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "{e}");
        let e = rename_workspace(&mut vault, id, rev, "z").unwrap_err();
        assert!(matches!(e, Error::Conflict { .. }), "{e}");
        assert_eq!(vault.workspace(id).unwrap().name, "y");
    }
}
