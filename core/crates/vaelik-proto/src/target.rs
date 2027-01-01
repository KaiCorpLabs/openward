//! An address as a person writes it: `[ssh://][user@]host[:port]`, with
//! `[…]` around an IPv6 address that has a port (or around any host), or
//! `telnet://` in front.

use std::net::Ipv6Addr;

use crate::Protocol;

/// What [`parse_target`] or [`parse_stored_target`] read. Not a saved
/// [`Target`](crate::Target): only an address, and only what the text says.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TypedTarget {
    /// SSH or Telnet.
    pub protocol: Protocol,
    pub user: Option<String>,
    /// Without brackets; an IPv6 address keeps its zone (`fe80::1%en0`).
    pub host: String,
    pub port: Option<u16>,
    /// The text said `ssh://` or `telnet://`.
    pub scheme: bool,
}

/// Why a text is not an address.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum TargetError {
    #[error("no address")]
    Empty,
    /// `user:password@host`: it would be kept and shown with the address.
    #[error("the address carries a password")]
    Password,
    #[error("the port is not a number from 1 to 65535")]
    Port,
    #[error("not an address")]
    Invalid,
}

/// Reads `[ssh://|telnet://][user@]host[:port]`. Serial ports are not
/// addresses of this kind.
pub fn parse_target(text: &str) -> Result<TypedTarget, TargetError> {
    read(text, false)
}

/// [`parse_target`], for an address that was not just typed: a jump of an
/// ssh_config, or one that the app wrote. A `:` in its user is part of the
/// name, as some gateways want (`admin:web@warpgate`), and not a password.
pub fn parse_stored_target(text: &str) -> Result<TypedTarget, TargetError> {
    read(text, true)
}

fn read(text: &str, colon_in_user: bool) -> Result<TypedTarget, TargetError> {
    let text = text.trim();
    if text.is_empty() {
        return Err(TargetError::Empty);
    }
    let (protocol, scheme, rest) = if let Some(rest) = strip_scheme(text, "ssh://") {
        (Protocol::Ssh, true, rest)
    } else if let Some(rest) = strip_scheme(text, "telnet://") {
        (Protocol::Telnet, true, rest)
    } else {
        (Protocol::Ssh, false, text)
    };
    // As browsers and other programs copy a URL.
    let rest = match rest.strip_suffix('/') {
        Some(bare) if scheme => bare,
        _ => rest,
    };
    if rest.contains("://") || rest.contains(|c: char| c.is_whitespace() || c.is_control()) {
        return Err(TargetError::Invalid);
    }
    let (user, place) = match rest.rsplit_once('@') {
        Some((user, place)) => (Some(user), place),
        None => (None, rest),
    };
    match user {
        Some("") => return Err(TargetError::Invalid),
        Some(user) if user.contains(':') && !colon_in_user => return Err(TargetError::Password),
        _ => {}
    }
    let (host, port) = split_port(place)?;
    Ok(TypedTarget {
        protocol,
        user: user.map(str::to_owned),
        host: host.to_owned(),
        port: port.map(parse_port).transpose()?,
        scheme,
    })
}

fn strip_scheme<'a>(text: &'a str, scheme: &str) -> Option<&'a str> {
    let head = text.get(..scheme.len())?;
    head.eq_ignore_ascii_case(scheme)
        .then(|| &text[scheme.len()..])
}

/// The host, and its port as written.
fn split_port(place: &str) -> Result<(&str, Option<&str>), TargetError> {
    if let Some(bracketed) = place.strip_prefix('[') {
        let (host, after) = bracketed.split_once(']').ok_or(TargetError::Invalid)?;
        // OpenSSH takes them around any host.
        if !is_ipv6(host) && !is_name(host) {
            return Err(TargetError::Invalid);
        }
        return match after.strip_prefix(':') {
            Some(port) => Ok((host, Some(port))),
            None if after.is_empty() => Ok((host, None)),
            None => Err(TargetError::Invalid),
        };
    }
    // All of it, before looking for a port: `::1:22` is an address.
    if is_ipv6(place) {
        return Ok((place, None));
    }
    let (host, port) = match place.rsplit_once(':') {
        Some((host, port)) => (host, Some(port)),
        None => (place, None),
    };
    if is_name(host) {
        Ok((host, port))
    } else {
        Err(TargetError::Invalid)
    }
}

/// An IPv6 address, with its zone if it has one.
fn is_ipv6(text: &str) -> bool {
    let (address, zone) = match text.split_once('%') {
        Some((address, zone)) => (address, Some(zone)),
        None => (text, None),
    };
    address.parse::<Ipv6Addr>().is_ok() && zone.is_none_or(is_name)
}

/// Whether it can stand for a host. Never with a leading `-`, which a
/// program that is given the host would read as an option.
fn is_name(text: &str) -> bool {
    !text.is_empty() && !text.starts_with('-') && !text.contains([':', '[', ']', '/'])
}

/// Digits only: `parse` alone also takes `+22`.
fn parse_port(text: &str) -> Result<u16, TargetError> {
    if !text.bytes().all(|b| b.is_ascii_digit()) {
        return Err(TargetError::Port);
    }
    match text.parse() {
        Ok(port) if port > 0 => Ok(port),
        _ => Err(TargetError::Port),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ssh(user: Option<&str>, host: &str, port: Option<u16>) -> TypedTarget {
        TypedTarget {
            protocol: Protocol::Ssh,
            user: user.map(str::to_owned),
            host: host.to_owned(),
            port,
            scheme: false,
        }
    }

    #[track_caller]
    fn reads(text: &str, target: TypedTarget) {
        assert_eq!(parse_target(text), Ok(target), "{text:?}");
    }

    #[track_caller]
    fn refuses(error: TargetError, texts: &[&str]) {
        for text in texts {
            assert_eq!(parse_target(text), Err(error), "{text:?}");
        }
    }

    #[test]
    fn a_host_with_or_without_user_and_port() {
        reads("bastion", ssh(None, "bastion", None));
        reads("  nas\n", ssh(None, "nas", None));
        reads("10.0.0.5", ssh(None, "10.0.0.5", None));
        reads("ops@b:2222", ssh(Some("ops"), "b", Some(2222)));
        reads("host:1", ssh(None, "host", Some(1)));
        reads("host:65535", ssh(None, "host", Some(65535)));
        // The last `@`: users of a directory carry their domain.
        reads("a@b@host", ssh(Some("a@b"), "host", None));
    }

    #[test]
    fn an_ipv6_address_needs_brackets_only_for_its_port() {
        reads("::1", ssh(None, "::1", None));
        reads("2001:db8::1", ssh(None, "2001:db8::1", None));
        reads("::1:22", ssh(None, "::1:22", None));
        reads("[::1]", ssh(None, "::1", None));
        reads("ops@[::1]:22", ssh(Some("ops"), "::1", Some(22)));
        reads("ops@fe80::1%en0", ssh(Some("ops"), "fe80::1%en0", None));
        reads("[fe80::1%en0]:22", ssh(None, "fe80::1%en0", Some(22)));
        refuses(
            TargetError::Invalid,
            &[
                "[::1",
                "[::1]22",
                "[]",
                "[]:22",
                "[-h]:22",
                "[web:22]",
                "[a/b]",
                "::1]",
                "fe80::1%",
                "fe80::1%en0:22",
                "host:22:33",
                "host:22:",
            ],
        );
        refuses(TargetError::Port, &["[::1]:", "[::1]:0", "[::1]:ssh"]);
    }

    #[test]
    fn brackets_go_around_any_host() {
        reads("[foo]", ssh(None, "foo", None));
        reads("[10.0.0.5]:22", ssh(None, "10.0.0.5", Some(22)));
        reads(
            "ops@[web.example.com]:2222",
            ssh(Some("ops"), "web.example.com", Some(2222)),
        );
    }

    #[test]
    fn a_scheme_goes_in_any_case_and_with_a_last_slash() {
        let typed = |protocol, user, host, port| TypedTarget {
            protocol,
            scheme: true,
            ..ssh(user, host, port)
        };
        reads("ssh://web", typed(Protocol::Ssh, None, "web", None));
        reads("SSH://web", typed(Protocol::Ssh, None, "web", None));
        reads("ssh://web:22/", typed(Protocol::Ssh, None, "web", Some(22)));
        reads(
            "ssh://deploy@web:22",
            typed(Protocol::Ssh, Some("deploy"), "web", Some(22)),
        );
        reads("telnet://h", typed(Protocol::Telnet, None, "h", None));
        reads(
            "Telnet://u@h:2323",
            typed(Protocol::Telnet, Some("u"), "h", Some(2323)),
        );
        refuses(
            TargetError::Invalid,
            &[
                "ssh://",
                "ssh:///",
                "ssh://web//",
                "ssh://web/home",
                "web/",
                "ssh://telnet://web",
                "http://web",
                "serial://COM3:115200",
            ],
        );
    }

    #[test]
    fn a_password_is_told_apart() {
        refuses(
            TargetError::Password,
            &[
                "user:secret@host",
                "user:@host",
                "ssh://user:secret@host:22",
                "user:p@ss@host",
            ],
        );
    }

    #[test]
    fn a_stored_user_may_have_a_colon() {
        assert_eq!(
            parse_stored_target("admin:web@warpgate:2222"),
            Ok(ssh(Some("admin:web"), "warpgate", Some(2222)))
        );
        assert_eq!(
            parse_stored_target("ops@[::1]:22"),
            Ok(ssh(Some("ops"), "::1", Some(22)))
        );
        for (text, error) in [
            (" ", TargetError::Empty),
            ("admin:web@", TargetError::Invalid),
            ("@warpgate", TargetError::Invalid),
            ("admin:web@warpgate:0", TargetError::Port),
        ] {
            assert_eq!(parse_stored_target(text), Err(error), "{text:?}");
        }
        // Typed, the password is what there is to say first.
        refuses(TargetError::Password, &["user:secret@host:0"]);
    }

    #[test]
    fn a_port_is_digits_from_1_to_65535() {
        refuses(
            TargetError::Port,
            &[
                "host:0",
                "host:65536",
                "host:70000",
                "host:port",
                "host:",
                "host:+22",
                "host:-22",
                "host:0x16",
                "host:٢٢",
            ],
        );
    }

    #[test]
    fn what_is_not_an_address_is_refused() {
        refuses(TargetError::Empty, &["", "  \t"]);
        refuses(
            TargetError::Invalid,
            &[
                "a b", "a\tb", "a\0b", "@host", "user@", ":22", "user@:22", "ñ b",
            ],
        );
    }

    #[test]
    fn a_host_never_reads_as_an_option() {
        refuses(
            TargetError::Invalid,
            &[
                "-oProxyCommand=x",
                "ops@-oProxyCommand=x",
                "-h:22",
                "ssh://-h",
            ],
        );
        reads("web-1", ssh(None, "web-1", None));
    }
}
