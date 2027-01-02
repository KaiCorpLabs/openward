//! A server that asks for what nobody offered it, or that leaves unanswered
//! what it was asked.

mod local_agent;

use std::sync::{Arc, Mutex};
use std::time::Duration;

use tokio::net::TcpListener;
use tokio::time::timeout;
use vaelik_ssh::client::{self, Hop, Options, Session, Target};
use vaelik_ssh::known_hosts::{KnownHosts, Unknown};
use vaelik_ssh::russh::keys::{Algorithm, PrivateKey};
use vaelik_ssh::russh::{self, Channel, ChannelId, server};

/// Only a hang spends it.
const PATIENCE: Duration = Duration::from_secs(60);

/// Lets anyone in, says «here» to any command, and never says whether there
/// is SFTP.
#[derive(Default)]
struct Server {
    /// What it says before login.
    banner: Option<String>,
    /// It leaves whoever asks for a session waiting, with these.
    keeps: Option<Vec<server::ChannelOpenHandle>>,
}

impl server::Handler for Server {
    type Error = russh::Error;

    async fn authentication_banner(&mut self) -> Result<Option<String>, Self::Error> {
        Ok(self.banner.clone())
    }

    async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
        Ok(server::Auth::Accept)
    }

    async fn channel_open_session(
        &mut self,
        _: Channel<server::Msg>,
        reply: server::ChannelOpenHandle,
        _: &mut server::Session,
    ) -> Result<(), Self::Error> {
        match &mut self.keeps {
            Some(kept) => kept.push(reply),
            None => reply.accept().await,
        }
        Ok(())
    }

    /// The client is waiting by now: its time goes by at once.
    async fn subsystem_request(
        &mut self,
        _: ChannelId,
        _: &str,
        _: &mut server::Session,
    ) -> Result<(), Self::Error> {
        tokio::time::pause();
        Ok(())
    }

    async fn agent_request(
        &mut self,
        _: ChannelId,
        _: &mut server::Session,
    ) -> Result<bool, Self::Error> {
        Ok(true)
    }

    async fn exec_request(
        &mut self,
        channel: ChannelId,
        _: &[u8],
        session: &mut server::Session,
    ) -> Result<(), Self::Error> {
        session.channel_success(channel)?;
        let handle = session.handle();
        tokio::spawn(async move {
            handle.data(channel, "here").await.unwrap();
            handle.exit_status_request(channel, 0).await.unwrap();
            handle.close(channel).await.unwrap();
        });
        Ok(())
    }
}

fn options() -> Options {
    Options {
        user: "test".into(),
        known_hosts: Arc::new(Mutex::new(KnownHosts::parse("", Unknown::Learn))),
        host_certificates: false,
        legacy_host_keys: false,
        connect_timeout: Some(Duration::from_secs(5)),
        keepalive: None,
        agent_forward: None,
        on_untrusted: None,
        on_banner: None,
    }
}

/// Logged in to `server`, and what the server does its asking with.
async fn logged_in(server: Server, opts: &Options) -> (Session, server::Handle) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let config = Arc::new(server::Config {
        keys: vec![PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap()],
        ..Default::default()
    });
    let (tell, told) = tokio::sync::oneshot::channel();
    tokio::spawn(async move {
        let (stream, _) = listener.accept().await.unwrap();
        let session = server::run_stream(config, stream, server).await.unwrap();
        let _ = tell.send(session.handle());
        let _ = session.await;
    });
    let mut session = client::open(&Target::new("127.0.0.1", port), Hop::Tcp, opts)
        .await
        .unwrap();
    assert!(session.auth_none("test").await.unwrap().success());
    (session, told.await.unwrap())
}

/// CX-122: russh takes all of these unless it is told not to.
#[tokio::test]
async fn channels_that_nobody_asked_for_are_refused() {
    let (session, server) = logged_in(Server::default(), &options()).await;
    let opened = timeout(PATIENCE, async {
        [
            ("session", server.channel_open_session().await.is_ok()),
            (
                "x11",
                server.channel_open_x11("127.0.0.1", 6000).await.is_ok(),
            ),
            (
                "direct-tcpip",
                server
                    .channel_open_direct_tcpip("127.0.0.1", 22, "127.0.0.1", 1)
                    .await
                    .is_ok(),
            ),
            (
                "direct-streamlocal",
                server
                    .channel_open_direct_streamlocal("/run/x")
                    .await
                    .is_ok(),
            ),
            (
                "forwarded-streamlocal",
                server
                    .channel_open_forwarded_streamlocal("/run/x")
                    .await
                    .is_ok(),
            ),
            (
                "forwarded-tcpip",
                server
                    .channel_open_forwarded_tcpip("127.0.0.1", 8080, "127.0.0.1", 1)
                    .await
                    .is_ok(),
            ),
            ("agent", server.channel_open_agent().await.is_ok()),
        ]
    })
    .await
    .expect("each has its answer");
    for (kind, opened) in opened {
        assert!(!opened, "{kind}");
    }
    // And the connection goes on.
    assert_eq!(session.exec("anything").await.unwrap().text(), "here");
}

mod agent {
    use super::local_agent::{Listener, place};
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    /// An agent that says back what it hears, and where it is.
    fn echo(dir: &tempfile::TempDir) -> std::path::PathBuf {
        let socket = place(dir);
        let mut listener = Listener::bind(&socket).unwrap();
        tokio::spawn(async move {
            while let Ok(stream) = listener.accept().await {
                tokio::spawn(async move {
                    let (mut read, mut write) = tokio::io::split(stream);
                    let _ = tokio::io::copy(&mut read, &mut write).await;
                });
            }
        });
        socket
    }

    /// CX-121: the host lets the agent go, but only a session that asks for
    /// it takes it there. From then on it is the whole connection's, as a
    /// server gives later sessions the first one's.
    #[tokio::test]
    async fn the_agent_goes_only_once_a_session_asks_for_it() {
        let dir = tempfile::tempdir().unwrap();
        let opts = Options {
            agent_forward: Some(echo(&dir)),
            ..options()
        };
        let (session, server) = logged_in(Server::default(), &opts).await;
        session.exec("anything").await.unwrap();
        assert!(server.channel_open_agent().await.is_err(), "nobody asked");

        let shell = session
            .shell_with("xterm", 80, 24, &[], true)
            .await
            .unwrap();
        for _ in 0..2 {
            let channel = timeout(PATIENCE, server.channel_open_agent())
                .await
                .expect("an answer")
                .expect("a session asked");
            let mut stream = channel.into_stream();
            stream.write_all(b"sign").await.unwrap();
            let mut said = [0; 4];
            timeout(PATIENCE, stream.read_exact(&mut said))
                .await
                .expect("the agent's answer")
                .unwrap();
            assert_eq!(&said, b"sign");
        }
        drop(shell);
    }

    /// Whoever asks at the other end is told, not left waiting.
    #[tokio::test]
    async fn an_agent_that_is_not_there_is_said() {
        let dir = tempfile::tempdir().unwrap();
        let opts = Options {
            agent_forward: Some(place(&dir)),
            ..options()
        };
        let (session, server) = logged_in(Server::default(), &opts).await;
        let _shell = session
            .shell_with("xterm", 80, 24, &[], true)
            .await
            .unwrap();
        let opened = timeout(PATIENCE, server.channel_open_agent())
            .await
            .expect("an answer");
        assert!(opened.is_err());
    }

    /// A server cannot take up all it likes, and what it lets go of is there
    /// to use again.
    #[tokio::test]
    async fn so_many_at_once_and_no_more() {
        let dir = tempfile::tempdir().unwrap();
        let opts = Options {
            agent_forward: Some(echo(&dir)),
            ..options()
        };
        let (session, server) = logged_in(Server::default(), &opts).await;
        let _shell = session
            .shell_with("xterm", 80, 24, &[], true)
            .await
            .unwrap();
        let mut open = Vec::new();
        timeout(PATIENCE, async {
            while let Ok(channel) = server.channel_open_agent().await {
                open.push(channel);
                assert!(open.len() <= 64, "there is no end to them");
            }
            assert_eq!(open.len(), 64);
            open.pop().unwrap().close().await.unwrap();
            while server.channel_open_agent().await.is_err() {}
        })
        .await
        .expect("each has its answer");
    }
}

/// CX-130: what it says before login is heard, as text and nothing else.
#[tokio::test]
async fn what_a_server_says_before_login_is_heard() {
    let heard = Arc::new(Mutex::new(Vec::new()));
    let hears = Arc::clone(&heard);
    let opts = Options {
        on_banner: Some(Arc::new(move |said: String| {
            hears.lock().unwrap().push(said)
        })),
        ..options()
    };
    let server = Server {
        banner: Some(
            "Authorised use only.\r\n\x1b]0;x\x07Maintenance on \u{202e}Friday\r\n".into(),
        ),
        ..Default::default()
    };
    let (session, _) = logged_in(server, &opts).await;
    let said = "Authorised use only.\n]0;xMaintenance on Friday";
    assert_eq!(session.banner().as_deref(), Some(said));
    assert_eq!(*heard.lock().unwrap(), [said]);
}

/// SSH does not say what an answer is to, so a server that skips a question
/// shifts all that come after it. Any of them shows that it is there.
#[tokio::test]
async fn what_it_answers_is_heard() {
    let (session, _) = logged_in(Server::default(), &options()).await;
    assert!(session.last_heard().is_none());
    assert!(timeout(PATIENCE, session.ping()).await.expect("an answer"));
    assert!(session.last_heard().is_some());
}

fn no_answer(e: &vaelik_ssh::Error) -> bool {
    matches!(e, vaelik_ssh::Error::NoAnswer(_))
}

/// CX-127: logged in, and then nothing: it does not wait for ever.
#[tokio::test]
async fn a_server_that_never_opens_a_session_is_given_up_on() {
    let server = Server {
        keeps: Some(Vec::new()),
        ..Default::default()
    };
    let (session, _) = logged_in(server, &options()).await;
    tokio::time::pause();
    let shell = timeout(PATIENCE, session.shell_with("xterm", 80, 24, &[], false))
        .await
        .expect("it gives up");
    assert!(no_answer(&shell.err().expect("no session")));
}

#[tokio::test]
async fn a_server_that_does_not_say_whether_it_has_sftp_is_given_up_on() {
    let (session, _) = logged_in(Server::default(), &options()).await;
    let sftp = timeout(PATIENCE, session.sftp())
        .await
        .expect("it gives up");
    assert!(no_answer(&sftp.err().expect("no SFTP")));
    tokio::time::resume();
    // The connection is good for something else.
    assert_eq!(session.exec("anything").await.unwrap().text(), "here");
}

/// CX-131: a server that says who it is and nothing else. The attempt ends,
/// and so does its connection.
#[tokio::test]
async fn a_server_that_goes_quiet_is_hung_up_on() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let server = tokio::spawn(async move {
        let (mut stream, _) = listener.accept().await.unwrap();
        stream.write_all(b"SSH-2.0-quiet\r\n").await.unwrap();
        // Until the other end goes, in whatever way.
        let _ = stream.read_to_end(&mut Vec::new()).await;
    });
    let opts = Options {
        connect_timeout: Some(Duration::from_secs(1)),
        ..options()
    };
    let opened = client::open(&Target::new("127.0.0.1", port), Hop::Tcp, &opts).await;
    let failed = opened.err().expect("nobody there");
    assert!(no_answer(&failed), "{failed:?}");
    timeout(PATIENCE, server)
        .await
        .expect("the connection is closed")
        .unwrap();
}
