//! What a terminal or an SFTP browser does when its connection goes away:
//! try again, further and further apart up to half a minute, and at once
//! when the network changes or someone asks. While the server cannot be
//! reached it goes on for hours; one that is asked to log in, and does not
//! get to a session that lasts, is left alone after a few. The next
//! attempt's plan is in the vault, so while that is locked there is nothing
//! to try: the connection waits for it, and no attempt is spent.

use std::pin::pin;
use std::time::Duration;

use openward_vault::{Error, Vault, proto::ItemId};

use crate::connect::{Ctx, Got, lock};
use crate::events::{Event, Failure, NetCause};
use crate::plan::{Plan, PlanError};
use crate::way_out::{self, WayOut};

/// Tries that someone notices, and that do not get to a session that works,
/// before giving up: a server may be counting them against whoever makes
/// them, and each may send a notice to a telephone.
const NOTICED: u32 = 8;

/// Tries before giving up on a server that cannot be reached: at one each
/// half a minute, twelve hours. Counted, not timed: a computer that sleeps
/// makes none.
const TRIES: u32 = 12 * 60 * 2;

/// How an attempt went.
pub(crate) struct Ended {
    pub failure: Option<Failure>,
    /// It got to be connected.
    pub connected: bool,
    /// The access to the vault it was made with.
    pub epoch: u64,
}

/// The tries since a connection that worked was lost.
#[derive(Default)]
struct Tries {
    made: u32,
    /// Those that someone noticed.
    noticed: u32,
    /// Those made on this network: what the wait for the next one goes by.
    here: u32,
}

impl Tries {
    /// How long to wait for the next one, after one that was `noticed` or
    /// not; None if there is to be none.
    fn next(&mut self, noticed: bool) -> Option<Duration> {
        self.noticed += u32::from(noticed);
        if self.noticed >= NOTICED || self.made >= TRIES {
            return None;
        }
        self.made += 1;
        self.here += 1;
        Some(delay(self.here))
    }

    /// On another network the server may well be reached.
    fn network_changed(&mut self) {
        self.noticed = 0;
        self.here = 0;
    }

    /// Someone wants one now: if it fails, the next ones come soon too.
    fn hurried(&mut self) {
        self.here = 0;
    }
}

/// Whether someone noticed a try that failed because of `cause`: the server,
/// or a person. `got` is how far it got, and `way_out` whether this computer
/// has one to the network.
fn noticed(cause: &NetCause, got: Got, way_out: bool) -> bool {
    got.noticed
        || match cause {
            // It never got to the server.
            NetCause::Refused
            | NetCause::NotFound
            | NetCause::Unreachable
            | NetCause::KnownHosts
            | NetCause::Silent(_) => false,
            // The server hung up; or a ProxyCommand failed, and what it
            // does is not known. Without a network, neither got anywhere.
            NetCause::Lost | NetCause::ProxyCommand(_) | NetCause::Other => way_out,
        }
}

/// 1, 2, 4, 8, 16 and then 30 seconds.
fn delay(attempt: u32) -> Duration {
    Duration::from_secs((1u64 << attempt.saturating_sub(1).min(5)).min(30))
}

/// How much later than a terminal the others make their first try. All hear
/// of a cut at once: this gives the terminal's login time to end, and they
/// go over its connection instead of making another.
const BEHIND: Duration = Duration::from_secs(1);

pub(crate) struct Reconnect {
    tries: Tries,
    way_out: WayOut,
    /// It has been connected: only then a cut is not the end.
    was_up: bool,
    /// It would rather go over a terminal's connection: an SFTP browser or
    /// a tunnel.
    behind: bool,
}

impl Reconnect {
    pub fn new(was_up: bool) -> Self {
        Self {
            tries: Tries::default(),
            way_out: WayOut::now(),
            was_up,
            behind: false,
        }
    }

    /// The same, for what goes over a terminal's connection if there is one.
    pub fn behind(was_up: bool) -> Self {
        Self {
            behind: true,
            ..Self::new(was_up)
        }
    }

    /// How long to wait for the next try, as [`Tries::next`] says.
    fn wait(&mut self, noticed: bool) -> Option<Duration> {
        let delay = self.tries.next(noticed)?;
        let first = self.behind && self.tries.made == 1;
        Some(if first { delay + BEHIND } else { delay })
    }

    /// The plan of the next attempt and the access it is made with, when it
    /// is time for it; the failure to close with if there is to be none.
    /// `plan` reads the vault again: the host may have been edited.
    /// `wanted` is false once nobody waits for the connection. It is time,
    /// too, when `made` says that there is one to go over.
    pub async fn next(
        &mut self,
        ctx: &Ctx,
        ended: Ended,
        wanted: impl Fn() -> bool,
        plan: impl Fn(&Vault) -> Result<Plan, Failure>,
        made: impl Future<Output = ()>,
    ) -> Result<(Plan, u64), Option<Failure>> {
        let got = ctx.progress.take();
        // One that came up and went at once is a try like any other.
        let worked = ended.connected && got.worked;
        if worked {
            self.tries = Tries::default();
        }
        self.was_up |= ended.connected;
        let Some(failure) = ended.failure else {
            return Err(None);
        };
        if !self.was_up || !wanted() {
            return Err(Some(failure));
        }
        let gate = ctx.security.gate();
        match failure {
            Failure::Network { .. } if gate.read().is_err() => {}
            Failure::Network { ref cause, .. } => {
                let noticed = !worked && noticed(cause, got, WayOut::now().any());
                let Some(delay) = self.wait(noticed) else {
                    return Err(Some(failure));
                };
                // Listening before it is said: asked for right then, it is
                // not missed.
                let mut hurried = pin!(ctx.hurry.notified());
                hurried.as_mut().enable();
                ctx.sink.send(Event::Reconnecting {
                    attempt: self.tries.made,
                    delay_ms: delay.as_millis() as u64,
                    reason: failure.clone(),
                });
                tokio::select! {
                    () = tokio::time::sleep(delay) => {}
                    () = way_out::changed(&mut self.way_out, WayOut::now) => {
                        self.tries.network_changed();
                    }
                    () = hurried => self.tries.hurried(),
                    () = made => {}
                }
            }
            // The vault was locked under the attempt: its questions were
            // withdrawn, its keys were out of reach. It says nothing of the
            // server, and is made again.
            Failure::Cancelled
            | Failure::AuthFailed { .. }
            | Failure::HostKeyRejected { .. }
            | Failure::Other(_)
                if !ended.connected && gate.check(ended.epoch).is_err() => {}
            failure => return Err(Some(failure)),
        }
        // Said once, however many times it is locked again.
        let mut told = false;
        loop {
            if let Ok(permission) = gate.read() {
                if told {
                    // Someone is there again.
                    self.tries = Tries::default();
                }
                if !wanted() {
                    return Err(Some(failure));
                }
                return match plan(&lock(&ctx.vault)) {
                    Ok(plan) => Ok((plan, permission.epoch())),
                    Err(failure) => Err(Some(failure)),
                };
            }
            if !told {
                told = true;
                ctx.sink.send(Event::AwaitingUnlock {
                    reason: failure.clone(),
                });
            }
            gate.opened().await;
        }
    }
}

/// Why the connection to `label` cannot be planned again: `host`, if it is
/// a saved one, may have been deleted meanwhile, or be damaged.
pub(crate) fn unplannable(e: PlanError, host: Option<ItemId>, label: &str) -> Failure {
    let label = label.to_owned();
    match e {
        PlanError::Vault(Error::NotFound(id)) if Some(id) == host => Failure::HostDeleted { label },
        PlanError::Vault(Error::SetAside(_)) => Failure::Damaged { label },
        e => Failure::Other(e.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const REACHED: Got = Got {
        noticed: true,
        worked: false,
    };

    /// The waits after losing a connection that worked, when each try ends
    /// as `cause` and `got` say, until it gives up.
    fn waits(cause: &NetCause, got: Got) -> Vec<u64> {
        let mut tries = Tries::default();
        let first = tries.next(false);
        let others = std::iter::from_fn(|| tries.next(noticed(cause, got, true)));
        first
            .into_iter()
            .chain(others)
            .map(|d| d.as_secs())
            .collect()
    }

    const FEW: [u64; 8] = [1, 2, 4, 8, 16, 30, 30, 30];

    #[test]
    fn a_server_that_answers_is_left_alone_after_a_few() {
        for cause in [NetCause::Lost, NetCause::Other] {
            assert_eq!(waits(&cause, Got::default()), FEW);
        }
    }

    /// A login that nobody answers may be waiting for someone to approve it
    /// on a telephone: it is not to be sent all night.
    #[test]
    fn a_login_that_goes_quiet_is_not_repeated_for_hours() {
        for cause in [NetCause::Silent(15), NetCause::Unreachable] {
            assert_eq!(waits(&cause, REACHED), FEW, "{cause:?}");
        }
    }

    /// A router that takes three minutes, or a server that takes ten to
    /// start: the tries go on, half a minute apart.
    #[test]
    fn a_server_out_of_reach_is_tried_for_hours() {
        for cause in [
            NetCause::Unreachable,
            NetCause::NotFound,
            NetCause::Refused,
            NetCause::KnownHosts,
            NetCause::Silent(15),
        ] {
            let waits = waits(&cause, Got::default());
            assert_eq!(waits.len(), TRIES as usize, "{cause:?}");
            assert_eq!(waits[..6], FEW[..6]);
            assert!(waits[6..].iter().all(|w| *w == 30));
            assert!(waits.iter().sum::<u64>() > 11 * 3600);
        }
    }

    /// With no network a ProxyCommand fails like one that was turned down.
    #[test]
    fn without_a_network_nobody_notices_a_try() {
        for cause in [NetCause::ProxyCommand(Vec::new()), NetCause::Lost] {
            assert!(!noticed(&cause, Got::default(), false), "{cause:?}");
            assert!(noticed(&cause, Got::default(), true), "{cause:?}");
            assert!(noticed(&cause, REACHED, false), "{cause:?}");
        }
    }

    /// Only what got to the server counts against it, whatever else there
    /// was in between.
    #[test]
    fn what_did_not_get_there_does_not_count() {
        let mut tries = Tries::default();
        for _ in 1..NOTICED {
            for _ in 0..5 {
                assert!(tries.next(false).is_some());
            }
            assert!(tries.next(true).is_some());
        }
        assert_eq!(tries.next(true), None);
    }

    #[test]
    fn another_network_starts_over_but_for_the_count_shown() {
        let mut tries = Tries::default();
        for _ in 1..NOTICED {
            tries.next(true);
        }
        tries.network_changed();
        assert_eq!(tries.next(false), Some(Duration::from_secs(1)));
        assert_eq!(tries.made, 8);
        let more = std::iter::from_fn(|| tries.next(true)).count();
        assert_eq!(more, 7);
    }

    /// An SFTP browser and a tunnel leave the first try to the terminal.
    #[test]
    fn what_goes_over_a_terminal_s_connection_tries_after_it() {
        let waits = |mut r: Reconnect| [(); 3].map(|()| r.wait(false).map(|delay| delay.as_secs()));
        assert_eq!(waits(Reconnect::new(true)), [Some(1), Some(2), Some(4)]);
        assert_eq!(waits(Reconnect::behind(true)), [Some(2), Some(2), Some(4)]);
    }

    /// Asked for by hand it goes now, and the server's count stays.
    #[test]
    fn hurrying_does_not_forgive_the_tries_a_server_noticed() {
        let mut tries = Tries::default();
        for _ in 1..NOTICED {
            tries.next(true);
        }
        tries.hurried();
        assert_eq!(tries.next(false), Some(Duration::from_secs(1)));
        assert_eq!(tries.next(true), None);
    }
}
