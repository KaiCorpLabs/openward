//! Creating and editing what the vault keeps, as an editor asks for it: an
//! edit has only what this version knows, and saving it keeps the rest of
//! the stored item as it is.
//!
//! An editor that says what it read (`base`) can save over an item that
//! changed meanwhile. That is for a window open on this device, not a way
//! to sync (ADR-005).

mod group;
mod host;
mod identity;
mod settings;
mod snippet;
mod tunnel;
mod workspace;

pub use group::{GroupEdit, create_group, update_group};
pub use host::{HostEdit, create_host, order_favorites, set_favorite, update_host};
pub use identity::{IdentityEdit, create_identity, update_identity};
pub use snippet::{SnippetEdit, create_snippet, update_snippet};
pub use tunnel::{TunnelEdit, create_tunnel};
pub use workspace::{
    PaneEdit, SplitEdit, TabEdit, WorkspaceEdit, create_workspace, rename_workspace,
    update_workspace, workspace_sessions,
};

use vaelik_vault::proto::ItemId;
use vaelik_vault::{Error, Result, Vault};

fn revision(vault: &Vault, id: ItemId) -> u64 {
    vault.get(id).map_or(0, |i| i.rev)
}

/// What to save, and from which revision: `edit` as it is, or put by
/// `merge` over an item that changed since `base` was read.
fn rebase<E>(
    vault: &Vault,
    id: ItemId,
    rev: u64,
    edit: E,
    base: Option<E>,
    merge: impl FnOnce(&E, E) -> Option<E>,
) -> Result<(E, u64)> {
    let current = revision(vault, id);
    match base {
        Some(base) if current != rev => match merge(&base, edit) {
            Some(merged) => Ok((merged, current)),
            None => Err(Error::Conflict {
                id,
                expected: rev,
                current,
            }),
        },
        _ => Ok((edit, rev)),
    }
}
