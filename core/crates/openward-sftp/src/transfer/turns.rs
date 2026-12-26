//! Which job goes next, and what the others wait for.
//!
//! [`PER_LINK`] run at once over one connection, and [`PARALLEL`] in all:
//! one slow server does not hold what goes to the others. The connections
//! take turns, so that neither does one with a long queue. A copy that
//! someone waits for ([`Request::interactive`](super::Request)) starts at
//! once, whatever is running.
//!
//! What a cut stopped goes on by itself when its connection is back
//! ([`Transfers::link_is_back`](super::Transfers::link_is_back)), as long as
//! it gets somewhere: after [`LOSSES`] in a row without copying anything more
//! it is left to whoever looks at the queue. So is one that is paused while
//! it waits.

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::Ordering;

use super::{Job, JobState, Link};
use crate::Error;

/// Jobs running at once over one connection.
pub(super) const PER_LINK: usize = 2;
/// And over all of them.
pub(super) const PARALLEL: usize = 6;
/// Times in a row that a job may lose its connection having copied nothing
/// more than the time before, and still go on by itself: something in it may
/// be what drops it.
pub(super) const LOSSES: u32 = 5;

/// Why a job that would go on is not running.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wait {
    /// Others of its server run, as many as may at once.
    Host,
    /// As many run as may in all.
    Turn,
    /// Its connection dropped, and is being made again: it goes on then.
    Connection,
    /// The same, with nobody making it again: it goes on once a browser is
    /// open to that host.
    Browser,
}

/// The jobs running that count for the limits.
pub(super) struct Running {
    all: usize,
    by_link: HashMap<*const Link, usize>,
}

impl Running {
    pub(super) fn of(jobs: &[Job]) -> Self {
        let (mut all, mut by_link) = (0, HashMap::new());
        for j in jobs {
            if j.view.state == JobState::Running && !j.request.interactive {
                all += 1;
                *by_link.entry(Arc::as_ptr(&j.link)).or_default() += 1;
            }
        }
        Self { all, by_link }
    }

    fn on(&self, link: &Arc<Link>) -> usize {
        self.by_link.get(&Arc::as_ptr(link)).copied().unwrap_or(0)
    }
}

/// The job to start now, if there is room for one: of the connection with
/// the fewest running, and of those the one whose last start is the oldest.
pub(super) fn next_to_start(jobs: &[Job]) -> Option<usize> {
    let queued = |j: &Job| j.view.state == JobState::Queued;
    let awaited = |j: &Job| queued(j) && j.request.interactive;
    if let Some(i) = jobs.iter().position(awaited) {
        return Some(i);
    }
    let running = Running::of(jobs);
    if running.all >= PARALLEL {
        return None;
    }
    (jobs.iter().enumerate())
        .filter(|(_, j)| queued(j) && running.on(&j.link) < PER_LINK)
        // Of several alike, the first.
        .min_by_key(|(_, j)| (running.on(&j.link), j.link.turn.load(Ordering::Relaxed)))
        .map(|(i, _)| i)
}

impl Job {
    /// Whether it goes on without being told to once its connection is back.
    /// Not one that someone waited for: they know that it failed, and may
    /// have done something else about it.
    pub(super) fn goes_on_alone(&self) -> bool {
        self.view.state == JobState::Failed
            && self.view.error == Some(Error::Lost)
            && !self.request.interactive
            && self.losses < LOSSES
    }

    /// Whether it runs, or will without being told to.
    pub(super) fn is_underway(&self) -> bool {
        matches!(self.view.state, JobState::Queued | JobState::Running) || self.goes_on_alone()
    }

    /// What it waits for, with those `running`.
    pub(super) fn waits(&self, running: &Running) -> Option<Wait> {
        match self.view.state {
            JobState::Queued if self.request.interactive => None,
            JobState::Queued if running.on(&self.link) >= PER_LINK => Some(Wait::Host),
            JobState::Queued if running.all >= PARALLEL => Some(Wait::Turn),
            _ => self.waits_for_connection(),
        }
    }

    pub(super) fn waits_for_connection(&self) -> Option<Wait> {
        if !self.goes_on_alone() {
            None
        } else if !self.link.is_watched() {
            Some(Wait::Browser)
        } else if self.link.get().is_none() {
            Some(Wait::Connection)
        } else {
            // It is there: only the channel of the copies closed.
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::{Direction, OnConflict, Request};
    use super::*;

    /// A copy waiting its turn.
    fn job(id: u64, link: &Arc<Link>) -> Job {
        let source = format!("/file{id}");
        let request = Request::one(Direction::Upload, source, "/there", OnConflict::Unasked);
        Job::new(id, Arc::clone(link), request)
    }

    fn jobs(link: &Arc<Link>, ids: std::ops::Range<u64>) -> impl Iterator<Item = Job> {
        ids.map(move |id| job(id, link))
    }

    /// Starts all there is room for; which, in order.
    fn start(jobs: &mut [Job], turn: &mut u64) -> Vec<u64> {
        let mut started = Vec::new();
        while let Some(i) = next_to_start(jobs) {
            *turn += 1;
            jobs[i].link.turn.store(*turn, Ordering::Relaxed);
            jobs[i].view.state = JobState::Running;
            started.push(jobs[i].view.id);
        }
        started
    }

    fn set(jobs: &mut [Job], id: u64, state: JobState) {
        let job = jobs.iter_mut().find(|j| j.view.id == id);
        job.unwrap().view.state = state;
    }

    fn waits(jobs: &[Job], id: u64) -> Option<Wait> {
        let running = Running::of(jobs);
        let job = jobs.iter().find(|j| j.view.id == id);
        job.unwrap().waits(&running)
    }

    #[test]
    fn links_take_turns() {
        let links: Vec<_> = ["a", "b", "c", "d"].map(Link::new).into();
        let mut all: Vec<Job> = (links.iter().zip([10, 20, 30, 40]))
            .flat_map(|(link, from)| jobs(link, from..from + 4))
            .collect();
        let turn = &mut 0;
        // One each, and what room is left to those that have waited longest.
        assert_eq!(start(&mut all, turn), [10, 20, 30, 40, 11, 21]);
        assert_eq!(waits(&all, 12), Some(Wait::Host));
        assert_eq!(waits(&all, 31), Some(Wait::Turn));
        assert_eq!(waits(&all, 10), None);
        // Whoever has the fewest running goes first, then who waited longest.
        for (done, next) in [(10, 31), (20, 41), (30, 12), (11, 22), (12, 13)] {
            set(&mut all, done, JobState::Done);
            assert_eq!(start(&mut all, turn), [next], "after {done}");
        }
    }

    #[test]
    fn a_slow_host_does_not_hold_the_others() {
        let (slow, other) = (Link::new("slow"), Link::new("other"));
        let mut all: Vec<Job> = jobs(&slow, 1..500).collect();
        let turn = &mut 0;
        assert_eq!(start(&mut all, turn), [1, 2]);
        all.extend(jobs(&other, 500..504));
        assert_eq!(start(&mut all, turn), [500, 501]);
        assert_eq!(waits(&all, 3), Some(Wait::Host));
        assert_eq!(waits(&all, 503), Some(Wait::Host));
        set(&mut all, 500, JobState::Failed);
        assert_eq!(start(&mut all, turn), [502]);
    }

    #[test]
    fn an_edit_does_not_wait() {
        let links: Vec<_> = ["a", "b", "c"].map(Link::new).into();
        let mut all: Vec<Job> = (links.iter().zip([10, 20, 30]))
            .flat_map(|(link, from)| jobs(link, from..from + 3))
            .collect();
        let turn = &mut 0;
        assert_eq!(start(&mut all, turn).len(), PARALLEL);
        let mut edit = job(90, &links[0]);
        Arc::make_mut(&mut edit.request).interactive = true;
        all.push(edit);
        assert_eq!(waits(&all, 90), None);
        assert_eq!(start(&mut all, turn), [90]);
        // Nor does it take the place of another.
        set(&mut all, 10, JobState::Done);
        assert_eq!(start(&mut all, turn), [12]);
    }

    fn lost(link: &Arc<Link>) -> Job {
        let mut job = job(1, link);
        job.view.state = JobState::Failed;
        job.view.error = Some(Error::Lost);
        job
    }

    #[test]
    fn what_a_cut_stopped_says_what_it_waits_for() {
        let link = Link::new("a");
        let waits = |job: &Job| job.waits(&Running::of(&[]));
        let mut job = lost(&link);
        assert_eq!(waits(&job), Some(Wait::Browser));
        let (one, another) = (link.watch(), link.watch());
        assert_eq!(waits(&job), Some(Wait::Connection));
        drop(one);
        assert_eq!(waits(&job), Some(Wait::Connection));
        drop(another);
        assert_eq!(waits(&job), Some(Wait::Browser));
        // Whoever asked for it to stop, waited for it, or can mend it.
        job.losses = LOSSES;
        assert_eq!(waits(&job), None);
        job.losses = 0;
        job.view.error = Some(Error::Full("/there".into()));
        assert_eq!(waits(&job), None);
        job.view.error = None;
        job.view.state = JobState::Paused;
        assert_eq!(waits(&job), None);
        let mut edit = lost(&link);
        Arc::make_mut(&mut edit.request).interactive = true;
        assert_eq!(waits(&edit), None);
    }

    #[test]
    fn it_is_tried_again_while_it_gets_further() {
        let mut job = lost(&Link::new("a"));
        // Without a connection to begin with, nothing was tried.
        for _ in 0..2 * LOSSES {
            job.count_loss();
        }
        assert!(job.goes_on_alone());
        job.session = Some(1);
        for bytes in 1..=2 * u64::from(LOSSES) {
            job.progress.store(bytes, Ordering::Relaxed);
            job.count_loss();
            assert!(job.goes_on_alone());
        }
        // Empty files are something too.
        job.next = 3;
        job.count_loss();
        for left in (0..LOSSES).rev() {
            assert!(job.goes_on_alone());
            // It may start again from a little before.
            job.progress.store(u64::from(left), Ordering::Relaxed);
            job.count_loss();
        }
        assert!(!job.goes_on_alone());
        job.queue_again();
        assert_eq!(job.losses, 0, "somebody asked for it");
    }
}
