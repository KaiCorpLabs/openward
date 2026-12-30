//! Counts what a piece of code allocates, for tests that say how much
//! memory something takes. A test binary turns it on for itself:
//!
//! ```ignore
//! #[global_allocator]
//! static ALLOCATOR: openward_measure::Counting = openward_measure::Counting;
//!
//! let (value, stats) = openward_measure::measure(|| work());
//! openward_measure::measured("RG-111", "the work, peak bytes", stats.peak);
//! ```
//!
//! Each thread has its own counters, so tests that run at once do not mix;
//! work handed to another thread is measured inside that thread. What C or
//! Zig allocate (SQLite, aws-lc, Ghostty) does not go through here.

use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::fmt::Display;
use std::hint::black_box;
use std::io::Write;

/// The system's allocator, counting what each thread asks it for.
pub struct Counting;

/// What some code allocated on its thread.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stats {
    /// Times it asked for memory; each reallocation is one more.
    pub allocations: u64,
    /// Bytes it asked for in all; a reallocation, for its whole new size.
    pub bytes: u64,
    /// Bytes it left allocated. Negative if it freed older ones.
    pub live: i64,
    /// The most bytes it had at once, over those there were when it began.
    /// A reallocation counts as made in place: if the system has to copy,
    /// both blocks are there for a moment.
    pub peak: u64,
}

#[derive(Clone, Copy)]
struct Counters {
    allocations: u64,
    bytes: u64,
    /// Signed: a thread may free what another one allocated.
    live: i64,
    peak: i64,
}

thread_local! {
    // Const and with nothing to drop: using it does not allocate, which
    // would come back here.
    static COUNTERS: Cell<Counters> = const {
        Cell::new(Counters { allocations: 0, bytes: 0, live: 0, peak: 0 })
    };
}

/// Notes a block of `old` bytes that is now one of `new`. It must not panic,
/// being inside the allocator: what a thread frees as it ends, with its
/// counters gone, is not counted, and the sums wrap.
fn note(old: usize, new: usize) {
    let _ = COUNTERS.try_with(|counters| {
        let mut now = counters.get();
        if new > 0 {
            now.allocations = now.allocations.wrapping_add(1);
            now.bytes = now.bytes.wrapping_add(new as u64);
        }
        now.live = now.live.wrapping_add(new as i64).wrapping_sub(old as i64);
        now.peak = now.peak.max(now.live);
        counters.set(now);
    });
}

// SAFETY: every call goes to `System`, which keeps the contract of
// `GlobalAlloc`, with the arguments as they came, and what it returns is
// returned as it is. `note` only touches numbers of this thread: it neither
// allocates nor panics.
#[allow(unsafe_code)]
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        // SAFETY: the caller promises a layout that is not empty.
        let block = unsafe { System.alloc(layout) };
        if !block.is_null() {
            note(0, layout.size());
        }
        block
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        // SAFETY: as in `alloc`.
        let block = unsafe { System.alloc_zeroed(layout) };
        if !block.is_null() {
            note(0, layout.size());
        }
        block
    }

    unsafe fn dealloc(&self, block: *mut u8, layout: Layout) {
        // SAFETY: the caller promises that `block` came from this allocator
        // with this layout, and all of its blocks are `System`'s.
        unsafe { System.dealloc(block, layout) };
        note(layout.size(), 0);
    }

    unsafe fn realloc(&self, block: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        // SAFETY: as in `dealloc`, and the caller promises a `new_size` that
        // is not zero and fits the layout's alignment.
        let moved = unsafe { System.realloc(block, layout, new_size) };
        // If it fails, the old block is still there.
        if !moved.is_null() {
            note(layout.size(), new_size);
        }
        moved
    }
}

/// Runs `work` and says what it allocated on this thread.
///
/// # Panics
///
/// If [`Counting`] is not the binary's allocator: all zeros would pass for
/// a good figure.
pub fn measure<T>(work: impl FnOnce() -> T) -> (T, Stats) {
    let unused = COUNTERS.get().allocations;
    drop(black_box(Box::new(0_u8)));
    let before = COUNTERS.get();
    assert_ne!(
        before.allocations, unused,
        "this binary needs `#[global_allocator] static ALLOCATOR: Counting`"
    );
    COUNTERS.set(Counters {
        peak: before.live,
        ..before
    });
    let value = work();
    let after = COUNTERS.get();
    // One measurement may be inside another.
    COUNTERS.set(Counters {
        peak: after.peak.max(before.peak),
        ..after
    });
    let stats = Stats {
        allocations: after.allocations.wrapping_sub(before.allocations),
        bytes: after.bytes.wrapping_sub(before.bytes),
        live: after.live.wrapping_sub(before.live),
        peak: after.peak.wrapping_sub(before.live) as u64,
    };
    (value, stats)
}

/// Says a figure as `measured: <id> <what> <n>`, `id` being the finding it
/// is for, so that the run's log has it: of a test that passes, what
/// `println` writes is not shown.
pub fn measured(id: &str, what: &str, n: impl Display) {
    // In one piece: other tests write at the same time.
    let line = format!("measured: {id} {what} {n}\n");
    let _ = std::io::stderr().write_all(line.as_bytes());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[global_allocator]
    static ALLOCATOR: Counting = Counting;

    const MIB: usize = 1024 * 1024;

    fn use_a_mebibyte() {
        drop(black_box(vec![0_u8; MIB]));
    }

    const A_MEBIBYTE: Stats = Stats {
        allocations: 1,
        bytes: MIB as u64,
        live: 0,
        peak: MIB as u64,
    };

    #[test]
    fn what_is_allocated_counts_until_it_is_freed() {
        assert_eq!(measure(use_a_mebibyte).1, A_MEBIBYTE);

        let (kept, stats) = measure(|| black_box(vec![0_u8; MIB]));
        assert_eq!(stats.live, MIB as i64);
        let ((), stats) = measure(|| drop(kept));
        assert_eq!(
            stats,
            Stats {
                allocations: 0,
                bytes: 0,
                live: -(MIB as i64),
                peak: 0,
            }
        );
    }

    #[test]
    fn a_measurement_inside_another_leaves_its_peak() {
        let (inner, outer) = measure(|| {
            use_a_mebibyte();
            measure(|| ()).1
        });
        assert_eq!(inner.peak, 0);
        assert_eq!(outer.peak, MIB as u64);
    }

    #[test]
    fn what_another_thread_allocates_is_its_own() {
        let (theirs, mine) = measure(|| {
            std::thread::spawn(|| measure(use_a_mebibyte).1)
                .join()
                .unwrap()
        });
        assert_eq!(theirs, A_MEBIBYTE);
        // Starting a thread takes a little.
        assert!(mine.bytes < MIB as u64, "{mine:?}");
        assert!(mine.peak < MIB as u64, "{mine:?}");
    }

    #[test]
    fn a_reallocation_changes_the_size_of_the_block() {
        let (kept, stats) = measure(|| {
            let mut block = black_box(Vec::<u8>::with_capacity(MIB));
            block.reserve_exact(4 * MIB);
            let mut block = black_box(block);
            block.shrink_to(2 * MIB);
            black_box(block)
        });
        assert_eq!(kept.capacity(), 2 * MIB);
        assert_eq!(
            stats,
            Stats {
                allocations: 3,
                bytes: 7 * MIB as u64,
                live: 2 * MIB as i64,
                peak: 4 * MIB as u64,
            }
        );
    }
}
