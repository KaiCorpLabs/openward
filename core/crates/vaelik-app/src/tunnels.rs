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
use std::time::{Duration, SystemTime};

use tokio::net::{TcpListener, TcpSocket, TcpStream};
use tokio::runtime::Handle;
use tokio::sync::{Notify, OwnedMutexGuard, watch};
use tokio::task::{AbortHandle, JoinHandle, JoinSet};
use vaelik_ssh::forward::{RemoteForward, SocksError, accept_telling};
use vaelik_ssh::russh;
use vaelik_vault::Vault;
use vaelik_vault::proto::{ForwardKind, ItemId, PortForward};

use crate::App;
use crate::connect::{self, Ctx, For, lock};
use crate::events::{Event, EventSink, Failure};
use crate::live::Live;
use crate::plan::{Plan, PlanError};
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

/// How long a tunnel that was cut as it opened waits to try again: the
/// connection may take a moment to know it.
const CUT_WAIT: Duration = Duration::from_secs(1);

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
        /// The last one that did not get to where the tunnel leads, until
        /// one does. For a dynamic one, where each goes elsewhere, it stays.
        refused: Option<Refused>,
        /// It listens here and no more files can be open, and a connection is
        /// one: those that come wait until something closes, or are cut.
        out_of_files: bool,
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

/// A connection to an open tunnel that could not go on. Where it was going is
/// for the screen only, never for a log.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refused {
    /// How many, this one included.
    pub count: u32,
    pub why: RefusedWhy,
    /// `host:port`, seen from the server, or from here for a remote tunnel.
    pub destination: String,
    pub at: SystemTime,
}

/// What the server gave as the reason, which not all give with care.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RefusedWhy {
    /// It does not allow it.
    NotAllowed,
    /// Nothing answered there.
    Unreachable,
    Other,
}

impl RefusedWhy {
    /// Why the server did not open a channel. `None` if it is the connection
    /// to the host that went: that is told on its own.
    fn of(e: &russh::Error) -> Option<Self> {
        use vaelik_ssh::russh::{ChannelOpenFailure as Why, Error};
        match e {
            Error::ChannelOpenFailure(Why::AdministrativelyProhibited) => Some(Self::NotAllowed),
            Error::ChannelOpenFailure(Why::ConnectFailed) => Some(Self::Unreachable),
            Error::Disconnect | Error::SendError | Error::RecvError => None,
            _ => Some(Self::Other),
        }
    }
}

/// `host:port`, with an IPv6 address in brackets.
fn destination(host: &str, port: u16) -> String {
    if host.contains(':') && !host.starts_with('[') {
        format!("[{host}]:{port}")
    } else {
        format!("{host}:{port}")
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TunnelError {
    /// The port is taken: here, or on the server for a remote tunnel (or
    /// the server does not allow forwarding).
    PortInUse {
        port: u16,
        remote: bool,
    },
    /// The system does not let this one be listened on here: below 1024
    /// without the rights for it. On Windows, one that it keeps for itself,
    /// or that a program has for it alone: it does not say which.
    PortNotAllowed {
        port: u16,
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
            Self::PortNotAllowed { port } => {
                write!(f, "the system does not allow listening on port {port}")
            }
            Self::BadAddress(a) => write!(f, "cannot listen on {a}"),
            Self::Connection(failure) => write!(f, "{failure}"),
            Self::Lost => write!(f, "the connection was lost"),
            Self::Other(m) => write!(f, "{m}"),
        }
    }
}

/// Why `port` cannot be listened on at `address`, here.
fn cannot_listen(e: &std::io::Error, address: &str, port: u16) -> TunnelError {
    match e.kind() {
        ErrorKind::AddrInUse => TunnelError::PortInUse {
            port,
            remote: false,
        },
        ErrorKind::PermissionDenied => TunnelError::PortNotAllowed { port },
        ErrorKind::AddrNotAvailable => TunnelError::BadAddress(address.to_owned()),
        _ => TunnelError::Other(e.to_string()),
    }
}

/// Why the server does not listen on `port`, asked to: only its no is about
/// the port. Without an answer, waiting for the port to be free is no use.
fn not_listening(e: &vaelik_ssh::Error, port: u16) -> TunnelError {
    match e {
        vaelik_ssh::Error::Ssh(russh::Error::RequestDenied) => {
            TunnelError::PortInUse { port, remote: true }
        }
        _ => TunnelError::Other(e.full()),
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
    refused: Arc<Mutex<Option<Refused>>>,
    out_of_files: Arc<AtomicBool>,
    /// One per listener (a remote tunnel has one, for the server's); each
    /// holds its connections, which go with it.
    tasks: Vec<JoinHandle<()>>,
    /// A remote tunnel's address and port on the server, to cancel it.
    remote: Option<(String, u32)>,
    /// Its place in [`State::ports`].
    held: Option<OwnedMutexGuard<()>>,
    /// Goes with it, which is how who waits on the tunnel hears that it is
    /// not open any more.
    open: watch::Sender<()>,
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

/// Where `spec` listens: loopback unless it says otherwise.
fn listen_address(spec: &PortForward, remote: bool) -> String {
    listen_at(spec.listen_address.as_deref(), remote)
}

fn listen_at(address: Option<&str>, remote: bool) -> String {
    let address = address.unwrap_or_default().trim();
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
                    refused: lock(&r.refused).clone(),
                    out_of_files: r.out_of_files.load(Ordering::Relaxed),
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
    /// not open yet. It does not wait for them, nor does the session that
    /// connected: a server may not answer. Each is opening from now on, and
    /// its failure stays in its state.
    pub fn autostart(&self, live: &Arc<Live>, forwards: Vec<(ItemId, PortForward)>) {
        for (id, spec) in forwards {
            if !spec.autostarts() {
                continue;
            }
            let Some(Opening { ticket, .. }) = self.begin(id, None) else {
                continue;
            };
            let (tunnels, live) = (self.clone(), Arc::clone(live));
            self.runtime.spawn(async move {
                match tunnels.open_on(id, ticket, &spec, &live).await {
                    Ok(()) => tunnels.watch(id, ticket),
                    Err(Some(error)) => tunnels.fail(id, ticket, error, true),
                    Err(None) => {}
                }
            });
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
            if tunnels.lost(id, ticket).await {
                tunnels.fail(id, ticket, TunnelError::Lost, false);
            }
        });
    }

    /// Waits until the connection of the open tunnel goes. False if it stops
    /// being open first.
    async fn lost(&self, id: ItemId, ticket: u64) -> bool {
        let (live, mut open) = match lock(&self.state).running.get(&id) {
            Some(r) if r.ticket == ticket => (Arc::clone(&r.live), r.open.subscribe()),
            _ => return false,
        };
        // This holds the connection too, but no longer than the tunnel does:
        // nothing is ever sent on `open`, which only ends.
        tokio::select! {
            () = live.closed() => {}
            _ = open.changed() => {}
        }
        // It leaves the state before it goes: one still there was cut.
        let s = lock(&self.state);
        s.running.get(&id).is_some_and(|r| r.ticket == ticket)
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
        let refused = Arc::new(Mutex::new(None));
        let out_of_files = Arc::new(AtomicBool::new(false));
        let counted = Counted {
            active: Arc::clone(&active),
            refused: Arc::clone(&refused),
            out_of_files: Arc::clone(&out_of_files),
            changes: self.changes.clone(),
        };
        let mut running = Running {
            live: Arc::clone(live),
            runtime: self.runtime.clone(),
            ticket,
            port: spec.listen_port,
            active,
            refused,
            out_of_files,
            tasks: Vec::new(),
            remote: None,
            held,
            open: watch::Sender::new(()),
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
                let forward = match asked {
                    Ok(forward) => forward,
                    // Cut as it was asked, the port has nothing to do with it.
                    Err(e) => {
                        return Err(if live.is_gone().await {
                            TunnelError::Lost
                        } else {
                            not_listening(&e, spec.listen_port)
                        });
                    }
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
                            return Err(cannot_listen(&e, &address, spec.listen_port));
                        }
                    }
                }
                for listener in listeners {
                    let (live, counted, stop) =
                        (Arc::clone(live), counted.clone(), self.on_stop(id, ticket));
                    let task = if spec.kind == ForwardKind::Local {
                        let host = spec.dest_host.clone().unwrap_or_default();
                        let port = spec.dest_port.unwrap_or(0);
                        self.runtime.spawn(async move {
                            let told = counted.clone();
                            stop(
                                serve(listener, counted, |socket, peer| {
                                    local_connection(
                                        socket,
                                        peer,
                                        Arc::clone(&live),
                                        (host.clone(), port),
                                        told.clone(),
                                    )
                                })
                                .await,
                            );
                        })
                    } else {
                        self.runtime.spawn(async move {
                            let told = counted.clone();
                            stop(
                                serve(listener, counted, |socket, _| {
                                    socks_connection(socket, Arc::clone(&live), told.clone())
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
                signal: None,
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
        signal: None,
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
        let mut reconnect = Reconnect::behind(true);
        let mut connected = false;
        // The login takes an answer: only over someone else's connection.
        let mut waiting = false;
        let mut nobody_waits = Outcome(None);
        loop {
            let failure = match down.take() {
                Some(failure) => failure,
                None => {
                    if !ctx.tunnels.lost(id, ticket).await {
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
                    tokio::time::sleep(CUT_WAIT).await;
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

/// A tunnel's connection count, the last one that did not get through, whether
/// there is room for more, and who to tell when they change.
#[derive(Clone)]
struct Counted {
    active: Arc<AtomicU32>,
    refused: Arc<Mutex<Option<Refused>>>,
    out_of_files: Arc<AtomicBool>,
    changes: Changes,
}

impl Counted {
    /// A connection could not go on to `destination`. It is told when that
    /// connection stops counting, right after.
    fn refuse(&self, why: RefusedWhy, destination: String) {
        let mut refused = lock(&self.refused);
        let before = refused.as_ref().map_or(0, |r| r.count);
        *refused = Some(Refused {
            count: before.saturating_add(1),
            why,
            destination,
            at: SystemTime::now(),
        });
    }

    /// A connection got to where the tunnel leads: those before do not matter.
    fn reached(&self) {
        let before = lock(&self.refused).take();
        if before.is_some() {
            self.changes.tell();
        }
    }

    /// Whether there is no room to take another connection.
    fn out_of_files(&self, out: bool) {
        if self.out_of_files.swap(out, Ordering::Relaxed) != out {
            self.changes.tell();
        }
    }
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
        let full = |out| connections.counted.out_of_files(out);
        let accepted = accept_telling(|| listener.accept(), full).await;
        match accepted {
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
        let (host, told) = (Arc::clone(&host), connections.counted.clone());
        connections.add(async move {
            let full = |out| told.out_of_files(out);
            let carried = incoming.relay_telling(&host, port, || told.reached(), full);
            if carried.await.is_err() {
                told.refuse(RefusedWhy::Unreachable, destination(&host, port));
            }
        });
    }
}

async fn local_connection(
    mut socket: TcpStream,
    peer: SocketAddr,
    live: Arc<Live>,
    (host, port): (String, u16),
    counted: Counted,
) {
    let opened = live
        .target()
        .handle
        .channel_open_direct_tcpip(
            host.clone(),
            u32::from(port),
            peer.ip().to_string(),
            u32::from(peer.port()),
        )
        .await;
    let channel = match opened {
        Ok(channel) => channel,
        Err(e) => {
            if let Some(why) = RefusedWhy::of(&e) {
                counted.refuse(why, destination(&host, port));
            }
            return;
        }
    };
    counted.reached();
    let mut stream = channel.into_stream();
    let _ = tokio::io::copy_bidirectional(&mut socket, &mut stream).await;
}

/// One client of a dynamic tunnel. That one gets through says nothing of where
/// another was going: it does not clear what was refused.
async fn socks_connection(socket: TcpStream, live: Arc<Live>, counted: Counted) {
    let served = vaelik_ssh::forward::socks5(socket, live.target()).await;
    if let Err(SocksError::NotReached { host, port, error }) = served
        && let Some(why) = RefusedWhy::of(&error)
    {
        counted.refuse(why, destination(&host, port));
    }
}

/// What would keep a tunnel from listening at `address` on `port` right now,
/// if anything.
pub fn listen_problem(address: Option<&str>, port: u16) -> Option<TunnelError> {
    // The first one, as opening does: loopback's IPv6 is a bonus.
    let address = listen_at(address, false);
    let Ok(ip) = address.parse::<IpAddr>() else {
        return Some(TunnelError::BadAddress(address));
    };
    let tried = take_and_leave(SocketAddr::new(ip, port));
    tried.err().map(|e| cannot_listen(&e, &address, port))
}

/// Takes the address and leaves it, without listening: on more than loopback,
/// that would have the system's firewall ask about it.
fn take_and_leave(at: SocketAddr) -> std::io::Result<()> {
    let socket = if at.is_ipv4() {
        TcpSocket::new_v4()?
    } else {
        TcpSocket::new_v6()?
    };
    // As a listener takes it. On Windows this would take it from who has it.
    #[cfg(not(windows))]
    socket.set_reuseaddr(true)?;
    socket.bind(at)
}

/// The ports to offer instead of `port`, the best first: those that follow,
/// or 8080 for 80, whose neighbours are not allowed either. Windows sets
/// ports aside a hundred at a time, and often several hundreds together:
/// after the nearest, one of each hundred.
fn ports_near(port: u16) -> impl Iterator<Item = u16> {
    let from = if port < 1024 {
        Some(port + 8000)
    } else {
        port.checked_add(1)
    };
    let near = from.into_iter().flat_map(|from| from..=u16::MAX).take(100);
    let next = from.and_then(|from| from.checked_add(100));
    let far = next
        .into_iter()
        .flat_map(|from| (from..=u16::MAX).step_by(100));
    near.chain(far.take(20))
}

/// A port near `port` that is free here at `address`, to offer when it
/// cannot be that one.
pub fn free_port_near(address: Option<&str>, port: u16) -> Option<u16> {
    ports_near(port).find(|p| listen_problem(address, *p).is_none())
}

impl App {
    /// Called (from any thread) when a tunnel opens, closes, fails, or a
    /// local tunnel's connections change: when to ask [`App::tunnels`].
    pub fn watch_tunnels(&self, wake: Waker) {
        self.tunnels.set_waker(wake);
    }

    /// Every saved tunnel with its host's label and its state now, by
    /// label.
    pub fn tunnels(&self) -> Vec<TunnelInfo> {
        let states = self.tunnels.states();
        let vault = self.vault();
        vault
            .port_forwards()
            .into_iter()
            .map(|(id, f)| TunnelInfo {
                id,
                rev: vault.get(id).map_or(0, |i| i.rev),
                host_label: vault
                    .host(f.host)
                    .map(|h| h.label.clone())
                    .unwrap_or_default(),
                spec: f.clone(),
                scope: listen_scope(f),
                state: states.get(&id).cloned().unwrap_or(TunnelState::Closed),
            })
            .collect()
    }

    /// How many tunnels are open or coming back by themselves. Not which:
    /// this does not ask the vault.
    pub fn open_tunnels(&self) -> usize {
        self.tunnels
            .states()
            .values()
            .filter(|s| {
                matches!(
                    s,
                    TunnelState::Open { .. } | TunnelState::Reconnecting { waiting: false }
                )
            })
            .count()
    }

    /// Opens a saved tunnel over its host's connection, connecting if none
    /// is up (questions and the outcome of that arrive on `sink`, which
    /// gets `Connected` once it listens). Returns at once. It is open until
    /// it is closed: after a cut it comes back by itself, asking nothing.
    pub fn open_tunnel(&self, id: ItemId, sink: Arc<dyn EventSink>) -> Result<(), PlanError> {
        let gate = self.security.gate();
        let permission = gate.read()?;

        let spec = self.vault().port_forward(id)?.clone();
        let plan = Plan::for_host(&self.vault(), spec.host, &self.local)?.ssh()?;
        // Tells the sink how it ended, however it does.
        let outcome = Outcome::new(&sink);
        let Some(opening) = self.tunnels.begin(id, Some(spec.host)) else {
            // Open or opening already: nothing to do here.
            return Ok(());
        };
        let ticket = opening.ticket();
        let made = (plan, permission.epoch());
        let ctx = self.ctx(&sink);
        let task = self
            .runtime
            .spawn(open(ctx, (id, spec), opening, made, outcome));
        self.tunnels.set_task(id, ticket, task.abort_handle());
        Ok(())
    }

    /// Closes a tunnel; its connection goes too unless something else uses
    /// it.
    pub fn close_tunnel(&self, id: ItemId) {
        self.tunnels.close(id);
    }

    /// A free port here near `port`, to offer to a tunnel that cannot
    /// listen on that one at `address`.
    pub fn free_port_near(&self, address: Option<&str>, port: u16) -> Option<u16> {
        free_port_near(address, port)
    }

    /// What would keep a tunnel from listening there right now, if anything.
    pub fn listen_problem(&self, address: Option<&str>, port: u16) -> Option<TunnelError> {
        listen_problem(address, port)
    }
}

/// A saved tunnel as the UI lists it.
#[derive(Clone, Debug, PartialEq)]
pub struct TunnelInfo {
    pub id: ItemId,
    pub rev: u64,
    pub spec: PortForward,
    /// Who its address lets in.
    pub scope: ListenScope,
    pub host_label: String,
    pub state: TunnelState,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::App;
    use crate::local::Local;
    use crate::test_host::{cut, in_a_minute, polled, reach};
    use std::collections::VecDeque;
    use std::sync::atomic::AtomicU16;
    use tokio::sync::{mpsc, oneshot};
    use vaelik_ssh::russh::{Channel, ChannelOpenFailure, server};
    use vaelik_vault::proto::Extra;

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

    /// A server that lets anyone in, as each test has it answer.
    struct Server {
        /// Each port that it is asked to listen on, with what to open
        /// connections to it with. It answers once `listens` says so.
        asked: mpsc::UnboundedSender<(u32, server::Handle)>,
        listens: Arc<Notify>,
        /// Each port that it is told to stop listening on.
        cancelled: mpsc::UnboundedSender<u32>,
        /// Why it does not open each channel that comes, in order; it opens
        /// the rest.
        refuses: VecDeque<ChannelOpenFailure>,
    }

    impl server::Handler for Server {
        type Error = russh::Error;

        async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
            Ok(server::Auth::Accept)
        }

        async fn channel_open_direct_tcpip(
            &mut self,
            _: Channel<server::Msg>,
            _: &str,
            _: u32,
            _: &str,
            _: u32,
            reply: server::ChannelOpenHandle,
            _: &mut server::Session,
        ) -> Result<(), Self::Error> {
            match self.refuses.pop_front() {
                Some(why) => reply.reject(why).await,
                None => reply.accept().await,
            }
            Ok(())
        }

        async fn tcpip_forward(
            &mut self,
            _: &str,
            port: &mut u32,
            session: &mut server::Session,
        ) -> Result<bool, Self::Error> {
            let _ = self.asked.send((*port, session.handle()));
            self.listens.notified().await;
            Ok(true)
        }

        async fn cancel_tcpip_forward(
            &mut self,
            _: &str,
            port: u32,
            _: &mut server::Session,
        ) -> Result<bool, Self::Error> {
            let _ = self.cancelled.send(port);
            Ok(true)
        }
    }

    /// Some tunnels, over a connection to a [`Server`].
    struct Over {
        tunnels: Tunnels,
        live: Arc<Live>,
        /// What speaks for the server.
        server: oneshot::Receiver<server::Handle>,
        asked: mpsc::UnboundedReceiver<(u32, server::Handle)>,
        listens: Arc<Notify>,
        cancelled: mpsc::UnboundedReceiver<u32>,
        changed: Arc<Notify>,
    }

    impl Over {
        async fn new(app: &App, refuses: Vec<ChannelOpenFailure>) -> Self {
            let (asked, was_asked) = mpsc::unbounded_channel();
            let (cancelled, was_cancelled) = mpsc::unbounded_channel();
            let listens = Arc::new(Notify::new());
            let server = Server {
                asked,
                listens: Arc::clone(&listens),
                cancelled,
                refuses: refuses.into(),
            };
            let (plan, server) = reach(app.local(), server).await;
            let sink: Arc<dyn EventSink> = Arc::new(Nobody);
            let sessions = connect::run(&plan, &app.ctx(&sink)).await.unwrap();
            let tunnels = Tunnels::new(Handle::current());
            let changed = Arc::new(Notify::new());
            let tell = Arc::clone(&changed);
            tunnels.set_waker(Arc::new(move || tell.notify_one()));
            Self {
                tunnels,
                live: Live::new(&plan, sessions, Handle::current(), false),
                server,
                asked: was_asked,
                listens,
                cancelled: was_cancelled,
                changed,
            }
        }

        /// Opens a local tunnel that nothing watches yet.
        async fn open(&self, id: ItemId) -> u64 {
            let local = leads_to(ForwardKind::Local, "127.0.0.1", 1);
            let ticket = self.tunnels.begin(id, None).unwrap().ticket;
            let opened = self.tunnels.open_on(id, ticket, &local, &self.live).await;
            assert_eq!(opened, Ok(()));
            ticket
        }

        /// The state of `id` once it is as `done` says, looked at again only
        /// when the tunnels say that something changed.
        async fn until(&self, id: ItemId, done: impl Fn(&TunnelState) -> bool) -> TunnelState {
            in_time(async {
                loop {
                    let state = self.tunnels.states()[&id].clone();
                    if done(&state) {
                        return state;
                    }
                    self.changed.notified().await;
                }
            })
            .await
        }

        /// Why the last one of `id` was refused, and where it was going, once
        /// there are `count`.
        async fn refused(&self, id: ItemId, count: u32) -> (RefusedWhy, String) {
            let state = self
                .until(id, |s| last_refused(s).is_some_and(|r| r.count == count))
                .await;
            let refused = last_refused(&state).unwrap();
            (refused.why, refused.destination.clone())
        }
    }

    fn last_refused(state: &TunnelState) -> Option<&Refused> {
        match state {
            TunnelState::Open { refused, .. } => refused.as_ref(),
            _ => None,
        }
    }

    fn is_open(state: &TunnelState) -> bool {
        matches!(state, TunnelState::Open { .. })
    }

    /// Open, and nothing says that it leads nowhere.
    fn is_fine(state: &TunnelState) -> bool {
        is_open(state) && last_refused(state).is_none()
    }

    async fn in_time<T>(wait: impl Future<Output = T>) -> T {
        tokio::time::timeout(Duration::from_secs(20), wait)
            .await
            .expect("it never came")
    }

    /// An app with nothing of this computer's.
    fn app_in(dir: &std::path::Path) -> App {
        let local = Local {
            home: dir.into(),
            user: "fixture".into(),
            ssh_dir: dir.join("ssh"),
            system_ssh_dir: dir.join("system"),
            agent: None,
        };
        App::open_as(dir, local).unwrap()
    }

    /// Where the time can be made to go by.
    fn one_thread() -> tokio::runtime::Runtime {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap()
    }

    /// A port that nobody has, nor will be given: it is below those that the
    /// system hands out (from 32768 on Linux, from 49152 on the others). One
    /// of those may be taken by another test before it is used.
    fn free_port() -> u16 {
        static NEXT: AtomicU16 = AtomicU16::new(24_000);
        loop {
            let port = NEXT.fetch_add(1, Ordering::Relaxed);
            assert!(port < 32_768, "no port left");
            if std::net::TcpListener::bind(("127.0.0.1", port)).is_ok() {
                return port;
            }
        }
    }

    /// One that opens on connect, to `host:port`.
    fn leads_to(kind: ForwardKind, host: &str, port: u16) -> PortForward {
        PortForward {
            kind,
            listen_port: free_port(),
            dest_host: Some(host.into()),
            dest_port: Some(port),
            autostart: true,
            ..spec(None)
        }
    }

    /// CX-117: those that open on connect do not hold up what connected, nor
    /// each other, while a server says nothing.
    #[test]
    fn a_server_that_does_not_answer_holds_up_nobody() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        app.runtime.block_on(async {
            let mut over = Over::new(&app, vec![]).await;
            let (silent, other) = (ItemId::new(), ItemId::new());
            let remote = leads_to(ForwardKind::Remote, "127.0.0.1", 1);
            let port = u32::from(remote.listen_port);
            let local = leads_to(ForwardKind::Local, "127.0.0.1", 1);
            let both = vec![(silent, remote.clone()), (other, local)];
            over.tunnels.autostart(&over.live, both);
            assert_eq!(over.tunnels.states()[&silent], TunnelState::Opening);
            // The session may connect again, for want of room.
            assert!(over.tunnels.begin(silent, None).is_none(), "twice");
            over.until(other, is_open).await;
            assert_eq!(in_time(over.asked.recv()).await.unwrap().0, port);
            assert_eq!(over.tunnels.states()[&silent], TunnelState::Opening);
            over.listens.notify_one();
            over.until(silent, is_open).await;

            // Closed while the server thinks: closed it stays, and what the
            // server opens in the end is let go of.
            let id = ItemId::new();
            let remote = PortForward {
                listen_port: free_port(),
                ..remote
            };
            let port = u32::from(remote.listen_port);
            over.tunnels.autostart(&over.live, vec![(id, remote)]);
            assert_eq!(in_time(over.asked.recv()).await.unwrap().0, port);
            over.tunnels.close(id);
            over.listens.notify_one();
            assert_eq!(in_time(over.cancelled.recv()).await, Some(port));
            assert_eq!(over.tunnels.states()[&id], TunnelState::Closed);
            assert!(over.tunnels.begin(id, None).is_some(), "it opens again");
        });
    }

    /// CX-132: an open tunnel with nothing going through it sleeps until its
    /// connection goes, and hears of it then.
    #[test]
    fn an_idle_tunnel_sleeps_until_its_connection_goes() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        let runtime = one_thread();
        runtime.block_on(async {
            let mut over = Over::new(&app, vec![]).await;
            let id = ItemId::new();
            let ticket = over.open(id).await;
            // This one opens as its host connects: it closes.
            let other = ItemId::new();
            let local = leads_to(ForwardKind::Local, "127.0.0.1", 1);
            over.tunnels.autostart(&over.live, vec![(other, local)]);
            over.until(other, is_open).await;
            let tunnels = over.tunnels.clone();
            let (wakes, lost) = polled(async move { tunnels.lost(id, ticket).await });
            let lost = tokio::spawn(lost);
            let woken = in_a_minute(&wakes).await;
            vaelik_measure::measured("CX-132", "idle tunnel for 60 s, wakeups", woken);
            assert_eq!(woken, 0);
            assert!(!lost.is_finished());
            cut(in_time(&mut over.server).await.unwrap()).await;
            assert!(in_time(lost).await.unwrap());
            let failed = over
                .until(other, |s| matches!(s, TunnelState::Failed { .. }))
                .await;
            let lost = TunnelState::Failed {
                error: TunnelError::Lost,
                on_connect: false,
            };
            assert_eq!(failed, lost);
        });
    }

    /// CX-132: what waits for the connection of a tunnel ends with the tunnel,
    /// and lets go of the connection. One given up on is as good as gone.
    #[test]
    fn who_waits_on_a_tunnel_does_not_outlive_it() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        app.runtime.block_on(async {
            let over = Over::new(&app, vec![]).await;
            let (closed, silent) = (ItemId::new(), ItemId::new());
            let waits = |id, ticket| {
                let tunnels = over.tunnels.clone();
                let (wakes, lost) = polled(async move { tunnels.lost(id, ticket).await });
                (wakes, tokio::spawn(lost))
            };
            let (wakes, lost) = waits(closed, over.open(closed).await);
            // Until it is waiting.
            in_time(async {
                while wakes.load(Ordering::Relaxed) == 0 {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            })
            .await;
            over.tunnels.close(closed);
            assert!(!in_time(lost).await.unwrap(), "it was closed");

            let (_, lost) = waits(silent, over.open(silent).await);
            over.live.mark_lost();
            assert!(in_time(lost).await.unwrap(), "its server is gone");
            over.tunnels.close(silent);

            let live = Arc::downgrade(&over.live);
            drop(over);
            in_time(async {
                while live.strong_count() > 0 {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            })
            .await;
        });
    }

    /// CX-117: only a server that says no has the port taken.
    #[test]
    fn a_server_that_does_not_listen_and_one_that_does_not_say() {
        let port = 8080;
        let denied = vaelik_ssh::Error::from(russh::Error::RequestDenied);
        assert_eq!(
            not_listening(&denied, port),
            TunnelError::PortInUse { port, remote: true }
        );
        let silent = vaelik_ssh::Error::NoAnswer(Duration::from_secs(7));
        for e in [silent, vaelik_ssh::Error::from(russh::Error::Inconsistent)] {
            let error = not_listening(&e, port);
            assert!(matches!(error, TunnelError::Other(_)), "{error:?}");
        }
    }

    #[test]
    fn why_a_server_does_not_open_a_channel() {
        let refused = |why| RefusedWhy::of(&russh::Error::ChannelOpenFailure(why));
        assert_eq!(
            refused(ChannelOpenFailure::AdministrativelyProhibited),
            Some(RefusedWhy::NotAllowed)
        );
        assert_eq!(
            refused(ChannelOpenFailure::ConnectFailed),
            Some(RefusedWhy::Unreachable)
        );
        assert_eq!(
            refused(ChannelOpenFailure::ResourceShortage),
            Some(RefusedWhy::Other)
        );
        // The connection to the host went: nothing to do with where it leads.
        assert_eq!(RefusedWhy::of(&russh::Error::Disconnect), None);
        assert_eq!(RefusedWhy::of(&russh::Error::SendError), None);

        assert_eq!(destination("db.test", 5432), "db.test:5432");
        assert_eq!(destination("::1", 80), "[::1]:80");
        assert_eq!(destination("[::1]", 80), "[::1]:80");
    }

    /// CX-119: an open tunnel that leads nowhere says so, until it leads
    /// somewhere.
    #[test]
    fn a_local_tunnel_says_what_the_server_refused() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        app.runtime.block_on(async {
            let refuses = vec![
                ChannelOpenFailure::ConnectFailed,
                ChannelOpenFailure::AdministrativelyProhibited,
            ];
            let over = Over::new(&app, refuses).await;
            let id = ItemId::new();
            let local = leads_to(ForwardKind::Local, "db.test", 5432);
            let at = ("127.0.0.1", local.listen_port);
            over.tunnels.autostart(&over.live, vec![(id, local)]);
            over.until(id, is_fine).await;

            let _first = TcpStream::connect(at).await.unwrap();
            let last = (RefusedWhy::Unreachable, "db.test:5432".to_owned());
            assert_eq!(over.refused(id, 1).await, last);
            let _second = TcpStream::connect(at).await.unwrap();
            let last = (RefusedWhy::NotAllowed, last.1);
            assert_eq!(over.refused(id, 2).await, last);
            // Told as it gets through, not when it ends.
            let _third = TcpStream::connect(at).await.unwrap();
            over.until(id, is_fine).await;
        });
    }

    /// Whether this is the process of its own that the test `name` needs: the
    /// limit of open files is of all of it. If not, it has passed in one.
    #[cfg(unix)]
    fn alone(name: &str) -> bool {
        const ALONE: &str = "VAELIK_TEST_TUNNEL_FILES";
        if std::env::var_os(ALONE).is_some() {
            return true;
        }
        let out = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", &format!("tunnels::tests::{name}"), "--nocapture"])
            .env(ALONE, "1")
            .output()
            .unwrap();
        let said = String::from_utf8_lossy(&out.stdout);
        assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
        false
    }

    /// What a remote tunnel leads to is not to blame when there is no room
    /// here for the connection to it: it waits, and gets through.
    #[cfg(unix)]
    #[test]
    fn a_remote_tunnel_waits_for_room_for_more_files() {
        use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
        if !alone("a_remote_tunnel_waits_for_room_for_more_files") {
            return;
        }
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        // By name, as the editor offers, it has to be looked up first.
        for host in ["127.0.0.1", "localhost"] {
            app.runtime.block_on(async {
                let mut over = Over::new(&app, vec![]).await;
                let id = ItemId::new();
                let service = TcpListener::bind("127.0.0.1:0").await.unwrap();
                let dest = service.local_addr().unwrap().port();
                let remote = leads_to(ForwardKind::Remote, host, dest);
                let port = u32::from(remote.listen_port);
                over.tunnels.autostart(&over.live, vec![(id, remote)]);
                let (_, server) = in_time(over.asked.recv()).await.unwrap();
                over.listens.notify_one();
                over.until(id, is_fine).await;

                let full = |s: &TunnelState| {
                    assert_eq!(last_refused(s), None);
                    matches!(s, TunnelState::Open { out_of_files, .. } if *out_of_files)
                };
                let before = getrlimit(Resource::Nofile);
                let none = Rlimit {
                    current: Some(3),
                    maximum: before.maximum,
                };
                setrlimit(Resource::Nofile, none).unwrap();
                let come = server.channel_open_forwarded_tcpip("localhost", port, "10.0.0.7", 5000);
                let (through, ()) = tokio::join!(in_time(come), async {
                    over.until(id, full).await;
                    setrlimit(Resource::Nofile, before).unwrap();
                });
                through.unwrap();
                over.until(id, |s| !full(s)).await;
            });
        }
    }

    /// With no room for more files, an open tunnel says so and waits: what it
    /// carries goes on, and what came meanwhile gets through once there is.
    #[cfg(unix)]
    #[test]
    fn a_tunnel_says_that_there_is_no_room_for_more_files() {
        use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
        if !alone("a_tunnel_says_that_there_is_no_room_for_more_files") {
            return;
        }
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        app.runtime.block_on(async {
            let over = Over::new(&app, vec![]).await;
            let id = ItemId::new();
            let local = leads_to(ForwardKind::Local, "db.test", 5432);
            let at = SocketAddr::from(([127, 0, 0, 1], local.listen_port));
            over.tunnels.autostart(&over.live, vec![(id, local)]);
            over.until(id, is_fine).await;
            let carries = |least: u32, out: bool| {
                move |s: &TunnelState| {
                    matches!(s, TunnelState::Open { connections, out_of_files, .. }
                        if *connections >= least && *out_of_files == out)
                }
            };
            let _first = TcpStream::connect(at).await.unwrap();
            over.until(id, carries(1, false)).await;

            // The clients' own are there from before. With a limit under what
            // is already open nothing opens, whatever closes meanwhile.
            let clients: Vec<_> = (0..10).map(|_| TcpSocket::new_v4().unwrap()).collect();
            let before = getrlimit(Resource::Nofile);
            let none = Rlimit {
                current: Some(3),
                maximum: before.maximum,
            };
            setrlimit(Resource::Nofile, none).unwrap();
            let mut waiting = Vec::new();
            for client in clients {
                waiting.push(client.connect(at).await);
            }
            over.until(id, carries(1, true)).await;
            // Time to look for room a few times.
            tokio::time::sleep(Duration::from_millis(700)).await;
            assert!(carries(1, true)(&over.tunnels.states()[&id]));

            setrlimit(Resource::Nofile, before).unwrap();
            // macOS cuts the one that it had no descriptor for, and no more.
            let kept = if cfg!(target_os = "macos") { 9 } else { 10 };
            over.until(id, carries(1 + kept, false)).await;
        });
    }

    /// CX-119: each client of a SOCKS tunnel goes its own way: that one gets
    /// there does not say that the others did.
    #[test]
    fn a_socks_tunnel_says_where_it_last_could_not_go() {
        use vaelik_ssh::forward::socks5_connect;
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        app.runtime.block_on(async {
            let over = Over::new(&app, vec![ChannelOpenFailure::ConnectFailed]).await;
            let id = ItemId::new();
            let socks = PortForward {
                dest_host: None,
                dest_port: None,
                ..leads_to(ForwardKind::Dynamic, "", 0)
            };
            let port = socks.listen_port;
            over.tunnels.autostart(&over.live, vec![(id, socks)]);
            over.until(id, is_fine).await;

            let refused = in_time(socks5_connect(port, "site.test", 443)).await;
            let refused = refused.unwrap_err().to_string();
            assert_eq!(refused, "SOCKS5 CONNECT failed (1)");
            let last = (RefusedWhy::Unreachable, "site.test:443".to_owned());
            assert_eq!(over.refused(id, 1).await, last);
            let _through = in_time(socks5_connect(port, "other.test", 443))
                .await
                .unwrap();
            assert_eq!(over.refused(id, 1).await, last);
        });
    }

    /// CX-119: the service here that a remote tunnel leads to is not running,
    /// and then it is.
    #[test]
    fn a_remote_tunnel_says_that_nothing_answers_here() {
        let dir = tempfile::tempdir().unwrap();
        let app = app_in(dir.path());
        app.runtime.block_on(async {
            let mut over = Over::new(&app, vec![]).await;
            let id = ItemId::new();
            let dest = free_port();
            let remote = leads_to(ForwardKind::Remote, "127.0.0.1", dest);
            let port = u32::from(remote.listen_port);
            over.tunnels.autostart(&over.live, vec![(id, remote)]);
            let (_, server) = in_time(over.asked.recv()).await.unwrap();
            over.listens.notify_one();
            over.until(id, is_fine).await;

            let come = || server.channel_open_forwarded_tcpip("localhost", port, "10.0.0.7", 5000);
            assert!(in_time(come()).await.is_err());
            let last = (RefusedWhy::Unreachable, format!("127.0.0.1:{dest}"));
            assert_eq!(over.refused(id, 1).await, last);
            let _service = TcpListener::bind(("127.0.0.1", dest)).await.unwrap();
            let _through = in_time(come()).await.unwrap();
            over.until(id, is_fine).await;
        });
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
            signal: None,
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
        let free = free_port_near(None, port).unwrap();
        assert!(free > port);
        assert!(std::net::TcpListener::bind(("127.0.0.1", free)).is_ok());
    }

    #[test]
    fn the_ports_to_offer_are_ones_that_may_be_used() {
        let first = |port| ports_near(port).next();
        assert_eq!(first(80), Some(8080));
        assert_eq!(first(443), Some(8443));
        assert_eq!(first(5433), Some(5434));
        assert_eq!(first(65535), None);
        assert_eq!(ports_near(65500).last(), Some(65535));
        // As those of Windows: 50000 to 50299.
        let set_aside = 50_000..50_300;
        let free = ports_near(50_000).find(|p| !set_aside.contains(p));
        assert_eq!(free, Some(50_301));
        // Each one is tried, while the page is drawn.
        assert_eq!(ports_near(5433).count(), 120);
    }

    /// UI-161: a port that the system does not allow is not a taken one.
    #[test]
    fn why_a_port_cannot_be_listened_on() {
        let why = |kind: ErrorKind| cannot_listen(&kind.into(), "10.0.0.9", 80);
        assert_eq!(
            why(ErrorKind::AddrInUse),
            TunnelError::PortInUse {
                port: 80,
                remote: false
            }
        );
        assert_eq!(
            why(ErrorKind::PermissionDenied),
            TunnelError::PortNotAllowed { port: 80 }
        );
        assert_eq!(
            why(ErrorKind::AddrNotAvailable),
            TunnelError::BadAddress("10.0.0.9".into())
        );
        assert!(matches!(why(ErrorKind::OutOfMemory), TunnelError::Other(_)));
    }

    /// Without a runtime: the interface asks from any thread.
    #[test]
    fn a_port_is_looked_at_where_the_tunnel_will_listen() {
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = taken.local_addr().unwrap().port();
        let busy = Some(TunnelError::PortInUse {
            port,
            remote: false,
        });
        for here in [None, Some(""), Some("localhost"), Some("127.0.0.1")] {
            assert_eq!(listen_problem(here, port), busy, "{here:?}");
        }
        drop(taken);
        for here in [None, Some("*"), Some("0.0.0.0")] {
            assert_eq!(listen_problem(here, port), None, "{here:?}");
            // It does not keep it: asked again, it is free.
            assert_eq!(listen_problem(here, port), None, "{here:?}");
        }
        // An address for documentation (RFC 5737): no computer has it.
        for elsewhere in ["192.0.2.7", "not an address"] {
            assert_eq!(
                listen_problem(Some(elsewhere), port),
                Some(TunnelError::BadAddress(elsewhere.into()))
            );
        }
    }
}
