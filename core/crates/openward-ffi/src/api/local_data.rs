//! Only UI documents leave Rust while unlocked; encryption keys never do.
use super::{app::OpenWard, vault::VaultError};
use flutter_rust_bridge::frb;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LocalDocument {
    History,
    Recent,
    SshSessions,
}
#[frb(ignore)]
fn name(kind: LocalDocument) -> &'static str {
    match kind {
        LocalDocument::History => "history",
        LocalDocument::Recent => "recent",
        LocalDocument::SshSessions => "ssh_sessions",
    }
}
impl OpenWard {
    #[frb(sync)]
    pub fn read_local_document(&self, kind: LocalDocument) -> Result<Option<String>, VaultError> {
        let gate = self.app.security().gate();
        Ok(
            super::security::access(&gate, false, || self.app.protected().document(name(kind)))??
                .map(|s| s.to_string()),
        )
    }
    /// Returns with it on its way to the disk, sealed if the vault is
    /// encrypted; [`flush_local_document`](Self::flush_local_document) waits
    /// for it to be there.
    #[frb(sync)]
    pub fn write_local_document(
        &self,
        kind: LocalDocument,
        json: String,
    ) -> Result<(), VaultError> {
        let json = zeroize::Zeroizing::new(json);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            self.app.protected().write_document(name(kind), &json)
        })??;
        Ok(())
    }
    #[frb(sync)]
    pub fn erase_local_document(&self, kind: LocalDocument) -> Result<(), VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            self.app.protected().erase_document(name(kind))
        })??;
        Ok(())
    }
    /// Waits until the document is on disk as it was last written, or erased;
    /// fails if it could not be. It answers with the vault locked too: it
    /// says nothing of what the document holds, and quitting asks from the
    /// lock screen.
    pub fn flush_local_document(&self, kind: LocalDocument) -> Result<(), VaultError> {
        Ok(self.app.protected().flush_document(name(kind))?)
    }
}
