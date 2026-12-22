//! A connection that drops while the vault is locked waits for it: the
//! plan of the next attempt is in there. Against a Telnet server of the
//! test's own, so it runs everywhere; `servers.rs` has it over SSH and SFTP.

use std::net::{TcpListener, TcpStream};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use openward_app::vault::Vault;
use openward_app::vault::proto::{Data, Host, ItemId, Protocol, Settings};
use openward_app::{App, Event, EventSink, Failure, Local, Terminal};

const PASSWORD: &[u8] = b"public password";

struct Ui(Mutex<Sender<Event>>);

impl EventSink for Ui {
    fn send(&self, event: Event) {
        let _ = self.0.lock().unwrap().send(event);
    }
}

/// Accepts connections and keeps them until told to cut the last one.
struct Server {
    port: u16,
    streams: Receiver<TcpStream>,
}

impl Server {
    fn new() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let (tx, streams) = channel();
        std::thread::spawn(move || {
            while let Ok((stream, _)) = listener.accept() {
                if tx.send(stream).is_err() {
                    return;
                }
            }
        });
        Self { port, streams }
    }

    fn accepted(&self) -> TcpStream {
        self.streams.recv_timeout(Duration::from_secs(10)).unwrap()
    }

    /// Closes it with what the client sent unread: a reset, as a network
    /// that goes away, not an end of the session.
    fn cut(stream: TcpStream) {
        stream.peek(&mut [0]).unwrap();
        drop(stream);
    }
}

struct Fixture {
    app: Arc<App>,
    server: Server,
    host: ItemId,
    term: Arc<Terminal>,
    events: Receiver<Event>,
    dir: tempfile::TempDir,
}

impl Fixture {
    /// Connected to the server, with an encrypted vault that is open.
    fn connected() -> (Self, TcpStream) {
        let dir = tempfile::tempdir().unwrap();
        drop(
            Vault::create_encrypted(
                &dir.path().join("vault.db"),
                PASSWORD,
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
            )
            .unwrap(),
        );
        let local = Local {
            home: dir.path().into(),
            user: "nobody".into(),
            ssh_dir: dir.path().join(".ssh"),
            system_ssh_dir: dir.path().join("etc-ssh"),
            agent: None,
        };
        let app = Arc::new(App::open_as(dir.path(), local).unwrap());
        app.security().unlock(PASSWORD).unwrap();
        let server = Server::new();
        let host = app
            .vault()
            .create(Data::Host(Host {
                label: "switch".into(),
                address: "127.0.0.1".into(),
                settings: Settings {
                    protocol: Some(Protocol::Telnet),
                    port: Some(server.port),
                    ..Settings::default()
                },
                ..Host::default()
            }))
            .unwrap();
        let term = app.terminal(80, 24, 100);
        let (tx, events) = channel();
        app.connect(&term, host, Arc::new(Ui(Mutex::new(tx))))
            .unwrap();
        let stream = server.accepted();
        let f = Self {
            app,
            server,
            host,
            term,
            events,
            dir,
        };
        f.until("connected", |e| matches!(e, Event::Connected(_)));
        (f, stream)
    }

    /// The events up to the first one that is `wanted`; never a close.
    fn until(&self, what: &str, wanted: impl Fn(&Event) -> bool) -> Vec<Event> {
        let deadline = Instant::now() + Duration::from_secs(20);
        let mut seen = Vec::new();
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            let event = self
                .events
                .recv_timeout(left)
                .unwrap_or_else(|_| panic!("not {what}: {seen:?}"));
            let found = wanted(&event);
            assert!(
                found || !matches!(event, Event::Closed { .. }),
                "closed: {event:?}"
            );
            seen.push(event);
            if found {
                return seen;
            }
        }
    }

    /// What arrives in `time`.
    fn during(&self, time: Duration) -> Vec<Event> {
        std::thread::sleep(time);
        self.events.try_iter().collect()
    }
}

#[test]
fn a_connection_lost_with_the_vault_locked_comes_back_when_it_opens() {
    let (f, stream) = Fixture::connected();
    f.app.lock_vault().unwrap();
    Server::cut(stream);
    // Longer than the first attempts' wait: none is made, nor counted, and
    // it is said once.
    let locked = f.during(Duration::from_secs(4));
    let waiting = locked
        .iter()
        .filter(|e| {
            matches!(
                e,
                Event::AwaitingUnlock {
                    reason: Failure::Network { .. }
                }
            )
        })
        .count();
    assert_eq!(waiting, 1, "{locked:?}");
    assert!(
        !locked
            .iter()
            .any(|e| matches!(e, Event::Closed { .. } | Event::Reconnecting { .. })),
        "{locked:?}"
    );
    f.app.security().unlock(PASSWORD).unwrap();
    let back = f.until("back", |e| matches!(e, Event::Connected(_)));
    assert!(
        !back.iter().any(|e| matches!(e, Event::Reconnecting { .. })),
        "{back:?}"
    );
    let _stream = f.server.accepted();
}

/// Locked while it counts down to an attempt: that one waits, too.
#[test]
fn locking_between_attempts_spends_none() {
    let (f, stream) = Fixture::connected();
    Server::cut(stream);
    f.until("lost", |e| {
        matches!(e, Event::Reconnecting { attempt: 1, .. })
    });
    f.app.lock_vault().unwrap();
    f.until("waiting", |e| matches!(e, Event::AwaitingUnlock { .. }));
    f.app.security().unlock(PASSWORD).unwrap();
    f.until("back", |e| matches!(e, Event::Connected(_)));
    // Up again: the count starts over.
    Server::cut(f.server.accepted());
    f.until("lost again", |e| {
        matches!(e, Event::Reconnecting { attempt: 1, .. })
    });
}

/// Not the same as a host that is not there any more: that one closes, and
/// says why.
#[test]
fn a_host_deleted_while_its_connection_is_down_closes_it() {
    for locked in [false, true] {
        let (f, stream) = Fixture::connected();
        if locked {
            f.app.lock_vault().unwrap();
            Server::cut(stream);
            f.until("waiting", |e| matches!(e, Event::AwaitingUnlock { .. }));
            // Gone by the time it opens.
            rusqlite::Connection::open(f.dir.path().join("vault.db"))
                .unwrap()
                .execute(
                    "DELETE FROM items WHERE item_id = ?1",
                    [f.host.as_bytes().as_slice()],
                )
                .unwrap();
            f.app.security().unlock(PASSWORD).unwrap();
        } else {
            f.app.vault().delete(f.host).unwrap();
            Server::cut(stream);
        }
        let last = f.until("closed", |e| matches!(e, Event::Closed { .. }));
        assert!(
            matches!(
                last.last(),
                Some(Event::Closed {
                    failure: Some(Failure::HostDeleted { label }),
                    ..
                }) if label == "switch"
            ),
            "{last:?}"
        );
    }
}

/// Its terminal is gone by the time the vault opens: nobody waits for it.
#[test]
fn a_closed_terminal_does_not_come_back() {
    let (mut f, stream) = Fixture::connected();
    f.app.lock_vault().unwrap();
    Server::cut(stream);
    f.until("waiting", |e| matches!(e, Event::AwaitingUnlock { .. }));
    f.term = f.app.terminal(80, 24, 100);
    f.app.security().unlock(PASSWORD).unwrap();
    std::thread::sleep(Duration::from_millis(500));
    assert!(f.server.streams.try_recv().is_err());
}
