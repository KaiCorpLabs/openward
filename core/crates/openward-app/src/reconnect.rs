//! What a terminal or an SFTP browser does when its connection goes away:
//! try again, further and further apart up to half a minute, and at once
//! when the network changes. While the server cannot be reached it goes on
//! for hours; a server that answers and drops the connection is left alone
//! after a few. The next attempt's plan is in the vault, so while that is
//! locked there is nothing to try: the connection waits for it, and no
//! attempt is spent.

use std::time::Duration;

use openward_vault::{Error, Vault, proto::ItemId};

use crate::connect::{Ctx, lock};
use crate::events::{Event, Failure, NetCause};
use crate::plan::{Plan, PlanError};
use crate::way_out::{self, WayOut};

/// Tries that a server answers and that do not get to a session, before
/// giving up: it may be counting them against whoever makes them.
const ANSWERED: u32 = 8;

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

/// The tries since a connection was lost.
#[derive(Default)]
struct Tries {
    made: u32,
    /// Those that got to the server.
    answered: u32,
    /// Those made on this network: what the wait for the next one goes by.
    here: u32,
}

impl Tries {
    /// How long to wait for the next one, when the connection was lost, or
    /// the last try failed, because of `cause`; None if there is to be none.
    fn next(&mut self, cause: &NetCause) -> Option<Duration> {
        if self.made > 0 && !out_of_reach(cause) {
            self.answered += 1;
        }
        if self.answered >= ANSWERED || self.made >= TRIES {
            return None;
        }
        self.made += 1;
        self.here += 1;
        Some(delay(self.here))
    }

    /// On another network the server may well be reached.
    fn network_changed(&mut self) {
        self.answered = 0;
        self.here = 0;
    }
}

/// Whether a try that failed so never got to the server.
fn out_of_reach(cause: &NetCause) -> bool {
    match cause {
        NetCause::Refused | NetCause::NotFound | NetCause::Unreachable | NetCause::Silent(_) => {
            true
        }
        // What a ProxyCommand does is not known: it may ask someone.
        NetCause::Lost | NetCause::ProxyCommand(_) | NetCause::Other => false,
    }
}

/// 1, 2, 4, 8, 16 and then 30 seconds.
fn delay(attempt: u32) -> Duration {
    Duration::from_secs((1u64 << attempt.saturating_sub(1).min(5)).min(30))
}

pub(crate) struct Reconnect {
    tries: Tries,
    way_out: WayOut,
    /// It has been connected: only then a cut is not the end.
    was_up: bool,
}

impl Reconnect {
    pub fn new(was_up: bool) -> Self {
        Self {
            tries: Tries::default(),
            way_out: WayOut::now(),
            was_up,
        }
    }

    /// The plan of the next attempt and the access it is made with, when it
    /// is time for it; the failure to close with if there is to be none.
    /// `plan` reads the vault again: the host may have been edited.
    /// `wanted` is false once nobody waits for the connection.
    pub async fn next(
        &mut self,
        ctx: &Ctx,
        ended: Ended,
        wanted: impl Fn() -> bool,
        plan: impl Fn(&Vault) -> Result<Plan, Failure>,
    ) -> Result<(Plan, u64), Option<Failure>> {
        if ended.connected {
            self.tries = Tries::default();
            self.was_up = true;
        }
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
                let Some(delay) = self.tries.next(cause) else {
                    return Err(Some(failure));
                };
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

    /// The waits of the tries that all fail for `cause`, until it gives up.
    fn waits(tries: &mut Tries, cause: &NetCause) -> Vec<u64> {
        std::iter::from_fn(|| tries.next(cause).map(|d| d.as_secs())).collect()
    }

    #[test]
    fn a_server_that_answers_is_left_alone_after_a_few() {
        for cause in [NetCause::Lost, NetCause::Other] {
            let mut tries = Tries::default();
            assert_eq!(waits(&mut tries, &cause), [1, 2, 4, 8, 16, 30, 30, 30]);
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
            NetCause::Silent(15),
        ] {
            let mut tries = Tries::default();
            let waits = waits(&mut tries, &cause);
            assert_eq!(waits.len(), TRIES as usize, "{cause:?}");
            assert_eq!(waits[..6], [1, 2, 4, 8, 16, 30]);
            assert!(waits[6..].iter().all(|w| *w == 30));
            assert!(waits.iter().sum::<u64>() > 11 * 3600);
        }
    }

    /// Only what got to the server counts against it, whatever else there
    /// was in between.
    #[test]
    fn what_did_not_get_there_does_not_count() {
        let mut tries = Tries::default();
        assert!(tries.next(&NetCause::Lost).is_some());
        for _ in 1..ANSWERED {
            for _ in 0..5 {
                assert!(tries.next(&NetCause::Unreachable).is_some());
            }
            assert!(tries.next(&NetCause::Lost).is_some());
        }
        assert_eq!(tries.next(&NetCause::Lost), None);
    }

    #[test]
    fn another_network_starts_over_but_for_the_count_shown() {
        let mut tries = Tries::default();
        for _ in 0..7 {
            tries.next(&NetCause::Lost);
        }
        tries.network_changed();
        assert_eq!(
            tries.next(&NetCause::Unreachable),
            Some(Duration::from_secs(1))
        );
        assert_eq!(tries.made, 8);
        assert_eq!(waits(&mut tries, &NetCause::Lost).len(), 7);
    }
}
