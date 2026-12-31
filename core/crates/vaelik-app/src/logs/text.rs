//! The plain text of a recording, line by line with the moment each began,
//! for searching: escape sequences dropped, carriage returns, backspaces
//! and line edits applied to the line being written. What a full-screen
//! program draws (the alternate screen: vim, htop, less) is left out; it
//! is in the replay.
//!
//! A filter, not a terminal: it follows one line at a time. Output that
//! moves the cursor between rows outside the alternate screen comes out
//! approximate, which is enough to find it.

/// Longer lines are cut: a search shows lines, not pages.
const MAX_LINE: usize = 2000;
/// A sequence with more parameters than this is not a real one.
const MAX_PARAMS: usize = 64;

#[derive(Debug, Default)]
pub(crate) struct TextFilter {
    line: Vec<char>,
    /// The line as text when it ends, kept to write the next one into.
    text: String,
    col: usize,
    /// When the current line got its first character.
    since: Option<f64>,
    state: State,
    params: String,
    /// In the alternate screen: nothing is kept.
    alt: bool,
    /// Something took the whole screen, now or before.
    full: bool,
    /// It has just let go of it. Its next line is a goodbye: `[exited]`,
    /// `[screen is terminating]`, `[mosh is exiting.]`.
    leaving: bool,
    /// It has lines other than those goodbyes.
    has_text: bool,
    /// The same two of the shell that is on: a session has one for each
    /// connection, and the one after a Mosh that did not get through.
    shell_full: bool,
    shell_text: bool,
    /// One of the shells before it had text, and nothing in full screen.
    outside: bool,
}

#[derive(Debug, Default, PartialEq, Eq)]
enum State {
    #[default]
    Ground,
    Esc,
    /// ESC followed by an intermediate: one more character ends it.
    EscArg,
    Csi,
    /// OSC, DCS, SOS, PM, APC: until BEL or ESC.
    Text,
}

impl TextFilter {
    /// Whether all of it went by in full screen, as in tmux, GNU Screen or
    /// Mosh: there is no text of what was done. A session that never left
    /// them (`inside`) has none, however much is printed around it: by its
    /// login, or by a Mosh that could not say goodbye to its server. Not
    /// so if one of its shells was never in full screen: a tmux told not to
    /// use it leaves its text.
    pub(crate) fn full_screen(&self, inside: bool) -> bool {
        self.full && (!self.has_text || (inside && !self.outside && !self.shell_outside()))
    }

    fn shell_outside(&self) -> bool {
        self.shell_text && !self.shell_full
    }

    /// What comes next is another shell's.
    pub(crate) fn new_shell(&mut self) {
        self.outside |= self.shell_outside();
        self.shell_full = self.alt;
        self.shell_text = false;
    }

    /// In the alternate screen, as far as it has seen.
    pub(crate) fn alt(&self) -> bool {
        self.alt
    }

    /// It has text of its own.
    pub(crate) fn has_text(&self) -> bool {
        self.has_text
    }

    /// Takes output that arrived at `t`; each line it completes goes to
    /// `emit` with the moment it began.
    pub(crate) fn feed(&mut self, t: f64, text: &str, emit: &mut impl FnMut(f64, &str)) {
        let bytes = text.as_bytes();
        let mut i = 0;
        while i < bytes.len() {
            // Runs of printable ASCII, most of any output, in one go.
            if self.state == State::Ground && !self.alt {
                let run = bytes[i..]
                    .iter()
                    .take_while(|b| (0x20..0x7f).contains(*b))
                    .count();
                if run > 0 {
                    self.put_ascii(t, &bytes[i..i + run]);
                    i += run;
                    continue;
                }
            }
            let c = text[i..].chars().next().expect("a character starts here");
            i += c.len_utf8();
            match self.state {
                State::Ground => self.ground(t, c, emit),
                State::Esc => self.esc(c, t, emit),
                State::EscArg => self.state = State::Ground,
                State::Csi => self.csi(c, t, emit),
                State::Text => match c {
                    '\x07' => self.state = State::Ground,
                    '\x1b' => self.state = State::Esc,
                    _ => {}
                },
            }
        }
    }

    /// The last line, unfinished.
    pub(crate) fn finish(&mut self, emit: &mut impl FnMut(f64, &str)) {
        self.end_line(0.0, emit);
    }

    fn ground(&mut self, t: f64, c: char, emit: &mut impl FnMut(f64, &str)) {
        match c {
            '\x1b' => self.state = State::Esc,
            '\r' => self.col = 0,
            '\n' | '\x0b' | '\x0c' => self.end_line(t, emit),
            '\x08' => self.col = self.col.saturating_sub(1),
            '\t' => self.col = ((self.col / 8 + 1) * 8).min(MAX_LINE),
            c if (c as u32) < 0x20 || ('\u{7f}'..='\u{9f}').contains(&c) => {}
            c => self.put(t, c),
        }
    }

    fn esc(&mut self, c: char, t: f64, emit: &mut impl FnMut(f64, &str)) {
        self.state = State::Ground;
        match c {
            '[' => {
                self.params.clear();
                self.state = State::Csi;
            }
            ']' | 'P' | 'X' | '^' | '_' => self.state = State::Text,
            '(' | ')' | '*' | '+' | '-' | '.' | '/' | '#' | '%' | ' ' => {
                self.state = State::EscArg;
            }
            // Next line.
            'E' => self.end_line(t, emit),
            // A full reset.
            'c' => {
                self.end_line(t, emit);
                self.alt = false;
            }
            _ => {}
        }
    }

    fn csi(&mut self, c: char, t: f64, emit: &mut impl FnMut(f64, &str)) {
        match c {
            '\x30'..='\x3f' | '\x20'..='\x2f' => {
                if self.params.len() < MAX_PARAMS {
                    self.params.push(c);
                } else {
                    self.state = State::Ground;
                }
            }
            '\x40'..='\x7e' => {
                self.state = State::Ground;
                self.apply(c, t, emit);
            }
            // Not a sequence after all.
            _ => self.state = State::Ground,
        }
    }

    fn param(&self, i: usize, default: usize) -> usize {
        self.params
            .trim_start_matches(['?', '>', '<', '='])
            .split(';')
            .nth(i)
            .and_then(|p| p.parse().ok())
            .filter(|&n| n > 0)
            .unwrap_or(default)
    }

    fn apply(&mut self, finale: char, t: f64, emit: &mut impl FnMut(f64, &str)) {
        if self.alt && !matches!(finale, 'h' | 'l') {
            return;
        }
        let n = self.param(0, 1).min(MAX_LINE);
        match finale {
            // Erase in line: to the end, to the start, all of it.
            'K' => match self.param(0, 0) {
                0 => self.line.truncate(self.col),
                1 => {
                    let end = (self.col + 1).min(self.line.len());
                    self.line[..end].fill(' ');
                }
                _ => self.line.clear(),
            },
            'C' | 'a' => self.col = (self.col + n).min(MAX_LINE),
            'D' => self.col = self.col.saturating_sub(n),
            'G' | '`' => self.col = n - 1,
            // A position: only the column means anything on one line.
            'H' | 'f' => self.col = self.param(1, 1).min(MAX_LINE) - 1,
            'X' => {
                let end = (self.col + n).min(self.line.len());
                if self.col < end {
                    self.line[self.col..end].fill(' ');
                }
            }
            'P' => {
                if self.col < self.line.len() {
                    let end = (self.col + n).min(self.line.len());
                    self.line.drain(self.col..end);
                }
            }
            '@' => {
                if self.col < self.line.len() {
                    let room = MAX_LINE.saturating_sub(self.line.len()).min(n);
                    self.line
                        .splice(self.col..self.col, std::iter::repeat_n(' ', room));
                }
            }
            // Erase in display: below the cursor, or everything (`clear`).
            'J' => match self.param(0, 0) {
                0 => self.line.truncate(self.col),
                1 => {}
                _ => {
                    self.line.clear();
                    self.col = 0;
                    self.since = None;
                }
            },
            'h' | 'l' if self.params.starts_with('?') => {
                let alt = self
                    .params
                    .trim_start_matches('?')
                    .split(';')
                    .any(|p| matches!(p, "1049" | "1047" | "47"));
                if alt {
                    if finale == 'h' {
                        self.end_line(t, emit);
                        self.alt = true;
                        self.full = true;
                        self.shell_full = true;
                        self.leaving = false;
                    } else {
                        self.leaving |= self.alt;
                        self.alt = false;
                        self.line.clear();
                        self.col = 0;
                        self.since = None;
                    }
                }
            }
            _ => {}
        }
    }

    fn put_ascii(&mut self, t: f64, run: &[u8]) {
        if self.since.is_none() {
            self.since = Some(t);
        }
        if self.col > self.line.len() {
            self.line.resize(self.col.min(MAX_LINE), ' ');
        }
        for &b in run {
            if self.col >= MAX_LINE {
                break;
            }
            match self.line.get_mut(self.col) {
                Some(cell) => *cell = char::from(b),
                None => self.line.push(char::from(b)),
            }
            self.col += 1;
        }
    }

    fn put(&mut self, t: f64, c: char) {
        if self.alt || self.col >= MAX_LINE {
            return;
        }
        if self.since.is_none() {
            self.since = Some(t);
        }
        if self.col < self.line.len() {
            self.line[self.col] = c;
        } else {
            self.line.resize(self.col, ' ');
            self.line.push(c);
        }
        self.col += 1;
    }

    fn end_line(&mut self, t: f64, emit: &mut impl FnMut(f64, &str)) {
        self.text.clear();
        self.text.extend(self.line.iter());
        let text = self.text.trim_end();
        if !text.trim_start().is_empty() {
            emit(self.since.unwrap_or(t), text);
            if !std::mem::take(&mut self.leaving) {
                self.has_text = true;
                self.shell_text = true;
            }
        }
        self.line.clear();
        self.col = 0;
        self.since = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lines(chunks: &[(f64, &str)]) -> Vec<(f64, String)> {
        let mut f = TextFilter::default();
        let mut out = Vec::new();
        let mut emit = |t: f64, s: &str| out.push((t, s.to_owned()));
        for (t, text) in chunks {
            f.feed(*t, text, &mut emit);
        }
        f.finish(&mut emit);
        out
    }

    fn texts(chunks: &[(f64, &str)]) -> Vec<String> {
        lines(chunks).into_iter().map(|(_, s)| s).collect()
    }

    #[test]
    fn colors_and_titles_go_lines_keep_their_start() {
        let out = lines(&[
            (0.0, "\x1b]0;ops@web-1: ~\x07\x1b[32mops@web-1\x1b[0m:~$ "),
            (1.0, "ls\r\n"),
            (1.2, "\x1b[01;34mapp\x1b[0m  notes.txt\r\n"),
        ]);
        assert_eq!(
            out,
            [
                (0.0, "ops@web-1:~$ ls".into()),
                (1.2, "app  notes.txt".into())
            ]
        );
    }

    #[test]
    fn line_edits_apply_to_the_line() {
        // A progress bar redrawn with \r, a backspace, zsh erasing a
        // suggestion, a tab, and a cursor moved back to fix a typo.
        assert_eq!(
            texts(&[(
                0.0,
                "10%\r55%\r100% hecho\r\nlz\x08s -l\x1b[K\r\na\tb\r\nsudo nginx -y\x1b[1Dt\r\n"
            )]),
            ["100% hecho", "ls -l", "a       b", "sudo nginx -t"]
        );
        assert_eq!(
            texts(&[(0.0, "% ls\x1b[90mof\x1b[0m\x1b[2D\x1b[K\r\n")]),
            ["% ls"]
        );
        assert_eq!(texts(&[(0.0, "abcdef\x1b[3G\x1b[2P\r\n")]), ["abef"]);
    }

    #[test]
    fn full_screen_programs_are_left_out() {
        assert_eq!(
            texts(&[(
                0.0,
                "$ vim notas\r\n\x1b[?1049h\x1b[H\x1b[2Jsecreto en pantalla\r\n~\r\n\x1b[?1049l$ echo fin\r\nfin\r\n"
            )]),
            ["$ vim notas", "$ echo fin", "fin"]
        );
    }

    #[test]
    fn a_session_all_in_full_screen_is_told_apart() {
        let full = |inside: bool, text: &str| {
            let mut f = TextFilter::default();
            f.feed(0.0, text, &mut |_, _| {});
            f.finish(&mut |_, _| {});
            f.full_screen(inside)
        };
        // As each begins and ends.
        let tmux = "\x1b[?1049h\x1b[22;0;0t\x1b[H\x1b[2J$ ls\r\nnotas\r\n\x1b[?1049l\x1b[23;0;0t[exited]\r\n";
        assert!(full(true, tmux));
        // Closed with its tab, or cut and back.
        assert!(full(true, "\x1b[?1049h$ ls\r\n"));
        assert!(full(true, &tmux.repeat(2)));
        assert!(full(
            false,
            "\x1b[!p\x1b[?3;4l\x1b[?1049h$ ls\r\n\x1b[24;1H\r\n\x1b[?1049l[screen is terminating]\r\n"
        ));
        assert!(full(
            false,
            "\x1b[?1049h\x1b[?1h$ ls\r\n\x1b[?1049l\r\n[mosh is exiting.]\r\n"
        ));
        // What the login prints before tmux is not the session's, nor is
        // what it prints when the connection comes back.
        let login = format!("Mantenimiento el lunes\r\nHasta las 9\r\n{tmux}");
        assert!(full(true, &login));
        assert!(full(true, &login.repeat(2)));
        assert!(!full(false, &login));
        // A tmux told not to use the alternate screen.
        assert!(!full(true, "\x1b[H\x1b[2J$ ls\r\nnotas\r\n[exited]\r\n"));
        // An editor in a shell, and a program that is all there is.
        assert!(!full(
            false,
            "$ vim notas\r\n\x1b[?1049h~\r\n\x1b[?1049l$ exit\r\n"
        ));
        assert!(!full(false, "\x1b[?1049hhtop\x1b[?1049l$ ls\r\nnotas\r\n"));
        assert!(full(false, "\x1b[?1049hhtop\x1b[?1049l"));
        // Nothing, or no more than a prompt.
        assert!(!full(true, ""));
        assert!(!full(false, "$ "));
    }

    #[test]
    fn wide_and_combined_text_survives() {
        assert_eq!(texts(&[(0.0, "漢字 ñandú 😀\r\n")]), ["漢字 ñandú 😀"]);
    }

    #[test]
    fn sequences_split_between_chunks_still_go() {
        assert_eq!(
            texts(&[(0.0, "a\x1b["), (0.1, "31mb\x1b"), (0.2, "]0;t\x07c\r\n")]),
            ["abc"]
        );
    }
}
