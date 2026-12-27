//! Running a [`Plan`]: hop by hop, trusting host keys by policy and
//! authenticating the way OpenSSH does, asking the user when needed.
//!
//! Authentication order per hop:
//! 1. `none`, which also tells which methods the server takes;
//! 2. public keys: the agent's keys that match an identity file, the
//!    agent's other keys (unless `IdentitiesOnly`), then the identity files
//!    not offered through the agent, each with its certificate first if it
//!    has one (`CertificateFile`, or `<key>-cert.pub`);
//! 3. keyboard-interactive, with the questions shown to the user;
//! 4. password.
//!
//! A method the server accepts only in part ("partial success") moves on to
//! the next one, which is how publickey + 2FA works.

use std::future::pending;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use openward_ssh::client::{
    self as ssh, Agent, AgentRefused, Hop as Transport, HostKeyHook, HostKeyQuery, Kbd, KeyError,
    Options, Outcome, Session, SignFn, Target, UntrustedHost,
};
use openward_ssh::known_hosts::{KnownHosts, Unknown, Verdict};
use openward_ssh::proxy::ProxyAuthRequired;
use openward_ssh::russh::MethodKind;
use openward_ssh::russh::keys::{
    Certificate, HashAlg, PrivateKey, PublicKey, PublicKeyOrCertificate,
};
use openward_vault::proto::{Data, HostKeyPolicy, ItemId};
use openward_vault::{Doubt, Vault};
use tokio::sync::{Notify, watch};
use zeroize::Zeroizing;

use crate::events::{
    Answer, ChangedKey, Event, EventSink, Failure, KeySource, PreviousKey, Prompt, Prompts,
    Question, Stage,
};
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
    /// connect, and those that were coming back.
    pub async fn autostart(&self, plan: &Plan, live: &Arc<crate::live::Live>) {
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
            self.tunnels.autostart(live, forwards).await;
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
        let answer = self.ask(prompt).await;
        if s.is_closed() && !matches!(answer, Answer::Cancel) {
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
    fn known_hosts(&self, files: &[PathBuf]) -> Result<KnownTexts, Failure> {
        known_hosts(&self.vault, &self.security, files)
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
    files: &[PathBuf],
) -> Result<KnownTexts, Failure> {
    let gate = security.gate();
    let _permission = gate.read().map_err(|e| Failure::Other(e.to_string()))?;
    let openssh = read_known_files(files);
    Ok(KnownTexts::of(&lock(vault), openssh))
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
        let Ok(texts) = known_hosts(vault, security, &hop.known_hosts) else {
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

fn read_known_files(files: &[PathBuf]) -> String {
    files
        .iter()
        .filter_map(|f| std::fs::read_to_string(f).ok())
        .collect::<Vec<_>>()
        .join("\n")
}

#[derive(Debug)]
enum KeyRefusal {
    Query(Box<HostKeyQuery>),
    Changed(Box<HostKeyQuery>, Vec<PreviousKey>),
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
        let texts = ctx.known_hosts(&hop.known_hosts)?;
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

/// Decides on keys `known_hosts` does not vouch for, by the hop's policy.
/// Refused queries are kept to explain the failure.
///
/// While the vault has rows that do not open, a host that looks new may be
/// one whose key was known, changed or revoked: nothing is accepted without
/// asking, and the question says so (spec/vault-sqlite-v2.md, «Host keys in
/// doubt»).
///
/// It runs in the connection's own task, which does not end with the one that
/// connects: when that is gone (`here` closes), so is the question.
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
                let openssh = read_known_files(&files);
                if let Err(why) = learn_key(&mut lock(&ctx.vault), &openssh, q) {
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
    // security key that did not sign.
    let mut why = Why::default();
    let failed = |methods: &[MethodKind], why: &Why| Failure::AuthFailed {
        label: hop.label.clone(),
        user: user.to_owned(),
        methods: methods.iter().map(|m| <&str>::from(m).to_owned()).collect(),
        expired_certificate: why.expired.clone(),
        security_key: why.security_key,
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
            return Err(failed(&methods, &why));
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
                return Err(failed(&methods, &why));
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
    security_key: Option<crate::events::SecurityKeyProblem>,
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
        .filter(|p| {
            p.is_file()
                || crate::vault_keys::reference(p).is_some()
                || crate::enclave::reference(p).is_some()
        })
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
    let mut offered: Vec<PublicKey> = Vec::new();

    let mut agent = match &hop.agent {
        Some(socket) => Agent::connect(socket).await.ok(),
        None => None,
    };
    let held = match &mut agent {
        Some(agent) => agent.keys().await.unwrap_or_default(),
        None => Vec::new(),
    };
    // One that is closed or locked has none until someone opens it. Nobody
    // was asked anything, though: where someone is there, it does not count.
    if hop.agent.is_some()
        && held.is_empty()
        && let Some(asked) = &ctx.unattended
    {
        asked.store(true, Ordering::Relaxed);
    }
    if let Some(mut agent) = agent {
        let keys = held
            .into_iter()
            .filter(|key| {
                !files.iter().any(|(path, p)| {
                    crate::enclave::reference(path).is_some()
                        && p.as_ref().is_some_and(|p| p.key_data() == key.key_data())
                })
            })
            .collect::<Vec<_>>();
        let listed = |k: &PublicKey| {
            files
                .iter()
                .any(|(_, p)| p.as_ref().is_some_and(|p| p.key_data() == k.key_data()))
        };
        let (mut order, others): (Vec<_>, Vec<_>) = keys.into_iter().partition(|k| listed(k));
        if !hop.identities_only {
            order.extend(others);
        }
        for key in order {
            if s.is_closed() {
                return Ok(last);
            }
            let outcome = match s.auth_agent(user, &mut agent, key.clone()).await {
                Ok(outcome) => outcome,
                Err(e) => match e.downcast_ref::<AgentRefused>() {
                    // Not this one (a denied confirmation, a locked
                    // agent): the next may do.
                    Some(AgentRefused::Refused(_)) => {
                        ctx.nobody_there();
                        continue;
                    }
                    // Its answer may still come: the files are next.
                    Some(AgentRefused::Silent(_)) => {
                        ctx.nobody_there();
                        break;
                    }
                    None => return Err(network(hop)(e)),
                },
            };
            offered.push(key);
            if !rejected(&outcome) {
                return Ok(outcome);
            }
            last = outcome;
        }
    }

    for (path, public) in files {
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
            ctx.sink.send(Event::Stage {
                hop: at.0,
                hops: at.1,
                label,
                stage: Stage::TouchId,
            });
            let signer =
                crate::enclave::signer(Arc::clone(&ctx.enclave), d, Arc::clone(&gate), epoch);
            let here = ctx.clone();
            // Called if the server knows the key; if not, the next may do.
            let sign: SignFn = Arc::new(move |data: &[u8]| {
                if here.nobody_there() || !here.is_the_one() {
                    return Err(crate::enclave::Error::Cancelled.into());
                }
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
        if public
            .as_ref()
            .is_some_and(|p| offered.iter().any(|o| o.key_data() == p.key_data()))
        {
            continue;
        }
        let Some(key) = load_key(s, path, hop, ctx).await? else {
            continue;
        };
        if openward_fido::is_security_key(&key) {
            // As one that is not plugged in: the next may do.
            if ctx.nobody_there() {
                continue;
            }
            match security_key(s, hop, ctx, path, key, at).await? {
                Ok(outcome) if !rejected(&outcome) => return Ok(outcome),
                Ok(outcome) => last = outcome,
                Err(problem) => why.security_key = Some(problem),
            }
            continue;
        }
        let key = Arc::new(key);
        let source = crate::vault_keys::source_path(&lock(&ctx.vault), path);
        let found = certificate_for(
            &key,
            source.as_deref().unwrap_or(path),
            &hop.certificate_files,
        );
        let found = found.filter(|(cert, cert_path)| {
            let valid = in_force(cert);
            if !valid {
                why.expired = Some(cert_path.display().to_string());
            }
            valid
        });
        if let Some((cert, _)) = found {
            let outcome = s
                .auth_cert(user, Arc::clone(&key), cert)
                .await
                .map_err(network(hop))?;
            if !rejected(&outcome) {
                return Ok(outcome);
            }
        }
        let outcome = s.auth_key(user, key).await.map_err(network(hop))?;
        if !rejected(&outcome) {
            return Ok(outcome);
        }
        last = outcome;
    }
    Ok(last)
}

/// `<key>.pub`, to match identity files with agent keys without
/// decrypting them.
fn public_half(private: &Path) -> Option<PublicKey> {
    let mut path = private.as_os_str().to_owned();
    path.push(".pub");
    PublicKey::read_openssh_file(Path::new(&path)).ok()
}

/// Loads a key, asking for its passphrase up to three times. `None` skips
/// it: unreadable, or the user would rather not (as ssh does on an empty
/// passphrase).
/// A key of a security key: touched (with its PIN when it was made with
/// `verify-required`), it signs. Why it did not, if it did not.
async fn security_key(
    s: &mut Session,
    hop: &Hop,
    ctx: &Ctx,
    path: &Path,
    key: PrivateKey,
    at: (usize, usize),
) -> Result<Result<Outcome, crate::events::SecurityKeyProblem>, Failure> {
    use crate::events::SecurityKeyProblem;
    let key = Arc::new(key);
    let mut pin: Option<zeroize::Zeroizing<String>> = None;
    for attempt in 0..3 {
        if openward_fido::needs_pin(&key) && pin.is_none() {
            let prompt = Prompt::SecurityKeyPin {
                key: path.display().to_string(),
                retry: attempt > 0,
            };
            let Answer::Text(mut texts) = ctx.ask_for(s, hop, prompt).await? else {
                return Err(Failure::Cancelled);
            };
            pin = texts.drain(..).next().filter(|p| !p.is_empty());
            if pin.is_none() {
                return Err(Failure::Cancelled);
            }
        }
        // The hop's place, with the key's file for a label.
        ctx.sink.send(Event::Stage {
            hop: at.0,
            hops: at.1,
            label: path.display().to_string(),
            stage: Stage::TouchKey,
        });
        let (auth, signing_key, given) = (
            Arc::clone(&ctx.security_keys),
            Arc::clone(&key),
            pin.clone(),
        );
        let problem = Arc::new(Mutex::new(None));
        let said = Arc::clone(&problem);
        let asked = ctx.login.is_some_and(|login| ctx.logins.has_asked(login));
        let here = ctx.clone();
        // Called if the server knows the key.
        let sign: SignFn = Arc::new(move |data: &[u8]| {
            if !here.is_the_one() {
                anyhow::bail!("another login has it touched");
            }
            openward_fido::sign(
                &*auth,
                &signing_key,
                data,
                given.as_deref().map(String::as_str),
            )
            .map_err(|e| {
                *lock(&said) = Some(e.clone());
                anyhow::Error::new(e)
            })
        });
        let signed = s
            .auth_signed(&hop.user, key.public_key().clone(), sign)
            .await;
        let failed = lock(&problem).take();
        match (signed, failed) {
            (Ok(outcome), _) => return Ok(Ok(outcome)),
            (Err(_), Some(openward_fido::FidoError::WrongPin)) => pin = None,
            (Err(_), Some(e)) => {
                use openward_fido::FidoError::{NoAccess, NoKey, TooManyKeys};
                // It did not get to blink.
                if matches!(e, NoKey | TooManyKeys | NoAccess)
                    && !asked
                    && let Some(login) = ctx.login
                {
                    ctx.logins.asked_nothing(login);
                }
                return Ok(Err(SecurityKeyProblem::of(&e)));
            }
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
    /// As ssh does with one it cannot read: the next one.
    Skip,
    Stop(Failure),
}

fn load_material(
    path: &Path,
    hop: &Hop,
    ctx: &Ctx,
    phrase: Option<&str>,
) -> Result<PrivateKey, NotLoaded> {
    use crate::vault_keys::{DecodeError, Unavailable, decode};
    if crate::vault_keys::reference(path).is_none() {
        return ssh::load_key(path, phrase).map_err(|e| match e {
            KeyError::Encrypted => NotLoaded::Encrypted,
            KeyError::WrongPassphrase => NotLoaded::WrongPassphrase,
            KeyError::Unreadable(_) => NotLoaded::Skip,
        });
    }
    let gate = ctx.security.gate();
    let cancelled = |_| NotLoaded::Stop(Failure::Cancelled);
    let ticket = gate.ticket().map_err(cancelled)?;
    let key = decode(&lock(&ctx.vault), path, phrase);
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
async fn load_key(
    s: &mut Session,
    path: &Path,
    hop: &Hop,
    ctx: &Ctx,
) -> Result<Option<PrivateKey>, Failure> {
    let consent_epoch = ctx.security.gate().ticket().ok();
    match load_material(path, hop, ctx, None) {
        Ok(key) => return Ok(Some(key)),
        Err(NotLoaded::Encrypted) => {}
        Err(NotLoaded::Stop(failure)) => return Err(failure),
        Err(_) => return Ok(None),
    }
    let binding = phrase_binding(path, ctx);
    if let Some(binding) = &binding
        && let Some(secret) = ctx.saved(openward_vault::SecretKind::Passphrase, binding)
        && let Ok(key) = load_material(path, hop, ctx, Some(&secret))
    {
        return Ok(Some(key));
    }
    for attempt in 0..3 {
        let prompt = Prompt::Passphrase {
            key: path.display().to_string(),
            retry: attempt > 0,
        };
        let Some((texts, remember)) = ctx.ask_for(s, hop, prompt).await?.texts() else {
            return Ok(None);
        };
        let Some(phrase) = texts.first().filter(|p| !p.is_empty()) else {
            return Ok(None);
        };
        match load_material(path, hop, ctx, Some(phrase)) {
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
                return Ok(Some(key));
            }
            Err(NotLoaded::WrongPassphrase) => continue,
            Err(NotLoaded::Stop(failure)) => return Err(failure),
            Err(_) => return Ok(None),
        }
    }
    Ok(None)
}

/// The certificate for `key`: one of `explicit`, or `<key>-cert.pub`.
/// The certificate that goes with `key`, and where it is: one of those
/// named, or `<key>-cert.pub`.
fn certificate_for(
    key: &PrivateKey,
    path: &Path,
    explicit: &[PathBuf],
) -> Option<(Certificate, PathBuf)> {
    let mut implicit = path.as_os_str().to_owned();
    implicit.push("-cert.pub");
    explicit
        .iter()
        .map(|p| p.as_path())
        .chain([Path::new(&implicit)])
        .filter(|p| p.is_file())
        .filter_map(|p| {
            openward_ssh::russh::keys::load_openssh_certificate(p)
                .ok()
                .map(|c| (c, p.to_owned()))
        })
        .find(|(c, _)| c.public_key() == key.public_key().key_data())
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
        let again = matches!(&outcome, Outcome::Continue { methods, .. }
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
        let texts = ctx.known_hosts(&hop.known_hosts).unwrap();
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

    /// A server that takes `good` and nothing else, and what logging in to
    /// it with `files` ends in: the failure, the questions asked (but for
    /// its host key, in doubt while a row does not open) and the keys it was
    /// shown.
    fn log_in(
        app: &Arc<App>,
        good: &PublicKey,
        files: &[&str],
    ) -> (Option<Failure>, Vec<Prompt>, usize) {
        use openward_ssh::russh::{self, server};
        use std::sync::atomic::{AtomicUsize, Ordering};
        struct Server(PublicKey, Arc<AtomicUsize>);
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
                Ok(server::Auth::Accept)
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
        let server = Server(good.clone(), Arc::clone(&shown));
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
            hop.identity_files = files.iter().map(PathBuf::from).collect();
            let mut config = server::Config {
                auth_rejection_time: std::time::Duration::ZERO,
                ..server::Config::default()
            };
            config
                .keys
                .push(PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32])));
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

    /// A key of the vault that is damaged is said to be, not passed over in
    /// silence nor asked a passphrase; one that was deleted is as a file
    /// that is gone: the next one is tried (DT-148).
    #[test]
    fn a_damaged_key_of_the_vault_stops_the_login_and_a_deleted_one_does_not() {
        use crate::keys::{KeyState, StoredKeys, key_info};
        use openward_vault::SecretKind;
        let temp = tempfile::tempdir().unwrap();
        let password = b"public test password";
        drop(
            Vault::create_encrypted(
                &temp.path().join("vault.db"),
                password,
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
            )
            .unwrap(),
        );
        let open = || {
            let local = Local {
                home: temp.path().into(),
                user: "fixture".into(),
                ssh_dir: temp.path().join("ssh"),
                system_ssh_dir: temp.path().join("system"),
                agent: None,
            };
            let app = Arc::new(App::open_as(temp.path(), local).unwrap());
            app.security().unlock(password).unwrap();
            app
        };
        let app = open();
        let make = |name: &str| {
            let kind = crate::keychain::NewKey::Ed25519;
            crate::vault_keys::generate(&mut app.vault(), name, kind, "", None).unwrap()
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
        let app = open();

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
        let texts = KnownTexts::of(&app.vault(), read_known_files(std::slice::from_ref(&file)));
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
