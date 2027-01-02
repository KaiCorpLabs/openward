//! The tmux sessions of persistent shells on the server: telling whether one
//! is there, making it, and ending it, with the terminal while its connection
//! is up, or later, over another one.

use std::time::Duration;

use vaelik_ssh::client::Session;
use vaelik_vault::proto::ItemId;

use crate::events::Persistence;
use crate::live::Live;
use crate::{App, PlanError, connect, vault};

/// How long the server may take to end one.
const END: Duration = Duration::from_secs(3);

/// Refuses what is not a name of ours: a saved one is read from disk and
/// goes in a remote shell command. Those of 0.4 began with `ow-`, and are
/// taken for one version, 0.5: what runs in them goes on.
pub(crate) fn check_name(name: &str) -> vault::Result<()> {
    let ours = name
        .strip_prefix("vk-")
        .or_else(|| name.strip_prefix("ow-"))
        .is_some_and(|id| id.len() == 32 && id.bytes().all(|c| c.is_ascii_hexdigit()));
    if ours {
        Ok(())
    } else {
        Err(vault::Error::Invalid("invalid saved tmux session"))
    }
}

/// Ends `name`: 0 if tmux did, 1 if it says there is no such session (or
/// that it is not running at all). Its other failures also exit with 1, a
/// server of another version among them, so they are told by their words.
fn end_command(name: &str) -> String {
    format!(
        "sh -c 'command -v tmux >/dev/null 2>&1 || exit 3; \
         tmux kill-session -t ={name} 2>/dev/null && exit 0; \
         why=$(tmux has-session -t ={name} 2>&1) && exit 4; \
         case $why in \
         *\"find session\"*|*\"no server running\"*|*\"No such file or directory\"*) exit 1;; \
         esac; exit 5'"
    )
}

/// Ends the session `name` on the server. Whether it is known to be gone:
/// false when the connection fails, is late, or the answer is another.
pub(crate) async fn end_session(target: &Session, name: &str) -> bool {
    let command = end_command(name);
    let ended = tokio::time::timeout(END, target.exec_short(&command)).await;
    let status = ended.ok().and_then(Result::ok).and_then(|out| out.status);
    matches!(status, Some(0 | 1))
}

/// Forgets what scrolled away in the pane that the session `name` shows. If
/// it was on view, tmux goes back to the live screen.
pub(crate) async fn clear_history(target: &Session, name: &str) {
    let command = format!("sh -c 'exec tmux clear-history -t ={name}:'");
    let _ = tokio::time::timeout(END, target.exec_short(&command)).await;
}

/// A distinct session per pane, including panes on the same host.
pub(crate) fn tmux_session_name() -> String {
    format!("vk-{:032x}", rand::random::<u128>())
}

/// What asking a server about tmux tells.
pub(crate) enum Probe {
    Told(Persistence),
    /// It is there and did not say in time: it is busy.
    Late,
    /// It says something else, or nothing at all: it runs no commands, has
    /// no `sh`, or takes its time to let anyone in.
    Odd,
    /// It lets no more sessions in on this connection.
    NoRoom(vaelik_ssh::Error),
    /// The connection went away.
    Gone,
}

impl Probe {
    /// What the check says with the status it ends with.
    fn of(status: Option<u32>) -> Self {
        match status {
            Some(0) => Self::Told(Persistence::Resumed),
            Some(1) => Self::Told(Persistence::New),
            Some(3) => Self::Told(Persistence::NoTmux),
            _ => Self::Odd,
        }
    }

    /// What a shell that need not be the one from before starts in.
    pub fn persistence(&self) -> Persistence {
        match self {
            Self::Told(state) => *state,
            // Not that it has none: it may, and there may be no installing it.
            Self::Late | Self::Odd | Self::NoRoom(_) | Self::Gone => Persistence::Unknown,
        }
    }
}

/// Check whether tmux and this session exist.
pub(crate) async fn tmux_state(live: &Live, session: &str) -> Probe {
    let check = format!(
        "sh -c 'command -v tmux >/dev/null 2>&1 || exit 3; tmux has-session -t ={session} 2>/dev/null'"
    );
    let asked = tokio::time::timeout(TMUX_CHECK, live.target().exec_short(&check)).await;
    let unclear = match asked {
        Ok(Ok(o)) => match Probe::of(o.status) {
            told @ Probe::Told(_) => return told,
            unclear => unclear,
        },
        Ok(Err(e @ vaelik_ssh::Error::NoMoreSessions)) => return Probe::NoRoom(e),
        Ok(Err(_)) => Probe::Odd,
        Err(_) => Probe::Late,
    };
    match live.answers().await {
        Some(true) => unclear,
        Some(false) => Probe::Gone,
        // Slow, or one that answers no such thing: the shell has its own
        // watch.
        None => Probe::Odd,
    }
}

const TMUX_CHECK: Duration = Duration::from_secs(5);

/// tmux attaching to `session` or making it, without its status bar and
/// with the wheel scrolling its history (those of this session only).
pub(crate) fn tmux_command(session: &str) -> String {
    format!(
        "sh -c 'exec tmux new-session -A -s {session} \\; set-option -q status off \\; set-option -q mouse on'"
    )
}

impl App {
    /// Ends on `host` the tmux sessions `names`, left there by terminals
    /// closed without a connection. Goes over the connection to it that is
    /// up, if one is: it opens none and asks nothing. Returns those known to
    /// be gone; the others can be tried on the next one.
    pub async fn end_ssh_sessions(
        &self,
        host: ItemId,
        names: Vec<String>,
    ) -> Result<Vec<String>, PlanError> {
        for name in &names {
            check_name(name)?;
        }
        let plan = self.plan(host)?.ssh()?;
        let Some(live) = connect::reusable(&plan, &self.live, &self.vault, &self.security) else {
            return Ok(Vec::new());
        };
        // On the app's runtime: the caller's may be any.
        let task = self.runtime.spawn(async move {
            let mut ended = Vec::new();
            for name in names {
                if live.is_closed() {
                    break;
                }
                if end_session(live.target(), &name).await {
                    ended.push(name);
                }
            }
            ended
        });
        Ok(task.await.unwrap_or_default())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// ROW-4: only a server that says that it has no tmux has none.
    #[test]
    fn a_server_that_does_not_say_whether_it_has_tmux_is_not_one_without_it() {
        let after = |status| Probe::of(status).persistence();
        assert_eq!(after(Some(0)), Persistence::Resumed);
        assert_eq!(after(Some(1)), Persistence::New);
        assert_eq!(after(Some(3)), Persistence::NoTmux);
        // No `sh`, no commands for this account, or not a word.
        for status in [Some(126), Some(127), Some(255), None] {
            assert_eq!(after(status), Persistence::Unknown, "{status:?}");
        }
        assert_eq!(Probe::Late.persistence(), Persistence::Unknown);
        let full = Probe::NoRoom(vaelik_ssh::Error::NoMoreSessions);
        assert_eq!(full.persistence(), Persistence::Unknown);
    }

    #[test]
    fn only_names_of_ours_reach_the_server() {
        let id = "0123456789abcdef0123456789abcdef";
        assert!(check_name(&format!("vk-{id}")).is_ok());
        assert!(check_name(&format!("ow-{id}")).is_ok(), "left by 0.4");
        for bad in [
            String::new(),
            id.to_owned(),
            "vk-".to_owned(),
            format!("vk-{}", &id[1..]),
            format!("vk-{id}0"),
            format!("vk-{};", &id[1..]),
            format!("vk-{id}'; reboot; '"),
            format!("vk-ow-{id}"),
            format!("ow-{id}'; reboot; '"),
            format!("main-{id}"),
        ] {
            assert!(check_name(&bad).is_err(), "{bad:?}");
        }
    }
}
