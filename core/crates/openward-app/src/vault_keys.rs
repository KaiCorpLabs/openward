//! SSH private keys stored as encrypted vault items; references stay opaque.
use crate::{
    keychain::{KeyError, KeyFile, NewKey},
    local::Local,
};
use openward_ssh::{
    keyfile,
    russh::keys::{HashAlg, PrivateKey},
};
use openward_vault::{Error, Secret, SecretKind, Vault};
use ssh_key::{Algorithm, EcdsaCurve, LineEnding};
use std::{
    fs,
    path::{Path, PathBuf},
};
use zeroize::Zeroizing;

pub fn reference(path: &Path) -> Option<String> {
    let text = path.to_str()?.strip_prefix("vault:")?;
    let id = text.parse::<crate::vault::proto::ItemId>().ok()?;
    (id.to_string() == text).then(|| text.into())
}

/// Why a key that settings name cannot be had from the vault.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum Unavailable {
    #[error("the vault is locked")]
    Locked,
    #[error("the key is no longer in the vault")]
    Missing,
    /// Its row does not open, or holds no key: it is there, and lost.
    #[error("the key in the vault is damaged")]
    Damaged,
}
impl From<Unavailable> for KeyError {
    fn from(e: Unavailable) -> Self {
        Self::Io(e.to_string())
    }
}

/// The key kept as `id`, if that is what `id` is: a password has one too.
pub(crate) fn stored(vault: &Vault, kind: SecretKind, id: &str) -> Result<Secret, Unavailable> {
    match vault.secret(id) {
        Ok(s) if s.info.kind == kind => Ok(s),
        Ok(_) | Err(Error::NotFound(_) | Error::Invalid(_)) => Err(Unavailable::Missing),
        Err(Error::Locked) => Err(Unavailable::Locked),
        Err(_) => Err(Unavailable::Damaged),
    }
}

pub fn text(vault: &Vault, path: &Path) -> Result<Zeroizing<String>, Unavailable> {
    let id = reference(path).ok_or(Unavailable::Missing)?;
    Ok(stored(vault, SecretKind::PrivateKey, &id)?.value)
}

/// Why a stored key was not read.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DecodeError {
    Encrypted,
    WrongPassphrase,
    Unavailable(Unavailable),
}

/// The key at `path`, opened with `phrase` if it has one. What does not
/// even say whether it is encrypted is damaged: no passphrase opens it.
pub fn decode(vault: &Vault, path: &Path, phrase: Option<&str>) -> Result<PrivateKey, DecodeError> {
    let text = text(vault, path).map_err(DecodeError::Unavailable)?;
    #[cfg(test)]
    slow::step(&path.to_string_lossy());
    let key =
        keyfile::from_openssh(&text).map_err(|_| DecodeError::Unavailable(Unavailable::Damaged))?;
    if !key.is_encrypted() {
        return Ok(key);
    }
    let phrase = phrase.ok_or(DecodeError::Encrypted)?;
    keyfile::decrypt(&key, phrase).map_err(|_| DecodeError::WrongPassphrase)
}
fn info(id: &str, label: &str, text: &str) -> Result<KeyFile, KeyError> {
    let key = keyfile::from_openssh(text).map_err(|_| KeyError::NotAKey)?;
    let public = key.public_key();
    Ok(KeyFile {
        path: format!("vault:{id}"),
        name: label.into(),
        algorithm: Some(crate::keys::algorithm(public.key_data())),
        fingerprint: Some(public.fingerprint(HashAlg::Sha256).to_string()),
        comment: Some(public.comment().as_str_lossy().to_owned()).filter(|c| !c.is_empty()),
        encrypted: key.is_encrypted(),
        security_key: openward_fido::is_security_key(&key),
        has_public: true,
        certificate: false,
        certificate_until: None,
        used_by: Vec::new(),
        damaged: false,
    })
}
/// A key that is in the vault and cannot be read: listed, so that it can be
/// deleted.
fn unreadable(id: &str, label: &str) -> KeyFile {
    KeyFile {
        path: format!("vault:{id}"),
        name: label.into(),
        algorithm: None,
        fingerprint: None,
        comment: None,
        encrypted: false,
        security_key: false,
        has_public: false,
        certificate: false,
        certificate_until: None,
        used_by: Vec::new(),
        damaged: true,
    }
}
pub fn list(vault: &Vault) -> Vec<KeyFile> {
    vault
        .secret_infos()
        .unwrap_or_default()
        .into_iter()
        .filter(|s| s.kind == SecretKind::PrivateKey)
        .filter_map(|s| {
            let value = vault.secret(&s.id).ok()?;
            Some(
                info(&s.id, &s.label, &value.value).unwrap_or_else(|_| unreadable(&s.id, &s.label)),
            )
        })
        .collect()
}
/// Why `keyfile` did not read a key, for who gave it with or without a
/// passphrase.
fn unread(e: keyfile::KeyError) -> KeyError {
    match e {
        keyfile::KeyError::Encrypted | keyfile::KeyError::WrongPassphrase => {
            KeyError::WrongPassphrase
        }
        keyfile::KeyError::Unsupported(what) => KeyError::Unsupported(what),
        keyfile::KeyError::Unreadable(_) => KeyError::NotAKey,
    }
}
fn canonical(text: &str, phrase: Option<&str>) -> Result<Zeroizing<String>, KeyError> {
    let text = crate::keychain::whole_key(text).ok_or(KeyError::NotAKey)?;
    if keyfile::from_openssh(&text).is_ok() {
        return Ok(text);
    }
    let key = keyfile::decode_secret_key(&text, phrase).map_err(unread)?;
    let key = if let Some(p) = phrase.filter(|s| !s.is_empty()) {
        key.encrypt(&mut rand::rng(), p)
            .map_err(|_| KeyError::WrongPassphrase)?
    } else {
        key
    };
    key.to_openssh(LineEnding::LF)
        .map_err(|_| KeyError::NotAKey)
}
/// `name` can be a key's: it says something, and no other has it. `own` is
/// the one being renamed.
fn new_label(vault: &Vault, name: &str, own: Option<&str>) -> Result<(), KeyError> {
    if name.trim().is_empty() || name.len() > 1024 {
        return Err(KeyError::BadName(name.into()));
    }
    if vault
        .secret_infos()
        .map_err(|_| KeyError::Io("unlock the encrypted vault first".into()))?
        .iter()
        .any(|s| {
            matches!(
                s.kind,
                SecretKind::PrivateKey | SecretKind::SecureEnclaveKey
            ) && s.label == name
                && own != Some(s.id.as_str())
        })
    {
        return Err(KeyError::Exists(name.into()));
    }
    Ok(())
}
pub fn import(
    vault: &mut Vault,
    name: &str,
    text: &str,
    phrase: Option<&str>,
) -> Result<KeyFile, KeyError> {
    new_label(vault, name, None)?;
    #[cfg(test)]
    slow::step(name);
    let text = canonical(text, phrase)?;
    info("", name, &text)?;
    let binding = crate::vault::proto::ItemId::new().to_string();
    let id = vault
        .create_secret(SecretKind::PrivateKey, name, &binding, &text)
        .map_err(|_| KeyError::Io("could not store encrypted key".into()))?;
    let saved = vault
        .secret(&id)
        .map_err(|_| KeyError::Io("could not verify encrypted key".into()))?;
    if *saved.value != *text {
        return Err(KeyError::Io("encrypted key verification failed".into()));
    }
    info(&id, name, &text)
}

pub fn generate(
    vault: &mut Vault,
    name: &str,
    kind: NewKey,
    comment: &str,
    phrase: Option<&str>,
) -> Result<KeyFile, KeyError> {
    let mut rng = rand::rng();
    let alg = match kind {
        NewKey::Ed25519 => Algorithm::Ed25519,
        NewKey::Ecdsa => Algorithm::Ecdsa {
            curve: EcdsaCurve::NistP256,
        },
        NewKey::Rsa => Algorithm::Rsa { hash: None },
    };
    #[cfg(test)]
    slow::step(name);
    let mut key = ssh_key::PrivateKey::random(&mut rng, alg)
        .map_err(|_| KeyError::Make("key generation failed".into()))?;
    key.set_comment(comment);
    let key = if let Some(phrase) = phrase.filter(|s| !s.is_empty()) {
        key.encrypt(&mut rng, phrase)
            .map_err(|_| KeyError::Make("key encryption failed".into()))?
    } else {
        key
    };
    let text = key
        .to_openssh(LineEnding::LF)
        .map_err(|_| KeyError::NotAKey)?;
    import(vault, name, &text, None)
}
/// The id and kind of the stored key `path` names, of either sort.
fn any_reference(path: &Path) -> Result<(String, SecretKind), KeyError> {
    reference(path)
        .map(|id| (id, SecretKind::PrivateKey))
        .or_else(|| crate::enclave::reference(path).map(|id| (id, SecretKind::SecureEnclaveKey)))
        .ok_or(KeyError::NotAKey)
}
/// Gives another name to a stored key, in the vault or in the Secure
/// Enclave: hosts name it by its id, and do not notice.
pub fn rename(vault: &mut Vault, path: &Path, name: &str) -> Result<(), KeyError> {
    let (id, kind) = any_reference(path)?;
    stored(vault, kind, &id)?;
    new_label(vault, name, Some(&id))?;
    vault
        .rename_secret(&id, name)
        .map_err(|_| KeyError::Io("could not rename the key".into()))
}
/// Deletes a key from the vault, and its name from the hosts, groups and
/// identities that had it.
pub fn delete(vault: &mut Vault, path: &Path) -> Result<(), KeyError> {
    let id = reference(path).ok_or(KeyError::NotAKey)?;
    stored(vault, SecretKind::PrivateKey, &id)?;
    vault
        .delete_secret(&id)
        .map_err(|_| KeyError::Io("could not delete the key".into()))
}
/// Writes a copy of it in `to`; see [`crate::keychain::export_text`].
pub fn export(vault: &Vault, path: &Path, to: &Path, replace: bool) -> Result<bool, KeyError> {
    crate::keychain::export_text(&text(vault, path)?, to, replace)
}
pub fn public(vault: &Vault, path: &Path) -> Result<String, KeyError> {
    let text = text(vault, path)?;
    let key = keyfile::from_openssh(&text).map_err(|_| KeyError::NotAKey)?;
    crate::keychain::public_key_line(key.public_key())
}
pub fn store_file(
    vault: &mut Vault,
    local: &Local,
    path: &str,
    remove: bool,
    phrase: Option<&str>,
) -> Result<KeyFile, KeyError> {
    let from = crate::keychain::absolute(local, path);
    let md = fs::symlink_metadata(&from).map_err(|_| KeyError::NotAKey)?;
    if !md.is_file() {
        return Err(KeyError::NotAKey);
    }
    let original = read_import_file(&from)?;
    #[cfg(test)]
    slow::step(path);
    let text = canonical(&original, phrase)?;
    let name = from
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or(KeyError::NotAKey)?;
    new_label(vault, name, None)?;
    info("", name, &text)?;
    let id = crate::vault::proto::ItemId::new();
    let reference = format!("vault:{id}");
    let mut cert = from.as_os_str().to_owned();
    cert.push("-cert.pub");
    let cert = PathBuf::from(cert);
    let rewrite =
        |settings: &crate::vault::proto::Settings| -> Option<crate::vault::proto::Settings> {
            let files = settings.identity_files.as_ref()?;
            if !files
                .iter()
                .any(|p| crate::keychain::absolute(local, p) == from)
            {
                return None;
            }
            let mut next = settings.clone();
            next.identity_files = Some(
                files
                    .iter()
                    .map(|p| {
                        if crate::keychain::absolute(local, p) == from {
                            reference.clone()
                        } else {
                            p.clone()
                        }
                    })
                    .collect(),
            );
            if cert.is_file() {
                let list = next.certificate_files.get_or_insert_with(Vec::new);
                let path = cert.to_string_lossy().into_owned();
                if !list.contains(&path) {
                    list.push(path)
                }
            }
            Some(next)
        };
    use crate::vault::proto::Data;
    let changes = vault
        .items()
        .filter_map(|item| {
            let data = match &item.body.data {
                Data::Host(h) => Data::Host(crate::vault::proto::Host {
                    settings: rewrite(&h.settings)?,
                    ..h.clone()
                }),
                Data::Group(g) => Data::Group(crate::vault::proto::Group {
                    settings: rewrite(&g.settings)?,
                    ..g.clone()
                }),
                Data::Identity(i) => Data::Identity(crate::vault::proto::Identity {
                    settings: rewrite(&i.settings)?,
                    ..i.clone()
                }),
                _ => return None,
            };
            Some((item.id, item.rev, data))
        })
        .collect();
    let data = Data::Secret(crate::vault::proto::StoredSecret {
        kind: SecretKind::PrivateKey,
        label: name.into(),
        binding: format!("file:{}", from.display()),
        value: text.clone(),
        extra: Default::default(),
    });
    vault
        .create_and_update(vec![(id, data)], changes)
        .map_err(|_| KeyError::Io("could not store key and update references".into()))?;
    let saved = vault
        .secret(&id.to_string())
        .map_err(|_| KeyError::Io("could not verify stored key".into()))?;
    if *saved.value != *text {
        return Err(KeyError::Io("stored key verification failed".into()));
    }
    if remove {
        let current = read_import_file(&from)
            .map_err(|_| KeyError::Io("key saved; source not removed".into()))?;
        if *current != *original {
            return Err(KeyError::Io(
                "key saved; source changed and was not removed".into(),
            ));
        }
        fs::remove_file(&from).map_err(|_| KeyError::Io("key saved; source not removed".into()))?;
    }
    info(&id.to_string(), name, &text)
}

pub fn source_path(vault: &Vault, path: &Path) -> Option<PathBuf> {
    let id = reference(path)?;
    let s = vault.secret(&id).ok()?;
    let file = s.info.binding.strip_prefix("file:")?;
    Some(PathBuf::from(file))
}
pub fn change_phrase(
    vault: &mut Vault,
    path: &Path,
    old: Option<&str>,
    new: Option<&str>,
) -> Result<(), KeyError> {
    let id = reference(path).ok_or(KeyError::NotAKey)?;
    let saved = stored(vault, SecretKind::PrivateKey, &id)?;
    #[cfg(test)]
    slow::step(&path.to_string_lossy());
    let key = keyfile::decode_secret_key(&saved.value, old).map_err(unread)?;
    let key = if let Some(phrase) = new.filter(|s| !s.is_empty()) {
        key.encrypt(&mut rand::rng(), phrase)
            .map_err(|_| KeyError::WrongPassphrase)?
    } else {
        key
    };
    let text = key
        .to_openssh(LineEnding::LF)
        .map_err(|_| KeyError::NotAKey)?;
    vault
        .update_secret(&id, &saved.info.label, &text)
        .map_err(|_| KeyError::Io("could not store encrypted key".into()))?;
    Ok(())
}

pub fn read_import_file(path: &Path) -> Result<Zeroizing<String>, KeyError> {
    crate::keys::read_text(path, crate::keys::MAX_PRIVATE)
        .map(Zeroizing::new)
        .map_err(|_| KeyError::NotAKey)
}

/// Tells the tests of a step that may take long (making a key, opening or
/// protecting one with its passphrase), right before it and from the thread
/// that takes it. By the key's name or path: tests run at the same time.
#[cfg(test)]
pub(crate) mod slow {
    use crate::connect::lock;
    use std::{
        collections::BTreeMap,
        sync::{Arc, Mutex},
    };

    type Hook = Arc<dyn Fn() + Send + Sync>;
    static HOOKS: Mutex<BTreeMap<String, Hook>> = Mutex::new(BTreeMap::new());

    pub(crate) fn watch(key: &str, hook: impl Fn() + Send + Sync + 'static) {
        lock(&HOOKS).insert(key.into(), Arc::new(hook));
    }
    pub(crate) fn step(key: &str) {
        let hook = lock(&HOOKS).get(key).cloned();
        if let Some(hook) = hook {
            hook();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vault::proto::{Data, Host, Settings};
    use openward_crypto::{password::KdfParams, unlock::RecoveryKit};

    fn encrypted(path: &Path) -> Vault {
        drop(Vault::open(path).unwrap());
        let locked = Vault::migrate_with_recovery(
            path,
            b"fixture password",
            KdfParams::new(65536, 1).unwrap(),
            &RecoveryKit::generate().unwrap(),
        )
        .unwrap();
        locked.unlock(b"fixture password").unwrap()
    }
    #[test]
    fn generated_keys_are_opaque_and_keep_their_public_identity_across_phrase_changes_and_lock() {
        let d = tempfile::tempdir().unwrap();
        let mut v = encrypted(&d.path().join("vault.db"));
        let k = generate(
            &mut v,
            "private fixture",
            NewKey::Ed25519,
            "fixture",
            Some("old phrase"),
        )
        .unwrap();
        let path = Path::new(&k.path);
        assert!(reference(path).is_some());
        assert!(k.encrypted);
        let public_before = public(&v, path).unwrap();
        assert!(decode(&v, path, Some("wrong")).is_err());
        assert!(decode(&v, path, Some("old phrase")).is_ok());
        change_phrase(&mut v, path, Some("old phrase"), Some("new phrase")).unwrap();
        assert_eq!(public_before, public(&v, path).unwrap());
        assert!(decode(&v, path, Some("old phrase")).is_err());
        assert!(decode(&v, path, Some("new phrase")).is_ok());
        assert!(generate(&mut v, "private fixture", NewKey::Ed25519, "", None).is_err());
        v.lock_in_place().unwrap();
        assert!(list(&v).is_empty());
        assert!(text(&v, path).is_err());
        v.unlock_in_place(b"fixture password").unwrap();
        assert_eq!(public(&v, path).unwrap(), public_before);
        v.delete_secret(&reference(path).unwrap()).unwrap();
        assert!(decode(&v, path, Some("new phrase")).is_err());
    }
    #[test]
    fn moving_a_file_commits_the_key_and_references_together_and_preserves_source_on_failure() {
        let d = tempfile::tempdir().unwrap();
        let mut v = encrypted(&d.path().join("vault.db"));
        let key = ssh_key::PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap();
        let original = key.to_openssh(LineEnding::LF).unwrap();
        let source = d.path().join("id_fixture");
        fs::write(&source, original.as_bytes()).unwrap();
        let local = Local {
            home: d.path().into(),
            user: "fixture".into(),
            ssh_dir: d.path().join("ssh"),
            system_ssh_dir: d.path().join("system"),
            agent: None,
        };
        let host = v
            .create(Data::Host(Host {
                label: "fixture".into(),
                address: "fixture.example".into(),
                settings: Settings {
                    identity_files: Some(vec![source.display().to_string()]),
                    ..Default::default()
                },
                ..Default::default()
            }))
            .unwrap();
        let db = rusqlite::Connection::open(d.path().join("vault.db")).unwrap();
        db.execute_batch("CREATE TRIGGER refuse_secret BEFORE INSERT ON items BEGIN SELECT RAISE(FAIL, 'injected'); END;").unwrap();
        assert!(store_file(&mut v, &local, source.to_str().unwrap(), true, None).is_err());
        assert!(source.exists());
        assert!(v.secret_infos().unwrap().is_empty());
        assert_eq!(
            v.effective(host).unwrap().settings.identity_files,
            Some(vec![source.display().to_string()])
        );
        db.execute_batch("DROP TRIGGER refuse_secret").unwrap();
        let saved = store_file(&mut v, &local, source.to_str().unwrap(), true, None).unwrap();
        assert!(!source.exists());
        assert_eq!(
            v.effective(host).unwrap().settings.identity_files,
            Some(vec![saved.path.clone()])
        );
        assert_eq!(
            decode(&v, Path::new(&saved.path), None)
                .unwrap()
                .public_key(),
            key.public_key()
        );
        assert!(list(&v).iter().any(|k| k.path == saved.path));
    }

    /// DT-113: the UI reads the vault on its own thread, so it stops while a
    /// key is made, opened or protected with the vault held.
    #[test]
    fn what_takes_long_with_the_vault_held() {
        use crate::connect::lock;
        use std::sync::{Arc, Mutex};
        let d = tempfile::tempdir().unwrap();
        let v = Arc::new(Mutex::new(encrypted(&d.path().join("vault.db"))));
        let local = Local {
            home: d.path().into(),
            user: "fixture".into(),
            ssh_dir: d.path().join("ssh"),
            system_ssh_dir: d.path().join("system"),
            agent: None,
        };
        // Whether the vault was free, at each step.
        let steps = Arc::new(Mutex::new(Vec::new()));
        let watch = |key: &str| {
            let (v, steps) = (Arc::clone(&v), Arc::clone(&steps));
            slow::watch(key, move || {
                let free = v.try_lock().is_ok();
                lock(&steps).push(free);
            });
        };
        let phrase = Some("openward-test");

        // As the bridge calls them.
        watch("DT-113 made");
        let made = generate(
            &mut lock(&v),
            "DT-113 made",
            NewKey::Ed25519,
            "",
            Some("old phrase"),
        )
        .unwrap();
        watch("DT-113 imported");
        let text = format("rsa-aes256.openssl");
        import(&mut lock(&v), "DT-113 imported", &text, phrase).unwrap();
        let source = d.path().join("id_fixture");
        fs::write(&source, text.as_bytes()).unwrap();
        let source = source.to_str().unwrap();
        watch(source);
        store_file(&mut lock(&v), &local, source, false, phrase).unwrap();
        watch(&made.path);
        let path = Path::new(&made.path);
        change_phrase(&mut lock(&v), path, Some("old phrase"), phrase).unwrap();

        let steps = lock(&steps);
        // Making one is two: it, and what importing it does.
        assert_eq!(steps.len(), 5);
        let held = steps.iter().filter(|free| !**free).count();
        openward_measure::measured(
            "DT-113",
            "of 5 slow steps on a key of the vault, those with it held",
            held,
        );
        assert!(held <= 5, "{held}");
    }

    /// DT-142: an encrypted key asks for its passphrase, and what is not a
    /// key is not taken for one that does.
    #[test]
    fn an_encrypted_key_without_its_passphrase_is_not_called_something_else() {
        let d = tempfile::tempdir().unwrap();
        let mut v = encrypted(&d.path().join("vault.db"));
        // It says that it is one, and most of it is missing.
        let cut = "-----BEGIN ENCRYPTED PRIVATE KEY-----\n\
                   MIGjMF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAk\n\
                   -----END ENCRYPTED PRIVATE KEY-----\n";
        let formats = [
            "ec-aes256-sha512.pk8",
            "rsa-aes256.openssl",
            "ec-des3.openssl",
        ];
        for phrase in [None, Some("wrong")] {
            let mut why = |text: &str| import(&mut v, "x", text, phrase).unwrap_err();
            for name in formats {
                assert_eq!(why(&format(name)), KeyError::WrongPassphrase, "{name}");
            }
            assert_eq!(why(cut), KeyError::NotAKey);
            assert_eq!(why("ENCRYPTED PRIVATE KEY"), KeyError::NotAKey);
        }
        assert!(list(&v).is_empty());

        // With it, it is kept behind the same one.
        for name in formats {
            let kept = import(&mut v, name, &format(name), Some("openward-test")).unwrap();
            assert!(kept.encrypted, "{name}");
            let path = Path::new(&kept.path);
            assert_eq!(decode(&v, path, None), Err(DecodeError::Encrypted));
            assert!(decode(&v, path, Some("openward-test")).is_ok(), "{name}");
        }
    }

    /// Keys of `openward-ssh`'s own tests.
    fn format(name: &str) -> String {
        let dir =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../openward-ssh/tests/fixtures/formats");
        fs::read_to_string(dir.join(name)).unwrap()
    }

    /// CX-112: a passphrase would not do: it says with what it is protected.
    #[test]
    fn a_key_protected_by_something_else_is_not_asked_for_its_passphrase() {
        let d = tempfile::tempdir().unwrap();
        let mut v = encrypted(&d.path().join("vault.db"));
        for phrase in [None, Some("openward-test")] {
            assert_eq!(
                import(&mut v, "x", &format("rsa-des.openssl"), phrase),
                Err(KeyError::Unsupported("DES-CBC".into()))
            );
        }
        assert!(list(&v).is_empty());
    }

    /// The file of a key already stored is replaced by a new key, which is
    /// stored too: each is its own from then on.
    #[test]
    fn two_keys_stored_from_the_same_file_change_on_their_own() {
        let d = tempfile::tempdir().unwrap();
        let mut v = encrypted(&d.path().join("vault.db"));
        let local = Local {
            home: d.path().into(),
            user: "fixture".into(),
            ssh_dir: d.path().join("ssh"),
            system_ssh_dir: d.path().join("system"),
            agent: None,
        };
        let source = d.path().join("id_fixture");
        let store = |v: &mut Vault| {
            let key = ssh_key::PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap();
            fs::write(&source, key.to_openssh(LineEnding::LF).unwrap().as_bytes()).unwrap();
            let saved = store_file(v, &local, source.to_str().unwrap(), false, None).unwrap();
            (PathBuf::from(saved.path), key)
        };
        let (first, first_key) = store(&mut v);
        v.rename_secret(&reference(&first).unwrap(), "retired")
            .unwrap();
        let (second, second_key) = store(&mut v);
        v.rename_secret(&reference(&second).unwrap(), "current")
            .unwrap();
        v.rename_secret(&reference(&first).unwrap(), "old one")
            .unwrap();
        change_phrase(&mut v, &second, None, Some("a phrase")).unwrap();
        change_phrase(&mut v, &first, None, Some("another phrase")).unwrap();
        let public = |v: &Vault, path: &Path, phrase| {
            decode(v, path, Some(phrase)).unwrap().public_key().clone()
        };
        assert_eq!(
            &public(&v, &first, "another phrase"),
            first_key.public_key()
        );
        assert_eq!(&public(&v, &second, "a phrase"), second_key.public_key());
        let mut names: Vec<_> = list(&v).into_iter().map(|k| k.name).collect();
        names.sort();
        assert_eq!(names, ["current", "old one"]);
        for path in [&first, &second] {
            assert_eq!(source_path(&v, path).as_deref(), Some(source.as_path()));
        }
    }
}
