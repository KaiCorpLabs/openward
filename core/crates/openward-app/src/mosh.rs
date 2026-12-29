//! Mosh on desktop, with the programs of the mosh project itself (GPL) run
//! apart, never linked: SSH starts `mosh-server` on the server, which says
//! `MOSH CONNECT <port> <key>`, and the installed `mosh-client` carries the
//! session over UDP in the terminal's PTY, with the key in `MOSH_KEY`
//! (ADR-009, revised for desktop in P1 of docs/plan/community.md).
//!
//! When it cannot (no `mosh-client` here, no `mosh-server` there, no UDP
//! getting through), the session goes on over SSH, in tmux.

use std::net::SocketAddr;
use std::time::Duration;

/// How long the server has to start and say where to connect.
pub(crate) const SERVER_START: Duration = Duration::from_secs(15);

/// Keep SSH through the 15-second handshake and up to 10 seconds of shutdown
/// retries in Mosh 1.4, with margin for draining the final diagnostic.
pub(crate) const UDP_WAIT: Duration = Duration::from_secs(30);

/// The client's final failed-handshake diagnostic. Its earlier "Nothing
/// received" overlay is transient: a slow successful handshake also shows it.
pub(crate) const CONNECTION_FAILED: &str = "mosh did not make a successful connection to";

/// What the client starts its own notices with, on the first row of its
/// screen: until the server answers there is nothing else on it.
const NOTICE: &str = "mosh: ";

/// Whether `screen`, the client's, has something that came from the server.
pub(crate) fn heard(screen: &str) -> bool {
    // The start of one too: it can come in two reads.
    let notice = |line: &str| line.starts_with(NOTICE) || NOTICE.starts_with(line);
    screen
        .lines()
        .enumerate()
        .any(|(row, line)| !line.trim().is_empty() && !(row == 0 && notice(line)))
}

#[derive(Debug, PartialEq, Eq)]
pub(crate) enum ClientStart {
    Exited(Option<u32>),
    NoUdp,
    KeepMosh,
}

/// Watch the local client's initial period while SSH can still take over.
/// `up` is called once, when Mosh got in: its server's screen is there, or
/// the period went by without a failure.
pub(crate) async fn client_start(
    program: &mut crate::terminal::Program,
    up: impl FnOnce(),
) -> ClientStart {
    /// Never, if the client went without telling.
    async fn told(by: &mut tokio::sync::oneshot::Receiver<()>) {
        if by.await.is_err() {
            std::future::pending::<()>().await;
        }
    }
    let failed = told(&mut program.seen);
    let heard = told(&mut program.up);
    let wait = tokio::time::sleep(UDP_WAIT);
    tokio::pin!(failed, heard, wait);
    let mut up = Some(up);
    loop {
        tokio::select! {
            // The reader sends the final diagnostic before the exit notification.
            // Even when both are ready, a failed handshake must still use SSH.
            biased;
            // Once it is up, that text is something its shell shows: another
            // Mosh that failed there, a log.
            () = &mut failed, if up.is_some() => return ClientStart::NoUdp,
            ended = &mut program.exited => return ClientStart::Exited(ended.ok().flatten()),
            () = &mut heard, if up.is_some() => {
                if let Some(up) = up.take() {
                    up();
                }
            }
            () = &mut wait => {
                // A shell that prints nothing: nothing says that it failed.
                if let Some(up) = up.take() {
                    up();
                }
                return ClientStart::KeepMosh;
            }
        }
    }
}

/// A server left with nobody (the laptop never woke up) ends after a week
/// without word from its client.
const NETWORK_TIMEOUT_SECS: u32 = 7 * 24 * 3600;

/// The command that starts the server: `program` (`mosh-server` unless
/// the host says where it is), in UTF-8, which it needs, whichever of the
/// two usual locales the server has. `bind_ssh`: listen only on the
/// address the SSH connection came to (it goes straight there: that is
/// where the client will send its packets).
pub(crate) fn server_command(program: &str, bind_ssh: bool) -> String {
    let program = shell_word(program);
    let bind = if bind_ssh { " -s" } else { "" };
    let start = |locale: &str| {
        format!(
            "MOSH_SERVER_NETWORK_TMOUT={NETWORK_TIMEOUT_SECS} {program} new{bind} -c 256 -l LANG={locale}"
        )
    };
    format!("{} 2>&1 || {} 2>&1", start("C.UTF-8"), start("en_US.UTF-8"))
}

/// Where the packets go when SSH did not go straight to `host`, which has to
/// be looked up here.
pub(crate) async fn look_up(host: &str, port: u16) -> Option<SocketAddr> {
    let found: Vec<_> = tokio::net::lookup_host((host, port)).await.ok()?.collect();
    choose(&found, crate::way_out::leads_to)
}

/// The one of `found` that there is a way to, IPv4 first, as Mosh's own
/// script does unless told otherwise (`--family=prefer-inet`): a server that
/// is not told where to listen may do so over IPv4 only.
fn choose(found: &[SocketAddr], leads_to: impl Fn(SocketAddr) -> bool) -> Option<SocketAddr> {
    let (v4, v6): (Vec<_>, Vec<_>) = found.iter().copied().partition(SocketAddr::is_ipv4);
    let mut all = v4.into_iter().chain(v6);
    let first = all.clone().next();
    all.find(|a| leads_to(*a)).or(first)
}

/// `to` as `mosh-client` takes it: a number, with the interface it is on
/// where that is part of it (`fe80::1%4`).
pub(crate) fn client_address(to: SocketAddr) -> String {
    match to {
        SocketAddr::V6(v6) if v6.scope_id() != 0 => format!("{}%{}", v6.ip(), v6.scope_id()),
        _ => to.ip().to_string(),
    }
}

/// A word the shell takes as it is: quoted unless it is plain.
fn shell_word(word: &str) -> String {
    let plain = !word.is_empty()
        && word
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "/._-~+".contains(c));
    if plain {
        word.to_owned()
    } else {
        format!("'{}'", word.replace('\'', r"'\''"))
    }
}

/// `MOSH CONNECT <port> <key>`, from what the server wrote.
pub(crate) fn connect_line(output: &str) -> Option<(u16, String)> {
    output.lines().find_map(|line| {
        let mut words = line.split_whitespace();
        match (words.next(), words.next(), words.next(), words.next()) {
            (Some("MOSH"), Some("CONNECT"), Some(port), Some(key)) => {
                let port = port.parse().ok()?;
                let ok = key.len() >= 16
                    && key
                        .chars()
                        .all(|c| c.is_ascii_alphanumeric() || "+/=".contains(c));
                ok.then(|| (port, key.to_owned()))
            }
            _ => None,
        }
    })
}

/// Why the server did not start, from what it wrote and how it ended.
pub(crate) fn server_problem(output: &str, status: Option<u32>) -> crate::events::MoshFallback {
    use crate::events::MoshFallback;
    let text = output.to_lowercase();
    if status == Some(127) || text.contains("command not found") || text.contains("not found") {
        MoshFallback::NoServer
    } else {
        let said: Vec<&str> = output
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty())
            .collect();
        MoshFallback::Other(said.last().copied().unwrap_or("no answer").to_owned())
    }
}

/// Whether `window` (the last bytes seen, with room for a needle cut in
/// two) holds `needle`.
pub(crate) fn seen(window: &[u8], needle: &str) -> bool {
    window.windows(needle.len()).any(|w| w == needle.as_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::events::MoshFallback;

    #[cfg(unix)]
    #[tokio::test]
    async fn a_transient_connecting_banner_does_not_replace_a_working_session() {
        let term = crate::Terminal::new(100, 8, 100);
        let mut program = term
            .run_program(
                openward_pty::Spawn {
                    program: Some("/bin/sh".into()),
                    args: vec![
                        "-c".into(),
                        "printf 'Nothing received from server on UDP port 60001.\\r\\n'; sleep 0.1; printf '\\033[2J\\033[Hconnected\\r\\n'; exit 0".into(),
                    ],
                    cols: 100,
                    rows: 8,
                    ..Default::default()
                },
                CONNECTION_FAILED,
                || {},
            )
            .unwrap();
        assert_eq!(
            client_start(&mut program, || {}).await,
            ClientStart::Exited(Some(0))
        );
        assert!(term.screen_text().contains("connected"));
    }

    /// A client that draws as `mosh-client` does, on the alternate screen,
    /// what `script` prints.
    #[cfg(unix)]
    fn client(term: &std::sync::Arc<crate::Terminal>, script: &str) -> crate::terminal::Program {
        const WAITING: &str = "mosh: Nothing received from server on UDP port 60001.";
        let start = format!("printf '\\033[?1049h\\033[H\\033[2J{WAITING}'; ");
        term.run_program(
            openward_pty::Spawn {
                program: Some("/bin/sh".into()),
                args: vec!["-c".into(), start + script],
                cols: 100,
                rows: 8,
                ..Default::default()
            },
            CONNECTION_FAILED,
            || {},
        )
        .unwrap()
    }

    /// ROW-1: Mosh is up once its server's screen shows, and is watched on.
    #[cfg(unix)]
    #[tokio::test]
    async fn mosh_is_up_when_its_server_s_screen_shows() {
        let term = crate::Terminal::new(100, 8, 100);
        let mut program = client(&term, "printf '\\033[H\\033[2Jdemo$ '; read line; exit 5");
        let mut ups = 0;
        // It ends only when this is typed: not before it was up.
        let ended = client_start(&mut program, || {
            ups += 1;
            term.text("\n");
        })
        .await;
        assert_eq!((ended, ups), (ClientStart::Exited(Some(5)), 1));
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn a_client_that_never_heard_from_its_server_was_not_up() {
        let term = crate::Terminal::new(100, 8, 100);
        term.feed(b"demo$ from before\r\n");
        let mut program = client(
            &term,
            &format!(
                "printf '\\033[?1049l\\r\\n%s\\r\\n' '{CONNECTION_FAILED} 127.0.0.1:60001.'; exit 1"
            ),
        );
        let mut ups = 0;
        let ended = client_start(&mut program, || ups += 1).await;
        assert_eq!((ended, ups), (ClientStart::NoUdp, 0));
    }

    #[test]
    fn the_client_s_own_notices_are_not_its_server_s() {
        assert!(!heard(""));
        assert!(!heard("\n  \n"));
        assert!(!heard("mos"));
        assert!(!heard("mosh:"));
        for notice in [
            "mosh: Nothing received from server on UDP port 60001. [To quit: Ctrl-^ .]",
            "mosh: Timed out waiting for server... (15 s without contact.) [To quit: Ctrl-^ .]",
        ] {
            assert!(!heard(notice));
            assert!(!heard(&format!("{notice}\n\n")));
            assert!(heard(&format!("{notice}\ndemo$")));
        }
        assert!(heard("demo$"));
        assert!(heard("\n\nLast login: today"));
        // Not on its row: something that runs there.
        assert!(heard("\nmosh: command not found"));
    }

    #[test]
    fn where_the_packets_go() {
        let at = |a: &str| SocketAddr::new(a.parse().unwrap(), 60001);
        let (v6, v4, v4_b) = (at("2001:db8::1"), at("192.0.2.1"), at("192.0.2.2"));
        let all = [v6, v4, v4_b];
        assert_eq!(choose(&all, |_| true), Some(v4));
        assert_eq!(choose(&all, |a| a != v4), Some(v4_b));
        assert_eq!(choose(&all, |a| a.is_ipv6()), Some(v6));
        // No way to any: mosh-client will say so.
        assert_eq!(choose(&all, |_| false), Some(v4));
        assert_eq!(choose(&[], |_| true), None);
    }

    #[test]
    fn an_address_as_the_client_takes_it() {
        use std::net::SocketAddrV6;
        let at = |a: &str| SocketAddr::new(a.parse().unwrap(), 22);
        assert_eq!(client_address(at("192.0.2.1")), "192.0.2.1");
        assert_eq!(client_address(at("2001:db8::1")), "2001:db8::1");
        // One of this network only: without its interface it is nowhere.
        let near = SocketAddrV6::new("fe80::1".parse().unwrap(), 22, 0, 4);
        assert_eq!(client_address(near.into()), "fe80::1%4");
    }

    fn notifications() -> (
        tokio::sync::oneshot::Sender<()>,
        tokio::sync::oneshot::Sender<Option<u32>>,
        crate::terminal::Program,
    ) {
        let (warn, seen) = tokio::sync::oneshot::channel();
        let (end, exited) = tokio::sync::oneshot::channel();
        // Nothing of its server's shows.
        let (_, up) = tokio::sync::oneshot::channel();
        (warn, end, crate::terminal::Program { seen, up, exited })
    }

    /// Up at once, and once: the period goes on being watched.
    #[tokio::test(start_paused = true)]
    async fn a_mosh_that_is_up_is_said_once() {
        let (_warn, _end, mut program) = notifications();
        let (show, up) = tokio::sync::oneshot::channel();
        program.up = up;
        show.send(()).unwrap();
        let started = tokio::time::Instant::now();
        let mut ups = Vec::new();
        let ended = client_start(&mut program, || ups.push(started.elapsed())).await;
        assert_eq!(ended, ClientStart::KeepMosh);
        assert_eq!(ups, [Duration::ZERO]);
        assert_eq!(started.elapsed(), UDP_WAIT);
    }

    /// The words of a failure are only its client's until it is up: then they
    /// may be those of a Mosh run in its shell.
    #[tokio::test(start_paused = true)]
    async fn a_mosh_that_is_up_does_not_give_way_to_what_its_shell_shows() {
        let (warn, _end, mut program) = notifications();
        let (show, up) = tokio::sync::oneshot::channel();
        program.up = up;
        show.send(()).unwrap();
        let mut ups = 0;
        let ended = client_start(&mut program, || {
            ups += 1;
            warn.send(()).unwrap();
        })
        .await;
        assert_eq!((ended, ups), (ClientStart::KeepMosh, 1));
    }

    #[tokio::test]
    async fn a_failed_handshake_still_falls_back_when_exit_is_already_queued() {
        for code in [Some(1), Some(7), None].into_iter().cycle().take(64) {
            let (warn, end, mut program) = notifications();
            warn.send(()).unwrap();
            end.send(code).unwrap();
            let mut ups = 0;
            let ended = client_start(&mut program, || ups += 1).await;
            assert_eq!((ended, ups), (ClientStart::NoUdp, 0));
        }
    }

    #[tokio::test]
    async fn an_ended_client_without_a_failed_handshake_does_not_reopen_ssh() {
        for code in [Some(0), Some(7), None] {
            let (_warn, end, mut program) = notifications();
            end.send(code).unwrap();
            let mut ups = 0;
            let ended = client_start(&mut program, || ups += 1).await;
            assert_eq!((ended, ups), (ClientStart::Exited(code), 0));
        }
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn the_final_failed_handshake_diagnostic_from_a_process_uses_ssh() {
        let term = crate::Terminal::new(100, 8, 100);
        let mut program = term
            .run_program(
                openward_pty::Spawn {
                    program: Some("/bin/sh".into()),
                    args: vec![
                        "-c".into(),
                        format!("printf '%s\\r\\n' '{CONNECTION_FAILED} 127.0.0.1:60001.'; exit 1"),
                    ],
                    cols: 100,
                    rows: 8,
                    ..Default::default()
                },
                CONNECTION_FAILED,
                || {},
            )
            .unwrap();
        assert_eq!(client_start(&mut program, || {}).await, ClientStart::NoUdp);
    }

    #[tokio::test(start_paused = true)]
    async fn a_running_client_without_udp_still_falls_back_at_once() {
        let (warn, _end, mut program) = notifications();
        let started = tokio::time::Instant::now();
        warn.send(()).unwrap();
        assert_eq!(client_start(&mut program, || {}).await, ClientStart::NoUdp);
        assert_eq!(started.elapsed(), Duration::ZERO);
    }

    #[tokio::test(start_paused = true)]
    async fn no_warning_keeps_mosh_after_the_initial_wait() {
        let (_warn, _end, mut program) = notifications();
        let started = tokio::time::Instant::now();
        // A shell that prints nothing: only then is it taken as up.
        let mut ups = Vec::new();
        let ended = client_start(&mut program, || ups.push(started.elapsed())).await;
        assert_eq!(ended, ClientStart::KeepMosh);
        assert_eq!(ups, [UDP_WAIT]);
    }

    #[tokio::test(start_paused = true)]
    async fn a_closed_warning_channel_is_not_a_udp_failure() {
        let (warn, end, mut program) = notifications();
        drop(warn);
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(1)).await;
            end.send(Some(0)).unwrap();
        });
        assert_eq!(
            client_start(&mut program, || {}).await,
            ClientStart::Exited(Some(0))
        );
    }

    #[test]
    fn the_server_says_where_to_connect() {
        let out = "\r\nmosh-server (mosh 1.4.0) [build mosh 1.4.0]\r\nCopyright 2012 Keith Winstein\r\n\
                   \r\nMOSH CONNECT 60001 4NeCCgvZFe2RnPgrcU1PQw\r\n\r\n[mosh-server detached, pid = 4242]\r\n";
        assert_eq!(
            connect_line(out),
            Some((60001, "4NeCCgvZFe2RnPgrcU1PQw".to_owned()))
        );
        assert_eq!(connect_line("MOSH CONNECT x y"), None);
        assert_eq!(connect_line("MOSH CONNECT 60001 short"), None);
        assert_eq!(
            connect_line("MOSH CONNECT 60001 rm;-rf/ab;cdefghijklmn"),
            None
        );
    }

    #[test]
    fn the_command_quotes_what_it_must() {
        let c = server_command("mosh-server", true);
        assert!(c.starts_with(
            "MOSH_SERVER_NETWORK_TMOUT=604800 mosh-server new -s -c 256 -l LANG=C.UTF-8 2>&1 || "
        ));
        assert!(c.ends_with("LANG=en_US.UTF-8 2>&1"));
        assert!(!server_command("/opt/homebrew/bin/mosh-server", false).contains(" -s"));
        assert!(
            server_command("/Apps/My Mosh/mosh-server", false)
                .contains("'/Apps/My Mosh/mosh-server' new")
        );
        assert!(server_command("a'b", false).contains(r"'a'\''b' new"));
    }

    #[test]
    fn why_the_server_did_not_start() {
        assert_eq!(
            server_problem("sh: 1: mosh-server: not found", Some(127)),
            MoshFallback::NoServer
        );
        assert_eq!(
            server_problem(
                "mosh-server needs a UTF-8 native locale to run.\nUnfortunately, the locale environment variables currently specify\nthe character set \"ANSI_X3.4-1968\".",
                Some(1)
            ),
            MoshFallback::Other("the character set \"ANSI_X3.4-1968\".".into())
        );
    }

    #[test]
    fn a_needle_cut_in_two_is_seen() {
        let mut window = b"...mosh did not make a successful connec".to_vec();
        assert!(!seen(&window, CONNECTION_FAILED));
        window.extend(b"tion to 127.0.0.1:60001.");
        assert!(seen(&window, CONNECTION_FAILED));
    }
}
