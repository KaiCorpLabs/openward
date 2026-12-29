//! How a shell ends and what it starts in, as a server tells it. Against an
//! SSH server of the test's own, so it runs everywhere.

use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use openward_app::events::Persistence;
use openward_app::vault::proto::{Agent, Data, Host, HostKeyPolicy, Settings};
use openward_app::{App, Event, EventSink, Failure, Local};
use openward_ssh::russh::keys::{Algorithm, PrivateKey};
use openward_ssh::russh::{self, Channel, ChannelId, Sig, server};

struct Ui(Mutex<Sender<Event>>);

impl EventSink for Ui {
    fn send(&self, event: Event) {
        let _ = self.0.lock().unwrap().send(event);
    }
}

/// How the program in a session ends.
#[derive(Clone)]
enum End {
    Status(u32),
    Signal(Sig),
    /// It closes, and says no more.
    Silent,
}

/// Lets anyone in. Its shells end at once as `shell`, and any command with
/// the status `command`.
#[derive(Clone)]
struct Server {
    shell: End,
    command: u32,
}

impl Server {
    fn end(
        channel: ChannelId,
        end: End,
        session: &mut server::Session,
    ) -> Result<(), russh::Error> {
        session.channel_success(channel)?;
        let handle = session.handle();
        tokio::spawn(async move {
            // The client may be gone already: it has what it wanted.
            let _ = match end {
                End::Status(status) => handle.exit_status_request(channel, status).await,
                End::Signal(signal) => {
                    let (message, language) = (String::new(), String::new());
                    handle
                        .exit_signal_request(channel, signal, false, message, language)
                        .await
                }
                End::Silent => Ok(()),
            };
            let _ = handle.close(channel).await;
        });
        Ok(())
    }
}

impl server::Handler for Server {
    type Error = russh::Error;

    async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
        Ok(server::Auth::Accept)
    }

    async fn channel_open_session(
        &mut self,
        _: Channel<server::Msg>,
        reply: server::ChannelOpenHandle,
        _: &mut server::Session,
    ) -> Result<(), Self::Error> {
        reply.accept().await;
        Ok(())
    }

    async fn pty_request(
        &mut self,
        channel: ChannelId,
        _: &str,
        _: u32,
        _: u32,
        _: u32,
        _: u32,
        _: &[(russh::Pty, u32)],
        session: &mut server::Session,
    ) -> Result<(), Self::Error> {
        session.channel_success(channel)
    }

    async fn shell_request(
        &mut self,
        channel: ChannelId,
        session: &mut server::Session,
    ) -> Result<(), Self::Error> {
        Self::end(channel, self.shell.clone(), session)
    }

    async fn exec_request(
        &mut self,
        channel: ChannelId,
        _: &[u8],
        session: &mut server::Session,
    ) -> Result<(), Self::Error> {
        Self::end(channel, End::Status(self.command), session)
    }
}

/// What a session with `server` tells, until it closes.
fn session(server: Server, persistent: bool) -> Vec<Event> {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let listener = runtime
        .block_on(tokio::net::TcpListener::bind("127.0.0.1:0"))
        .unwrap();
    let port = listener.local_addr().unwrap().port();
    let config = Arc::new(server::Config {
        keys: vec![PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap()],
        ..Default::default()
    });
    runtime.spawn(async move {
        while let Ok((stream, _)) = listener.accept().await {
            let (config, server) = (Arc::clone(&config), server.clone());
            tokio::spawn(async move {
                if let Ok(session) = server::run_stream(config, stream, server).await {
                    let _ = session.await;
                }
            });
        }
    });

    let dir = tempfile::tempdir().unwrap();
    let local = Local {
        home: dir.path().into(),
        user: "nobody".into(),
        ssh_dir: dir.path().join(".ssh"),
        system_ssh_dir: dir.path().join("etc-ssh"),
        agent: None,
    };
    let app = App::open_as(&dir.path().join("data"), local).unwrap();
    let host = app
        .vault()
        .create(Data::Host(Host {
            label: "web".into(),
            address: "127.0.0.1".into(),
            settings: Settings {
                user: Some("demo".into()),
                port: Some(port),
                agent: Some(Agent::Off),
                host_key_policy: Some(HostKeyPolicy::AcceptNew),
                persistent_session: Some(persistent),
                ..Settings::default()
            },
            ..Host::default()
        }))
        .unwrap();
    let term = app.terminal(80, 24, 100);
    let (tx, rx) = channel();
    app.connect(&term, host, Arc::new(Ui(Mutex::new(tx))))
        .unwrap();
    until_closed(&rx)
}

fn until_closed(rx: &Receiver<Event>) -> Vec<Event> {
    let mut seen = Vec::new();
    while !matches!(seen.last(), Some(Event::Closed { .. })) {
        match rx.recv_timeout(Duration::from_secs(30)) {
            Ok(event) => seen.push(event),
            Err(e) => panic!("not closed ({e}): {seen:?}"),
        }
    }
    seen
}

/// CX-116: one ended by a signal says which, and is told from one that ended
/// by itself and from one of which nothing is said.
#[test]
fn a_shell_that_a_signal_ended_says_which() {
    let ended = |shell| {
        let server = Server { shell, command: 1 };
        match session(server, false).pop() {
            Some(Event::Closed {
                exit_code,
                signal,
                failure,
            }) => (exit_code, signal, failure),
            other => panic!("{other:?}"),
        }
    };
    let none: Option<Failure> = None;
    assert_eq!(ended(End::Status(0)), (Some(0), None, none.clone()));
    assert_eq!(ended(End::Silent), (None, None, none.clone()));
    assert_eq!(
        ended(End::Signal(Sig::KILL)),
        (None, Some("KILL".to_owned()), none.clone())
    );
    // As OpenSSH calls those that the protocol has no name for.
    let other = "SYS@openssh.com".to_owned();
    assert_eq!(
        ended(End::Signal(Sig::Custom(other.clone()))),
        (None, Some(other), none)
    );
}

/// ROW-4: a server that runs no `sh` does not say that it has no tmux.
#[test]
fn a_server_that_cannot_say_whether_it_has_tmux_opens_an_ordinary_shell() {
    for (command, state) in [(3, Persistence::NoTmux), (127, Persistence::Unknown)] {
        let shell = End::Status(0);
        let events = session(Server { shell, command }, true);
        let told: Vec<_> = events
            .iter()
            .filter_map(|e| match e {
                Event::Persistent { state, .. } => Some(*state),
                _ => None,
            })
            .collect();
        assert_eq!(told, [state], "{events:?}");
        assert!(
            events.iter().any(|e| matches!(e, Event::Connected(_))),
            "{events:?}"
        );
    }
}
