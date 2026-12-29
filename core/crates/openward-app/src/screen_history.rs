//! What scrolled away in a local shell that GNU Screen keeps: Screen has it,
//! not the terminal, and shows it in its copy mode.
//!
//! All goes in with what is typed, after Screen's command key: in the
//! configuration of [`LocalServer`] that is a byte no UTF-8 text has, so it
//! works whatever runs inside and nobody types it. Nothing is installed in
//! the session, which may come from an earlier OpenWard.

use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex, Weak};
use std::thread;
use std::time::{Duration, Instant};

use crate::local_sessions::LocalServer;
use crate::lock;
use crate::terminal::{Between, Io};

/// Enters the copy mode. In it, [`UP`] and [`DOWN`] go a line each way and
/// [`TOP`] as far as there is.
const COPY: &[u8] = b"\xff[";
const UP: u8 = 0x19;
const DOWN: u8 = 0x05;
const TOP: u8 = b'g';

/// Leaves the copy mode, and draws the screen again: a notice of it stays
/// over the last line otherwise.
const LEAVE: &[u8] = b"\x1b\xffl";

/// How long what is in the foreground is taken to be the same, if nothing
/// is typed.
const SAME: Duration = Duration::from_secs(2);

/// Programs of the whole screen that move with the arrow keys and may not
/// use the mouse: the wheel is those keys for them, as without Screen. Any
/// other (a shell, `ssh`, a build) gets no keys it did not ask for, and the
/// wheel goes through the history. The names are cut at 15, as Linux's.
const WHOLE_SCREEN: &[&str] = &[
    "alpine",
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

/// Lines to go, up if positive.
struct Ask {
    lines: i32,
    /// The keys they are for a program of the whole screen; none when it is
    /// the history that is wanted, whatever runs.
    keys: Option<Vec<u8>>,
}

pub(crate) struct ScreenHistory {
    asks: Sender<Ask>,
    /// Lines back from the live screen, which is not on view past 0: Screen
    /// is in its copy mode, and takes for itself all that is typed.
    back: u32,
    /// The most there can be.
    size: u32,
    /// Whether a program of the whole screen was in the foreground, and when.
    program: Option<(Instant, bool)>,
}

impl ScreenHistory {
    /// `io` is where it will be: the way in to Screen's client.
    pub(crate) fn start(
        server: Arc<LocalServer>,
        size: usize,
        io: Weak<Mutex<Io>>,
    ) -> std::io::Result<Self> {
        let (asks, asked) = channel();
        // Looking at what runs takes as long as a process: not in the UI's.
        thread::Builder::new()
            .name("openward-screen-wheel".into())
            .spawn(move || run(&asked, &server, &io))?;
        Ok(Self {
            asks,
            back: 0,
            size: size.clamp(1, 1 << 24) as u32,
            program: None,
        })
    }

    pub(crate) fn scroll(&self, lines: i32, keys: Option<Vec<u8>>) {
        let _ = self.asks.send(Ask { lines, keys });
    }

    /// What goes to the program: back to the live screen first.
    pub(crate) fn typed(&mut self, mut bytes: Vec<u8>) -> Vec<u8> {
        self.program = None;
        if self.back > 0 {
            self.back = 0;
            bytes.splice(0..0, LEAVE.iter().copied());
        }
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

    fn goes(&mut self, ask: Ask) -> Vec<u8> {
        if let (0, Some((_, true)), Some(keys)) = (self.back, self.program, ask.keys) {
            return keys;
        }
        let lines = ask.lines.unsigned_abs();
        if ask.lines > 0 {
            let enter = if self.back == 0 { COPY } else { b"" };
            let all = lines >= self.size;
            self.back = self.back.saturating_add(lines).min(self.size);
            let up = if all {
                vec![TOP]
            } else {
                vec![UP; lines as usize]
            };
            [enter, &up].concat()
        } else if lines < self.back {
            self.back -= lines;
            vec![DOWN; lines as usize]
        } else {
            self.typed(Vec::new())
        }
    }
}

fn run(asked: &Receiver<Ask>, server: &LocalServer, io: &Weak<Mutex<Io>>) {
    for ask in asked {
        let Some(io) = io.upgrade() else { return };
        let look = match &*lock(&io) {
            Io::Pty {
                between: Between::Screen(h),
                ..
            } => {
                let known = h.program.is_some_and(|(at, _)| at.elapsed() < SAME);
                h.back == 0 && ask.keys.is_some() && !known
            }
            _ => return,
        };
        let found = look.then(|| server.foreground().iter().any(|p| whole_screen(p)));
        let Io::Pty {
            input,
            between: Between::Screen(h),
            ..
        } = &mut *lock(&io)
        else {
            return;
        };
        if let Some(found) = found {
            h.program = Some((Instant::now(), found));
        }
        input.send(h.goes(ask));
    }
}

fn whole_screen(program: &str) -> bool {
    let name = program.rsplit('/').next().unwrap_or(program);
    WHOLE_SCREEN.contains(&name)
}

/// What is in the foreground of the shell that the process `server` runs,
/// from what `ps` says of each process: its id, its parent's, its group's,
/// its terminal's foreground group, and its program.
pub(crate) fn foreground(ps: &str, server: &str) -> Vec<String> {
    let all: Vec<_> = ps
        .lines()
        .filter_map(|line| {
            let mut rest = line;
            let mut next = || {
                let (word, after) = rest.trim_start().split_once(' ')?;
                rest = after;
                Some(word)
            };
            let (_, parent, group, front) = (next()?, next()?, next()?, next()?);
            Some((parent, group, front, rest.trim()))
        })
        .collect();
    // Screen gives the terminal to the shell, and not to itself.
    let front = all
        .iter()
        .find(|(parent, _, front, _)| *parent == server && !matches!(*front, "0" | "-1"))
        .map(|(_, _, front, _)| *front);
    all.iter()
        .filter(|(_, group, _, _)| Some(*group) == front)
        .map(|(_, _, _, program)| (*program).to_owned())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn history(size: u32) -> ScreenHistory {
        ScreenHistory {
            asks: channel().0,
            back: 0,
            size,
            program: None,
        }
    }

    fn ask(lines: i32) -> Ask {
        Ask {
            lines,
            keys: Some(b"keys".to_vec()),
        }
    }

    #[test]
    fn the_wheel_goes_through_the_history_and_comes_back() {
        let mut h = history(100);
        // Nothing below the live screen.
        assert!(h.goes(ask(-3)).is_empty());
        assert_eq!(h.goes(ask(2)), b"\xff[\x19\x19");
        assert_eq!(h.goes(ask(1)), b"\x19");
        assert_eq!(h.goes(ask(-1)), b"\x05");
        assert_eq!(h.goes(ask(-2)), LEAVE);
        assert!(h.goes(ask(-1)).is_empty());
        // As far as there is, and what comes after is no farther.
        assert_eq!(h.goes(ask(1 << 30)), b"\xff[g");
        h.goes(ask(50));
        assert_eq!(h.goes(ask(-100)), LEAVE);
    }

    #[test]
    fn what_is_typed_goes_to_the_program() {
        let mut h = history(100);
        assert_eq!(h.typed(b"ls".to_vec()), b"ls");
        h.goes(ask(5));
        assert_eq!(h.typed(b"ls".to_vec()), b"\x1b\xfflls");
        assert_eq!(h.typed(b"ls".to_vec()), b"ls");
    }

    #[test]
    fn a_program_of_the_whole_screen_gets_its_keys() {
        let mut h = history(100);
        h.program = Some((Instant::now(), true));
        assert_eq!(h.goes(ask(5)), b"keys");
        // The history is asked for by name: until it is left, the wheel is
        // for it.
        assert_eq!(
            h.goes(Ask {
                lines: 1,
                keys: None
            }),
            b"\xff[\x19"
        );
        assert_eq!(h.goes(ask(1)), b"\x19");
    }

    #[test]
    fn forgetting_leaves_it_first() {
        let mut h = history(100);
        let forget = b"\xff:scrollback 0\r\xff:scrollback 100\r\xffl";
        assert_eq!(h.forget(), forget);
        h.goes(ask(5));
        assert_eq!(h.forget(), [LEAVE, forget].concat());
        assert!(h.goes(ask(-1)).is_empty());
    }

    #[test]
    fn the_foreground_is_that_of_the_shell_inside() {
        // Screen's server (10) with a shell (11) that runs `man`, another
        // terminal with a shell alone, and the client that shows the first.
        let ps = "    1     0     1    -1 /sbin/launchd
   10     1    10    -1 SCREEN
   11    10    11    12 -/bin/zsh
   12    11    12    12 man
   13    12    12    12 /usr/bin/less
   14    11    14    12 sleep
   20     1    20    20 /bin/bash
   30    29    30    30 screen
";
        assert_eq!(foreground(ps, "10"), ["man", "/usr/bin/less"]);
        assert_eq!(foreground(ps, "99"), Vec::<String>::new());
        assert!(whole_screen("man") && whole_screen("/usr/bin/less"));
        for other in ["-/bin/zsh", "bash", "ssh", "tmux: client", "SCREEN", ""] {
            assert!(!whole_screen(other), "{other}");
        }
        assert!(WHOLE_SCREEN.iter().all(|p| p.len() <= 15));
    }
}
