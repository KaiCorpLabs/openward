//! What another terminal needs to go on from here with the same output,
//! when it missed some of what led to it: a recording that was paused, or
//! that could not keep up.

use super::format::Formatter;
use super::{GhosttyEngine, ok, sized};
use crate::sys;

/// `ghostty_mode_new(n, true)`: an ANSI mode, without the `?`.
const ANSI: sys::GhosttyMode = 1 << 15;

/// The modes that change how output is drawn. Those of the mouse and the
/// keyboard are nothing to whoever only draws it.
const DRAWING_MODES: [(sys::GhosttyMode, &str); 8] = [
    // Insert, and a line feed that is a new line.
    (4 | ANSI, "4"),
    (20 | ANSI, "20"),
    // Reverse video, wrapping forward and back, the cursor on view.
    (5, "?5"),
    (7, "?7"),
    (45, "?45"),
    (25, "?25"),
    // Side margins, and positions that count from them.
    (69, "?69"),
    (6, "?6"),
];

/// How the screen a program writes on is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScreenState {
    /// It is the alternate one (vim, less, tmux).
    pub alt: bool,
    /// The text of each row, trailing blanks trimmed.
    pub rows: Vec<String>,
    /// What gives its colors, modes, margins, cursor and pen to a terminal
    /// of this size, on the same screen, after a soft reset. It tells
    /// nothing of what is written on it.
    pub pen: Vec<u8>,
}

impl GhosttyEngine {
    /// The output so far does not end in the middle of a sequence or of a
    /// character.
    pub fn at_ground(&self) -> bool {
        let mut ground = false;
        // SAFETY: valid terminal; the output type is bool.
        let known = unsafe { self.get_raw(sys::GHOSTTY_TERMINAL_DATA_VT_GROUND, &mut ground) };
        known != sys::GHOSTTY_SUCCESS || ground
    }

    /// Takes output up to the end of the sequence or character it is in the
    /// middle of, and says how many bytes that was: none at ground.
    pub fn feed_to_ground(&mut self, bytes: &[u8]) -> usize {
        if bytes.is_empty() || self.at_ground() {
            return 0;
        }
        let mut stop = sized(|s: &mut sys::GhosttyTerminalWriteStop, n| s.size = n);
        // SAFETY: valid terminal and buffer, correctly sized out-struct.
        let result = unsafe {
            sys::ghostty_terminal_vt_write_until(
                self.term,
                bytes.as_ptr(),
                bytes.len(),
                sys::GHOSTTY_TERMINAL_BOUNDARY_GROUND,
                &mut stop,
            )
        };
        // No value: it took them all, and is still in the middle.
        if result != sys::GHOSTTY_NO_VALUE {
            ok(result, "write until ground");
        }
        // It may have been what changes the grid.
        self.sync_size();
        stop.consumed.min(bytes.len())
    }

    pub fn screen_state(&self) -> ScreenState {
        let rows = match Formatter::new(self.term) {
            None => Vec::new(),
            Some(f) => (0..self.size.rows)
                .map(|row| {
                    self.live_row(row)
                        .and_then(|cells| f.text(&cells, false))
                        .map(|text| String::from_utf8_lossy(&text).into_owned())
                        .unwrap_or_default()
                })
                .collect(),
        };
        ScreenState {
            alt: self.input_modes().alt_screen,
            rows,
            pen: self.pen(false),
        }
    }

    /// Something is written on its screen, or in what may come back to it:
    /// the history above, and the screen under the alternate one.
    pub fn has_text(&self) -> bool {
        let state = self.screen_state();
        state.alt || self.history_rows() > 0 || state.rows.iter().any(|row| !row.is_empty())
    }

    /// The sequences that write what is on the live screen on a blank one
    /// of its size, each row at its place, and leave it as this one is.
    pub fn drawn(&self) -> Vec<u8> {
        let Some(f) = Formatter::new(self.term) else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for row in 0..self.size.rows {
            let drawn = self
                .live_row(row)
                .and_then(|cells| f.vt(&cells, sys::GHOSTTY_FORMATTER_EXTRAS_NONE))
                .unwrap_or_default();
            if !drawn.is_empty() {
                out.extend_from_slice(format!("\x1b[0m\x1b[{};1H", row + 1).as_bytes());
                out.extend_from_slice(&drawn);
            }
        }
        // No link left open.
        out.extend_from_slice(b"\x1b]8;;\x1b\\\x1b[0m");
        out.extend(self.pen(true));
        out
    }

    /// The cells of a row of the live screen, whatever is on view.
    fn live_row(&self, row: u16) -> Option<sys::GhosttySelection> {
        self.live_cells(row, 0, self.size.cols.saturating_sub(1))
    }

    fn live_cells(&self, row: u16, from: u16, to: u16) -> Option<sys::GhosttySelection> {
        let at = |col| self.grid_ref_in(sys::GHOSTTY_POINT_TAG_ACTIVE, col, row);
        Some(sys::GhosttySelection {
            start: at(from)?,
            end: at(to)?,
            rectangle: false,
        })
    }

    /// Its colors, modes, margins, cursor and pen. A cursor about to wrap
    /// needs a character under it: with `text`, the one that is there.
    fn pen(&self, text: bool) -> Vec<u8> {
        let mut out = Vec::new();
        let set = self.colors_set();
        // What the login set, that a soft reset takes away.
        for (i, [r, g, b]) in set.palette {
            let color = format!("\x1b]4;{i};rgb:{r:02x}/{g:02x}/{b:02x}\x1b\\");
            out.extend_from_slice(color.as_bytes());
        }
        // The text's, the background's and the cursor's, that it leaves.
        for (n, color) in [(10, set.foreground), (11, set.background), (12, set.cursor)] {
            let color = match color {
                Some([r, g, b]) => format!("\x1b]{n};rgb:{r:02x}/{g:02x}/{b:02x}\x1b\\"),
                None => format!("\x1b]1{n}\x1b\\"),
            };
            out.extend_from_slice(color.as_bytes());
        }
        for (mode, name) in DRAWING_MODES {
            let set = if self.mode(mode) { 'h' } else { 'l' };
            out.extend_from_slice(format!("\x1b[{name}{set}").as_bytes());
        }
        // The formatter always writes some cell before the state it is
        // asked for: with one alone, what each extra adds is what comes
        // after what it wrote without it.
        const MODES: u32 = sys::GHOSTTY_FORMATTER_EXTRA_MODES;
        const MARGINS: u32 = MODES | sys::GHOSTTY_FORMATTER_EXTRA_SCROLLING_REGION;
        const CURSOR: u32 = MARGINS | sys::GHOSTTY_FORMATTER_EXTRA_CURSOR;
        const STYLE: u32 = MARGINS
            | sys::GHOSTTY_FORMATTER_EXTRA_STYLE
            | sys::GHOSTTY_FORMATTER_EXTRA_PROTECTION
            | sys::GHOSTTY_FORMATTER_EXTRA_CHARSETS;
        let formatter = Formatter::new(self.term);
        let after = |extras: u32, before: u32| -> Vec<u8> {
            let cell = self.live_cells(0, 0, 0);
            let (Some(f), Some(cell)) = (&formatter, cell) else {
                return Vec::new();
            };
            let (Some(with), Some(without)) = (f.vt(&cell, extras), f.vt(&cell, before)) else {
                return Vec::new();
            };
            with.strip_prefix(&without[..])
                .map(<[u8]>::to_vec)
                .unwrap_or_default()
        };
        // Margins send the cursor home, and it counts from them in origin
        // mode: they go before it.
        out.extend(after(MARGINS, MODES));
        // Its position and, when it is about to wrap, the cell under it.
        let cursor = after(CURSOR, MARGINS);
        let position = cursor
            .iter()
            .position(|&b| b == b'H')
            .map_or(cursor.len(), |i| i + 1);
        if text || position == cursor.len() {
            out.extend(cursor);
        } else {
            // A space in the last column. That of a wide character is the
            // one after its own.
            out.extend(&cursor[..position]);
            out.extend_from_slice(b"\x1b[C ");
        }
        out.extend(after(STYLE, MARGINS));
        out
    }
}

#[cfg(test)]
mod tests {
    use openward_term::{Size, TermEngine};

    use super::*;

    fn engine() -> GhosttyEngine {
        GhosttyEngine::new(Size::new(20, 6), 1000)
    }

    /// Another terminal, as a player leaves it before the state is given.
    fn other(like: &GhosttyEngine, drawn: bool) -> GhosttyEngine {
        let state = like.screen_state();
        let mut e = GhosttyEngine::new(like.size(), 1000);
        if state.alt {
            e.feed(b"\x1b[?1049h");
        }
        e.feed(b"\x1b[!p");
        e.feed(&if drawn { like.drawn() } else { state.pen });
        e
    }

    #[test]
    fn the_pen_goes_on_where_it_was_and_says_nothing_of_the_text() {
        let mut live = engine();
        live.feed(b"\x1b[?1049h\x1b[2;5r\x1b[31msecreto\x1b[3;4H\x1b(0");
        let state = live.screen_state();
        assert!(state.alt);
        assert_eq!(state.rows.len(), 6);
        let pen = String::from_utf8(state.pen).unwrap();
        for text in ["secreto", "s", "e", "c"] {
            assert!(!pen.contains(text), "{pen:?}");
        }
        let mut copy = other(&live, false);
        for e in [&mut live, &mut copy] {
            // A line in the set of lines, then the end of the margins.
            e.feed(b"q\x1b(Bx\x1b[5;1Habajo\nsigue");
        }
        assert_eq!(copy.cursor_cell(), live.cursor_cell());
        let row = |e: &mut GhosttyEngine, n: usize| {
            e.screen_text()
                .lines()
                .nth(n)
                .unwrap_or_default()
                .to_owned()
        };
        assert_eq!(row(&mut copy, 1), "   ─x", "the margins scrolled it up");
        assert_eq!(row(&mut live, 3), row(&mut copy, 3));
        assert_eq!(row(&mut live, 4), row(&mut copy, 4));
    }

    #[test]
    fn a_line_about_to_wrap_wraps_without_telling_its_last_character() {
        let mut live = engine();
        live.feed(b"\x1b[2;1H0123456789012345678Z");
        let state = live.screen_state();
        let pen = String::from_utf8(state.pen).unwrap();
        assert!(!pen.contains('Z'), "{pen:?}");
        let mut copy = other(&live, false);
        for e in [&mut live, &mut copy] {
            e.feed(b"sigue");
        }
        assert_eq!(live.cursor_cell(), Some((2, 5)));
        assert_eq!(copy.cursor_cell(), Some((2, 5)));
        // A wide one, that has two columns.
        let mut live = engine();
        live.feed("\x1b[2;1H012345678901234567界".as_bytes());
        let mut copy = other(&live, false);
        assert!(!copy.screen_text().contains('界'));
        for e in [&mut live, &mut copy] {
            e.feed(b"sigue");
        }
        assert_eq!(live.cursor_cell(), Some((2, 5)));
        assert_eq!(copy.cursor_cell(), Some((2, 5)));
    }

    #[test]
    fn the_colors_a_program_set_go_with_the_pen() {
        let mut live = engine();
        live.feed(b"\x1b]4;1;rgb:12/34/56\x1b\\\x1b]4;200;#abcdef\x07");
        let set = live.colors_set();
        assert_eq!(set.palette.len(), 2);
        let copy = other(&live, false);
        assert_eq!(copy.colors_set(), set);
        assert!(engine().colors_set().palette.is_empty());
        // Those a soft reset leaves, and one that is not set any more.
        live.feed(b"\x1b]10;#112233\x07\x1b]11;#445566\x07\x1b]12;#778899\x07");
        let set = live.colors_set();
        assert_eq!(set.background, Some([0x44, 0x55, 0x66]));
        let mut copy = other(&live, false);
        assert_eq!(copy.colors_set(), set);
        live.feed(b"\x1b]111\x07\x1b]104\x07");
        copy.feed(b"\x1b[!p");
        copy.feed(&live.screen_state().pen);
        let set = live.colors_set();
        assert!(set.background.is_none() && set.palette.is_empty());
        assert_eq!(copy.colors_set(), set);
    }

    #[test]
    fn it_knows_whether_there_is_anything_that_could_be_seen() {
        let mut live = engine();
        assert!(!live.has_text());
        live.feed(b"\x1b[31m\r\n\x1b[2;2H");
        assert!(!live.has_text(), "nothing is written");
        live.feed(b"uno");
        assert!(live.has_text());
        live.feed(b"\x1b[?1049h");
        assert!(live.has_text(), "under this screen");
        // Above it: a taller window brings it back.
        let mut live = engine();
        live.feed(b"uno\r\n\n\n\n\n\n\n\n");
        assert!(live.screen_state().rows.iter().all(String::is_empty));
        assert!(live.has_text());
    }

    #[test]
    fn positions_count_from_the_margins_in_origin_mode() {
        let mut live = engine();
        live.feed(b"\x1b[3;5r\x1b[?6h\x1b[2;4H");
        let mut copy = other(&live, false);
        assert_eq!(live.cursor_cell(), Some((3, 3)));
        assert_eq!(copy.cursor_cell(), Some((3, 3)));
        for e in [&mut live, &mut copy] {
            e.feed(b"\x1b[1;1Hx");
        }
        assert_eq!(copy.screen_text(), live.screen_text());
    }

    #[test]
    fn what_is_drawn_is_the_same_screen() {
        let mut live = engine();
        live.feed("uno\r\n\r\n\x1b[1;32m  dos\x1b[0m  é界\r\n".as_bytes());
        // A full row, that wraps, and a background to the end of its row.
        live.feed(b"abcdefghijklmnopqrstuvw\r\n\x1b[44mazul\x1b[K\x1b[0m");
        let mut copy = other(&live, true);
        assert_eq!(copy.screen_text(), live.screen_text());
        assert_eq!(copy.cursor_cell(), live.cursor_cell());
        assert_eq!(copy.screen_state(), live.screen_state());
        // About to wrap, with its last character in place.
        live.feed("\x1b[5;1H\x1b[33m01234567890123456789".as_bytes());
        let mut copy = other(&live, true);
        assert_eq!(copy.screen_text(), live.screen_text());
        for e in [&mut live, &mut copy] {
            e.feed(b"sigue");
        }
        assert_eq!(copy.screen_text(), live.screen_text());
        // Whatever is on view: the history is not the screen.
        for _ in 0..8 {
            live.feed(b"\r\nmas");
        }
        let at_the_end = live.drawn();
        live.scroll_display(4);
        assert_eq!(live.drawn(), at_the_end);
    }

    #[test]
    fn it_knows_when_a_sequence_is_cut_in_two() {
        let mut live = engine();
        assert!(live.at_ground());
        for cut in [&b"\x1b[3"[..], b"\x1b]0;tit", "é".as_bytes().split_at(1).0] {
            live.feed(cut);
            assert!(!live.at_ground(), "{cut:?}");
            live.feed(b"\x18\x1b\\");
            assert!(live.at_ground(), "{cut:?}");
        }
        assert_eq!(live.feed_to_ground(b"hola"), 0, "nothing was cut");
        live.feed(b"\x1b[3");
        assert_eq!(live.feed_to_ground(b"1mrojo"), 2);
        assert!(live.at_ground());
        live.feed(b"\x1b]0;tit");
        assert_eq!(live.feed_to_ground(b"ulo"), 3);
        assert!(!live.at_ground(), "it goes on");
        assert_eq!(live.feed_to_ground(b"\x07x"), 1);
        assert_eq!(live.title().as_deref(), Some("titulo"));
    }
}
