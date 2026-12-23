//! Secret values use the same signed v1 envelopes and revision graph as items.
//! Public projections contain no values; Debug is redacted and values zeroize.
pub use crate::proto::SecretKind;
use crate::proto::{Data, ItemId, StoredSecret};
use crate::{Error, Result, Vault};
use openward_crypto::local::LocalKey;
use zeroize::Zeroizing;

pub struct Secret {
    pub info: SecretInfo,
    pub value: Zeroizing<String>,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SecretInfo {
    pub id: String,
    pub kind: SecretKind,
    pub label: String,
    pub binding: String,
}
/// How settings name the SSH key kept as `id`, in their identity files.
/// None for what is not a key.
pub fn key_reference(kind: SecretKind, id: ItemId) -> Option<String> {
    match kind {
        SecretKind::PrivateKey => Some(format!("vault:{id}")),
        SecretKind::SecureEnclaveKey => Some(format!("enclave:{id}")),
        _ => None,
    }
}

impl Vault {
    /// Format3 keeps older clients (which write auxiliary plaintext) out.
    /// Durably commit this barrier before replacing any auxiliary file.
    pub fn require_protected_storage(&self) -> Result<()> {
        self.local_data_key()?;
        let version: i64 = self
            .store
            .conn
            .pragma_query_value(None, "user_version", |r| r.get(0))?;
        if version == 2 {
            self.store.conn.pragma_update(None, "synchronous", "FULL")?;
            self.store.conn.pragma_update(None, "user_version", 3)?;
        }
        Ok(())
    }
    pub fn local_data_key(&self) -> Result<LocalKey> {
        let h = self.store.header.as_ref().ok_or(Error::Locked)?;
        let k = self.store.keys.as_ref().ok_or(Error::Locked)?;
        Ok(LocalKey::derive(
            &k.vault,
            &[h.vault_id().as_slice(), h.device_id().as_slice()].concat(),
        )?)
    }
    pub fn secret_infos(&self) -> Result<Vec<SecretInfo>> {
        self.local_data_key()?;
        let mut out: Vec<_> = self
            .items
            .values()
            .filter_map(|i| match &i.body.data {
                Data::Secret(s) => Some(SecretInfo {
                    id: i.id.to_string(),
                    kind: s.kind,
                    label: s.label.clone(),
                    binding: s.binding.clone(),
                }),
                _ => None,
            })
            .collect();
        out.sort_by(|a, b| a.id.cmp(&b.id));
        Ok(out)
    }
    pub fn secret(&self, id: &str) -> Result<Secret> {
        self.local_data_key()?;
        let id = id
            .parse::<ItemId>()
            .map_err(|_| Error::Invalid("invalid credential id"))?;
        let item = self.item(id)?;
        let Data::Secret(s) = &item.body.data else {
            return Err(Error::Invalid("not a credential"));
        };
        Ok(Secret {
            info: SecretInfo {
                id: id.to_string(),
                kind: s.kind,
                label: s.label.clone(),
                binding: s.binding.clone(),
            },
            value: s.value.clone(),
        })
    }
    pub fn find_secret(&self, kind: SecretKind, binding: &str) -> Result<Option<Secret>> {
        for info in self.secret_infos()? {
            if info.kind == kind && info.binding == binding {
                return self.secret(&info.id).map(Some);
            }
        }
        Ok(None)
    }
    /// Saves the credential of `binding`, in place of the one saved for it
    /// before. For what is found by its binding (a server's password, a
    /// key's passphrase); a key is its own item ([`Self::create_secret`]).
    pub fn save_secret(
        &mut self,
        kind: SecretKind,
        label: &str,
        binding: &str,
        value: &str,
    ) -> Result<String> {
        match self.find_secret(kind, binding)? {
            Some(old) => {
                self.update_secret(&old.info.id, label, value)?;
                Ok(old.info.id)
            }
            None => self.create_secret(kind, label, binding, value),
        }
    }
    /// Stores a new secret, never over another: two keys can come from the
    /// same file.
    pub fn create_secret(
        &mut self,
        kind: SecretKind,
        label: &str,
        binding: &str,
        value: &str,
    ) -> Result<String> {
        check_size(label, binding, value)?;
        self.local_data_key()?;
        let id = self.create(Data::Secret(StoredSecret {
            kind,
            label: label.into(),
            binding: binding.into(),
            value: Zeroizing::new(value.into()),
            extra: Default::default(),
        }))?;
        Ok(id.to_string())
    }
    /// Changes the label and the value of the secret `id`, and of no other:
    /// its binding does not tell it from another of the same origin.
    pub fn update_secret(&mut self, id: &str, label: &str, value: &str) -> Result<()> {
        self.local_data_key()?;
        let id = id
            .parse::<ItemId>()
            .map_err(|_| Error::Invalid("invalid credential id"))?;
        let item = self.item(id)?;
        let Data::Secret(s) = &item.body.data else {
            return Err(Error::Invalid("not a credential"));
        };
        check_size(label, &s.binding, value)?;
        let rev = item.rev;
        let data = Data::Secret(StoredSecret {
            label: label.into(),
            value: Zeroizing::new(value.into()),
            ..s.clone()
        });
        self.update(id, rev, data)?;
        Ok(())
    }
    pub fn delete_secret(&mut self, id: &str) -> Result<()> {
        self.secret(id)?;
        let id = id
            .parse()
            .map_err(|_| Error::Invalid("invalid credential id"))?;
        self.delete(id)
    }
    pub fn rename_secret(&mut self, id: &str, label: &str) -> Result<()> {
        let s = self.secret(id)?;
        self.update_secret(id, label, &s.value)
    }
}

fn check_size(label: &str, binding: &str, value: &str) -> Result<()> {
    if label.len() > 1024 || binding.len() > 8192 || value.is_empty() || value.len() > 1024 * 1024 {
        return Err(Error::Invalid("invalid credential size"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::proto::{Data, StoredSecret};
    #[test]
    fn secrets_require_encryption_are_redacted_persist_and_disappear_when_locked() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let mut plain = Vault::open(&path).unwrap();
        let secret = Data::Secret(StoredSecret {
            kind: SecretKind::Password,
            label: "fixture".into(),
            binding: "fixture-binding".into(),
            value: Zeroizing::new("private-value-TEST".into()),
            extra: Default::default(),
        });
        assert!(!format!("{secret:?}").contains("private-value"));
        assert!(plain.create(secret).is_err());
        drop(plain);
        drop(
            Vault::migrate_with_recovery(
                &path,
                b"public password",
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
                &openward_crypto::unlock::RecoveryKit::generate().unwrap(),
            )
            .unwrap(),
        );
        let mut v = Vault::open_session(&path).unwrap();
        assert!(v.secret_infos().is_err());
        v.unlock_in_place(b"public password").unwrap();
        let id = v
            .save_secret(
                SecretKind::Password,
                "fixture host",
                "server-key-user-port",
                "private-value-TEST",
            )
            .unwrap();
        assert_eq!(*v.secret(&id).unwrap().value, "private-value-TEST");
        assert!(
            v.find_secret(SecretKind::Password, "different host key")
                .unwrap()
                .is_none()
        );
        let id2 = v
            .save_secret(
                SecretKind::Password,
                "fixture host",
                "server-key-user-port",
                "replacement-TEST",
            )
            .unwrap();
        assert_eq!(id, id2);
        v.lock_in_place().unwrap();
        assert!(v.secret(&id).is_err());
        drop(v);
        for file in std::fs::read_dir(dir.path()).unwrap() {
            let f = file.unwrap().path();
            if f.is_file() {
                let b = std::fs::read(f).unwrap();
                for needle in [
                    b"private-value-TEST".as_slice(),
                    b"replacement-TEST",
                    b"fixture host",
                ] {
                    assert!(!b.windows(needle.len()).any(|w| w == needle));
                }
            }
        }
        let mut v = Vault::open_session(&path).unwrap();
        v.unlock_in_place(b"public password").unwrap();
        assert_eq!(*v.secret(&id).unwrap().value, "replacement-TEST");
        v.delete_secret(&id).unwrap();
        assert!(v.secret_infos().unwrap().is_empty());
    }

    /// DT-148: whoever named a deleted key does not any more, in the same
    /// write; a password that goes changes nobody.
    #[test]
    fn a_deleted_key_leaves_no_reference_behind() {
        use crate::proto::{Group, Host, Identity, Settings};
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let mut v = Vault::create_encrypted(
            &path,
            b"public password",
            openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
        )
        .unwrap();
        let mut secret = |kind| v.create_secret(kind, "x", "x", "value-TEST").unwrap();
        let key = secret(SecretKind::PrivateKey);
        let device = secret(SecretKind::SecureEnclaveKey);
        let password = secret(SecretKind::Password);
        let using = |files: &[String]| Settings {
            identity_files: Some(files.to_vec()),
            ..Settings::default()
        };
        let (key_ref, device_ref) = (format!("vault:{key}"), format!("enclave:{device}"));
        let file = "~/.ssh/id_fixture".to_owned();
        let host = v
            .create(Data::Host(Host {
                label: "web".into(),
                address: "web.example".into(),
                settings: using(&[file.clone(), key_ref.clone(), device_ref.clone()]),
                ..Host::default()
            }))
            .unwrap();
        let group = v
            .create(Data::Group(Group {
                name: "servers".into(),
                settings: using(std::slice::from_ref(&key_ref)),
                ..Group::default()
            }))
            .unwrap();
        let identity = v
            .create(Data::Identity(Identity {
                label: "deploy".into(),
                settings: using(std::slice::from_ref(&device_ref)),
                ..Identity::default()
            }))
            .unwrap();
        let files = |v: &Vault| {
            [
                v.host(host).unwrap().settings.identity_files.clone(),
                v.group(group).unwrap().settings.identity_files.clone(),
                v.identity(identity)
                    .unwrap()
                    .settings
                    .identity_files
                    .clone(),
            ]
        };
        let before = files(&v);
        v.delete_secret(&password).unwrap();
        assert_eq!(files(&v), before);
        assert_eq!(v.get(host).unwrap().rev, 1);

        // Together or not at all.
        let db = rusqlite::Connection::open(&path).unwrap();
        db.execute_batch(
            "CREATE TRIGGER keep BEFORE DELETE ON items
             BEGIN SELECT RAISE(FAIL, 'injected'); END;",
        )
        .unwrap();
        assert!(v.delete_secret(&key).is_err());
        assert_eq!(files(&v), before);
        assert!(v.secret(&key).is_ok());
        db.execute_batch("DROP TRIGGER keep").unwrap();

        v.delete_secret(&key).unwrap();
        v.delete_secret(&device).unwrap();
        let after = [Some(vec![file]), None, None];
        assert_eq!(files(&v), after);
        drop(v);
        let mut v = Vault::open_session(&path).unwrap();
        v.unlock_in_place(b"public password").unwrap();
        assert_eq!(files(&v), after);
    }

    /// Two keys stored from the same file carry the same kind and origin:
    /// changing one must not reach the other.
    #[test]
    fn renaming_a_secret_leaves_another_with_the_same_origin_alone() {
        let dir = tempfile::tempdir().unwrap();
        let mut v = Vault::create_encrypted(
            &dir.path().join("vault.db"),
            b"public password",
            openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
        )
        .unwrap();
        let mut stored = |label: &str, value: &str| {
            v.create(Data::Secret(StoredSecret {
                kind: SecretKind::PrivateKey,
                label: label.into(),
                binding: "file:/fixture/id_ed25519".into(),
                value: Zeroizing::new(value.into()),
                extra: Default::default(),
            }))
            .unwrap()
            .to_string()
        };
        let old = stored("old key", "old-value-TEST");
        let new = stored("new key", "new-value-TEST");
        v.rename_secret(&new, "renamed").unwrap();
        v.rename_secret(&old, "archived").unwrap();
        for (id, label, value) in [
            (&old, "archived", "old-value-TEST"),
            (&new, "renamed", "new-value-TEST"),
        ] {
            let s = v.secret(id).unwrap();
            assert_eq!((s.info.label.as_str(), s.value.as_str()), (label, value));
        }
        // A vault that has two already keeps both, wherever it goes.
        let copy = v
            .export_json(
                &v.credentials()
                    .unwrap()
                    .verify_password(b"public password")
                    .unwrap(),
                true,
            )
            .unwrap()
            .data;
        let mut target = Vault::create_encrypted(
            &dir.path().join("target.db"),
            b"public password",
            openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
        )
        .unwrap();
        let import = target
            .prepare_restore(crate::backup::Snapshot::parse(&copy).unwrap())
            .unwrap();
        target.apply_restore(import).unwrap();
        target.delete_secret(&new).unwrap();
        assert_eq!(*target.secret(&old).unwrap().value, "old-value-TEST");
    }
}
