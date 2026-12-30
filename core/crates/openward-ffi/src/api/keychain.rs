//! The keychain as Dart sees it: the keys in `~/.ssh`, making and bringing
//! in keys, and a key's public half (to copy, or to put on a server with
//! [`super::sftp::SftpBrowser::install_public_key`]).

use flutter_rust_bridge::frb;
use openward_app::keychain::{self, KeyFile, NewKey};
use zeroize::Zeroizing;

use super::app::OpenWard;
use super::vault::VaultError;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SshKey {
    /// As settings write it: `~/.ssh/…`.
    pub path: String,
    pub name: String,
    pub algorithm: Option<String>,
    pub fingerprint: Option<String>,
    pub comment: Option<String>,
    pub encrypted: bool,
    /// A security key's (FIDO2): no passphrase needed, it asks for a touch.
    pub security_key: bool,
    pub has_public: bool,
    pub certificate: bool,
    /// When the certificate runs out, in milliseconds since the epoch;
    /// `None` if it never does (or there is none).
    pub certificate_until_ms: Option<i64>,
    /// Hosts, groups and identities that use it.
    pub used_by: Vec<String>,
    /// Kept in the vault, and cannot be read: only good to be deleted.
    pub damaged: bool,
}

impl From<KeyFile> for SshKey {
    fn from(k: KeyFile) -> Self {
        Self {
            path: k.path,
            name: k.name,
            algorithm: k.algorithm,
            fingerprint: k.fingerprint,
            comment: k.comment,
            encrypted: k.encrypted,
            security_key: k.security_key,
            has_public: k.has_public,
            certificate: k.certificate,
            certificate_until_ms: k.certificate_until.map(|t| {
                t.duration_since(std::time::UNIX_EPOCH)
                    .map_or(0, |d| d.as_millis() as i64)
            }),
            used_by: k.used_by,
            damaged: k.damaged,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SshKeyType {
    Ed25519,
    Ecdsa,
    Rsa,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SshKeyFailureKind {
    Exists,
    BadName,
    NotAKey,
    /// It is one, protected or made with what `unsupported` says.
    Unsupported,
    Io,
    Make,
    WrongPassphrase,
    /// PEM and PuTTY keys change their passphrase with their program.
    NotOpenSsh,
    /// The security key did not make it (`security_key` says why).
    SecurityKey,
}

/// Which kind of key to make on a security key.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SecurityKeyType {
    Ed25519,
    /// ECDSA on P-256: every FIDO2 key has it.
    Ecdsa,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SshKeyFailure {
    pub kind: SshKeyFailureKind,
    pub message: String,
    pub security_key: Option<super::session::SecurityKeyKind>,
    /// With [`SshKeyFailureKind::Unsupported`]: the cipher or kind of key.
    pub unsupported: Option<String>,
}

/// A key made or brought in, or why not.
pub struct SshKeyResult {
    pub key: Option<SshKey>,
    pub failure: Option<SshKeyFailure>,
}

fn failure(e: keychain::KeyError) -> SshKeyFailure {
    SshKeyFailure {
        message: e.to_string(),
        security_key: match &e {
            keychain::KeyError::SecurityKey(f) => Some(super::session::SecurityKeyKind::of(
                openward_app::events::SecurityKeyProblem::of(f),
            )),
            _ => None,
        },
        unsupported: match &e {
            keychain::KeyError::Unsupported(what) => Some(what.clone()),
            _ => None,
        },
        kind: match e {
            keychain::KeyError::Exists(_) => SshKeyFailureKind::Exists,
            keychain::KeyError::BadName(_) => SshKeyFailureKind::BadName,
            keychain::KeyError::NotAKey => SshKeyFailureKind::NotAKey,
            keychain::KeyError::Unsupported(_) => SshKeyFailureKind::Unsupported,
            keychain::KeyError::Io(_) => SshKeyFailureKind::Io,
            keychain::KeyError::Make(_) => SshKeyFailureKind::Make,
            keychain::KeyError::WrongPassphrase => SshKeyFailureKind::WrongPassphrase,
            keychain::KeyError::NotOpenSsh => SshKeyFailureKind::NotOpenSsh,
            keychain::KeyError::SecurityKey(_) => SshKeyFailureKind::SecurityKey,
        },
    }
}

fn result(r: Result<KeyFile, keychain::KeyError>) -> SshKeyResult {
    match r {
        Ok(k) => SshKeyResult {
            key: Some(k.into()),
            failure: None,
        },
        Err(e) => SshKeyResult {
            key: None,
            failure: Some(failure(e)),
        },
    }
}

impl OpenWard {
    /// The private keys in `~/.ssh`, by name.
    pub fn keys(&self) -> Vec<SshKey> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let users = keychain::users(self.app.local(), &self.app.vault());
            let mut keys = keychain::list(self.app.local(), &users);
            let mut stored = openward_app::vault_keys::list(&self.app.vault());
            stored.extend(openward_app::enclave::list(&self.app.vault()));
            for key in &mut stored {
                let path = keychain::absolute(self.app.local(), &key.path);
                key.used_by = users
                    .iter()
                    .filter(|(p, _)| p == &path)
                    .map(|(_, name)| name.clone())
                    .collect();
            }
            keys.extend(stored);
            keys.into_iter().map(SshKey::from).collect()
        })
        .unwrap_or_default()
    }

    /// A device-bound P-256 key. Generation proves an authenticated signature
    /// before saving public metadata; no vault lease is held over Touch ID.
    pub fn generate_enclave_key(&self, name: String, comment: String) -> SshKeyResult {
        result(openward_app::enclave::generate(
            self.app.security(),
            &*self.app.enclave(),
            &name,
            &comment,
        ))
    }

    /// Makes `~/.ssh/<name>` and its `.pub`. RSA takes a few seconds.
    pub fn generate_key(
        &self,
        name: String,
        kind: SshKeyType,
        comment: String,
        passphrase: Option<String>,
    ) -> Result<SshKeyResult, VaultError> {
        let passphrase = passphrase.map(Zeroizing::new);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let kind = match kind {
                SshKeyType::Ed25519 => NewKey::Ed25519,
                SshKeyType::Ecdsa => NewKey::Ecdsa,
                SshKeyType::Rsa => NewKey::Rsa,
            };
            // The vault only after the key is made: an RSA key takes seconds.
            result(keychain::generate(
                self.app.local(),
                &name,
                kind,
                &comment,
                passphrase.as_deref().map(String::as_str),
                || keychain::users(self.app.local(), &self.app.vault()),
            ))
        })
        .map_err(Into::into)
    }

    /// Makes `~/.ssh/<name>` on the security key plugged in: it waits
    /// for the touch. `verify`: its PIN at every use (`verify-required`).
    pub fn generate_security_key(
        &self,
        name: String,
        kind: SecurityKeyType,
        comment: String,
        pin: Option<String>,
        verify: bool,
    ) -> Result<SshKeyResult, VaultError> {
        let pin = pin.map(Zeroizing::new);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let keys = self.app.security_keys();
            result(keychain::generate_security_key(
                self.app.local(),
                &name,
                &*keys,
                keychain::NewSecurityKey {
                    kind: match kind {
                        SecurityKeyType::Ed25519 => openward_fido::Kind::Ed25519,
                        SecurityKeyType::Ecdsa => openward_fido::Kind::Ecdsa,
                    },
                    comment: &comment,
                    pin: pin.as_deref().map(String::as_str),
                    verify,
                },
                || keychain::users(self.app.local(), &self.app.vault()),
            ))
        })
        .map_err(Into::into)
    }

    /// Saves a private key given as text as `~/.ssh/<name>`.
    pub fn import_key(&self, name: String, text: String) -> Result<SshKeyResult, VaultError> {
        let text = Zeroizing::new(text);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            result(keychain::import(self.app.local(), &name, &text, || {
                keychain::users(self.app.local(), &self.app.vault())
            }))
        })
        .map_err(Into::into)
    }

    pub fn generate_vault_key(
        &self,
        name: String,
        kind: SshKeyType,
        comment: String,
        passphrase: Option<String>,
    ) -> Result<SshKeyResult, VaultError> {
        let phrase = passphrase.map(Zeroizing::new);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            result(openward_app::vault_keys::generate(
                &mut self.app.vault(),
                &name,
                match kind {
                    SshKeyType::Ed25519 => NewKey::Ed25519,
                    SshKeyType::Ecdsa => NewKey::Ecdsa,
                    SshKeyType::Rsa => NewKey::Rsa,
                },
                &comment,
                phrase.as_deref().map(String::as_str),
            ))
        })
        .map_err(Into::into)
    }
    pub fn import_vault_key(
        &self,
        name: String,
        text: String,
        passphrase: Option<String>,
    ) -> Result<SshKeyResult, VaultError> {
        let phrase = passphrase.map(Zeroizing::new);
        let text = Zeroizing::new(text);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            result(openward_app::vault_keys::import(
                &mut self.app.vault(),
                &name,
                &text,
                phrase.as_deref().map(String::as_str),
            ))
        })
        .map_err(Into::into)
    }
    pub fn import_vault_key_file(
        &self,
        name: String,
        path: String,
        passphrase: Option<String>,
    ) -> Result<SshKeyResult, VaultError> {
        let phrase = passphrase.map(Zeroizing::new);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let text = match openward_app::vault_keys::read_import_file(std::path::Path::new(&path))
            {
                Ok(t) => t,
                Err(e) => return result(Err(e)),
            };
            result(openward_app::vault_keys::import(
                &mut self.app.vault(),
                &name,
                &text,
                phrase.as_deref().map(String::as_str),
            ))
        })
        .map_err(Into::into)
    }
    pub fn store_key_file(
        &self,
        path: String,
        remove_source: bool,
        passphrase: Option<String>,
    ) -> Result<SshKeyResult, VaultError> {
        let phrase = passphrase.map(Zeroizing::new);
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            result(openward_app::vault_keys::store_file(
                &mut self.app.vault(),
                self.app.local(),
                &path,
                remove_source,
                phrase.as_deref().map(String::as_str),
            ))
        })
        .map_err(Into::into)
    }
    /// Writes a copy of a private key in `to`, over what is there only if
    /// `replace`. False if others can read it: the volume keeps no
    /// permissions.
    pub fn export_key(&self, path: String, to: String, replace: bool) -> Result<bool, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let (from, to) = (std::path::Path::new(&path), std::path::Path::new(&to));
            if openward_app::vault_keys::reference(from).is_some() {
                openward_app::vault_keys::export(&self.app.vault(), from, to, replace)
            } else {
                keychain::export(self.app.local(), &path, to, replace)
            }
            .map_err(|e| VaultError::from(anyhow::Error::new(e)))
        })?
    }
    /// Deletes a key of `~/.ssh` with its `.pub` and certificate, or one
    /// of the vault with what named it; None if it went.
    pub fn delete_key(&self, path: String) -> Result<Option<SshKeyFailure>, VaultError> {
        if openward_app::enclave::reference(std::path::Path::new(&path)).is_some() {
            return Ok(openward_app::enclave::delete(
                self.app.security(),
                &*self.app.enclave(),
                std::path::Path::new(&path),
            )
            .err()
            .map(failure));
        }
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let stored = std::path::Path::new(&path);
            if openward_app::vault_keys::reference(stored).is_some() {
                openward_app::vault_keys::delete(&mut self.app.vault(), stored)
            } else {
                keychain::delete(self.app.local(), &path)
            }
            .err()
            .map(failure)
        })
        .map_err(Into::into)
    }

    /// Renames a key and its companions, and the settings that name it.
    pub fn rename_key(&self, path: String, name: String) -> Result<SshKeyResult, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let stored = std::path::Path::new(&path);
            if openward_app::vault_keys::reference(stored).is_some()
                || openward_app::enclave::reference(stored).is_some()
            {
                let mut v = self.app.vault();
                return result(
                    openward_app::vault_keys::rename(&mut v, stored, &name).and_then(|()| {
                        openward_app::vault_keys::list(&v)
                            .into_iter()
                            .chain(openward_app::enclave::list(&v))
                            .find(|k| k.path == path)
                            .ok_or(keychain::KeyError::NotAKey)
                    }),
                );
            }
            result(keychain::rename(
                self.app.local(),
                &mut self.app.vault(),
                &path,
                &name,
            ))
        })
        .map_err(Into::into)
    }

    /// Puts a key behind `new` (none if empty), opened with `old`; None if
    /// it went.
    pub fn change_key_passphrase(
        &self,
        path: String,
        old: Option<String>,
        new: Option<String>,
    ) -> Result<Option<SshKeyFailure>, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            if openward_app::enclave::reference(std::path::Path::new(&path)).is_some() {
                return Some(failure(keychain::KeyError::NotOpenSsh));
            }
            let old = old.map(Zeroizing::new);
            let new = new.map(Zeroizing::new);
            if openward_app::vault_keys::reference(std::path::Path::new(&path)).is_some() {
                return openward_app::vault_keys::change_phrase(
                    &mut self.app.vault(),
                    std::path::Path::new(&path),
                    old.as_deref().map(String::as_str),
                    new.as_deref().map(String::as_str),
                )
                .err()
                .map(failure);
            }
            keychain::change_passphrase(
                self.app.local(),
                &path,
                old.as_deref().map(String::as_str),
                new.as_deref().map(String::as_str),
            )
            .err()
            .map(failure)
        })
        .map_err(Into::into)
    }

    /// Where a key's file is, `~` expanded: to export it or show it.
    #[frb(sync)]
    pub fn key_file_path(&self, path: String) -> String {
        if path.starts_with("enclave:") {
            return String::new();
        }
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            keychain::absolute(self.app.local(), &path)
                .to_string_lossy()
                .into_owned()
        })
        .unwrap_or_default()
    }

    /// A key's public half, as an `authorized_keys` line.
    pub fn public_key_line(&self, path: String) -> Option<String> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            if openward_app::enclave::reference(std::path::Path::new(&path)).is_some() {
                openward_app::enclave::public(&self.app.vault(), std::path::Path::new(&path)).ok()
            } else if openward_app::vault_keys::reference(std::path::Path::new(&path)).is_some() {
                openward_app::vault_keys::public(&self.app.vault(), std::path::Path::new(&path))
                    .ok()
            } else {
                keychain::public_line(self.app.local(), &path).ok()
            }
        })
        .unwrap_or_default()
    }

    /// The local user and computer, as a new key's comment usually says.
    #[frb(sync)]
    pub fn key_comment(&self) -> String {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            // Asked of `hostname` once: apps started from the Finder have no
            // HOSTNAME.
            static HOST: std::sync::OnceLock<String> = std::sync::OnceLock::new();
            let host = HOST.get_or_init(|| {
                std::env::var("HOSTNAME")
                    .ok()
                    .or_else(|| {
                        std::process::Command::new("hostname")
                            .output()
                            .ok()
                            .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned())
                    })
                    .filter(|h| !h.is_empty())
                    .unwrap_or_else(|| "openward".into())
            });
            format!(
                "{}@{}",
                self.app.local().user,
                host.trim_end_matches(".local")
            )
        })
        .unwrap_or_default()
    }
}

#[cfg(test)]
mod enclave_tests {
    use super::*;
    use std::{path::Path, sync::Arc};
    struct NoDevice;
    impl openward_app::enclave::Backend for NoDevice {
        fn create(
            &self,
            _: &str,
        ) -> Result<openward_ssh::russh::keys::PublicKey, openward_app::enclave::Error> {
            Err(openward_app::enclave::Error::Unavailable)
        }
        fn sign(
            &self,
            _: &str,
            _: &openward_ssh::russh::keys::PublicKey,
            _: &[u8],
        ) -> Result<Vec<u8>, openward_app::enclave::Error> {
            Err(openward_app::enclave::Error::Unavailable)
        }
        fn remove(
            &self,
            _: &str,
            _: &openward_ssh::russh::keys::PublicKey,
        ) -> Result<(), openward_app::enclave::Error> {
            Ok(())
        }
    }
    #[test]
    fn ffi_lists_renames_and_copies_public_metadata_but_never_exports_private_material() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let mut vault = openward_app::vault::Vault::create_encrypted(
            &path,
            b"public test password",
            openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
        )
        .unwrap();
        let public = std::fs::read_to_string(
            Path::new(env!("CARGO_MANIFEST_DIR"))
                .join("../openward-ssh/tests/fixtures/ecdsa-p256-short.pub"),
        )
        .unwrap();
        let native_id = openward_app::vault::proto::ItemId::new().to_string();
        let descriptor =
            serde_json::json!({"version": 1, "id": native_id, "public_key": public.trim()})
                .to_string();
        let id = vault
            .save_secret(
                openward_app::vault::SecretKind::SecureEnclaveKey,
                "device-bound",
                &native_id,
                &descriptor,
            )
            .unwrap();
        drop(vault);
        let local = openward_app::Local {
            home: dir.path().into(),
            user: "test".into(),
            ssh_dir: dir.path().join("ssh"),
            system_ssh_dir: dir.path().join("etc-ssh"),
            agent: None,
        };
        let app = Arc::new(openward_app::App::open_as(dir.path(), local).unwrap());
        app.set_enclave(Arc::new(NoDevice));
        app.security().unlock(b"public test password").unwrap();
        let ui = OpenWard { app };
        let reference = format!("enclave:{id}");
        assert_eq!(ui.keys().len(), 1);
        assert!(
            ui.public_key_line(reference.clone())
                .unwrap()
                .starts_with("ecdsa-sha2-nistp256 ")
        );
        assert!(ui.key_file_path(reference.clone()).is_empty());
        assert!(ui.saved_credentials().is_empty());
        assert!(ui.forget_credential(id).is_err());
        assert!(
            ui.export_key(
                reference.clone(),
                dir.path().join("private-export").display().to_string(),
                false
            )
            .is_err()
        );
        assert!(!dir.path().join("private-export").exists());
        assert_eq!(
            ui.change_key_passphrase(reference.clone(), None, Some("x".into()))
                .unwrap()
                .unwrap()
                .kind,
            SshKeyFailureKind::NotOpenSsh
        );
        let renamed = ui
            .rename_key(reference.clone(), "renamed".into())
            .unwrap()
            .key
            .unwrap();
        assert_eq!(renamed.path, reference);
        assert_eq!(renamed.name, "renamed");
        assert_eq!(
            ui.key_info(reference.clone(), vec![]).unwrap().state,
            super::super::identities::KeyStateKind::Found
        );
        assert!(ui.delete_key(reference).unwrap().is_none());
        assert!(ui.keys().is_empty());
    }
}

/// Keys kept in the vault, as the UI reaches them.
#[cfg(test)]
mod vault_key_tests {
    use super::super::identities::KeyStateKind;
    use super::*;
    use openward_app::vault::SecretKind;
    use openward_app::vault::proto::{Data, Group, Host, Identity, ItemId, Settings};
    use std::sync::Arc;

    fn ui(dir: &std::path::Path) -> OpenWard {
        drop(
            openward_app::vault::Vault::create_encrypted(
                &dir.join("vault.db"),
                b"public test password",
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
            )
            .unwrap(),
        );
        let local = openward_app::Local {
            home: dir.into(),
            user: "test".into(),
            ssh_dir: dir.join("ssh"),
            system_ssh_dir: dir.join("etc-ssh"),
            agent: None,
        };
        let app = Arc::new(openward_app::App::open_as(dir, local).unwrap());
        app.security().unlock(b"public test password").unwrap();
        OpenWard { app }
    }

    fn made(ui: &OpenWard, name: &str) -> SshKey {
        ui.generate_vault_key(name.into(), SshKeyType::Ed25519, String::new(), None)
            .unwrap()
            .key
            .unwrap()
    }

    fn using(files: &[&str]) -> Settings {
        Settings {
            identity_files: Some(files.iter().map(|f| (*f).to_owned()).collect()),
            ..Settings::default()
        }
    }

    fn identity(ui: &OpenWard, files: &[&str]) -> ItemId {
        ui.app
            .vault()
            .create(Data::Identity(Identity {
                label: "deploy".into(),
                settings: using(files),
                ..Identity::default()
            }))
            .unwrap()
    }

    /// DT-106: the list and the editor say the same of a key in the vault.
    #[test]
    fn an_identity_finds_its_keys_in_the_vault() {
        let dir = tempfile::tempdir().unwrap();
        let ui = ui(dir.path());
        let key = made(&ui, "in the vault");
        let gone = format!("vault:{}", ItemId::new());
        identity(&ui, &[&key.path, &gone, "~/ssh/none"]);
        let view = ui.identities().remove(0);
        let states: Vec<_> = view.keys.iter().map(|k| k.state).collect();
        assert_eq!(
            states,
            [
                KeyStateKind::Found,
                KeyStateKind::Missing,
                KeyStateKind::Missing
            ]
        );
        assert_eq!(view.keys[0].fingerprint, key.fingerprint);
        for k in view.keys {
            assert_eq!(ui.key_info(k.path.clone(), vec![]).unwrap(), k);
        }
    }

    /// DT-147: the dialog of a new key asks for its comment with the UI
    /// waiting. Asked in a process of its own, which finds a `hostname`
    /// that says each time it runs.
    #[cfg(unix)]
    #[test]
    fn the_programs_that_a_keys_comment_runs() {
        use std::os::unix::fs::PermissionsExt;
        const SAY_IN: &str = "OPENWARD_TEST_KEY_COMMENT";
        let dir = tempfile::tempdir().unwrap();
        if let Some(file) = std::env::var_os(SAY_IN) {
            std::fs::write(file, ui(dir.path()).key_comment()).unwrap();
            return;
        }
        let (runs, said) = (dir.path().join("runs"), dir.path().join("said"));
        let program = dir.path().join("hostname");
        let script = format!(
            "#!/bin/sh\necho run >> '{}'\necho elsewhere.local\n",
            runs.display()
        );
        std::fs::write(&program, script).unwrap();
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).unwrap();
        let this = "api::keychain::vault_key_tests::the_programs_that_a_keys_comment_runs";
        let child = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", this])
            .env("PATH", dir.path())
            .env_remove("HOSTNAME")
            .env(SAY_IN, &said)
            .output()
            .unwrap();
        assert!(child.status.success(), "{child:?}");
        let said = std::fs::read_to_string(&said).unwrap();
        assert!(said.starts_with("test@"), "{said}");
        let runs = std::fs::read_to_string(&runs).map_or(0, |r| r.lines().count());
        openward_measure::measured(
            "DT-147",
            "programs run with the UI waiting, for a new key's comment",
            runs,
        );
        assert!(runs <= 1, "{runs}");
    }

    /// DT-141: a stored key has a name, and one of its own.
    #[test]
    fn a_stored_key_is_not_left_without_a_name_of_its_own() {
        let dir = tempfile::tempdir().unwrap();
        let ui = ui(dir.path());
        let (one, two) = (made(&ui, "one"), made(&ui, "two"));
        let kind = |name: &str| {
            ui.rename_key(two.path.clone(), name.into())
                .unwrap()
                .failure
                .map(|f| f.kind)
        };
        assert_eq!(kind(""), Some(SshKeyFailureKind::BadName));
        assert_eq!(kind("  "), Some(SshKeyFailureKind::BadName));
        assert_eq!(kind("one"), Some(SshKeyFailureKind::Exists));
        assert_eq!(kind("two"), None, "its own name is not taken");
        assert_eq!(kind("three"), None);
        let mut names: Vec<_> = ui.keys().into_iter().map(|k| k.name).collect();
        names.sort();
        assert_eq!(names, ["one", "three"]);
        assert_eq!(ui.keys().iter().filter(|k| k.path == one.path).count(), 1);
    }

    /// DT-141: `vault:<id>` reaches keys, not whatever else is saved there.
    #[test]
    fn a_key_reference_does_not_reach_a_password() {
        let dir = tempfile::tempdir().unwrap();
        let ui = ui(dir.path());
        let password = ui
            .app
            .vault()
            .create_secret(SecretKind::Password, "web", "server", "public-TEST")
            .unwrap();
        for scheme in ["vault", "enclave"] {
            let path = format!("{scheme}:{password}");
            assert!(ui.delete_key(path.clone()).unwrap().is_some());
            assert!(ui.rename_key(path, "x".into()).unwrap().failure.is_some());
        }
        let saved = ui.app.vault().secret(&password).unwrap();
        assert_eq!(saved.info.label, "web");
    }

    /// DT-148: a key deleted from the vault is not named any more. Whoever
    /// had no other goes back to inheriting them.
    #[test]
    fn deleting_a_stored_key_takes_its_references_with_it() {
        let dir = tempfile::tempdir().unwrap();
        let ui = ui(dir.path());
        let (key, other) = (made(&ui, "gone"), made(&ui, "kept"));
        let host = ui
            .app
            .vault()
            .create(Data::Host(Host {
                label: "web".into(),
                address: "web.example".into(),
                settings: using(&["~/.ssh/a", &key.path, &other.path]),
                ..Host::default()
            }))
            .unwrap();
        let group = ui
            .app
            .vault()
            .create(Data::Group(Group {
                name: "Servers".into(),
                settings: using(&[&key.path]),
                ..Group::default()
            }))
            .unwrap();
        let identity = identity(&ui, &[&key.path]);
        assert!(ui.delete_key(key.path.clone()).unwrap().is_none());
        let vault = ui.app.vault();
        assert_eq!(
            vault.host(host).unwrap().settings.identity_files,
            using(&["~/.ssh/a", &other.path]).identity_files
        );
        assert_eq!(vault.group(group).unwrap().settings.identity_files, None);
        assert_eq!(
            vault.identity(identity).unwrap().settings.identity_files,
            None
        );
    }

    /// DT-146: the same key reads the same, in a file or in the vault.
    #[test]
    fn a_key_reads_the_same_in_a_file_and_in_the_vault() {
        let dir = tempfile::tempdir().unwrap();
        let ui = ui(dir.path());
        for (name, comment) in [("quiet", ""), ("said", "ana@mac")] {
            let file = ui
                .generate_key(name.into(), SshKeyType::Ed25519, comment.into(), None)
                .unwrap()
                .key
                .unwrap();
            let stored = ui
                .store_key_file(file.path.clone(), false, None)
                .unwrap()
                .key
                .unwrap();
            assert_eq!(stored.algorithm.as_deref(), Some("Ed25519"));
            assert_eq!(stored.algorithm, file.algorithm);
            assert_eq!(stored.comment, file.comment);
            assert_eq!(stored.fingerprint, file.fingerprint);
        }
    }
}
