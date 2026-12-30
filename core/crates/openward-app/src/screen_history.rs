//! What scrolled away in a local shell that GNU Screen keeps: Screen has it,
//! not the terminal, and shows it in its copy mode.
//!
//! All goes in with what is typed, after Screen's command key: in the
//! configuration of `LocalServer` that is a byte no UTF-8 text has, so it
//! works whatever runs inside and nobody types it. Nothing is installed in
//! the session, which may come from an earlier OpenWard.

use std::sync::mpsc::{Receiver, RecvError, Sender, channel};
use std::thread;
use std::time::{Duration, Instant};

/// Enters the copy mode, and says so over the last line.
const COPY: &[u8] = b"\xff[";

/// A line up or down, in the copy mode.
const UP: u8 = 0x19;
const DOWN: u8 = 0x05;

/// To the first line there is; in Screen 4.0, to the first there is room for,
/// which is blank until all of it was written.
const TOP: u8 = b'g';
/// To the next word.
const WORD: u8 = b'w';
/// To the live screen.
const END: u8 = b'G';

/// Says where it is, over the last line. It goes last, as [`COPY`] does: what
/// comes after a notice may not be drawn until something else is typed.
const PLACE: u8 = 0x07;

/// Leaves the copy mode, and draws the screen again: a notice of it stays
/// over the last line otherwise.
///
/// Screen may have left it by itself, as it does when its window changes
/// size, and then the escape would be for the program: it enters first, which
/// does nothing where it already is.
const LEAVE: &[u8] = b"\xff[\x1b\xffl";

/// Apple's Screen stops for a second after each notice.
const NO_WAIT: &[u8] = b"\xff:msgminwait 0\r";

/// As many lines as this, or more, are all there is.
pub(crate) const ALL: i32 = 1 << 20;

/// How long what is in the foreground is taken to be the same, if nothing
/// is typed.
const SAME: Duration = Duration::from_secs(2);

/// Screen has this long to answer; it takes a few milliseconds.
const ANSWER: Duration = Duration::from_millis(500);
const LOOK: Duration = Duration::from_millis(4);

/// Programs of the whole screen that move with the arrow keys and may not
/// use the mouse: the wheel is those keys for them, as without Screen. Any
/// other (a shell, `ssh`, a build) gets no keys it did not ask for, and the
/// wheel goes through the history. The names are cut at 15, as Linux's, and
/// are those they were called by: Debian's `git` runs `pager` and `editor`.
const WHOLE_SCREEN: &[&str] = &[
    "alpine",
    "editor",
    "elinks",
    "emacs",
    "emacs-nox",
    "ex",
    "info",
    "joe",
    "less",
    "links",
    "lynx",
    "man",
    "mc",
    "mg",
    "more",
    "most",
    "mutt",
    "nano",
    "ncdu",
    "ne",
    "neomutt",
    "nnn",
    "nvim",
    "pager",
    "pico",
    "pspg",
    "ranger",
    "tig",
    "top",
    "vi",
    "view",
    "vim",
    "vim.basic",
    "vim.tiny",
    "vimdiff",
    "w3m",
];

/// They may give what they run a terminal of its own.
const RUN_AS: &[&str] = &["sudo", "doas", "su"];

/// Lines to go, up if positive.
struct Ask {
    lines: i32,
    /// The keys they are for a program of the whole screen.
    keys: Vec<u8>,
    /// How many times something had been typed then: what is typed later
    /// goes to the live screen, and has the last word.
    after: u32,
}

impl Ask {
    fn join(&mut self, next: Self) {
        if next.after != self.after {
            *self = next;
            return;
        }
        // One end after the other, or after a few lines: that is the one.
        self.lines = if next.lines.unsigned_abs() >= ALL.unsigned_abs() {
            next.lines
        } else {
            self.lines.saturating_add(next.lines)
        };
        self.keys.extend(next.keys);
    }
}

/// The terminal that shows Screen's client, and the way in to it. None once
/// it is gone.
pub(crate) trait Client {
    /// Sends the keys that come back.
    fn with(&self, act: &mut dyn FnMut(&mut ScreenHistory) -> Vec<u8>) -> Option<()>;
    /// The screen, a line for each row.
    fn text(&self) -> Option<String>;
    /// Keeps what comes from being drawn, until it is let go.
    fn hold(&self, on: bool);
    /// What is in the foreground of the shell inside.
    fn programs(&self) -> Vec<String>;
}

pub(crate) struct ScreenHistory {
    asks: Sender<Ask>,
    /// Lines back from the live screen. Not None, Screen is in its copy mode:
    /// it takes for itself all that is typed and holds what the programs
    /// write.
    back: Option<u32>,
    /// How far back the first line is, and the keys that put it at the top
    /// from the live screen: found on entering the copy mode, and nothing
    /// changes in it.
    most: u32,
    way: Vec<u8>,
    /// Goes up each time the copy mode is left.
    visit: u32,
    /// And each time something is typed.
    typings: u32,
    /// What Screen keeps, at most.
    size: usize,
    /// The session was there before this terminal.
    resumed: bool,
    /// It has been told [`NO_WAIT`].
    told: bool,
    /// Whether a program of the whole screen was in the foreground, and when.
    program: Option<(Instant, bool)>,
    /// When it was seen that nothing had scrolled away yet.
    empty: Option<Instant>,
}

impl ScreenHistory {
    pub(crate) fn start(
        size: usize,
        resumed: bool,
        client: impl Client + Send + 'static,
    ) -> std::io::Result<Self> {
        let (asks, asked) = channel();
        // Looking at what runs and waiting for Screen take their time: not
        // the UI's.
        thread::Builder::new()
            .name("openward-screen-wheel".into())
            .spawn(move || {
                while let Ok(ask) = next(&asked) {
                    if go(ask, &client).is_none() {
                        break;
                    }
                }
            })?;
        Ok(Self::new(asks, size, resumed))
    }

    fn new(asks: Sender<Ask>, size: usize, resumed: bool) -> Self {
        Self {
            asks,
            back: None,
            most: 0,
            way: Vec::new(),
            visit: 0,
            typings: 0,
            size,
            resumed,
            told: false,
            program: None,
            empty: None,
        }
    }

    pub(crate) fn scroll(&self, lines: i32, keys: Vec<u8>) {
        let after = self.typings;
        let _ = self.asks.send(Ask { lines, keys, after });
    }

    /// What goes to the program: back to the live screen first.
    pub(crate) fn typed(&mut self, mut bytes: Vec<u8>) -> Vec<u8> {
        self.typings = self.typings.wrapping_add(1);
        self.program = None;
        self.empty = None;
        bytes.splice(0..0, self.leave());
        bytes
    }

    /// The keys that forget all of it.
    pub(crate) fn forget(&mut self) -> Vec<u8> {
        let size = self.size.to_string();
        let keys: [&[u8]; 4] = [
            self.no_wait(),
            b"\xff:scrollback 0\r\xff:scrollback ",
            size.as_bytes(),
            b"\r\xffl",
        ];
        self.typed(keys.concat())
    }

    /// The first keys of all. Whoever had the session before may have gone
    /// from it in the copy mode.
    pub(crate) fn joined(&mut self) -> Vec<u8> {
        if self.resumed {
            [self.no_wait(), LEAVE].concat()
        } else {
            Vec::new()
        }
    }

    /// The last ones: what runs there goes on alone, and is not held.
    pub(crate) fn left(&mut self) -> Vec<u8> {
        self.leave()
    }

    fn no_wait(&mut self) -> &'static [u8] {
        if std::mem::replace(&mut self.told, true) {
            b""
        } else {
            NO_WAIT
        }
    }

    fn enter(&mut self) -> Vec<u8> {
        self.back = Some(0);
        [self.no_wait(), COPY].concat()
    }

    fn leave(&mut self) -> Vec<u8> {
        if self.back.take().is_none() {
            return Vec::new();
        }
        self.visit = self.visit.wrapping_add(1);
        LEAVE.to_vec()
    }

    /// Nothing is above the live screen: what the programs write would be
    /// held for no reason.
    fn nothing(&mut self) -> Vec<u8> {
        self.empty = Some(Instant::now());
        self.leave()
    }

    /// In the copy mode that was entered as `visit`: nothing typed left it.
    fn is_in(&self, visit: u32) -> bool {
        self.back.is_some() && self.visit == visit
    }

    /// The keys to go so many lines, in the copy mode.
    fn goes(&mut self, lines: i32) -> Vec<u8> {
        let Some(back) = self.back else {
            return Vec::new();
        };
        let lines_away = lines.unsigned_abs();
        if lines > 0 {
            let up = lines_away.min(self.most - back);
            self.back = Some(back + up);
            if up > 0 && lines_away >= ALL.unsigned_abs() {
                return [&[END][..], &self.way].concat();
            }
            vec![UP; up as usize]
        } else if lines_away >= back {
            self.leave()
        } else {
            self.back = Some(back - lines_away);
            vec![DOWN; lines_away as usize]
        }
    }
}

/// All that was asked for since the last one.
fn next(asked: &Receiver<Ask>) -> Result<Ask, RecvError> {
    let mut ask = asked.recv()?;
    while let Ok(next) = asked.try_recv() {
        ask.join(next);
    }
    Ok(ask)
}

/// Does what was asked for. None when there is no terminal any more.
fn go(ask: Ask, client: &impl Client) -> Option<()> {
    let mut look = false;
    client.with(&mut |h| {
        let known = h.program.is_some_and(|(at, _)| at.elapsed() < SAME);
        look = h.back.is_none() && !known;
        Vec::new()
    })?;
    let found = look.then(|| client.programs().iter().any(|p| whole_screen(p)));

    let Ask {
        lines,
        mut keys,
        after,
    } = ask;
    let mut held = Held { client, on: false };
    let mut entered = None;
    client.with(&mut |h| {
        if h.typings != after {
            return Vec::new();
        }
        if let Some(found) = found {
            h.program = Some((Instant::now(), found));
        }
        if h.back.is_some() {
            return h.goes(lines);
        }
        match h.program {
            Some((_, true)) => std::mem::take(&mut keys),
            Some((_, false)) if lines > 0 && !h.empty.is_some_and(|at| at.elapsed() < SAME) => {
                held.start();
                entered = Some(h.visit);
                h.enter()
            }
            _ => Vec::new(),
        }
    })?;
    let Some(visit) = entered else {
        return Some(());
    };

    // How much there is room for, and then where the first line is.
    let room = said(client, Some(visit), |rows| {
        let notice = rows.last()?.strip_prefix("Copy mode")?;
        // Cut short in a narrow terminal.
        Some(notice.strip_prefix(" - ").and_then(place))
    })?;
    // Where `key` goes, from `from`, and the blank rows there above the first
    // that is not.
    let goes_to = |key: u8, from: Option<Place>| {
        client.with(&mut |h| {
            if h.is_in(visit) {
                vec![key, PLACE]
            } else {
                Vec::new()
            }
        })?;
        said(client, Some(visit), |rows| {
            let at = place(rows.last()?).filter(|at| Some(*at) != from)?;
            let blank = rows.iter().take_while(|r| r.trim().is_empty()).count();
            Some((at, blank))
        })
    };
    // Of the notice cut short, the live screen's place says it, and is shorter.
    let room = match room {
        Some(Some(at)) => Some((at.above, None)),
        Some(None) => goes_to(END, None)?.map(|(at, _)| (at.above, Some(at))),
        None => None,
    };
    let mut way = vec![TOP];
    let mut first = match room {
        Some((_, from)) => goes_to(TOP, from)?,
        None => None,
    };
    if let Some((at, blank)) = first
        && blank >= at.line
    {
        way.push(WORD);
        first = goes_to(WORD, Some(at))?;
    }
    client.with(&mut |h| {
        if !h.is_in(visit) {
            return Vec::new();
        }
        let (Some((room, _)), Some((at, blank))) = (room, first) else {
            // Of a very narrow terminal it does not take that either.
            h.told = false;
            return h.nothing();
        };
        h.most = u32::try_from(room.saturating_sub(at.above + blank)).unwrap_or(u32::MAX);
        if h.most == 0 {
            return h.nothing();
        }
        h.way = std::mem::take(&mut way);
        h.way.resize(h.way.len() + blank, DOWN);
        [vec![END], h.goes(lines)].concat()
    })?;
    // Not a glimpse of its notices.
    said(client, None, |rows| {
        let last = rows.last()?;
        let notices = ["Copy mode", "Must be on a window layer"];
        let notice = notices.iter().any(|n| last.starts_with(n)) || place(last).is_some();
        (!notice).then_some(())
    })?;
    Some(())
}

/// What `find` finds in the rows of the screen, once it is there. The inner
/// one is None when it takes too long, or something was typed meanwhile and
/// it is not in that `visit` to the copy mode any more.
fn said<T>(
    client: &impl Client,
    visit: Option<u32>,
    find: impl Fn(&[&str]) -> Option<T>,
) -> Option<Option<T>> {
    let start = Instant::now();
    loop {
        let text = client.text()?;
        if let Some(found) = find(&text.split('\n').collect::<Vec<_>>()) {
            return Some(Some(found));
        }
        let mut there = true;
        client.with(&mut |h| {
            there = visit.is_none_or(|v| h.is_in(v));
            Vec::new()
        })?;
        if !there || start.elapsed() > ANSWER {
            return Some(None);
        }
        thread::sleep(LOOK);
    }
}

/// The cursor's place in the copy mode.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Place {
    column: usize,
    /// Of the screen, from 1.
    line: usize,
    /// The lines above the screen, of all Screen has room for.
    above: usize,
}

/// `Column 1 Line 24(+797)`. What was under the notice may go on after it.
fn place(notice: &str) -> Option<Place> {
    let (column, rest) = notice.strip_prefix("Column ")?.split_once(" Line ")?;
    let (line, rest) = rest.split_once("(+")?;
    let (above, _) = rest.split_once(')')?;
    Some(Place {
        column: column.parse().ok()?,
        line: line.parse().ok()?,
        above: above.parse().ok()?,
    })
}

/// Holds what is drawn, for as long as it lives.
struct Held<'a, C: Client> {
    client: &'a C,
    on: bool,
}

impl<C: Client> Held<'_, C> {
    fn start(&mut self) {
        self.on = true;
        self.client.hold(true);
    }
}

impl<C: Client> Drop for Held<'_, C> {
    fn drop(&mut self) {
        if self.on {
            self.client.hold(false);
        }
    }
}

fn name(program: &str) -> &str {
    program.rsplit('/').next().unwrap_or(program)
}

fn whole_screen(program: &str) -> bool {
    WHOLE_SCREEN.contains(&name(program))
}

/// What is in the foreground of the shell that the process `server` runs,
/// from what `ps` says of each process: its id, its parent's, its group's,
/// its terminal's foreground group, and its program.
pub(crate) fn foreground(ps: &str, server: &str) -> Vec<String> {
    struct Process<'a> {
        id: &'a str,
        parent: &'a str,
        group: &'a str,
        /// None without a terminal.
        front: Option<&'a str>,
        program: &'a str,
    }
    let all: Vec<_> = ps
        .lines()
        .filter_map(|line| {
            let mut rest = line;
            let mut next = || {
                let (word, after) = rest.trim_start().split_once(' ')?;
                rest = after;
                Some(word)
            };
            let (id, parent, group, front) = (next()?, next()?, next()?, next()?);
            Some(Process {
                id,
                parent,
                group,
                front: Some(front).filter(|f| !matches!(*f, "0" | "-1")),
                program: rest.trim(),
            })
        })
        .collect();
    let fronts_under = |id: &str| -> Vec<&str> {
        let children = all.iter().filter(|p| p.parent == id);
        children.filter_map(|p| p.front).collect()
    };
    // Screen gives the terminal to the shell, and not to itself.
    let mut fronts = fronts_under(server);
    let mut found = Vec::new();
    let mut at = 0;
    while let Some(&front) = fronts.get(at) {
        at += 1;
        for p in all.iter().filter(|p| p.group == front) {
            found.push(p.program.to_owned());
            if RUN_AS.contains(&name(p.program)) {
                for inner in fronts_under(p.id) {
                    if !fronts.contains(&inner) {
                        fronts.push(inner);
                    }
                }
            }
        }
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    fn history() -> ScreenHistory {
        ScreenHistory::new(channel().0, ROOM, true)
    }

    /// Screen, as it was measured: a memory of [`ROOM`] lines over a window
    /// of [`ROWS`], blank where nothing was written.
    struct Screen {
        history: ScreenHistory,
        /// 4.09, and not the 4.0 of Apple's.
        new: bool,
        memory: Vec<String>,
        /// The first line on view in the copy mode, and the cursor's.
        copy: Option<(usize, usize)>,
        /// What the programs wrote meanwhile.
        kept: Vec<String>,
        notice: Option<String>,
        /// The notice stays over what was drawn after it in the same go.
        stuck: bool,
        width: usize,
        /// What reaches the program.
        typed: Vec<u8>,
        /// What runs in front, and how many times that was asked.
        front: &'static str,
        looks: usize,
        /// Typed as soon as there is a notice, or as what runs is looked at.
        meanwhile: Option<&'static [u8]>,
        before: Option<&'static [u8]>,
    }

    const ROOM: usize = 50;
    const ROWS: usize = 4;

    impl Screen {
        fn top(&self) -> usize {
            self.copy.map_or(ROOM, |(top, _)| top)
        }

        /// The first line that is not blank.
        fn first(&self) -> usize {
            self.memory.iter().position(|l| !l.is_empty()).unwrap()
        }

        fn view(&self) -> String {
            self.memory[self.top()..self.top() + ROWS].join("|")
        }

        fn writes(&mut self, line: &str) {
            if self.copy.is_some() {
                self.kept.push(line.to_owned());
            } else {
                self.memory.remove(0);
                self.memory.push(line.to_owned());
            }
        }

        /// To a line of its memory, which goes to the middle in the new one
        /// if it was not on view.
        fn to(&mut self, line: usize) {
            let (mut top, _) = self.copy.unwrap();
            if !(top..top + ROWS).contains(&line) {
                top = match self.new {
                    true => line.saturating_sub(ROWS / 2 - 1),
                    false if line < top => line,
                    false => line + 1 - ROWS,
                };
            }
            self.copy = Some((top.min(ROOM), line));
        }

        fn takes(&mut self, keys: &[u8]) {
            if keys.is_empty() {
                return;
            }
            if std::mem::take(&mut self.stuck) {
                self.notice = None;
            }
            let mut said = false;
            let mut keys = keys.iter().copied();
            while let Some(key) = keys.next() {
                let mut notice = None;
                match (key, self.copy) {
                    (0xff, copy) => match keys.next() {
                        Some(b'[') if copy.is_some() => {
                            notice = Some("Must be on a window layer".into());
                        }
                        Some(b'[') => {
                            self.copy = Some((ROOM, ROOM + ROWS - 1));
                            let at = format!("Column 3 Line {ROWS}(+{ROOM})");
                            notice = Some(format!("Copy mode - {at} (80,{ROWS})"));
                        }
                        Some(b':') => {
                            let command: Vec<_> =
                                keys.by_ref().take_while(|k| *k != b'\r').collect();
                            let command = String::from_utf8(command).unwrap();
                            if command == "scrollback 0" {
                                self.memory[..ROOM].fill(String::new());
                            }
                            notice = Some(command);
                        }
                        Some(b'l') => {}
                        other => panic!("{other:?}"),
                    },
                    (key, None) => {
                        self.typed.push(key);
                        continue;
                    }
                    (0x1b, Some(_)) => {
                        self.copy = None;
                        for line in std::mem::take(&mut self.kept) {
                            self.writes(&line);
                        }
                        notice = Some("Copy mode aborted.".into());
                    }
                    (0x07, Some((top, at))) => {
                        let line = at - top + 1;
                        notice = Some(format!("Column 1 Line {line}(+{top})"));
                    }
                    (UP, Some((top, at))) => {
                        let least = if self.new {
                            (self.first() + 1).saturating_sub(ROWS)
                        } else {
                            0
                        };
                        let top = top.saturating_sub(1).max(least);
                        self.copy = Some((top, at.min(top + ROWS - 1)));
                    }
                    (DOWN, Some((top, at))) => {
                        let top = (top + 1).min(ROOM);
                        self.copy = Some((top, at.max(top)));
                    }
                    (b'g', Some(_)) => self.to(if self.new { self.first() } else { 0 }),
                    // Each line of these tests is a word.
                    (b'w', Some((_, at))) => {
                        let mut after = at + 1..ROOM + ROWS;
                        if let Some(found) = after.find(|l| !self.memory[*l].is_empty()) {
                            self.to(found);
                        }
                    }
                    (b'G', Some(_)) => {
                        self.to(ROOM + ROWS - 1);
                        self.copy = Some((ROOM, ROOM + ROWS - 1));
                    }
                    (key, Some(_)) => panic!("{key:?} in the copy mode"),
                }
                if notice.is_some() {
                    self.notice = notice;
                    said = true;
                } else if key != 0xff && said && self.new {
                    self.stuck = true;
                } else {
                    self.notice = None;
                }
            }
        }
    }

    struct Fake(RefCell<Screen>);

    impl Client for Fake {
        fn with(&self, act: &mut dyn FnMut(&mut ScreenHistory) -> Vec<u8>) -> Option<()> {
            let mut s = self.0.borrow_mut();
            let keys = act(&mut s.history);
            s.takes(&keys);
            Some(())
        }

        fn text(&self) -> Option<String> {
            let mut s = self.0.borrow_mut();
            let mut rows: Vec<_> = s.memory[s.top()..s.top() + ROWS].to_vec();
            if let Some(notice) = s.notice.clone() {
                rows[ROWS - 1] = notice.chars().take(s.width).collect();
                if let Some(typed) = s.meanwhile.take() {
                    let keys = s.history.typed(typed.to_vec());
                    s.takes(&keys);
                }
            }
            Some(rows.join("\n"))
        }

        fn hold(&self, on: bool) {
            // Called with the history taken, as in a terminal.
            HELD.with_borrow_mut(|h| h.push(on));
        }

        fn programs(&self) -> Vec<String> {
            let mut s = self.0.borrow_mut();
            s.looks += 1;
            if let Some(typed) = s.before.take() {
                let keys = s.history.typed(typed.to_vec());
                s.takes(&keys);
            }
            vec![s.front.to_owned()]
        }
    }

    impl Fake {
        fn new(new: bool, written: &[&str]) -> Self {
            let mut memory = vec![String::new(); ROOM + ROWS - written.len()];
            memory.extend(written.iter().map(|l| (*l).to_owned()));
            HELD.take();
            Self(RefCell::new(Screen {
                history: history(),
                new,
                memory,
                copy: None,
                kept: Vec::new(),
                notice: None,
                stuck: false,
                width: 80,
                typed: Vec::new(),
                front: "bash",
                looks: 0,
                meanwhile: None,
                before: None,
            }))
        }

        /// Turns the wheel; what is on view then.
        fn wheel(&self, lines: i32) -> String {
            let after = self.0.borrow().history.typings;
            self.wheel_after(lines, after)
        }

        /// Turned when so many things had been typed.
        fn wheel_after(&self, lines: i32, after: u32) -> String {
            let keys = b"keys".to_vec();
            go(Ask { lines, keys, after }, self).unwrap();
            let s = self.0.borrow();
            assert_eq!(s.notice, None, "a notice stays");
            assert_eq!(s.history.back.is_some(), s.copy.is_some());
            let held = HELD.take();
            assert!(held.is_empty() || held == [true, false], "{held:?}");
            s.view()
        }

        fn is_live(&self) -> bool {
            self.0.borrow().copy.is_none()
        }
    }

    thread_local! {
        /// Each time that drawing was held (true) and let go.
        static HELD: RefCell<Vec<bool>> = const { RefCell::new(Vec::new()) };
    }

    const NINE: &[&str] = &["1", "2", "3", "4", "5", "6", "7", "8", "$"];

    #[test]
    fn the_wheel_goes_through_the_history_and_comes_back() {
        for new in [false, true] {
            let fake = Fake::new(new, NINE);
            let live = "6|7|8|$";
            // Nothing below the live screen.
            assert_eq!(fake.wheel(-3), live);
            assert_eq!(fake.wheel(2), "4|5|6|7");
            assert_eq!(fake.wheel(1), "3|4|5|6");
            assert_eq!(fake.wheel(0), "3|4|5|6");
            assert_eq!(fake.wheel(-2), "5|6|7|8");
            assert!(!fake.is_live());
            // What was written meanwhile is there then.
            fake.0.borrow_mut().writes("late");
            assert_eq!(fake.wheel(-1), "7|8|$|late");
            assert!(fake.is_live());
            assert!(fake.0.borrow().typed.is_empty());
            assert_eq!(fake.0.borrow().looks, 1);
        }
    }

    /// Screen goes on past the first line and does not say so; there, as many
    /// lines down as there are would not be enough to leave it.
    #[test]
    fn it_stops_where_there_is_nothing_more() {
        let full: Vec<_> = (0..ROOM + ROWS).map(|n| n.to_string()).collect();
        let full: Vec<_> = full.iter().map(String::as_str).collect();
        for new in [false, true] {
            for (lines, top, live) in [
                (NINE, "1|2|3|4", "6|7|8|$"),
                (&full[..], "0|1|2|3", "50|51|52|53"),
            ] {
                let all = i32::try_from(lines.len() - ROWS).unwrap();
                for up in [
                    &[all][..],
                    &[all + 3],
                    &[200],
                    &[2, 30, 30],
                    &[ALL],
                    &[1, i32::MAX],
                ] {
                    let fake = Fake::new(new, lines);
                    let mut view = String::new();
                    for lines in up {
                        view = fake.wheel(*lines);
                    }
                    assert_eq!(view, top, "{up:?} {new}");
                    fake.wheel(1 - all);
                    assert!(!fake.is_live());
                    assert_eq!(fake.wheel(-1), live);
                    assert!(fake.is_live(), "{up:?} {new}");
                    // The end, from anywhere.
                    fake.wheel(3);
                    assert_eq!(fake.wheel(-ALL), live);
                    assert!(fake.is_live());
                }
            }
        }
    }

    #[test]
    fn with_nothing_above_it_stays_live() {
        for new in [false, true] {
            for lines in [1, 3, 30, ALL] {
                for screen in [&["$"][..], &["1", "2", "$"], &["1", "2", "3", "$"]] {
                    let fake = Fake::new(new, screen);
                    let live = fake.0.borrow().view();
                    assert_eq!(fake.wheel(lines), live);
                    assert!(fake.is_live(), "{screen:?} {lines}");
                    // It is not tried at every turn of the wheel.
                    let told = fake.0.borrow().history.visit;
                    fake.wheel(lines);
                    assert_eq!(fake.0.borrow().history.visit, told);
                    fake.0.borrow_mut().history.typed(b"ls\r".to_vec());
                    fake.wheel(lines);
                    assert_eq!(fake.0.borrow().history.visit, told + 1);
                }
            }
        }
    }

    /// Neither tells where it is.
    #[test]
    fn blank_and_equal_lines_count() {
        for new in [false, true] {
            let mut lines = vec!["1"];
            lines.extend([""; 9]);
            lines.extend(["y"; 9]);
            lines.push("$");
            let fake = Fake::new(new, &lines);
            assert_eq!(fake.wheel(2), "y|y|y|y");
            assert_eq!(fake.wheel(2), "y|y|y|y");
            assert_eq!(fake.wheel(-1), "y|y|y|y");
            assert!(!fake.is_live());
            assert_eq!(fake.wheel(5), "||y|y");
            assert_eq!(fake.wheel(3), "|||");
            assert_eq!(fake.wheel(5), "1|||");
            assert_eq!(fake.wheel(-15), "y|y|y|y");
            assert!(!fake.is_live());
            assert_eq!(fake.wheel(-1), "y|y|y|$");
            assert!(fake.is_live());
        }
    }

    /// Its notice does not fit, or what is typed comes first.
    #[test]
    fn without_an_answer_it_stays_live() {
        for new in [false, true] {
            let fake = Fake::new(new, NINE);
            fake.0.borrow_mut().width = 30;
            // It was started by an app set to keep more, or fewer.
            fake.0.borrow_mut().history.size = if new { 7 } else { 700 };
            assert_eq!(fake.wheel(2), "4|5|6|7");
            assert_eq!(fake.wheel(20), "1|2|3|4");
            fake.wheel(-3);
            fake.wheel(-2);
            fake.0.borrow_mut().width = 12;
            assert_eq!(fake.wheel(2), "6|7|8|$");
            assert!(fake.is_live());
            // It may not have taken that either.
            assert!(!fake.0.borrow().history.told);

            let fake = Fake::new(new, NINE);
            fake.0.borrow_mut().meanwhile = Some(b"ls");
            assert_eq!(fake.wheel(2), "6|7|8|$");
            assert!(fake.is_live());
            assert_eq!(fake.0.borrow().typed, b"ls");
        }
        let at = place("Column 1 Line 24(+797)  # what was there").unwrap();
        assert_eq!((at.column, at.line, at.above), (1, 24, 797));
        for other in ["Column 1 Line 24(+79", "Column A Line 2(+3)", "$ ls", ""] {
            assert_eq!(place(other), None, "{other}");
        }
    }

    /// What the command writes would be held, out of sight.
    #[test]
    fn a_wheel_turned_before_typing_does_not_enter_after_it() {
        for new in [false, true] {
            let fake = Fake::new(new, NINE);
            fake.0.borrow_mut().before = Some(b"less\r");
            assert_eq!(fake.wheel(2), "6|7|8|$");
            assert!(fake.is_live());
            assert_eq!(fake.0.borrow().typed, b"less\r");
            // What was seen was from before.
            fake.0.borrow_mut().front = "less";
            fake.wheel(2);
            assert_eq!(fake.0.borrow().typed, b"less\rkeys");
            assert_eq!(fake.0.borrow().looks, 2);

            let fake = Fake::new(new, NINE);
            fake.wheel(1);
            let keys = fake.0.borrow_mut().history.typed(b"ls".to_vec());
            fake.0.borrow_mut().takes(&keys);
            assert_eq!(fake.wheel_after(2, 0), "6|7|8|$");
            assert!(fake.is_live());
            assert_eq!(fake.0.borrow().typed, b"ls");
        }
    }

    #[test]
    fn what_is_typed_goes_to_the_program() {
        let fake = Fake::new(true, NINE);
        let typed = || fake.0.borrow_mut().history.typed(b"ls".to_vec());
        assert_eq!(typed(), b"ls");
        fake.wheel(5);
        assert_eq!(typed(), [LEAVE, b"ls"].concat());
        assert_eq!(typed(), b"ls");
    }

    /// Whether Screen left the copy mode by itself, or was in it from before.
    #[test]
    fn leaving_it_gives_the_program_nothing() {
        for new in [false, true] {
            for in_it in [false, true] {
                let fake = Fake::new(new, NINE);
                fake.wheel(2);
                let mut s = fake.0.borrow_mut();
                if !in_it {
                    s.copy = None;
                }
                let keys = s.history.typed(b"ls".to_vec());
                s.takes(&keys);
                assert_eq!((s.copy, &s.typed[..]), (None, &b"ls"[..]));

                let mut s = Fake::new(new, NINE).0.into_inner();
                if in_it {
                    s.takes(COPY);
                }
                let keys = s.history.joined();
                s.takes(&keys);
                assert_eq!((s.copy, &s.typed[..]), (None, &b""[..]));
            }
        }
        // One of its own has nothing to leave.
        assert!(
            ScreenHistory::new(channel().0, ROOM, false)
                .joined()
                .is_empty()
        );
    }

    #[test]
    fn a_program_of_the_whole_screen_gets_its_keys() {
        let fake = Fake::new(true, NINE);
        fake.0.borrow_mut().front = "less";
        fake.wheel(5);
        fake.wheel(-5);
        assert_eq!(fake.0.borrow().typed, b"keyskeys");
        assert_eq!(fake.0.borrow().looks, 1);
        // Typing makes it worth another look.
        fake.0.borrow_mut().history.typed(b"q".to_vec());
        fake.0.borrow_mut().front = "bash";
        assert_eq!(fake.wheel(2), "4|5|6|7");
        assert_eq!(fake.0.borrow().looks, 2);
    }

    #[test]
    fn asks_that_wait_are_one() {
        let ask = |lines| Ask {
            lines,
            keys: b"key".to_vec(),
            after: 0,
        };
        let mut one = ask(3);
        one.join(ask(-1));
        assert_eq!((one.lines, &one.keys[..]), (2, &b"keykey"[..]));
        // The last of the ends, whatever came before.
        for end in [ALL, -ALL, i32::MAX, i32::MIN] {
            one.join(ask(end));
            assert_eq!(one.lines, end);
        }
        one.join(ask(-1));
        assert_eq!(one.lines, i32::MIN);
        // Something was typed since: only what came later.
        one.join(Ask { after: 1, ..ask(2) });
        assert_eq!((one.lines, &one.keys[..]), (2, &b"key"[..]));
    }

    #[test]
    fn forgetting_leaves_it_first() {
        let fake = Fake::new(true, NINE);
        let forget = || fake.0.borrow_mut().history.forget();
        let keys = format!("scrollback 0\r\u{1}:scrollback {ROOM}\r\u{1}l");
        let keys: Vec<u8> = format!("\u{1}:{keys}")
            .bytes()
            .map(|b| if b == 1 { 0xff } else { b })
            .collect();
        assert_eq!(forget(), [NO_WAIT, &keys].concat());
        assert_eq!(forget(), keys);
        fake.wheel(5);
        assert_eq!(forget(), [LEAVE, &keys].concat());
        assert_eq!(fake.0.borrow().history.back, None);
    }

    #[test]
    fn the_foreground_is_that_of_the_shell_inside() {
        // Screen's server (10) with a shell (11) that runs `man`, another
        // with one that runs Vim as root on a terminal of its own, one with
        // a shell alone, and the client that shows the first.
        let ps = "    1     0     1    -1 /sbin/launchd
   10     1    10    -1 SCREEN
   11    10    11    12 -/bin/zsh
   12    11    12    12 man
   13    12    12    12 /usr/bin/less
   14    11    14    12 sleep
   20     1    20    20 /bin/bash
   30    29    30    30 screen
   40     1    40     0 SCREEN
   41    40    41    42 bash
   42    41    42    42 sudo
   43    42    43    44 sudo
   44    43    44    44 vim
   50     1    50    -1 SCREEN
   51    50    51    51 -bash
";
        assert_eq!(foreground(ps, "10"), ["man", "/usr/bin/less"]);
        assert_eq!(foreground(ps, "40"), ["sudo", "vim"]);
        assert_eq!(foreground(ps, "50"), ["-bash"]);
        assert_eq!(foreground(ps, "99"), Vec::<String>::new());
        for whole in ["man", "/usr/bin/less", "pager", "editor"] {
            assert!(whole_screen(whole), "{whole}");
        }
        for other in ["-/bin/zsh", "bash", "ssh", "tmux: client", "SCREEN", ""] {
            assert!(!whole_screen(other), "{other}");
        }
        assert!(WHOLE_SCREEN.iter().all(|p| p.len() <= 15));
    }
}
