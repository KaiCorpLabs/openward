//! Ending the tmux sessions of persistent shells on the server: with the
//! terminal while its connection is up, or later, over another one.

use std::time::Duration;

use vaelik_ssh::client::Session;
use vaelik_vault::proto::ItemId;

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
