//! What an agent says that it holds.

mod local_agent;

use local_agent::{Listener, place};
use openward_ssh::client::{Agent, AgentIdentity};
use openward_ssh::russh::keys::{Algorithm, PrivateKey};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

fn string(bytes: &[u8]) -> Vec<u8> {
    let mut out = u32::try_from(bytes.len()).unwrap().to_be_bytes().to_vec();
    out.extend_from_slice(bytes);
    out
}

/// CX-105: a kind of key that is not known here, a certificate that does not
/// read or a comment that is not UTF-8 do not take the others with them.
#[tokio::test]
async fn an_identity_that_cannot_be_read_does_not_hide_the_others() {
    let keys: Vec<PrivateKey> = (0..2)
        .map(|_| PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap())
        .collect();
    let blob = |key: &PrivateKey| key.public_key().to_bytes().unwrap();
    let unknown = [string(b"ssh-ed448"), string(b"?")].concat();
    let broken = [string(b"ssh-ed25519-cert-v01@openssh.com"), string(b"?")].concat();
    let held: [(Vec<u8>, &[u8]); 4] = [
        (unknown, b"unknown"),
        (blob(&keys[0]), b"caf\xe9"),
        (broken, b"broken"),
        (blob(&keys[1]), b"last"),
    ];
    // SSH_AGENT_IDENTITIES_ANSWER, how many, and each with its comment.
    let mut answer = vec![12];
    answer.extend(u32::try_from(held.len()).unwrap().to_be_bytes());
    for (blob, comment) in &held {
        answer.extend(string(blob));
        answer.extend(string(comment));
    }

    let dir = tempfile::tempdir().unwrap();
    let socket = place(&dir);
    let mut listener = Listener::bind(&socket).unwrap();
    tokio::spawn(async move {
        let mut stream = listener.accept().await.unwrap();
        let mut asked = vec![0; 4];
        stream.read_exact(&mut asked).await.unwrap();
        let len = u32::from_be_bytes(asked.as_slice().try_into().unwrap());
        let mut asked = vec![0; len as usize];
        stream.read_exact(&mut asked).await.unwrap();
        assert_eq!(asked, [11], "SSH_AGENTC_REQUEST_IDENTITIES");
        stream.write_all(&string(&answer)).await.unwrap();
        // It stays until the other end has read it all, and goes.
        let _ = stream.read(&mut [0]).await;
    });

    let mut agent = Agent::connect(&socket).await.unwrap();
    let found = agent.identities().await.unwrap();
    let found: Vec<_> = found
        .iter()
        .map(|identity| match identity {
            AgentIdentity::PublicKey { key, .. } => key.key_data().clone(),
            AgentIdentity::Certificate { .. } => panic!("a certificate"),
        })
        .collect();
    let expected: Vec<_> = keys
        .iter()
        .map(|key| key.public_key().key_data().clone())
        .collect();
    assert_eq!(found, expected);
}

/// On Windows whoever comes in takes the agent's pipe, until the agent opens
/// another: who comes in between waits for it, as `ssh` does.
#[cfg(windows)]
#[tokio::test]
async fn a_pipe_that_is_taken_is_waited_for() {
    use tokio::net::windows::named_pipe::ServerOptions;

    let dir = tempfile::tempdir().unwrap();
    let pipe = place(&dir);
    let first = ServerOptions::new()
        .first_pipe_instance(true)
        .create(&pipe)
        .unwrap();
    let taken = Agent::connect(&pipe).await.unwrap();
    let (waited, second) = tokio::join!(Agent::connect(&pipe), async {
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        ServerOptions::new().create(&pipe).unwrap()
    });
    assert!(waited.is_ok(), "{:#}", waited.err().unwrap());
    drop((first, taken, second));
}
