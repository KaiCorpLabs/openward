//! The way between a server and the agent of this computer, while something
//! there uses it.

use std::time::Duration;

use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::sync::watch;

/// The agent's messages that have gone by: each is its length, in four
/// bytes, and then that many.
#[derive(Default)]
struct Messages {
    whole: u64,
    length: [u8; 4],
    /// Of `length`, those that are here.
    read: usize,
    /// Of the message, once its length is known.
    left: usize,
}

impl Messages {
    fn pass(&mut self, mut bytes: &[u8]) {
        while let Some(&first) = bytes.first() {
            if self.left == 0 {
                self.length[self.read] = first;
                self.read += 1;
                bytes = &bytes[1..];
                if self.read < self.length.len() {
                    continue;
                }
                self.read = 0;
                self.left = u32::from_be_bytes(self.length) as usize;
            } else {
                let here = self.left.min(bytes.len());
                self.left -= here;
                bytes = &bytes[here..];
            }
            if self.left == 0 {
                self.whole += 1;
            }
        }
    }
}

/// From one to the other until either ends, telling how many whole messages
/// have gone. Those, in the end.
async fn pass(
    from: &mut (impl AsyncRead + Unpin),
    to: &mut (impl AsyncWrite + Unpin),
    gone: impl Fn(u64),
) -> u64 {
    let mut messages = Messages::default();
    let mut buffer = vec![0; 8 * 1024];
    while let Ok(n @ 1..) = from.read(&mut buffer).await {
        if to.write_all(&buffer[..n]).await.is_err() {
            break;
        }
        messages.pass(&buffer[..n]);
        gone(messages.whole);
    }
    messages.whole
}

/// Until the agent goes, or the server has nothing more to ask and has all
/// its answers (`limit`, for those that wait for the person).
///
/// A socket tells the agent that nothing more comes, and it goes. The pipe
/// it has on Windows cannot: it would wait for more, and this for it, for as
/// long as the connection lasts.
pub(crate) async fn relay(
    server: impl AsyncRead + AsyncWrite,
    agent: impl AsyncRead + AsyncWrite,
    limit: Duration,
) {
    let (mut asks, mut to_server) = tokio::io::split(server);
    let (mut answers, mut to_agent) = tokio::io::split(agent);
    let (told, mut answered) = watch::channel(0);
    let asking = async {
        let asked = pass(&mut asks, &mut to_agent, |_| ()).await;
        let _ = to_agent.shutdown().await;
        let _ = tokio::time::timeout(limit, answered.wait_for(|n| *n >= asked)).await;
    };
    let answering = pass(&mut answers, &mut to_server, |n| {
        told.send_replace(n);
    });
    tokio::select! {
        () = asking => {}
        _ = answering => {}
    }
    let _ = to_server.shutdown().await;
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::duplex;
    use tokio::time::timeout;

    /// Only a hang spends it.
    const PATIENCE: Duration = Duration::from_secs(60);

    fn message(body: &[u8]) -> Vec<u8> {
        let length = u32::try_from(body.len()).unwrap().to_be_bytes();
        [&length[..], body].concat()
    }

    #[test]
    fn messages_are_counted_however_they_come() {
        let all = [message(b"one"), message(b""), message(&[7; 300])].concat();
        for size in [1, 2, 3, 5, 7, 100, all.len()] {
            let mut messages = Messages::default();
            for piece in all.chunks(size) {
                messages.pass(piece);
            }
            assert_eq!(messages.whole, 3, "in pieces of {size}");
        }
        let mut cut = Messages::default();
        cut.pass(&all[..all.len() - 1]);
        assert_eq!(cut.whole, 2, "the last one is not all here");
    }

    /// As on Windows: the agent does not hear that the server has finished,
    /// and does not go.
    #[tokio::test]
    async fn an_agent_that_stays_is_let_go_of() {
        let (mut server, here) = duplex(1024);
        let (agent, mut stays) = duplex(1024);
        let relay = tokio::spawn(relay(here, agent, PATIENCE * 2));
        server.write_all(&message(b"list")).await.unwrap();
        let mut asked = [0; 8];
        stays.read_exact(&mut asked).await.unwrap();
        stays.write_all(&message(b"none")).await.unwrap();
        let mut answer = [0; 8];
        server.read_exact(&mut answer).await.unwrap();
        assert_eq!(answer[..], message(b"none"));

        // Half a question has no answer to wait for.
        server.write_all(&[0, 0]).await.unwrap();
        server.shutdown().await.unwrap();
        timeout(PATIENCE, relay).await.expect("it lets go").unwrap();
    }

    /// A server that asks and closes its end still has its answer, though the
    /// person takes a while.
    #[tokio::test]
    async fn what_was_asked_is_answered_before_letting_go() {
        let (mut server, here) = duplex(1024);
        let (agent, mut stays) = duplex(1024);
        let relay = tokio::spawn(relay(here, agent, PATIENCE * 2));
        server.write_all(&message(b"sign")).await.unwrap();
        server.shutdown().await.unwrap();
        let mut asked = [0; 8];
        stays.read_exact(&mut asked).await.unwrap();
        tokio::time::sleep(Duration::from_millis(50)).await;
        // In two pieces: the first is not all of it.
        let signed = message(&[1; 600]);
        for piece in signed.chunks(400) {
            stays.write_all(piece).await.unwrap();
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        let mut answer = Vec::new();
        timeout(PATIENCE, server.read_to_end(&mut answer))
            .await
            .expect("it ends")
            .unwrap();
        assert_eq!(answer, signed);
        relay.await.unwrap();
    }

    /// The agent goes: whoever asks at the other end is not left waiting.
    #[tokio::test]
    async fn an_agent_that_goes_ends_it() {
        let (mut server, here) = duplex(1024);
        let (agent, goes) = duplex(1024);
        let relay = tokio::spawn(relay(here, agent, PATIENCE * 2));
        server.write_all(&message(b"sign")).await.unwrap();
        drop(goes);
        let mut answer = Vec::new();
        timeout(PATIENCE, server.read_to_end(&mut answer))
            .await
            .expect("it ends")
            .unwrap();
        assert!(answer.is_empty());
        relay.await.unwrap();
    }
}
