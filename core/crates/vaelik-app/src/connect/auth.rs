//! Authentication order per hop:
//! 1. `none`, which also tells which methods the server takes;
//! 2. public keys: the agent's keys that match an identity file (or a
//!    `CertificateFile`), the agent's other keys (unless `IdentitiesOnly`),
//!    then the identity files not offered through the agent. Each goes first
//!    with its certificates, if it has any in force: those the agent holds,
//!    `CertificateFile` and `<key>-cert.pub`. Only the certificates of the
//!    agent's other keys wait: until a file whose passphrase or PIN has to be
//!    asked for, or the end. A server gives few tries (`MaxAuthTries`, 6 by
//!    default): those certificates only take the ones that the host's keys
//!    and the password leave;
//! 3. keyboard-interactive, with the questions shown to the user;
//! 4. password.
//!
//! A method the server accepts only in part ("partial success") moves on to
//! the next one, which is how publickey + 2FA works.

use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use vaelik_ssh::Error;
use vaelik_ssh::client::{
    self as ssh, Agent, AgentIdentity, AgentRefused, Kbd, KeyError, Outcome, Session, SignFn,
};
use vaelik_ssh::russh::MethodKind;
use vaelik_ssh::russh::keys::ssh_key::public::KeyData;
use vaelik_ssh::russh::keys::{Certificate, PrivateKey, PublicKey};
use zeroize::Zeroizing;

use super::{Ctx, lock};
use crate::events::{Answer, Event, Failure, Prompt, Question, Stage, UnreadKey};
use crate::plan::Hop;

fn network(hop: &Hop) -> impl Fn(Error) -> Failure + '_ {
    move |e| Failure::network(hop.label.clone(), &e)
}

/// The method failed outright: try the next one.
fn rejected(outcome: &Outcome) -> bool {
    matches!(outcome, Outcome::Continue { partial: false, .. })
}

/// Logs in to `hop`, the `at.0`-th of `at.1` (for the stages it tells).
pub(super) async fn authenticate(
    s: &mut Session,
    hop: &Hop,
    ctx: &Ctx,
    at: (usize, usize),
) -> Result<(), Failure> {
    let user = hop.user.as_str();
    let mut methods = match s.auth_none(user).await.map_err(network(hop))? {
        Outcome::Success => return Ok(()),
        // It hung up without an answer.
        Outcome::Continue { methods, .. } if methods.is_empty() && s.is_closed() => {
            return Err(Failure::lost(hop.label.clone()));
        }
        Outcome::Continue { methods, .. } => methods,
    };
    // Why it failed, likely: a key's certificate that had run out, a
    // security key that did not sign, a key that could not be read.
    let mut why = Why::default();
    let failed = |methods: &[MethodKind], why: &Why, old_rsa| Failure::AuthFailed {
        label: hop.label.clone(),
        user: user.to_owned(),
        methods: methods.iter().map(|m| <&str>::from(m).to_owned()).collect(),
        expired_certificate: why.expired_for(methods),
        security_key: why.security_key,
        unread_key: why.unread.clone(),
        old_rsa,
    };
    let mut tried = Vec::new();
    loop {
        let next = [
            MethodKind::PublicKey,
            MethodKind::KeyboardInteractive,
            MethodKind::Password,
        ]
        .into_iter()
        .find(|m| methods.contains(m) && !tried.contains(m));
        let Some(method) = next else {
            return Err(failed(&methods, &why, s.may_want_sha1()));
        };
        tried.push(method);
        // What stands if a method has nothing to try.
        let unchanged = Outcome::Continue {
            methods: methods.clone(),
            partial: false,
        };
        let outcome = match method {
            MethodKind::PublicKey => public_keys(s, hop, ctx, unchanged, &mut why, at).await,
            MethodKind::KeyboardInteractive => {
                ctx.may_ask().await;
                keyboard_interactive(s, hop, ctx, unchanged).await
            }
            _ => password(s, hop, ctx, unchanged).await,
        };
        match outcome {
            Ok(Outcome::Success) => return Ok(()),
            // Hung up on after a rejection (`MaxAuthTries`): not the
            // network, and trying again would offer every key again.
            Ok(Outcome::Continue { .. }) | Err(Failure::Network { .. }) if s.gave_up() => {
                return Err(failed(&methods, &why, s.may_want_sha1()));
            }
            Ok(Outcome::Continue { methods: m, .. }) => methods = m,
            Err(failure) => return Err(failure),
        }
    }
}

/// What a failed login may have failed for.
#[derive(Default)]
pub(super) struct Why {
    pub(super) expired: Option<String>,
    /// The same of one that the agent holds, for a key that the host does
    /// not name.
    pub(super) expired_in_agent: Option<String>,
    pub(super) security_key: Option<crate::events::SecurityKeyProblem>,
    /// The first key that could not be read.
    pub(super) unread: Option<Box<UnreadKey>>,
}

impl Why {
    /// The certificate to speak of when a server that takes `methods` let
    /// nobody in. The agent's own are offered to every host: one of them is
    /// only likely to be missed where nothing but keys will do.
    pub(super) fn expired_for(&self, methods: &[MethodKind]) -> Option<String> {
        let only_keys = methods == [MethodKind::PublicKey];
        self.expired
            .clone()
            .or_else(|| self.expired_in_agent.clone().filter(|_| only_keys))
    }
}

/// One of the agent's keys, with how the agent holds it.
pub(super) struct Held {
    key: PublicKey,
    /// Alone.
    plain: bool,
    /// With each of its user certificates.
    certificates: Vec<Certificate>,
}

/// How long the agent has to say which keys it holds. Some ask the person to
/// open them first; one that is stuck does not stop the login, which goes on
/// with the files.
const AGENT_LISTS: Duration = Duration::from_secs(30);

/// The agent at `socket` and what it holds: neither, if it does not say
/// within `limit`.
pub(super) async fn agent_and_keys(socket: &Path, limit: Duration) -> (Option<Agent>, Vec<Held>) {
    let asked = async {
        let mut agent = Agent::connect(socket).await?;
        let identities = agent.identities().await?;
        anyhow::Ok((Some(agent), held_keys(identities)))
    };
    match tokio::time::timeout(limit, asked).await {
        Ok(Ok(found)) => found,
        _ => (None, Vec::new()),
    }
}

/// The agent's identities by key, in the order it has them.
pub(super) fn held_keys(identities: Vec<AgentIdentity>) -> Vec<Held> {
    let mut held: Vec<Held> = Vec::new();
    for identity in identities {
        let key = identity.public_key().into_owned();
        let known = held.iter().position(|h| h.key.key_data() == key.key_data());
        let at = known.unwrap_or_else(|| {
            held.push(Held {
                key,
                plain: false,
                certificates: Vec::new(),
            });
            held.len() - 1
        });
        match identity {
            AgentIdentity::PublicKey { .. } => held[at].plain = true,
            AgentIdentity::Certificate { certificate, .. } => {
                if certificate.cert_type().is_user() {
                    held[at].certificates.push(certificate);
                }
            }
        }
    }
    // One with a host's certificate and nothing else is no use here.
    held.retain(|h| h.plain || !h.certificates.is_empty());
    held
}

/// An identity to offer, and the one of the agent's that signs it.
pub(super) type Offer = (AgentIdentity, AgentIdentity);

/// A certificate in a file, and its path.
type InFile = (Certificate, PathBuf);

impl Held {
    /// Its certificates in force, those `in_files` too, and what to call one
    /// that ran out if there is none.
    fn certified(&self, in_files: Vec<InFile>) -> (Vec<Offer>, Option<String>) {
        let mut offers: Vec<Offer> = Vec::new();
        let mut ran_out = None;
        for cert in &self.certificates {
            if in_force(cert) {
                offers.push((cert.clone().into(), cert.clone().into()));
            } else {
                ran_out.get_or_insert_with(|| certificate_name(cert));
            }
        }
        // For one that is only in a file, the agent signs with the key.
        let signer: AgentIdentity = self
            .certificates
            .first()
            .filter(|_| !self.plain)
            .map_or_else(|| self.key.clone().into(), |c| c.clone().into());
        for (cert, path) in in_files {
            let known = offers.iter().any(
                |(o, _)| matches!(o, AgentIdentity::Certificate { certificate, .. } if *certificate == cert),
            );
            if !in_force(&cert) {
                ran_out.get_or_insert_with(|| path.display().to_string());
            } else if !known {
                offers.push((cert.into(), signer.clone()));
            }
        }
        // One in force makes up for those that are not.
        let ran_out = ran_out.filter(|_| offers.is_empty());
        (offers, ran_out)
    }

    /// The key without a certificate, if the agent has it so.
    fn alone(&self) -> Option<Offer> {
        let key = || AgentIdentity::from(self.key.clone());
        self.plain.then(|| (key(), key()))
    }
}

/// What is offered through the agent before the files, and what waits: the
/// keys that the host names, with their certificates in files, and `others`.
pub(super) fn agent_offers(
    named: Vec<(Held, Vec<InFile>)>,
    others: Vec<Held>,
    why: &mut Why,
) -> (Vec<Offer>, Vec<Offer>) {
    let (mut first, mut later) = (Vec::new(), Vec::new());
    for (held, in_files) in named {
        let (certificates, ran_out) = held.certified(in_files);
        why.expired = why.expired.take().or(ran_out);
        first.extend(certificates);
        first.extend(held.alone());
    }
    for held in others {
        let (certificates, ran_out) = held.certified(Vec::new());
        why.expired_in_agent = why.expired_in_agent.take().or(ran_out);
        first.extend(held.alone());
        later.extend(certificates);
    }
    (first, later)
}

/// The agent, and what the server has already refused through it.
#[derive(Default)]
struct Tried {
    agent: Option<Agent>,
    keys: Vec<PublicKey>,
    certificates: Vec<Certificate>,
    /// Those that the agent would not sign with.
    denied: Vec<PublicKey>,
}

/// How many times a server lets one fail, unless told otherwise
/// (`MaxAuthTries`): it hangs up on the last.
const TRIES: u32 = 6;

impl Tried {
    fn has(&self, key: &KeyData) -> bool {
        self.keys.iter().any(|k| k.key_data() == key)
    }

    /// The server has answered to this one.
    fn record(&mut self, offer: AgentIdentity) {
        match offer {
            AgentIdentity::PublicKey { key, .. } => self.keys.push(key),
            AgentIdentity::Certificate { certificate, .. } => self.certificates.push(certificate),
        }
    }

    /// Offers these in turn: what the server said to one that it did not
    /// reject, if there is one. With something to `keep` tries for, those
    /// that would use them up stay in `offers`.
    async fn offer(
        &mut self,
        s: &mut Session,
        hop: &Hop,
        ctx: &Ctx,
        offers: &mut VecDeque<Offer>,
        keep: u32,
        last: &mut Outcome,
    ) -> Result<Option<Outcome>, Failure> {
        while keep == 0 || s.failures() + 1 + keep <= TRIES {
            let Some((offer, signer)) = offers.pop_front() else {
                break;
            };
            let key = offer.public_key().into_owned();
            let known = matches!(&offer, AgentIdentity::Certificate { certificate, .. }
                if self.certificates.contains(certificate));
            if known || self.denied.iter().any(|d| d.key_data() == key.key_data()) {
                continue;
            }
            let Some(agent) = self.agent.as_mut().filter(|_| !s.is_closed()) else {
                break;
            };
            if !s.takes(&key).await.map_err(network(hop))? {
                continue;
            }
            let outcome = match s.auth_agent(&hop.user, agent, offer.clone(), &signer).await {
                Ok(outcome) => outcome,
                // Not this one (a denied confirmation, a locked agent): the
                // next may do.
                Err(Error::AgentRefused(AgentRefused::Refused(_))) => {
                    ctx.nobody_there();
                    self.denied.push(key);
                    continue;
                }
                // Its answer may still come: the files are next.
                Err(Error::AgentRefused(AgentRefused::Silent(_))) => {
                    ctx.nobody_there();
                    self.agent = None;
                    break;
                }
                Err(e) => return Err(network(hop)(e)),
            };
            self.record(offer);
            if !rejected(&outcome) {
                return Ok(Some(outcome));
            }
            *last = outcome;
        }
        Ok(None)
    }
}

async fn public_keys(
    s: &mut Session,
    hop: &Hop,
    ctx: &Ctx,
    mut last: Outcome,
    why: &mut Why,
    at: (usize, usize),
) -> Result<Outcome, Failure> {
    let user = hop.user.as_str();
    let files: Vec<(&Path, Option<PublicKey>)> = hop
        .identity_files
        .iter()
        .map(|p| {
            let public = if crate::enclave::reference(p).is_some() {
                crate::enclave::public(&lock(&ctx.vault), p)
                    .ok()
                    .and_then(|s| PublicKey::from_openssh(&s).ok())
            } else if crate::vault_keys::reference(p).is_some() {
                crate::vault_keys::public(&lock(&ctx.vault), p)
                    .ok()
                    .and_then(|s| PublicKey::from_openssh(&s).ok())
            } else {
                public_half(p)
            };
            (p.as_path(), public)
        })
        .collect();
    let explicit: Vec<(Certificate, PathBuf)> = hop
        .certificate_files
        .iter()
        .filter_map(|p| user_certificate(p))
        .collect();
    // The certificates in files for `key`, which `path` is the file of.
    let in_files = |key: &KeyData, path: Option<&Path>| -> Vec<(Certificate, PathBuf)> {
        let source = path.map(|path| {
            crate::vault_keys::source_path(&lock(&ctx.vault), path)
                .unwrap_or_else(|| path.to_owned())
        });
        explicit
            .iter()
            .cloned()
            .chain(source.and_then(|path| user_certificate(&with_suffix(&path, "-cert.pub"))))
            .filter(|(c, _)| c.public_key() == key)
            .collect()
    };
    let (agent, held) = match &hop.agent {
        Some(socket) => agent_and_keys(socket, AGENT_LISTS).await,
        None => (None, Vec::new()),
    };
    // One that is closed or locked has none until someone opens it. Nobody
    // was asked anything, though: where someone is there, it does not count.
    if hop.agent.is_some()
        && held.is_empty()
        && let Some(asked) = &ctx.unattended
    {
        asked.store(true, Ordering::Relaxed);
    }
    // The files of a key: none if the host does not name it.
    let files_of = |key: &PublicKey| {
        files
            .iter()
            .filter(|(_, p)| p.as_ref().is_some_and(|p| p.key_data() == key.key_data()))
            .map(|(path, _)| *path)
            .collect::<Vec<_>>()
    };
    let (mut named, mut others) = (Vec::new(), Vec::new());
    for held in held {
        let paths = files_of(&held.key);
        if paths
            .iter()
            .any(|path| crate::enclave::reference(path).is_some())
        {
            continue;
        }
        let key = held.key.key_data();
        if !paths.is_empty() || explicit.iter().any(|(c, _)| c.public_key() == key) {
            let mut certificates = in_files(key, None);
            certificates.extend(paths.into_iter().flat_map(|path| in_files(key, Some(path))));
            named.push((held, certificates));
        } else if !hop.identities_only {
            others.push(held);
        }
    }
    let (first, later) = agent_offers(named, others, why);
    let (mut first, mut later) = (VecDeque::from(first), VecDeque::from(later));
    let mut tried = Tried {
        agent,
        ..Tried::default()
    };
    if let Some(outcome) = tried.offer(s, hop, ctx, &mut first, 0, &mut last).await? {
        return Ok(outcome);
    }

    for (i, &(path, ref public)) in files.iter().enumerate() {
        if s.is_closed() {
            break;
        }
        // A listed Secure Enclave identity always uses its native signer,
        // even if an agent advertises the same public key. No file/password
        // fallback may turn a missing/cancelled hardware key into success.
        if let Some(id) = crate::enclave::reference(path) {
            let gate = ctx.security.gate();
            let epoch = gate.ticket().map_err(|_| Failure::Cancelled)?;
            let found = crate::enclave::descriptor(&lock(&ctx.vault), path);
            let d = match found {
                Ok(d) => d,
                // Deleted, as a key whose file is gone: there is nothing
                // to turn into a success.
                Err(crate::enclave::Error::Deleted) => continue,
                Err(crate::enclave::Error::Damaged) => return Err(damaged(hop)),
                // Not while this ran: it is a vault without secrets.
                Err(crate::enclave::Error::Locked) if gate.check(epoch).is_ok() => continue,
                Err(crate::enclave::Error::Locked) => return Err(Failure::Cancelled),
                Err(e) => return Err(Failure::Other(e.to_string())),
            };
            let public = d.public().map_err(|e| Failure::Other(e.to_string()))?;
            let label = lock(&ctx.vault)
                .secret(&id)
                .map_err(|e| Failure::Other(e.to_string()))?
                .info
                .label;
            let touch = Event::Stage {
                hop: at.0,
                hops: at.1,
                label,
                stage: Stage::TouchId,
            };
            let signer =
                crate::enclave::signer(Arc::clone(&ctx.enclave), d, Arc::clone(&gate), epoch);
            // Kept here: what comes back through the session is its words.
            let problem = Arc::new(Mutex::new(None));
            let said = Arc::clone(&problem);
            let here = ctx.clone();
            // Called if the server knows the key; if not, the next may do.
            let sign: SignFn = Arc::new(move |data: &[u8]| {
                let signed = if here.nobody_there() || !here.is_the_one() {
                    Err(crate::enclave::Error::Cancelled)
                } else {
                    here.sink.send(touch.clone());
                    signer(data)
                };
                signed.map_err(|e| {
                    *lock(&said) = Some(e.clone());
                    anyhow::Error::new(e)
                })
            });
            let signed = s.auth_signed(user, public, sign).await;
            let failed = lock(&problem).take();
            let outcome = signed.map_err(|e| match failed {
                Some(crate::enclave::Error::Cancelled | crate::enclave::Error::Locked) => {
                    Failure::Cancelled
                }
                Some(problem) => Failure::Other(problem.to_string()),
                None => Failure::Other(e.to_string()),
            })?;
            gate.check(epoch).map_err(|_| Failure::Cancelled)?;
            if !rejected(&outcome) {
                return Ok(outcome);
            }
            last = outcome;
            continue;
        }
        if public.as_ref().is_some_and(|p| tried.has(p.key_data())) {
            continue;
        }
        // Only the public half is here: the rest is the agent's.
        if crate::vault_keys::reference(path).is_none() && !has_private(path) {
            continue;
        }
        // Before its passphrase is asked for.
        if let Some(public) = public
            && !s.takes(public).await.map_err(network(hop))?
        {
            continue;
        }
        let read = load_alone(path, hop, ctx).await;
        // The same, of one that has nothing beside it to tell what it is.
        if public.is_none()
            && matches!(read, Err(NotLoaded::Encrypted))
            && says_rsa(path)
            && !s.takes_rsa().await.map_err(network(hop))?
        {
            continue;
        }
        let asks = match &read {
            Ok(key) => vaelik_fido::needs_pin(key),
            Err(e) => matches!(e, NotLoaded::Encrypted),
        };
        if asks && !later.is_empty() {
            // A try for each file that is left, with its certificates, and
            // for the password. One that will not be offered takes none.
            let is_rsa = |path: &Path, public: Option<&PublicKey>| {
                public.map_or_else(|| says_rsa(path), |key| key.algorithm().is_rsa())
            };
            let no_rsa = files[i..]
                .iter()
                .any(|&(path, ref public)| is_rsa(path, public.as_ref()))
                && !s.takes_rsa().await.map_err(network(hop))?;
            let keys: usize = files[i..]
                .iter()
                .map(|&(path, ref public)| match public {
                    public if no_rsa && is_rsa(path, public.as_ref()) => 0,
                    Some(key) if tried.has(key.key_data()) => 0,
                    Some(key) => 1 + in_files(key.key_data(), Some(path)).len(),
                    None if has_private(path) => 2,
                    None => 0,
                })
                .sum();
            let keep = u32::try_from(keys).unwrap_or(TRIES) + password_tries(&last);
            if let Some(outcome) = tried
                .offer(s, hop, ctx, &mut later, keep, &mut last)
                .await?
            {
                return Ok(outcome);
            }
            if s.is_closed() {
                break;
            }
        }
        let key = match load_key(s, path, hop, ctx, read).await? {
            Loaded::Key(key) => *key,
            Loaded::Skipped => continue,
            Loaded::Unread(unsupported, message) => {
                why.unread.get_or_insert_with(|| {
                    Box::new(UnreadKey {
                        path: path.display().to_string(),
                        unsupported,
                        message,
                    })
                });
                continue;
            }
        };
        let mut certificates = Vec::new();
        let mut ran_out = None;
        for (cert, cert_path) in in_files(key.public_key().key_data(), Some(path)) {
            if !in_force(&cert) {
                ran_out.get_or_insert_with(|| cert_path.display().to_string());
            } else if !certificates.contains(&cert) {
                certificates.push(cert);
            }
        }
        if certificates.is_empty() && why.expired.is_none() {
            why.expired = ran_out;
        }
        certificates.retain(|cert| !tried.certificates.contains(cert));
        if vaelik_fido::is_security_key(&key) {
            // As one that is not plugged in: the next may do.
            if ctx.nobody_there() {
                continue;
            }
            let key = Arc::new(key);
            let mut pin = None;
            let offers = certificates
                .into_iter()
                .map(AgentIdentity::from)
                .chain([key.public_key().clone().into()]);
            for offer in offers {
                if s.is_closed() {
                    break;
                }
                match security_key(s, hop, ctx, path, &key, offer.clone(), &mut pin, at).await? {
                    Ok(outcome) if !rejected(&outcome) => return Ok(outcome),
                    Ok(outcome) => {
                        tried.record(offer);
                        last = outcome;
                    }
                    Err(problem) => {
                        why.security_key = Some(problem);
                        break;
                    }
                }
            }
            continue;
        }
        if !s.takes(key.public_key()).await.map_err(network(hop))? {
            continue;
        }
        let key = Arc::new(key);
        for cert in certificates {
            let outcome = s
                .auth_cert(user, Arc::clone(&key), cert.clone())
                .await
                .map_err(network(hop))?;
            if !rejected(&outcome) {
                return Ok(outcome);
            }
            tried.record(cert.into());
            last = outcome;
            if s.is_closed() {
                return Ok(last);
            }
        }
        // The agent had it, and there was no `.pub` to tell.
        if tried.has(key.public_key().key_data()) {
            continue;
        }
        let outcome = s.auth_key(user, key).await.map_err(network(hop))?;
        if !rejected(&outcome) {
            return Ok(outcome);
        }
        last = outcome;
    }
    let keep = password_tries(&last);
    let outcome = tried
        .offer(s, hop, ctx, &mut later, keep, &mut last)
        .await?;
    Ok(outcome.unwrap_or(last))
}

/// The tries to keep for a password, if the server takes one: a saved one
/// may be out of date, and the first that is typed, wrong.
fn password_tries(last: &Outcome) -> u32 {
    let Outcome::Continue { methods, .. } = last else {
        return 0;
    };
    let asked = [MethodKind::KeyboardInteractive, MethodKind::Password];
    if asked.iter().any(|m| methods.contains(m)) {
        2
    } else {
        0
    }
}

/// `<key>.pub`, to match identity files with agent keys without
/// decrypting them. An identity file may also be the public half itself,
/// of a key that only the agent has.
fn public_half(private: &Path) -> Option<PublicKey> {
    PublicKey::read_openssh_file(with_suffix(private, ".pub"))
        .or_else(|_| PublicKey::read_openssh_file(private))
        .ok()
}

/// The private key at `path` says that it is an RSA one.
fn says_rsa(path: &Path) -> bool {
    std::fs::read_to_string(path)
        .map(Zeroizing::new)
        .is_ok_and(|text| vaelik_ssh::keyfile::says_rsa(&text))
}

/// There is a file, and it is not a public key's.
fn has_private(path: &Path) -> bool {
    path.is_file() && PublicKey::read_openssh_file(path).is_err()
}

pub(super) fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
    let mut path = path.as_os_str().to_owned();
    path.push(suffix);
    PathBuf::from(path)
}

/// A key of a security key, `offer`ed alone or with its certificate:
/// touched (with its PIN when it was made with `verify-required`), it signs.
/// Why it did not, if it did not. The PIN stays in `pin` for its next offer.
#[allow(clippy::too_many_arguments)]
async fn security_key(
    s: &mut Session,
    hop: &Hop,
    ctx: &Ctx,
    path: &Path,
    key: &Arc<PrivateKey>,
    offer: AgentIdentity,
    pin: &mut Option<Zeroizing<String>>,
    at: (usize, usize),
) -> Result<Result<Outcome, crate::events::SecurityKeyProblem>, Failure> {
    use crate::events::SecurityKeyProblem;
    for attempt in 0..3 {
        if vaelik_fido::needs_pin(key) && pin.is_none() {
            let prompt = Prompt::SecurityKeyPin {
                key: path.display().to_string(),
                retry: attempt > 0,
            };
            let Answer::Text(mut texts) = ctx.ask_for(s, hop, prompt).await? else {
                return Err(Failure::Cancelled);
            };
            *pin = texts.drain(..).next().filter(|p| !p.is_empty());
            if pin.is_none() {
                return Err(Failure::Cancelled);
            }
        }
        // The hop's place, with the key's file for a label.
        let touch = Event::Stage {
            hop: at.0,
            hops: at.1,
            label: path.display().to_string(),
            stage: Stage::TouchKey,
        };
        let (auth, signing_key, given) =
            (Arc::clone(&ctx.security_keys), Arc::clone(key), pin.clone());
        let problem = Arc::new(Mutex::new(None));
        let said = Arc::clone(&problem);
        let here = ctx.clone();
        // Called if the server knows the key. The person is told once there is
        // one to touch, and by the login that goes on for all.
        let sign: SignFn = Arc::new(move |data: &[u8]| {
            let failed = |e: vaelik_fido::FidoError| {
                *lock(&said) = Some(e.clone());
                anyhow::Error::new(e)
            };
            auth.ready().map_err(failed)?;
            if !here.is_the_one() {
                anyhow::bail!("another login has it touched");
            }
            here.sink.send(touch.clone());
            let pin = given.as_deref().map(String::as_str);
            vaelik_fido::sign(&*auth, &signing_key, data, pin).map_err(failed)
        });
        let signed = s.auth_signed(&hop.user, offer.clone(), sign).await;
        let failed = lock(&problem).take();
        match (signed, failed) {
            (Ok(outcome), _) => return Ok(Ok(outcome)),
            (Err(_), Some(vaelik_fido::FidoError::WrongPin)) => *pin = None,
            (Err(_), Some(e)) => return Ok(Err(SecurityKeyProblem::of(&e))),
            (Err(e), None) => return Err(network(hop)(e)),
        }
    }
    Ok(Err(SecurityKeyProblem::WrongPin))
}

/// A key the vault has and cannot give: said, instead of trying the next
/// one as if it had never been chosen.
fn damaged(hop: &Hop) -> Failure {
    Failure::Damaged {
        label: hop.label.clone(),
    }
}

/// Why a key was not read, and what that means for the login.
enum NotLoaded {
    Encrypted,
    WrongPassphrase,
    /// As ssh does with one it cannot read: the next one. What it uses that
    /// is not supported, if that is why, and the error.
    Unread(Option<String>, String),
    /// Not there any more.
    Skip,
    Stop(Failure),
}

/// Runs `work`, which takes long, off the threads of the network: they are
/// two, for every session.
async fn off_the_network<T: Send + 'static>(
    work: impl FnOnce() -> T + Send + 'static,
) -> Result<T, NotLoaded> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|e| NotLoaded::Unread(None, e.to_string()))
}

async fn load_material(
    path: &Path,
    hop: &Hop,
    ctx: &Ctx,
    phrase: Option<&str>,
) -> Result<PrivateKey, NotLoaded> {
    use crate::vault_keys::{DecodeError, Unavailable, open, text};
    let phrase = phrase.map(|p| Zeroizing::new(p.to_owned()));
    #[cfg(test)]
    let name = path.to_string_lossy().into_owned();
    if crate::vault_keys::reference(path).is_none() {
        let path = path.to_owned();
        let key = off_the_network(move || {
            #[cfg(test)]
            crate::vault_keys::slow::step(&name);
            ssh::load_key(&path, phrase.as_deref().map(String::as_str))
        });
        return key.await?.map_err(|e| match e {
            KeyError::Encrypted => NotLoaded::Encrypted,
            KeyError::WrongPassphrase => NotLoaded::WrongPassphrase,
            KeyError::Unsupported(what) => {
                let message = KeyError::Unsupported(what.clone()).to_string();
                NotLoaded::Unread(Some(what), message)
            }
            KeyError::Unreadable(why) => NotLoaded::Unread(None, why),
        });
    }
    let gate = ctx.security.gate();
    let cancelled = |_| NotLoaded::Stop(Failure::Cancelled);
    let ticket = gate.ticket().map_err(cancelled)?;
    // The vault only for its text.
    let text = text(&lock(&ctx.vault), path);
    let key = match text {
        Ok(text) => {
            off_the_network(move || {
                #[cfg(test)]
                crate::vault_keys::slow::step(&name);
                open(&text, phrase.as_deref().map(String::as_str))
            })
            .await?
        }
        Err(e) => Err(DecodeError::Unavailable(e)),
    };
    gate.check(ticket).map_err(cancelled)?;
    key.map_err(|e| match e {
        DecodeError::Encrypted => NotLoaded::Encrypted,
        DecodeError::WrongPassphrase => NotLoaded::WrongPassphrase,
        DecodeError::Unavailable(Unavailable::Damaged) => NotLoaded::Stop(damaged(hop)),
        // Deleted. Or locked, and yet the gate is open: a vault without
        // encryption keeps no keys.
        DecodeError::Unavailable(Unavailable::Missing | Unavailable::Locked) => NotLoaded::Skip,
    })
}
pub(super) fn phrase_binding(path: &Path, ctx: &Ctx) -> Option<String> {
    let public = if crate::vault_keys::reference(path).is_some() {
        crate::vault_keys::public(&lock(&ctx.vault), path).ok()?
    } else {
        let p = public_half(path)?;
        p.to_openssh().ok()?
    };
    Some(format!("key:{}", public.trim()))
}

/// How reading a key went.
enum Loaded {
    Key(Box<PrivateKey>),
    /// It is gone, its passphrase was not the right one, or the user would
    /// rather not (as ssh does on an empty passphrase).
    Skipped,
    /// As [`NotLoaded::Unread`].
    Unread(Option<String>, String),
}

/// Loads a key that nobody has to be asked about: without a passphrase, or
/// with one that is saved. If not, it is [`NotLoaded::Encrypted`].
async fn load_alone(path: &Path, hop: &Hop, ctx: &Ctx) -> Result<PrivateKey, NotLoaded> {
    let read = load_material(path, hop, ctx, None).await;
    if !matches!(read, Err(NotLoaded::Encrypted)) {
        return read;
    }
    let saved = phrase_binding(path, ctx)
        .and_then(|binding| ctx.saved(vaelik_vault::SecretKind::Passphrase, &binding));
    let Some(secret) = saved else {
        return read;
    };
    let opened = load_material(path, hop, ctx, Some(&secret)).await;
    opened.map_err(|e| match e {
        // The vault was locked meanwhile: that ends the login.
        NotLoaded::Stop(failure) => NotLoaded::Stop(failure),
        // The saved one is no longer right: it is asked for.
        _ => NotLoaded::Encrypted,
    })
}

/// The key at `path`, which was `read` with [`load_alone`]; if it could not
/// be so, asking for its passphrase up to three times.
async fn load_key(
    s: &mut Session,
    path: &Path,
    hop: &Hop,
    ctx: &Ctx,
    read: Result<PrivateKey, NotLoaded>,
) -> Result<Loaded, Failure> {
    let consent_epoch = ctx.security.gate().ticket().ok();
    match read {
        Ok(key) => return Ok(Loaded::Key(Box::new(key))),
        Err(NotLoaded::Encrypted) => {}
        Err(NotLoaded::Stop(failure)) => return Err(failure),
        Err(NotLoaded::Unread(what, message)) => return Ok(Loaded::Unread(what, message)),
        Err(NotLoaded::WrongPassphrase | NotLoaded::Skip) => return Ok(Loaded::Skipped),
    }
    let binding = phrase_binding(path, ctx);
    for attempt in 0..3 {
        let prompt = Prompt::Passphrase {
            key: path.display().to_string(),
            retry: attempt > 0,
        };
        let Some((texts, remember)) = ctx.ask_for(s, hop, prompt).await?.texts() else {
            return Ok(Loaded::Skipped);
        };
        let Some(phrase) = texts.first().filter(|p| !p.is_empty()) else {
            return Ok(Loaded::Skipped);
        };
        match load_material(path, hop, ctx, Some(phrase)).await {
            Ok(key) => {
                if remember && let Some(binding) = &binding {
                    ctx.remember(
                        consent_epoch,
                        vaelik_vault::SecretKind::Passphrase,
                        &path.display().to_string(),
                        binding,
                        phrase,
                    );
                }
                return Ok(Loaded::Key(Box::new(key)));
            }
            Err(NotLoaded::WrongPassphrase) => continue,
            Err(NotLoaded::Stop(failure)) => return Err(failure),
            Err(NotLoaded::Unread(what, message)) => return Ok(Loaded::Unread(what, message)),
            Err(NotLoaded::Encrypted | NotLoaded::Skip) => return Ok(Loaded::Skipped),
        }
    }
    Ok(Loaded::Skipped)
}

/// The user certificate in the file at `path`, and that path. Without the
/// comment, which is the file's: the agent's copy of it has none, and it is
/// the same one.
pub(super) fn user_certificate(path: &Path) -> Option<(Certificate, PathBuf)> {
    let mut cert = vaelik_ssh::russh::keys::load_openssh_certificate(path).ok()?;
    cert.set_comment("");
    cert.cert_type().is_user().then(|| (cert, path.to_owned()))
}

/// What to call a certificate that is in no file: what its authority named
/// it (`ssh-keygen -I`), or its serial number.
fn certificate_name(cert: &Certificate) -> String {
    match cert.key_id() {
        "" => format!("#{}", cert.serial()),
        name => name.to_owned(),
    }
}

/// Valid now: after its start and before its end.
fn in_force(cert: &Certificate) -> bool {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    cert.valid_after() <= now && now < cert.valid_before()
}

pub(super) fn kbd_password_binding(
    hop: &Hop,
    fingerprint: &str,
    name: &str,
    instructions: &str,
    prompts: &[(String, bool)],
) -> Option<String> {
    if fingerprint.is_empty()
        || prompts.len() != 1
        || prompts[0].1
        || !prompts[0]
            .0
            .trim()
            .trim_end_matches(':')
            .trim()
            .eq_ignore_ascii_case("password")
    {
        return None;
    }
    Some(format!(
        "ssh-kbd-password:{}",
        serde_json::to_string(&(
            hop.address.to_lowercase(),
            hop.port,
            &hop.user,
            fingerprint,
            name,
            instructions,
            &prompts[0].0
        ))
        .ok()?
    ))
}
async fn keyboard_interactive(
    s: &mut Session,
    hop: &Hop,
    ctx: &Ctx,
    mut last: Outcome,
) -> Result<Outcome, Failure> {
    let user = hop.user.as_str();
    let consent_epoch = ctx.security.gate().ticket().ok();
    let fingerprint = s.info().host_key_fingerprint;
    let mut automatic = std::collections::HashSet::new();
    for attempt in 0..3 {
        let mut step = s.kbd_start(user).await.map_err(network(hop))?;
        let mut rounds = 0;
        let mut candidate: Option<(String, Zeroizing<String>)> = None;
        let outcome = loop {
            match step {
                Kbd::Done(outcome) => break outcome,
                Kbd::Questions {
                    name,
                    instructions,
                    prompts,
                } => {
                    rounds += 1;
                    if rounds > 10 {
                        return Err(Failure::Other("keyboard-interactive never ends".into()));
                    }
                    let mut by_hand = false;
                    // Servers may send a round with nothing to ask.
                    let answers: Vec<Zeroizing<String>> = if prompts.is_empty() {
                        Vec::new()
                    } else {
                        let binding =
                            kbd_password_binding(hop, &fingerprint, &name, &instructions, &prompts);
                        let saved = binding
                            .as_deref()
                            .filter(|b| automatic.insert((*b).to_owned()))
                            .and_then(|b| ctx.saved(vaelik_vault::SecretKind::Password, b));
                        if let Some(secret) = saved {
                            vec![secret]
                        } else {
                            let prompt = Prompt::KeyboardInteractive {
                                user: user.into(),
                                host: hop.address.clone(),
                                name,
                                instructions,
                                questions: prompts
                                    .into_iter()
                                    .map(|(text, echo)| Question { text, echo })
                                    .collect(),
                                retry: attempt > 0,
                                old_rsa: s.may_want_sha1(),
                            };
                            by_hand = true;
                            let answer = ctx.ask_for(s, hop, prompt).await?;
                            let Some((texts, remember)) = answer.texts() else {
                                return Err(Failure::Cancelled);
                            };
                            if let Some(binding) = binding {
                                candidate = if remember {
                                    texts
                                        .first()
                                        .filter(|p| !p.is_empty())
                                        .map(|v| (binding, v.clone()))
                                } else {
                                    None
                                };
                            }
                            texts
                        }
                    };
                    let answers = answers.iter().map(|a| a.as_str().to_owned()).collect();
                    let next = s.kbd_respond(answers).await;
                    // Nothing reads the connection while the question is on
                    // screen: that the server hung up meanwhile, as in
                    // `ask_for`, is only known now.
                    let unanswered = match &next {
                        Ok(Kbd::Done(Outcome::Continue { methods, .. })) => methods.is_empty(),
                        Ok(_) => false,
                        Err(_) => true,
                    };
                    if by_hand && unanswered && s.went_silently() {
                        s.forget_attempts();
                        return Err(Failure::lost(hop.label.clone()));
                    }
                    step = next.map_err(network(hop))?;
                }
            }
        };
        if !rejected(&outcome) {
            if let Some((binding, value)) = candidate {
                ctx.remember(
                    consent_epoch,
                    vaelik_vault::SecretKind::Password,
                    &format!("{}@{}:{}", user, hop.address, hop.port),
                    &binding,
                    &value,
                );
            }
            return Ok(outcome);
        }
        // One that asked nothing will not the next time: sshd without PAM
        // lists the method all the same, and counts each try.
        let again = rounds > 0
            && matches!(&outcome, Outcome::Continue { methods, .. }
                if methods.contains(&MethodKind::KeyboardInteractive));
        last = outcome;
        if !again {
            break;
        }
    }
    Ok(last)
}

async fn password(
    s: &mut Session,
    hop: &Hop,
    ctx: &Ctx,
    mut last: Outcome,
) -> Result<Outcome, Failure> {
    let user = hop.user.as_str();
    let consent_epoch = ctx.security.gate().ticket().ok();
    let fingerprint = s.info().host_key_fingerprint;
    let binding = format!(
        "ssh-password:{}",
        serde_json::to_string(&(hop.address.to_lowercase(), hop.port, user, &fingerprint))
            .unwrap_or_default()
    );
    if !fingerprint.is_empty()
        && let Some(saved) = ctx.saved(vaelik_vault::SecretKind::Password, &binding)
    {
        let outcome = s.auth_password(user, &saved).await.map_err(network(hop))?;
        if !rejected(&outcome) {
            return Ok(outcome);
        }
        last = outcome;
    }
    for attempt in 0..3 {
        // Hung up on after the last one: there is nothing to ask for.
        if s.is_closed() {
            break;
        }
        let prompt = Prompt::Password {
            user: user.to_owned(),
            host: hop.address.clone(),
            retry: attempt > 0,
            old_rsa: s.may_want_sha1(),
        };
        let Some((texts, remember)) = ctx.ask_for(s, hop, prompt).await?.texts() else {
            return Err(Failure::Cancelled);
        };
        let password = texts.first().map_or("", |p| p.as_str());
        let outcome = s
            .auth_password(user, password)
            .await
            .map_err(network(hop))?;
        if !rejected(&outcome) {
            if remember && !fingerprint.is_empty() && !password.is_empty() {
                ctx.remember(
                    consent_epoch,
                    vaelik_vault::SecretKind::Password,
                    &format!("{}@{}:{}", user, hop.address, hop.port),
                    &binding,
                    password,
                );
            }
            return Ok(outcome);
        }
        last = outcome;
    }
    Ok(last)
}
