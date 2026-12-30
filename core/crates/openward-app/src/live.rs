//! Connections more than one thing uses: a terminal and the SFTP browser of
//! the same host go over one, which closes when the last of them lets go. The
//! terminals of a host whose login asks the person something, too (see
//! [`crate::login`]).

use std::future::poll_fn;
use std::pin::pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, Weak};
use std::task::Poll;
use std::time::{Duration, Instant};

use openward_ssh::client::Session;
use openward_ssh::known_hosts::Verdict;
use tokio::runtime::Handle;
use tokio::sync::{Notify, watch};

use crate::alive::{self, Activity, Timing};
use crate::connect::lock;
use crate::events::{Connected, Health, Trust};
use crate::plan::{Plan, ReuseProfile};

pub(crate) struct Live {
    /// Jumps first, the target last: each runs over the one before.
    sessions: Vec<Session>,
    /// What the status bar says about it.
    pub connected: Connected,
    runtime: Handle,
    /// Trust and authentication settings under which `sessions` opened.
    reuse_profile: ReuseProfile,
    /// The server stopped answering: nothing should use it any more.
    lost: AtomicBool,
    /// Told when `lost` is set.
    given_up: Notify,
    room: Mutex<Room>,
}

/// The sessions (shells, SFTP browsers) that go over a connection.
#[derive(Default)]
struct Room {
    next: u64,
    /// Each with when it opened, if it has.
    seats: Vec<(u64, Option<Instant>)>,
    /// There were others when the last of them came.
    crowded: bool,
    /// More than one was open for a while.
    several: bool,
    /// It was told that it closed for one too many.
    blamed: bool,
    /// How many were open when the server let no more in (`MaxSessions`), and
    /// when that was.
    limit: Option<(usize, Instant)>,
}

impl Room {
    fn open(&self) -> usize {
        self.seats.iter().filter(|(_, at)| at.is_some()).count()
    }

    fn look(&mut self) {
        self.several |= self.seats.iter().filter(|(_, at)| settled(*at)).count() > 1;
    }
}

/// How long a session is open before it is one that the server holds: some
/// hang up on the second one.
const SETTLES: Duration = Duration::from_secs(5);

fn settled(opened: Option<Instant>) -> bool {
    opened.is_some_and(|at| at.elapsed() >= SETTLES)
}

/// How long a server that let no more sessions in is taken at its word: what
/// had the places then (the copies of a browser, too) may have ended.
const FULL_FOR: Duration = Duration::from_secs(300);

/// A session over a connection, until this goes.
pub(crate) struct Seat {
    live: Arc<Live>,
    id: u64,
}

impl Seat {
    pub fn live(&self) -> &Arc<Live> {
        &self.live
    }

    /// The server let it in.
    pub fn opened(&self) {
        let mut room = lock(&self.live.room);
        if let Some((_, at)) = room.seats.iter_mut().find(|(id, _)| *id == self.id) {
            *at = Some(Instant::now());
        }
        let open = room.open();
        if let Some((limit, _)) = &mut room.limit {
            *limit = open.max(*limit);
        }
    }

    /// Whether no other session goes over the connection.
    pub fn is_alone(&self) -> bool {
        lock(&self.live.room).seats.len() == 1
    }

    /// The server did not let it in. How many it has, and how many more wait
    /// for it to.
    pub fn refused(&self) -> (usize, usize) {
        let mut room = lock(&self.live.room);
        let open = room.open();
        room.limit = Some((open, Instant::now()));
        (open, room.seats.len().saturating_sub(open + 1))
    }

    /// Whether there has been another at the same time.
    pub fn had_company(&self) -> bool {
        lock(&self.live.room).crowded
    }

    /// Whether the server closed the connection as this one opened, or right
    /// after, and there were others: it may be for that.
    pub fn is_hung_up(&self) -> bool {
        let gone = !self.live.lost.load(Ordering::Relaxed)
            && self.live.sessions.iter().any(Session::is_closed);
        let room = lock(&self.live.room);
        let mine = room.seats.iter().find(|(id, _)| *id == self.id);
        let new = !mine.is_some_and(|(_, at)| settled(*at));
        gone && room.crowded && new
    }

    /// As [`Seat::is_hung_up`], told once for each connection.
    pub fn was_too_many(&self) -> bool {
        self.is_hung_up() && !std::mem::replace(&mut lock(&self.live.room).blamed, true)
    }

    /// Whether the server has held more than one at a time.
    pub fn were_several(&self) -> bool {
        let mut room = lock(&self.live.room);
        room.look();
        room.several
    }
}

impl Drop for Seat {
    fn drop(&mut self) {
        let mut room = lock(&self.live.room);
        room.look();
        room.seats.retain(|(id, _)| *id != self.id);
    }
}

impl Live {
    /// `shared` if it is for all the terminals of the host.
    pub fn new(plan: &Plan, sessions: Vec<Session>, runtime: Handle, shared: bool) -> Arc<Self> {
        let target = sessions.last().expect("a plan has hops");
        let hop = plan.hops.last().expect("a plan has hops");
        let info = target.info();
        let connected = Connected {
            user: Some(hop.user.clone()),
            protocol: crate::events::Protocol::Ssh,
            mosh: false,
            agent_forward: plan.agent_forward,
            host: hop.address.clone(),
            port: hop.port,
            post_quantum: info.post_quantum(),
            kex: info.kex,
            cipher: info.cipher,
            host_key_algorithm: info.host_key,
            fingerprint: info.host_key_fingerprint,
            trust: match info.verdict {
                Some(Verdict::Certified { ca, .. }) => Trust::Certified { ca },
                Some(Verdict::Learned) => Trust::New,
                _ => Trust::Known,
            },
            hops: plan.hops.len(),
            // Each hop starts once the one before let it in.
            connect_ms: sessions.iter().map(|s| s.info().connect_ms).sum(),
            shared,
        };
        Arc::new(Self {
            sessions,
            connected,
            runtime,
            reuse_profile: plan.reuse_profile(),
            lost: AtomicBool::new(false),
            given_up: Notify::new(),
            room: Mutex::default(),
        })
    }

    /// Whether it is for all the terminals of its host: its login asked the
    /// person something.
    pub fn is_shared(&self) -> bool {
        self.connected.shared
    }

    /// What is told of it to one who did not wait for its login: a key that
    /// was trusted then is known by now.
    pub fn connected_again(&self) -> Connected {
        let mut connected = self.connected.clone();
        if connected.trust == Trust::New {
            connected.trust = Trust::Known;
        }
        connected
    }

    /// One more session is about to open over it.
    pub fn seat(self: &Arc<Self>) -> Seat {
        let mut room = lock(&self.room);
        room.next += 1;
        let id = room.next;
        room.crowded = !room.seats.is_empty();
        room.seats.push((id, None));
        Seat {
            live: Arc::clone(self),
            id,
        }
    }

    /// Whether the server lets one more session in, as far as is known.
    pub fn has_room(&self) -> bool {
        let room = lock(&self.room);
        room.limit
            .is_none_or(|(limit, at)| room.open() < limit || at.elapsed() >= FULL_FOR)
    }

    pub fn target(&self) -> &Session {
        self.sessions.last().expect("a plan has hops")
    }

    /// Jumps first, the target last, as in the plan.
    pub fn sessions(&self) -> &[Session] {
        &self.sessions
    }

    /// Whether it goes through jump hosts.
    pub fn has_jumps(&self) -> bool {
        self.sessions.len() > 1
    }

    /// The round trip to each jump host, one after the other; None for one
    /// that does not answer `within`.
    pub async fn jump_rtts(&self, within: Duration) -> Vec<Option<u32>> {
        let mut rtts = Vec::with_capacity(self.sessions.len() - 1);
        for jump in &self.sessions[..self.sessions.len() - 1] {
            let sent = tokio::time::Instant::now();
            let answered = tokio::time::timeout(within, jump.ping()).await;
            rtts.push(matches!(answered, Ok(true)).then(|| {
                let rtt = tokio::time::Instant::now().saturating_duration_since(sent);
                rtt.as_millis().min(u128::from(u32::MAX)) as u32
            }));
        }
        rtts
    }

    pub fn is_closed(&self) -> bool {
        self.lost.load(Ordering::Relaxed) || self.sessions.iter().any(Session::is_closed)
    }

    /// Waits until it [is closed](Self::is_closed): the target, a jump host,
    /// or given up on.
    pub async fn closed(&self) {
        // Listening before looking: one given up on in between is not missed.
        let mut given_up = pin!(self.given_up.notified());
        given_up.as_mut().enable();
        if self.is_closed() {
            return;
        }
        let mut sessions: Vec<_> = (self.sessions.iter())
            .map(|s| Box::pin(s.closed()))
            .collect();
        let any = poll_fn(|cx| {
            let gone = (sessions.iter_mut()).any(|s| s.as_mut().poll(cx).is_ready());
            if gone { Poll::Ready(()) } else { Poll::Pending }
        });
        tokio::select! {
            () = any => {}
            () = given_up => {}
        }
    }

    /// Whether the server is there, asked once something on it failed: a
    /// connection can take a moment to know that it was cut. None if it does
    /// not say in time.
    pub async fn answers(&self) -> Option<bool> {
        if self.is_closed() {
            return Some(false);
        }
        let asked = tokio::time::Instant::now();
        let answered = tokio::time::timeout(ANSWER, self.target().ping()).await;
        // Its answer may be behind a lot of output for others, or have been
        // taken for that of something before it that the server skipped.
        answered.ok().or_else(|| {
            let heard = self.target().last_heard().is_some_and(|at| at > asked);
            heard.then_some(true)
        })
    }

    /// [`alive::watch`], where whatever comes over the connection counts as an
    /// answer: other sessions may be getting a lot.
    pub async fn watch(
        &self,
        activity: Option<&Activity>,
        timing: Timing,
        report: impl FnMut(Health),
    ) -> Duration {
        let target = self.target();
        alive::watch(
            || target.ping(),
            || target.last_heard(),
            activity,
            timing,
            report,
        )
        .await
    }

    /// Whether the server is gone, or as good as.
    pub async fn is_gone(&self) -> bool {
        self.answers().await != Some(true)
    }

    /// Gives up on a server that stopped answering: its channels close,
    /// so the terminal and the SFTP browser on it reconnect, and the
    /// registry hands it to no one.
    pub fn mark_lost(self: &Arc<Self>) {
        self.lost.store(true, Ordering::Relaxed);
        self.given_up.notify_waiters();
        let me = Arc::clone(self);
        self.runtime.spawn(async move {
            for s in me.sessions.iter().rev() {
                // Its loop may be stuck writing to a peer that is gone.
                let _ = tokio::time::timeout(DISCONNECT, s.disconnect()).await;
            }
        });
    }

    pub fn runtime(&self) -> &Handle {
        &self.runtime
    }

    pub(crate) fn matches(&self, plan: &Plan) -> bool {
        self.reuse_profile == plan.reuse_profile()
    }
}

/// How long a server that is there may take to say so.
const ANSWER: Duration = Duration::from_secs(5);

/// How long saying goodbye to a server may take.
const DISCONNECT: Duration = Duration::from_secs(2);

impl Drop for Live {
    fn drop(&mut self) {
        let sessions = std::mem::take(&mut self.sessions);
        // Last hop first: each one runs inside the one before. A loop stuck
        // on a peer that is gone lets go of the sessions all the same.
        self.runtime.spawn(async move {
            for s in sessions.iter().rev() {
                let _ = tokio::time::timeout(DISCONNECT, s.disconnect()).await;
            }
        });
    }
}

/// Connections that are up. A live session itself carries the complete
/// trust and authentication profile that is allowed to reuse it.
#[derive(Default)]
pub(crate) struct Registry {
    live: Mutex<Vec<Weak<Live>>>,
    /// How many there have been.
    added: watch::Sender<u64>,
}

impl Registry {
    /// The open connections with the same security profile whose host keys
    /// also pass the caller's current trust check.
    pub fn find(
        &self,
        plan: &Plan,
        still_trusted: impl Fn(&Live) -> bool,
    ) -> impl Iterator<Item = Arc<Live>> {
        let candidates = {
            let mut live = lock(&self.live);
            live.retain(|weak| weak.strong_count() > 0);
            live.iter()
                .filter_map(Weak::upgrade)
                .filter(|live| live.matches(plan) && !live.is_closed())
                .collect::<Vec<_>>()
        };
        candidates
            .into_iter()
            .filter(move |live| still_trusted(live))
    }

    pub fn add(&self, conn: &Arc<Live>) {
        lock(&self.live).push(Arc::downgrade(conn));
        self.added.send_modify(|n| *n += 1);
    }

    /// How many connections there have been so far.
    pub fn added(&self) -> u64 {
        *self.added.borrow()
    }

    /// Hears of the connections that come up from now on.
    pub fn watch(&self) -> watch::Receiver<u64> {
        self.added.subscribe()
    }
}
