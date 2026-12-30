//! Running a [`Plan`]: hop by hop, trusting host keys by policy and
//! authenticating the way OpenSSH does, asking the user when needed.
//!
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
use std::future::pending;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use openward_ssh::client::{
    self as ssh, Agent, AgentIdentity, AgentRefused, BannerHook, Hop as Transport, HostKeyHook,
    HostKeyQuery, Kbd, KeyError, Options, Outcome, Session, SignFn, Target, UntrustedHost,
};
use openward_ssh::known_hosts::{KnownHosts, Unknown, Verdict};
use openward_ssh::proxy::ProxyAuthRequired;
use openward_ssh::russh::MethodKind;
use openward_ssh::russh::keys::ssh_key::public::KeyData;
use openward_ssh::russh::keys::{
    Certificate, HashAlg, PrivateKey, PublicKey, PublicKeyOrCertificate,
};
use openward_vault::proto::{Data, HostKeyPolicy, ItemId};
use openward_vault::{Doubt, Vault};
use tokio::sync::{Notify, watch};
use zeroize::Zeroizing;

use crate::events::{
    Answer, ChangedKey, Event, EventSink, Failure, KeySource, NetCause, PreviousKey, Prompt,
    Prompts, Question, Stage, UnreadKey,
};
use crate::known;
use crate::live::{Live, Registry};
use crate::local::Local;
use crate::login::{self, Logins};
use crate::plan::{Hop, Plan};
use crate::system;
use crate::tunnels::Tunnels;

/// Everything a connection needs from the app.
#[derive(Clone)]
pub(crate) struct Ctx {
    pub vault: Arc<Mutex<Vault>>,
    pub security: Arc<crate::security::VaultSession>,
    pub local: Local,
    /// What talks to security keys: the one plugged in.
    pub security_keys: Arc<dyn openward_fido::Authenticator>,
    pub enclave: Arc<dyn crate::enclave::Backend>,
    pub prompts: Arc<Prompts>,
    pub sink: Arc<dyn EventSink>,
    /// Connections that are up, to share.
    pub live: Arc<Registry>,
    /// Those that are logging in.
    pub logins: Arc<Logins>,
    /// The one of them this is for: it asks those who wait for it.
    pub login: Option<u64>,
    pub tunnels: Arc<Tunnels>,
    /// The queue, to tell of the connections that are back.
    pub transfers: openward_sftp::Transfers,
    pub runtime: tokio::runtime::Handle,
    /// Set for a connection made with nobody there: its questions get no
    /// answer, no key asks for a touch, and this tells that one would have.
    pub unattended: Option<Arc<AtomicBool>>,
    /// How far the try that is going on got.
    pub progress: Arc<Progress>,
    /// Told when someone wants the next try now.
    pub hurry: Arc<Notify>,
}

/// How far a try to connect got: what decides whether another can be made
/// for hours with nobody there.
#[derive(Default)]
pub(crate) struct Progress {
    /// The last server it got to was asked to let it in.
    logged_in: AtomicBool,
    /// Someone was asked something, or to touch a key.
    asked: AtomicBool,
    /// From when on, if it lasts, the connection that came up was one that
    /// works.
    works_from: Mutex<Option<Instant>>,
}

/// How a try to connect went.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct Got {
    /// A server was asked to let it in, or a person something.
    pub noticed: bool,
    /// It was up for longer than a server that never answered would be.
    pub worked: bool,
}

impl Progress {
    /// It is connected, over a connection checked every `keepalive`.
    pub fn connected(&self, keepalive: Option<Duration>) {
        *lock(&self.works_from) = Some(Instant::now() + works_after(keepalive));
    }

    /// The login it waited for, made by another, went like this.
    pub fn went(&self, got: Got) {
        self.logged_in.store(got.noticed, Ordering::Relaxed);
    }

    /// How the try that ended went, to start with the next one.
    pub fn take(&self) -> Got {
        let logged_in = self.logged_in.swap(false, Ordering::Relaxed);
        let asked = self.asked.swap(false, Ordering::Relaxed);
        let works_from = lock(&self.works_from).take();
        Got {
            noticed: logged_in || asked,
            worked: works_from.is_some_and(|at| at <= Instant::now()),
        }
    }
}

/// How long a connection checked every `keepalive` has to last to be one
/// that works: more than one that went silent as it came up. A terminal and
/// the file browser give up on that one at [`crate::alive::Timing`]'s
/// `lost_after`; a tunnel with its own is not watched, and there russh does,
/// after three keepalives without an answer.
fn works_after(keepalive: Option<Duration>) -> Duration {
    let silent = crate::alive::Timing::from_keepalive(keepalive)
        .map(|t| t.lost_after.max(t.every * 4))
        .unwrap_or_default();
    silent + Duration::from_secs(10)
}

impl Ctx {
    fn saved(&self, kind: openward_vault::SecretKind, binding: &str) -> Option<Zeroizing<String>> {
        let gate = self.security.gate();
        let _permission = gate.read().ok()?;
        lock(&self.vault)
            .find_secret(kind, binding)
            .ok()
            .flatten()
            .map(|s| s.value)
    }
    fn remember(
        &self,
        epoch: Option<u64>,
        kind: openward_vault::SecretKind,
        label: &str,
        binding: &str,
        value: &str,
    ) {
        let gate = self.security.gate();
        if let Ok(permission) = gate.read()
            && Some(permission.epoch()) == epoch
        {
            let _ = lock(&self.vault).save_secret(kind, label, binding, value);
        }
    }
    /// Tells the system of each saved host of a new connection (the jumps
    /// too) and stores it where it changed, in the background: from the
    /// banner, and from `/etc/os-release` where the host asks for it.
    pub fn learn_systems(&self, plan: &Plan, live: &Arc<crate::live::Live>) {
        let plan = plan.clone();
        let live = Arc::clone(live);
        let vault = Arc::clone(&self.vault);
        let sink = Arc::clone(&self.sink);
        self.runtime.spawn(async move {
            let learned = learn_systems(&vault, &plan, &live).await;
            if learned.changed {
                sink.send(Event::HostsChanged {
                    unknown: learned.unknown,
                });
            }
        });
    }

    /// Opens on a new connection the tunnels of its host that open on
    /// connect, and those that were coming back. Nobody waits for them.
    pub fn autostart(&self, plan: &Plan, live: &Arc<crate::live::Live>) {
        let Some(host) = plan.hops.last().and_then(|h| h.host) else {
            return;
        };
        self.tunnels.wake(host);
        let forwards: Vec<_> = lock(&self.vault)
            .port_forwards()
            .into_iter()
            .filter(|(_, f)| f.host == host && f.autostarts())
            .map(|(id, f)| (id, f.clone()))
            .collect();
        if !forwards.is_empty() {
            self.tunnels.autostart(live, forwards);
        }
    }
}

/// What telling the systems of a connection changed.
pub(crate) struct Learned {
    /// Something was stored.
    pub changed: bool,
    /// Saved hosts that were just found not to tell their system, and that
    /// do not read `/etc/os-release`: the app can offer to.
    pub unknown: Vec<ItemId>,
}

/// Tells the system of each saved host of `live` (the jumps too) and stores
/// it where it changed.
pub(crate) async fn learn_systems(
    vault: &Mutex<Vault>,
    plan: &Plan,
    live: &crate::live::Live,
) -> Learned {
    let mut learned = Learned {
        changed: false,
        unknown: Vec::new(),
    };
    let hops = plan
        .hops
        .iter()
        .zip(live.sessions())
        .filter_map(|(hop, s)| Some((hop.host?, hop.read_os_release, s)));
    for (host, read, session) in hops {
        let mut told = system::from_banner(&session.info().server_id);
        if read && told.code != "win" {
            let out = tokio::time::timeout(
                system::OS_RELEASE_WITHIN,
                session.exec_short(system::OS_RELEASE),
            )
            .await;
            if let Some(s) = out
                .ok()
                .and_then(Result::ok)
                .and_then(|out| system::from_os_release(&out.text()))
            {
                told = s;
            }
        }
        let mut vault = lock(vault);
        let Ok(h) = vault.host(host) else { continue };
        if let Some(system) = system::learned(h.system.as_ref(), told) {
            let unknown = system.code == system::UNKNOWN && !read;
            let mut h = h.clone();
            h.system = Some(system);
            let rev = vault.get(host).map_or(0, |item| item.rev);
            if vault.update(host, rev, Data::Host(h)).is_ok() {
                learned.changed = true;
                if unknown {
                    learned.unknown.push(host);
                }
            }
        }
    }
    learned
}

impl Ctx {
    /// Whether nobody is there for what the login is about to ask, which it
    /// takes note of.
    fn nobody_there(&self) -> bool {
        let asked = self.unattended.as_deref().unwrap_or(&self.progress.asked);
        asked.store(true, Ordering::Relaxed);
        self.unattended.is_some()
    }

    async fn ask(&self, prompt: Prompt) -> Answer {
        if self.nobody_there() {
            return Answer::Cancel;
        }
        match self.login {
            Some(login) => self.logins.ask(login, prompt).await,
            None => {
                self.prompts
                    .ask_permitted(&self.sink, prompt, &self.security.gate())
                    .await
            }
        }
    }

    /// Whether this login is the one to have a key touched: false when the
    /// others wait for another, and this one is over.
    fn is_the_one(&self) -> bool {
        self.login.is_none_or(|login| self.logins.asks(login))
    }

    /// Before a step that may be a question in itself (a server sends the
    /// code to a telephone as it starts): only one login goes on.
    async fn may_ask(&self) {
        if self.login.is_some_and(|login| !self.logins.may_ask(login)) {
            pending().await
        }
    }

    /// Asks something to log in to `hop` over `s`, which waits meanwhile. A
    /// server that hung up by the time of the answer (a login has a time
    /// limit) turned nothing down: it is one to try again.
    async fn ask_for(&self, s: &mut Session, hop: &Hop, prompt: Prompt) -> Result<Answer, Failure> {
        // Without a passphrase it goes on, with the next key.
        let goes_on = matches!(prompt, Prompt::Passphrase { .. });
        let answer = self.ask(prompt).await;
        if s.is_closed() && (goes_on || !matches!(answer, Answer::Cancel)) {
            s.forget_attempts();
            return Err(Failure::lost(hop.label.clone()));
        }
        Ok(answer)
    }

    pub fn stage(&self, plan: &Plan, hop: usize, stage: Stage) {
        self.sink.send(Event::Stage {
            hop,
            hops: plan.hops.len(),
            label: plan.hops[hop].label.clone(),
            stage,
        });
    }

    /// The vault's trusted keys, and `~/.ssh/known_hosts`.
    /// OpenWard's trusted keys, and OpenSSH's in `files`.
    fn known_hosts(&self, hop: &Hop) -> Result<KnownTexts, Failure> {
        known_hosts(&self.vault, &self.security, hop)
    }

    /// A live connection made with this plan's security profile and still
    /// trusted by all of the plan's current host-key sources.
    pub fn reusable(&self, plan: &Plan) -> Option<Arc<Live>> {
        reusable(plan, &self.live, &self.vault, &self.security)
    }

    /// The live connections by this plan that are for `what`.
    fn usable(&self, plan: &Plan, what: For) -> impl Iterator<Item = Arc<Live>> {
        (self.live)
            .find(plan, move |live| {
                reusable_live(plan, live, &self.vault, &self.security)
            })
            .filter(move |live| match what {
                For::Pane => live.is_shared() && live.has_room(),
                For::Session => live.has_room(),
                For::Tunnel => true,
            })
    }

    /// Until a connection by this plan that is for `what` comes up, of those
    /// `seen` hears of.
    pub async fn comes_up(&self, seen: &mut watch::Receiver<u64>, plan: &Plan, what: For) {
        while seen.changed().await.is_ok() {
            if self.usable(plan, what).next().is_some() {
                return;
            }
        }
        pending().await
    }
}

/// What a connection is wanted for: what decides which of those that are up
/// will do.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum For {
    /// A terminal: one of its own, unless logging in asks the person.
    Pane,
    /// A shell that is to log in again only if it has to, or the file browser.
    Session,
    /// A tunnel, which opens no session: a server that lets no more of those
    /// in still lets it.
    Tunnel,
}

/// A connection by `plan` for `what`: one that is up, the one a login that is
/// going on for everyone makes, or its own. And whether it is new, and this is
/// who it was made for.
pub(crate) async fn over(plan: &Plan, ctx: &Ctx, what: For) -> Result<(Arc<Live>, bool), Failure> {
    loop {
        // Read before looking: one that comes up later is looked for again.
        let seen = ctx.live.added();
        if !ctx.logins.are_apart(plan) || what == For::Tunnel {
            for live in ctx.usable(plan, what) {
                // Nothing may have noticed yet that it is gone, or be going
                // to, if the host is not checked on.
                if still_there(plan, ctx, &live).await {
                    return Ok((live, false));
                }
            }
        }
        if let Some(made) = login::log_in(plan, ctx, seen).await? {
            return Ok(made);
        }
    }
}

/// Whether the server of `live` answers, telling that it is being asked if it
/// takes its time to.
async fn still_there(plan: &Plan, ctx: &Ctx, live: &Live) -> bool {
    let answers = pin!(live.answers());
    let slow = async {
        tokio::time::sleep(Duration::from_millis(300)).await;
        ctx.stage(plan, 0, Stage::Connecting);
        pending().await
    };
    tokio::select! {
        biased;
        answered = answers => answered == Some(true),
        never = slow => never,
    }
}

fn known_hosts(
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
fn server_key_is_trusted(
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
fn read_known_files(files: &[PathBuf]) -> Result<String, String> {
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
enum KeyRefusal {
    Query(Box<HostKeyQuery>),
    Changed(Box<HostKeyQuery>, Vec<PreviousKey>),
    /// What is known by now could not be read.
    Unread(String),
    Save(String),
}

/// Revalidate under the vault's operation lock, after any user prompt.
/// Learning is not rotation: a stale Unknown snapshot may never replace
/// a key saved by another connection while this one was asking.
fn learn_key(vault: &mut Vault, openssh: &str, mut query: HostKeyQuery) -> Result<(), KeyRefusal> {
    use openward_ssh::russh::keys::PublicKeyOrCertificate;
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
struct KnownTexts {
    openward: String,
    openssh: String,
    local_pins: String,
    /// The vault has rows that do not open: any could be a host key, its
    /// change or its revocation.
    in_doubt: bool,
}

impl KnownTexts {
    fn of(vault: &Vault, openssh: String) -> Self {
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
            openward: vault.known_hosts_text(),
            openssh,
            local_pins,
            in_doubt: vault.host_keys_in_doubt().is_some(),
        }
    }

    fn known(&self) -> KnownHosts {
        KnownHosts::parse(&self.all(), Unknown::Reject)
            .with_local_pins(&self.local_pins)
            .in_doubt(self.in_doubt)
    }
    fn all(&self) -> String {
        format!("{}\n{}", self.openward, self.openssh)
    }

    /// What was trusted for `host:port` with the algorithm of `key`, and
    /// where it is written.
    fn previous(&self, host: &str, port: u16, key: &PublicKey) -> Vec<PreviousKey> {
        let mut out = Vec::new();
        for (text, source) in [
            (&self.openward, KeySource::OpenWard),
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

pub(crate) fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// Authenticated sessions, jumps first; they must live as long as the last.
pub(crate) async fn run(plan: &Plan, ctx: &Ctx) -> Result<Vec<Session>, Failure> {
    ssh_hops(plan, ctx, plan.hops.len()).await
}

/// A Telnet plan's connection: its jumps by SSH, then the target's plain
/// stream, out of the last jump or the way the plan says. The sessions
/// must live as long as the stream.
pub(crate) async fn telnet(
    plan: &Plan,
    ctx: &Ctx,
) -> Result<(Vec<Session>, openward_ssh::client::Stream), Failure> {
    let last = plan.hops.len() - 1;
    let sessions = ssh_hops(plan, ctx, last).await?;
    ctx.progress.logged_in.store(false, Ordering::Relaxed);
    ctx.stage(plan, last, Stage::Connecting);
    let hop = &plan.hops[last];
    let target = Target::new(&hop.address, hop.port);
    let mut proxy = hop.proxy.clone();
    let mut asked = 0;
    loop {
        let transport = match (sessions.last(), &hop.proxy_command, &proxy) {
            (Some(previous), _, _) => Transport::Via(previous),
            (None, Some(command), _) => Transport::ProxyCommand(command.clone()),
            (None, None, Some(p)) => Transport::Proxy(p.clone()),
            (None, None, None) => Transport::Tcp,
        };
        match openward_ssh::client::open_stream(&target, transport, hop.connect_timeout).await {
            Ok(stream) => return Ok((sessions, stream)),
            Err(e) if e.downcast_ref::<ProxyAuthRequired>().is_some() && asked < 3 => {
                let p = proxy.as_mut().expect("only a proxy asks");
                proxy_login(p, ctx, asked > 0).await?;
                asked += 1;
            }
            Err(e) => return Err(Failure::network(hop.label.clone(), &e)),
        }
    }
}

/// The first `count` hops of `plan`, by SSH.
async fn ssh_hops(plan: &Plan, ctx: &Ctx, count: usize) -> Result<Vec<Session>, Failure> {
    let mut sessions: Vec<Session> = Vec::with_capacity(count);
    for (i, hop) in plan.hops.iter().take(count).enumerate() {
        // The jumps before it let it in without asking anyone: what counts
        // is whether this one is reached.
        ctx.progress.logged_in.store(false, Ordering::Relaxed);
        ctx.stage(plan, i, Stage::Connecting);
        let texts = ctx.known_hosts(hop)?;
        let known = texts.all();
        let refused = Arc::new(Mutex::new(None));
        // Here until this hop is open, or given up on.
        let (opener, here) = watch::channel(());
        let last = i + 1 == count;
        let opts = Options {
            user: hop.user.clone(),
            known_hosts: Arc::new(Mutex::new(texts.known())),
            host_certificates: known.contains("@cert-authority"),
            legacy_host_keys: hop.legacy_host_keys,
            connect_timeout: hop.connect_timeout,
            keepalive: hop.keepalive,
            agent_forward: if last && plan.agent_forward {
                hop.agent.clone()
            } else {
                None
            },
            on_untrusted: Some(host_key_hook(hop, ctx, Arc::clone(&refused), here)),
            on_banner: Some(banner_hook(hop, ctx)),
        };
        let target = Target::new(&hop.address, hop.port);
        let mut proxy = hop.proxy.clone();
        let mut asked = 0;
        let mut session = loop {
            let transport = match (sessions.last(), &hop.proxy_command, &proxy) {
                (Some(previous), _, _) => Transport::Via(previous),
                (None, Some(command), _) => Transport::ProxyCommand(command.clone()),
                (None, None, Some(p)) => Transport::Proxy(p.clone()),
                (None, None, None) => Transport::Tcp,
            };
            match ssh::open(&target, transport, &opts).await {
                Ok(session) => break session,
                Err(e) if e.downcast_ref::<ProxyAuthRequired>().is_some() && asked < 3 => {
                    let p = proxy.as_mut().expect("only a proxy asks");
                    proxy_login(p, ctx, asked > 0).await?;
                    asked += 1;
                }
                Err(e) => return Err(open_failure(hop, &e, &refused, &texts)),
            }
        };
        drop(opener);
        ctx.progress.logged_in.store(true, Ordering::Relaxed);
        ctx.stage(plan, i, Stage::Authenticating);
        authenticate(&mut session, hop, ctx, (i, plan.hops.len())).await?;
        sessions.push(session);
    }
    Ok(sessions)
}

/// Passes on what the hop's server says before it lets anyone in.
fn banner_hook(hop: &Hop, ctx: &Ctx) -> BannerHook {
    let (sink, label) = (Arc::clone(&ctx.sink), hop.label.clone());
    Arc::new(move |text| {
        sink.send(Event::Banner {
            label: label.clone(),
            text,
        });
    })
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
/// (OPENWARD_PATCH.md). `here` closes then too, and takes the question back by
/// itself.
fn host_key_hook(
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

/// Asks for the proxy's password (and its user, if none is set) into `p`.
async fn proxy_login(
    p: &mut openward_ssh::proxy::Proxy,
    ctx: &Ctx,
    retry: bool,
) -> Result<(), Failure> {
    let prompt = Prompt::ProxyLogin {
        proxy: p.address(),
        user: p.user.clone().unwrap_or_default(),
        retry,
    };
    let Answer::Text(texts) = ctx.ask(prompt).await else {
        return Err(Failure::Cancelled);
    };
    let mut texts = texts.into_iter();
    if p.user.as_deref().is_none_or(str::is_empty) {
        p.user = texts.next().map(|u| u.as_str().to_owned());
    }
    p.password = texts.next();
    Ok(())
}

fn open_failure(
    hop: &Hop,
    error: &anyhow::Error,
    refused: &Mutex<Option<KeyRefusal>>,
    texts: &KnownTexts,
) -> Failure {
    let label = hop.label.clone();
    let Some(UntrustedHost(verdict)) = error.downcast_ref::<UntrustedHost>() else {
        return Failure::network(label, error);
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

fn network(hop: &Hop) -> impl Fn(anyhow::Error) -> Failure + '_ {
    move |e| Failure::network(hop.label.clone(), &e)
}

/// The method failed outright: try the next one.
fn rejected(outcome: &Outcome) -> bool {
    matches!(outcome, Outcome::Continue { partial: false, .. })
}

/// Logs in to `hop`, the `at.0`-th of `at.1` (for the stages it tells).
async fn authenticate(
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
struct Why {
    expired: Option<String>,
    /// The same of one that the agent holds, for a key that the host does
    /// not name.
    expired_in_agent: Option<String>,
    security_key: Option<crate::events::SecurityKeyProblem>,
    /// The first key that could not be read.
    unread: Option<Box<UnreadKey>>,
}

impl Why {
    /// The certificate to speak of when a server that takes `methods` let
    /// nobody in. The agent's own are offered to every host: one of them is
    /// only likely to be missed where nothing but keys will do.
    fn expired_for(&self, methods: &[MethodKind]) -> Option<String> {
        let only_keys = methods == [MethodKind::PublicKey];
        self.expired
            .clone()
            .or_else(|| self.expired_in_agent.clone().filter(|_| only_keys))
    }
}

/// One of the agent's keys, with how the agent holds it.
struct Held {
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
async fn agent_and_keys(socket: &Path, limit: Duration) -> (Option<Agent>, Vec<Held>) {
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
fn held_keys(identities: Vec<AgentIdentity>) -> Vec<Held> {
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
type Offer = (AgentIdentity, AgentIdentity);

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
fn agent_offers(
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
                Err(e) => match e.downcast_ref::<AgentRefused>() {
                    // Not this one (a denied confirmation, a locked agent):
                    // the next may do.
                    Some(AgentRefused::Refused(_)) => {
                        ctx.nobody_there();
                        self.denied.push(key);
                        continue;
                    }
                    // Its answer may still come: the files are next.
                    Some(AgentRefused::Silent(_)) => {
                        ctx.nobody_there();
                        self.agent = None;
                        break;
                    }
                    None => return Err(network(hop)(e)),
                },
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
            let here = ctx.clone();
            // Called if the server knows the key; if not, the next may do.
            let sign: SignFn = Arc::new(move |data: &[u8]| {
                if here.nobody_there() || !here.is_the_one() {
                    return Err(crate::enclave::Error::Cancelled.into());
                }
                here.sink.send(touch.clone());
                signer(data)
            });
            let outcome =
                s.auth_signed(user, public, sign).await.map_err(|e| match e
                    .downcast_ref::<crate::enclave::Error>()
                {
                    Some(crate::enclave::Error::Cancelled | crate::enclave::Error::Locked) => {
                        Failure::Cancelled
                    }
                    _ => Failure::Other(e.to_string()),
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
            Ok(key) => openward_fido::needs_pin(key),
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
        if openward_fido::is_security_key(&key) {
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
        .is_ok_and(|text| openward_ssh::keyfile::says_rsa(&text))
}

/// There is a file, and it is not a public key's.
fn has_private(path: &Path) -> bool {
    path.is_file() && PublicKey::read_openssh_file(path).is_err()
}

fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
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
        if openward_fido::needs_pin(key) && pin.is_none() {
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
            let failed = |e: openward_fido::FidoError| {
                *lock(&said) = Some(e.clone());
                anyhow::Error::new(e)
            };
            auth.ready().map_err(failed)?;
            if !here.is_the_one() {
                anyhow::bail!("another login has it touched");
            }
            here.sink.send(touch.clone());
            let pin = given.as_deref().map(String::as_str);
            openward_fido::sign(&*auth, &signing_key, data, pin).map_err(failed)
        });
        let signed = s.auth_signed(&hop.user, offer.clone(), sign).await;
        let failed = lock(&problem).take();
        match (signed, failed) {
            (Ok(outcome), _) => return Ok(Ok(outcome)),
            (Err(_), Some(openward_fido::FidoError::WrongPin)) => *pin = None,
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
fn phrase_binding(path: &Path, ctx: &Ctx) -> Option<String> {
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
        .and_then(|binding| ctx.saved(openward_vault::SecretKind::Passphrase, &binding));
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
                        openward_vault::SecretKind::Passphrase,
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
fn user_certificate(path: &Path) -> Option<(Certificate, PathBuf)> {
    let mut cert = openward_ssh::russh::keys::load_openssh_certificate(path).ok()?;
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

fn kbd_password_binding(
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
                            .and_then(|b| ctx.saved(openward_vault::SecretKind::Password, b));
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
                    openward_vault::SecretKind::Password,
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
        && let Some(saved) = ctx.saved(openward_vault::SecretKind::Password, &binding)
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
                    openward_vault::SecretKind::Password,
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

#[cfg(test)]
mod trust_tests {
    use super::*;
    use crate::App;
    use openward_ssh::russh::keys::ssh_key::private::Ed25519Keypair;
    use openward_vault::proto::KnownHost;

    fn key(seed: u8) -> PublicKey {
        PrivateKey::from(Ed25519Keypair::from_seed(&[seed; 32]))
            .public_key()
            .clone()
    }
    fn offered(key: PublicKey) -> PublicKeyOrCertificate {
        PublicKeyOrCertificate::PublicKey {
            key,
            hash_alg: None,
        }
    }

    /// The agent's own certificates go to every host: that one ran out only
    /// matters where nothing but a key would do.
    #[test]
    fn an_expired_certificate_of_the_agent_is_said_only_where_keys_are_needed() {
        let mut why = Why {
            expired_in_agent: Some("of the agent".into()),
            ..Why::default()
        };
        let both = [MethodKind::PublicKey, MethodKind::Password];
        assert_eq!(why.expired_for(&both), None);
        assert_eq!(why.expired_for(&both[..1]).as_deref(), Some("of the agent"));
        why.expired = Some("of the host".into());
        for methods in [&both[..], &both[..1]] {
            assert_eq!(why.expired_for(methods).as_deref(), Some("of the host"));
        }
    }

    /// A certificate of `key`, called `name`, that runs out at `end`.
    fn certificate(key: &PublicKey, name: &str, end: u64) -> Certificate {
        use openward_ssh::russh::keys::ssh_key::certificate::Builder;
        let mut cert = Builder::new([7; 16], key.key_data().clone(), 0, end).unwrap();
        cert.key_id(name).unwrap();
        cert.valid_principal("demo").unwrap();
        cert.sign(&PrivateKey::from(Ed25519Keypair::from_seed(&[1; 32])))
            .unwrap()
    }

    /// The host's keys go before the others, and each certificate once, with
    /// its key behind; the certificates of the others wait.
    #[test]
    fn what_the_agent_has_is_offered_in_order() {
        const END: u64 = u64::MAX;
        let keys: Vec<PublicKey> = (2..6).map(key).collect();
        let name = |identity: &AgentIdentity| match identity {
            AgentIdentity::Certificate { certificate, .. } => certificate.key_id().to_owned(),
            AgentIdentity::PublicKey { key, .. } => {
                let at = keys.iter().position(|k| k.key_data() == key.key_data());
                format!("key{}", at.unwrap())
            }
        };
        let names = |offers: Vec<Offer>| -> Vec<String> {
            offers
                .iter()
                .map(|(offer, signer)| format!("{} by {}", name(offer), name(signer)))
                .collect()
        };
        let held = held_keys(vec![
            keys[0].clone().into(),
            certificate(&keys[0], "both", END).into(),
            keys[1].clone().into(),
            certificate(&keys[2], "alone", END).into(),
            certificate(&keys[3], "old", 1).into(),
            keys[3].clone().into(),
        ]);
        assert_eq!(held.len(), 4);

        // As `ssh-keygen` leaves it: with the key's comment.
        let dir = tempfile::tempdir().unwrap();
        let in_file = |cert: Certificate| {
            let path = dir.path().join(format!("{}-cert.pub", cert.key_id()));
            let mut commented = cert;
            commented.set_comment("demo@laptop");
            std::fs::write(&path, commented.to_openssh().unwrap()).unwrap();
            user_certificate(&path).unwrap()
        };
        let files = [
            vec![in_file(certificate(&keys[0], "both", END))],
            vec![in_file(certificate(&keys[1], "file", END))],
            vec![in_file(certificate(&keys[2], "file2", END))],
            vec![],
        ];
        let mut why = Why::default();
        let (first, later) = agent_offers(held.into_iter().zip(files).collect(), vec![], &mut why);
        assert_eq!(
            names(first),
            [
                "both by both",
                "key0 by key0",
                "file by key1",
                "key1 by key1",
                "alone by alone",
                "file2 by alone",
                "key3 by key3",
            ]
        );
        assert!(later.is_empty());
        assert_eq!(why.expired.as_deref(), Some("old"));
        assert_eq!(why.expired_in_agent, None);

        let others = held_keys(vec![
            keys[0].clone().into(),
            certificate(&keys[0], "both", END).into(),
            keys[1].clone().into(),
            certificate(&keys[3], "old", 1).into(),
        ]);
        let mut why = Why::default();
        let (first, later) = agent_offers(vec![], others, &mut why);
        assert_eq!(names(first), ["key0 by key0", "key1 by key1"]);
        assert_eq!(names(later), ["both by both"]);
        assert_eq!(why.expired, None);
        assert_eq!(why.expired_in_agent.as_deref(), Some("old"));
    }

    #[test]
    fn a_reused_server_key_must_remain_trusted() {
        let accepted = key(10);
        let accepted_line = accepted.to_openssh().unwrap();
        let replacement_line = key(11).to_openssh().unwrap();
        let offered = offered(accepted);
        let trusts = |text: &str| {
            server_key_is_trusted(
                KnownHosts::parse(text, Unknown::Reject),
                "host.example",
                22,
                &offered,
            )
        };

        assert!(trusts(&format!("host.example {accepted_line}\n")));
        assert!(!trusts(""));
        assert!(!trusts(&format!("host.example {replacement_line}\n")));
        assert!(!trusts(&format!(
            "host.example {accepted_line}\n@revoked * {accepted_line}\n"
        )));
    }

    struct Sink;
    impl EventSink for Sink {
        fn send(&self, _: Event) {}
    }

    /// One that goes silent as it comes up is gone before it counts as one
    /// that works, where it is watched and where only russh looks.
    #[test]
    fn a_connection_that_never_answers_does_not_count_as_working() {
        for seconds in [1, 5, 10, 60] {
            let every = Duration::from_secs(seconds);
            let timing = crate::alive::Timing::from_keepalive(Some(every)).unwrap();
            let works = works_after(Some(every));
            assert!(works > timing.lost_after && works > every * 4, "{seconds}");
        }
        assert_eq!(works_after(None), Duration::from_secs(10));
    }

    #[test]
    fn a_lock_unlock_cycle_revokes_pending_credential_saving() {
        let d = tempfile::tempdir().unwrap();
        let app = App::open_as(d.path(), Local::from_env()).unwrap();
        let password = "Meteor-7-Parchment-Unfurl-Quartz-92!";
        let setup = app
            .security()
            .prepare_setup(Zeroizing::new(password.into()))
            .unwrap();
        let groups: Vec<_> = setup.kit.split('-').collect();
        app.security()
            .complete_setup(groups[3], groups[12])
            .unwrap();
        let sink: Arc<dyn EventSink> = Arc::new(Sink);
        let ctx = app.ctx(&sink);
        let old = ctx.security.gate().ticket().ok();
        app.lock_vault().unwrap();
        app.security().unlock(password.as_bytes()).unwrap();
        ctx.remember(
            old,
            openward_vault::SecretKind::Password,
            "fixture",
            "binding",
            "private-TEST",
        );
        assert!(app.vault().secret_infos().unwrap().is_empty());
        ctx.remember(
            ctx.security.gate().ticket().ok(),
            openward_vault::SecretKind::Password,
            "fixture",
            "binding",
            "private-TEST",
        );
        assert_eq!(app.vault().secret_infos().unwrap().len(), 1);
    }

    #[test]
    fn saved_pam_passwords_bind_the_complete_challenge_and_exclude_otp_pin_and_echo() {
        let local = Local::from_env();
        let mut hop = Plan::for_address(
            "host.example",
            Some("demo".into()),
            Some(22),
            openward_vault::proto::Protocol::Ssh,
            &local,
        )
        .hops
        .remove(0);
        let questions = vec![("Password: ".into(), false)];
        let binding = kbd_password_binding(&hop, "SHA256:fixture", "PAM", "", &questions).unwrap();
        for q in ["OTP:", "PIN:", "Verification code:", "New password:"] {
            assert!(
                kbd_password_binding(&hop, "SHA256:fixture", "PAM", "", &[(q.into(), false)])
                    .is_none()
            );
        }
        assert!(kbd_password_binding(&hop, "", "PAM", "", &questions).is_none());
        assert!(
            kbd_password_binding(
                &hop,
                "SHA256:fixture",
                "PAM",
                "",
                &[("Password:".into(), true)]
            )
            .is_none()
        );
        assert_ne!(
            Some(binding.clone()),
            kbd_password_binding(&hop, "SHA256:other", "PAM", "", &questions)
        );
        assert_ne!(
            Some(binding.clone()),
            kbd_password_binding(&hop, "SHA256:fixture", "PAM", "changed", &questions)
        );
        hop.port = 2222;
        assert_ne!(
            Some(binding),
            kbd_password_binding(&hop, "SHA256:fixture", "PAM", "", &questions)
        );
    }

    #[test]
    fn failed_key_persistence_refuses_the_connection() {
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let conn = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
        conn.execute_batch("CREATE TRIGGER reject_key BEFORE INSERT ON items BEGIN SELECT RAISE(FAIL, 'injected storage failure'); END;").unwrap();
        let sink: Arc<dyn EventSink> = Arc::new(Sink);
        let ctx = app.ctx(&sink);
        let mut hop = Plan::for_address(
            "host.example",
            None,
            None,
            openward_vault::proto::Protocol::Ssh,
            app.local(),
        )
        .hops
        .remove(0);
        hop.host_key_policy = HostKeyPolicy::AcceptNew;
        hop.known_hosts.clear();
        let refused = Arc::new(Mutex::new(None));
        let query = HostKeyQuery {
            host: hop.address.clone(),
            port: hop.port,
            key: key(20),
            verdict: Verdict::Unknown,
            known_types: vec![],
        };
        let (_opener, here) = watch::channel(());
        let hook = host_key_hook(&hop, &ctx, Arc::clone(&refused), here);
        assert!(!app.runtime.block_on(hook(query)));
        assert!(app.vault().known_hosts_text().is_empty());
        let error = anyhow::Error::new(UntrustedHost(Verdict::Unknown));
        let failure = open_failure(
            &hop,
            &error,
            &refused,
            &KnownTexts {
                openward: String::new(),
                openssh: String::new(),
                ..KnownTexts::default()
            },
        );
        assert!(
            matches!(failure, Failure::Other(message) if message.contains("save the host key") && message.contains("injected storage failure"))
        );
    }

    /// Answers every question about a host key, and keeps them.
    struct Asked {
        app: std::sync::Weak<App>,
        accept: bool,
        seen: Mutex<Vec<Prompt>>,
    }
    impl EventSink for Asked {
        fn send(&self, event: Event) {
            let Event::Prompt { id, prompt } = event else {
                return;
            };
            lock(&self.seen).push(prompt);
            let answer = if self.accept {
                Answer::Accept
            } else {
                Answer::Cancel
            };
            let app = self.app.upgrade().unwrap();
            // Not from here: the asker is not waiting yet.
            app.runtime.spawn({
                let prompts = Arc::clone(&app.prompts);
                async move { prompts.answer(id, answer) }
            });
        }
    }

    /// What connecting to `host.example` offering `key` ends in, with the
    /// questions it took.
    fn offer(
        app: &Arc<App>,
        policy: HostKeyPolicy,
        file: &str,
        key: &PublicKey,
        accept: bool,
    ) -> (bool, Vec<Prompt>) {
        let asked = Arc::new(Asked {
            app: Arc::downgrade(app),
            accept,
            seen: Mutex::default(),
        });
        let sink: Arc<dyn EventSink> = Arc::clone(&asked) as _;
        let ctx = app.ctx(&sink);
        let mut hop = Plan::for_address(
            "host.example",
            None,
            None,
            openward_vault::proto::Protocol::Ssh,
            app.local(),
        )
        .hops
        .remove(0);
        let known = app.local().ssh_dir.join("known_hosts");
        std::fs::create_dir_all(&app.local().ssh_dir).unwrap();
        std::fs::write(&known, file).unwrap();
        hop.known_hosts = vec![known];
        hop.host_key_policy = policy;
        let texts = ctx.known_hosts(&hop).unwrap();
        let verdict = texts
            .known()
            .check(&hop.address, hop.port, &offered(key.clone()));
        let trusted = verdict.trusted() || {
            let query = HostKeyQuery {
                host: hop.address.clone(),
                port: hop.port,
                key: key.clone(),
                verdict,
                known_types: vec![],
            };
            let (_opener, here) = watch::channel(());
            let hook = host_key_hook(&hop, &ctx, Arc::default(), here);
            app.runtime.block_on(hook(query))
        };
        let seen = std::mem::take(&mut *lock(&asked.seen));
        (trusted, seen)
    }

    /// The row that said a key was trusted, or revoked, does not open: the
    /// host may look new, and is not taken for one.
    #[test]
    fn a_damaged_row_never_turns_a_changed_or_revoked_host_into_a_new_one() {
        let temp = tempfile::tempdir().unwrap();
        let local = || Local {
            home: temp.path().into(),
            user: "fixture".into(),
            ssh_dir: temp.path().join("ssh"),
            system_ssh_dir: temp.path().join("system"),
            agent: None,
        };
        let open = || Arc::new(App::open_as(temp.path(), local()).unwrap());
        let (first, second, attacker) = (key(1), key(2), key(3));
        let line = |k: &PublicKey| format!("host.example {}\n", k.to_openssh().unwrap());
        use HostKeyPolicy::{AcceptNew, Ask, Strict};
        {
            // `first` was replaced by `second`: pinned, and the old revoked.
            let app = open();
            app.trust_host_key("host.example", 22, &first.to_openssh().unwrap())
                .unwrap();
            app.trust_host_key("host.example", 22, &second.to_openssh().unwrap())
                .unwrap();
            assert_eq!(app.vault().known_hosts().len(), 2);
            for policy in [Ask, AcceptNew, Strict] {
                for bad in [&first, &attacker] {
                    assert_eq!(offer(&app, policy, "", bad, true), (false, vec![]));
                }
                assert_eq!(offer(&app, policy, "", &second, true), (true, vec![]));
            }
        }
        let db = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
        db.execute_batch("CREATE TABLE kept AS SELECT item_id, envelope FROM items")
            .unwrap();
        let damage = |marker: Option<openward_vault::proto::Marker>| {
            db.execute_batch(
                "UPDATE items SET envelope =
                 (SELECT envelope FROM kept WHERE kept.item_id = items.item_id)",
            )
            .unwrap();
            let id = open()
                .vault()
                .known_hosts()
                .into_iter()
                .find(|(_, k)| k.marker == marker)
                .unwrap()
                .0;
            db.execute(
                "UPDATE items SET envelope = x'00' WHERE item_id = ?1",
                [id.as_bytes().as_slice()],
            )
            .unwrap();
        };
        let in_doubt = |(trusted, asked): (bool, Vec<Prompt>)| {
            assert!(
                matches!(
                    &asked[..],
                    [Prompt::HostKey {
                        in_doubt: Some(Doubt::Damage),
                        ..
                    }]
                ),
                "{asked:?}"
            );
            trusted
        };

        // The pin is lost: the host looks new.
        damage(None);
        let app = open();
        assert_eq!(app.vault().host_keys_in_doubt(), Some(Doubt::Damage));
        for policy in [Ask, AcceptNew] {
            assert!(!in_doubt(offer(&app, policy, "", &attacker, false)));
        }
        // A strict host takes no new key, asked or not.
        assert_eq!(offer(&app, Strict, "", &attacker, true), (false, vec![]));
        // What is known to be revoked still is.
        for policy in [Ask, AcceptNew, Strict] {
            assert_eq!(offer(&app, policy, "", &first, true), (false, vec![]));
        }
        assert_eq!(app.vault().known_hosts().len(), 1);
        drop(app);

        // The revocation is lost, and the old key is still in OpenSSH's
        // file: the pin that replaced it refuses it.
        damage(Some(openward_vault::proto::Marker::Revoked));
        let app = open();
        for policy in [Ask, AcceptNew, Strict] {
            let file = line(&first);
            assert_eq!(offer(&app, policy, &file, &first, true), (false, vec![]));
            // The pinned one connects as always.
            assert_eq!(offer(&app, policy, &file, &second, true), (true, vec![]));
        }
        // Both are lost: only OpenSSH's file speaks for the old key, and
        // that is no longer enough.
        db.execute_batch("UPDATE items SET envelope = x'00'")
            .unwrap();
        drop(app);
        let app = open();
        let file = line(&first);
        for policy in [Ask, AcceptNew, Strict] {
            assert!(!in_doubt(offer(&app, policy, &file, &first, false)));
            // Another key where the file has one: a change, as always.
            assert_eq!(offer(&app, policy, &file, &attacker, true), (false, vec![]));
        }
        // Confirmed once, it is pinned: not asked again.
        assert!(in_doubt(offer(&app, Strict, &file, &first, true)));
        assert_eq!(offer(&app, Ask, &file, &first, false), (true, vec![]));
    }

    #[test]
    fn learning_revalidates_stale_queries_instead_of_rotating_them() {
        let mut vault = Vault::open_in_memory().unwrap();
        let query = |seed| HostKeyQuery {
            host: "host.example".into(),
            port: 2222,
            key: key(seed),
            verdict: Verdict::Unknown,
            known_types: vec![],
        };
        learn_key(&mut vault, "", query(21)).unwrap();
        let saved = vault.known_hosts_text();
        learn_key(&mut vault, "", query(21)).unwrap(); // another connection, same key
        assert_eq!(vault.known_hosts_text(), saved);
        let Err(KeyRefusal::Changed(changed, previous)) = learn_key(&mut vault, "", query(22))
        else {
            panic!("a stale query must be refused as a change");
        };
        assert_eq!(changed.verdict, Verdict::Changed);
        assert_eq!(previous.len(), 1);
        assert_eq!(previous[0].key, key(21).to_openssh().unwrap());
        assert_eq!(vault.known_hosts_text(), saved);
        let revoke = format!(
            "@revoked [host.example]:2222 {}",
            key(21).to_openssh().unwrap()
        );
        assert!(
            matches!(learn_key(&mut vault, &revoke, query(21)), Err(KeyRefusal::Query(q)) if q.verdict == Verdict::Revoked)
        );
    }

    #[test]
    fn persistence_failure_stops_real_ssh_before_authentication() {
        use openward_ssh::russh::{self, server};
        use std::sync::atomic::{AtomicUsize, Ordering};
        struct Server(Arc<AtomicUsize>);
        impl server::Handler for Server {
            type Error = russh::Error;
            async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
                self.0.fetch_add(1, Ordering::SeqCst);
                Ok(server::Auth::Accept)
            }
        }
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let conn = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
        conn.execute_batch("CREATE TRIGGER reject_key BEFORE INSERT ON items BEGIN SELECT RAISE(FAIL, 'injected storage failure'); END;").unwrap();
        let sink: Arc<dyn EventSink> = Arc::new(Sink);
        let ctx = app.ctx(&sink);
        for fail in [true, false] {
            if !fail {
                conn.execute_batch("DROP TRIGGER reject_key").unwrap();
            }
            let attempts = Arc::new(AtomicUsize::new(0));
            app.runtime.block_on(async {
                let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
                let mut plan = Plan::for_address("127.0.0.1", None, Some(listener.local_addr().unwrap().port()), openward_vault::proto::Protocol::Ssh, app.local());
                plan.hops[0].host_key_policy = HostKeyPolicy::AcceptNew;
                plan.hops[0].known_hosts.clear();
                let mut config = server::Config::default();
                config.keys.push(PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32])));
                let server_attempts = Arc::clone(&attempts);
                let task = tokio::spawn(async move {
                    let (socket, _) = listener.accept().await.unwrap();
                    if let Ok(session) = server::run_stream(Arc::new(config), socket, Server(server_attempts)).await { let _ = session.await; }
                });
                let result = tokio::time::timeout(std::time::Duration::from_secs(10), ssh_hops(&plan, &ctx, 1)).await.unwrap();
                if fail {
                    assert!(matches!(result, Err(Failure::Other(message)) if message.contains("injected storage failure")));
                    assert_eq!(attempts.load(Ordering::SeqCst), 0);
                    assert!(app.vault().known_hosts_text().is_empty());
                } else {
                    let sessions = result.unwrap();
                    assert_eq!(attempts.load(Ordering::SeqCst), 1);
                    assert!(!app.vault().known_hosts_text().is_empty());
                    sessions[0].disconnect().await;
                }
                task.abort();
                let _ = task.await;
            });
        }
    }

    /// CX-127: an agent that is there and says nothing is done without.
    #[cfg(unix)]
    #[tokio::test]
    async fn an_agent_that_does_not_answer_is_given_up_on() {
        let dir = tempfile::tempdir().unwrap();
        let socket = dir.path().join("agent.sock");
        let _mute = std::os::unix::net::UnixListener::bind(&socket).unwrap();
        let given_up = agent_and_keys(&socket, Duration::from_millis(50));
        let (agent, held) = tokio::time::timeout(Duration::from_secs(60), given_up)
            .await
            .expect("it does not wait for ever");
        assert!(agent.is_none() && held.is_empty());
    }

    /// CX-130: a server that says why and then lets nobody in: what it said
    /// comes with its host's name, before the failure.
    #[test]
    fn what_a_server_says_before_refusing_is_told() {
        use openward_ssh::russh::{self, server};
        struct Server;
        impl server::Handler for Server {
            type Error = russh::Error;
            async fn authentication_banner(&mut self) -> Result<Option<String>, Self::Error> {
                Ok(Some("Closed until Monday.\r\n".into()))
            }
        }
        #[derive(Default)]
        struct Said(Mutex<Vec<(String, String)>>);
        impl EventSink for Said {
            fn send(&self, event: Event) {
                if let Event::Banner { label, text } = event {
                    lock(&self.0).push((label, text));
                }
            }
        }
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let said = Arc::new(Said::default());
        let sink: Arc<dyn EventSink> = Arc::clone(&said) as _;
        let ctx = app.ctx(&sink);
        let failure = app.runtime.block_on(async {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let mut plan = Plan::for_address(
                "127.0.0.1",
                Some("demo".into()),
                Some(listener.local_addr().unwrap().port()),
                openward_vault::proto::Protocol::Ssh,
                app.local(),
            );
            let hop = &mut plan.hops[0];
            hop.label = "bastion".into();
            hop.host_key_policy = HostKeyPolicy::AcceptNew;
            hop.known_hosts.clear();
            hop.agent = None;
            hop.identity_files.clear();
            let config = server::Config {
                auth_rejection_time: Duration::ZERO,
                methods: (&[MethodKind::PublicKey][..]).into(),
                keys: vec![PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32]))],
                ..server::Config::default()
            };
            tokio::spawn(async move {
                let (socket, _) = listener.accept().await.unwrap();
                if let Ok(session) = server::run_stream(Arc::new(config), socket, Server).await {
                    let _ = session.await;
                }
            });
            tokio::time::timeout(Duration::from_secs(60), ssh_hops(&plan, &ctx, 1))
                .await
                .unwrap()
                .err()
        });
        assert!(
            matches!(&failure, Some(Failure::AuthFailed { .. })),
            "{failure:?}"
        );
        assert_eq!(
            *lock(&said.0),
            [("bastion".to_owned(), "Closed until Monday.".to_owned())]
        );
    }

    /// A server that takes `good` and nothing else, and what logging in to
    /// it with `files` ends in: the failure, the questions asked (but for
    /// its host key, in doubt while a row does not open) and the keys it was
    /// shown.
    fn log_in(
        app: &Arc<App>,
        good: &PublicKey,
        files: &[&str],
    ) -> (Option<Failure>, Vec<Prompt>, usize) {
        log_in_with(app, good, None, |hop, _| {
            hop.identity_files = files.iter().map(PathBuf::from).collect();
        })
    }

    /// The same, with what `set` changes of the host, which has no key, and
    /// of the server, which asks for `second` too once it has the key.
    fn log_in_with(
        app: &Arc<App>,
        good: &PublicKey,
        second: Option<MethodKind>,
        set: impl FnOnce(&mut Hop, &mut openward_ssh::russh::server::Config),
    ) -> (Option<Failure>, Vec<Prompt>, usize) {
        use openward_ssh::russh::{self, server};
        use std::sync::atomic::{AtomicUsize, Ordering};
        struct Server(PublicKey, Arc<AtomicUsize>, Option<MethodKind>);
        impl server::Handler for Server {
            type Error = russh::Error;
            async fn auth_publickey_offered(
                &mut self,
                _: &str,
                key: &PublicKey,
            ) -> Result<server::Auth, Self::Error> {
                self.1.fetch_add(1, Ordering::SeqCst);
                Ok(if key.key_data() == self.0.key_data() {
                    server::Auth::Accept
                } else {
                    server::Auth::reject()
                })
            }
            async fn auth_publickey(
                &mut self,
                _: &str,
                key: &PublicKey,
            ) -> Result<server::Auth, Self::Error> {
                assert_eq!(key.key_data(), self.0.key_data());
                Ok(match self.2 {
                    Some(second) => server::Auth::Reject {
                        proceed_with_methods: Some((&[second][..]).into()),
                        partial_success: true,
                    },
                    None => server::Auth::Accept,
                })
            }
        }
        let asked = Arc::new(Asked {
            app: Arc::downgrade(app),
            accept: true,
            seen: Mutex::default(),
        });
        let sink: Arc<dyn EventSink> = Arc::clone(&asked) as _;
        let ctx = app.ctx(&sink);
        let shown = Arc::new(AtomicUsize::new(0));
        let server = Server(good.clone(), Arc::clone(&shown), second);
        let failure = app.runtime.block_on(async {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let mut plan = Plan::for_address(
                "127.0.0.1",
                Some("demo".into()),
                Some(listener.local_addr().unwrap().port()),
                openward_vault::proto::Protocol::Ssh,
                app.local(),
            );
            let hop = &mut plan.hops[0];
            hop.host_key_policy = HostKeyPolicy::AcceptNew;
            hop.known_hosts.clear();
            hop.agent = None;
            hop.identity_files.clear();
            let mut config = server::Config {
                auth_rejection_time: std::time::Duration::ZERO,
                ..server::Config::default()
            };
            config
                .keys
                .push(PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32])));
            set(hop, &mut config);
            let task = tokio::spawn(async move {
                let (socket, _) = listener.accept().await.unwrap();
                if let Ok(session) = server::run_stream(Arc::new(config), socket, server).await {
                    let _ = session.await;
                }
            });
            let result =
                tokio::time::timeout(std::time::Duration::from_secs(20), ssh_hops(&plan, &ctx, 1))
                    .await
                    .unwrap();
            task.abort();
            let _ = task.await;
            result.err()
        });
        let mut seen = std::mem::take(&mut *lock(&asked.seen));
        seen.retain(|p| !matches!(p, Prompt::HostKey { .. }));
        (failure, seen, shown.load(Ordering::SeqCst))
    }

    /// An agent at `socket` that signs with `key` for anyone.
    #[cfg(unix)]
    fn agent_with(app: &App, socket: &Path, key: &PrivateKey) {
        use openward_ssh::russh::keys::agent::{client::AgentClient, server};
        #[derive(Clone)]
        struct Willing;
        impl server::Agent for Willing {}
        app.runtime.block_on(async {
            let listener = tokio::net::UnixListener::bind(socket).unwrap();
            let incoming = futures::stream::unfold(listener, |l| async move {
                Some((l.accept().await.map(|(s, _)| s), l))
            });
            tokio::spawn(server::serve(Box::pin(incoming), Willing));
            let mut client = AgentClient::connect_uds(socket).await.unwrap();
            client.add_identity(key, &[]).await.unwrap();
        });
    }

    /// CX-126: a server that only takes RSA keys signed with SHA-1 is not
    /// offered one, of a file or of the agent, unless its host allows that.
    /// What is asked next says why, and so does the failure. One that takes
    /// no RSA key is not taken for an old one.
    #[test]
    fn an_rsa_key_is_not_offered_where_only_sha1_would_do() {
        use openward_ssh::russh::keys::Algorithm;
        let temp = tempfile::tempdir().unwrap();
        let app = Arc::new(App::open_as(temp.path(), Local::from_env()).unwrap());
        let formats =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../openward-ssh/tests/fixtures/formats");
        let good = PublicKey::read_openssh_file(formats.join("rsa.pub")).unwrap();
        let key = formats.join("rsa.openssl");
        // The same one, protected: its `.pub` tells what it is without asking,
        // or itself.
        let locked = temp.path().join("id_rsa");
        std::fs::copy(formats.join("rsa-aes256.openssl"), &locked).unwrap();
        std::fs::copy(formats.join("rsa.pub"), with_suffix(&locked, ".pub")).unwrap();
        let alone = temp.path().join("copied");
        std::fs::copy(formats.join("rsa-aes256.openssl"), &alone).unwrap();
        let in_a_file = (None, vec![key.clone()]);
        #[cfg(not(unix))]
        let ways = [in_a_file];
        #[cfg(unix)]
        let ways = {
            let socket = temp.path().join("agent.sock");
            let text = std::fs::read_to_string(&key).unwrap();
            let key = openward_ssh::keyfile::decode_secret_key(&text, None).unwrap();
            agent_with(&app, &socket, &key);
            [in_a_file, (Some(socket), vec![])]
        };

        let (password, only_keys) = (
            [MethodKind::PublicKey, MethodKind::Password],
            [MethodKind::PublicKey],
        );
        let all = openward_ssh::russh::server::Config::default()
            .preferred
            .key
            .into_owned();
        let old = vec![Algorithm::Ed25519, Algorithm::Rsa { hash: None }];
        let none = vec![Algorithm::Ed25519];
        for (agent, files) in ways {
            let try_it =
                |takes: &[Algorithm], allowed, methods: &[MethodKind], files: &[PathBuf]| {
                    log_in_with(&app, &good, None, |hop, config| {
                        hop.legacy_host_keys = allowed;
                        hop.agent.clone_from(&agent);
                        hop.identity_files = files.to_vec();
                        config.preferred.key = takes.to_vec().into();
                        config.methods = methods.into();
                    })
                };
            for (takes, allowed) in [(&all, false), (&all, true), (&old, true)] {
                let (failure, asked, shown) = try_it(takes, allowed, &password, &files);
                assert!(failure.is_none(), "{takes:?}, {allowed}: {failure:?}");
                assert_eq!((asked, shown), (vec![], 1), "{takes:?}, {allowed}");
            }
            let files = [files, vec![locked.clone(), alone.clone()]].concat();
            for (takes, allowed, said) in [
                (&old, false, true),
                (&none, false, false),
                (&none, true, false),
            ] {
                let (_, asked, shown) = try_it(takes, allowed, &password, &files);
                assert!(
                    matches!(asked[..], [Prompt::Password { old_rsa, .. }] if old_rsa == said),
                    "{takes:?}, {allowed}: {asked:?}"
                );
                assert_eq!(shown, 0, "{takes:?}, {allowed}");
                let (failure, asked, shown) = try_it(takes, allowed, &only_keys, &files);
                assert!(
                    matches!(failure, Some(Failure::AuthFailed { old_rsa, .. }) if old_rsa == said),
                    "{takes:?}, {allowed}: {failure:?}"
                );
                assert_eq!((asked, shown), (vec![], 0), "{takes:?}, {allowed}");
            }
        }
    }

    /// Where another key was taken, the second factor does not blame the RSA
    /// one, which was not (CX-126).
    #[test]
    fn a_second_factor_says_nothing_of_the_rsa_key_once_another_was_taken() {
        use openward_ssh::russh::keys::Algorithm;
        let temp = tempfile::tempdir().unwrap();
        let app = Arc::new(App::open_as(temp.path(), Local::from_env()).unwrap());
        let formats =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../openward-ssh/tests/fixtures/formats");
        let good = PublicKey::read_openssh_file(formats.join("ed25519.pub")).unwrap();
        for (files, said) in [
            (&["rsa.openssl"][..], true),
            (&["rsa.openssl", "ed25519.pk8"][..], false),
        ] {
            let (_, asked, shown) =
                log_in_with(&app, &good, Some(MethodKind::Password), |hop, config| {
                    hop.identity_files = files.iter().map(|f| formats.join(f)).collect();
                    config.preferred.key =
                        vec![Algorithm::Ed25519, Algorithm::Rsa { hash: None }].into();
                    config.methods = (&[MethodKind::PublicKey, MethodKind::Password][..]).into();
                });
            assert!(
                matches!(asked[..], [Prompt::Password { old_rsa, .. }] if old_rsa == said),
                "{files:?}: {asked:?}"
            );
            assert_eq!(shown, files.len() - 1, "{files:?}");
        }
    }

    /// CX-120: reading a key takes long if it has a passphrase. The network
    /// has two threads for all the sessions, and the UI waits for the vault.
    #[test]
    fn where_a_key_is_read_in_a_login() {
        use crate::keychain::NewKey;
        use std::sync::atomic::AtomicUsize;
        let temp = tempfile::tempdir().unwrap();
        let app = unlocked(temp.path());
        let phrase = Some("a phrase");
        let stored = crate::vault_keys::generate(app.security(), "x", NewKey::Ed25519, "", phrase)
            .unwrap()
            .path;
        let kind = NewKey::Ed25519;
        crate::keychain::generate(app.local(), "id_file", kind, "", phrase, Vec::new).unwrap();
        let file = app.local().ssh_dir.join("id_file").display().to_string();

        let sink: Arc<dyn EventSink> = Arc::new(Asked {
            app: Arc::downgrade(&app),
            accept: true,
            seen: Mutex::default(),
        });
        let ctx = app.ctx(&sink);
        let [reads, on_the_login, held] = [(); 3].map(|()| Arc::new(AtomicUsize::new(0)));
        // `log_in` runs the login on the thread that calls it.
        let login = std::thread::current().id();
        for path in [&stored, &file] {
            let binding = phrase_binding(Path::new(path), &ctx).unwrap();
            app.vault()
                .save_secret(
                    openward_vault::SecretKind::Passphrase,
                    "x",
                    &binding,
                    "a phrase",
                )
                .unwrap();
            let public = PublicKey::from_openssh(&binding["key:".len()..]).unwrap();
            crate::vault_keys::slow::watch(path, {
                let vault = Arc::clone(&app.vault);
                let (reads, on_the_login, held) = (
                    Arc::clone(&reads),
                    Arc::clone(&on_the_login),
                    Arc::clone(&held),
                );
                move || {
                    reads.fetch_add(1, Ordering::SeqCst);
                    let here = std::thread::current().id() == login;
                    on_the_login.fetch_add(here.into(), Ordering::SeqCst);
                    let busy = vault.try_lock().is_err();
                    held.fetch_add(busy.into(), Ordering::SeqCst);
                }
            });
            let (failure, asked, shown) = log_in(&app, &public, &[path]);
            assert!(failure.is_none(), "{failure:?}");
            assert_eq!((asked, shown), (vec![], 1));
        }
        let [reads, on_the_login, held] =
            [reads, on_the_login, held].map(|n| n.load(Ordering::SeqCst));
        // Each without its passphrase, and with the saved one.
        assert_eq!(reads, 4);
        openward_measure::measured(
            "CX-120",
            "of the 4 reads of a key in two logins, those on the thread of the login",
            on_the_login,
        );
        openward_measure::measured("CX-120", "of the same 4, those with the vault held", held);
        assert_eq!((on_the_login, held), (0, 0));
    }

    /// Of a lock while a key of the vault is being read, the login gets
    /// nothing: it ends, without asking anything.
    #[test]
    fn a_lock_while_a_key_is_read_ends_the_login() {
        let temp = tempfile::tempdir().unwrap();
        let app = unlocked(temp.path());
        let kind = crate::keychain::NewKey::Ed25519;
        let key = crate::vault_keys::generate(app.security(), "x", kind, "", None).unwrap();
        let public = crate::vault_keys::public(&app.vault(), Path::new(&key.path)).unwrap();
        let public = PublicKey::from_openssh(&public).unwrap();
        let session = Arc::clone(app.security());
        crate::vault_keys::slow::watch(&key.path, move || session.lock().unwrap());
        let (failure, asked, shown) = log_in(&app, &public, &[&key.path]);
        assert!(matches!(failure, Some(Failure::Cancelled)), "{failure:?}");
        assert_eq!((asked, shown), (vec![], 0));
    }

    /// The same while it is opened with its saved passphrase, the second
    /// time that it is read and the one that takes long.
    #[test]
    fn a_lock_while_a_key_is_opened_with_its_saved_phrase_ends_the_login() {
        use std::sync::atomic::AtomicUsize;
        let temp = tempfile::tempdir().unwrap();
        let app = unlocked(temp.path());
        let kind = crate::keychain::NewKey::Ed25519;
        let phrase = Some("a phrase");
        let key = crate::vault_keys::generate(app.security(), "x", kind, "", phrase).unwrap();
        let public = crate::vault_keys::public(&app.vault(), Path::new(&key.path)).unwrap();
        app.vault()
            .save_secret(
                openward_vault::SecretKind::Passphrase,
                "x",
                &format!("key:{}", public.trim()),
                "a phrase",
            )
            .unwrap();
        let public = PublicKey::from_openssh(&public).unwrap();
        let session = Arc::clone(app.security());
        let reads = Arc::new(AtomicUsize::new(0));
        crate::vault_keys::slow::watch(&key.path, {
            let reads = Arc::clone(&reads);
            move || {
                if reads.fetch_add(1, Ordering::SeqCst) == 1 {
                    session.lock().unwrap();
                }
            }
        });
        let (failure, asked, shown) = log_in(&app, &public, &[&key.path]);
        assert!(matches!(failure, Some(Failure::Cancelled)), "{failure:?}");
        assert_eq!((asked, shown), (vec![], 0));
        assert_eq!(reads.load(Ordering::SeqCst), 2);
    }

    /// The app on a vault of `dir` that keeps keys, made if there is none,
    /// and open.
    fn unlocked(dir: &Path) -> Arc<App> {
        let password = b"public test password";
        let path = dir.join("vault.db");
        if !path.exists() {
            let params = openward_crypto::password::KdfParams::new(65536, 1).unwrap();
            drop(Vault::create_encrypted(&path, password, params).unwrap());
        }
        let local = Local {
            home: dir.into(),
            user: "fixture".into(),
            ssh_dir: dir.join("ssh"),
            system_ssh_dir: dir.join("system"),
            agent: None,
        };
        let app = Arc::new(App::open_as(dir, local).unwrap());
        app.security().unlock(password).unwrap();
        app
    }

    /// A key of the vault that is damaged is said to be, not passed over in
    /// silence nor asked a passphrase; one that was deleted is as a file
    /// that is gone: the next one is tried (DT-148).
    #[test]
    fn a_damaged_key_of_the_vault_stops_the_login_and_a_deleted_one_does_not() {
        use crate::keys::{KeyState, StoredKeys, key_info};
        use openward_vault::SecretKind;
        let temp = tempfile::tempdir().unwrap();
        let app = unlocked(temp.path());
        let make = |name: &str| {
            let kind = crate::keychain::NewKey::Ed25519;
            crate::vault_keys::generate(app.security(), name, kind, "", None).unwrap()
        };
        let (good, bad) = (make("good").path, make("bad").path);
        // Of a newer version, or of a bug: the row opens, its text is no key.
        let broken = app
            .vault()
            .create_secret(SecretKind::PrivateKey, "broken", "x", "not a key")
            .unwrap();
        let broken = format!("vault:{broken}");
        let public = crate::vault_keys::public(&app.vault(), Path::new(&good)).unwrap();
        let public = PublicKey::from_openssh(&public).unwrap();
        drop(app);
        let db = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
        let id: openward_vault::proto::ItemId = bad["vault:".len()..].parse().unwrap();
        let changed = db
            .execute(
                "UPDATE items SET envelope = x'00' WHERE item_id = ?1",
                [id.as_bytes().as_slice()],
            )
            .unwrap();
        assert_eq!(changed, 1);
        let app = unlocked(temp.path());

        let gone = openward_vault::proto::ItemId::new();
        let gone = [format!("vault:{gone}"), format!("enclave:{gone}")];
        let (failure, asked, shown) = log_in(&app, &public, &[&gone[0], &gone[1], &good]);
        assert!(failure.is_none(), "{failure:?}");
        assert_eq!((asked, shown), (vec![], 1));
        // The one that would do is not tried in its place.
        let enclave = bad.replace("vault:", "enclave:");
        for lost in [&bad, &broken, &enclave] {
            let (failure, asked, shown) = log_in(&app, &public, &[lost, &good]);
            assert!(
                matches!(&failure, Some(Failure::Damaged { label }) if label == "127.0.0.1"),
                "{lost}: {failure:?}"
            );
            assert_eq!((asked, shown), (vec![], 0));
        }

        let stored = StoredKeys::of(&app.vault());
        let state = |path: &str| key_info(app.local(), &stored, path, &[]).state;
        assert_eq!(state(&good), KeyState::Found);
        assert_eq!(state(&bad), KeyState::Damaged);
        assert_eq!(state(&broken), KeyState::Damaged);
        assert_eq!(state(&gone[0]), KeyState::Missing);
        assert_eq!(state(&gone[1]), KeyState::Missing);
        // It is listed, to be deleted.
        let listed = crate::vault_keys::list(&app.vault());
        assert!(listed.iter().any(|k| k.path == broken && k.damaged));
        crate::vault_keys::delete(&mut app.vault(), Path::new(&broken)).unwrap();
    }

    #[test]
    fn hashed_and_case_variant_keys_are_revoked_without_changing_other_ports() {
        use hmac::{Hmac, KeyInit, Mac};
        use sha1::Sha1;
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        for port in [22, 2222] {
            let (old, new) = (key(41), key(42));
            let spec = if port == 22 {
                "node.example.org".into()
            } else {
                format!("[node.example.org]:{port}")
            };
            let mut mac = Hmac::<Sha1>::new_from_slice(b"0123456789abcdefghij").unwrap();
            mac.update(spec.as_bytes());
            let b64 = data_encoding::BASE64;
            let hashed = format!(
                "|1|{}|{}",
                b64.encode(b"0123456789abcdefghij"),
                b64.encode(&mac.finalize().into_bytes())
            );
            for hosts in [hashed, spec.to_uppercase()] {
                app.vault()
                    .create(Data::KnownHost(KnownHost {
                        hosts,
                        key: old.to_openssh().unwrap(),
                        ..KnownHost::default()
                    }))
                    .unwrap();
            }
            app.trust_host_key("Node.Example.org", port, &new.to_openssh().unwrap())
                .unwrap();
            let mut known = KnownHosts::parse(&app.vault().known_hosts_text(), Unknown::Reject);
            assert_eq!(
                known.check("node.example.org", port, &offered(old.clone())),
                Verdict::Revoked
            );
            assert_eq!(
                known.check("NODE.EXAMPLE.ORG", port, &offered(new.clone())),
                Verdict::Known
            );
            assert_eq!(
                app.vault()
                    .known_hosts()
                    .iter()
                    .filter(
                        |(_, k)| k.marker == Some(openward_vault::proto::Marker::Revoked)
                            && k.hosts.eq_ignore_ascii_case(&spec)
                    )
                    .count(),
                1
            );
            // A repeated approval does not duplicate revocations or revoke itself.
            app.rotate_host_key(
                "node.example.org",
                port,
                &new.to_openssh().unwrap(),
                &[old.to_openssh().unwrap(), new.to_openssh().unwrap()],
            )
            .unwrap();
            assert_eq!(
                app.vault()
                    .known_hosts()
                    .iter()
                    .filter(
                        |(_, k)| k.marker == Some(openward_vault::proto::Marker::Revoked)
                            && k.hosts.eq_ignore_ascii_case(&spec)
                    )
                    .count(),
                1
            );
        }
    }

    #[test]
    fn historical_rotation_residues_require_review_without_changing_file_only_policy() {
        let (old, new) = (key(61), key(62));
        let external = format!("host.example,other.example {}", old.to_openssh().unwrap());
        let mut vault = Vault::open_in_memory().unwrap();
        // This is the persisted state written by the old rotation method:
        // an exact local pin alongside an old key in another source.
        vault
            .trust_host_key("host.example", 22, &new.to_openssh().unwrap())
            .unwrap();
        let mut known = KnownTexts::of(&vault, external.clone()).known();
        assert_eq!(
            known.check("host.example", 22, &offered(old.clone())),
            Verdict::Changed
        );
        assert_eq!(
            known.check("host.example", 22, &offered(new.clone())),
            Verdict::Known
        );
        assert_eq!(
            known.check("other.example", 22, &offered(old.clone())),
            Verdict::Known
        );
        // Conflicting old case variants have no reliable ordering: ask
        // again for either key instead of silently choosing one.
        vault
            .create(Data::KnownHost(KnownHost {
                hosts: "HOST.EXAMPLE".into(),
                key: old.to_openssh().unwrap(),
                ..KnownHost::default()
            }))
            .unwrap();
        let mut ambiguous = KnownTexts::of(&vault, external.clone()).known();
        assert_eq!(
            ambiguous.check("host.example", 22, &offered(old.clone())),
            Verdict::Changed
        );
        assert_eq!(
            ambiguous.check("host.example", 22, &offered(new.clone())),
            Verdict::Changed
        );
        let mut file_only = KnownTexts {
            openssh: format!("{external}\nhost.example {}", new.to_openssh().unwrap()),
            ..KnownTexts::default()
        }
        .known();
        assert_eq!(
            file_only.check("host.example", 22, &offered(old)),
            Verdict::Known
        );
        assert_eq!(
            file_only.check("host.example", 22, &offered(new)),
            Verdict::Known
        );
    }

    #[test]
    fn rotation_retires_the_certified_old_subject_but_keeps_ca_validation() {
        use openward_ssh::russh::keys::ssh_key::certificate::{Builder, CertType};
        use std::time::{SystemTime, UNIX_EPOCH};
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let (old, new, ca) = (
            key(71),
            key(72),
            PrivateKey::from(Ed25519Keypair::from_seed(&[73; 32])),
        );
        app.vault()
            .create(Data::KnownHost(KnownHost {
                hosts: "host.example".into(),
                key: ca.public_key().to_openssh().unwrap(),
                marker: Some(openward_vault::proto::Marker::CertAuthority),
                ..KnownHost::default()
            }))
            .unwrap();
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs();
        let certificate = |key: &PublicKey| {
            let mut builder =
                Builder::new([7; 16], key.key_data().clone(), now - 60, now + 3600).unwrap();
            builder.cert_type(CertType::Host).unwrap();
            builder.valid_principal("host.example").unwrap();
            PublicKeyOrCertificate::Certificate(builder.sign(&ca).unwrap())
        };
        app.rotate_host_key(
            "host.example",
            22,
            &new.to_openssh().unwrap(),
            &[old.to_openssh().unwrap()],
        )
        .unwrap();
        let mut known = KnownTexts::of(
            &app.vault(),
            format!("host.example {}", old.to_openssh().unwrap()),
        )
        .known();
        assert_eq!(
            known.check("host.example", 22, &certificate(&old)),
            Verdict::Revoked
        );
        assert!(matches!(
            known.check("host.example", 22, &certificate(&new)),
            Verdict::Certified { .. }
        ));
        // An unlisted subject signed by the configured CA remains valid;
        // a local pin does not replace the administrator's CA policy.
        assert!(matches!(
            known.check("host.example", 22, &certificate(&key(74))),
            Verdict::Certified { .. }
        ));
    }

    #[test]
    fn rotation_cannot_report_success_for_an_explicitly_revoked_key() {
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let revoked = key(81).to_openssh().unwrap();
        app.vault()
            .create(Data::KnownHost(KnownHost {
                hosts: "host.example".into(),
                key: revoked.clone(),
                marker: Some(openward_vault::proto::Marker::Revoked),
                ..KnownHost::default()
            }))
            .unwrap();
        let before = app.vault().known_hosts_text();
        assert!(
            app.rotate_host_key("host.example", 22, &revoked, &[])
                .is_err()
        );
        assert_eq!(app.vault().known_hosts_text(), before);
    }

    #[test]
    fn refusing_a_plain_key_fallback_keeps_the_certificate_problem() {
        use openward_ssh::known_hosts::CertProblem;
        let local = Local::from_env();
        let hop = Plan::for_address(
            "host.example",
            None,
            None,
            openward_vault::proto::Protocol::Ssh,
            &local,
        )
        .hops
        .remove(0);
        let query = HostKeyQuery {
            host: hop.address.clone(),
            port: hop.port,
            key: key(91),
            verdict: Verdict::Unknown,
            known_types: vec![],
        };
        let refused = Mutex::new(Some(KeyRefusal::Query(Box::new(query))));
        let error = anyhow::Error::new(UntrustedHost(Verdict::BadCertificate(
            CertProblem::Untrusted,
        )));
        assert!(matches!(
            open_failure(&hop, &error, &refused, &KnownTexts::default()),
            Failure::BadCertificate {
                problem: CertProblem::Untrusted,
                ..
            }
        ));
    }

    /// With no room for more files, what OpenSSH's say is not known, and that
    /// is not the same as their saying nothing. A missing one does say nothing.
    #[cfg(unix)]
    #[test]
    fn known_hosts_that_could_not_be_opened_are_not_empty_ones() {
        use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
        const KNOWN: &str = "OPENWARD_TEST_KNOWN_FILES";
        if std::env::var_os(KNOWN).is_none() {
            // In a process of its own: the limit is of all of it.
            let out = std::process::Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "connect::trust_tests::known_hosts_that_could_not_be_opened_are_not_empty_ones",
                    "--nocapture",
                ])
                .env(KNOWN, "1")
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
            return;
        }
        let temp = tempfile::tempdir().unwrap();
        let file = temp.path().join("known_hosts");
        std::fs::write(&file, "host.example ssh-ed25519 AAAA").unwrap();
        let files = [temp.path().join("missing"), file];
        let before = getrlimit(Resource::Nofile);
        let none = Rlimit {
            current: Some(3),
            maximum: before.maximum,
        };
        setrlimit(Resource::Nofile, none).unwrap();
        let read = read_known_files(&files);
        setrlimit(Resource::Nofile, before).unwrap();
        assert!(read.is_err(), "{read:?}");
        assert_eq!(
            read_known_files(&files).unwrap(),
            "host.example ssh-ed25519 AAAA"
        );
    }

    /// One byte that is not UTF-8 used to empty the file: the key that
    /// changed was asked about as that of a new host.
    #[test]
    fn a_changed_key_is_one_whatever_the_comments_say() {
        let temp = tempfile::tempdir().unwrap();
        let file = temp.path().join("known_hosts");
        let line = |host: &str, key: &PublicKey| format!("{host} {}", key.to_openssh().unwrap());
        let mut bytes = b"# jos\xe9\n".to_vec();
        bytes.extend(line("host.example", &key(41)).as_bytes());
        bytes.extend(b" jos\xe9\n@revoked ");
        bytes.extend(line("*", &key(42)).as_bytes());
        std::fs::write(&file, bytes).unwrap();
        let read = read_known_files(&[file]).unwrap();
        let mut known = KnownHosts::parse(&read, Unknown::Reject);
        let mut verdict = |seed| known.check("host.example", 22, &offered(key(seed)));
        assert_eq!(verdict(41), Verdict::Known);
        assert_eq!(verdict(43), Verdict::Changed);
        assert_eq!(verdict(42), Verdict::Revoked);
    }

    /// What was connected and comes back while they cannot be read tries
    /// again, instead of being given up on: there is room again in a moment.
    #[cfg(unix)]
    #[test]
    fn known_hosts_that_cannot_be_read_are_a_passing_failure() {
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        // A link to itself: neither missing nor out of bounds.
        let file = temp.path().join("known_hosts");
        std::os::unix::fs::symlink(&file, &file).unwrap();
        let mut hop = Plan::for_address(
            "host.example",
            None,
            None,
            openward_vault::proto::Protocol::Ssh,
            &Local::from_env(),
        )
        .hops
        .remove(0);
        hop.known_hosts = vec![file.clone()];
        match known_hosts(&app.vault, &app.security, &hop) {
            Err(Failure::Network {
                message,
                cause: NetCause::KnownHosts,
                ..
            }) => assert!(message.contains(&*file.to_string_lossy()), "{message}"),
            _ => panic!("it is not known what they say"),
        }
        // The same right after the key was accepted, when they are read again.
        let refused = Mutex::new(Some(KeyRefusal::Unread("os error 24".into())));
        let error = anyhow::Error::new(UntrustedHost(Verdict::Unknown));
        assert!(matches!(
            open_failure(&hop, &error, &refused, &KnownTexts::default()),
            Failure::Network { cause: NetCause::KnownHosts, message, .. } if message == "os error 24"
        ));
    }

    #[test]
    fn rotation_carries_custom_file_keys_and_is_atomic_on_failure() {
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let (old, new) = (key(31), key(32));
        let line = format!(
            "[host.example]:2222,other.example {}",
            old.to_openssh().unwrap()
        );
        let file = temp.path().join("custom_known_hosts");
        std::fs::write(&file, &line).unwrap();
        let files = read_known_files(std::slice::from_ref(&file)).unwrap();
        let texts = KnownTexts::of(&app.vault(), files);
        let previous = texts.previous("host.example", 2222, &new);
        assert_eq!(previous[0].source, KeySource::OpenSsh);
        app.rotate_host_key(
            "host.example",
            2222,
            &new.to_openssh().unwrap(),
            &previous.iter().map(|p| p.key.clone()).collect::<Vec<_>>(),
        )
        .unwrap();
        let persisted = app.vault().known_hosts_text();
        let mut known = KnownHosts::parse(&format!("{persisted}\n{line}"), Unknown::Reject);
        assert_eq!(
            known.check("host.example", 2222, &offered(old.clone())),
            Verdict::Revoked
        );
        assert_eq!(
            known.check("host.example", 2222, &offered(new.clone())),
            Verdict::Known
        );
        assert_eq!(
            known.check("other.example", 22, &offered(old)),
            Verdict::Known
        );
        // Neither the file nor trust for a different port is rewritten.
        assert_eq!(
            known.check("host.example", 22, &offered(new.clone())),
            Verdict::Unknown
        );
        assert_eq!(std::fs::read_to_string(file).unwrap(), line);
        let conn = rusqlite::Connection::open(temp.path().join("vault.db")).unwrap();
        conn.execute_batch("CREATE TABLE failures (n INTEGER); INSERT INTO failures VALUES (0); CREATE TRIGGER reject_second BEFORE INSERT ON items BEGIN UPDATE failures SET n=n+1; SELECT CASE WHEN (SELECT n FROM failures)=2 THEN RAISE(FAIL, 'second write failed') END; END;").unwrap();
        assert!(
            app.rotate_host_key("HOST.EXAMPLE", 2222, &key(33).to_openssh().unwrap(), &[])
                .is_err()
        );
        assert_eq!(app.vault().known_hosts_text(), persisted);
        drop(conn);
        drop(app);
        assert_eq!(
            Vault::open(&temp.path().join("vault.db"))
                .unwrap()
                .known_hosts_text(),
            persisted
        );
    }

    #[test]
    fn rotation_revokes_residual_pattern_keys_for_only_the_selected_host() {
        let temp = tempfile::tempdir().unwrap();
        let app = App::open_as(temp.path(), Local::from_env()).unwrap();
        let (old, new) = (key(11), key(12));
        app.vault()
            .create(Data::KnownHost(KnownHost {
                hosts: "*.example.org,!excluded.example.org".into(),
                key: old.to_openssh().unwrap(),
                ..KnownHost::default()
            }))
            .unwrap();
        app.trust_host_key("Node.Example.org", 22, &new.to_openssh().unwrap())
            .unwrap();
        let mut known = KnownHosts::parse(&app.vault().known_hosts_text(), Unknown::Reject);
        assert_eq!(
            known.check("node.example.org", 22, &offered(old.clone())),
            Verdict::Revoked
        );
        assert_eq!(
            known.check("node.example.org", 22, &offered(new)),
            Verdict::Known
        );
        assert_eq!(
            known.check("other.example.org", 22, &offered(old.clone())),
            Verdict::Known
        );
        assert_eq!(
            known.check("excluded.example.org", 22, &offered(old)),
            Verdict::Unknown
        );
    }
}
