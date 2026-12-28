//! What a recording says when it goes on after leaving some output out: how
//! the terminal is now. Without it, a pause that began in vim and ended out
//! of it would leave the rest in the alternate screen, with no text to
//! search and drawn out of place.

use std::fmt::Write as _;

use openward_ghostty::ScreenState;

/// Why some output is not in the recording.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Gap {
    /// It was paused: nothing of what came out in the meantime is kept,
    /// not even what of it is still on screen.
    Paused,
    /// It came faster than it could be written.
    Omitted,
}

pub(super) struct Resync {
    pub(super) now: ScreenState,
    /// The rows on screen when the pause began, that the recording has.
    pub(super) kept: Option<Vec<String>>,
    /// What draws the screen and leaves it as it is, if it can be told.
    pub(super) drawn: Option<Vec<u8>>,
}

impl Resync {
    /// The output that takes whoever plays the recording from where it was
    /// left (`in_alt`: in the alternate screen) to how the terminal is.
    ///
    /// After a pause, what changed on screen goes blank: it came out while
    /// nothing was kept, and may be why it was paused.
    ///
    /// Without `draw`, not what is on screen: for the text to search, that
    /// goes by lines, and has most of it from when it came out.
    pub(super) fn output(&self, in_alt: bool, draw: bool) -> String {
        let now = &self.now;
        let same = |kept: &&Vec<String>| kept.len() == now.rows.len();
        let kept = self
            .kept
            .as_ref()
            .filter(|_| self.drawn.is_none() && in_alt == now.alt)
            .filter(same);
        // Out of the sequence it may have been cut in, of a link and of a
        // frame to be shown whole.
        let mut out = String::from("\x18\x1b\\\x1b]8;;\x1b\\\x1b[?2026l");
        if in_alt && !now.alt {
            out.push_str("\x1b[?1049l");
        }
        // Without the modes, the margins and the colors it had.
        out.push_str("\x1b[!p");
        match kept {
            Some(kept) if now.alt => {
                for (i, (was, is)) in kept.iter().zip(&now.rows).enumerate() {
                    if was != is {
                        let _ = write!(out, "\x1b[{};1H\x1b[2K", i + 1);
                    }
                }
            }
            Some(kept) if *kept == now.rows => {}
            _ if now.alt => {
                if !in_alt {
                    out.push_str("\x1b[?1049h");
                }
                out.push_str("\x1b[2J");
            }
            // Up to the history, to go on from a blank screen.
            _ => {
                let _ = write!(out, "\x1b[{};1H", now.rows.len());
                out.extend(std::iter::repeat_n('\n', now.rows.len()));
            }
        }
        let drawn = self.drawn.as_ref().filter(|_| draw);
        let rest = drawn.unwrap_or(&now.pen);
        out.push_str(&String::from_utf8_lossy(rest));
        out
    }
}
