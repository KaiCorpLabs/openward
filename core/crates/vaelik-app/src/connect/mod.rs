//! Running a [`Plan`]: hop by hop, trusting host keys by policy and
//! authenticating the way OpenSSH does, asking the user when needed.

mod auth;
mod trust;

pub(crate) use trust::{reusable, reusable_live};

use std::future::pending;
use std::pin::pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use tokio::sync::{Notify, watch};
use vaelik_ssh::client::{self as ssh, BannerHook, Hop as Transport, Options, Session, Target};
use vaelik_vault::Vault;
use vaelik_vault::proto::{Data, ItemId};
use zeroize::Zeroizing;

use crate::events::{Answer, Event, EventSink, Failure, Prompt, Prompts, Stage};
use crate::live::{Live, Registry};
use crate::local::Local;
use crate::login::{self, Logins};
use crate::plan::{Hop, Plan};
use crate::system;
use crate::tunnels::Tunnels;
use auth::authenticate;
use trust::{KnownTexts, host_key_hook, known_hosts, open_failure};

/// Everything a connection needs from the app.
#[derive(Clone)]
pub(crate) struct Ctx {
    pub vault: Arc<Mutex<Vault>>,
    pub security: Arc<crate::security::VaultSession>,
    pub local: Local,
    /// What talks to security keys: the one plugged in.
    pub security_keys: Arc<dyn vaelik_fido::Authenticator>,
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
    pub transfers: vaelik_sftp::Transfers,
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
    fn saved(&self, kind: vaelik_vault::SecretKind, binding: &str) -> Option<Zeroizing<String>> {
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
        kind: vaelik_vault::SecretKind,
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
    /// Vaelik's trusted keys, and OpenSSH's in `files`.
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
) -> Result<(Vec<Session>, vaelik_ssh::client::Stream), Failure> {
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
        match vaelik_ssh::client::open_stream(&target, transport, hop.connect_timeout).await {
            Ok(stream) => return Ok((sessions, stream)),
            Err(vaelik_ssh::Error::ProxyAuthRequired) if asked < 3 => {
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
                Err(vaelik_ssh::Error::ProxyAuthRequired) if asked < 3 => {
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

/// Asks for the proxy's password (and its user, if none is set) into `p`.
async fn proxy_login(
    p: &mut vaelik_ssh::proxy::Proxy,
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

#[cfg(test)]
mod tests;
