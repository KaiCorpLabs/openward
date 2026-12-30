//! For the tests: an SSH server here to connect to, and how many times what
//! waits on its connection wakes up.

use std::future::{Future, poll_fn};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use openward_ssh::russh::keys::PrivateKey;
use openward_ssh::russh::keys::ssh_key::private::Ed25519Keypair;
use openward_ssh::russh::{Disconnect, server};
use openward_vault::proto::{HostKeyPolicy, Protocol};
use tokio::net::TcpListener;
use tokio::sync::oneshot;

use crate::local::Local;
use crate::plan::Plan;

/// Answers the first who connects as `server` says: how to get there, and
/// what speaks for the server once someone has. Nothing asks whether the
/// connection is still there: a test that counts wake-ups would count that.
pub(crate) async fn reach<S>(local: &Local, server: S) -> (Plan, oneshot::Receiver<server::Handle>)
where
    S: server::Handler + Send + 'static,
{
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let mut plan = Plan::for_address(
        "127.0.0.1",
        Some("demo".into()),
        Some(listener.local_addr().unwrap().port()),
        Protocol::Ssh,
        local,
    );
    let hop = &mut plan.hops[0];
    hop.host_key_policy = HostKeyPolicy::AcceptNew;
    hop.known_hosts.clear();
    hop.agent = None;
    hop.identity_files.clear();
    hop.keepalive = None;
    let mut config = server::Config::default();
    config
        .keys
        .push(PrivateKey::from(Ed25519Keypair::from_seed(&[55; 32])));
    let (speaks, handle) = oneshot::channel();
    tokio::spawn(async move {
        let (socket, _) = listener.accept().await.unwrap();
        if let Ok(session) = server::run_stream(Arc::new(config), socket, server).await {
            let _ = speaks.send(session.handle());
            let _ = session.await;
        }
    });
    (plan, handle)
}

/// The server hangs up.
pub(crate) async fn cut(server: server::Handle) {
    let (why, language) = (String::new(), String::new());
    let said = server.disconnect(Disconnect::ByApplication, why, language);
    said.await.expect("it was up");
}

/// `work`, and how many times it has been woken to go on, the first included.
pub(crate) fn polled<F: Future>(work: F) -> (Arc<AtomicU64>, impl Future<Output = F::Output>) {
    let wakes = Arc::new(AtomicU64::new(0));
    let mut work = Box::pin(work);
    let count = Arc::clone(&wakes);
    let counted = poll_fn(move |cx| {
        count.fetch_add(1, Ordering::Relaxed);
        work.as_mut().poll(cx)
    });
    (wakes, counted)
}

/// How much `wakes` grows in a minute with nothing going on. The minute goes
/// by at once, which takes a runtime of one thread.
pub(crate) async fn in_a_minute(wakes: &AtomicU64) -> u64 {
    tokio::time::pause();
    // Everyone gets to where they wait.
    tokio::time::sleep(Duration::from_millis(1)).await;
    let before = wakes.load(Ordering::Relaxed);
    tokio::time::sleep(Duration::from_secs(60)).await;
    let woken = wakes.load(Ordering::Relaxed) - before;
    tokio::time::resume();
    woken
}
