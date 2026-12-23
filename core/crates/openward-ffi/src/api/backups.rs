//! No archive contents, credentials, or decrypted private keys return to Dart.
use super::{app::OpenWard, vault::VaultError};
use flutter_rust_bridge::frb;
use openward_app::backups::{Format, Preview};
use zeroize::Zeroizing;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BackupFormat {
    /// Opens with the password it had, or with the kit.
    Encrypted,
    /// Opens with the kit alone.
    KitOnly,
    Json,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BackupPreview {
    pub format: BackupFormat,
    pub items: u32,
    pub secrets: u32,
    pub unreadable: u32,
    pub digest: String,
    pub destination_empty: bool,
}
impl From<Format> for BackupFormat {
    fn from(f: Format) -> Self {
        match f {
            Format::Encrypted => Self::Encrypted,
            Format::KitOnly => Self::KitOnly,
            Format::Json => Self::Json,
        }
    }
}
impl From<Preview> for BackupPreview {
    fn from(p: Preview) -> Self {
        Self {
            format: p.format.into(),
            items: p.items as u32,
            secrets: p.secrets as u32,
            unreadable: p.unreadable as u32,
            digest: p.digest,
            destination_empty: p.destination_empty,
        }
    }
}
/// A vault that was set aside to start with an empty one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PreviousVaultView {
    pub name: String,
    pub path: String,
    /// When, in seconds since 1970.
    pub at: i64,
}
impl OpenWard {
    /// Whether a copy can be restored in this vault: it is encrypted, open
    /// and has nothing in it.
    #[frb(sync)]
    pub fn vault_takes_a_restore(&self) -> bool {
        self.app.vault().empty_for_restore().is_ok()
    }
    /// The next time the app opens, it does so with an empty vault; this one
    /// is set aside, whole.
    pub fn start_over(&self) -> Result<(), VaultError> {
        self.app.start_over().map_err(Into::into)
    }
    #[frb(sync)]
    pub fn starts_over(&self) -> bool {
        self.app.starts_over()
    }
    pub fn cancel_start_over(&self) -> Result<(), VaultError> {
        self.app.cancel_start_over().map_err(Into::into)
    }
    /// The vaults set aside, the last one first.
    #[frb(sync)]
    pub fn previous_vaults(&self) -> Vec<PreviousVaultView> {
        self.app
            .previous_vaults()
            .into_iter()
            .map(|p| PreviousVaultView {
                name: p.name,
                path: p.path.display().to_string(),
                at: p.at as i64,
            })
            .collect()
    }
    /// Deletes one of them for good.
    pub fn delete_previous_vault(&self, name: String) -> Result<(), VaultError> {
        self.app.delete_previous_vault(&name).map_err(Into::into)
    }
    /// Returns how many records are not in the copy: the ones set aside,
    /// and any other that does not verify.
    pub fn export_vault_backup(
        &self,
        path: String,
        format: BackupFormat,
        password: String,
        acknowledge_plaintext: bool,
    ) -> Result<u32, VaultError> {
        self.app
            .export_vault_backup(
                std::path::Path::new(&path),
                match format {
                    BackupFormat::Encrypted => Format::Encrypted,
                    BackupFormat::KitOnly => Format::KitOnly,
                    BackupFormat::Json => Format::Json,
                },
                Zeroizing::new(password),
                acknowledge_plaintext,
            )
            .map(|left_out| left_out as u32)
            .map_err(Into::into)
    }
    /// What the file says it is, to ask for what opens it.
    pub fn vault_backup_format(&self, path: String) -> Result<BackupFormat, VaultError> {
        openward_app::backups::format_of(std::path::Path::new(&path))
            .map(Into::into)
            .map_err(Into::into)
    }
    pub fn preview_vault_backup(
        &self,
        path: String,
        credential: String,
        use_kit: bool,
    ) -> Result<BackupPreview, VaultError> {
        self.app
            .preview_vault_backup(
                std::path::Path::new(&path),
                Zeroizing::new(credential),
                use_kit,
            )
            .map(Into::into)
            .map_err(Into::into)
    }
    pub fn restore_vault_backup(
        &self,
        path: String,
        credential: String,
        use_kit: bool,
        expected_digest: String,
        confirmed: bool,
    ) -> Result<(), VaultError> {
        self.app
            .restore_vault_backup(
                std::path::Path::new(&path),
                Zeroizing::new(credential),
                use_kit,
                &expected_digest,
                confirmed,
            )
            .map_err(Into::into)
    }
}
