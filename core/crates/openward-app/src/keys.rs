//! What the UI says about a key that settings name: its type, fingerprint
//! and certificate. Of a file only the public halves are read (`<key>.pub`,
//! certificates); private keys are never opened here.

use std::fs::File;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use openward_ssh::russh::keys::ssh_key::public::KeyData;
use openward_ssh::russh::keys::{Algorithm, Certificate, EcdsaCurve, HashAlg, PublicKey};

use openward_vault::Vault;

use crate::keychain::KeyFile;
use crate::local::{Local, Tokens};

/// Public keys and certificates can carry many principals or a comment;
/// one MiB is deliberately generous while preventing unbounded reads.
pub(crate) const MAX_METADATA: u64 = 1 << 20;
pub(crate) const MAX_PRIVATE: u64 = 64 * 1024 - 1;

pub(crate) fn read_text(path: &Path, limit: u64) -> io::Result<String> {
    #[cfg(unix)]
    let file = File::from(rustix::fs::open(
        path,
        rustix::fs::OFlags::RDONLY | rustix::fs::OFlags::CLOEXEC | rustix::fs::OFlags::NONBLOCK,
        rustix::fs::Mode::empty(),
    )?);
    #[cfg(not(unix))]
    let file = File::open(path)?;
    let metadata = file.metadata()?;
    if !metadata.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "not a regular key file",
        ));
    }
    if metadata.len() > limit {
        return Err(io::Error::new(
            io::ErrorKind::FileTooLarge,
            "key metadata is too large",
        ));
    }
    let mut text = String::new();
    file.take(limit + 1).read_to_string(&mut text)?;
    if text.len() as u64 > limit {
        return Err(io::Error::new(
            io::ErrorKind::FileTooLarge,
            "key metadata is too large",
        ));
    }
    Ok(text)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyState {
    /// The key is there, and its `.pub` too.
    Found,
    /// No file at that path on this machine.
    Missing,
    /// The key is there, but not its `.pub`: its type is not known
    /// without opening it.
    NoPublicHalf,
    /// The path names `%h`, `%r`…: a different file for each host.
    PerHost,
    /// It is in the vault, and cannot be read.
    Damaged,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CertInfo {
    /// As given in the certificates, or `<key>-cert.pub` (`implicit`).
    pub path: String,
    pub implicit: bool,
    /// `None`: valid forever.
    pub valid_before: Option<SystemTime>,
    pub expired: bool,
    pub principals: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KeyInfo {
    pub state: KeyState,
    /// What a key kept in the vault is called; a file goes by its path.
    pub name: Option<String>,
    /// `Ed25519`, `RSA 3072`, `ECDSA P-256`…
    pub algorithm: Option<String>,
    /// `SHA256:…`
    pub fingerprint: Option<String>,
    pub comment: Option<String>,
    pub certificate: Option<CertInfo>,
}

impl KeyInfo {
    fn of(state: KeyState) -> Self {
        Self {
            state,
            name: None,
            algorithm: None,
            fingerprint: None,
            comment: None,
            certificate: None,
        }
    }
}

/// The keys that settings name by a reference (`vault:<id>`,
/// `enclave:<id>`) and not by a path. Listed once, however many are asked
/// for.
#[derive(Debug, Default)]
pub struct StoredKeys {
    keys: Vec<KeyFile>,
    /// References to rows of the vault that do not open.
    damaged: Vec<String>,
}

impl StoredKeys {
    pub fn of(vault: &Vault) -> Self {
        let mut keys = crate::vault_keys::list(vault);
        keys.extend(crate::enclave::list(vault));
        let damaged = vault
            .set_aside()
            .iter()
            .filter_map(|row| row.id)
            .flat_map(|id| [format!("vault:{id}"), format!("enclave:{id}")])
            .collect();
        Self { keys, damaged }
    }

    fn info(&self, reference: &str) -> KeyInfo {
        let Some(k) = self.keys.iter().find(|k| k.path == reference) else {
            return KeyInfo::of(if self.damaged.iter().any(|d| d == reference) {
                KeyState::Damaged
            } else {
                KeyState::Missing
            });
        };
        KeyInfo {
            name: Some(k.name.clone()),
            algorithm: k.algorithm.clone(),
            fingerprint: k.fingerprint.clone(),
            comment: k.comment.clone(),
            ..KeyInfo::of(if k.damaged {
                KeyState::Damaged
            } else {
                KeyState::Found
            })
        }
    }
}

/// What `path` (as written in settings: a file, with `~`, or one of
/// `stored`) holds on this machine, and which of `certificates` (or
/// `<key>-cert.pub`) goes with it.
pub fn key_info(
    local: &Local,
    stored: &StoredKeys,
    path: &str,
    certificates: &[String],
) -> KeyInfo {
    let as_path = Path::new(path);
    if crate::vault_keys::reference(as_path).is_some()
        || crate::enclave::reference(as_path).is_some()
    {
        return stored.info(path);
    }
    let mut info = KeyInfo::of(KeyState::Missing);
    if path.contains('%') {
        info.state = KeyState::PerHost;
        return info;
    }
    let t = Tokens {
        host: "",
        port: 22,
        user: &local.user,
        alias: "",
    };
    let file = local.path(path, &t);
    if !file.is_file() {
        return info;
    }
    let public = read_text(&with_suffix(&file, ".pub"), MAX_METADATA)
        .ok()
        .and_then(|text| PublicKey::from_openssh(&text).ok());
    info.state = match &public {
        Some(_) => KeyState::Found,
        None => KeyState::NoPublicHalf,
    };
    if let Some(key) = &public {
        info.algorithm = Some(algorithm(key.key_data()));
        info.fingerprint = Some(key.fingerprint(HashAlg::Sha256).to_string());
        info.comment = Some(key.comment().as_str_lossy().to_owned()).filter(|c| !c.is_empty());
    }
    let implicit = with_suffix(&file, "-cert.pub");
    let candidates = certificates
        .iter()
        .filter(|c| !c.contains('%'))
        .map(|c| (c.clone(), local.path(c, &t), false))
        .chain([(display(path, "-cert.pub"), implicit, true)]);
    for (shown, cert_path, implicit) in candidates {
        let Some(cert) = read_text(&cert_path, MAX_METADATA)
            .ok()
            .and_then(|text| Certificate::from_openssh(&text).ok())
        else {
            continue;
        };
        // Without the `.pub`, only the certificate named after the key.
        let matches = match &public {
            Some(key) => cert.public_key() == key.key_data(),
            None => implicit,
        };
        if matches {
            let before = cert.valid_before();
            let valid_before =
                (before != u64::MAX).then(|| UNIX_EPOCH + Duration::from_secs(before));
            info.certificate = Some(CertInfo {
                path: shown,
                implicit,
                expired: valid_before.is_some_and(|b| b <= SystemTime::now()),
                valid_before,
                principals: cert.valid_principals().to_vec(),
            });
            break;
        }
    }
    info
}

fn with_suffix(file: &Path, suffix: &str) -> PathBuf {
    let mut name = file.as_os_str().to_owned();
    name.push(suffix);
    PathBuf::from(name)
}

fn display(path: &str, suffix: &str) -> String {
    format!("{path}{suffix}")
}

pub(crate) fn algorithm(key: &KeyData) -> String {
    match key.algorithm() {
        Algorithm::Ed25519 => "Ed25519".into(),
        Algorithm::SkEd25519 => "Ed25519-SK".into(),
        Algorithm::Rsa { .. } => match key.rsa() {
            Some(rsa) => format!("RSA {}", rsa.key_size()),
            None => "RSA".into(),
        },
        Algorithm::Ecdsa { curve } => format!("ECDSA {}", curve_name(curve)),
        Algorithm::SkEcdsaSha2NistP256 => "ECDSA-SK P-256".into(),
        Algorithm::Dsa => "DSA".into(),
        other => other.as_str().to_owned(),
    }
}

fn curve_name(curve: EcdsaCurve) -> &'static str {
    match curve {
        EcdsaCurve::NistP256 => "P-256",
        EcdsaCurve::NistP384 => "P-384",
        EcdsaCurve::NistP521 => "P-521",
    }
}

#[cfg(test)]
mod tests {
    use std::process::Command;

    use super::*;

    fn local(home: &Path) -> Local {
        Local {
            home: home.to_owned(),
            user: "ana".into(),
            ssh_dir: home.join(".ssh"),
            system_ssh_dir: home.join("etc-ssh"),
            agent: None,
        }
    }

    #[test]
    fn oversized_public_metadata_is_not_loaded_into_the_view() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("key");
        std::fs::write(&file, "private half is not read here").unwrap();
        let public =
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILg+ccEU+buKk8f5ORMPyzCAzWM04Omv+MOaI8CvGd7f";
        std::fs::write(
            with_suffix(&file, ".pub"),
            format!("{public} {}", "x".repeat(2 << 20)),
        )
        .unwrap();
        let info = key_info(
            &local(dir.path()),
            &StoredKeys::default(),
            file.to_str().unwrap(),
            &[],
        );
        assert_eq!(info.state, KeyState::NoPublicHalf);
        assert!(info.comment.is_none());
    }

    #[test]
    fn metadata_reader_accepts_regular_files_within_the_limit() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("metadata");
        std::fs::write(&file, "x".repeat(1024)).unwrap();
        assert_eq!(read_text(&file, 1024).unwrap().len(), 1024);
        assert_eq!(
            read_text(&file, 1023).unwrap_err().kind(),
            io::ErrorKind::FileTooLarge
        );
        assert!(read_text(dir.path(), 1024).is_err());
        #[cfg(unix)]
        {
            let alias = dir.path().join("alias");
            std::os::unix::fs::symlink(&file, &alias).unwrap();
            assert_eq!(read_text(&alias, 1024).unwrap().len(), 1024);
            assert_eq!(
                read_text(Path::new("/dev/zero"), 1024).unwrap_err().kind(),
                io::ErrorKind::InvalidInput
            );
        }
    }

    #[cfg(unix)]
    #[test]
    fn a_fifo_is_rejected_without_waiting_for_a_writer() {
        let dir = tempfile::tempdir().unwrap();
        let fifo = dir.path().join("cert.pub");
        assert!(
            Command::new("mkfifo")
                .arg(&fifo)
                .status()
                .unwrap()
                .success()
        );
        let (send, receive) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let _ = send.send(read_text(&fifo, MAX_METADATA));
        });
        let result = receive
            .recv_timeout(Duration::from_secs(2))
            .expect("metadata read blocked on a FIFO");
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidInput);
    }

    fn keygen(args: &[&str], dir: &Path) -> bool {
        Command::new("ssh-keygen")
            .args(args)
            .current_dir(dir)
            .output()
            .is_ok_and(|o| o.status.success())
    }

    #[test]
    fn a_key_is_described_by_its_public_half_and_certificate() {
        let home = tempfile::tempdir().unwrap();
        let ssh = home.path().join(".ssh");
        std::fs::create_dir(&ssh).unwrap();
        let made = keygen(
            &[
                "-q",
                "-t",
                "ed25519",
                "-N",
                "",
                "-C",
                "ana@laptop",
                "-f",
                "deploy",
            ],
            &ssh,
        ) && keygen(
            &["-q", "-t", "rsa", "-b", "3072", "-N", "", "-f", "old"],
            &ssh,
        ) && keygen(&["-q", "-t", "ed25519", "-N", "", "-f", "ca"], &ssh)
            && keygen(
                &[
                    "-q",
                    "-s",
                    "ca",
                    "-I",
                    "ana",
                    "-n",
                    "deploy,ops",
                    "-V",
                    "-5m:+1d",
                    "deploy.pub",
                ],
                &ssh,
            );
        if !made {
            eprintln!("skipped: no ssh-keygen");
            return;
        }
        let l = local(home.path());

        let info = key_info(&l, &StoredKeys::default(), "~/.ssh/deploy", &[]);
        assert_eq!(info.state, KeyState::Found);
        assert_eq!(info.algorithm.as_deref(), Some("Ed25519"));
        assert!(info.fingerprint.unwrap().starts_with("SHA256:"));
        assert_eq!(info.comment.as_deref(), Some("ana@laptop"));
        let cert = info.certificate.unwrap();
        assert_eq!(cert.path, "~/.ssh/deploy-cert.pub");
        assert!(cert.implicit && !cert.expired);
        assert!(cert.valid_before.unwrap() > SystemTime::now());
        assert_eq!(cert.principals, ["deploy", "ops"]);

        // A certificate given by path, found by its key; relative paths
        // are in ~/.ssh as in OpenSSH.
        std::fs::rename(ssh.join("deploy-cert.pub"), ssh.join("deploy.cert")).unwrap();
        let info = key_info(
            &l,
            &StoredKeys::default(),
            "deploy",
            &["~/.ssh/old.pub".into(), "~/.ssh/deploy.cert".into()],
        );
        let cert = info.certificate.unwrap();
        assert_eq!(
            (cert.path.as_str(), cert.implicit),
            ("~/.ssh/deploy.cert", false)
        );
        // Not this key's.
        assert_eq!(
            key_info(
                &l,
                &StoredKeys::default(),
                "old",
                &["~/.ssh/deploy.cert".into()]
            )
            .certificate,
            None
        );

        assert_eq!(
            key_info(&l, &StoredKeys::default(), "old", &[])
                .algorithm
                .as_deref(),
            Some("RSA 3072")
        );
        std::fs::remove_file(ssh.join("old.pub")).unwrap();
        assert_eq!(
            key_info(&l, &StoredKeys::default(), "old", &[]).state,
            KeyState::NoPublicHalf
        );
        assert_eq!(
            key_info(&l, &StoredKeys::default(), "~/.ssh/gone", &[]).state,
            KeyState::Missing
        );
        assert_eq!(
            key_info(&l, &StoredKeys::default(), "~/.ssh/%h", &[]).state,
            KeyState::PerHost
        );
    }
}
