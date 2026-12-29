//! What scrolled away in a local shell that GNU Screen keeps: Screen has it,
//! not the terminal, and shows it in its copy mode.
//!
//! All goes in with what is typed, after Screen's command key: in the
//! configuration of [`LocalServer`] that is a byte no UTF-8 text has, so it
//! works whatever runs inside and nobody types it. Nothing is installed in
//! the session, which may come from an earlier OpenWard.

use std::sync::mpsc::{Receiver, RecvError, Sender, channel};
use std::sync::{Arc, Mutex, Weak};
use std::thread;
use std::time::{Duration, Instant};

use crate::local_sessions::LocalServer;
use crate::lock;
use crate::terminal::{Between, Io};

/// Enters the copy mode. In it, [`UP`] and [`DOWN`] go a line each way,
/// [`TOP`] as far as Screen has room for and [`WORD`] to the next one.
const COPY: &[u8] = b"\xff[";
const UP: u8 = 0x19;
const DOWN: u8 = 0x05;
const TOP: u8 = b'g';
const WORD: u8 = b'w';

/// Leaves the copy mode, and draws the screen again: a notice of it stays
/// over the last line otherwise.
const LEAVE: &[u8] = b"\x1b\xffl";

/// As many lines as this, or more, are all there is.
pub(crate) const ALL: i32 = 1 << 20;

/// How long what is in the foreground is taken to be the same, if nothing
/// is typed.
const SAME: Duration = Duration::from_secs(2);

/// Screen has this long to draw what it was asked for; it takes a few
/// milliseconds. After it, there was nothing to draw.
const ANSWER: Duration = Duration::from_millis(400);

/// Between two looks at the screen: as it was in the last one, it is done.
const LOOK: Duration = Duration::from_millis(8);

/// Without a letter for this long, it is not that it is being drawn.
const BLANK: Duration = Duration::from_millis(80);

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
    /// The keys they are for a program of the whole screen; none when it is
    /// the history that is wanted, whatever runs.
    keys: Option<Vec<u8>>,
}

impl Ask {
    fn join(&mut self, next: Self) {
        self.lines = self.lines.saturating_add(next.lines);
        self.keys = match (self.keys.take(), next.keys) {
            (Some(mut keys), Some(next)) => {
                keys.extend(next);
                Some(keys)
            }
            _ => None,
        };
    }
}

/// What Screen was told to do in its copy mode, to look at once it is drawn.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Moved {
    Up {
        lines: usize,
        /// From the live screen.
        entered: bool,
    },
    Top,
    Down,
}

pub(crate) struct ScreenHistory {
    asks: Sender<Ask>,
    /// Lines back from the live screen, which is not on view past 0: Screen
    /// is in its copy mode, takes for itself all that is typed and holds
    /// what the programs write. Never less than there are.
    back: u32,
    /// The live screen, as it was left: it stays so meanwhile.
    live: String,
    /// What Screen keeps, at most.
    size: usize,
    /// Whether a program of the whole screen was in the foreground, and when.
    program: Option<(Instant, bool)>,
    /// When it was seen that nothing had scrolled away yet.
    empty: Option<Instant>,
}

impl ScreenHistory {
    /// `io` is where it will be, the way in to Screen's client, and `screen`
    /// the text that client shows, until its terminal goes.
    pub(crate) fn start(
        server: Arc<LocalServer>,
        size: usize,
        io: Weak<Mutex<Io>>,
        screen: impl Fn() -> Option<String> + Send + 'static,
    ) -> std::io::Result<Self> {
        let (asks, asked) = channel();
        // Looking at what runs and waiting for Screen take their time: not
        // the UI's.
        thread::Builder::new()
            .name("openward-screen-wheel".into())
            .spawn(move || {
                while let Ok(ask) = next(&asked) {
                    let programs = || server.foreground();
                    if go(ask, &programs, &|act| with(&io, act), &screen).is_none() {
                        break;
                    }
                }
            })?;
        Ok(Self {
            asks,
            back: 0,
            live: String::new(),
            size,
            program: None,
            empty: None,
        })
    }

    pub(crate) fn scroll(&self, lines: i32, keys: Option<Vec<u8>>) {
        let _ = self.asks.send(Ask { lines, keys });
    }

    /// What goes to the program: back to the live screen first.
    pub(crate) fn typed(&mut self, mut bytes: Vec<u8>) -> Vec<u8> {
        self.program = None;
        self.empty = None;
        bytes.splice(0..0, self.leave());
        bytes
    }

    /// The keys that forget all of it.
    pub(crate) fn forget(&mut self) -> Vec<u8> {
        let size = self.size.to_string();
        let keys: [&[u8]; 3] = [
            b"\xff:scrollback 0\r\xff:scrollback ",
            size.as_bytes(),
            b"\r\xffl",
        ];
        self.typed(keys.concat())
    }

    fn leave(&mut self) -> Vec<u8> {
        if std::mem::take(&mut self.back) > 0 {
            LEAVE.to_vec()
        } else {
            Vec::new()
        }
    }

    /// There was nothing above the live screen: what the programs write would
    /// be held for no reason.
    fn nothing(&mut self) -> Vec<u8> {
        self.empty = Some(Instant::now());
        self.leave()
    }

    /// The keys for `ask`, with `now` on the screen.
    fn goes(&mut self, ask: Ask, now: &str) -> (Vec<u8>, Option<Moved>) {
        if let (0, Some((_, true)), Some(keys)) = (self.back, self.program, ask.keys) {
            return (keys, None);
        }
        let lines = ask.lines.unsigned_abs();
        let all = lines >= ALL.unsigned_abs();
        let from = self.back;
        if ask.lines > 0 {
            let entered = from == 0;
            if entered {
                if self.empty.is_some_and(|at| at.elapsed() < SAME) {
                    return (Vec::new(), None);
                }
                now.clone_into(&mut self.live);
            }
            let enter = if entered { COPY } else { b"" };
            let (up, moved) = if all {
                self.back = u32::MAX;
                (vec![TOP], Moved::Top)
            } else {
                self.back = from.saturating_add(lines);
                let lines = lines as usize;
                (vec![UP; lines], Moved::Up { lines, entered })
            };
            ([enter, &up].concat(), Some(moved))
        } else if !all && lines < from {
            self.back = from - lines;
            (vec![DOWN; lines as usize], Some(Moved::Down))
        } else {
            (self.leave(), None)
        }
    }
}

/// How the history is reached from its thread: does what it is given with it
/// and sends the keys that come back. None once it is not there.
type Act<'a> = &'a dyn Fn(&mut dyn FnMut(&mut ScreenHistory) -> Vec<u8>) -> Option<()>;

fn with(io: &Weak<Mutex<Io>>, act: &mut dyn FnMut(&mut ScreenHistory) -> Vec<u8>) -> Option<()> {
    let io = io.upgrade()?;
    let Io::Pty {
        input,
        between: Between::Screen(history),
        ..
    } = &mut *lock(&io)
    else {
        return None;
    };
    input.send(act(history));
    Some(())
}

/// All that was asked for since the last one.
fn next(asked: &Receiver<Ask>) -> Result<Ask, RecvError> {
    let mut ask = asked.recv()?;
    while let Ok(next) = asked.try_recv() {
        ask.join(next);
    }
    Ok(ask)
}

/// Does what was asked for, and puts it right with what Screen makes of it:
/// it does not say how far it got. What it has room for and was never written
/// is blank, above the first line. None when there is no terminal any more.
fn go(
    ask: Ask,
    programs: &dyn Fn() -> Vec<String>,
    act: Act<'_>,
    screen: &dyn Fn() -> Option<String>,
) -> Option<()> {
    let mut look = false;
    act(&mut |h| {
        let known = h.program.is_some_and(|(at, _)| at.elapsed() < SAME);
        look = h.back == 0 && ask.keys.is_some() && !known;
        Vec::new()
    })?;
    let found = look.then(|| programs().iter().any(|p| whole_screen(p)));

    let before = screen()?;
    let (mut ask, mut moved, mut back) = (Some(ask), None, 0);
    act(&mut |h| {
        if let Some(found) = found {
            h.program = Some((Instant::now(), found));
        }
        let Some(ask) = ask.take() else {
            return Vec::new();
        };
        let (keys, went) = h.goes(ask, &before);
        (moved, back) = (went, h.back);
        keys
    })?;
    let Some(moved) = moved else { return Some(()) };

    // Whatever is typed meanwhile leaves the copy mode, and there is nothing
    // to put right.
    let then = |keys: &dyn Fn(&mut ScreenHistory) -> Vec<u8>| {
        act(&mut |h| if h.back == back { keys(h) } else { Vec::new() })
    };
    let now = settled(screen, &before)?;
    match moved {
        // The live screen, maybe before it was expected.
        Moved::Down => then(&|h| {
            if now == h.live || now == before {
                h.leave()
            } else {
                Vec::new()
            }
        }),
        Moved::Up { entered: true, .. } if now == before => then(&ScreenHistory::nothing),
        Moved::Up { .. } if is_blank(&now) => {
            then(&|_| vec![TOP, WORD])?;
            first_line(settled(screen, &now)?, &then, screen)
        }
        Moved::Top if is_blank(&now) => {
            then(&|_| vec![WORD])?;
            first_line(settled(screen, &now)?, &then, screen)
        }
        Moved::Top => first_line(now, &then, screen),
        // Blank lines of a program's, or what was never written? A screen
        // farther tells.
        Moved::Up {
            lines,
            entered: true,
        } if now.lines().take(lines).all(is_blank) => {
            let rows = now.lines().count();
            then(&|_| vec![UP; rows])?;
            let above = settled(screen, &now)?;
            then(&|h| {
                if is_blank(&above) || above == now {
                    h.nothing()
                } else {
                    vec![DOWN; rows]
                }
            })
        }
        Moved::Up { .. } => Some(()),
    }
}

/// The first line there is, somewhere in `now`, goes to the top. If all fits
/// in the live screen, that is the one to be at.
fn first_line(
    now: String,
    then: &dyn Fn(&dyn Fn(&mut ScreenHistory) -> Vec<u8>) -> Option<()>,
    screen: &dyn Fn() -> Option<String>,
) -> Option<()> {
    let above = now.lines().take_while(|l| is_blank(l)).count();
    let top = if above == 0 || is_blank(&now) {
        now
    } else {
        then(&|_| vec![DOWN; above])?;
        settled(screen, &now)?
    };
    then(&|h| {
        if is_blank(&top) || top == h.live {
            h.nothing()
        } else {
            Vec::new()
        }
    })
}

/// The screen once it is another than `before` and stays so; the same, if it
/// does not change.
fn settled(screen: &dyn Fn() -> Option<String>, before: &str) -> Option<String> {
    let start = Instant::now();
    let mut last = screen()?;
    loop {
        thread::sleep(LOOK);
        let now = screen()?;
        let done = now != before && now == last && (!is_blank(&now) || start.elapsed() > BLANK);
        if done || start.elapsed() > ANSWER {
            return Some(now);
        }
        last = now;
    }
}

fn is_blank(text: &str) -> bool {
    text.trim().is_empty()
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
        ScreenHistory {
            asks: channel().0,
            back: 0,
            live: String::new(),
            size: 100,
            program: None,
            empty: None,
        }
    }

    fn ask(lines: i32) -> Ask {
        Ask {
            lines,
            keys: Some(b"keys".to_vec()),
        }
    }

    /// Screen, as it was measured: a memory of [`ROOM`] lines over a window
    /// of [`ROWS`], blank where nothing was written.
    struct Fake {
        history: ScreenHistory,
        memory: Vec<String>,
        /// The first line on view in the copy mode, and the cursor's.
        copy: Option<(usize, usize)>,
        /// What reaches the program.
        typed: Vec<u8>,
        /// What runs in front, and how many times that was asked.
        front: &'static str,
        looks: usize,
    }

    const ROOM: usize = 50;
    const ROWS: usize = 4;

    impl Fake {
        fn new(written: &[&str]) -> RefCell<Self> {
            let mut memory = vec![String::new(); ROOM + ROWS - written.len()];
            memory.extend(written.iter().map(|l| (*l).to_owned()));
            RefCell::new(Self {
                history: history(),
                memory,
                copy: None,
                typed: Vec::new(),
                front: "bash",
                looks: 0,
            })
        }

        fn screen(&self) -> String {
            let top = self.copy.map_or(ROOM, |(top, _)| top);
            self.memory[top..top + ROWS].join("\n")
        }

        fn takes(&mut self, keys: &[u8]) {
            let mut keys = keys.iter().copied();
            while let Some(key) = keys.next() {
                match (key, &mut self.copy) {
                    (0xff, copy) => match keys.next() {
                        Some(b'[') if copy.is_none() => *copy = Some((ROOM, ROOM + ROWS - 1)),
                        Some(b'l') => {}
                        other => panic!("{other:?}"),
                    },
                    (key, None) => self.typed.push(key),
                    (0x1b, copy) => *copy = None,
                    (UP, Some((top, at))) => {
                        *top = top.saturating_sub(1);
                        *at = (*at).min(*top + ROWS - 1);
                    }
                    (DOWN, Some((top, at))) => {
                        *top = (*top + 1).min(ROOM);
                        *at = (*at).max(*top);
                    }
                    (TOP, Some(place)) => *place = (0, 0),
                    (WORD, Some((top, at))) => {
                        let found = (*at..ROOM + ROWS).find(|l| !self.memory[*l].is_empty());
                        *at = found.unwrap_or(*at);
                        *top = (*top).max((*at + 1).saturating_sub(ROWS));
                    }
                    (key, _) => panic!("{key:?} in the copy mode"),
                }
            }
        }
    }

    fn wheel(fake: &RefCell<Fake>, lines: i32) -> String {
        let programs = || {
            fake.borrow_mut().looks += 1;
            vec![fake.borrow().front.to_owned()]
        };
        let act = |act: &mut dyn FnMut(&mut ScreenHistory) -> Vec<u8>| {
            let mut fake = fake.borrow_mut();
            let keys = act(&mut fake.history);
            fake.takes(&keys);
            Some(())
        };
        let screen = || Some(fake.borrow().screen());
        go(ask(lines), &programs, &act, &screen).unwrap();
        fake.borrow().screen()
    }

    const NINE: &[&str] = &["1", "2", "3", "4", "5", "6", "7", "8", "$"];

    #[test]
    fn the_wheel_goes_through_the_history_and_comes_back() {
        let fake = Fake::new(NINE);
        let live = "6\n7\n8\n$";
        // Nothing below the live screen.
        assert_eq!(wheel(&fake, -3), live);
        assert_eq!(wheel(&fake, 2), "4\n5\n6\n7");
        assert_eq!(wheel(&fake, 1), "3\n4\n5\n6");
        assert_eq!(wheel(&fake, -2), "5\n6\n7\n8");
        assert!(fake.borrow().copy.is_some());
        assert_eq!(wheel(&fake, -1), live);
        assert!(fake.borrow().copy.is_none());
        // From one end to the other.
        for all in [ALL, i32::MAX] {
            assert_eq!(wheel(&fake, all), "1\n2\n3\n4");
            assert_eq!(wheel(&fake, -1), "2\n3\n4\n5");
            assert_eq!(wheel(&fake, -all), live);
            assert!(fake.borrow().copy.is_none());
        }
        wheel(&fake, 1);
        assert_eq!(wheel(&fake, i32::MIN), live);
        assert!(fake.borrow().typed.is_empty());
        assert_eq!(fake.borrow().looks, 1);
    }

    /// Screen goes on past the first line, as far as it has room, and does
    /// not say so. As many lines down as there are, and it is left: until
    /// then, what the programs write is held.
    #[test]
    fn it_stops_where_there_is_nothing_more() {
        for past in [9, 30, 200] {
            let fake = Fake::new(NINE);
            assert_eq!(wheel(&fake, past), "1\n2\n3\n4", "{past}");
            assert_eq!(wheel(&fake, -4), "5\n6\n7\n8");
            assert_eq!(wheel(&fake, -1), "6\n7\n8\n$");
            assert!(fake.borrow().copy.is_none(), "{past}");
        }
        // Its memory full, there is nothing blank to tell.
        let full: Vec<_> = (0..ROOM + ROWS).map(|n| n.to_string()).collect();
        let fake = Fake::new(&full.iter().map(String::as_str).collect::<Vec<_>>());
        assert_eq!(wheel(&fake, 200), "0\n1\n2\n3");
        assert_eq!(wheel(&fake, -(ROOM as i32)), "50\n51\n52\n53");
        assert!(fake.borrow().copy.is_none());
    }

    #[test]
    fn with_nothing_above_it_stays_live() {
        for lines in [1, 3, 30, ALL] {
            for screen in [
                &["$"][..],
                &["1", "2", "$"],
                &["1", "2", "3", "$"],
                &["", "$"],
            ] {
                let fake = Fake::new(screen);
                let live = fake.borrow().screen();
                assert_eq!(wheel(&fake, lines), live);
                assert!(fake.borrow().copy.is_none(), "{screen:?} {lines}");
                // It is not tried at every turn of the wheel.
                let mut fake = fake.borrow_mut();
                assert_eq!(fake.history.goes(ask(lines), &live), (vec![], None));
                fake.history.typed(b"ls\r".to_vec());
                assert!(fake.history.goes(ask(lines), &live).1.is_some());
            }
        }
        // Blank lines that a program wrote are not that.
        let fake = Fake::new(&["1", "2", "", "", "5", "6", "7", "$"]);
        assert_eq!(wheel(&fake, 1), "\n5\n6\n7");
        assert_eq!(wheel(&fake, 1), "\n\n5\n6");
        assert_eq!(wheel(&fake, 1), "2\n\n\n5");
    }

    #[test]
    fn what_is_typed_goes_to_the_program() {
        let mut h = history();
        assert_eq!(h.typed(b"ls".to_vec()), b"ls");
        h.goes(ask(5), "$");
        assert_eq!(h.typed(b"ls".to_vec()), b"\x1b\xfflls");
        assert_eq!(h.typed(b"ls".to_vec()), b"ls");
    }

    #[test]
    fn a_program_of_the_whole_screen_gets_its_keys() {
        let fake = Fake::new(NINE);
        fake.borrow_mut().front = "less";
        wheel(&fake, 5);
        wheel(&fake, -5);
        assert_eq!(fake.borrow().typed, b"keyskeys");
        assert_eq!(fake.borrow().looks, 1);
        // Typing makes it worth another look.
        fake.borrow_mut().history.typed(b"q".to_vec());
        fake.borrow_mut().front = "bash";
        assert_eq!(wheel(&fake, 2), "4\n5\n6\n7");
        assert_eq!(fake.borrow().looks, 2);
    }

    #[test]
    fn asks_that_wait_are_one() {
        let mut one = ask(3);
        one.join(ask(-1));
        assert_eq!(
            (one.lines, one.keys.as_deref()),
            (2, Some(&b"keyskeys"[..]))
        );
        one.join(Ask {
            lines: i32::MAX,
            keys: None,
        });
        assert_eq!((one.lines, one.keys), (i32::MAX, None));
    }

    #[test]
    fn forgetting_leaves_it_first() {
        let mut h = history();
        let forget = b"\xff:scrollback 0\r\xff:scrollback 100\r\xffl";
        assert_eq!(h.forget(), forget);
        h.goes(ask(5), "$");
        assert_eq!(h.forget(), [LEAVE, forget].concat());
        assert_eq!(h.back, 0);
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
