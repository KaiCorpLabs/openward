//! File operations stay in Rust. UI receives counts and a file digest only.
use crate::{
    App,
    vault::{
        self, Refusal,
        backup::{Opens, Snapshot},
    },
};
use sha2::{Digest, Sha256};
use std::{io::Write, path::Path};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    /// Opens with the password it had, or with the kit.
    Encrypted,
    /// Opens with the kit alone: no password can be tried on it.
    KitOnly,
    Json,
}
/// What a file says it is. The rest of it is not read, and nothing verified.
pub fn format_of(path: &Path) -> vault::Result<Format> {
    use std::io::Read;
    let mut start = Vec::new();
    std::fs::File::open(path)?.take(5).read_to_end(&mut start)?;
    kind(&start)
}
fn kind(bytes: &[u8]) -> vault::Result<Format> {
    // An encrypted copy of 0.4. Those in JSON are read.
    if bytes.starts_with(b"OWVA") {
        return Err(vault::Error::BeforeRename);
    }
    if !bytes.starts_with(b"VKVA") {
        return Ok(Format::Json);
    }
    Ok(match Opens::of(bytes)? {
        Opens::PasswordOrKit => Format::Encrypted,
        Opens::KitOnly => Format::KitOnly,
    })
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Preview {
    pub format: Format,
    pub items: usize,
    pub secrets: usize,
    pub unreadable: usize,
    pub digest: String,
    pub destination_empty: bool,
}
fn digest(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|v| format!("{v:02x}"))
        .collect()
}
fn read(
    path: &Path,
    credential: &[u8],
    use_kit: bool,
) -> vault::Result<(Snapshot, Format, String)> {
    let bytes = Zeroizing::new(
        crate::protected::read_optional(path, vaelik_crypto::backup::MAX_ARCHIVE)
            .map_err(|e| match e.get_ref() {
                Some(e) if e.is::<crate::protected::Damage>() => {
                    Refusal::NotABackup("not a regular file, or too big").into()
                }
                _ => vault::Error::from(e),
            })?
            .ok_or(std::io::Error::from(std::io::ErrorKind::NotFound))?,
    );
    let hash = digest(&bytes);
    let format = kind(&bytes).map_err(not_a_backup)?;
    let snapshot = match format {
        Format::Encrypted | Format::KitOnly => Snapshot::open(&bytes, credential, use_kit),
        Format::Json => Snapshot::parse(&bytes),
    }
    .map_err(not_a_backup)?;
    Ok((snapshot, format, hash))
}
/// What is wrong with the file, told apart from what is wrong with the
/// password, with its version or with this computer.
fn not_a_backup(e: vault::Error) -> vault::Error {
    use vaelik_crypto::Error as Crypto;
    match e {
        vault::Error::Invalid(why) => Refusal::NotABackup(why).into(),
        vault::Error::Crypto(
            Crypto::Limit
            | Crypto::Encoding
            | Crypto::Context
            | Crypto::Signature
            | Crypto::Authentication,
        ) => Refusal::NotABackup("its contents do not verify").into(),
        e => e,
    }
}
/// Whether the file is a copy Vaelik made, encrypted or not as this one: a
/// vault in use, a link or somebody else's file is not.
fn is_copy(path: &Path, format: Format) -> bool {
    use std::io::Read;
    if !std::fs::symlink_metadata(path).is_ok_and(|m| m.is_file()) {
        return false;
    }
    let mut start = Vec::new();
    let read = std::fs::File::open(path).and_then(|f| f.take(64).read_to_end(&mut start));
    read.is_ok()
        && if format == Format::Json {
            start.starts_with(b"{")
                && start
                    .windows(vault::backup::JSON_FORMAT.len())
                    .any(|w| w == vault::backup::JSON_FORMAT.as_bytes())
        } else {
            start.starts_with(b"VKVA")
        }
}
fn stage(path: &Path, bytes: &[u8]) -> vault::Result<tempfile::NamedTempFile> {
    let mut file = tempfile::NamedTempFile::new_in(
        path.parent()
            .ok_or(vault::Error::Invalid("invalid backup destination"))?,
    )?;
    file.write_all(bytes)?;
    file.as_file().sync_all()?;
    Ok(file)
}
/// `replacing`: the copy that may be in its place, which the system's panel
/// has asked about. Anything else there stays, and is an error.
fn install(
    file: tempfile::NamedTempFile,
    path: &Path,
    replacing: Option<Format>,
) -> vault::Result<()> {
    // Close the writer first for Windows; noclobber also rejects symlink leaves.
    let file = file.into_temp_path();
    match file.persist_noclobber(path) {
        Ok(()) => {}
        Err(e)
            if e.error.kind() == std::io::ErrorKind::AlreadyExists
                && replacing.is_some_and(|format| is_copy(path, format)) =>
        {
            e.path.persist(path).map_err(|e| e.error)?;
        }
        Err(e) => return Err(e.error.into()),
    }
    #[cfg(unix)]
    std::fs::File::open(
        path.parent()
            .ok_or(vault::Error::Invalid("invalid backup destination"))?,
    )?
    .sync_all()?;
    Ok(())
}
impl App {
    /// Writes a copy of the vault to a new file, or in place of another copy
    /// if this one is whole. Returns how many rows did
    /// not open, and so are not in it.
    pub fn export_vault_backup(
        &self,
        path: &Path,
        format: Format,
        password: Zeroizing<String>,
        acknowledge_plaintext: bool,
    ) -> vault::Result<usize> {
        let gate = self.security().gate();
        let epoch = gate.ticket()?;
        let (bytes, left_out) = match format {
            Format::Encrypted | Format::KitOnly => {
                let copy = self.vault().export_backup(if format == Format::KitOnly {
                    Opens::KitOnly
                } else {
                    Opens::PasswordOrKit
                })?;
                (Zeroizing::new(copy.data), copy.left_out)
            }
            Format::Json => {
                let credentials = self.vault().credentials()?;
                let proof = credentials.verify_password(password.as_bytes())?;
                let copy = self.vault().export_json(&proof, acknowledge_plaintext)?;
                (copy.data, copy.left_out)
            }
        };
        gate.check(epoch)?;
        let staged = stage(path, &bytes)?;
        let access = gate.read()?;
        if access.epoch() != epoch {
            return Err(vault::Error::Locked);
        }
        // One that lacks records never takes the place of one that may not.
        install(staged, path, (left_out == 0).then_some(format))?;
        Ok(left_out)
    }
    pub fn preview_vault_backup(
        &self,
        path: &Path,
        credential: Zeroizing<String>,
        use_kit: bool,
    ) -> vault::Result<Preview> {
        let gate = self.security().gate();
        let epoch = gate.ticket()?;
        let (snapshot, format, digest) = read(path, credential.as_bytes(), use_kit)?;
        let summary = snapshot.summary();
        let destination_empty = self.vault().empty_for_restore().is_ok();
        gate.check(epoch)?;
        Ok(Preview {
            format,
            items: summary.items,
            secrets: summary.secrets,
            unreadable: summary.unreadable,
            digest,
            destination_empty,
        })
    }
    pub fn restore_vault_backup(
        &self,
        path: &Path,
        credential: Zeroizing<String>,
        use_kit: bool,
        expected_digest: &str,
        confirmed: bool,
    ) -> vault::Result<()> {
        if !confirmed {
            return Err(vault::Error::Invalid("confirm backup restoration"));
        }
        let gate = self.security().gate();
        let epoch = gate.ticket()?;
        let (snapshot, _, digest) = read(path, credential.as_bytes(), use_kit)?;
        if expected_digest != digest {
            return Err(Refusal::BackupChanged.into());
        }
        // Let go of it before asking for the gate, which always comes first.
        // Applying checks that nothing changed in between.
        let import = self.vault().prepare_restore(snapshot)?;
        let access = gate.read()?;
        if access.epoch() != epoch {
            return Err(vault::Error::Locked);
        }
        self.vault().apply_restore(import)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Local;
    use crate::vault::{
        Vault,
        proto::{Data, Host},
    };
    use vaelik_crypto::{password::KdfParams, unlock::RecoveryKit};
    fn fixture() -> (tempfile::TempDir, App) {
        let d = tempfile::tempdir().unwrap();
        let path = d.path().join("vault.db");
        drop(Vault::open(&path).unwrap());
        drop(
            Vault::migrate_with_recovery(
                &path,
                b"Public D7 fixture password",
                KdfParams::new(65536, 1).unwrap(),
                &RecoveryKit::from_secret(Zeroizing::new([42; 32])),
            )
            .unwrap(),
        );
        let app = App::open_as(
            d.path(),
            Local {
                home: d.path().into(),
                user: "fixture".into(),
                ssh_dir: d.path().join("ssh"),
                system_ssh_dir: d.path().join("system"),
                agent: None,
            },
        )
        .unwrap();
        app.security()
            .unlock(b"Public D7 fixture password")
            .unwrap();
        (d, app)
    }
    fn credential() -> Zeroizing<String> {
        Zeroizing::new("Public D7 fixture password".into())
    }
    #[test]
    fn files_never_clobber_and_changed_preview_or_locked_state_never_restores() {
        let (d, source) = fixture();
        source
            .vault()
            .create(Data::Host(Host {
                label: "backup TEST".into(),
                address: "backup.invalid".into(),
                ..Default::default()
            }))
            .unwrap();
        let archive = d.path().join("copy.vaelik");
        source
            .export_vault_backup(
                &archive,
                Format::Encrypted,
                Zeroizing::new(String::new()),
                false,
            )
            .unwrap();
        let original = std::fs::read(&archive).unwrap();
        // DS-102: over another copy it works; over anything else, not even a
        // clear one or the vault itself, and it says why.
        let foreign = d.path().join("foreign.vaelik");
        for bytes in [
            &b"SQLite format 3\0"[..],
            b"{\"format\":\"vaelik-vault\"",
            b"",
        ] {
            std::fs::write(&foreign, bytes).unwrap();
            assert!(matches!(
                source.export_vault_backup(&foreign, Format::Encrypted, credential(), false),
                Err(vault::Error::Io(e)) if e.kind() == std::io::ErrorKind::AlreadyExists
            ));
            assert_eq!(std::fs::read(&foreign).unwrap(), bytes);
        }
        for (name, format) in [
            ("again.vaelik", Format::Encrypted),
            ("again.vaelik", Format::KitOnly),
            ("again.json", Format::Json),
            ("again.json", Format::Json),
        ] {
            let path = d.path().join(name);
            source
                .export_vault_backup(&path, format, credential(), true)
                .unwrap();
            assert_eq!(format_of(&path).unwrap(), format);
        }
        #[cfg(unix)]
        {
            let link = d.path().join("link.vaelik");
            std::os::unix::fs::symlink(&archive, &link).unwrap();
            assert!(
                source
                    .export_vault_backup(&link, Format::Encrypted, credential(), false)
                    .is_err()
            );
        }
        // Nothing left behind by the ones that failed.
        assert!(
            !std::fs::read_dir(d.path())
                .unwrap()
                .any(|e| { e.unwrap().file_name().to_string_lossy().starts_with(".tmp") })
        );
        assert_eq!(std::fs::read(&archive).unwrap(), original);
        assert!(
            source
                .export_vault_backup(
                    &d.path().join("missing").join("full-disk.vaelik"),
                    Format::Encrypted,
                    credential(),
                    false
                )
                .is_err()
        );
        let (_other, target) = fixture();
        let view = target
            .preview_vault_backup(&archive, credential(), false)
            .unwrap();
        assert!(view.destination_empty);
        assert_eq!(view.items, 1);
        let mut changed = original.clone();
        *changed.last_mut().unwrap() ^= 1;
        std::fs::write(&archive, changed).unwrap();
        assert!(
            target
                .restore_vault_backup(&archive, credential(), false, &view.digest, true)
                .is_err()
        );
        assert!(target.vault().hosts().is_empty());
        std::fs::write(&archive, &original).unwrap();
        assert!(
            target
                .restore_vault_backup(&archive, credential(), false, "stale", true)
                .is_err()
        );
        assert!(
            target
                .restore_vault_backup(&archive, credential(), false, &view.digest, false)
                .is_err()
        );
        target.lock_vault().unwrap();
        assert!(
            target
                .preview_vault_backup(&archive, credential(), false)
                .is_err()
        );
        assert!(
            target
                .restore_vault_backup(&archive, credential(), false, &view.digest, true)
                .is_err()
        );
        let blocked = d.path().join("blocked.json");
        assert!(
            target
                .export_vault_backup(&blocked, Format::Json, credential(), true)
                .is_err()
        );
        assert!(!blocked.exists());
        target
            .security()
            .unlock(b"Public D7 fixture password")
            .unwrap();
        target
            .restore_vault_backup(&archive, credential(), false, &view.digest, true)
            .unwrap();
        assert_eq!(target.vault().hosts()[0].1.label, "backup TEST");
        assert!(
            !target
                .preview_vault_backup(&archive, credential(), false)
                .unwrap()
                .destination_empty
        );
    }
    /// SG-106: a copy that says nothing about the password.
    #[test]
    fn a_kit_only_copy_restores_with_the_kit_and_never_with_the_password() {
        let (d, source) = fixture();
        source
            .vault()
            .create(Data::Host(Host {
                label: "kit only".into(),
                address: "kit.invalid".into(),
                ..Default::default()
            }))
            .unwrap();
        let none = || Zeroizing::new(String::new());
        let kit = || {
            RecoveryKit::from_secret(Zeroizing::new([42; 32]))
                .text()
                .to_string()
        };
        let path = |name: &str| d.path().join(name);
        for (name, format) in [
            ("both.vaelik", Format::Encrypted),
            ("kit.vaelik", Format::KitOnly),
        ] {
            source
                .export_vault_backup(&path(name), format, none(), false)
                .unwrap();
            assert_eq!(format_of(&path(name)).unwrap(), format);
        }
        source
            .export_vault_backup(&path("clear.json"), Format::Json, credential(), true)
            .unwrap();
        assert_eq!(format_of(&path("clear.json")).unwrap(), Format::Json);
        std::fs::write(path("newer.vaelik"), b"VKVA\x09").unwrap();
        assert!(matches!(
            format_of(&path("newer.vaelik")),
            Err(vault::Error::Crypto(vaelik_crypto::Error::Version(9)))
        ));
        // One that 0.4 encrypted is not taken for a damaged one.
        std::fs::write(path("old.owvault"), b"OWVA\x02 and the rest").unwrap();
        assert!(matches!(
            format_of(&path("old.owvault")),
            Err(vault::Error::BeforeRename)
        ));
        assert!(matches!(
            source.preview_vault_backup(&path("old.owvault"), credential(), false),
            Err(vault::Error::BeforeRename)
        ));

        let (_other, target) = fixture();
        let copy = path("kit.vaelik");
        assert!(matches!(
            target.preview_vault_backup(&copy, credential(), false),
            Err(vault::Error::Crypto(vaelik_crypto::Error::Credential))
        ));
        let view = target
            .preview_vault_backup(&copy, Zeroizing::new(kit()), true)
            .unwrap();
        assert_eq!((view.format, view.items), (Format::KitOnly, 1));
        target
            .restore_vault_backup(&copy, Zeroizing::new(kit()), true, &view.digest, true)
            .unwrap();
        assert_eq!(target.vault().hosts()[0].1.label, "kit only");
    }
    #[test]
    fn json_requires_current_password_and_acknowledgement_before_any_file_exists() {
        let (d, app) = fixture();
        let path = d.path().join("clear.json");
        assert!(
            app.export_vault_backup(&path, Format::Json, credential(), false)
                .is_err()
        );
        assert!(!path.exists());
        assert!(
            app.export_vault_backup(&path, Format::Json, Zeroizing::new("wrong".into()), true)
                .is_err()
        );
        assert!(!path.exists());
        app.export_vault_backup(&path, Format::Json, credential(), true)
            .unwrap();
        assert!(
            std::fs::read_to_string(path)
                .unwrap()
                .contains("vaelik-vault")
        );
    }
}
