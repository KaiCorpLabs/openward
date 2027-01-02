//! The settings of a host or a group, from an editor.

use vaelik_vault::proto::{Environment, Jump, Proxy, Route, Settings};
use vaelik_vault::{Error, Result};

/// Writes `edit` over `s`, tidied up. What a newer version wrote in `s`
/// stays, also inside a jump to the same address, the proxy server, the
/// mark and the serial port; what `edit` has of that is not looked at.
pub(super) fn apply(edit: Settings, s: &mut Settings) -> Result<()> {
    let mut new = Settings {
        // No editor shows these: they come from `~/.ssh/config`.
        known_hosts_files: s.known_hosts_files.clone(),
        global_known_hosts_files: s.global_known_hosts_files.clone(),
        extra: s.extra.clone(),
        ..edit.known()
    };
    new.user = new.user.filter(|u| !u.is_empty());
    new.term = new.term.filter(|t| !t.is_empty());
    new.mosh_server = new.mosh_server.filter(|m| !m.trim().is_empty());
    new.encoding = new
        .encoding
        .map(|e| e.trim().to_lowercase())
        .filter(|e| !e.is_empty());
    // Empty here is the app's own colors, over a group's scheme; and no
    // snippet, over a group's.
    new.terminal_scheme = new.terminal_scheme.map(|t| t.trim().to_owned());
    new.startup_snippet = new.startup_snippet.map(|t| t.trim().to_owned());

    if let (Some(Route::Jump(jumps)), Some(Route::Jump(old))) = (&mut new.route, &s.route) {
        for jump in jumps {
            if let Jump::Address { host, extra, .. } = jump {
                *extra = old
                    .iter()
                    .find_map(|j| match j {
                        Jump::Address { host: h, extra, .. } if *h == *host => Some(extra.clone()),
                        _ => None,
                    })
                    .unwrap_or_default();
            }
        }
    }
    if let Some(Proxy::Http(server) | Proxy::Socks5(server)) = &mut new.proxy {
        server.host = server.host.trim().to_owned();
        if server.host.is_empty() || server.port == 0 {
            return Err(Error::Invalid("a proxy needs a host and a port"));
        }
        server.user = server
            .user
            .as_deref()
            .map(str::trim)
            .filter(|u| !u.is_empty())
            .map(str::to_owned);
        if let Some(Proxy::Http(old) | Proxy::Socks5(old)) = &s.proxy {
            server.extra = old.extra.clone();
        }
    }
    if let Some(Environment::Mark(mark)) = &mut new.environment {
        mark.name = mark.name.trim().to_owned();
        if mark.name.is_empty() {
            return Err(Error::Invalid("an environment needs a name"));
        }
        mark.short = mark.short.trim().to_owned();
        if mark.short.is_empty() {
            mark.short = mark.name.clone();
        }
        mark.color = mark.color.trim().to_owned();
        if let Some(Environment::Mark(old)) = &s.environment {
            mark.extra = old.extra.clone();
        }
    }
    if let (Some(line), Some(old)) = (&mut new.serial, &s.serial) {
        line.extra = old.extra.clone();
    }
    *s = new;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use vaelik_vault::proto::{EnvironmentMark, Extra, ProxyServer, SerialLine};

    fn mark(name: &str, short: &str, color: &str) -> Settings {
        Settings {
            environment: Some(Environment::Mark(EnvironmentMark {
                name: name.into(),
                short: short.into(),
                color: color.into(),
                extra: Extra::new(),
            })),
            ..Settings::default()
        }
    }

    fn proxy(host: &str, port: u16, user: Option<&str>) -> Settings {
        Settings {
            proxy: Some(Proxy::Http(ProxyServer {
                host: host.into(),
                port,
                user: user.map(str::to_owned),
                extra: Extra::new(),
            })),
            ..Settings::default()
        }
    }

    fn applied(edit: Settings) -> Settings {
        let mut s = Settings::default();
        apply(edit, &mut s).unwrap();
        s
    }

    #[test]
    fn settings_that_miss_something_are_invalid() {
        for (edit, message) in [
            (proxy("", 8080, None), "a proxy needs a host and a port"),
            (proxy("  ", 8080, None), "a proxy needs a host and a port"),
            (proxy("proxy", 0, None), "a proxy needs a host and a port"),
            (mark("", "", ""), "an environment needs a name"),
            (mark(" ", "prod", "red"), "an environment needs a name"),
        ] {
            let before = mark("Producción", "prod", "red");
            let mut s = before.clone();
            let e = apply(edit, &mut s).unwrap_err();
            assert!(matches!(e, Error::Invalid(m) if m == message), "{e}");
            assert_eq!(s, before, "left as it was: {message}");
        }
    }

    #[test]
    fn what_is_typed_is_tidied_up() {
        assert_eq!(
            applied(proxy(" proxy ", 8080, Some(" ana "))),
            proxy("proxy", 8080, Some("ana"))
        );
        assert_eq!(
            applied(proxy("proxy", 8080, Some(" "))),
            proxy("proxy", 8080, None)
        );
        assert_eq!(
            applied(mark(" Producción ", " ", " red ")),
            mark("Producción", "Producción", "red")
        );
        let typed = Settings {
            user: Some(String::new()),
            term: Some(String::new()),
            mosh_server: Some(" ".into()),
            encoding: Some(" ISO-8859-1 ".into()),
            terminal_scheme: Some(" ".into()),
            startup_snippet: Some(" ".into()),
            ..Settings::default()
        };
        let tidy = Settings {
            encoding: Some("iso-8859-1".into()),
            // Empty is a choice for these two, over a group's.
            terminal_scheme: Some(String::new()),
            startup_snippet: Some(String::new()),
            ..Settings::default()
        };
        assert_eq!(applied(typed), tidy);
        let blank = Settings {
            encoding: Some(" ".into()),
            ..Settings::default()
        };
        assert_eq!(applied(blank), Settings::default());
    }

    /// Saving from the editor keeps what a newer version wrote, also inside
    /// a jump, the proxy server, the mark and the serial port: the editor
    /// only knows the rest.
    #[test]
    fn saving_keeps_what_a_newer_version_wrote_inside() {
        let future = || {
            let mut extra = Extra::new();
            extra.insert("future".into(), true.into());
            extra
        };
        let mut settings = Settings {
            route: Some(Route::Jump(vec![Jump::Address {
                host: "bastion".into(),
                user: None,
                port: None,
                extra: future(),
            }])),
            proxy: Some(Proxy::Socks5(ProxyServer {
                host: "proxy".into(),
                port: 1080,
                user: None,
                extra: future(),
            })),
            environment: Some(Environment::Mark(EnvironmentMark {
                name: "Producción".into(),
                short: "prod".into(),
                color: "red".into(),
                extra: future(),
            })),
            serial: Some(SerialLine {
                extra: future(),
                ..SerialLine::default()
            }),
            extra: future(),
            ..Settings::default()
        };
        let mut edit = settings.known();
        let Some(Route::Jump(jumps)) = &mut edit.route else {
            panic!("no jumps")
        };
        jumps.insert(
            0,
            Jump::Address {
                host: "first".into(),
                user: None,
                port: None,
                extra: Extra::new(),
            },
        );
        let Some(Proxy::Socks5(proxy)) = &mut edit.proxy else {
            panic!("no proxy")
        };
        proxy.port = 1081;
        let Some(Environment::Mark(mark)) = &mut edit.environment else {
            panic!("no mark")
        };
        mark.color = "orange".into();
        edit.serial.as_mut().unwrap().baud = 19_200;

        apply(edit, &mut settings).unwrap();
        let Some(Route::Jump(jumps)) = &settings.route else {
            panic!("no jumps")
        };
        assert!(matches!(&jumps[0], Jump::Address { extra, .. } if extra.is_empty()));
        assert!(matches!(&jumps[1], Jump::Address { extra, .. } if *extra == future()));
        let Some(Proxy::Socks5(proxy)) = &settings.proxy else {
            panic!("no proxy")
        };
        assert_eq!((proxy.port, &proxy.extra), (1081, &future()));
        let Some(Environment::Mark(mark)) = &settings.environment else {
            panic!("no mark")
        };
        assert_eq!((mark.color.as_str(), &mark.extra), ("orange", &future()));
        let serial = settings.serial.as_ref().unwrap();
        assert_eq!((serial.baud, &serial.extra), (19_200, &future()));
        assert_eq!(settings.extra, future());
    }

    /// They come from `~/.ssh/config` and no editor shows them: an edit
    /// without them does not take them away.
    #[test]
    fn saving_keeps_what_no_editor_shows() {
        let stored = Settings {
            known_hosts_files: Some(vec!["~/.ssh/known_hosts_lab".into()]),
            global_known_hosts_files: Some(vec![]),
            ..Settings::default()
        };
        let mut s = stored.clone();
        apply(Settings::default(), &mut s).unwrap();
        assert_eq!(s, stored);
    }
}
