//! Workspaces as Dart sees them: tabs and panes saved to open again. A
//! tab's panes travel as a list in preorder (a split, then its first part,
//! then its second), so Dart gets no recursive type.

use flutter_rust_bridge::frb;
use vaelik_app::library::{self, PaneEdit, SplitEdit, TabEdit, WorkspaceEdit};
use vaelik_app::vault::proto::Target;

use super::app::Vaelik;
use super::vault::VaultError;

/// A saved host (`host_id`), an address, or (none of them) a shell here.
#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WorkspaceTarget {
    pub host_id: Option<String>,
    pub address: Option<String>,
    pub user: Option<String>,
    pub port: Option<u16>,
}

#[frb(non_opaque)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WorkspaceSplit {
    /// One above the other; otherwise side by side.
    pub vertical: bool,
    pub ratio: f64,
}

/// A split (followed by its two parts), a pane with a target, or a pane
/// that asks what to open.
#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq)]
pub struct WorkspacePane {
    pub split: Option<WorkspaceSplit>,
    pub target: Option<WorkspaceTarget>,
    /// Had the keyboard.
    pub active: bool,
}

/// Terminals (`panes`, in preorder) or a file browser (`sftp`).
#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq)]
pub struct WorkspaceTabSpec {
    pub title: Option<String>,
    pub panes: Vec<WorkspacePane>,
    pub sftp: Option<WorkspaceTarget>,
}

#[frb(non_opaque)]
#[derive(Clone, Debug, PartialEq)]
pub struct WorkspaceSpec {
    pub name: String,
    pub tabs: Vec<WorkspaceTabSpec>,
    /// The tab in front, by index.
    pub active: u32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct WorkspaceView {
    pub id: String,
    pub rev: u64,
    pub spec: WorkspaceSpec,
    /// Panes and tabs, to say how much it opens.
    pub sessions: u32,
}

impl WorkspaceTarget {
    fn of(t: Target) -> Self {
        Self {
            host_id: t.host.map(|h| h.to_string()),
            address: t.address,
            user: t.user,
            port: t.port,
        }
    }

    fn into_target(self) -> anyhow::Result<Target> {
        Ok(Target {
            host: super::vault::opt_id(&self.host_id)?,
            address: self.address,
            user: self.user,
            port: self.port,
            extra: Default::default(),
        })
    }
}

impl WorkspacePane {
    fn of(edit: PaneEdit) -> Self {
        Self {
            split: edit.split.map(|s| WorkspaceSplit {
                vertical: s.vertical,
                ratio: s.ratio,
            }),
            target: edit.target.map(WorkspaceTarget::of),
            active: edit.active,
        }
    }

    fn into_edit(self) -> anyhow::Result<PaneEdit> {
        Ok(PaneEdit {
            split: self.split.map(|s| SplitEdit {
                vertical: s.vertical,
                ratio: s.ratio,
            }),
            target: self.target.map(WorkspaceTarget::into_target).transpose()?,
            active: self.active,
        })
    }
}

impl WorkspaceTabSpec {
    fn of(edit: TabEdit) -> Self {
        Self {
            title: edit.title,
            panes: edit.panes.into_iter().map(WorkspacePane::of).collect(),
            sftp: edit.sftp.map(WorkspaceTarget::of),
        }
    }

    fn into_edit(self) -> anyhow::Result<TabEdit> {
        Ok(TabEdit {
            title: self.title,
            panes: self
                .panes
                .into_iter()
                .map(WorkspacePane::into_edit)
                .collect::<anyhow::Result<_>>()?,
            sftp: self.sftp.map(WorkspaceTarget::into_target).transpose()?,
        })
    }
}

impl WorkspaceSpec {
    fn of(edit: WorkspaceEdit) -> Self {
        Self {
            name: edit.name,
            tabs: edit.tabs.into_iter().map(WorkspaceTabSpec::of).collect(),
            active: edit.active,
        }
    }

    fn into_edit(self) -> anyhow::Result<WorkspaceEdit> {
        Ok(WorkspaceEdit {
            name: self.name,
            tabs: self
                .tabs
                .into_iter()
                .map(WorkspaceTabSpec::into_edit)
                .collect::<anyhow::Result<_>>()?,
            active: self.active,
        })
    }
}

impl Vaelik {
    /// Every workspace, by name.
    #[frb(sync)]
    pub fn workspaces(&self) -> Vec<WorkspaceView> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            let vault = self.app.vault();
            vault
                .workspaces()
                .into_iter()
                .map(|(wid, w)| WorkspaceView {
                    id: wid.to_string(),
                    rev: vault.get(wid).map_or(0, |i| i.rev),
                    spec: WorkspaceSpec::of(WorkspaceEdit::of(w)),
                    sessions: library::workspace_sessions(w),
                })
                .collect()
        })
        .unwrap_or_default()
    }

    pub fn create_workspace(&self, spec: WorkspaceSpec) -> Result<String, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let edit = spec.into_edit()?;
            let wid = library::create_workspace(&mut self.app.vault(), edit)?;
            Ok(wid.to_string())
        })?
    }

    /// Returns the new revision. The tabs of `spec` take the place of those
    /// of `base`, the spec as it was read: with it, one that was only renamed
    /// since `rev` keeps its new name, and other tabs are a conflict.
    pub fn update_workspace(
        &self,
        id: String,
        rev: u64,
        spec: WorkspaceSpec,
        base: Option<WorkspaceSpec>,
    ) -> Result<u64, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let wid = super::vault::id(&id)?;
            let edit = spec.into_edit()?;
            let base = base.map(WorkspaceSpec::into_edit).transpose()?;
            let rev = library::update_workspace(&mut self.app.vault(), wid, rev, edit, base)?;
            Ok(rev)
        })?
    }

    /// Renames it, leaving its tabs as they are.
    pub fn rename_workspace(&self, id: String, rev: u64, name: String) -> Result<u64, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let wid = super::vault::id(&id)?;
            let rev = library::rename_workspace(&mut self.app.vault(), wid, rev, &name)?;
            Ok(rev)
        })?
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use vaelik_app::vault::proto::ItemId;

    #[test]
    fn a_workspace_goes_through_its_edit_and_back() {
        let pane = |split, target, active| WorkspacePane {
            split,
            target,
            active,
        };
        let on_host = WorkspaceTarget {
            host_id: Some(ItemId::new().to_string()),
            address: None,
            user: None,
            port: None,
        };
        let split = WorkspaceSplit {
            vertical: true,
            ratio: 0.3,
        };
        let spec = WorkspaceSpec {
            name: "Producción".into(),
            tabs: vec![
                WorkspaceTabSpec {
                    title: Some("web".into()),
                    panes: vec![
                        pane(Some(split), None, false),
                        pane(None, Some(on_host), true),
                        pane(None, None, false),
                    ],
                    sftp: None,
                },
                WorkspaceTabSpec {
                    title: None,
                    panes: vec![],
                    sftp: Some(WorkspaceTarget {
                        host_id: None,
                        address: Some("10.0.0.5".into()),
                        user: Some("deploy".into()),
                        port: Some(2222),
                    }),
                },
            ],
            active: 1,
        };
        let edit = spec.clone().into_edit().unwrap();
        assert_eq!(WorkspaceSpec::of(edit), spec);
    }
}
