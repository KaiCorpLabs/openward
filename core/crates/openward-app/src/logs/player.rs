//! Plays a recording back into a terminal of its own, which the UI draws
//! like any other: forward at a speed, paused, or at any moment.
//!
//! Going back replays from the start without drawing in between: the
//! terminal's state is the sum of everything before. The recording may be a
//! gibibyte: it is read again each time, an event at a time, and none of it
//! is kept.

use std::io::{self, BufRead};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, Weak};
use std::thread;
use std::time::{Duration, Instant};

use super::cast::{Event, Events};
use super::text::TextFilter;
use crate::Terminal;
use crate::protected::given_up;

/// A silence longer than this plays as this long.
const IDLE_LIMIT: f64 = 2.0;
/// What the moment before another is.
const JUST_BEFORE: f64 = 1e-3;
/// How often a playing recording moves on.
const TICK: Duration = Duration::from_millis(16);

pub(super) type Input = Box<dyn BufRead + Send>;
/// Gives the recording from its start, each time it is asked. One at a time:
/// the one before is over by then.
pub(super) type Source = Box<dyn Fn() -> io::Result<Input> + Send>;

pub struct Player {
    term: Arc<Terminal>,
    /// The terminal's size when it began.
    size: (u16, u16),
    duration: f64,
    complete: bool,
    full_screen: bool,
    opens_at: f64,
    markers: Vec<(f64, String)>,
    /// How many events it had when it was opened. One still being written
    /// has more by now: they are not played.
    events: usize,
    /// Held for as long as a replay takes. Taken before `control`.
    state: Mutex<State>,
    /// What the interface asks and changes on its own thread. Held only to
    /// look or to write it down, so that nobody waits there for a replay.
    control: Mutex<Control>,
    /// It is let go: a replay going on gives up.
    closed: AtomicBool,
}

/// What the terminal shows, and what comes next.
struct State {
    /// None once it is closed, and the file and its key with it.
    source: Option<Source>,
    /// Open from the first event read to the last one.
    input: Option<Events<Input>>,
    /// Read, and not played yet.
    next: Option<(f64, Event)>,
    /// Those not read yet.
    left: usize,
    /// Seconds from the start.
    pos: f64,
}

#[derive(Clone, Copy)]
struct Control {
    pos: f64,
    playing: bool,
    speed: f64,
    /// A thread is moving it on.
    running: bool,
    /// It was at its end when it was told to play: from the start again.
    again: bool,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

impl State {
    /// When the next event is; none at the end. What cannot be read any more
    /// ends there.
    fn upcoming(&mut self) -> Option<f64> {
        if self.next.is_none() && self.left > 0 {
            if self.input.is_none() {
                self.input = self
                    .source
                    .as_ref()
                    .and_then(|open| open().ok())
                    .and_then(|input| Events::new(input).ok());
            }
            self.next = self.input.as_mut().and_then(Iterator::next);
            self.left = if self.next.is_some() {
                self.left - 1
            } else {
                0
            };
            if self.left == 0 {
                self.input = None;
            }
        }
        self.next.as_ref().map(|(at, _)| *at)
    }
}

impl Player {
    /// Reads all of it once, for what is asked of it later, and keeps only
    /// that. `full_screen`, if it is known ([`super::Entry::full_screen`]).
    /// It gives up as soon as `stop` is set.
    pub(super) fn open(
        source: Source,
        full_screen: Option<bool>,
        scrollback: usize,
        stop: &AtomicBool,
    ) -> io::Result<Arc<Self>> {
        let mut read = Events::new(source()?)?;
        let mut events = 0;
        let mut duration = 0.0_f64;
        let mut markers = Vec::new();
        // When it last left the full screen.
        let mut left = None;
        let mut filter = TextFilter::default();
        let mut look = full_screen != Some(false);
        for (t, event) in read.by_ref() {
            if stop.load(Ordering::Relaxed) {
                return Err(given_up());
            }
            events += 1;
            duration = duration.max(t);
            match event {
                Event::Output(text) if look => {
                    let was = filter.alt();
                    filter.feed(t, &text, &mut |_, _| {});
                    match (was, filter.alt()) {
                        (_, true) => left = None,
                        (true, false) => left = Some(t),
                        (false, false) => {}
                    }
                    // With text of its own it was not all in full screen.
                    look = full_screen.is_some() || !filter.has_text();
                }
                Event::Marker(label) => markers.push((t, label)),
                _ => {}
            }
        }
        filter.finish(&mut |_, _| {});
        let full_screen = full_screen.unwrap_or_else(|| filter.full_screen(false));
        let opens_at = left
            .filter(|_| full_screen)
            .map_or(duration, |t| (t - JUST_BEFORE).max(0.0));
        let size = (read.header.width, read.header.height);
        let complete = read.complete;
        drop(read);
        Ok(Arc::new(Self {
            term: Terminal::new(size.0, size.1, scrollback),
            size,
            duration,
            complete,
            full_screen,
            opens_at,
            markers,
            events,
            state: Mutex::new(State {
                source: Some(source),
                input: None,
                next: None,
                left: events,
                pos: 0.0,
            }),
            control: Mutex::new(Control {
                pos: 0.0,
                playing: false,
                speed: 1.0,
                running: false,
                again: false,
            }),
            closed: AtomicBool::new(false),
        }))
    }

    /// What it plays into: draw it, never type into it.
    pub fn terminal(&self) -> Arc<Terminal> {
        Arc::clone(&self.term)
    }

    /// Seconds from the start to the last event.
    pub fn duration(&self) -> f64 {
        self.duration
    }

    /// False when the recording stops short (the app closed suddenly).
    pub fn complete(&self) -> bool {
        self.complete
    }

    /// All of it went by in full screen ([`super::Entry::full_screen`]).
    pub fn full_screen(&self) -> bool {
        self.full_screen
    }

    /// The moment to show it at first: its end, or, if all of it went by
    /// in full screen, just before leaving it, with only a goodbye after.
    pub fn opens_at(&self) -> f64 {
        self.opens_at
    }

    /// The markers, `(seconds, label)`: commands (`$ …`) and OpenWard's
    /// own ([`super::cast::Mark`]).
    pub fn markers(&self) -> Vec<(f64, String)> {
        self.markers.clone()
    }

    /// Where it is; during a jump, where it was.
    pub fn position(&self) -> f64 {
        lock(&self.control).pos
    }

    pub fn playing(&self) -> bool {
        lock(&self.control).playing
    }

    /// Shows the screen as it was at `t` seconds. Whoever calls waits for
    /// all that is played until then.
    pub fn seek(&self, t: f64) {
        let mut s = lock(&self.state);
        let t = t.clamp(0.0, self.duration);
        if t < s.pos {
            self.rewind(&mut s);
        }
        self.advance(&mut s, t);
        let mut c = lock(&self.control);
        c.pos = t;
        c.again = false;
    }

    fn rewind(&self, s: &mut State) {
        self.term.reset(self.size.0, self.size.1);
        s.input = None;
        s.next = None;
        s.left = self.events;
        s.pos = 0.0;
    }

    /// Plays the events up to `t`.
    fn advance(&self, s: &mut State, t: f64) {
        while !self.closed.load(Ordering::Relaxed) && s.upcoming().is_some_and(|at| at <= t) {
            match s.next.take() {
                Some((_, Event::Output(text))) => self.term.feed(text.as_bytes()),
                Some((_, Event::Resize(cols, rows))) => self.term.resize(cols, rows),
                Some((_, Event::Marker(_))) | None => {}
            }
        }
        s.pos = t;
    }

    /// Plays on from where it is (from the start, if it was at the end),
    /// `speed` times as fast.
    pub fn play(self: &Arc<Self>, speed: f64) {
        if self.closed.load(Ordering::Relaxed) {
            return;
        }
        let mut c = lock(&self.control);
        let before = *c;
        if c.pos >= self.duration {
            c.pos = 0.0;
            c.again = true;
        }
        c.speed = speed.clamp(0.1, 64.0);
        c.playing = true;
        if !c.running {
            c.running = true;
            let me = Arc::downgrade(self);
            let started = thread::Builder::new()
                .name("openward-player".into())
                .spawn(move || run(&me));
            if started.is_err() {
                *c = before;
            }
        }
    }

    pub fn pause(&self) {
        lock(&self.control).playing = false;
    }

    /// Lets go of the recording and its key, for good. A replay going on
    /// gives up at its next event, so this does not wait for the rest.
    pub fn close(&self) {
        self.closed.store(true, Ordering::Relaxed);
        self.pause();
        let mut s = lock(&self.state);
        s.source = None;
        s.input = None;
        s.next = None;
        s.left = 0;
    }

    /// Told to let go, though it may be at it still.
    #[cfg(test)]
    pub(super) fn closed(&self) -> bool {
        self.closed.load(Ordering::Relaxed)
    }

    /// Runs `work` as in the middle of a long replay.
    #[cfg(test)]
    pub(super) fn replaying<T>(&self, work: impl FnOnce() -> T) -> T {
        let _state = lock(&self.state);
        work()
    }

    /// One step of playing: false when it stopped.
    fn tick(&self, real: f64) -> bool {
        let mut s = lock(&self.state);
        let now = {
            let mut c = lock(&self.control);
            let now = *c;
            c.running = c.playing;
            c.again = false;
            now
        };
        if now.again {
            self.rewind(&mut s);
        }
        if !now.playing {
            return false;
        }
        if let Some(at) = s.upcoming()
            && at - s.pos > IDLE_LIMIT
        {
            s.pos = at - IDLE_LIMIT;
        }
        let target = s.pos + real * now.speed;
        self.advance(&mut s, target);
        let ended = s.upcoming().is_none();
        let mut c = lock(&self.control);
        if c.again {
            // Told so meanwhile: the next step does it.
            return true;
        }
        if ended {
            s.pos = self.duration;
            c.playing = false;
            c.running = false;
        }
        c.pos = s.pos;
        !ended
    }
}

fn run(player: &Weak<Player>) {
    let mut last = Instant::now();
    loop {
        thread::sleep(TICK);
        let real = last.elapsed().as_secs_f64();
        last = Instant::now();
        // Gone with its last handle.
        let Some(player) = player.upgrade() else {
            return;
        };
        if !player.tick(real) {
            return;
        }
    }
}
