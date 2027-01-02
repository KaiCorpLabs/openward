//! Logins that ask the person something, made once for all the panes of a
//! host that wait for one: a password, a code or a touch does for them all,
//! on opening them and after a cut (CX-108). A host that lets its panes in
//! without asking gives each a connection of its own, as ever.
//!
//! A login runs in a task of its own, not in the pane's: closing the one it
//! started for, or cancelling there, leaves it to the others. It tells those
//! who wait how it goes, and each shows it in its own place: they all see the
//! question, and the first to answer answers for all.
//!
//! Whether a host asks is only known once it does. The first logins to one go
//! at once, each on its own; the first that has something to ask goes on for
//! all ([`Logins::asks`]), and the others end there. From then on it is known,
//! for as long as the app runs, and they wait for each other from the start:
//! no telephone gets a code per pane.

use std::future::pending;
use std::sync::{Arc, Mutex};

use tokio::sync::{mpsc, oneshot};
use tokio::task::AbortHandle;
use vaelik_ssh::client::Session;

use crate::connect::{self, Ctx, Got, lock};
use crate::events::{Answer, Asked, Connected, Event, EventSink, Failure, NetCause, Prompt, Stage};
use crate::live::{Live, Seat};
use crate::plan::{Plan, ReuseProfile};

/// Logins in course, and what is known of how each host does it.
#[derive(Default)]
pub(crate) struct Logins(Mutex<State>);

#[derive(Default)]
struct State {
    next: u64,
    going: Vec<Login>,
    known: Vec<(ReuseProfile, Known)>,
}

/// What the logins of a profile have shown since the app started.
#[derive(Clone, Copy, Default)]
struct Known {
    /// Whether they ask the person something.
    asks: Option<bool>,
    /// The last one asked nothing, and took a step that may have.
    quiet: bool,
    /// The server has held several sessions on one connection.
    several: bool,
    /// How many connections in a row it closed as one more session opened.
    hung_up: u8,
    /// It lets no more than one in: each pane logs in by itself.
    apart: bool,
}

struct Login {
    id: u64,
    profile: ReuseProfile,
    /// The access to the vault it started with.
    epoch: Option<u64>,
    /// It goes on for every pane of its profile: those that come wait for it.
    for_all: bool,
    /// It asked something, other than to trust a host key.
    asked: bool,
    /// It took a step that may have.
    may_have: bool,
    /// Someone has answered something.
    answered: bool,
    waiting: Vec<Waiting>,
    /// How far it is, for those that come later.
    stage: Option<Event>,
    /// What the server it is at has said, for them too.
    banner: Option<Event>,
    question: Option<Question>,
    task: AbortHandle,
}

struct Question {
    number: u64,
    prompt: Prompt,
    answer: oneshot::Sender<Answer>,
}

struct Waiting {
    id: u64,
    tell: mpsc::UnboundedSender<Told>,
    /// It came after the last answer: if that was wrong, or was to stop, it
    /// had no part in it.
    late: bool,
    /// It came with the question on screen already, for who knows how long:
    /// the server may have hung up by then.
    found_asking: bool,
}

/// What a login tells those who wait for it, in order.
enum Told {
    Event(Event),
    Ask(u64, Prompt),
    /// Someone answered it, or it is asked no more.
    Answered(u64),
    /// How many wait for it now.
    Together(usize),
    Over(Got, Outcome),
}

enum Outcome {
    /// It is up; `true` for one of those who waited.
    Up(Arc<Live>, bool),
    /// Not for this one, that is to look again: it asked nothing, and there
    /// is a connection for each, or what ended it was not its doing.
    Again,
    Failed(Failure),
}

impl Login {
    fn tell(&self, told: impl Fn() -> Told) {
        for w in &self.waiting {
            let _ = w.tell.send(told());
        }
    }

    /// One more waits for it, and is told what the others were.
    fn take_in(&mut self, mut new: Waiting) {
        new.late = self.answered && self.question.is_none();
        new.found_asking = self.question.is_some();
        let tell = new.tell.clone();
        self.waiting.push(new);
        // First: what is asked is then known to be for them all.
        self.count();
        for event in self.stage.iter().chain(&self.banner) {
            let _ = tell.send(Told::Event(event.clone()));
        }
        if let Some(q) = &self.question {
            let _ = tell.send(Told::Ask(q.number, q.prompt.clone()));
        }
    }

    fn count(&self) {
        let waiting = self.waiting.len();
        self.tell(|| Told::Together(waiting));
    }
}

impl State {
    fn number(&mut self) -> u64 {
        self.next += 1;
        self.next
    }

    fn login(&mut self, id: u64) -> Option<&mut Login> {
        self.going.iter_mut().find(|l| l.id == id)
    }

    fn known(&mut self, profile: &ReuseProfile) -> &mut Known {
        let at = match self.known.iter().position(|(p, _)| p == profile) {
            Some(at) => at,
            None => {
                self.known.push((profile.clone(), Known::default()));
                self.known.len() - 1
            }
        };
        &mut self.known[at].1
    }

    /// The login that goes on for everyone of `profile`, if there is one. One
    /// started before the vault was locked may end for that, and is no one
    /// else's.
    fn for_all(&mut self, profile: &ReuseProfile, epoch: Option<u64>) -> Option<&mut Login> {
        self.going
            .iter_mut()
            .find(|l| l.for_all && l.epoch == epoch && l.profile == *profile)
    }

    /// Whether login `id` goes on for everyone, from now on if it did not. If
    /// another does already, those who waited for this one wait for that, and
    /// this one is over.
    fn goes_on(&mut self, id: u64) -> bool {
        let Some(at) = self.going.iter().position(|l| l.id == id) else {
            return false;
        };
        let profile = self.going[at].profile.clone();
        if self.going[at].for_all || self.known(&profile).apart {
            return true;
        }
        if self.for_all(&profile, self.going[at].epoch).is_none() {
            self.going[at].for_all = true;
            return true;
        }
        let over = self.going.swap_remove(at);
        over.task.abort();
        if let Some(other) = self.for_all(&profile, over.epoch) {
            for waiting in over.waiting {
                other.take_in(waiting);
            }
        }
        false
    }

    /// `waiting` leaves its login, which ends with the last of them.
    fn leave(&mut self, waiting: u64) {
        let Some(at) = self.with(waiting) else { return };
        let login = &mut self.going[at];
        login.waiting.retain(|w| w.id != waiting);
        if login.waiting.is_empty() {
            self.going.swap_remove(at).task.abort();
        } else {
            login.count();
        }
    }

    /// Where the login that `waiting` waits for is.
    fn with(&self, waiting: u64) -> Option<usize> {
        self.going
            .iter()
            .position(|l| l.waiting.iter().any(|w| w.id == waiting))
    }
}

impl Logins {
    /// Login `id` is about to ask the person something. False if it is not
    /// to: another one asks for all, and this one is over.
    pub fn asks(&self, id: u64) -> bool {
        let mut s = lock(&self.0);
        if !s.goes_on(id) {
            return false;
        }
        let Some(login) = s.login(id) else {
            return false;
        };
        login.asked = true;
        let profile = login.profile.clone();
        s.known(&profile).asks = Some(true);
        true
    }

    /// As [`Logins::asks`], when it may be that it asks: what it does next
    /// already tells the person, with a code sent to a telephone. It is not in
    /// the way of the others where the last one got in without asking (a saved
    /// password).
    pub fn may_ask(&self, id: u64) -> bool {
        let mut s = lock(&self.0);
        let Some(login) = s.login(id) else {
            return false;
        };
        login.may_have = true;
        let (profile, epoch) = (login.profile.clone(), login.epoch);
        let quiet = s.known(&profile).quiet && s.for_all(&profile, epoch).is_none();
        quiet || s.goes_on(id)
    }

    /// Asks everyone who waits for login `id`, until one of them answers.
    /// Never returns in one that is over.
    pub async fn ask(&self, id: u64, prompt: Prompt) -> Answer {
        let trusts = matches!(prompt, Prompt::HostKey { .. });
        // Trusting a host key is asked once, and not in the next login.
        let goes_on = if trusts {
            lock(&self.0).goes_on(id)
        } else {
            self.asks(id)
        };
        if !goes_on {
            return pending().await;
        }
        let (answer, answered) = oneshot::channel();
        let number = {
            let mut s = lock(&self.0);
            let number = s.number();
            if let Some(login) = s.login(id) {
                for w in &mut login.waiting {
                    (w.late, w.found_asking) = (false, false);
                }
                login.tell(|| Told::Ask(number, prompt.clone()));
                login.question = Some(Question {
                    number,
                    prompt,
                    answer,
                });
            }
            number
        };
        let _withdraw = Withdraw {
            logins: self,
            login: id,
            number,
        };
        answered.await.unwrap_or(Answer::Cancel)
    }

    /// What the one who waits as `waiting` answers to question `number`. The
    /// failure it leaves with, if it is what it chose.
    fn answer(&self, waiting: u64, number: u64, answer: Answer) -> Option<Failure> {
        let mut s = lock(&self.0);
        let at = s.with(waiting)?;
        let login = &mut s.going[at];
        let question = login.question.take_if(|q| q.number == number)?;
        // The others may still want it: only this one leaves. A server that
        // is not to be trusted is not for any of them, and to give no
        // passphrase is to go on without that key.
        let for_all = matches!(
            question.prompt,
            Prompt::HostKey { .. } | Prompt::Passphrase { .. }
        );
        if matches!(answer, Answer::Cancel) && login.waiting.len() > 1 && !for_all {
            login.question = Some(question);
            s.leave(waiting);
            return Some(Failure::Cancelled);
        }
        login.answered = true;
        for w in login.waiting.iter().filter(|w| w.id != waiting) {
            let _ = w.tell.send(Told::Answered(number));
        }
        let _ = question.answer.send(answer);
        None
    }

    /// The server held several sessions on a connection.
    fn holds_several(&self, plan: &Plan) {
        let mut s = lock(&self.0);
        let known = s.known(&plan.reuse_profile());
        (known.several, known.apart) = (true, false);
    }

    /// The server let no more than one in: from then on each pane logs in by
    /// itself, unless it held several before.
    fn holds_one(&self, plan: &Plan) {
        let mut s = lock(&self.0);
        let known = s.known(&plan.reuse_profile());
        known.apart = !known.several;
    }

    /// The server closed the connection as one more session opened. It may
    /// have been a cut: once is not enough to tell.
    fn hung_up(&self, plan: &Plan) {
        let mut s = lock(&self.0);
        let known = s.known(&plan.reuse_profile());
        known.hung_up = known.hung_up.saturating_add(1);
        known.apart = !known.several && known.hung_up > 1;
    }

    pub fn are_apart(&self, plan: &Plan) -> bool {
        lock(&self.0).known(&plan.reuse_profile()).apart
    }

    /// Waits for the login that goes on for everyone, or starts one: unless a
    /// connection came up after `seen`, which may be the one to use.
    fn join(
        self: &Arc<Self>,
        plan: &Plan,
        ctx: &Ctx,
        seen: u64,
    ) -> Option<(Here, mpsc::UnboundedReceiver<Told>)> {
        let (profile, epoch) = (plan.reuse_profile(), epoch(ctx));
        let (tell, told) = mpsc::unbounded_channel();
        let mut s = lock(&self.0);
        let new = Waiting {
            id: s.number(),
            tell,
            late: false,
            found_asking: false,
        };
        let here = Here {
            logins: Arc::clone(self),
            waiting: new.id,
        };
        let known = *s.known(&profile);
        if !known.apart
            && let Some(login) = s.for_all(&profile, epoch)
        {
            login.take_in(new);
            return Some((here, told));
        }
        // It is there before its login goes from here.
        if ctx.live.added() != seen {
            // `here` takes the lock as it goes.
            drop(s);
            return None;
        }
        let id = s.number();
        let its = Ctx {
            sink: Arc::new(Everyone {
                logins: Arc::clone(self),
                login: id,
            }),
            login: Some(id),
            progress: Arc::default(),
            ..ctx.clone()
        };
        let task = ctx.runtime.spawn(run(plan.clone(), its, id));
        s.going.push(Login {
            id,
            profile,
            epoch,
            for_all: known.asks == Some(true) && !known.apart,
            asked: false,
            may_have: false,
            answered: false,
            waiting: vec![new],
            stage: None,
            banner: None,
            question: None,
            task: task.abort_handle(),
        });
        Some((here, told))
    }

    /// Whether the connection login `id` made is for all its panes.
    fn is_shared(&self, id: u64) -> bool {
        let mut s = lock(&self.0);
        let Some((asked, profile)) = s.login(id).map(|l| (l.asked, l.profile.clone())) else {
            return false;
        };
        asked && !s.known(&profile).apart
    }

    /// Login `id` is over, and those who waited for it are told.
    fn over(&self, id: u64, got: Got, how: Result<Arc<Live>, Failure>) {
        let mut s = lock(&self.0);
        let Some(at) = s.going.iter().position(|l| l.id == id) else {
            return;
        };
        let login = s.going.swap_remove(at);
        if how.is_ok() {
            let known = s.known(&login.profile);
            known.quiet = login.may_have && !login.asked;
            if !login.asked {
                known.asks = Some(false);
            }
        }
        for (i, waiting) in login.waiting.into_iter().enumerate() {
            let outcome = match &how {
                Ok(live) if i == 0 || live.is_shared() => Outcome::Up(Arc::clone(live), i == 0),
                Ok(_) => Outcome::Again,
                Err(failure) if waiting.late && is_for_an_answer(failure) => Outcome::Again,
                Err(Failure::Network {
                    cause: NetCause::Lost,
                    ..
                }) if waiting.found_asking => Outcome::Again,
                Err(failure) => Outcome::Failed(failure.clone()),
            };
            let _ = waiting.tell.send(Told::Over(got, outcome));
        }
    }
}

/// Whether a login that ended like this did for what someone answered.
fn is_for_an_answer(failure: &Failure) -> bool {
    matches!(
        failure,
        Failure::Cancelled | Failure::AuthFailed { .. } | Failure::HostKeyRejected { .. }
    )
}

fn epoch(ctx: &Ctx) -> Option<u64> {
    ctx.security.gate().ticket().ok()
}

/// Withdraws a question that is asked no more: its login went on without the
/// answer, or ended.
struct Withdraw<'a> {
    logins: &'a Logins,
    login: u64,
    number: u64,
}

impl Drop for Withdraw<'_> {
    fn drop(&mut self) {
        let mut s = lock(&self.logins.0);
        if let Some(login) = s.login(self.login)
            && let Some(q) = login.question.take_if(|q| q.number == self.number)
        {
            login.tell(|| Told::Answered(q.number));
        }
    }
}

/// Someone who waits for a login, until this goes.
struct Here {
    logins: Arc<Logins>,
    waiting: u64,
}

impl Drop for Here {
    fn drop(&mut self) {
        lock(&self.logins.0).leave(self.waiting);
    }
}

/// Where the events of a login go: to those who wait for it.
struct Everyone {
    logins: Arc<Logins>,
    login: u64,
}

impl EventSink for Everyone {
    fn send(&self, event: Event) {
        let mut s = lock(&self.logins.0);
        if let Some(login) = s.login(self.login) {
            login.tell(|| Told::Event(event.clone()));
            match event {
                Event::Stage { stage, .. } => {
                    // It is at another server, or at the same one again.
                    if stage == Stage::Connecting {
                        login.banner = None;
                    }
                    login.stage = Some(event);
                }
                Event::Banner { .. } => login.banner = Some(event),
                _ => {}
            }
        }
    }
}

/// Login `id`, from the first hop to telling how it went.
async fn run(plan: Plan, ctx: Ctx, id: u64) {
    /// If it ends without saying how: nobody is left waiting.
    struct Ends(Arc<Logins>, u64);

    impl Drop for Ends {
        fn drop(&mut self) {
            let failure = Failure::Other("the login ended".into());
            self.0.over(self.1, Got::default(), Err(failure));
        }
    }

    let ends = Ends(Arc::clone(&ctx.logins), id);
    let how = connect::run(&plan, &ctx).await.map(|sessions| {
        let live = up(&plan, &ctx, id, sessions);
        // Before the login goes: who does not find one finds the other.
        ctx.live.add(&live);
        // Whoever waited may be gone by now, and the host's tunnels still wait.
        if let Some(host) = plan.hops.last().and_then(|hop| hop.host) {
            ctx.tunnels.wake(host);
        }
        live
    });
    ends.0.over(id, ctx.progress.take(), how);
}

fn up(plan: &Plan, ctx: &Ctx, id: u64, sessions: Vec<Session>) -> Arc<Live> {
    let shared = ctx.logins.is_shared(id);
    Live::new(plan, sessions, ctx.runtime.clone(), shared)
}

/// Logs in by `plan`, asking `ctx`'s sink what it takes, or waits for the
/// login that does already. `None` if it is to look again for a connection
/// that is up: one was made after `seen`, or it is not to wait for the others.
/// With it, whether it is the one of those who waited that it came up for.
pub(crate) async fn log_in(
    plan: &Plan,
    ctx: &Ctx,
    seen: u64,
) -> Result<Option<(Arc<Live>, bool)>, Failure> {
    let Some((here, mut told)) = ctx.logins.join(plan, ctx, seen) else {
        return Ok(None);
    };
    let mut counted = Counted { ctx, waiting: 1 };
    let mut asked: Option<(u64, Asked)> = None;
    loop {
        let answered = async {
            match &mut asked {
                Some((_, asked)) => asked.answer().await,
                None => pending().await,
            }
        };
        let (number, answer) = tokio::select! {
            biased;
            next = told.recv() => match next {
                Some(Told::Event(event)) => {
                    ctx.sink.send(event);
                    continue;
                }
                Some(Told::Together(waiting)) => {
                    counted.tell(waiting);
                    continue;
                }
                Some(Told::Answered(number)) => {
                    if let Some((_, gone)) = asked.take_if(|(n, _)| *n == number) {
                        ctx.sink.send(Event::PromptGone { id: gone.id() });
                    }
                    continue;
                }
                Some(Told::Ask(number, prompt)) => {
                    match ctx.prompts.put(&ctx.sink, prompt, &ctx.security.gate()) {
                        Some(waits) => {
                            asked = Some((number, waits));
                            continue;
                        }
                        // The vault was locked: nobody is asked.
                        None => (number, Answer::Cancel),
                    }
                }
                Some(Told::Over(got, outcome)) => {
                    ctx.progress.went(got);
                    return match outcome {
                        Outcome::Up(live, first) => Ok(Some((live, first))),
                        Outcome::Again => Ok(None),
                        Outcome::Failed(failure) => Err(failure),
                    };
                }
                // It tells how it ended before it goes.
                None => return Err(Failure::Other("the login ended".into())),
            },
            answer = answered => {
                let (number, _) = asked.take().expect("it was asked");
                (number, answer)
            }
        };
        if let Some(failure) = ctx.logins.answer(here.waiting, number, answer) {
            ctx.progress.went(Got {
                noticed: true,
                worked: false,
            });
            return Err(failure);
        }
    }
}

/// Tells how many wait for the login, and that there is only one once there
/// is nothing to wait for.
struct Counted<'a> {
    ctx: &'a Ctx,
    waiting: usize,
}

impl Counted<'_> {
    fn tell(&mut self, waiting: usize) {
        if waiting != self.waiting {
            self.waiting = waiting;
            self.ctx.sink.send(Event::Together { waiting });
        }
    }
}

impl Drop for Counted<'_> {
    fn drop(&mut self) {
        self.tell(1);
    }
}

/// A server that lets no session in on a connection just made is asked again,
/// on another, if there were others waiting for it: up to this many times.
const ROUNDS: usize = 3;

/// The server lets no more sessions in on that connection: another may do.
pub(crate) struct NoRoom;

/// A session (a shell, an SFTP browser) over a connection that others may use
/// too. Some servers do not take more than one: what it finds is known for the
/// next.
pub(crate) struct Visit {
    seat: Seat,
    logins: Arc<Logins>,
    plan: Plan,
    /// The connection was made for it.
    new: bool,
    /// Which one it is of those it has tried, from 1.
    round: usize,
}

impl Visit {
    pub fn new(plan: &Plan, ctx: &Ctx, (live, new): (Arc<Live>, bool), round: usize) -> Self {
        Self {
            seat: live.seat(),
            logins: Arc::clone(&ctx.logins),
            plan: plan.clone(),
            new,
            round,
        }
    }

    pub fn live(&self) -> &Arc<Live> {
        self.seat.live()
    }

    /// Whether there are other sessions on it.
    pub fn has_others(&self) -> bool {
        !self.seat.is_alone()
    }

    /// The server let it in: what is told of the connection.
    pub fn connected(&self) -> Connected {
        self.seat.opened();
        if self.new {
            self.live().connected.clone()
        } else {
            self.live().connected_again()
        }
    }

    /// The server did not let it in, for `error`. Whether another connection
    /// is worth trying: not if this one was new and nobody got in.
    pub fn was_refused(&self, error: &vaelik_ssh::Error) -> bool {
        if !matches!(error, vaelik_ssh::Error::NoMoreSessions) {
            return false;
        }
        let (open, waiting) = self.seat.refused();
        let never = waiting == 0 || self.round >= ROUNDS || !self.live().target().has_let_in();
        if self.new && open == 0 && never {
            return false;
        }
        if open <= 1 && waiting == 0 {
            self.logins.holds_one(&self.plan);
        }
        true
    }

    /// Whether the server closed the connection as this session was opening,
    /// with others on it: some do that to one too many, and it may get in over
    /// another.
    pub fn was_hung_up(&self) -> bool {
        self.round < ROUNDS && self.seat.is_hung_up()
    }

    /// As [`Visit::was_hung_up`], asking the server if it may be: the
    /// connection can take a moment to know.
    pub async fn is_hung_up(&self) -> bool {
        self.seat.had_company() && self.live().is_gone().await && self.was_hung_up()
    }
}

impl Drop for Visit {
    fn drop(&mut self) {
        if self.seat.were_several() {
            self.logins.holds_several(&self.plan);
        } else if self.seat.was_too_many() {
            self.logins.hung_up(&self.plan);
        }
    }
}

#[cfg(test)]
mod tests {
    use tokio::runtime::Runtime;
    use tokio::task::JoinHandle;

    use super::*;
    use crate::local::Local;

    type Told = mpsc::UnboundedReceiver<super::Told>;

    struct Host {
        logins: Arc<Logins>,
        runtime: Runtime,
        plan: Plan,
    }

    impl Host {
        fn new() -> Self {
            Self {
                logins: Arc::default(),
                runtime: Runtime::new().unwrap(),
                plan: Plan::for_address(
                    "host.example",
                    Some("demo".into()),
                    Some(22),
                    vaelik_vault::proto::Protocol::Ssh,
                    &Local::from_env(),
                ),
            }
        }

        /// A login that goes on for `waiting` of them: its number, and each
        /// with what it hears.
        fn login(&self, waiting: usize) -> (u64, Vec<(u64, Told)>) {
            let mut s = lock(&self.logins.0);
            let id = s.number();
            let mut login = Login {
                id,
                profile: self.plan.reuse_profile(),
                epoch: None,
                for_all: false,
                asked: false,
                may_have: false,
                answered: false,
                waiting: Vec::new(),
                stage: None,
                banner: None,
                question: None,
                task: self.runtime.spawn(pending::<()>()).abort_handle(),
            };
            let all = (0..waiting)
                .map(|_| {
                    let (tell, told) = mpsc::unbounded_channel();
                    let id = s.number();
                    login.waiting.push(Waiting {
                        id,
                        tell,
                        late: false,
                        found_asking: false,
                    });
                    (id, told)
                })
                .collect();
            s.going.push(login);
            (id, all)
        }

        /// One more waits for `login`.
        fn joins(&self, login: u64) -> (u64, Told) {
            let mut s = lock(&self.logins.0);
            let (tell, told) = mpsc::unbounded_channel();
            let id = s.number();
            s.login(login).unwrap().take_in(Waiting {
                id,
                tell,
                late: false,
                found_asking: false,
            });
            (id, told)
        }

        fn ask(&self, login: u64, prompt: Prompt) -> JoinHandle<Answer> {
            let logins = Arc::clone(&self.logins);
            self.runtime
                .spawn(async move { logins.ask(login, prompt).await })
        }
    }

    fn password() -> Prompt {
        Prompt::Password {
            user: "demo".into(),
            host: "host.example".into(),
            retry: false,
            old_rsa: false,
        }
    }

    fn host_key() -> Prompt {
        Prompt::HostKey {
            label: "host".into(),
            host: "host.example".into(),
            port: 22,
            algorithm: "ssh-ed25519".into(),
            fingerprint: "SHA256:key".into(),
            known_types: Vec::new(),
            in_doubt: None,
        }
    }

    /// The number of the question that it is told of next.
    fn asked(told: &mut Told) -> u64 {
        loop {
            match told.blocking_recv().expect("it goes on") {
                super::Told::Ask(number, _) => return number,
                super::Told::Together(_) => {}
                _ => panic!("not a question"),
            }
        }
    }

    fn outcome(told: &mut Told) -> Outcome {
        loop {
            if let super::Told::Over(_, outcome) = told.blocking_recv().expect("it ends") {
                return outcome;
            }
        }
    }

    #[test]
    fn of_two_logins_that_ask_the_second_waits_for_the_first() {
        let h = Host::new();
        let (first, mut one) = h.login(1);
        let (second, mut two) = h.login(1);
        assert!(h.logins.asks(first));
        assert!(!h.logins.asks(second));
        assert!(lock(&h.logins.0).login(second).is_none());
        let answer = h.ask(first, password());
        let number = asked(&mut one[0].1);
        assert_eq!(asked(&mut two[0].1), number);
        assert!(h.logins.answer(two[0].0, number, Answer::Accept).is_none());
        let told = one[0].1.blocking_recv().unwrap();
        assert!(matches!(told, super::Told::Answered(n) if n == number));
        let answer = h.runtime.block_on(answer).unwrap();
        assert!(matches!(answer, Answer::Accept));
        // From now on they wait from the start.
        assert_eq!(
            lock(&h.logins.0).known(&h.plan.reuse_profile()).asks,
            Some(true)
        );
    }

    /// CX-130: who comes later reads what the server said too, as long as it
    /// is of the server that the login is at.
    #[test]
    fn who_comes_later_hears_what_the_server_said() {
        let h = Host::new();
        let (login, _all) = h.login(1);
        let everyone = Everyone {
            logins: Arc::clone(&h.logins),
            login,
        };
        let stage = |stage| Event::Stage {
            hop: 0,
            hops: 2,
            label: "bastion".into(),
            stage,
        };
        let banner = Event::Banner {
            label: "bastion".into(),
            text: "Authorised use only.".into(),
        };
        let heard = |mut told: Told| {
            let mut events = Vec::new();
            while let Ok(told) = told.try_recv() {
                if let super::Told::Event(event) = told {
                    events.push(event);
                }
            }
            events
        };
        everyone.send(stage(Stage::Connecting));
        everyone.send(banner.clone());
        everyone.send(stage(Stage::Authenticating));
        let (_, told) = h.joins(login);
        assert_eq!(heard(told), [stage(Stage::Authenticating), banner]);
        everyone.send(stage(Stage::Connecting));
        let (_, told) = h.joins(login);
        assert_eq!(heard(told), [stage(Stage::Connecting)]);
    }

    #[test]
    fn who_cancels_leaves_and_the_question_stays_for_the_others() {
        let h = Host::new();
        let (login, mut all) = h.login(2);
        let answer = h.ask(login, password());
        let number = asked(&mut all[0].1);
        let left = h.logins.answer(all[1].0, number, Answer::Cancel);
        assert_eq!(left, Some(Failure::Cancelled));
        assert!(!answer.is_finished());
        // The last one cancels the login.
        assert!(h.logins.answer(all[0].0, number, Answer::Cancel).is_none());
        let answer = h.runtime.block_on(answer).unwrap();
        assert!(matches!(answer, Answer::Cancel));
    }

    #[test]
    fn a_host_key_that_one_does_not_trust_is_for_nobody() {
        let h = Host::new();
        let (login, mut all) = h.login(2);
        let answer = h.ask(login, host_key());
        let number = asked(&mut all[0].1);
        assert!(h.logins.answer(all[1].0, number, Answer::Cancel).is_none());
        let answer = h.runtime.block_on(answer).unwrap();
        assert!(matches!(answer, Answer::Cancel));
        // It says nothing of whether logging in asks.
        assert_eq!(lock(&h.logins.0).known(&h.plan.reuse_profile()).asks, None);
    }

    #[test]
    fn going_on_without_a_key_is_for_all_who_wait() {
        let h = Host::new();
        let (login, mut all) = h.login(2);
        let passphrase = Prompt::Passphrase {
            key: "id_ed25519".into(),
            retry: false,
        };
        let answer = h.ask(login, passphrase);
        let number = asked(&mut all[0].1);
        assert!(h.logins.answer(all[1].0, number, Answer::Cancel).is_none());
        let answer = h.runtime.block_on(answer).unwrap();
        assert!(matches!(answer, Answer::Cancel));
        assert_eq!(lock(&h.logins.0).login(login).unwrap().waiting.len(), 2);
    }

    /// The server may have hung up long before the answer.
    #[test]
    fn one_that_finds_the_question_on_screen_asks_again_if_it_was_too_late() {
        let h = Host::new();
        let (login, mut one) = h.login(1);
        let answer = h.ask(login, password());
        let number = asked(&mut one[0].1);
        let mut later = h.joins(login);
        assert_eq!(asked(&mut later.1), number);
        assert!(h.logins.answer(later.0, number, Answer::Accept).is_none());
        h.runtime.block_on(answer).unwrap();
        let lost = Failure::lost("host".into());
        h.logins.over(login, Got::default(), Err(lost.clone()));
        assert!(matches!(outcome(&mut one[0].1), Outcome::Failed(f) if f == lost));
        assert!(matches!(outcome(&mut later.1), Outcome::Again));
    }

    #[test]
    fn one_that_comes_after_a_wrong_answer_has_no_part_in_it() {
        let h = Host::new();
        let (login, mut one) = h.login(1);
        let answer = h.ask(login, password());
        let number = asked(&mut one[0].1);
        let wrong = Answer::Text(Vec::new());
        assert!(h.logins.answer(one[0].0, number, wrong).is_none());
        h.runtime.block_on(answer).unwrap();
        let (_, mut late) = h.joins(login);
        let failure = Failure::Cancelled;
        h.logins.over(login, Got::default(), Err(failure.clone()));
        assert!(matches!(outcome(&mut one[0].1), Outcome::Failed(f) if f == failure));
        assert!(matches!(outcome(&mut late), Outcome::Again));
    }

    #[test]
    fn a_server_that_hangs_up_twice_on_a_second_session_gets_a_login_for_each() {
        let h = Host::new();
        h.logins.hung_up(&h.plan);
        assert!(!h.logins.are_apart(&h.plan), "it may have been a cut");
        h.logins.hung_up(&h.plan);
        assert!(h.logins.are_apart(&h.plan));
        let ((first, _one), (second, _two)) = (h.login(1), h.login(1));
        assert!(h.logins.asks(first));
        assert!(h.logins.asks(second));
        // It holds them after all, whatever it does later.
        h.logins.holds_several(&h.plan);
        h.logins.holds_one(&h.plan);
        assert!(!h.logins.are_apart(&h.plan));
    }
}
