//! Addresses typed by hand, read by the same rules as a `ProxyJump`.

use flutter_rust_bridge::frb;
use vaelik_app::vault::proto::{self, TargetError};

use super::vault::ProtocolKind;

/// What an address says, and nothing it does not.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TargetView {
    /// SSH or Telnet.
    pub protocol: ProtocolKind,
    pub user: Option<String>,
    /// Without the brackets of an IPv6 address.
    pub host: String,
    pub port: Option<u16>,
    /// The text said `ssh://` or `telnet://`.
    pub scheme: bool,
}

/// Why a text is not an address; thrown in Dart.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TargetProblem {
    Empty,
    /// It carries a password (`user:password@host`).
    Password,
    /// Not a number from 1 to 65535.
    Port,
    Invalid,
}

impl From<TargetError> for TargetProblem {
    fn from(e: TargetError) -> Self {
        match e {
            TargetError::Empty => Self::Empty,
            TargetError::Password => Self::Password,
            TargetError::Port => Self::Port,
            TargetError::Invalid => Self::Invalid,
        }
    }
}

/// Reads `[ssh://|telnet://][user@]host[:port]`, with `[…]` around an IPv6
/// address that has a port.
#[frb(sync)]
pub fn parse_target(text: String) -> Result<TargetView, TargetProblem> {
    let t = proto::parse_target(&text)?;
    Ok(TargetView {
        protocol: ProtocolKind::of(t.protocol),
        user: t.user,
        host: t.host,
        port: t.port,
        scheme: t.scheme,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_address_reaches_dart_with_all_it_says() {
        assert_eq!(
            parse_target("telnet://ops@[::1]:2323".into()),
            Ok(TargetView {
                protocol: ProtocolKind::Telnet,
                user: Some("ops".into()),
                host: "::1".into(),
                port: Some(2323),
                scheme: true,
            })
        );
        let problem = |text: &str| parse_target(text.into()).unwrap_err();
        assert_eq!(problem(" "), TargetProblem::Empty);
        assert_eq!(problem("ops:secret@web"), TargetProblem::Password);
        assert_eq!(problem("web:0"), TargetProblem::Port);
        assert_eq!(problem("a b"), TargetProblem::Invalid);
    }
}
