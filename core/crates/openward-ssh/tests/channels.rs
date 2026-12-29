//! Several sessions over one connection: what one does not read does not stop
//! the others.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use openward_ssh::client::{self, Hop, Options, Target};
use openward_ssh::known_hosts::{KnownHosts, Unknown};
use openward_ssh::russh::keys::{Algorithm, PrivateKey};
use openward_ssh::russh::{self, Channel, ChannelId, ChannelMsg, server};
use tokio::sync::Notify;
use tokio::time::timeout;

/// More than the messages that fit in a channel's queue.
const MANY: usize = 40_000;

/// Runs `many`, that many packets of a byte each, and anything else, which
/// says «here» and ends.
struct Server {
    /// Told when it has sent them all.
    sent: Arc<Notify>,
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

    async fn exec_request(
        &mut self,
        channel: ChannelId,
        command: &[u8],
        session: &mut server::Session,
    ) -> Result<(), Self::Error> {
        session.channel_success(channel)?;
        let many = command == b"many";
        let (handle, sent) = (session.handle(), Arc::clone(&self.sent));
        tokio::spawn(async move {
            if many {
                for i in 0..MANY {
                    handle.data(channel, vec![i as u8]).await.unwrap();
                }
                sent.notify_one();
            } else {
                handle.data(channel, "here").await.unwrap();
                handle.exit_status_request(channel, 0).await.unwrap();
                handle.close(channel).await.unwrap();
            }
        });
        Ok(())
    }
}

/// The window counts bytes: with packets of one, it takes a great many to
/// fill it.
#[tokio::test(flavor = "multi_thread")]
async fn a_session_that_reads_nothing_does_not_stop_the_rest() {
    let sent = Arc::new(Notify::new());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let config = Arc::new(server::Config {
        keys: vec![PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap()],
        ..Default::default()
    });
    let handler = Server {
        sent: Arc::clone(&sent),
    };
    tokio::spawn(async move {
        let (stream, _) = listener.accept().await.unwrap();
        let session = server::run_stream(config, stream, handler).await.unwrap();
        let _ = session.await;
    });
    let opts = Options {
        user: "test".into(),
        known_hosts: Arc::new(Mutex::new(KnownHosts::parse("", Unknown::Learn))),
        host_certificates: false,
        legacy_host_keys: false,
        connect_timeout: Some(Duration::from_secs(10)),
        keepalive: None,
        agent_forward: None,
        on_untrusted: None,
        on_banner: None,
    };
    let mut session = client::open(&Target::new("127.0.0.1", port), Hop::Tcp, &opts)
        .await
        .unwrap();
    assert!(session.auth_none("test").await.unwrap().success());

    let limit = Duration::from_secs(30);
    let mut stuck = session
        .command_with("many", "xterm", 80, 24, &[], false)
        .await
        .unwrap();
    timeout(limit, sent.notified()).await.expect("it sent them");
    let other = timeout(limit, session.exec_short("other"))
        .await
        .expect("the other one goes on")
        .unwrap();
    assert_eq!(other.text(), "here");

    // And it gets all of it, in order.
    let mut read = Vec::new();
    while read.len() < MANY {
        match timeout(limit, stuck.wait()).await.expect("the rest of it") {
            Some(ChannelMsg::Data { data }) => read.extend_from_slice(&data),
            Some(ChannelMsg::Success) => {}
            other => panic!("{other:?}"),
        }
    }
    assert!(read.iter().enumerate().all(|(i, byte)| *byte == i as u8));
}
