//! A terminal: the engine's state, the program behind it (a remote shell
//! over SSH or Telnet, a serial port, or a local shell), and the input and
//! frames the UI exchanges with it.
//!
//! The UI pulls damage frames with [`Terminal::poll`], once per refresh
//! while there is something to draw: the waker ([`Terminal::set_waker`])
//! tells it when there is again, so an idle terminal asks for no frames.
//! It sends input with the other methods; output from the program feeds
//! the engine from a background thread or task. The engine outlives the
//! connection, so a reconnect continues on the same screen.

pub use openward_ghostty::OptionAsAlt;
use std::io::Read;
use std::ops::Deref;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, Weak};
use std::thread;

use openward_ghostty::{
    GhosttyEngine, KeyAction, KeyInput, Link, MouseAction, MouseButton, MouseInput, Paste,
    SearchState, SelectedRow, mods,
};
use openward_pty::{Pty, Spawn};
use openward_ssh::client::{Held, HeldReader, HeldWriter};
use openward_ssh::russh::{ChannelMsg, Sig};
use openward_telnet::Telnet;
pub use openward_term::CursorShape;
use openward_term::{FrameEncoder, Size, TermEngine};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::{Notify, mpsc, watch};
use tokio::task::JoinHandle;

use crate::alive::Activity;
use crate::charset::{Coding, Decoder};
use crate::events::{Connected, Event, EventSink, Failure, SerialProblem};
use crate::local_sessions::{Kept, LocalServer};
use crate::logs::{self, End, Gap};
use crate::screen_history::{self, Client, ScreenHistory};

/// Turns off what a program that was cut may have left on (see
/// [`Terminal::new_shell`]): half an escape sequence, a link, the kitty
/// keyboard protocol, the mouse, focus and paste reports, reversed colors;
/// and then what a soft reset (DECSTR) covers, which moves nothing.
const PROGRAM_GONE: &[u8] = b"\x18\x1b]8;;\x1b\\\x1b[<99u\
\x1b[?9;1000;1002;1003l\x1b[?1005;1006;1015;1016l\x1b[?1004;2004;5522l\
\x1b[?2026;2031;2033;2048l\x1b[?5;67l\x1b[20l\x1b[!p";

#[derive(Clone, Copy, Debug)]
pub enum KeyKind {
    Down,
    Repeat,
    Up,
}

#[derive(Clone, Copy, Debug)]
pub enum PointerAction {
    Down,
    Up,
    Move,
}

#[derive(Clone, Copy, Debug)]
pub enum PointerButton {
    None,
    Left,
    Middle,
    Right,
}

/// Damage since the previous poll, and what the UI needs to route input.
pub struct Frame {
    /// Damage frame v1 (`openward-term`, frame.rs).
    pub frame: Vec<u8>,
    /// The program follows the mouse: clicks and wheel go to it.
    pub mouse_tracking: bool,
    pub bracketed_paste: bool,
    /// Kitty "report all keys": printable keys go through [`Terminal::key`].
    pub report_all_keys: bool,
    /// DECKPAM: so do the keypad's.
    pub keypad_application: bool,
    /// What the program set for itself over the theme (OSC 10, 11, 12);
    /// its palette changes come painted in the frame.
    pub program_foreground: Option<[u8; 3]>,
    pub program_background: Option<[u8; 3]>,
    pub program_cursor: Option<[u8; 3]>,
    pub alt_screen: bool,
    pub title: String,
    /// The selected range of each visible row that has one; empty without
    /// a selection.
    pub selection: Vec<SelectedRow>,
    /// A BEL arrived since the last poll.
    pub bell: bool,
    /// Something typed or pasted since the last poll went nowhere: what
    /// waits for the program, which is not reading, is already too much.
    pub input_lost: bool,
    pub cursor_blinks: bool,
    /// The find bar's search and its matches on screen, while it is open.
    pub search: Option<SearchState>,
}

/// What a hidden tab needs to know of its terminal.
pub struct Meta {
    pub title: String,
    /// As in [`Frame`].
    pub bell: bool,
    pub input_lost: bool,
}

/// Called when the screen changes after the UI last looked.
pub type Waker = Arc<dyn Fn() + Send + Sync>;

/// A terminal's session log, as its pane shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LogState {
    /// None when not even the entry could be made.
    pub id: Option<String>,
    /// There is a recording (not only the entry), even if it stopped.
    pub recording: bool,
    pub paused: bool,
    /// Nothing of what comes out is recorded any more, or ever was, and
    /// it was to be.
    pub stopped: Option<logs::Stopped>,
    /// Some output came faster than it could be written, and is missing.
    pub omitted: bool,
}

struct State {
    engine: GhosttyEngine,
    enc: FrameEncoder,
    dirty: bool,
    /// What comes is not to be drawn yet: GNU Screen is being asked where it
    /// is, and says so over the screen.
    hold: bool,
    /// The waker was called and the UI has not polled since: one call per
    /// look, however much output comes in between.
    notified: bool,
    waker: Option<Waker>,
    /// The session log of the connection going on, if one is kept.
    log: Option<Arc<logs::Session>>,
    /// Why there is not even that, if it was to be recorded.
    log_lost: Option<String>,
    /// Reads the host's output into UTF-8, when it writes another
    /// character set.
    decoder: Option<Decoder>,
    /// Something typed went nowhere, and the UI has not heard yet.
    input_lost: bool,
    /// Times that [`Shared::work`] took it.
    #[cfg(test)]
    holds: Arc<AtomicUsize>,
    /// The most bytes of output that went in at one of those times.
    #[cfg(test)]
    most_fed: usize,
}

impl State {
    /// Tells the log how the terminal is, if it left out some of what came
    /// before: it goes on from there. `last`: whatever it takes, because
    /// nothing else comes.
    fn catch_up(&self, last: bool) {
        let Some(log) = &self.log else { return };
        let Some(gap) = log.behind(last) else { return };
        if !last && !self.engine.at_ground() {
            // The rest of a sequence that began meanwhile would be read
            // there as text.
            return;
        }
        let drawn = (gap == Gap::Omitted).then(|| self.engine.drawn());
        log.catch_up(self.engine.screen_state(), drawn);
    }

    /// Takes a piece of output; returns the replies to the queries in it.
    fn output(&mut self, bytes: &[u8]) -> Vec<u8> {
        #[cfg(test)]
        {
            self.most_fed = self.most_fed.max(bytes.len());
        }
        // The engine and the log only see UTF-8.
        let decoded = self.decoder.as_mut().map(|d| d.decode(bytes));
        let mut rest = decoded.as_deref().unwrap_or(bytes);
        if self.log.as_ref().is_some_and(|l| l.behind(false).is_some()) {
            let n = self.engine.feed_to_ground(rest);
            rest = &rest[n..];
            self.catch_up(false);
        }
        self.engine.feed(rest);
        if let Some(log) = &self.log {
            log.output(rest);
        }
        self.touch();
        self.engine.take_host_writes()
    }

    /// Something to draw: tells the UI, once until it looks.
    fn touch(&mut self) {
        self.dirty = true;
        if !self.notified {
            self.notified = true;
            if let Some(wake) = &self.waker {
                wake();
            }
        }
    }
}

/// The most output that goes in without letting the UI in between.
const PIECE: usize = 16 * 1024;

/// A terminal's state, which the UI shares with what works on it: the
/// threads that feed it output and the one that compresses its history. The
/// mutex alone would not do: whoever lets it go and wants it again at once
/// tends to get it, however long the UI has been waiting.
struct Shared {
    state: Mutex<State>,
    /// Calls of the UI that wait for the state now.
    waiting: Mutex<usize>,
    /// None does any more.
    clear: Condvar,
}

/// To [`lock`] it as any other: what is done once, not in a loop.
impl Deref for Shared {
    type Target = Mutex<State>;

    fn deref(&self) -> &Self::Target {
        &self.state
    }
}

impl Shared {
    fn new(state: State) -> Self {
        Self {
            state: Mutex::new(state),
            waiting: Mutex::new(0),
            clear: Condvar::new(),
        }
    }

    /// The state for a call of the UI, which goes before any [`Self::work`]
    /// that has not begun.
    fn ui(&self) -> MutexGuard<'_, State> {
        *lock(&self.waiting) += 1;
        let state = lock(&self.state);
        let mut waiting = lock(&self.waiting);
        *waiting -= 1;
        if *waiting == 0 {
            self.clear.notify_all();
        }
        state
    }

    /// Does a short piece of work, once no call of the UI waits. That is
    /// soon: they wait for whoever has the state, and never for this.
    fn work<T>(&self, piece: impl FnOnce(&mut State) -> T) -> T {
        let waiting = lock(&self.waiting);
        let none = self.clear.wait_while(waiting, |calls| *calls > 0);
        drop(none.unwrap_or_else(|e| e.into_inner()));
        let mut state = lock(&self.state);
        #[cfg(test)]
        state.holds.fetch_add(1, Ordering::Relaxed);
        piece(&mut state)
    }
}

/// GNU Screen's client in a terminal, until that goes.
struct ScreenClient {
    server: Arc<LocalServer>,
    state: Weak<Shared>,
    io: Weak<Mutex<Io>>,
}

impl Client for ScreenClient {
    fn with(&self, act: &mut dyn FnMut(&mut ScreenHistory) -> Vec<u8>) -> Option<()> {
        let io = self.io.upgrade()?;
        let mut io = lock(&io);
        let Io::Pty {
            input,
            between: Between::Screen(history),
            ..
        } = &mut *io
        else {
            return None;
        };
        let keys = act(history);
        if !keys.is_empty() {
            input.send(keys);
        }
        Some(())
    }

    fn text(&self) -> Option<String> {
        let state = self.state.upgrade()?;
        let text = lock(&state).engine.screen_text();
        Some(text)
    }

    fn hold(&self, on: bool) {
        if let Some(state) = self.state.upgrade() {
            let mut s = lock(&state);
            s.hold = on;
            if !on {
                s.touch();
            }
        }
    }

    fn programs(&self) -> Vec<String> {
        self.server.foreground()
    }
}

pub(crate) enum Io {
    /// Not connected (yet, or any more): input goes nowhere.
    None,
    /// A local program: input queued for its writing thread.
    Pty {
        pty: Arc<Pty>,
        input: PtyInput,
        between: Between,
    },
    /// SSH or Telnet: input queued for the task that sends it.
    Remote {
        tx: mpsc::Sender<RemoteCmd>,
        window: watch::Sender<WindowChange>,
    },
    /// A serial port: input queued for its writing thread. Set, `stop`
    /// tells its reading thread to let the port go.
    Serial {
        tx: mpsc::Sender<RemoteCmd>,
        stop: Arc<AtomicBool>,
    },
}

/// What a local program stands for: one that keeps the whole screen to
/// itself and shows there that of another, whose history is not here.
pub(crate) enum Between {
    Nothing,
    /// Only the screen travels: there is no history anywhere.
    Mosh,
    Screen(ScreenHistory),
}

/// Chunks of output waiting for the parse thread.
const PARSE_QUEUE: usize = 64;

/// Input and the terminal's answers waiting for the server. A
/// server that stops reading (no window) holds them back; past this many,
/// typing goes nowhere and the parse waits, rather than piling up.
const SEND_QUEUE: usize = 256;

/// The same for a local program, in bytes: past this much typed and
/// pasted, more goes nowhere and the UI hears of it. A single paste goes
/// whatever its size, if nothing waits.
const PTY_QUEUE: usize = 4 << 20;

/// Room beyond [`PTY_QUEUE`] for the terminal's answers, so that a paste
/// that fills it does not leave a program without the one it asked for.
/// Only a program that asks and asks without reading gets past it, and
/// loses them: the reader must not wait for it, or neither would go on.
const PTY_ANSWERS: usize = 1 << 20;

/// What became of some input.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Sent {
    Queued,
    /// Too much waits already: it went nowhere.
    Full,
    /// There was nothing to send, or nobody to send it to.
    Nowhere,
}

/// The way in to a local program. All that goes to it (keys, pastes, the
/// terminal's answers) is written in order by a thread of its own: a
/// program that reads nothing (`sleep`, a build) holds that one back, not
/// the UI's nor the one that reads its output. The thread ends with the
/// program, or when the last of these goes.
#[derive(Clone)]
pub(crate) struct PtyInput {
    tx: std::sync::mpsc::Sender<Vec<u8>>,
    /// Bytes sent and not written yet.
    waiting: Arc<AtomicUsize>,
}

impl PtyInput {
    fn start(pty: Arc<Pty>) -> std::io::Result<Self> {
        let (tx, rx) = std::sync::mpsc::channel::<Vec<u8>>();
        let waiting = Arc::new(AtomicUsize::new(0));
        let left = Arc::clone(&waiting);
        thread::Builder::new()
            .name("openward-pty-in".into())
            .spawn(move || {
                for bytes in rx {
                    if pty.write(&bytes).is_err() {
                        break;
                    }
                    left.fetch_sub(bytes.len(), Ordering::Relaxed);
                }
            })?;
        Ok(Self { tx, waiting })
    }

    pub(crate) fn send(&self, bytes: Vec<u8>) -> Sent {
        self.queue(bytes, PTY_QUEUE)
    }

    fn answer(&self, bytes: Vec<u8>) {
        if !bytes.is_empty() {
            self.queue(bytes, PTY_QUEUE + PTY_ANSWERS);
        }
    }

    fn queue(&self, bytes: Vec<u8>, limit: usize) -> Sent {
        let waiting = self.waiting.load(Ordering::Relaxed);
        if waiting > 0 && waiting.saturating_add(bytes.len()) > limit {
            return Sent::Full;
        }
        // The other thread that sends may have got in between: the limit
        // is there for the memory, and can be over by its one answer.
        self.waiting.fetch_add(bytes.len(), Ordering::Relaxed);
        match self.tx.send(bytes) {
            Ok(()) => Sent::Queued,
            Err(_) => Sent::Nowhere,
        }
    }
}

#[derive(Clone)]
pub(crate) struct WindowChange {
    size: Size,
    /// The engine's in-band size report, if the program requested one.
    report: Vec<u8>,
}

pub(crate) enum RemoteCmd {
    /// Typed, pasted or the terminal's answers.
    Data(Vec<u8>),
    Resize(WindowChange),
    /// A serial break.
    Break,
}

struct RemoteInput {
    commands: mpsc::Receiver<RemoteCmd>,
    window: watch::Receiver<WindowChange>,
}

impl RemoteInput {
    async fn recv(&mut self) -> Option<RemoteCmd> {
        tokio::select! {
            // Input following a resize (including a program querying the
            // terminal size) should already see the new geometry.
            biased;
            changed = self.window.changed() => {
                if changed.is_ok() {
                    Some(RemoteCmd::Resize(self.window.borrow_and_update().clone()))
                } else {
                    self.commands.recv().await
                }
            }
            cmd = self.commands.recv() => cmd,
        }
    }
}

/// Its task says whether the session is known to have ended.
type RemoteCloser = Box<dyn FnOnce() -> Option<JoinHandle<bool>> + Send>;

pub struct Terminal {
    pub(crate) local_attachment: Mutex<crate::local_sessions::LocalAttachment>,
    state: Arc<Shared>,
    io: Arc<Mutex<Io>>,
    /// The connection task; aborting it drops the SSH sessions.
    task: Mutex<Option<JoinHandle<()>>>,
    /// When input went out and output came in, for the connection's
    /// watcher.
    activity: Arc<Activity>,
    /// Run when the terminal is closed on purpose: ending a persistent
    /// session on the server.
    closer: Mutex<Option<RemoteCloser>>,
    /// Forgets the history that a persistent session keeps on the server.
    forget: Mutex<Option<Box<dyn Fn() + Send>>>,
    /// The tmux session of a persistent shell: the same for every
    /// connection of this terminal, so that reconnecting finds it again.
    tmux: Mutex<Option<String>>,
    /// The host's character set and Backspace.
    coding: Mutex<Coding>,
    /// Someone wants the next try to connect now.
    pub(crate) hurry: Arc<Notify>,
}

/// Backspace's USB HID usage (keyboard page 7), as the UI gives it.
const BACKSPACE: u32 = 0x0007_002a;

/// How far Shift with a movement key goes in the history, up if positive:
/// a page (a line stays, to see where it was) or all of it. The UI does the
/// same where the history is the terminal's own.
fn history_lines(key: &KeyInput, rows: u16) -> Option<i32> {
    const HELD: u16 = mods::SHIFT | mods::CTRL | mods::ALT | mods::SUPER;
    if key.mods & HELD != mods::SHIFT {
        return None;
    }
    let page = i32::from(rows.max(2)) - 1;
    match key.hid_usage {
        0x0007_004b => Some(page),
        0x0007_004e => Some(-page),
        0x0007_004a => Some(screen_history::ALL),
        0x0007_004d => Some(-screen_history::ALL),
        _ => None,
    }
}

/// A host that wants `^H` for Backspace: DEL and `^H` change places,
/// alone or after Alt's ESC (Ctrl+Backspace gives the other). What the
/// keyboard protocols of today encode is left as it is.
fn swap_backspace(bytes: &mut [u8]) {
    match bytes {
        [b] | [0x1b, b] if *b == 0x7f => *b = 0x08,
        [b] | [0x1b, b] if *b == 0x08 => *b = 0x7f,
        _ => {}
    }
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

impl Terminal {
    pub fn new(cols: u16, rows: u16, scrollback: usize) -> Arc<Self> {
        Arc::new(Self {
            local_attachment: Mutex::default(),
            state: Arc::new(Shared::new(State {
                engine: GhosttyEngine::new(Size::new(cols, rows), scrollback),
                enc: FrameEncoder::new(),
                dirty: true,
                hold: false,
                notified: false,
                waker: None,
                log: None,
                log_lost: None,
                decoder: None,
                input_lost: false,
                #[cfg(test)]
                holds: Arc::default(),
                #[cfg(test)]
                most_fed: 0,
            })),
            io: Arc::new(Mutex::new(Io::None)),
            task: Mutex::new(None),
            activity: Arc::default(),
            closer: Mutex::new(None),
            forget: Mutex::new(None),
            tmux: Mutex::new(None),
            coding: Mutex::new(Coding::default()),
            hurry: Arc::default(),
        })
    }

    /// How the host's bytes are read and written from now on: its
    /// character set (a character cut in two is dropped) and Backspace.
    pub(crate) fn set_coding(&self, coding: Coding) {
        *lock(&self.coding) = coding;
        lock(&self.state).decoder = coding.charset.map(|c| c.decoder());
    }

    /// The name of this terminal's tmux session, made the first time.
    pub(crate) fn tmux_name(&self, resume: Option<&str>, make: impl FnOnce() -> String) -> String {
        let mut tmux = lock(&self.tmux);
        if let Some(name) = resume {
            *tmux = Some(name.to_owned());
        }
        tmux.get_or_insert_with(make).clone()
    }

    pub fn size(&self) -> Size {
        self.state.ui().engine.size()
    }

    /// Called (from any thread) when there is something to draw that the
    /// UI has not polled yet. The UI polls, and stops asking for frames
    /// while nothing changes.
    pub fn set_waker(&self, wake: Waker) {
        let mut s = self.state.ui();
        s.waker = Some(wake);
        s.notified = false;
        if s.dirty {
            s.touch();
        }
    }

    /// Output from the program. A long one goes in by pieces, for the UI not
    /// to wait for all of it. `reply` gets the replies to the queries in each
    /// piece once that is in, with the state let go: what the UI sends before
    /// the next piece (a new size) has to go after them. To a program here:
    /// over a connection a new size goes ahead ([`RemoteInput`]).
    fn output(state: &Shared, bytes: &[u8], mut reply: impl FnMut(Vec<u8>)) {
        for piece in bytes.chunks(PIECE) {
            let replies = state.work(|s| s.output(piece));
            if !replies.is_empty() {
                reply(replies);
            }
        }
    }

    /// As [`Self::output`], for a task: it waits for room for the replies
    /// without holding its thread.
    async fn output_in_task(state: &Shared, bytes: &[u8], replies: &mpsc::Sender<RemoteCmd>) {
        for piece in bytes.chunks(PIECE) {
            let out = state.work(|s| s.output(piece));
            if !out.is_empty() {
                let _ = replies.send(RemoteCmd::Data(out)).await;
            }
        }
    }

    /// Output that no program sent: a recording played back. Replies to
    /// its queries go nowhere.
    pub(crate) fn feed(&self, bytes: &[u8]) {
        Self::output(&self.state, bytes, |_| {});
    }

    /// A blank screen of this size, with no history, as a new terminal
    /// starts: where a recording plays again from the start.
    pub(crate) fn reset(&self, cols: u16, rows: u16) {
        Self::output(&self.state, b"\x1bc", |_| {});
        let mut s = lock(&self.state);
        s.engine.clear_history();
        if s.engine.size() != Size::new(cols, rows) {
            s.engine.resize(Size::new(cols, rows));
        }
        s.engine.redraw();
        s.touch();
    }

    /// Starts keeping the session log of a connection that is up; one that
    /// was kept before ends.
    pub(crate) fn attach_log(&self, log: Arc<logs::Session>) {
        let old = {
            let mut s = lock(&self.state);
            s.catch_up(true);
            s.log_lost = None;
            // Of the connection before, in the same tab.
            if s.engine.has_text() {
                log.hide_screen();
            }
            s.log.replace(log)
        };
        if let Some(old) = old {
            old.end_later(End::Closed);
        }
    }

    /// Ends the session log, if one is kept, saying how. It is all written
    /// when this returns.
    pub(crate) fn end_log(&self, end: End) {
        // Outside the lock: finishing waits for the last write.
        if let Some(log) = self.take_log() {
            log.finish(end);
        }
    }

    /// As [`Self::end_log`], without waiting for what is left to write.
    pub(crate) fn end_log_later(&self, end: End) {
        if let Some(log) = self.take_log() {
            log.end_later(end);
        }
    }

    /// The interface asks for it as it closes a tab.
    fn take_log(&self) -> Option<Arc<logs::Session>> {
        let mut s = self.state.ui();
        s.catch_up(true);
        s.log.take()
    }

    /// Stops feeding `log`, if it is the one kept, without ending it.
    pub(crate) fn release_log(&self, log: &Arc<logs::Session>) {
        let mut s = lock(&self.state);
        if s.log.as_ref().is_some_and(|kept| Arc::ptr_eq(kept, log)) {
            s.catch_up(true);
            s.log = None;
        }
    }

    /// The connection that is up was to be recorded, and not even its entry
    /// could be made, for this reason; None when it is over.
    pub(crate) fn lose_log(&self, why: Option<String>) {
        lock(&self.state).log_lost = why;
    }

    fn log(&self) -> Option<Arc<logs::Session>> {
        self.state.ui().log.clone()
    }

    /// A command ran (the UI saw it at Enter): a marker in the recording.
    pub fn log_command(&self, command: &str) {
        if let Some(log) = self.log() {
            log.command(command);
        }
    }

    /// Stops keeping what comes out in the recording, or starts again.
    /// False if there is no recording, or it already was so.
    pub fn pause_log(&self, paused: bool) -> bool {
        let s = self.state.ui();
        let Some(log) = &s.log else { return false };
        let screen = paused.then(|| s.engine.screen_state().rows);
        let changed = log.pause(paused, screen);
        s.catch_up(false);
        changed
    }

    /// The session log kept now, if any.
    pub fn log_state(&self) -> Option<LogState> {
        let (log, lost) = {
            let s = self.state.ui();
            (s.log.clone(), s.log_lost.clone())
        };
        match log {
            Some(log) => Some(LogState {
                id: Some(log.id()),
                recording: log.recording(),
                paused: log.paused(),
                stopped: log.stopped(),
                omitted: log.omitted(),
            }),
            None => lost.map(|why| LogState {
                id: None,
                recording: false,
                paused: false,
                stopped: Some(logs::Stopped {
                    stop: logs::Stop::NotStarted,
                    why: Some(why),
                }),
                omitted: false,
            }),
        }
    }

    /// Starts a local program and pipes it in.
    pub(crate) fn attach_pty(
        self: &Arc<Self>,
        spawn: Spawn,
        pty: Pty,
        mut reader: Box<dyn Read + Send>,
        sink: Arc<dyn EventSink>,
        kept: Option<Kept>,
    ) -> anyhow::Result<()> {
        let pty = Arc::new(pty);
        let between = match kept {
            Some(kept) => Between::Screen(ScreenHistory::start(
                kept.history,
                kept.resumed,
                ScreenClient {
                    server: kept.server,
                    state: Arc::downgrade(&self.state),
                    io: Arc::downgrade(&self.io),
                },
            )?),
            None => Between::Nothing,
        };
        let input = self.install_pty(&pty, &spawn, between)?;
        sink.send(Event::Started {
            program: spawn
                .program
                .clone()
                .unwrap_or_else(openward_pty::default_shell),
        });
        let state = Arc::clone(&self.state);
        thread::Builder::new()
            .name("openward-pty".into())
            .spawn(move || {
                let mut buf = vec![0u8; 64 * 1024];
                loop {
                    let n = match reader.read(&mut buf) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => n,
                    };
                    Self::output(&state, &buf[..n], |replies| input.answer(replies));
                }
                lock(&state).touch();
                // EOF can come a moment before the program is reaped.
                let mut exit_code = pty.exit_code();
                for _ in 0..50 {
                    if exit_code.is_some() {
                        break;
                    }
                    thread::sleep(std::time::Duration::from_millis(20));
                    exit_code = pty.exit_code();
                }
                sink.send(Event::Closed {
                    exit_code,
                    signal: None,
                    failure: None,
                });
            })?;
        Ok(())
    }

    /// Runs a local program (`mosh-client`) without telling anyone: what
    /// it prints feeds the screen, and the caller hears when `needle` shows
    /// in it, when its server's screen does and when it ends, with its exit
    /// code. `running` is called before anything it prints is read: a log
    /// that begins there has it all.
    pub(crate) fn run_program(
        &self,
        spawn: Spawn,
        needle: &'static str,
        running: impl FnOnce(),
    ) -> anyhow::Result<Program> {
        let (pty, mut reader) = Pty::spawn(&spawn)?;
        let pty = Arc::new(pty);
        let input = self.install_pty(&pty, &spawn, Between::Mosh)?;
        running();
        let (saw, seen) = tokio::sync::oneshot::channel();
        let (heard, up) = tokio::sync::oneshot::channel();
        let (ended, exited) = tokio::sync::oneshot::channel();
        let state = Arc::clone(&self.state);
        let activity = Arc::clone(&self.activity);
        thread::Builder::new()
            .name("openward-program".into())
            .spawn(move || {
                let mut buf = vec![0u8; 64 * 1024];
                let mut window: Vec<u8> = Vec::new();
                let mut saw = Some(saw);
                let mut heard = Some(heard);
                loop {
                    let n = match reader.read(&mut buf) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => n,
                    };
                    activity.received();
                    if saw.is_some() {
                        window.extend_from_slice(&buf[..n]);
                        if crate::mosh::seen(&window, needle)
                            && let Some(saw) = saw.take()
                        {
                            let _ = saw.send(());
                        }
                        let keep = window.len().saturating_sub(needle.len());
                        window.drain(..keep);
                    }
                    Self::output(&state, &buf[..n], |replies| input.answer(replies));
                    if heard.is_some()
                        && Self::shows_mosh_server(&state)
                        && let Some(heard) = heard.take()
                    {
                        let _ = heard.send(());
                    }
                }
                lock(&state).touch();
                let mut exit_code = pty.exit_code();
                for _ in 0..50 {
                    if exit_code.is_some() {
                        break;
                    }
                    thread::sleep(std::time::Duration::from_millis(20));
                    exit_code = pty.exit_code();
                }
                let _ = ended.send(exit_code);
            })?;
        Ok(Program { seen, up, exited })
    }

    /// Something of the server's is on `mosh-client`'s screen, which is the
    /// alternate one: the main one has what was there before it, and what it
    /// says as it leaves.
    fn shows_mosh_server(state: &Shared) -> bool {
        let mut s = lock(state);
        s.engine.input_modes().alt_screen && crate::mosh::heard(&s.engine.screen_text())
    }

    fn install_pty(
        &self,
        pty: &Arc<Pty>,
        spawn: &Spawn,
        mut between: Between,
    ) -> std::io::Result<PtyInput> {
        let input = PtyInput::start(Arc::clone(pty))?;
        let mut io = lock(&self.io);
        if let Between::Screen(history) = &mut between {
            input.send(history.joined());
        }
        let size = self.size();
        if size != Size::new(spawn.cols, spawn.rows) {
            let _ = pty.resize(size.cols, size.rows);
        }
        *io = Io::Pty {
            pty: Arc::clone(pty),
            input: input.clone(),
            between,
        };
        Ok(input)
    }

    /// Talks to an open serial port: `connected` goes out at once, and
    /// the session closes when the terminal lets the port go, or with a
    /// failure if the port went (the cable was pulled).
    pub(crate) fn attach_serial(
        &self,
        port: &str,
        (mut reader, mut writer): (openward_serial::Reader, openward_serial::Writer),
        connected: Connected,
        sink: Arc<dyn EventSink>,
    ) -> anyhow::Result<()> {
        let (tx, mut rx) = mpsc::channel::<RemoteCmd>(SEND_QUEUE);
        let stop = Arc::new(AtomicBool::new(false));
        *lock(&self.io) = Io::Serial {
            tx: tx.clone(),
            stop: Arc::clone(&stop),
        };
        let typed = Arc::clone(&self.activity);
        thread::Builder::new()
            .name("openward-serial-out".into())
            .spawn(move || {
                while let Some(cmd) = rx.blocking_recv() {
                    let sent = match cmd {
                        RemoteCmd::Data(bytes) => {
                            typed.sent();
                            writer.write(&bytes)
                        }
                        RemoteCmd::Break => writer.send_break(),
                        RemoteCmd::Resize(..) => Ok(()),
                    };
                    if sent.is_err() {
                        break;
                    }
                }
            })?;
        sink.send(Event::Connected(connected));
        let (state, io, activity, port) = (
            Arc::clone(&self.state),
            Arc::clone(&self.io),
            Arc::clone(&self.activity),
            port.to_owned(),
        );
        thread::Builder::new()
            .name("openward-serial-in".into())
            .spawn(move || {
                let mut buf = vec![0u8; 16 * 1024];
                let gone = loop {
                    if stop.load(Ordering::Relaxed) {
                        break false;
                    }
                    match reader.read(&mut buf) {
                        Ok(None) => {}
                        Ok(Some(0)) | Err(_) => break true,
                        Ok(Some(n)) => {
                            activity.received();
                            Self::output(&state, &buf[..n], |replies| {
                                let _ = tx.try_send(RemoteCmd::Data(replies));
                            });
                        }
                    }
                };
                // The port closes with the reader, and the writer with the
                // last sender.
                drop(reader);
                {
                    let mut io = lock(&io);
                    if matches!(&*io, Io::Serial { stop: s, .. } if Arc::ptr_eq(s, &stop)) {
                        *io = Io::None;
                    }
                }
                drop(tx);
                lock(&state).touch();
                let failure = gone.then_some(Failure::Serial {
                    port,
                    problem: SerialProblem::Gone,
                });
                sink.send(Event::Closed {
                    exit_code: None,
                    signal: None,
                    failure,
                });
            })?;
        Ok(())
    }

    /// What a connection task needs to feed this terminal, without
    /// keeping the terminal itself alive: dropping it ends the task.
    pub(crate) fn pipe(&self) -> Pipe {
        Pipe {
            state: Arc::clone(&self.state),
            io: Arc::clone(&self.io),
            activity: Arc::clone(&self.activity),
        }
    }

    /// What closing the terminal on purpose also does (replacing the last).
    pub(crate) fn set_closer(
        &self,
        closer: impl FnOnce() -> Option<JoinHandle<bool>> + Send + 'static,
    ) {
        *lock(&self.closer) = Some(Box::new(closer));
    }

    /// What forgetting the history also does, while it is connected.
    pub(crate) fn set_forget(&self, forget: impl Fn() + Send + 'static) {
        *lock(&self.forget) = Some(Box::new(forget));
    }

    pub(crate) fn in_tmux(&self) -> bool {
        lock(&self.closer).is_some()
    }

    /// A line of OpenWard's own on the screen, as if output (`\r\n` and
    /// escape sequences included): never sent to the program.
    pub fn note(&self, text: &str) {
        self.state.ui().output(text.as_bytes());
    }

    /// Tries to connect again now, if it is waiting to.
    pub fn retry_now(&self) {
        self.hurry.notify_waiters();
    }

    pub(crate) fn set_task(&self, task: JoinHandle<()>) {
        if let Some(old) = lock(&self.task).replace(task) {
            old.abort();
        }
    }

    /// Ends the connection or the local program for good, a persistent
    /// session on the server too. The screen stays.
    pub fn close(&self) {
        drop(self.start_close());
    }

    fn start_close(&self) -> Option<JoinHandle<bool>> {
        let cleanup = lock(&self.closer).take().and_then(|close| close());
        // The interface asks for this: its recording may have much to write.
        self.end_log_later(End::Closed);
        self.detach();
        cleanup
    }

    /// An explicit pane close can be followed immediately by quitting the
    /// app. Let callers wait for the bounded tmux cleanup before doing so.
    /// Whether the session is known to be gone: false without a connection,
    /// and [`crate::App::end_ssh_sessions`] can end it over the next one.
    pub async fn end_persistent_ssh(&self) -> bool {
        match self.start_close() {
            Some(cleanup) => cleanup.await.unwrap_or(false),
            None => false,
        }
    }

    /// App exit releases the SSH client while its tmux server keeps running.
    /// Its log has ended when this returns: the process goes next.
    pub fn detach_on_exit(&self) {
        self.end_log(End::Closed);
        self.detach();
    }

    /// Puts the terminal as a new shell expects it, without what a program
    /// that was cut left on: its alternate screen, the mouse, the keyboard
    /// protocol, half an escape sequence. What the screen shows, and where
    /// the cursor is, stay. Its log keeps it too, for its text and for
    /// playing it back.
    pub(crate) fn new_shell(&self) {
        let alt_screen = lock(&self.state).engine.input_modes().alt_screen;
        Self::output(&self.state, PROGRAM_GONE, |_| {});
        if alt_screen {
            // Only then: it takes the cursor back to where it was before.
            // Each screen has a keyboard protocol of its own.
            Self::output(&self.state, b"\x1b[?1049l\x1b[<99u\x1b[!p", |_| {});
        }
    }

    /// Ends the program `run_program` started, and only it: the session
    /// that runs it goes on (over SSH, when Mosh got nothing back). The
    /// screen leaves its alternate screen and modes.
    pub(crate) fn end_program(&self) {
        let mut io = lock(&self.io);
        if matches!(*io, Io::Pty { .. })
            && let Io::Pty { pty, .. } = std::mem::replace(&mut *io, Io::None)
        {
            pty.kill();
        }
        drop(io);
        self.new_shell();
        Self::output(&self.state, b"\r\n", |_| {});
    }

    /// Drops the connection or the local program, leaving a persistent
    /// session on the server to be found again: what reconnecting does.
    pub(crate) fn detach(&self) {
        lock(&self.closer).take();
        lock(&self.forget).take();
        if let Some(task) = lock(&self.task).take() {
            task.abort();
        }
        let io = std::mem::replace(&mut *lock(&self.io), Io::None);
        match io {
            Io::Pty {
                pty,
                input,
                mut between,
            } => {
                if let Between::Screen(history) = &mut between {
                    let keys = history.left();
                    if !keys.is_empty() {
                        input.send(keys);
                        // Its client goes next: Screen has them by then.
                        thread::sleep(std::time::Duration::from_millis(30));
                    }
                }
                pty.kill();
            }
            Io::Serial { stop, .. } => stop.store(true, Ordering::Relaxed),
            Io::None | Io::Remote { .. } => {}
        }
    }

    /// Sends a break down a serial port; false if this is not one.
    pub fn send_break(&self) -> bool {
        match &*lock(&self.io) {
            Io::Serial { tx, .. } => tx.try_send(RemoteCmd::Break).is_ok(),
            _ => false,
        }
    }

    /// Sends what the user typed or pasted; the UI hears if it is lost.
    /// Returns whether it is on its way.
    fn typed(&self, bytes: Vec<u8>) -> bool {
        let sent = self.send(bytes);
        if sent == Sent::Full {
            let mut s = self.state.ui();
            s.input_lost = true;
            s.touch();
        }
        sent == Sent::Queued
    }

    fn send(&self, bytes: Vec<u8>) -> Sent {
        if bytes.is_empty() {
            return Sent::Nowhere;
        }
        self.to_live();
        let charset = lock(&self.coding).charset;
        let bytes = match charset {
            Some(c) => c.encode(&bytes),
            None => bytes,
        };
        match &mut *lock(&self.io) {
            Io::Pty { input, between, .. } => input.send(match between {
                Between::Screen(history) => history.typed(bytes),
                Between::Nothing | Between::Mosh => bytes,
            }),
            Io::Remote { tx, .. } | Io::Serial { tx, .. } => {
                match tx.try_send(RemoteCmd::Data(bytes)) {
                    Ok(()) => Sent::Queued,
                    Err(mpsc::error::TrySendError::Full(_)) => Sent::Full,
                    Err(mpsc::error::TrySendError::Closed(_)) => Sent::Nowhere,
                }
            }
            Io::None => Sent::Nowhere,
        }
    }

    /// Typing goes back to the live screen and drops the selection, as in
    /// Ghostty.
    fn to_live(&self) {
        let mut s = self.state.ui();
        s.engine.scroll_to_bottom();
        if s.engine.has_selection() {
            s.engine.clear_selection();
            s.touch();
        }
    }

    /// Everything that changed since the last call, or `None` if nothing did.
    pub fn poll(&self) -> Option<Frame> {
        let mut s = self.state.ui();
        s.notified = false;
        if !s.dirty || s.hold {
            return None;
        }
        let State { engine, enc, .. } = &mut *s;
        // Asked before the frame: this could end between the two.
        let holding = engine.holding();
        engine.encode_damage(enc);
        let modes = engine.input_modes();
        let search = engine.search_state();
        // A search still going through the history goes on with the next
        // frame, and so does a program's that waits to be shown whole, which
        // may never say it is done: the UI keeps polling while there is
        // something to draw.
        s.dirty = holding || search.as_ref().is_some_and(|st| st.searching);
        let input_lost = std::mem::take(&mut s.input_lost);
        let State { engine, enc, .. } = &mut *s;
        Some(Frame {
            frame: enc.take_bytes(),
            mouse_tracking: modes.mouse_tracking,
            bracketed_paste: modes.bracketed_paste,
            report_all_keys: modes.report_all_keys(),
            keypad_application: modes.keypad_application,
            program_foreground: engine.program_colors().foreground,
            program_background: engine.program_colors().background,
            program_cursor: engine.program_colors().cursor,
            alt_screen: modes.alt_screen,
            title: engine.title().unwrap_or_default(),
            selection: engine.selected_rows(),
            bell: engine.take_bell(),
            input_lost,
            cursor_blinks: engine.cursor_blinks(),
            search,
        })
    }

    /// Compresses the history a step at a time, letting output and the UI
    /// in between: for a terminal that has been quiet for a while.
    pub fn compress_history(&self) {
        while self.state.work(|s| s.engine.compress_step()) {}
    }

    /// What a hidden tab needs, without the screen. The damage stays for
    /// when it shows.
    pub fn poll_meta(&self) -> Meta {
        let mut s = self.state.ui();
        s.notified = false;
        Meta {
            title: s.engine.title().unwrap_or_default(),
            bell: s.engine.take_bell(),
            input_lost: std::mem::take(&mut s.input_lost),
        }
    }

    /// A key event; returns whether it sent anything.
    pub fn key(
        &self,
        hid_usage: u32,
        kind: KeyKind,
        mods: u16,
        text: String,
        unshifted: u32,
    ) -> bool {
        let key = KeyInput {
            hid_usage,
            action: match kind {
                KeyKind::Down => KeyAction::Press,
                KeyKind::Repeat => KeyAction::Repeat,
                KeyKind::Up => KeyAction::Release,
            },
            mods,
            text,
            unshifted,
        };
        let (mut bytes, rows) = {
            let mut s = self.state.ui();
            (s.engine.encode_key(&key), s.engine.size().rows)
        };
        if let Some(lines) = history_lines(&key, rows)
            && !bytes.is_empty()
            && self.scroll_screen(lines, bytes.clone())
        {
            return true;
        }
        if hid_usage == BACKSPACE && lock(&self.coding).backspace_h {
            swap_backspace(&mut bytes);
        }
        self.typed(bytes)
    }

    /// Text committed by an input method or a soft keyboard.
    pub fn text(&self, text: &str) {
        let bytes = self.state.ui().engine.encode_text(text);
        self.typed(bytes);
    }

    /// Pastes `text`, whole or not at all ([`Frame::input_lost`]). Returns
    /// false, sending nothing, when it could run commands: ask the user and
    /// call again with `allow_unsafe`.
    pub fn paste(&self, text: &str, allow_unsafe: bool) -> bool {
        let result = self.state.ui().engine.encode_paste(text, allow_unsafe);
        match result {
            Paste::Bytes(bytes) => {
                self.typed(bytes);
                true
            }
            Paste::Unsafe => false,
        }
    }

    pub fn pointer(&self, action: PointerAction, button: PointerButton, mods: u16, x: f32, y: f32) {
        let m = MouseInput {
            action: match action {
                PointerAction::Down => MouseAction::Press,
                PointerAction::Up => MouseAction::Release,
                PointerAction::Move => MouseAction::Motion,
            },
            button: match button {
                PointerButton::None => MouseButton::None,
                PointerButton::Left => MouseButton::Left,
                PointerButton::Middle => MouseButton::Middle,
                PointerButton::Right => MouseButton::Right,
            },
            mods,
            x,
            y,
        };
        let bytes = self.state.ui().engine.encode_mouse(&m);
        self.send(bytes);
    }

    /// Wheel or touch scroll, `lines` notches (positive = up). Goes to the
    /// program if it wants it, otherwise scrolls the history.
    pub fn wheel(&self, lines: i32, x: f32, y: f32, mods: u16) {
        let mut s = self.state.ui();
        let modes = s.engine.input_modes();
        let Some(bytes) = s.engine.wheel(lines, x, y, mods) else {
            s.engine.scroll_display(lines);
            s.touch();
            return;
        };
        drop(s);
        // Arrow keys, for a program that has the whole screen. When that is
        // Mosh or GNU Screen, the one inside may be a shell, where they go
        // through the commands of before.
        if !modes.mouse_tracking {
            if self.scroll_screen(lines, bytes.clone()) {
                return;
            }
            // Shells ask for marked pastes and turn it off for what they run.
            // Of the programs that ask too, Vim wants to know of the focus as
            // well; nano does not, and goes without the wheel. So does all
            // that runs in a tmux from 3.4 on, which always asks, unless its
            // mouse is on.
            let mosh = matches!(
                &*lock(&self.io),
                Io::Pty {
                    between: Between::Mosh,
                    ..
                }
            );
            if mosh && modes.bracketed_paste && !modes.focus_events {
                return;
            }
        }
        self.send(bytes);
    }

    /// Moves the history that GNU Screen keeps, or gives `keys` to a program
    /// of the whole screen in it; false where there is no Screen.
    fn scroll_screen(&self, lines: i32, keys: Vec<u8>) -> bool {
        let screen = |io: &Io| {
            matches!(
                io,
                Io::Pty {
                    between: Between::Screen(_),
                    ..
                }
            )
        };
        if !screen(&lock(&self.io)) {
            return false;
        }
        // Another text comes where the selected one is.
        self.to_live();
        if let Io::Pty {
            between: Between::Screen(history),
            ..
        } = &*lock(&self.io)
        {
            history.scroll(lines, keys);
        }
        true
    }

    /// Scrolls the history, whatever the program wants of the wheel: for
    /// a selection dragged past an edge, which is not the program's.
    pub fn scroll_history(&self, lines: i32) {
        let mut s = self.state.ui();
        s.engine.scroll_display(lines);
        s.touch();
    }

    /// Forgets what scrolled above the screen; the program is not told. In a
    /// persistent session, what tmux or GNU Screen keeps of it too.
    pub fn clear_history(&self) {
        {
            let mut s = self.state.ui();
            s.engine.clear_history();
            s.touch();
        }
        if let Io::Pty {
            input,
            between: Between::Screen(history),
            ..
        } = &mut *lock(&self.io)
        {
            input.send(history.forget());
        }
        if let Some(forget) = &*lock(&self.forget) {
            forget();
        }
    }

    pub fn focus(&self, gained: bool) {
        let bytes = self.state.ui().engine.encode_focus(gained);
        self.send(bytes);
    }

    pub fn resize(&self, cols: u16, rows: u16) {
        let size = Size::new(cols, rows);
        let mut io = lock(&self.io);
        let report = {
            let mut s = self.state.ui();
            if s.engine.size() == size {
                return;
            }
            s.engine.resize(size);
            if let Some(log) = &s.log {
                log.resize(size.cols, size.rows);
            }
            s.touch();
            s.engine.take_host_writes()
        };
        match &mut *io {
            Io::Pty {
                pty,
                input,
                between,
            } => {
                // Screen's history is not laid out again.
                if let Between::Screen(history) = between {
                    input.send(history.typed(Vec::new()));
                }
                let _ = pty.resize(size.cols, size.rows);
                input.answer(report);
            }
            Io::Remote { window, .. } => {
                window.send_replace(WindowChange { size, report });
            }
            Io::Serial { tx, .. } if !report.is_empty() => {
                let _ = tx.try_send(RemoteCmd::Data(report));
            }
            Io::Serial { .. } | Io::None => {}
        }
    }

    /// Cell size in the logical pixels pointer positions use.
    pub fn set_cell_pixels(&self, width: f32, height: f32) {
        self.state.ui().engine.set_cell_pixels(width, height);
    }

    /// macOS: Option sends Alt (ESC-prefixed) instead of typing symbols.
    pub fn set_option_as_alt(&self, which: OptionAsAlt) {
        self.state.ui().engine.set_option_as_alt(which);
    }

    pub fn screen_text(&self) -> String {
        self.state.ui().engine.screen_text()
    }

    /// The cursor's cell (row, column) while the live screen is on view.
    pub fn cursor_cell(&self) -> Option<(u16, u16)> {
        self.state.ui().engine.cursor_cell()
    }

    /// What was typed at a prompt that began at `start`, and what follows
    /// the cursor on its row.
    pub fn typed_since(&self, start: (u16, u16)) -> Option<(String, String)> {
        self.state.ui().engine.typed_since(start)
    }

    fn select(&self, change: impl FnOnce(&mut GhosttyEngine)) {
        let mut s = self.state.ui();
        change(&mut s.engine);
        s.touch();
    }

    /// Selection with the mouse, in logical pixels: press, drag (a block
    /// with `rectangle`) and release. Two and three quick presses select a
    /// word and a line.
    pub fn select_press(&self, x: f32, y: f32) {
        self.select(|e| e.select_press(x, y));
    }

    pub fn select_drag(&self, x: f32, y: f32, rectangle: bool) {
        self.select(|e| e.select_drag(x, y, rectangle));
    }

    pub fn select_release(&self, x: f32, y: f32) {
        self.select(|e| e.select_release(x, y));
    }

    pub fn select_all(&self) {
        self.select(GhosttyEngine::select_all);
    }

    pub fn clear_selection(&self) {
        self.select(GhosttyEngine::clear_selection);
    }

    /// Whether something is selected, at no cost however long it is.
    pub fn has_selection(&self) -> bool {
        self.state.ui().engine.has_selection()
    }

    /// The selected text, for the clipboard: with a long history, a while.
    pub fn selection_text(&self) -> Option<String> {
        self.state.ui().engine.selection_text()
    }

    /// Looks for `needle` through the screen and the history; an empty one
    /// ends the search. The matches come with the next frames.
    pub fn search(&self, needle: &str) {
        let mut s = self.state.ui();
        s.engine.search(needle);
        s.touch();
    }

    /// The next match towards older output, or towards newer.
    pub fn search_step(&self, older: bool) {
        let mut s = self.state.ui();
        s.engine.search_step(older);
        s.touch();
    }

    pub fn end_search(&self) {
        let mut s = self.state.ui();
        s.engine.end_search();
        s.touch();
    }

    /// The link under a point, in the logical pixels of [`Terminal::pointer`].
    pub fn link_at(&self, x: f32, y: f32) -> Option<Link> {
        self.state.ui().engine.link_at(x, y)
    }

    /// The cursor until a program sets its own.
    pub fn set_cursor(&self, shape: CursorShape, blink: bool) {
        let mut s = self.state.ui();
        s.engine.set_cursor_defaults(shape, blink);
        s.touch();
    }

    /// See [`GhosttyEngine::set_theme`]; the screen is sent again, for the
    /// UI to paint it in the new colors.
    pub fn set_theme(
        &self,
        dark: bool,
        foreground: [u8; 3],
        background: [u8; 3],
        cursor: [u8; 3],
        palette: &[[u8; 3]; 256],
    ) {
        let mut s = self.state.ui();
        s.engine
            .set_theme(dark, foreground, background, cursor, palette);
        s.engine.redraw();
        s.touch();
    }

    /// The next [`Terminal::poll`] returns the whole screen.
    pub fn redraw(&self) {
        let mut s = self.state.ui();
        s.engine.redraw();
        s.touch();
    }
}

/// A local program run by [`Terminal::run_program`].
pub(crate) struct Program {
    /// Its needle showed in what it printed.
    pub seen: tokio::sync::oneshot::Receiver<()>,
    /// Its server's screen showed.
    pub up: tokio::sync::oneshot::Receiver<()>,
    /// It ended, with its exit code if it gave one.
    pub exited: tokio::sync::oneshot::Receiver<Option<u32>>,
}

/// How a program on a server ended, as far as the server says: many network
/// devices say nothing.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct Exit {
    pub code: Option<u32>,
    /// See [`Event::Closed`].
    pub signal: Option<String>,
}

impl Exit {
    /// Takes in what `msg` says of the end; false if it is not about it.
    fn hears(&mut self, msg: &ChannelMsg) -> bool {
        match msg {
            ChannelMsg::ExitStatus { exit_status } => self.code = Some(*exit_status),
            ChannelMsg::ExitSignal { signal_name, .. } => {
                self.signal = Some(signal_text(signal_name).to_owned());
            }
            ChannelMsg::Eof => {}
            _ => return false,
        }
        true
    }
}

/// The name of `signal`, to show. One that SSH has none for comes as the
/// server writes it (`SYS@openssh.com`): `?` if that is no name.
fn signal_text(signal: &Sig) -> &str {
    match signal {
        Sig::ABRT => "ABRT",
        Sig::ALRM => "ALRM",
        Sig::FPE => "FPE",
        Sig::HUP => "HUP",
        Sig::ILL => "ILL",
        Sig::INT => "INT",
        Sig::KILL => "KILL",
        Sig::PIPE => "PIPE",
        Sig::QUIT => "QUIT",
        Sig::SEGV => "SEGV",
        Sig::TERM => "TERM",
        Sig::USR1 => "USR1",
        Sig::Custom(name) => {
            let plain = (1..=32).contains(&name.len())
                && name
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || "@.-_".contains(c));
            if plain { name } else { "?" }
        }
    }
}

/// A terminal's state and input side, for the task that feeds it.
pub(crate) struct Pipe {
    state: Arc<Shared>,
    io: Arc<Mutex<Io>>,
    activity: Arc<Activity>,
}

impl Pipe {
    pub(crate) fn size(&self) -> Size {
        lock(&self.state).engine.size()
    }

    pub(crate) fn activity(&self) -> Arc<Activity> {
        Arc::clone(&self.activity)
    }

    /// Geometry has its own slot so a full input queue cannot drop the
    /// final resize. Account for changes while the channel was opening.
    fn remote_input(&self, opened_at: Size) -> (mpsc::Sender<RemoteCmd>, RemoteInput) {
        let (tx, commands) = mpsc::channel(SEND_QUEUE);
        let mut io = lock(&self.io);
        let size = self.size();
        let (window, mut changes) = watch::channel(WindowChange {
            size,
            report: Vec::new(),
        });
        if size != opened_at {
            changes.mark_changed();
        }
        *io = Io::Remote {
            tx: tx.clone(),
            window,
        };
        (
            tx,
            RemoteInput {
                commands,
                window: changes,
            },
        )
    }

    /// Wires input to an open shell channel at once, then returns what
    /// pumps it until it closes: how it ended, or the failure if the
    /// connection broke. Input sent after this call reaches the shell.
    pub(crate) fn pump_ssh(
        &self,
        channel: Held,
        opened_at: Size,
        label: &str,
    ) -> impl Future<Output = (Exit, Option<Failure>)> + Send + 'static {
        let (tx, rx) = self.remote_input(opened_at);
        let (state, io, activity, label) = (
            Arc::clone(&self.state),
            Arc::clone(&self.io),
            Arc::clone(&self.activity),
            label.to_owned(),
        );
        // Split here: let go of before it starts, it closes too.
        let ends = channel.split();
        async move { Self::pump(ends, tx, rx, state, io, activity, label).await }
    }

    async fn pump(
        (mut read, write): (HeldReader, HeldWriter),
        tx: mpsc::Sender<RemoteCmd>,
        mut rx: RemoteInput,
        state: Arc<Shared>,
        io: Arc<Mutex<Io>>,
        activity: Arc<Activity>,
        label: String,
    ) -> (Exit, Option<Failure>) {
        let typed = Arc::clone(&activity);
        let writer = async move {
            let mut w = write.make_writer();
            while let Some(cmd) = rx.recv().await {
                match cmd {
                    RemoteCmd::Data(bytes) => {
                        typed.sent();
                        if w.write_all(&bytes).await.is_err() || w.flush().await.is_err() {
                            break;
                        }
                    }
                    RemoteCmd::Resize(WindowChange { size, report }) => {
                        if write
                            .window_change(size.cols.into(), size.rows.into(), 0, 0)
                            .await
                            .is_err()
                        {
                            break;
                        }
                        if !report.is_empty()
                            && (w.write_all(&report).await.is_err() || w.flush().await.is_err())
                        {
                            break;
                        }
                    }
                    RemoteCmd::Break => {}
                }
            }
        };
        let mut feed = parser(&state, &tx);
        let reader_state = Arc::clone(&state);
        let reader = async move {
            let mut exit = Exit::default();
            let mut ended = false;
            while let Some(msg) = read.wait().await {
                match msg {
                    ChannelMsg::Data { data } | ChannelMsg::ExtendedData { data, .. } => {
                        activity.received();
                        let parsed = match &feed {
                            Some(f) => f.send(data.to_vec()).await.is_ok(),
                            None => false,
                        };
                        if !parsed {
                            // No parse thread: here, as before.
                            feed = None;
                            Terminal::output_in_task(&reader_state, &data, &tx).await;
                        }
                    }
                    ChannelMsg::Close => {
                        ended = true;
                        break;
                    }
                    msg => ended |= exit.hears(&msg),
                }
            }
            (exit, ended)
        };
        // The writer ends when the reader drops the last sender.
        let ((exit, ended), ()) = tokio::join!(
            async {
                let r = reader.await;
                *lock(&io) = Io::None;
                r
            },
            writer
        );
        lock(&state).touch();
        let failure = (!ended).then(|| Failure::lost(label));
        (exit, failure)
    }

    /// As [`Pipe::pump_ssh`], over a Telnet connection: `term` is told
    /// when the server asks for the terminal's type. The server closing
    /// the connection is the session's end; a broken one is lost.
    pub(crate) fn pump_telnet(
        &self,
        stream: Box<dyn openward_ssh::client::Duplex>,
        term: &str,
        label: &str,
    ) -> impl Future<Output = (Exit, Option<Failure>)> + Send + 'static {
        let size = self.size();
        let (tx, mut rx) = self.remote_input(size);
        let telnet = Arc::new(Mutex::new(Telnet::new(term, size.cols, size.rows)));
        let (state, io, activity, label) = (
            Arc::clone(&self.state),
            Arc::clone(&self.io),
            Arc::clone(&self.activity),
            label.to_owned(),
        );
        async move {
            let (mut read, write) = tokio::io::split(stream);
            let output = tokio::sync::Mutex::new(write);
            let first = lock(&telnet).start();
            if output.lock().await.write_all(&first).await.is_err() {
                *lock(&io) = Io::None;
                return (Exit::default(), Some(Failure::lost(label)));
            }
            let (typed, said) = (Arc::clone(&activity), Arc::clone(&telnet));
            let output = &output;
            let writer = async move {
                while let Some(cmd) = rx.recv().await {
                    let mut write = output.lock().await;
                    let bytes = match cmd {
                        RemoteCmd::Data(bytes) => {
                            typed.sent();
                            lock(&said).send(&bytes)
                        }
                        RemoteCmd::Resize(WindowChange { size, report }) => {
                            let mut telnet = lock(&said);
                            let mut bytes = telnet.resize(size.cols, size.rows);
                            if !report.is_empty() {
                                bytes.extend(telnet.send(&report));
                            }
                            bytes
                        }
                        RemoteCmd::Break => continue,
                    };
                    if !bytes.is_empty()
                        && (write.write_all(&bytes).await.is_err() || write.flush().await.is_err())
                    {
                        break;
                    }
                }
            };
            let mut feed = parser(&state, &tx);
            let reader_state = Arc::clone(&state);
            let reader = async move {
                let mut buf = vec![0u8; 64 * 1024];
                loop {
                    let n = match read.read(&mut buf).await {
                        Ok(0) => return true,
                        Ok(n) => n,
                        Err(_) => return false,
                    };
                    activity.received();
                    let got = lock(&telnet).receive(&buf[..n]);
                    if !got.reply.is_empty() {
                        // Queue the negotiated size on the wire before a later
                        // window change can supersede it.
                        let mut write = output.lock().await;
                        if write.write_all(&got.reply).await.is_err()
                            || write.flush().await.is_err()
                        {
                            return false;
                        }
                    }
                    if got.data.is_empty() {
                        continue;
                    }
                    let parsed = match &feed {
                        Some(f) => f.send(got.data.clone()).await.is_ok(),
                        None => false,
                    };
                    if !parsed {
                        feed = None;
                        Terminal::output_in_task(&reader_state, &got.data, &tx).await;
                    }
                }
            };
            let (ended, ()) = tokio::join!(
                async {
                    let r = reader.await;
                    *lock(&io) = Io::None;
                    r
                },
                writer
            );
            lock(&state).touch();
            (Exit::default(), (!ended).then(|| Failure::lost(label)))
        }
    }
}

/// The engine parses on a thread of its own: a flood of output in one tab
/// would otherwise hold the runtime's few threads, which every
/// connection's keepalives, transfers and tunnels share. The channel is
/// bounded, so a slow parse still slows the server down. What feeds it,
/// unless the thread could not start (then the reader parses).
fn parser(state: &Arc<Shared>, replies: &mpsc::Sender<RemoteCmd>) -> Option<mpsc::Sender<Vec<u8>>> {
    let (feed, mut parsed) = mpsc::channel::<Vec<u8>>(PARSE_QUEUE);
    let (state, replies) = (Arc::clone(state), replies.clone());
    thread::Builder::new()
        .name("openward-parse".into())
        .spawn(move || {
            while let Some(data) = parsed.blocking_recv() {
                Terminal::output(&state, &data, |out| {
                    // Its own thread: waiting here holds the parse back.
                    let _ = replies.blocking_send(RemoteCmd::Data(out));
                });
            }
        })
        .ok()
        .map(|_| feed)
}

impl Drop for Terminal {
    fn drop(&mut self) {
        self.end_log_later(End::Closed);
        self.detach();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use openward_measure::measured;
    use std::time::{Duration, Instant};

    /// A local tab running `script`, and what it tells its events.
    #[cfg(unix)]
    fn local(script: &str) -> (Arc<Terminal>, std::sync::mpsc::Receiver<Event>) {
        struct Sink(std::sync::mpsc::Sender<Event>);
        impl EventSink for Sink {
            fn send(&self, event: Event) {
                let _ = self.0.send(event);
            }
        }
        let spawn = Spawn {
            program: Some("/bin/sh".into()),
            args: vec!["-c".into(), script.into()],
            cols: 80,
            rows: 24,
            ..Spawn::default()
        };
        let (pty, reader) = Pty::spawn(&spawn).unwrap();
        let term = Terminal::new(80, 24, 1000);
        let (tx, rx) = std::sync::mpsc::channel();
        term.attach_pty(spawn, pty, reader, Arc::new(Sink(tx)), None)
            .unwrap();
        (term, rx)
    }

    #[cfg(unix)]
    fn wait_for(what: &str, limit: Duration, mut done: impl FnMut() -> bool) {
        let until = Instant::now() + limit;
        while !done() {
            assert!(Instant::now() < until, "{what}");
            thread::sleep(Duration::from_millis(5));
        }
    }

    /// Runs `call` as the UI's thread would, and says how long it took;
    /// fails if it does not come back.
    #[cfg(unix)]
    fn timed(
        term: &Arc<Terminal>,
        what: &str,
        call: impl FnOnce(&Terminal) + Send + 'static,
    ) -> Duration {
        let (tx, rx) = std::sync::mpsc::channel();
        let term = Arc::clone(term);
        let start = Instant::now();
        thread::spawn(move || {
            call(&term);
            let _ = tx.send(start.elapsed());
        });
        rx.recv_timeout(Duration::from_secs(3))
            .unwrap_or_else(|_| panic!("{what} does not come back"))
    }

    /// The network goes with an editor open, halfway through a sequence:
    /// the shell that comes next is on the screen from before it, with the
    /// mouse and the keyboard as any other.
    #[test]
    fn a_new_shell_inherits_nothing_from_the_program_that_was_cut() {
        let term = Terminal::new(80, 24, 100);
        let modes = || lock(&term.state).engine.input_modes();
        let fresh = modes();
        term.feed(b"$ vim notes\r\n");
        term.feed(b"\x1b[?1049h\x1b[?1h\x1b=\x1b[>31u\x1b[?1003;1006;1004;2004h");
        term.feed(b"\x1b[3;9rin vim\x1b[38;5");
        let left = modes();
        assert!(left.alt_screen && left.mouse_tracking && left.kitty_flags != 0);
        assert!(left.bracketed_paste && left.focus_events);

        term.new_shell();
        assert_eq!(modes(), fresh);
        let screen = term.screen_text();
        assert!(screen.contains("$ vim notes"), "{screen}");
        assert!(!screen.contains("in vim"), "{screen}");
        assert_eq!(lock(&term.state).engine.cursor_cell(), Some((1, 0)));
    }

    /// Cut at a prompt there is nothing to turn off, and nothing moves.
    #[test]
    fn a_new_shell_goes_on_where_the_last_one_was() {
        let term = Terminal::new(80, 24, 100);
        term.feed(b"one\r\ntwo");
        term.new_shell();
        assert_eq!(lock(&term.state).engine.cursor_cell(), Some((1, 3)));
        term.feed(b"!");
        assert!(term.screen_text().contains("one\ntwo!"));
    }

    /// Mosh has the whole screen, whatever runs inside: at a prompt, the
    /// wheel would go through the commands of before.
    #[cfg(unix)]
    #[test]
    fn the_wheel_through_mosh_is_only_for_programs() {
        let term = Terminal::new(40, 6, 100);
        let spawn = Spawn {
            program: Some("/bin/sh".into()),
            args: vec![
                "-c".into(),
                "stty -echo; printf '\\033[?1049h\\033[?2004hready'; exec cat -v".into(),
            ],
            cols: 40,
            rows: 6,
            ..Spawn::default()
        };
        let _run = term.run_program(spawn, "never", || {}).unwrap();
        let shows = |text: &str| {
            wait_for(text, Duration::from_secs(5), || {
                term.screen_text().lines().any(|l| l.ends_with(text))
            });
        };
        shows("ready");
        term.wheel(1, 0.0, 0.0, 0);
        term.text("prompt\n");
        shows("readyprompt");
        // `less` and Vim.
        for (modes, line) in [("\x1b[?2004l", "less"), ("\x1b[?2004;1004h", "vim")] {
            term.note(modes);
            term.wheel(1, 0.0, 0.0, 0);
            term.text(&format!("{line}\n"));
            shows(&format!("^[[A{line}"));
        }
    }

    /// `sleep` reads nothing: a paste past what the kernel holds (1 KiB on
    /// macOS, some 8 KiB on Linux) waits for it on a thread of its own, not
    /// on the UI's, and the pane still closes.
    #[cfg(unix)]
    #[test]
    fn a_paste_nobody_reads_holds_neither_the_ui_nor_the_close() {
        let (term, events) = local("echo ready; exec sleep 600");
        wait_for("the program", Duration::from_secs(5), || {
            term.screen_text().contains("ready")
        });
        let text = "0123456789abcde\n".repeat(1 << 16);
        assert_eq!(text.len(), 1 << 20);
        let took = timed(&term, "the paste", move |t| {
            assert!(t.paste(&text, true));
        });
        assert!(took < Duration::from_millis(500), "{took:?}");
        let took = timed(&term, "a key", |t| t.text("x"));
        assert!(took < Duration::from_millis(500), "{took:?}");
        let pty = match &*lock(&term.io) {
            Io::Pty { pty, .. } => Arc::downgrade(pty),
            _ => panic!("no program"),
        };
        let took = timed(&term, "the close", Terminal::close);
        assert!(took < Duration::from_millis(500), "{took:?}");
        let until = Instant::now() + Duration::from_secs(5);
        loop {
            let left = until.saturating_duration_since(Instant::now());
            match events.recv_timeout(left) {
                Ok(Event::Closed { .. }) => break,
                Ok(_) => {}
                Err(_) => panic!("the program did not end"),
            }
        }
        // Nor does the writing thread stay behind with the terminal.
        wait_for("the writing thread", Duration::from_secs(5), || {
            pty.upgrade().is_none()
        });
    }

    /// What waits for a program that reads nothing has a limit: past it, a
    /// paste goes nowhere, whole, and the UI hears of it.
    #[cfg(unix)]
    #[test]
    fn a_full_queue_refuses_a_whole_paste_and_says_so() {
        let (term, _events) = local("stty raw -echo; echo ready; exec sleep 600");
        wait_for("the program", Duration::from_secs(5), || {
            term.screen_text().contains("ready")
        });
        // More than the limit, but nothing waits before it.
        let big = "p".repeat(PTY_QUEUE + 1);
        assert!(term.paste(&big, true));
        assert!(!term.poll().is_some_and(|f| f.input_lost));
        assert!(term.paste("lost", true), "not a paste to confirm");
        assert!(term.poll().is_some_and(|f| f.input_lost));
        assert!(!term.poll().is_some_and(|f| f.input_lost), "said once");
        // An answer still fits.
        let Io::Pty { input, .. } = &*lock(&term.io) else {
            panic!("no program");
        };
        let before = input.waiting.load(Ordering::Relaxed);
        input.answer(b"\x1b[1;1R".to_vec());
        assert_eq!(input.waiting.load(Ordering::Relaxed), before + 6);
    }

    /// A program that asks the terminal while a paste is on its way, and
    /// only then reads: the answers cannot wait for the paste to go, or
    /// neither side moves again. What it reads is the paste in one piece,
    /// then the key typed after it.
    #[cfg(unix)]
    #[test]
    fn answers_and_a_paste_reach_the_program_whole_and_in_order() {
        const PASTED: usize = 200_000;
        const ASKED: usize = 3000;
        let dir = tempfile::tempdir().unwrap();
        let got = dir.path().join("got");
        // Each question comes with enough output to fill the terminal's
        // buffer if nobody reads it.
        let (term, _events) = local(&format!(
            "stty raw -echo; echo ready; sleep 0.3; i=0; \
             while [ $i -lt {ASKED} ]; do \
             printf '\\033[6n\\r%0100d' $i; i=$((i+1)); done; \
             cat > {}",
            got.display()
        ));
        wait_for("the program", Duration::from_secs(5), || {
            term.screen_text().contains("ready")
        });
        timed(&term, "the paste", |t| {
            assert!(t.paste(&"p".repeat(PASTED), true));
        });
        timed(&term, "a key", |t| t.text("K"));
        let read = || std::fs::read(&got).unwrap_or_default();
        let answers = |all: &[u8]| all.iter().filter(|&&b| b == b'R').count();
        wait_for("all of it", Duration::from_secs(30), || {
            let all = read();
            all.contains(&b'K') && answers(&all) == ASKED
        });
        let all = String::from_utf8(read()).unwrap();
        let (before, after) = all.split_once(&"p".repeat(PASTED)).expect("in one piece");
        assert!(!before.contains(['p', 'K']));
        assert!(!after.contains('p') && after.contains('K'));
    }

    /// A server that reads nothing holds input back up to a point; past
    /// it, typing goes nowhere instead of piling up.
    #[test]
    fn input_for_a_server_that_reads_nothing_is_bounded() {
        let term = Terminal::new(40, 4, 100);
        let (_tx, _rx) = term.pipe().remote_input(term.size());
        for _ in 0..SEND_QUEUE {
            assert!(term.typed(b"x".to_vec()));
        }
        assert!(!term.poll().is_some_and(|f| f.input_lost));
        assert!(!term.typed(b"x".to_vec()));
        // And the UI hears, once.
        assert!(term.poll().is_some_and(|f| f.input_lost));
        assert!(!term.poll_meta().input_lost);
    }

    #[tokio::test]
    async fn remote_resizes_catch_up_after_open_and_when_input_is_full() {
        let term = Terminal::new(80, 24, 100);
        let requested = term.size();
        term.resize(60, 12);
        let (_tx, mut input) = term.pipe().remote_input(requested);
        let next = tokio::time::timeout(std::time::Duration::from_secs(1), input.recv()).await;
        let Ok(Some(RemoteCmd::Resize(change))) = next else {
            panic!("missing resize after opening");
        };
        assert_eq!(change.size, Size::new(60, 12));

        term.set_cell_pixels(9.0, 18.0);
        Terminal::output(&term.state, b"\x1b[?2048h", |_| {});
        for _ in 0..SEND_QUEUE {
            assert!(term.typed(vec![b'x']));
        }
        term.resize(70, 15);
        term.resize(90, 20);
        // The final dimensions and their in-band report arrive even if the
        // program writes nothing more after the resize.
        let Some(RemoteCmd::Resize(change)) = input.recv().await else {
            panic!("missing resize with a full input queue");
        };
        assert_eq!(change.size, Size::new(90, 20));
        assert_eq!(change.report, b"\x1b[48;20;90;360;810t");
    }

    /// CX-116: a program that a signal ended did not end well, whatever the
    /// server calls the signal; one of which nothing is said did.
    #[test]
    fn the_signal_that_ended_a_program_is_kept() {
        let after = |msgs: &[ChannelMsg]| {
            let mut exit = Exit::default();
            assert!(msgs.iter().all(|msg| exit.hears(msg)));
            (exit.code, exit.signal)
        };
        let by = |signal_name| ChannelMsg::ExitSignal {
            signal_name,
            core_dumped: false,
            error_message: "\x1b[31mkilled".into(),
            lang_tag: String::new(),
        };
        let custom = |name: &str| after(&[by(Sig::Custom(name.into()))]).1.unwrap();
        assert_eq!(
            after(&[ChannelMsg::ExitStatus { exit_status: 5 }]),
            (Some(5), None)
        );
        assert_eq!(
            after(&[ChannelMsg::Eof, by(Sig::KILL)]),
            (None, Some("KILL".into()))
        );
        assert_eq!(after(&[ChannelMsg::Eof]), (None, None));
        assert_eq!(custom("SYS@openssh.com"), "SYS@openssh.com");
        let long = "A".repeat(33);
        for odd in ["", "\x1b[2J", "a b", "señal", long.as_str()] {
            assert_eq!(custom(odd), "?", "{odd:?}");
        }
        assert!(!Exit::default().hears(&ChannelMsg::Success));
    }

    /// The UI hears of new output once until it looks, and nothing while
    /// nothing changes: an idle terminal costs no frames.
    #[test]
    fn the_waker_calls_once_per_look() {
        let term = Terminal::new(40, 4, 100);
        let calls = Arc::new(AtomicUsize::new(0));
        let counted = Arc::clone(&calls);
        term.set_waker(Arc::new(move || {
            counted.fetch_add(1, Ordering::Relaxed);
        }));
        // The first screen is there to draw.
        assert_eq!(calls.load(Ordering::Relaxed), 1);
        assert!(term.poll().is_some());
        assert!(term.poll().is_none());
        assert_eq!(calls.load(Ordering::Relaxed), 1);

        term.note("one");
        term.note("two");
        assert_eq!(calls.load(Ordering::Relaxed), 2, "once until it looks");
        // A hidden tab reads the title only: the damage stays, and it is
        // told of the next output.
        let _ = term.poll_meta();
        term.note("three");
        assert_eq!(calls.load(Ordering::Relaxed), 3);
        assert!(term.poll().is_some());
        assert!(term.poll().is_none());
        assert_eq!(calls.load(Ordering::Relaxed), 3);
    }

    /// A program that starts a frame to be shown whole and says nothing more
    /// (it died, or it waits): the UI goes on looking until it shows, and
    /// stops then.
    #[test]
    fn nothing_is_drawn_while_screen_is_asked() {
        let term = Terminal::new(10, 2, 0);
        assert!(term.poll().is_some());
        lock(&term.state).hold = true;
        lock(&term.state).touch();
        assert!(term.poll().is_none());
        lock(&term.state).hold = false;
        assert!(term.poll().is_some(), "it was lost");
    }

    #[test]
    fn a_frame_never_ended_shows_without_more_output() {
        let term = Terminal::new(40, 4, 100);
        assert!(term.poll().is_some());
        term.note("\x1b[?2026hstuck");
        let started = std::time::Instant::now();
        let mut shown = false;
        while let Some(f) = term.poll() {
            assert!(started.elapsed().as_secs() < 10, "it never stops looking");
            shown |= openward_term::frame::decode(&f.frame)
                .unwrap()
                .lines
                .iter()
                .any(|l| l.spans.iter().any(|s| s.text == "stuck"));
            thread::sleep(std::time::Duration::from_millis(16));
        }
        assert!(shown, "after {:?}", started.elapsed());
        assert!(started.elapsed().as_millis() >= 900, "it was not held");
    }

    /// A Latin-1 host: its bytes reach the screen as their letters, and
    /// what is typed goes back in its bytes.
    #[test]
    fn a_host_in_another_charset_is_read_and_written_in_it() {
        let term = Terminal::new(40, 4, 100);
        let (_tx, mut rx) = term.pipe().remote_input(term.size());
        term.set_coding(Coding {
            charset: crate::charset::Charset::of("iso-8859-1"),
            backspace_h: false,
        });
        term.feed(b"canci\xf3n");
        assert!(
            term.screen_text().contains("canción"),
            "{}",
            term.screen_text()
        );
        term.text("ñ");
        match rx.commands.try_recv() {
            Ok(RemoteCmd::Data(bytes)) => assert_eq!(bytes, b"\xf1"),
            _ => panic!("nothing sent"),
        }
        // Back to UTF-8: as it comes.
        term.set_coding(Coding::default());
        term.feed("\r\nañil".as_bytes());
        assert!(
            term.screen_text().contains("añil"),
            "{}",
            term.screen_text()
        );
    }

    #[test]
    fn backspace_sends_control_h_where_asked() {
        let mut bytes = vec![0x7f];
        swap_backspace(&mut bytes);
        assert_eq!(bytes, [0x08]);
        let mut alt = vec![0x1b, 0x7f];
        swap_backspace(&mut alt);
        assert_eq!(alt, [0x1b, 0x08]);
        let mut ctrl = vec![0x08];
        swap_backspace(&mut ctrl);
        assert_eq!(ctrl, [0x7f]);
        // A keyboard protocol's own report stays as it is.
        let mut kitty = b"\x1b[127;5u".to_vec();
        swap_backspace(&mut kitty);
        assert_eq!(kitty, b"\x1b[127;5u");

        let term = Terminal::new(40, 4, 100);
        let (_tx, mut rx) = term.pipe().remote_input(term.size());
        term.set_coding(Coding {
            charset: None,
            backspace_h: true,
        });
        assert!(term.key(BACKSPACE, KeyKind::Down, 0, String::new(), 0));
        match rx.commands.try_recv() {
            Ok(RemoteCmd::Data(bytes)) => assert_eq!(bytes, [0x08]),
            _ => panic!("nothing sent"),
        }
    }

    /// `n` lines of a web server's log, in color, with nothing in common
    /// but their form.
    fn log_lines(n: usize) -> Vec<u8> {
        (0..n)
            .flat_map(|i| {
                format!(
                    "\x1b[32m2026-10-28 11:18:{:02}\x1b[0m web-1 app[2231]: \
                     GET /api/orders/{i} 200 {}ms\r\n",
                    i % 60,
                    i % 97
                )
                .into_bytes()
            })
            .collect()
    }

    /// What a program that prints without stopping gives in one read.
    fn block() -> Vec<u8> {
        let mut block = log_lines(1000);
        block.truncate(64 * 1024);
        assert_eq!(block.len(), 64 * 1024);
        block
    }

    /// TM-110: how much output goes in with the terminal held, and how many
    /// times it goes before the UI, which was waiting.
    #[test]
    fn a_flood_of_output_lets_the_ui_in() {
        let term = Terminal::new(80, 24, 1000);
        let holds = Arc::clone(&lock(&term.state).holds);
        let block = block();
        let stop = AtomicBool::new(false);
        let mut most = 0;
        thread::scope(|scope| {
            scope.spawn(|| {
                while !stop.load(Ordering::Relaxed) {
                    term.feed(&block);
                }
            });
            for _ in 0..50 {
                thread::sleep(Duration::from_millis(1));
                let before = holds.load(Ordering::Relaxed);
                let looking = term.state.ui();
                most = most.max(holds.load(Ordering::Relaxed) - before);
                drop(looking);
            }
            stop.store(true, Ordering::Relaxed);
        });
        let fed = lock(&term.state).most_fed;
        measured("TM-110", "bytes of output that go in with the UI out", fed);
        // It depends on the machine: only to be read.
        measured(
            "TM-110",
            "times that output went before the UI, the most in 50 looks",
            most,
        );
        assert_eq!(fed, PIECE);
    }

    /// TM-110: with the terminal held, what comes for it later waits for the
    /// UI, which was there first.
    #[test]
    fn the_ui_goes_before_more_output_and_the_compression() {
        let term = Terminal::new(40, 4, 100);
        let before = thread::scope(|scope| {
            let busy = lock(&term.state);
            let ui = scope.spawn(|| term.state.ui().holds.load(Ordering::Relaxed));
            while *lock(&term.state.waiting) == 0 {
                thread::yield_now();
            }
            scope.spawn(|| term.feed(b"more"));
            scope.spawn(|| term.compress_history());
            // Time for them to be waiting too.
            thread::sleep(Duration::from_millis(20));
            drop(busy);
            ui.join().unwrap()
        });
        assert_eq!(before, 0, "something went before the UI");
        // And they are not left waiting.
        assert!(lock(&term.state).holds.load(Ordering::Relaxed) >= 2);
        assert!(term.screen_text().contains("more"));
        assert_eq!(*lock(&term.state.waiting), 0);
    }

    /// TM-110: closing a tab, which takes its log, goes first too.
    #[test]
    fn closing_a_tab_goes_before_more_output() {
        let term = Terminal::new(40, 4, 100);
        let first = thread::scope(|scope| {
            let busy = lock(&term.state);
            scope.spawn(|| term.close());
            // Long only if it waits as the rest do.
            let deadline = Instant::now() + Duration::from_secs(20);
            let mut first = false;
            while !first && Instant::now() < deadline {
                thread::yield_now();
                first = *lock(&term.state.waiting) > 0;
            }
            drop(busy);
            first
        });
        assert!(first);
    }

    /// A long read goes in by pieces, cut anywhere: the replies come in the
    /// order of the questions, and no sequence or character is broken.
    #[test]
    fn output_in_pieces_is_the_same_output() {
        let term = Terminal::new(80, 24, 100);
        let (mut asks, mut answers) = (String::new(), String::new());
        for i in 0.. {
            if asks.len() > 4 * PIECE {
                break;
            }
            let (row, col) = (i % 24 + 1, i % 80 + 1);
            asks += &format!("\x1b[{row};{col}H\x1b[6n");
            answers += &format!("\x1b[{row};{col}R");
        }
        let mut got = Vec::new();
        Terminal::output(&term.state, asks.as_bytes(), |replies| got.extend(replies));
        assert_eq!(String::from_utf8(got).unwrap(), answers);

        // UTF-8, and what a decoder reads: characters of two bytes from an
        // odd one, so that each cut falls inside one of them.
        let shift_jis = crate::charset::Charset::of("shift_jis");
        assert!(shift_jis.is_some());
        for (charset, one) in [(None, "ñ".as_bytes()), (shift_jis, &b"\x82\xa0"[..])] {
            let term = Terminal::new(80, 24, 100);
            term.set_coding(Coding {
                charset,
                backspace_h: false,
            });
            let mut text = b"x".to_vec();
            text.extend(one.repeat(2 * PIECE));
            term.feed(&text);
            let expected = if charset.is_some() { 'あ' } else { 'ñ' };
            let screen = term.screen_text();
            let shown: Vec<char> = screen.chars().filter(|c| !c.is_whitespace()).collect();
            assert!(shown.len() > 80 * 10, "{screen}");
            assert!(shown.iter().all(|c| *c == expected), "{screen}");
        }
    }

    /// A window resized between two pieces of a read: what was asked in the
    /// first is answered by then, with the size from before, and not after
    /// the new one.
    #[test]
    fn each_piece_is_answered_before_the_next_goes_in() {
        let mut asks = b"\x1b[18t".to_vec();
        asks.resize(PIECE, b'x');
        asks.extend(b"\x1b[18t");

        let term = Terminal::new(80, 24, 100);
        let mut got = Vec::new();
        Terminal::output(&term.state, &asks, |replies| {
            assert!(term.state.try_lock().is_ok(), "sent with the state held");
            got.push(String::from_utf8(replies).unwrap());
            term.resize(60, 12);
        });
        assert_eq!(got, ["\x1b[8;24;80t", "\x1b[8;12;60t"]);
    }

    /// The same where a task takes the output in, having no thread for it.
    #[tokio::test]
    async fn a_task_answers_each_piece_too() {
        let mut asks = b"\x1b[18t".to_vec();
        asks.resize(PIECE, b'x');
        asks.extend(b"\x1b[18t");

        let term = Terminal::new(80, 24, 100);
        // Room for one reply: the second piece's waits for the first to go.
        let (tx, mut rx) = mpsc::channel(1);
        let mut got = Vec::new();
        tokio::join!(
            async {
                Terminal::output_in_task(&term.state, &asks, &tx).await;
                drop(tx);
            },
            async {
                while let Some(RemoteCmd::Data(replies)) = rx.recv().await {
                    got.push(String::from_utf8(replies).unwrap());
                }
            }
        );
        assert_eq!(got, ["\x1b[8;24;80t", "\x1b[8;24;80t"]);
    }

    /// Looks at `term` as the UI does, only more often, while `work` goes on
    /// in another thread. How long each look took, from the shortest.
    fn looks(term: &Terminal, work: impl FnOnce() + Send) -> Vec<Duration> {
        let mut took = Vec::new();
        thread::scope(|scope| {
            let work = scope.spawn(work);
            loop {
                let start = Instant::now();
                let frame = term.poll();
                took.push(start.elapsed());
                drop(frame);
                if work.is_finished() {
                    break;
                }
                thread::sleep(Duration::from_micros(500));
            }
        });
        took.sort_unstable();
        took
    }

    /// Leaves in the log how long those looks took. A frame of the screen
    /// lasts 16 ms, and drawing it has to fit in there too.
    fn tell(during: &str, took: &[Duration]) {
        let at = |percent: usize| took[(took.len() - 1) * percent / 100].as_micros();
        measured(
            "TM-110",
            &format!(
                "poll() during {during}, µs of {} looks, p50 / p99 / max:",
                took.len()
            ),
            format!("{} / {} / {}", at(50), at(99), at(100)),
        );
        assert!(at(99) < 16_000, "{} µs during {during}", at(99));
    }

    /// TM-110: how long the UI waits for its frame while output floods the
    /// terminal and while the history is compressed, and how fast the output
    /// goes in meanwhile. A measurement:
    /// `cargo test --release -p openward-app --lib looks_at_a_busy_terminal -- --ignored --nocapture`.
    #[test]
    #[ignore = "a measurement: run it in release"]
    fn looks_at_a_busy_terminal() {
        const MIB: usize = 128;
        let block = block();
        let term = Terminal::new(120, 40, 10_000);
        let mut flood = Duration::ZERO;
        let took = looks(&term, || {
            let start = Instant::now();
            for _ in 0..MIB * 16 {
                term.feed(&block);
            }
            flood = start.elapsed();
        });
        tell("a flood", &took);
        let speed = MIB as f64 / flood.as_secs_f64();
        measured("TM-110", "MiB/s of that flood", format!("{speed:.0}"));

        for lines in [40_000, 100_000] {
            let output = log_lines(lines);
            let filled = || {
                let term = Terminal::new(120, 40, lines);
                term.feed(&output);
                term
            };
            let term = filled();
            let took = looks(&term, || term.compress_history());
            tell(&format!("the compression of {lines} lines"), &took);

            let term = filled();
            let mut longest = Duration::ZERO;
            loop {
                let start = Instant::now();
                let more = lock(&term.state).engine.compress_step();
                longest = longest.max(start.elapsed());
                if !more {
                    break;
                }
            }
            measured(
                "TM-110",
                &format!("the longest step of compressing {lines} lines, µs"),
                longest.as_micros(),
            );
        }
    }

    /// TM-127: how much of a frame is copied before it leaves the core, and
    /// how much of what leaves is the title, which goes with each one.
    #[test]
    fn a_frame_leaves_in_the_buffer_it_was_made_in() {
        let term = Terminal::new(120, 40, 1000);
        term.feed(b"\x1b]2;deploy@web-1: ~/app\x07");
        term.feed(&log_lines(100));
        let frame = term.poll().unwrap();
        assert_eq!(frame.title, "deploy@web-1: ~/app");
        // What the encoder still has of it, the UI got a copy of.
        let copied = lock(&term.state).enc.bytes().len();
        let bytes = frame.frame.len();
        measured(
            "TM-127",
            &format!("bytes copied of a frame of {bytes}"),
            copied,
        );
        measured(
            "TM-127",
            &format!("bytes of title with a frame of {bytes}"),
            frame.title.len(),
        );
        assert_eq!(copied, 0);
        assert!(frame.title.len() * 20 < bytes);
    }
}
