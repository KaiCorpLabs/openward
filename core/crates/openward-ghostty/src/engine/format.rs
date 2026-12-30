//! What is in some cells of the terminal, as text or as the sequences that
//! draw it (libghostty-vt's formatter).

use std::ffi::c_void;
use std::ptr;

use super::ok;
use crate::sys;

#[cfg(test)]
thread_local! {
    /// Times that some cells were asked for as text, in this thread.
    pub(super) static PASSES: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

pub(super) struct Formatter(sys::GhosttyFormatter);

impl Drop for Formatter {
    fn drop(&mut self) {
        // SAFETY: allocated by `ghostty_formatter_terminal_new`, freed once.
        unsafe { sys::ghostty_formatter_free(self.0) };
    }
}

impl Formatter {
    /// For the screen `term` is on. It must not outlive it, nor be used
    /// after it changes.
    pub(super) fn new(term: sys::GhosttyTerminal) -> Option<Self> {
        let mut formatter: sys::GhosttyFormatter = ptr::null_mut();
        // SAFETY: valid terminal; out-pointer to receive the handle.
        let made =
            unsafe { sys::ghostty_formatter_terminal_new(ptr::null(), &mut formatter, term) };
        (made == sys::GHOSTTY_SUCCESS).then_some(Self(formatter))
    }

    /// Plain text, trailing blanks trimmed; with `unwrap`, the rows of one
    /// line run together.
    pub(super) fn text(&self, cells: &sys::GhosttySelection, unwrap: bool) -> Option<Vec<u8>> {
        self.format(
            sys::GHOSTTY_FORMATTER_FORMAT_PLAIN,
            cells,
            unwrap,
            sys::GHOSTTY_FORMATTER_EXTRAS_NONE,
        )
    }

    /// The sequences that draw the cells, row by row as they are, and then
    /// those of `extras` (`GHOSTTY_FORMATTER_EXTRA_*`).
    pub(super) fn vt(
        &self,
        cells: &sys::GhosttySelection,
        extras: sys::GhosttyFormatterExtras,
    ) -> Option<Vec<u8>> {
        self.format(sys::GHOSTTY_FORMATTER_FORMAT_VT, cells, false, extras)
    }

    fn format(
        &self,
        emit: sys::GhosttyFormatterFormat,
        cells: &sys::GhosttySelection,
        unwrap: bool,
        extras: sys::GhosttyFormatterExtras,
    ) -> Option<Vec<u8>> {
        let trim = true;
        // SAFETY: each value is of its option's documented type.
        unsafe {
            self.set(sys::GHOSTTY_FORMATTER_OPT_EMIT, &emit);
            self.set(sys::GHOSTTY_FORMATTER_OPT_UNWRAP, &unwrap);
            self.set(sys::GHOSTTY_FORMATTER_OPT_TRIM, &trim);
            self.set(sys::GHOSTTY_FORMATTER_OPT_SELECTION, cells);
            self.set(sys::GHOSTTY_FORMATTER_OPT_EXTRAS, &extras);
        }
        #[cfg(test)]
        PASSES.set(PASSES.get() + 1);
        let mut len = 0usize;
        // SAFETY: valid formatter; a NULL buffer asks for the required length.
        let first =
            unsafe { sys::ghostty_formatter_format_buf(self.0, ptr::null_mut(), 0, &mut len) };
        if first == sys::GHOSTTY_SUCCESS && len == 0 {
            return Some(Vec::new());
        }
        if first != sys::GHOSTTY_OUT_OF_SPACE && first != sys::GHOSTTY_SUCCESS {
            return None;
        }
        let mut buf = vec![0u8; len];
        let mut written = 0usize;
        #[cfg(test)]
        PASSES.set(PASSES.get() + 1);
        // SAFETY: the buffer holds `len` bytes.
        let second = unsafe {
            sys::ghostty_formatter_format_buf(self.0, buf.as_mut_ptr(), buf.len(), &mut written)
        };
        if second != sys::GHOSTTY_SUCCESS {
            return None;
        }
        buf.truncate(written);
        Some(buf)
    }

    /// # Safety
    /// `T` is the type `option` documents.
    unsafe fn set<T>(&self, option: sys::GhosttyFormatterOption, value: &T) {
        // SAFETY: as the caller promises; the formatter copies the value.
        ok(
            unsafe {
                sys::ghostty_formatter_set(self.0, option, (value as *const T).cast::<c_void>())
            },
            "formatter option",
        );
    }
}
