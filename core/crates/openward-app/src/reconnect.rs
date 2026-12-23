//! What a terminal or an SFTP browser does when its connection goes away:
//! try again a few times, further and further apart. The next attempt's
//! plan is in the vault, so while that is locked there is nothing to try:
//! the connection waits for it, and no attempt is spent.

use openward_vault::{Error, Vault, proto::ItemId};

use crate::connect::{Ctx, lock};
use crate::events::{Event, Failure};
use crate::plan::{Plan, PlanError};
use crate::{RECONNECT_ATTEMPTS, reconnect_delay};

/// How an attempt went.
pub(crate) struct Ended {
    pub failure: Option<Failure>,
    /// It got to be connected.
    pub connected: bool,
    /// The access to the vault it was made with.
    pub epoch: u64,
}

pub(crate) struct Reconnect {
    attempt: u32,
    /// It has been connected: only then a cut is not the end.
    was_up: bool,
}

impl Reconnect {
    pub fn new(was_up: bool) -> Self {
        Self { attempt: 0, was_up }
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
            self.attempt = 0;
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
            Failure::Network { .. } if self.attempt < RECONNECT_ATTEMPTS => {
                self.attempt += 1;
                let delay = reconnect_delay(self.attempt);
                ctx.sink.send(Event::Reconnecting {
                    attempt: self.attempt,
                    delay_ms: delay.as_millis() as u64,
                    reason: failure.clone(),
                });
                tokio::time::sleep(delay).await;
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
