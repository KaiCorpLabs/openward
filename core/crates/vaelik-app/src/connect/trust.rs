//! Which host keys to trust: what is known of them, and what is asked.

use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use tokio::sync::watch;
use vaelik_ssh::Error;
use vaelik_ssh::client::{HostKeyHook, HostKeyQuery};
use vaelik_ssh::known_hosts::{KnownHosts, Unknown, Verdict};
use vaelik_ssh::russh::keys::{HashAlg, PublicKey, PublicKeyOrCertificate};
use vaelik_vault::proto::HostKeyPolicy;
use vaelik_vault::{Doubt, Vault};

use super::{Ctx, lock};
use crate::events::{Answer, ChangedKey, Failure, KeySource, NetCause, PreviousKey, Prompt};
use crate::known;
use crate::live::{Live, Registry};
use crate::plan::{Hop, Plan};

pub(super) fn known_hosts(
    vault: &Mutex<Vault>,
    security: &crate::security::VaultSession,
    hop: &Hop,
) -> Result<KnownTexts, Failure> {
    let gate = security.gate();
    let _permission = gate.read().map_err(|e| Failure::Other(e.to_string()))?;
    let openssh = read_known_files(&hop.known_hosts).map_err(|why| unread(hop, why))?;
    Ok(KnownTexts::of(&lock(vault), openssh))
}

/// The known hosts of `hop` could not be read. It may pass, as when too many
/// files are open: what was connected tries again, as when the network
/// fails, and reads them again.
fn unread(hop: &Hop, message: String) -> Failure {
    Failure::Network {
        label: hop.label.clone(),
        message,
        cause: NetCause::KnownHosts,
    }
}

/// Finds a reusable connection only after checking the full profile and
/// every negotiated server key against trust sources as they exist now.
pub(crate) fn reusable(
    plan: &Plan,
    registry: &Registry,
    vault: &Mutex<Vault>,
    security: &crate::security::VaultSession,
) -> Option<Arc<Live>> {
    registry
        .find(plan, |live| reusable_live(plan, live, vault, security))
        .next()
}

pub(crate) fn reusable_live(
    plan: &Plan,
    live: &Live,
    vault: &Mutex<Vault>,
    security: &crate::security::VaultSession,
) -> bool {
    if !live.matches(plan) || live.is_closed() || live.sessions().len() != plan.hops.len() {
        return false;
    }
    plan.hops.iter().zip(live.sessions()).all(|(hop, session)| {
        let Some(server_key) = session.server_key() else {
            return false;
        };
        let Ok(texts) = known_hosts(vault, security, hop) else {
            return false;
        };
        server_key_is_trusted(texts.known(), &hop.address, hop.port, &server_key)
    })
}

/// Mirrors the SSH handshake's certificate fallback: an invalid host
/// certificate may use its plain subject only when that exact key is pinned.
pub(super) fn server_key_is_trusted(
    mut known: KnownHosts,
    host: &str,
    port: u16,
    offered: &PublicKeyOrCertificate,
) -> bool {
    let verdict = known.check(host, port, offered);
    if verdict.trusted() {
        return true;
    }
    let (Verdict::BadCertificate(_), PublicKeyOrCertificate::Certificate(certificate)) =
        (verdict, offered)
    else {
        return false;
    };
    let plain = PublicKeyOrCertificate::PublicKey {
        key: PublicKey::from(certificate.public_key().clone()),
        hash_alg: None,
    };
    known.check(host, port, &plain).trusted()
}

/// What OpenSSH's `files` hold, or which one could not be read and why:
/// [`known::read`] says when that is.
pub(super) fn read_known_files(files: &[PathBuf]) -> Result<String, String> {
    let mut texts = Vec::new();
    for file in files {
        let text = known::read(file).map_err(|e| format!("{}: {e}", file.display()))?;
        if !text.is_empty() {
            texts.push(text);
        }
    }
    Ok(texts.join("\n"))
}

#[derive(Debug)]
pub(super) enum KeyRefusal {
    Query(Box<HostKeyQuery>),
    Changed(Box<HostKeyQuery>, Vec<PreviousKey>),
    /// What is known by now could not be read.
    Unread(String),
    Save(String),
}

/// Revalidate under the vault's operation lock, after any user prompt.
/// Learning is not rotation: a stale Unknown snapshot may never replace
/// a key saved by another connection while this one was asking.
pub(super) fn learn_key(
    vault: &mut Vault,
    openssh: &str,
    mut query: HostKeyQuery,
) -> Result<(), KeyRefusal> {
    use vaelik_ssh::russh::keys::PublicKeyOrCertificate;
    let texts = KnownTexts::of(vault, openssh.to_owned());
    let mut known = texts.known();
    let offered = PublicKeyOrCertificate::PublicKey {
        key: query.key.clone(),
        hash_alg: None,
    };
    let now = known.check(&query.host, query.port, &offered);
    if now == Verdict::Known {
        return Ok(());
    }
    // A certified key to be confirmed was asked about by its plain key,
    // that nothing may list.
    let as_asked = now == query.verdict || query.verdict == Verdict::Unconfirmed;
    if !matches!(
        now,
        Verdict::Unknown | Verdict::OtherType | Verdict::Unconfirmed
    ) || !as_asked
    {
        let previous =
            (now == Verdict::Changed).then(|| texts.previous(&query.host, query.port, &query.key));
        query.verdict = now;
        return Err(match previous {
            Some(previous) => KeyRefusal::Changed(Box::new(query), previous),
            None => KeyRefusal::Query(Box::new(query)),
        });
    }
    let key = query
        .key
        .to_openssh()
        .map_err(|e| KeyRefusal::Save(e.to_string()))?;
    vault
        .trust_host_key(&query.host, query.port, &key)
        .map_err(|e| KeyRefusal::Save(e.to_string()))?;
    Ok(())
}

#[derive(Default)]
pub(super) struct KnownTexts {
    pub(super) vaelik: String,
    pub(super) openssh: String,
    pub(super) local_pins: String,
    /// The vault has rows that do not open: any could be a host key, its
    /// change or its revocation.
    pub(super) in_doubt: bool,
}

impl KnownTexts {
    pub(super) fn of(vault: &Vault, openssh: String) -> Self {
        let local_pins = vault
            .known_hosts()
            .into_iter()
            .filter(|(_, k)| {
                k.imported.is_none() && k.marker.is_none() && k.usable_for_connections()
            })
            .map(|(_, k)| k.to_line())
            .collect::<Vec<_>>()
            .join("\n");
        Self {
            vaelik: vault.known_hosts_text(),
            openssh,
            local_pins,
            in_doubt: vault.host_keys_in_doubt().is_some(),
        }
    }

    pub(super) fn known(&self) -> KnownHosts {
        KnownHosts::parse(&self.all(), Unknown::Reject)
            .with_local_pins(&self.local_pins)
            .in_doubt(self.in_doubt)
    }
    pub(super) fn all(&self) -> String {
        format!("{}\n{}", self.vaelik, self.openssh)
    }

    /// What was trusted for `host:port` with the algorithm of `key`, and
    /// where it is written.
    pub(super) fn previous(&self, host: &str, port: u16, key: &PublicKey) -> Vec<PreviousKey> {
        let mut out = Vec::new();
        for (text, source) in [
            (&self.vaelik, KeySource::Vaelik),
            (&self.openssh, KeySource::OpenSsh),
        ] {
            let known = KnownHosts::parse(text, Unknown::Reject);
            for k in known.listed(host, port) {
                if k.algorithm() == key.algorithm() {
                    out.push(PreviousKey {
                        fingerprint: k.fingerprint(HashAlg::Sha256).to_string(),
                        source,
                        key: k.to_openssh().expect("a parsed public key encodes"),
                    });
                }
            }
        }
        out
    }
}

/// Decides on keys `known_hosts` does not vouch for, by the hop's policy.
/// Refused queries are kept to explain the failure.
///
/// While the vault has rows that do not open, a host that looks new may be
/// one whose key was known, changed or revoked: nothing is accepted without
/// asking, and the question says so (spec/vault-sqlite-v2.md, «Host keys in
/// doubt»).
///
/// It runs in the connection's own task, which ends with the one that connects
/// (VAELIK_PATCH.md). `here` closes then too, and takes the question back by
/// itself.
pub(super) fn host_key_hook(
    hop: &Hop,
    ctx: &Ctx,
    refused: Arc<Mutex<Option<KeyRefusal>>>,
    here: watch::Receiver<()>,
) -> HostKeyHook {
    let (ctx, policy, label) = (ctx.clone(), hop.host_key_policy, hop.label.clone());
    let files = hop.known_hosts.clone();
    Arc::new(move |q: HostKeyQuery| {
        let (ctx, refused, label) = (ctx.clone(), Arc::clone(&refused), label.clone());
        let (files, mut here) = (files.clone(), here.clone());
        Box::pin(async move {
            let in_doubt = lock(&ctx.vault).host_keys_in_doubt();
            let ask = |known_types: Vec<String>| Prompt::HostKey {
                label: label.clone(),
                host: q.host.clone(),
                port: q.port,
                algorithm: q.key.algorithm().to_string(),
                fingerprint: q.key.fingerprint(HashAlg::Sha256).to_string(),
                known_types,
                // It was in doubt when the keys were read, if not now.
                in_doubt: in_doubt.or((q.verdict == Verdict::Unconfirmed).then_some(Doubt::Damage)),
            };
            let question = match (&q.verdict, policy) {
                (Verdict::Unknown, HostKeyPolicy::AcceptNew) if in_doubt.is_none() => Ok(true),
                (Verdict::Unknown, HostKeyPolicy::Ask | HostKeyPolicy::AcceptNew) => {
                    Err(ask(Vec::new()))
                }
                // Known by other keys: asked even where new hosts are not.
                (Verdict::OtherType, HostKeyPolicy::Ask | HostKeyPolicy::AcceptNew) => {
                    Err(ask(q.known_types.clone()))
                }
                // It was trusted without asking, whatever the policy.
                (Verdict::Unconfirmed, _) => Err(ask(Vec::new())),
                // Strict, a changed key, a bad certificate, a revoked key.
                _ => Ok(false),
            };
            let accept = match question {
                Ok(accept) => accept,
                Err(question) => tokio::select! {
                    answer = ctx.ask(question) => matches!(answer, Answer::Accept),
                    _ = here.changed() => return false,
                },
            };
            if accept {
                let learnt = read_known_files(&files)
                    .map_err(KeyRefusal::Unread)
                    .and_then(|openssh| learn_key(&mut lock(&ctx.vault), &openssh, q));
                if let Err(why) = learnt {
                    *lock(&refused) = Some(why);
                    return false;
                }
            } else {
                *lock(&refused) = Some(KeyRefusal::Query(Box::new(q)));
            }
            accept
        })
    })
}

pub(super) fn open_failure(
    hop: &Hop,
    error: &Error,
    refused: &Mutex<Option<KeyRefusal>>,
    texts: &KnownTexts,
) -> Failure {
    let label = hop.label.clone();
    // All of them: one that is new has to be given its place.
    let verdict = match error {
        Error::UntrustedHost(verdict) => verdict,
        Error::ProxyAuthRequired
        | Error::NoAnswer(_)
        | Error::ProxyCommand { .. }
        | Error::AgentRefused(_)
        | Error::NoSftp
        | Error::NoMoreSessions
        | Error::Signing(_)
        | Error::Io(_)
        | Error::IoWhile { .. }
        | Error::Jump(_)
        | Error::Ssh(_)
        | Error::Other(_) => return Failure::network(label, error),
    };
    let (query, previous) = match lock(refused).take() {
        Some(KeyRefusal::Unread(why)) => return unread(hop, why),
        Some(KeyRefusal::Save(why)) => {
            return Failure::Other(format!("{label}: could not save the host key: {why}"));
        }
        Some(KeyRefusal::Changed(query, previous)) => (Some(*query), Some(previous)),
        Some(KeyRefusal::Query(query)) => (Some(*query), None),
        None => (None, None),
    };
    // The revalidation may have superseded the connection's old snapshot.
    let verdict = match query.as_ref() {
        Some(q) if matches!(q.verdict, Verdict::Changed | Verdict::Revoked) => q.verdict.clone(),
        // A refused plain-key fallback must retain the certificate's
        // original validation problem. Only a fresh change/revocation
        // supersedes that reason.
        _ => verdict.clone(),
    };
    match (&verdict, query) {
        (Verdict::Changed, Some(q)) => Failure::HostKeyChanged(Box::new(ChangedKey {
            label,
            previous: previous.unwrap_or_else(|| texts.previous(&q.host, q.port, &q.key)),
            host: q.host,
            port: q.port,
            algorithm: q.key.algorithm().to_string(),
            fingerprint: q.key.fingerprint(HashAlg::Sha256).to_string(),
            key: q.key.to_openssh().unwrap_or_default(),
        })),
        (Verdict::BadCertificate(problem), _) => Failure::BadCertificate {
            label,
            problem: *problem,
        },
        (Verdict::Revoked, q) => Failure::HostKeyRevoked {
            label,
            fingerprint: q
                .map(|q| q.key.fingerprint(HashAlg::Sha256).to_string())
                .unwrap_or_default(),
        },
        _ => Failure::HostKeyRejected { label },
    }
}
