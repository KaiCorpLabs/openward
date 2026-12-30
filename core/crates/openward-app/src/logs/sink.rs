//! Follows a connection's events to keep its session log: the entry
//! begins when the shell is up, the recording notes the cuts and the
//! comebacks, and both end with the session.

use std::sync::{Arc, Mutex, MutexGuard, Weak};

use super::cast::Mark;
use super::{Begin, End, Logs, Session};
use crate::Terminal;
use crate::events::{Event, EventSink, Persistence};

pub(crate) struct LogSink {
    inner: Arc<dyn EventSink>,
    logs: Arc<Logs>,
    term: Weak<Terminal>,
    state: Mutex<State>,
}

struct State {
    /// What the entry will be, until it begins.
    begin: Option<Begin>,
    session: Option<Arc<Session>>,
    /// The connection went away and is being tried again.
    lost: bool,
    /// The shell coming up is in tmux.
    tmux: bool,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// Runs what waits for the disk. On one of the two threads of the network,
/// the rest of the sessions go on in another meanwhile.
fn off_the_network<T>(work: impl FnOnce() -> T) -> T {
    use tokio::runtime::{Handle, RuntimeFlavor::MultiThread};
    // A test may have a runtime of one thread, that cannot.
    if Handle::try_current().is_ok_and(|h| h.runtime_flavor() == MultiThread) {
        tokio::task::block_in_place(work)
    } else {
        work()
    }
}

impl LogSink {
    pub(crate) fn new(
        inner: Arc<dyn EventSink>,
        logs: &Arc<Logs>,
        term: &Arc<Terminal>,
        begin: Begin,
    ) -> Arc<Self> {
        Arc::new(Self {
            inner,
            logs: Arc::clone(logs),
            term: Arc::downgrade(term),
            state: Mutex::new(State {
                begin: Some(begin),
                session: None,
                lost: false,
                tmux: false,
            }),
        })
    }

    fn follow(&self, event: &Event) {
        let mut s = lock(&self.state);
        match event {
            Event::Persistent { state, .. } => {
                s.tmux = matches!(state, Persistence::New | Persistence::Resumed);
                if let Some(session) = &s.session {
                    session.set_tmux(s.tmux);
                    session.new_shell();
                }
            }
            Event::Connected(_) | Event::Started { .. } => {
                let mosh = matches!(event, Event::Connected(c) if c.mosh);
                // Whatever the shell before it was in.
                s.tmux &= !mosh;
                let plain = !s.tmux && !mosh;
                if let Some(session) = &s.session {
                    if plain {
                        session.set_plain(true);
                    }
                    // Of the others, the one in tmux was told already.
                    if mosh {
                        session.new_shell();
                    }
                    if s.lost {
                        session.mark(Mark::Back);
                        s.lost = false;
                    }
                    return;
                }
                let (Some(mut begin), Some(term)) = (s.begin.take(), self.term.upgrade()) else {
                    return;
                };
                let size = term.size();
                (begin.cols, begin.rows, begin.tmux) = (size.cols, size.rows, s.tmux);
                // If the recording cannot start, the entry alone, and it
                // says why.
                let mut lost = None;
                // Here and now: what comes out next goes in it.
                let session = off_the_network(|| {
                    self.logs.begin(begin.clone()).or_else(|e| {
                        if !begin.record {
                            return Err(e);
                        }
                        let why = e.to_string();
                        lost = Some(why.clone());
                        self.logs.begin_unrecorded(begin, why)
                    })
                });
                match session {
                    Ok(session) => {
                        session.set_plain(plain);
                        let (ui, logs) = (Arc::clone(&self.inner), Arc::downgrade(&self.logs));
                        let id = session.id();
                        session.watch(Arc::new(move || {
                            if let Some(logs) = logs.upgrade() {
                                logs.note_stop(&id);
                                logs.changed(Some(&id));
                            }
                            ui.send(Event::LogChanged);
                        }));
                        term.attach_log(Arc::clone(&session));
                        s.session = Some(session);
                    }
                    Err(_) => term.lose_log(lost),
                }
            }
            Event::Reconnecting { .. } | Event::AwaitingUnlock { .. } => {
                // The next shell says again whether it is in tmux.
                s.tmux = false;
                if let Some(session) = &s.session
                    && !s.lost
                {
                    session.mark(Mark::Lost);
                    s.lost = true;
                }
            }
            Event::Closed { failure, .. } => {
                if let Some(session) = s.session.take() {
                    if let Some(term) = self.term.upgrade() {
                        term.release_log(&session);
                    }
                    session.end_later(if failure.is_some() {
                        End::Lost
                    } else {
                        End::Closed
                    });
                } else if let Some(term) = self.term.upgrade() {
                    term.lose_log(None);
                }
            }
            _ => {}
        }
    }
}

impl EventSink for LogSink {
    fn send(&self, event: Event) {
        self.follow(&event);
        self.inner.send(event);
    }
}
