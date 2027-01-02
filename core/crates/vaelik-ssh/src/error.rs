//! What goes wrong on the way to a server, logging in to it and asking it for
//! something. One type for all of it, as most of the steps share their causes:
//! whoever tells them apart does it with a `match`, which a new one does not
//! slip past.

use std::error::Error as StdError;
use std::io;
use std::time::Duration;

use crate::client::AgentRefused;
use crate::known_hosts::Verdict;

/// Its `Display` is the error alone; [`Error::full`] adds its causes.
#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// The host key was refused, for this.
    #[error("host key not trusted: {0:?}")]
    UntrustedHost(Verdict),
    /// The proxy wants a user and password, or refused the ones given.
    #[error("the proxy asks for a user and password")]
    ProxyAuthRequired,
    /// The server did not answer in this time.
    #[error("no answer for {} s", .0.as_secs())]
    NoAnswer(Duration),
    /// The ProxyCommand failed with `source`, having written `said` (its last
    /// lines of stderr): why, likely.
    #[error("ProxyCommand: {}", .said.join(" · "))]
    ProxyCommand {
        said: Vec<String>,
        source: Box<Error>,
    },
    /// The agent did not sign: another key or method may still do.
    #[error(transparent)]
    AgentRefused(#[from] AgentRefused),
    /// The server has no SFTP subsystem.
    #[error("the server has no SFTP subsystem")]
    NoSftp,
    /// The server lets no more sessions in on the connection (`MaxSessions`),
    /// which goes on.
    #[error("the server lets no more sessions in on this connection")]
    NoMoreSessions,
    /// What a [`SignFn`](crate::client::SignFn) said when it did not sign.
    /// Whoever gave it keeps the error itself, if it has to tell them apart.
    #[error("{0}")]
    Signing(String),
    #[error(transparent)]
    Io(#[from] io::Error),
    /// As [`Error::Io`], and what was being done.
    #[error("{doing}")]
    IoWhile { doing: String, source: io::Error },
    /// The jump host did not open the way to the next one.
    #[error("direct-tcpip through the jump host")]
    Jump(#[source] russh::Error),
    #[error(transparent)]
    Ssh(#[from] russh::Error),
    /// Something that nobody tells apart, in words.
    #[error("{0}")]
    Other(String),
}

impl Error {
    /// The error and its causes, as `{:#}` of an `anyhow::Error` writes them.
    pub fn full(&self) -> String {
        full(self)
    }
}

fn full(e: &dyn StdError) -> String {
    let mut text = e.to_string();
    let mut cause = e.source();
    while let Some(e) = cause {
        text.push_str(": ");
        text.push_str(&e.to_string());
        cause = e.source();
    }
    text
}

/// What russh says around a signer. Those here never fail by it: they tell why
/// on their own.
impl From<russh::AgentAuthError> for Error {
    fn from(e: russh::AgentAuthError) -> Self {
        Self::Other(full(&e))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// «Detalles» shows it: it reads as when these were `anyhow`'s contexts.
    #[test]
    fn the_whole_text_is_the_one_anyhow_writes() {
        let refused = || io::Error::from(io::ErrorKind::ConnectionRefused);
        let doing = || Error::IoWhile {
            doing: "proxy px:3128".into(),
            source: refused(),
        };
        for (error, text) in [
            (doing(), "proxy px:3128: connection refused"),
            // Transparent ones do not say it twice.
            (Error::Io(refused()), "connection refused"),
            (
                Error::Ssh(russh::Error::IO(refused())),
                "connection refused",
            ),
            (
                Error::ProxyCommand {
                    said: vec!["one".into(), "two".into()],
                    source: Box::new(doing()),
                },
                "ProxyCommand: one · two: proxy px:3128: connection refused",
            ),
        ] {
            assert_eq!(error.full(), text);
            assert_eq!(format!("{:#}", anyhow::Error::new(error)), text);
        }
    }
}
