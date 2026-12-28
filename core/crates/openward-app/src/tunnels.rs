//! Saved tunnels, opened over the host's connection: the one a terminal or
//! a browser has up, or one of their own. An open tunnel keeps that
//! connection alive; closing it lets go.
//!
//! When the connection drops, a tunnel opened by hand comes back by itself
//! ([`open`]): over the connection to its host that is up by then, or one of
//! its own, tried again as terminals do ([`Reconnect`]). Nobody is there to
//! answer questions, so a login that has any leaves it waiting for a
//! terminal, a browser or another tunnel to connect to its host. It is over
//! when it is closed, or when what fails is not the network. One that opened
//! on connect closes, and comes back with the next connection to its host.
//!
//! The UI asks for [`Tunnels::states`] when [`Tunnels::set_waker`] says
//! something changed: a state, or a tunnel's connections.

use std::collections::HashMap;
use std::future::{Future, pending};
use std::io::ErrorKind;
use std::net::{IpAddr, SocketAddr};
use std::pin::pin;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use openward_ssh::forward::RemoteForward;
use openward_vault::Vault;
use openward_vault::proto::{ForwardKind, ItemId, PortForward};
use tokio::net::{TcpListener, TcpStream};
use tokio::runtime::Handle;
use tokio::sync::{Notify, OwnedMutexGuard};
use tokio::task::{AbortHandle, JoinHandle, JoinSet};

use crate::connect::{self, Ctx, For, lock};
use crate::events::{Event, EventSink, Failure};
use crate::live::Live;
use crate::plan::Plan;
use crate::reconnect::{Ended, Reconnect, unplannable};
use crate::terminal::Waker;

/// Tells the UI that a tunnel changed.
#[derive(Clone, Default)]
struct Changes(Arc<Mutex<Option<Waker>>>);

impl Changes {
    fn tell(&self) {
        if let Some(wake) = &*lock(&self.0) {
            wake();
        }
    }
}

/// How often an open tunnel checks that its connection is still there.
const WATCH: Duration = Duration::from_secs(1);

/// How long an opening waits for the port that the one before had: a server
/// may say nothing.
const LET_GO: Duration = Duration::from_secs(2);

/// How often a server is asked again for a port that it keeps for the
/// connection that was lost, and how many times: a quarter of an hour.
const HELD_WAIT: Duration = Duration::from_secs(10);
const HELD: u32 = 90;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TunnelState {
    Closed,
    /// Connecting to its host, or starting to listen.
    Opening,
    Open {
        /// The port it listens on (here, or on the server for a remote one).
        port: u16,
        /// Connections going through it now.
        connections: u32,
    },
    /// Its connection went away, and it opens again by itself.
    Reconnecting {
        /// Logging in takes an answer: it does not try on its own, but
        /// opens once something else connects to its host.
        waiting: bool,
    },
    Failed {
        error: TunnelError,
        /// It was opening on its own, as its host connected.
        on_connect: bool,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TunnelError {
    /// The port is taken: here, or on the server for a remote tunnel (or
    /// the server does not allow forwarding).
    PortInUse {
        port: u16,
        remote: bool,
    },
    /// The address to listen on does not exist here.
    BadAddress(String),
    /// No connection to its host.
    Connection(Failure),
    /// The connection went away.
    Lost,
    Other(String),
}

impl std::fmt::Display for TunnelError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::PortInUse {
                port,
                remote: false,
            } => write!(f, "port {port} is in use here"),
            Self::PortInUse { port, remote: true } => {
                write!(f, "the server did not open port {port}")
            }
            Self::BadAddress(a) => write!(f, "cannot listen on {a}"),
            Self::Connection(failure) => write!(f, "{failure}"),
            Self::Lost => write!(f, "the connection was lost"),
            Self::Other(m) => write!(f, "{m}"),
        }
    }
}

/// An open tunnel: what it listens with, and the connection it holds.
struct Running {
    live: Arc<Live>,
    runtime: Handle,
    /// The opening that made it.
    ticket: u64,
    port: u16,
    active: Arc<AtomicU32>,
    /// One per listener (a remote tunnel has one, for the server's); each
    /// holds its connections, which go with it.
    tasks: Vec<JoinHandle<()>>,
    /// A remote tunnel's address and port on the server, to cancel it.
    remote: Option<(String, u32)>,
    /// Its place in [`State::ports`].
    held: Option<OwnedMutexGuard<()>>,
}

impl Drop for Running {
    /// Stops it. The next opening of the tunnel waits until its port is free
    /// to listen on again, here or on the server.
    fn drop(&mut self) {
        let tasks = std::mem::take(&mut self.tasks);
        for t in &tasks {
            t.abort();
        }
        let live = &self.live;
        let remote = self.remote.take().map(|at| (at, Arc::clone(live)));
        if tasks.is_empty() && remote.is_none() {
            return;
        }
        let held = self.held.take();
        self.runtime.spawn(async move {
            // What took a remote one's connections is gone first.
            for t in tasks {
                let _ = t.await;
            }
            if let Some(((address, port), live)) = remote {
                live.target().cancel_remote_forward(&address, port).await;
            }
            drop(held);
        });
    }
}

/// A tunnel opened by hand: it is to be open until it is closed.
struct Wanted {
    host: ItemId,
    ticket: u64,
    /// Told when something connects to its host.
    wake: Arc<Notify>,
    /// What opens it and keeps it open.
    task: Option<AbortHandle>,
}

/// An opening that starts.
pub(crate) struct Opening {
    ticket: u64,
    /// It was coming back by itself.
    again: bool,
    wake: Arc<Notify>,
}

impl Opening {
    pub fn ticket(&self) -> u64 {
        self.ticket
    }
}

#[derive(Default)]
struct State {
    running: HashMap<ItemId, Running>,
    /// What the others last did: opening, coming back, failed, closed.
    other: HashMap<ItemId, TunnelState>,
    wanted: HashMap<ItemId, Wanted>,
    /// Each tunnel's latest opening or closing. An opening that is no
    /// longer the latest when it is done (closed meanwhile, or opened
    /// again) lets go of what it opened.
    tickets: HashMap<ItemId, u64>,
    next: u64,
    /// Whose turn it is to log in to each host.
    turns: HashMap<ItemId, Arc<tokio::sync::Mutex<()>>>,
    /// Held by what each tunnel has open, until its port is free again.
    ports: HashMap<ItemId, Arc<tokio::sync::Mutex<()>>>,
}

impl State {
    fn ticket(&mut self, id: ItemId) -> u64 {
        self.next += 1;
        self.tickets.insert(id, self.next);
        self.next
    }

    fn current(&self, id: ItemId, ticket: u64) -> bool {
        self.tickets.get(&id) == Some(&ticket)
    }

    /// Not to be open any more: what was opening it stops where it is, and
    /// its question is withdrawn.
    fn unwant(&mut self, id: ItemId) {
        if let Some(task) = self.wanted.remove(&id).and_then(|w| w.task) {
            task.abort();
        }
    }
}

#[derive(Clone)]
pub(crate) struct Tunnels {
    runtime: Handle,
    state: Arc<Mutex<State>>,
    changes: Changes,
}

/// Where to listen: loopback unless the tunnel says otherwise.
fn listen_address(spec: &PortForward, remote: bool) -> String {
    let address = spec.listen_address.as_deref().unwrap_or_default().trim();
    if address.is_empty() || address.eq_ignore_ascii_case("localhost") {
        return if remote { "localhost" } else { "127.0.0.1" }.into();
    }
    match address {
        "*" => if remote { "" } else { "0.0.0.0" }.into(),
        a => a.trim_start_matches('[').trim_end_matches(']').into(),
    }
}

/// Who a tunnel lets in, by where it listens: on this computer, or on the
/// server for a remote one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ListenScope {
    /// Only the machine that listens.
    Loopback,
    /// All its addresses: anyone on its networks.
    Network,
    /// One address that is neither: whoever reaches it.
    Address,
}

/// The scope of `spec`, read from the very address it listens at.
pub(crate) fn listen_scope(spec: &PortForward) -> ListenScope {
    let address = listen_address(spec, spec.kind == ForwardKind::Remote);
    // What a remote one asks of the server by name.
    match address.as_str() {
        "" => return ListenScope::Network,
        "localhost" => return ListenScope::Loopback,
        _ => {}
    }
    match address.parse::<IpAddr>().map(|ip| ip.to_canonical()) {
        Ok(ip) if ip.is_loopback() => ListenScope::Loopback,
        Ok(ip) if ip.is_unspecified() => ListenScope::Network,
        _ => ListenScope::Address,
    }
}

/// Where a local tunnel listens here: the address, and on loopback the
/// IPv6 one too, which `localhost` may well resolve to first.
fn local_addresses(spec: &PortForward) -> Vec<String> {
    let address = listen_address(spec, false);
    if address == "127.0.0.1" {
        vec![address, "::1".into()]
    } else {
        vec![address]
    }
}

impl Tunnels {
    pub fn new(runtime: Handle) -> Self {
        Self {
            runtime,
            state: Arc::default(),
            changes: Changes::default(),
        }
    }

    /// Called (from any thread) when a tunnel's state or its connections
    /// change.
    pub fn set_waker(&self, wake: Waker) {
        *lock(&self.changes.0) = Some(wake);
    }

    /// The state of every tunnel the app has touched; the rest are closed.
    pub fn states(&self) -> HashMap<ItemId, TunnelState> {
        let s = lock(&self.state);
        let mut out = s.other.clone();
        for (id, r) in &s.running {
            out.insert(
                *id,
                TunnelState::Open {
                    port: r.port,
                    connections: r.active.load(Ordering::Relaxed),
                },
            );
        }
        out
    }

    /// Starts opening it; `by_hand`, for its host, to keep it open from then
    /// on. `None` if it is open or opening already, or comes back by itself
    /// and this is not by hand.
    pub fn begin(&self, id: ItemId, by_hand: Option<ItemId>) -> Option<Opening> {
        let mut s = lock(&self.state);
        // One whose connection is gone is not open, noticed or not.
        let open = |r: &Running| !r.live.is_closed();
        if s.running.get(&id).is_some_and(open)
            || s.other.get(&id) == Some(&TunnelState::Opening)
            || (by_hand.is_none() && s.wanted.contains_key(&id))
        {
            return None;
        }
        // What was left of it on a connection that is gone.
        let stale = s.running.remove(&id);
        s.unwant(id);
        let ticket = s.ticket(id);
        let before = s.other.insert(id, TunnelState::Opening);
        let wake = Arc::new(Notify::new());
        if let Some(host) = by_hand {
            let wanted = Wanted {
                host,
                ticket,
                wake: Arc::clone(&wake),
                task: None,
            };
            s.wanted.insert(id, wanted);
        }
        drop(s);
        self.changes.tell();
        Some(Opening {
            ticket,
            again: stale.is_some() || matches!(before, Some(TunnelState::Reconnecting { .. })),
            wake,
        })
    }

    /// `task` carries out the opening `ticket`: it ends with it.
    pub fn set_task(&self, id: ItemId, ticket: u64, task: AbortHandle) {
        let mut s = lock(&self.state);
        match s.wanted.get_mut(&id).filter(|w| w.ticket == ticket) {
            Some(wanted) => wanted.task = Some(task),
            // Closed meanwhile, or over already.
            None => task.abort(),
        }
    }

    /// The tunnel of `ticket` failed, opening or open, if that is still the
    /// latest: it does not come back by itself. `on_connect` marks it as one
    /// of those opened as the host connected.
    pub fn fail(&self, id: ItemId, ticket: u64, error: TunnelError, on_connect: bool) {
        let mut s = lock(&self.state);
        if !s.current(id, ticket) {
            return;
        }
        let running = s.running.remove(&id);
        // Its task is not aborted: it may be the one that says so.
        s.wanted.remove(&id);
        s.other
            .insert(id, TunnelState::Failed { error, on_connect });
        drop(s);
        drop(running);
        self.changes.tell();
    }

    /// Closes it, if open, and forgets it (it was deleted).
    pub fn forget(&self, id: ItemId) {
        let mut s = lock(&self.state);
        let running = s.running.remove(&id);
        s.unwant(id);
        s.other.remove(&id);
        s.tickets.remove(&id);
        s.ports.remove(&id);
        drop(s);
        drop(running);
        self.changes.tell();
    }

    /// Closes it, if open, opening or coming back. The connection goes too,
    /// unless something else uses it.
    pub fn close(&self, id: ItemId) {
        let mut s = lock(&self.state);
        let running = s.running.remove(&id);
        s.unwant(id);
        s.ticket(id);
        s.other.insert(id, TunnelState::Closed);
        drop(s);
        drop(running);
        self.changes.tell();
    }

    /// Opens `spec` over `live`, for the opening `ticket` (from
    /// [`Tunnels::begin`]). If it cannot, why; `None` if it was closed or
    /// opened again meanwhile.
    async fn open_on(
        &self,
        id: ItemId,
        ticket: u64,
        spec: &PortForward,
        live: &Arc<Live>,
    ) -> Result<(), Option<TunnelError>> {
        // Closed and opened again at once, the port may not be free yet.
        let port = Arc::clone(lock(&self.state).ports.entry(id).or_default());
        let held = tokio::time::timeout(LET_GO, port.lock_owned()).await.ok();
        // Closed while it connected: it does not take the port, not even
        // for the moment that letting it go would last.
        if !lock(&self.state).current(id, ticket) {
            return Err(None);
        }
        let running = self.listen(id, ticket, spec, live, held).await;
        let mut s = lock(&self.state);
        if !s.current(id, ticket) {
            // Not to be left open.
            drop(s);
            drop(running);
            return Err(None);
        }
        s.running.insert(id, running.map_err(Some)?);
        s.other.remove(&id);
        drop(s);
        self.changes.tell();
        Ok(())
    }

    /// Opens on `live` those of `forwards` that open on connect and are
    /// not open yet. Their failures stay in their state.
    pub async fn autostart(&self, live: &Arc<Live>, forwards: Vec<(ItemId, PortForward)>) {
        for (id, spec) in forwards {
            if !spec.autostarts() {
                continue;
            }
            let Some(Opening { ticket, .. }) = self.begin(id, None) else {
                continue;
            };
            match self.open_on(id, ticket, &spec, live).await {
                Ok(()) => self.watch(id, ticket),
                Err(Some(error)) => self.fail(id, ticket, error, true),
                Err(None) => {}
            }
        }
    }

    /// Something connected to `host`: its tunnels that are coming back go
    /// over that connection, now.
    pub fn wake(&self, host: ItemId) {
        for wanted in lock(&self.state).wanted.values() {
            if wanted.host == host {
                wanted.wake.notify_waiters();
            }
        }
    }

    /// The turn to log in to `host` with nobody there: its tunnels, cut
    /// together, come back over one connection.
    fn turn(&self, host: ItemId) -> Arc<tokio::sync::Mutex<()>> {
        Arc::clone(lock(&self.state).turns.entry(host).or_default())
    }

    /// Closes the tunnel when its connection goes.
    fn watch(&self, id: ItemId, ticket: u64) {
        let tunnels = self.clone();
        self.runtime.spawn(async move {
            if tunnels.lost(id, ticket, &Notify::new()).await {
                tunnels.fail(id, ticket, TunnelError::Lost, false);
            }
        });
    }

    /// Waits until the connection of the open tunnel goes: looking every
    /// [`WATCH`], and when it is woken. False if it stops being open first.
    async fn lost(&self, id: ItemId, ticket: u64, wake: &Notify) -> bool {
        loop {
            tokio::select! {
                () = tokio::time::sleep(WATCH) => {}
                () = wake.notified() => {}
            }
            let s = lock(&self.state);
            match s.running.get(&id).filter(|r| r.ticket == ticket) {
                None => return false,
                Some(running) if running.live.is_closed() => return true,
                Some(_) => {}
            }
        }
    }

    /// The tunnel is coming back; what it had open goes. False if it was
    /// closed, or opened again, meanwhile.
    fn reconnecting(&self, id: ItemId, ticket: u64, waiting: bool) -> bool {
        let mut s = lock(&self.state);
        if !s.current(id, ticket) {
            return false;
        }
        s.other.insert(id, TunnelState::Reconnecting { waiting });
        let running = s.running.remove(&id);
        drop(s);
        drop(running);
        self.changes.tell();
        true
    }

    /// Marks the tunnel of `ticket` failed when one of its listeners stops
    /// for good.
    fn on_stop(&self, id: ItemId, ticket: u64) -> impl Fn(std::io::Error) + Send + 'static {
        let tunnels = self.clone();
        move |error| {
            let open = lock(&tunnels.state).running.contains_key(&id);
            if open {
                tunnels.fail(id, ticket, TunnelError::Other(error.to_string()), false);
            }
        }
    }

    async fn listen(
        &self,
        id: ItemId,
        ticket: u64,
        spec: &PortForward,
        live: &Arc<Live>,
        held: Option<OwnedMutexGuard<()>>,
    ) -> Result<Running, TunnelError> {
        let active = Arc::new(AtomicU32::new(0));
        let counted = Counted {
            active: Arc::clone(&active),
            changes: self.changes.clone(),
        };
        let mut running = Running {
            live: Arc::clone(live),
            runtime: self.runtime.clone(),
            ticket,
            port: spec.listen_port,
            active,
            tasks: Vec::new(),
            remote: None,
            held,
        };
        match spec.kind {
            ForwardKind::Remote => {
                let address = listen_address(spec, true);
                let dest = spec.dest_host.clone().unwrap_or_default();
                let dest_port = spec.dest_port.unwrap_or(0);
                let asked = live
                    .target()
                    .remote_forward_on(&address, u32::from(spec.listen_port))
                    .await;
                let Ok(forward) = asked else {
                    // Cut as it was asked, the port has nothing to do with it.
                    return Err(if live.is_gone().await {
                        TunnelError::Lost
                    } else {
                        TunnelError::PortInUse {
                            port: spec.listen_port,
                            remote: true,
                        }
                    });
                };
                running.remote = Some((address, forward.port));
                running.tasks.push(
                    self.runtime
                        .spawn(serve_remote(forward, counted, dest, dest_port)),
                );
            }
            ForwardKind::Local | ForwardKind::Dynamic => {
                let mut listeners = Vec::new();
                for (i, address) in local_addresses(spec).into_iter().enumerate() {
                    let ip: IpAddr = address
                        .parse()
                        .map_err(|_| TunnelError::BadAddress(address.clone()))?;
                    // The port the first one got, when it was any.
                    let port = listeners
                        .first()
                        .and_then(|l: &TcpListener| l.local_addr().ok())
                        .map_or(spec.listen_port, |a| a.port());
                    match TcpListener::bind(SocketAddr::new(ip, port)).await {
                        Ok(listener) => listeners.push(listener),
                        // Loopback's IPv6 is a bonus: no IPv6, or taken.
                        Err(_) if i > 0 => {}
                        Err(e) => {
                            return Err(match e.kind() {
                                ErrorKind::AddrInUse | ErrorKind::PermissionDenied => {
                                    TunnelError::PortInUse {
                                        port: spec.listen_port,
                                        remote: false,
                                    }
                                }
                                ErrorKind::AddrNotAvailable => TunnelError::BadAddress(address),
                                _ => TunnelError::Other(e.to_string()),
                            });
                        }
                    }
                }
                for listener in listeners {
                    let (live, counted, stop) =
                        (Arc::clone(live), counted.clone(), self.on_stop(id, ticket));
                    let task = if spec.kind == ForwardKind::Local {
                        let host = spec.dest_host.clone().unwrap_or_default();
                        let port = u32::from(spec.dest_port.unwrap_or(0));
                        self.runtime.spawn(async move {
                            stop(
                                serve(listener, counted, |socket, peer| {
                                    local_connection(
                                        socket,
                                        peer,
                                        Arc::clone(&live),
                                        host.clone(),
                                        port,
                                    )
                                })
                                .await,
                            );
                        })
                    } else {
                        self.runtime.spawn(async move {
                            stop(
                                serve(listener, counted, |socket, _| {
                                    let live = Arc::clone(&live);
                                    async move {
                                        let _ =
                                            openward_ssh::forward::socks5(socket, live.target())
                                                .await;
                                    }
                                })
                                .await,
                            );
                        })
                    };
                    running.tasks.push(task);
                }
            }
        }
        Ok(running)
    }
}

/// Where the outcome of an opening is told, once. If the opening is cut
/// short, by closing the tunnel, that is told too: whoever asked waits for
/// one.
pub(crate) struct Outcome(Option<Arc<dyn EventSink>>);

impl Outcome {
    pub fn new(sink: &Arc<dyn EventSink>) -> Self {
        Self(Some(Arc::clone(sink)))
    }

    fn tell(&mut self, event: Event) {
        if let Some(sink) = self.0.take() {
            sink.send(event);
        }
    }
}

impl Drop for Outcome {
    fn drop(&mut self) {
        if let Some(sink) = self.0.take() {
            sink.send(Event::Closed {
                exit_code: None,
                failure: None,
            });
        }
    }
}

/// Where the events of a tunnel that comes back by itself go: whoever opened
/// it stopped listening once it was open.
struct Nobody;

impl EventSink for Nobody {
    fn send(&self, _: Event) {}
}

/// Opens a tunnel by hand, by `plan`, made with the access `epoch` to the
/// vault, and keeps it open until it is closed: that aborts this.
pub(crate) async fn open(
    ctx: Ctx,
    (id, spec): (ItemId, PortForward),
    opening: Opening,
    (plan, epoch): (Plan, u64),
    mut outcome: Outcome,
) {
    let Opening {
        ticket,
        again,
        wake,
    } = opening;
    let mut keeper = Keeper {
        id,
        ticket,
        wake,
        label: plan
            .hops
            .last()
            .map(|h| h.label.clone())
            .unwrap_or_default(),
        spec,
        epoch,
    };
    let back = again.then_some(&mut outcome);
    let down = match attempt(&ctx, &keeper, &plan, back).await {
        Ok(live) => {
            outcome.tell(Event::Connected(live.connected.clone()));
            None
        }
        // Closed: the outcome says so as it goes.
        Err(None) => return,
        Err(Some(error)) => {
            let ended = not_open(&error);
            let down = keeper.network(&error).filter(|_| again);
            if down.is_none() {
                ctx.tunnels.fail(id, ticket, error, false);
            } else if !ctx.tunnels.reconnecting(id, ticket, false) {
                return;
            }
            outcome.tell(ended);
            if down.is_none() {
                return;
            }
            down
        }
    };
    keeper.keep(ctx, down).await;
}

/// What whoever opened it is told when it is not open because of `error`.
fn not_open(error: &TunnelError) -> Event {
    let failure = match error {
        TunnelError::Connection(failure) => failure.clone(),
        error => Failure::Other(error.to_string()),
    };
    Event::Closed {
        exit_code: None,
        failure: Some(failure),
    }
}

/// The connection to its host that is up, or one it makes.
async fn connection(ctx: &Ctx, host: ItemId, plan: &Plan) -> Result<Arc<Live>, Failure> {
    if let Some(live) = ctx.reusable(plan) {
        return Ok(live);
    }
    let (live, new) = if ctx.unattended.is_some() {
        let _turn = ctx.tunnels.turn(host).lock_owned().await;
        if let Some(live) = ctx.reusable(plan) {
            return Ok(live);
        }
        // Nobody is there for what the logins of the terminals ask.
        let sessions = connect::run(plan, ctx).await?;
        let live = Live::new(plan, sessions, ctx.runtime.clone(), false);
        ctx.live.add(&live);
        (live, true)
    } else {
        ctx.sink.send(Event::Route {
            hops: plan.hops.iter().map(|h| h.label.clone()).collect(),
        });
        connect::over(plan, ctx, For::Tunnel).await?
    };
    if new {
        ctx.learn_systems(plan, &live);
        // The host's other tunnels need no login of their own.
        ctx.tunnels.wake(host);
    }
    Ok(live)
}

/// One try: over the connection to its host that is up, or one it makes.
/// `back`, if the tunnel is coming back, is for whoever waits for it to open.
/// `None` if the tunnel was closed meanwhile.
async fn attempt(
    ctx: &Ctx,
    keeper: &Keeper,
    plan: &Plan,
    mut back: Option<&mut Outcome>,
) -> Result<Arc<Live>, Option<TunnelError>> {
    let live = connection(ctx, keeper.spec.host, plan)
        .await
        .map_err(|failure| Some(TunnelError::Connection(failure)))?;
    // In a task of its own: closed halfway, what the server opened for it
    // still has to be let go of.
    let mut held = 0;
    loop {
        let (tunnels, on) = (Arc::clone(&ctx.tunnels), Arc::clone(&live));
        let (id, ticket, spec) = (keeper.id, keeper.ticket, keeper.spec.clone());
        let opened = ctx
            .runtime
            .spawn(async move { tunnels.open_on(id, ticket, &spec, &on).await })
            .await
            .unwrap_or_else(|e| Err(Some(TunnelError::Other(e.to_string()))));
        match opened {
            // A server that did not notice the cut keeps its port for the
            // connection that was lost.
            Err(Some(error @ TunnelError::PortInUse { remote: true, .. })) if held < HELD => {
                let Some(outcome) = &mut back else {
                    return Err(Some(error));
                };
                // Its host is there: it is only a matter of time.
                if held == 0 && !ctx.tunnels.reconnecting(id, ticket, false) {
                    return Err(None);
                }
                outcome.tell(not_open(&error));
                held += 1;
                tokio::time::sleep(HELD_WAIT).await;
            }
            opened => {
                opened?;
                let target = plan.hops.last().expect("a plan ends with its target");
                ctx.progress.connected(target.keepalive);
                return Ok(live);
            }
        }
    }
}

/// What keeps a tunnel opened by hand open.
struct Keeper {
    id: ItemId,
    ticket: u64,
    wake: Arc<Notify>,
    /// Its host's.
    label: String,
    spec: PortForward,
    /// The access to the vault of the last try.
    epoch: u64,
}

impl Keeper {
    /// The network failure that `error` is, if it is one.
    fn network(&self, error: &TunnelError) -> Option<Failure> {
        match error {
            TunnelError::Lost => Some(Failure::lost(self.label.clone())),
            TunnelError::Connection(failure @ Failure::Network { .. }) => Some(failure.clone()),
            _ => None,
        }
    }

    /// The way to its host, as the vault says now.
    fn plan(&self, ctx: &Ctx, vault: &Vault) -> Result<Plan, Failure> {
        let host = self.spec.host;
        Plan::for_host(vault, host, &ctx.local)
            .and_then(Plan::ssh)
            .map_err(|e| unplannable(e, Some(host), &self.label))
    }

    /// The plan to go by when a connection to its host is up, and the access
    /// it is made with.
    fn up(&self, ctx: &Ctx) -> Option<(Plan, u64)> {
        let gate = ctx.security.gate();
        let permission = gate.read().ok()?;
        let plan = self.plan(ctx, &lock(&ctx.vault)).ok()?;
        ctx.reusable(&plan)?;
        Some((plan, permission.epoch()))
    }

    /// Opens the tunnel again each time its connection goes, from being open
    /// or, with `down`, from having lost it for that. Nobody is there to ask.
    async fn keep(&mut self, mut ctx: Ctx, mut down: Option<Failure>) {
        let asked = Arc::new(AtomicBool::new(false));
        ctx.sink = Arc::new(Nobody);
        ctx.unattended = Some(Arc::clone(&asked));
        let (id, ticket) = (self.id, self.ticket);
        let mut reconnect = Reconnect::new(true);
        let mut connected = false;
        // The login takes an answer: only over someone else's connection.
        let mut waiting = false;
        let mut nobody_waits = Outcome(None);
        loop {
            let failure = match down.take() {
                Some(failure) => failure,
                None => {
                    if !ctx.tunnels.lost(id, ticket, &self.wake).await {
                        return;
                    }
                    (connected, waiting) = (true, false);
                    Failure::lost(self.label.clone())
                }
            };
            if !ctx.tunnels.reconnecting(id, ticket, waiting) {
                return;
            }
            // Listening before looking: a connection made in between is not
            // missed.
            let mut woken = pin!(self.wake.notified());
            woken.as_mut().enable();
            let (plan, epoch) = match self.up(&ctx) {
                Some(next) => next,
                None if waiting => {
                    let gate = ctx.security.gate();
                    if gate.is_open() {
                        woken.await;
                    } else {
                        gate.opened().await;
                    }
                    down = Some(failure);
                    continue;
                }
                None => {
                    let ended = Ended {
                        failure: Some(failure.clone()),
                        connected: std::mem::take(&mut connected),
                        epoch: self.epoch,
                    };
                    let plan = |vault: &Vault| self.plan(&ctx, vault);
                    let again = tokio::select! {
                        () = woken => None,
                        again = reconnect.next(&ctx, ended, || true, plan, pending()) => Some(again),
                    };
                    match again {
                        Some(Ok(next)) => next,
                        Some(Err(why)) => {
                            let error = TunnelError::Connection(why.unwrap_or(failure));
                            return ctx.tunnels.fail(id, ticket, error, false);
                        }
                        None => {
                            down = Some(failure);
                            continue;
                        }
                    }
                }
            };
            self.epoch = epoch;
            asked.store(false, Ordering::Relaxed);
            let back = Some(&mut nobody_waits);
            let error = match attempt(&ctx, self, &plan, back).await {
                Ok(_) => continue,
                Err(None) => return,
                Err(Some(error)) => error,
            };
            down = self.network(&error);
            if down.is_some() {
                if error == TunnelError::Lost {
                    // The connection may not know yet, and be found again.
                    tokio::time::sleep(WATCH).await;
                }
                continue;
            }
            match error {
                // The vault was locked under it: `next` waits for it and
                // tells what that explains.
                TunnelError::Connection(failure)
                    if ctx.security.gate().check(self.epoch).is_err() =>
                {
                    down = Some(failure);
                }
                TunnelError::Connection(failure) if asked.load(Ordering::Relaxed) => {
                    waiting = true;
                    down = Some(failure);
                }
                error => return ctx.tunnels.fail(id, ticket, error, false),
            }
        }
    }
}

/// A tunnel's connection count, and who to tell when it changes.
#[derive(Clone)]
struct Counted {
    active: Arc<AtomicU32>,
    changes: Changes,
}

/// Counts a connection while it lasts.
struct Count(Counted);

impl Count {
    fn new(counted: &Counted) -> Self {
        counted.active.fetch_add(1, Ordering::Relaxed);
        counted.changes.tell();
        Self(counted.clone())
    }
}

impl Drop for Count {
    fn drop(&mut self) {
        self.0.active.fetch_sub(1, Ordering::Relaxed);
        self.0.changes.tell();
    }
}

/// The connections going through a tunnel, counted while they last. They go
/// with this, when the tunnel closes, and the connection to the host with
/// them.
struct Connections {
    set: JoinSet<()>,
    counted: Counted,
}

impl Connections {
    fn new(counted: Counted) -> Self {
        Self {
            set: JoinSet::new(),
            counted,
        }
    }

    fn add(&mut self, connection: impl Future<Output = ()> + Send + 'static) {
        while self.set.try_join_next().is_some() {}
        let count = Count::new(&self.counted);
        self.set.spawn(async move {
            let _count = count;
            connection.await;
        });
    }
}

/// Serves `listener` with `handle` until it stops working, which it
/// returns.
async fn serve<F, C>(listener: TcpListener, counted: Counted, handle: F) -> std::io::Error
where
    F: Fn(TcpStream, SocketAddr) -> C,
    C: Future<Output = ()> + Send + 'static,
{
    let mut connections = Connections::new(counted);
    loop {
        match openward_ssh::forward::accept(|| listener.accept()).await {
            Ok((socket, peer)) => connections.add(handle(socket, peer)),
            Err(e) => return e,
        }
    }
}

/// Carries what comes to a remote tunnel, on the server, to `host:port`, seen
/// from here, until the session ends.
async fn serve_remote(mut forward: RemoteForward, counted: Counted, host: String, port: u16) {
    let mut connections = Connections::new(counted);
    let host: Arc<str> = host.into();
    while let Some(incoming) = forward.next().await {
        let host = Arc::clone(&host);
        connections.add(async move { incoming.relay(&host, port).await });
    }
}

async fn local_connection(
    mut socket: TcpStream,
    peer: SocketAddr,
    live: Arc<Live>,
    host: String,
    port: u32,
) {
    let Ok(channel) = live
        .target()
        .handle
        .channel_open_direct_tcpip(host, port, peer.ip().to_string(), u32::from(peer.port()))
        .await
    else {
        return;
    };
    let mut stream = channel.into_stream();
    let _ = tokio::io::copy_bidirectional(&mut socket, &mut stream).await;
}

/// A port near `port` that is free here, to suggest when it is taken.
pub fn free_port_near(port: u16) -> Option<u16> {
    (1..=100u16)
        .filter_map(|d| port.checked_add(d))
        .find(|p| std::net::TcpListener::bind(("127.0.0.1", *p)).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;
    use openward_vault::proto::Extra;

    fn spec(address: Option<&str>) -> PortForward {
        PortForward {
            label: "t".into(),
            host: ItemId::new(),
            kind: ForwardKind::Local,
            listen_port: 1,
            listen_address: address.map(str::to_owned),
            dest_host: None,
            dest_port: None,
            autostart: false,
            source: None,
            imported: None,
            extra: Extra::new(),
        }
    }

    #[test]
    fn listen_addresses_as_openssh_reads_them() {
        assert_eq!(listen_address(&spec(None), false), "127.0.0.1");
        assert_eq!(listen_address(&spec(Some("localhost")), false), "127.0.0.1");
        assert_eq!(listen_address(&spec(None), true), "localhost");
        assert_eq!(listen_address(&spec(Some("*")), false), "0.0.0.0");
        assert_eq!(listen_address(&spec(Some("*")), true), "");
        assert_eq!(listen_address(&spec(Some("[::1]")), false), "::1");
        assert_eq!(listen_address(&spec(Some("0.0.0.0")), false), "0.0.0.0");
        assert_eq!(listen_address(&spec(Some("LocalHost")), false), "127.0.0.1");
    }

    /// SG-101: an explicit loopback address is not «open to the network».
    #[test]
    fn the_scope_is_that_of_the_address_it_listens_at() {
        use ListenScope::{Address, Loopback, Network};
        for (address, scope) in [
            (None, Loopback),
            (Some(""), Loopback),
            (Some("  "), Loopback),
            (Some("localhost"), Loopback),
            (Some("LOCALHOST"), Loopback),
            (Some("127.0.0.1"), Loopback),
            (Some("127.0.0.2"), Loopback),
            (Some("::1"), Loopback),
            (Some("[::1]"), Loopback),
            (Some("::ffff:127.0.0.1"), Loopback),
            (Some("*"), Network),
            (Some("0.0.0.0"), Network),
            (Some("::"), Network),
            (Some("[::]"), Network),
            (Some("::ffff:0.0.0.0"), Network),
            (Some("192.168.1.20"), Address),
            (Some("fe80::1"), Address),
            // Only a server can listen at a name; here it does not open.
            (Some("bastion.example.com"), Address),
        ] {
            for kind in [
                ForwardKind::Local,
                ForwardKind::Remote,
                ForwardKind::Dynamic,
            ] {
                let f = PortForward {
                    kind,
                    ..spec(address)
                };
                assert_eq!(listen_scope(&f), scope, "{address:?} {kind:?}");
            }
        }
    }

    #[test]
    fn loopback_is_both_families() {
        assert_eq!(local_addresses(&spec(None)), ["127.0.0.1", "::1"]);
        assert_eq!(
            local_addresses(&spec(Some("localhost"))),
            ["127.0.0.1", "::1"]
        );
        assert_eq!(local_addresses(&spec(Some("0.0.0.0"))), ["0.0.0.0"]);
        assert_eq!(local_addresses(&spec(Some("[::1]"))), ["::1"]);
    }

    /// Opening twice is opening once; a closing outdates an opening.
    #[tokio::test]
    async fn an_opening_closed_meanwhile_is_outdated() {
        let tunnels = Tunnels::new(Handle::current());
        let id = ItemId::new();
        let first = tunnels.begin(id, None).unwrap().ticket;
        assert!(tunnels.begin(id, None).is_none(), "opening already");
        tunnels.close(id);
        assert_eq!(tunnels.states()[&id], TunnelState::Closed);
        tunnels.fail(id, first, TunnelError::Lost, false);
        assert_eq!(tunnels.states()[&id], TunnelState::Closed, "outdated");
        let second = tunnels.begin(id, None).unwrap().ticket;
        tunnels.fail(id, second, TunnelError::Lost, false);
        assert!(matches!(
            tunnels.states()[&id],
            TunnelState::Failed {
                error: TunnelError::Lost,
                ..
            }
        ));
    }

    /// CX-110: what opens a tunnel ends when it is closed, forgotten or
    /// opened again, even if it is only known after that.
    #[tokio::test]
    async fn closing_a_tunnel_ends_its_opening() {
        let tunnels = Tunnels::new(Handle::current());
        let (id, host) = (ItemId::new(), ItemId::new());
        let begin = || {
            let ticket = tunnels.begin(id, Some(host)).unwrap().ticket;
            (ticket, tokio::spawn(std::future::pending::<()>()))
        };
        for end in [Tunnels::close, Tunnels::forget] {
            let (ticket, task) = begin();
            tunnels.set_task(id, ticket, task.abort_handle());
            end(&tunnels, id);
            assert!(task.await.unwrap_err().is_cancelled());

            let (ticket, task) = begin();
            end(&tunnels, id);
            tunnels.set_task(id, ticket, task.abort_handle());
            assert!(task.await.unwrap_err().is_cancelled());
        }
        let (ticket, task) = begin();
        tunnels.set_task(id, ticket, task.abort_handle());
        assert!(tunnels.reconnecting(id, ticket, true));
        assert!(tunnels.begin(id, None).is_none(), "it comes back by itself");
        let (_, next) = begin();
        assert!(task.await.unwrap_err().is_cancelled());
        assert!(!next.is_finished());
    }

    /// A failure is told by the very task that opens: it is not cut short.
    #[tokio::test]
    async fn a_failure_does_not_end_the_task_that_tells_it() {
        let tunnels = Tunnels::new(Handle::current());
        let id = ItemId::new();
        let ticket = tunnels.begin(id, Some(ItemId::new())).unwrap().ticket;
        let task = tokio::spawn(std::future::pending::<()>());
        tunnels.set_task(id, ticket, task.abort_handle());
        tunnels.fail(id, ticket, TunnelError::Lost, false);
        tokio::task::yield_now().await;
        assert!(!task.is_finished());
        // Nor does it come back by itself any more.
        assert!(tunnels.begin(id, None).is_some());
    }

    /// Whoever asked for a tunnel hears how it went, once, however it ends.
    #[test]
    fn an_opening_cut_short_says_it_is_closed() {
        #[derive(Default)]
        struct Heard(Mutex<Vec<Event>>);
        impl EventSink for Heard {
            fn send(&self, event: Event) {
                lock(&self.0).push(event);
            }
        }
        let closed = |failure| Event::Closed {
            exit_code: None,
            failure,
        };
        let heard = Arc::new(Heard::default());
        let sink: Arc<dyn EventSink> = heard.clone();
        drop(Outcome::new(&sink));
        Outcome::new(&sink).tell(closed(Some(Failure::Cancelled)));
        assert_eq!(
            *lock(&heard.0),
            [closed(None), closed(Some(Failure::Cancelled))]
        );
    }

    #[test]
    fn a_free_port_after_a_taken_one() {
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = taken.local_addr().unwrap().port();
        let free = free_port_near(port).unwrap();
        assert!(free > port);
        assert!(std::net::TcpListener::bind(("127.0.0.1", free)).is_ok());
    }
}
