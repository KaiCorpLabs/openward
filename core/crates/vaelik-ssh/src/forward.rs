//! Local (-L) and dynamic (-D, SOCKS5) forwarding over `direct-tcpip`.
//! Of remote forwarding (-R), what comes in: the client handler gets the
//! server's `forwarded-tcpip` channels, and hands each to whoever asked for
//! the forward.

use std::collections::HashMap;
use std::future::Future;
use std::net::{Ipv4Addr, Ipv6Addr};
use std::sync::Arc;
use std::time::Duration;

use anyhow::bail;
use russh::client::{ChannelOpenHandle, Msg};
use russh::{Channel, ChannelOpenFailure};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpSocket, TcpStream};
use tokio::sync::{OwnedSemaphorePermit, mpsc};
use tokio::task::JoinHandle;

use crate::client::Session;

/// How long a listener may fail in a row before it is given up on.
pub const GIVE_UP: Duration = Duration::from_secs(30);

/// Whether `e` says that no more files can be open, and a connection is one:
/// by this process, or on the whole computer.
pub fn out_of_files(e: &std::io::Error) -> bool {
    // WSAEMFILE; ENFILE and EMFILE, the same everywhere else.
    let codes: &[i32] = if cfg!(windows) { &[10024] } else { &[23, 24] };
    e.raw_os_error().is_some_and(|code| codes.contains(&code))
}

/// Whether another file can be open now: a socket is one.
fn has_room() -> bool {
    !TcpSocket::new_v4().is_err_and(|e| out_of_files(&e))
}

/// The next connection, as [`accept_telling`] gets it.
pub async fn accept<T, A>(next: impl FnMut() -> A) -> std::io::Result<T>
where
    A: Future<Output = std::io::Result<T>>,
{
    accept_telling(next, |_| {}).await
}

/// The next connection. A failed accept is most often passing, as with a
/// client gone before it was taken: it waits a little and tries again, and
/// only after failing for [`GIVE_UP`] in a row does it give up.
///
/// With no room for another file, while a browser takes hundreds through a
/// SOCKS tunnel, it never does: there will be once anything closes, and giving
/// up would cut the connections that do go through. It says `full(true)` each
/// time it looks, as another listener may have said otherwise, and
/// `full(false)` once there is. It does not try meanwhile: macOS closes the
/// connection that it had no descriptor for (`accept_nocancel`, in XNU's
/// uipc_syscalls.c), so each try would cut one of those that wait.
pub async fn accept_telling<T, A>(
    next: impl FnMut() -> A,
    full: impl FnMut(bool),
) -> std::io::Result<T>
where
    A: Future<Output = std::io::Result<T>>,
{
    accept_with(next, full, has_room).await
}

/// [`accept_telling`], with `room` to say whether another file can be open.
async fn accept_with<T, A>(
    mut next: impl FnMut() -> A,
    mut full: impl FnMut(bool),
    mut room: impl FnMut() -> bool,
) -> std::io::Result<T>
where
    A: Future<Output = std::io::Result<T>>,
{
    let mut pause = Pause::default();
    let mut failing = None;
    loop {
        let asked = tokio::time::Instant::now();
        let error = match next().await {
            Ok(accepted) => return Ok(accepted),
            Err(e) => e,
        };
        if out_of_files(&error) {
            failing = None;
            wait_for_room(&mut pause, &mut full, &mut room).await;
            continue;
        }
        // It was listening all that while: this one is not in a row with
        // those before.
        if asked.elapsed() > Duration::from_secs(1) {
            failing = None;
        }
        let since = failing.get_or_insert_with(tokio::time::Instant::now);
        if since.elapsed() >= GIVE_UP {
            return Err(error);
        }
        pause.wait().await;
    }
}

/// How long to wait between tries: longer each time, up to a second.
struct Pause(Duration);

impl Default for Pause {
    fn default() -> Self {
        Self(Duration::from_millis(10))
    }
}

impl Pause {
    async fn wait(&mut self) {
        tokio::time::sleep(self.0).await;
        self.0 = (self.0 * 2).min(Duration::from_secs(1));
    }
}

/// Until there is `room` for another file, telling `full` what it finds.
async fn wait_for_room(
    pause: &mut Pause,
    full: &mut impl FnMut(bool),
    room: &mut impl FnMut() -> bool,
) {
    loop {
        full(true);
        pause.wait().await;
        if room() {
            return full(false);
        }
    }
}

/// A listening forward; dropping it stops accepting.
pub struct Forward {
    pub port: u16,
    task: JoinHandle<()>,
}

impl Drop for Forward {
    fn drop(&mut self) {
        self.task.abort();
    }
}

/// `-L 127.0.0.1:<port>:<host>:<host_port>` with a port picked by the OS.
pub async fn local(session: Arc<Session>, host: &str, port: u16) -> anyhow::Result<Forward> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let local_port = listener.local_addr()?.port();
    let host = host.to_owned();
    let task = tokio::spawn(async move {
        while let Ok((mut socket, peer)) = accept(|| listener.accept()).await {
            let session = Arc::clone(&session);
            let host = host.clone();
            tokio::spawn(async move {
                let Ok(channel) = session
                    .handle
                    .channel_open_direct_tcpip(
                        host,
                        u32::from(port),
                        peer.ip().to_string(),
                        u32::from(peer.port()),
                    )
                    .await
                else {
                    return;
                };
                let mut stream = channel.into_stream();
                let _ = tokio::io::copy_bidirectional(&mut socket, &mut stream).await;
            });
        }
    });
    Ok(Forward {
        port: local_port,
        task,
    })
}

/// `-D 127.0.0.1:<port>`: a SOCKS5 server (no authentication, CONNECT only)
/// whose connections leave from the SSH server.
pub async fn dynamic(session: Arc<Session>) -> anyhow::Result<Forward> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let port = listener.local_addr()?.port();
    let task = tokio::spawn(async move {
        while let Ok((socket, _)) = accept(|| listener.accept()).await {
            let session = Arc::clone(&session);
            tokio::spawn(async move {
                let _ = socks5(socket, &session).await;
            });
        }
    });
    Ok(Forward { port, task })
}

/// Who takes what comes to each address and port that the server listens on
/// for us. One that is over keeps its place until the server has stopped
/// listening: what still comes is refused, and not taken for that of another
/// with the same port.
pub(crate) struct Forwards<T>(HashMap<(String, u32), mpsc::UnboundedSender<T>>);

impl<T> Default for Forwards<T> {
    fn default() -> Self {
        Self(HashMap::new())
    }
}

impl<T> Forwards<T> {
    /// Hands over what came to `address:port`; it is dropped if it is
    /// nobody's, or of one that is over.
    pub fn hand(&self, address: &str, port: u32, came: T) {
        if let Some(forward) = self.whose(address, port) {
            let _ = forward.send(came);
        }
    }

    /// A server may write the address in its own way: then it is for the
    /// only one with that port, if there is only one.
    fn whose(&self, address: &str, port: u32) -> Option<&mpsc::UnboundedSender<T>> {
        if let Some(forward) = self.0.get(&(address.to_owned(), port)) {
            return Some(forward);
        }
        let mut same_port = self.0.iter().filter(|((_, p), _)| *p == port);
        match (same_port.next(), same_port.next()) {
            (Some((_, forward)), None) => Some(forward),
            _ => None,
        }
    }

    /// The server is about to be asked to listen `at`: what comes right
    /// behind its answer is already for `forward`. One that is in use there
    /// keeps its place. Whether there was none, not even one that is over.
    pub fn expect(&mut self, at: (String, u32), forward: &mpsc::UnboundedSender<T>) -> bool {
        let before = self.0.get(&at);
        let new = before.is_none();
        if before.is_none_or(|f| f.is_closed()) {
            self.0.insert(at, forward.clone());
        }
        new
    }

    /// The server listens `at`, for `forward`.
    pub fn set(&mut self, at: (String, u32), forward: mpsc::UnboundedSender<T>) {
        self.0.insert(at, forward);
    }

    /// The server does not listen `at` any more, unless it was asked again
    /// meanwhile.
    pub fn forget(&mut self, at: &(String, u32)) {
        if self.0.get(at).is_some_and(|f| f.is_closed()) {
            self.0.remove(at);
        }
    }
}

/// What comes to a port the server listens on for us
/// ([`Session::remote_forward_on`]). Dropped, what comes next is refused;
/// the server stops listening with [`Session::cancel_remote_forward`].
pub struct RemoteForward {
    /// The port on the server.
    pub port: u32,
    pub(crate) incoming: mpsc::UnboundedReceiver<Incoming>,
}

impl RemoteForward {
    /// The next connection; `None` once there will be no more.
    pub async fn next(&mut self) -> Option<Incoming> {
        self.incoming.recv().await
    }
}

/// A connection that someone made to a remote forward, not taken yet.
/// Dropped, it is refused.
pub struct Incoming {
    pub(crate) channel: Channel<Msg>,
    pub(crate) reply: ChannelOpenHandle,
    /// Its place among those the server may have open at once.
    pub(crate) _place: OwnedSemaphorePermit,
}

impl Incoming {
    /// Carries it to `host:port`, seen from here, until it ends: dropping
    /// this cuts it at both ends. It is only taken once something answers
    /// there; if nothing does, whoever connected is told no.
    /// That is the only error.
    pub async fn relay(self, host: &str, port: u16) -> std::io::Result<()> {
        self.relay_telling(host, port, || {}, |_| {}).await
    }

    /// As [`Incoming::relay`], calling `reached` once something answers there:
    /// what it carries may go on for hours. With no room for another file it
    /// is not the destination that fails: it waits, and tells `full`, as
    /// [`accept_telling`] does.
    pub async fn relay_telling(
        self,
        host: &str,
        port: u16,
        reached: impl FnOnce(),
        mut full: impl FnMut(bool),
    ) -> std::io::Result<()> {
        let mut pause = Pause::default();
        let connected = loop {
            match crate::net::connect(host, port).await {
                // Without room a name does not resolve either, and that says
                // nothing of files.
                Err(e) if out_of_files(&e) || !has_room() => {
                    wait_for_room(&mut pause, &mut full, &mut has_room).await;
                }
                tried => break tried,
            }
        };
        let mut socket = match connected {
            Ok(socket) => socket,
            Err(e) => {
                self.reply.reject(ChannelOpenFailure::ConnectFailed).await;
                return Err(e);
            }
        };
        self.reply.accept().await;
        reached();
        let mut stream = self.channel.into_stream();
        let _ = tokio::io::copy_bidirectional(&mut stream, &mut socket).await;
        Ok(())
    }
}

/// How long a SOCKS5 client has to say where it is going.
const HANDSHAKE: Duration = Duration::from_secs(10);

/// Why a SOCKS5 client was not served to the end.
#[derive(Debug, thiserror::Error)]
pub enum SocksError {
    /// The server did not open the way to where it was going. Where that is
    /// stays out of its words: they may end up in a log.
    #[error("the server did not connect the SOCKS5 client: {error}")]
    NotReached {
        host: String,
        port: u16,
        error: russh::Error,
    },
    /// It asked for what is not served, or said nothing in time.
    #[error("{0}")]
    Client(&'static str),
    #[error(transparent)]
    Io(#[from] std::io::Error),
}

/// Serves one SOCKS5 client (no authentication, CONNECT only) whose
/// connection leaves from the SSH server. Fails with
/// [`SocksError::NotReached`], once the client was told, when the server does
/// not open it.
pub async fn socks5(mut socket: TcpStream, session: &Session) -> Result<(), SocksError> {
    let (host, port) = tokio::time::timeout(HANDSHAKE, socks5_request(&mut socket))
        .await
        .map_err(|_| SocksError::Client("SOCKS5 client said nothing"))??;
    match session
        .handle
        .channel_open_direct_tcpip(host.clone(), u32::from(port), "127.0.0.1", 0)
        .await
    {
        Ok(channel) => {
            socket.write_all(&reply(0)).await?;
            let mut stream = channel.into_stream();
            tokio::io::copy_bidirectional(&mut socket, &mut stream).await?;
        }
        // General failure: the server refused or could not connect.
        Err(error) => {
            let _ = socket.write_all(&reply(1)).await;
            return Err(SocksError::NotReached { host, port, error });
        }
    }
    Ok(())
}

/// A reply with no bound address (`0.0.0.0:0`).
fn reply(code: u8) -> [u8; 10] {
    [5, code, 0, 1, 0, 0, 0, 0, 0, 0]
}

/// The greeting and the CONNECT request: where the client is going. What
/// SOCKS5 lets it say no to gets its answer before the error.
async fn socks5_request<S>(socket: &mut S) -> Result<(String, u16), SocksError>
where
    S: tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin,
{
    // Greeting: VER NMETHODS METHODS…; we only offer "no authentication".
    let mut head = [0u8; 2];
    socket.read_exact(&mut head).await?;
    if head[0] != 5 {
        return Err(SocksError::Client("not SOCKS5"));
    }
    let mut methods = vec![0u8; usize::from(head[1])];
    socket.read_exact(&mut methods).await?;
    if !methods.contains(&0) {
        socket.write_all(&[5, 0xFF]).await?;
        return Err(SocksError::Client("client wants authentication"));
    }
    socket.write_all(&[5, 0]).await?;

    // Request: VER CMD RSV ATYP DST.ADDR DST.PORT
    let mut req = [0u8; 4];
    socket.read_exact(&mut req).await?;
    if req[0] != 5 {
        socket.write_all(&reply(1)).await?;
        return Err(SocksError::Client("not SOCKS5"));
    }
    if req[1] != 1 {
        socket.write_all(&reply(7)).await?;
        return Err(SocksError::Client("only CONNECT is supported"));
    }
    let host = match req[3] {
        1 => {
            let mut a = [0u8; 4];
            socket.read_exact(&mut a).await?;
            Ipv4Addr::from(a).to_string()
        }
        3 => {
            let len = socket.read_u8().await?;
            let mut name = vec![0u8; usize::from(len)];
            socket.read_exact(&mut name).await?;
            match String::from_utf8(name) {
                Ok(name) if !name.is_empty() => name,
                _ => {
                    socket.write_all(&reply(4)).await?;
                    return Err(SocksError::Client("bad host name"));
                }
            }
        }
        4 => {
            let mut a = [0u8; 16];
            socket.read_exact(&mut a).await?;
            Ipv6Addr::from(a).to_string()
        }
        _ => {
            socket.write_all(&reply(8)).await?;
            return Err(SocksError::Client("bad address type"));
        }
    };
    let port = socket.read_u16().await?;
    Ok((host, port))
}

/// A SOCKS5 CONNECT from the client side, for the tests.
pub async fn socks5_connect(proxy_port: u16, host: &str, port: u16) -> anyhow::Result<TcpStream> {
    let mut s = TcpStream::connect(("127.0.0.1", proxy_port)).await?;
    s.write_all(&[5, 1, 0]).await?;
    let mut reply = [0u8; 2];
    s.read_exact(&mut reply).await?;
    if reply != [5, 0] {
        bail!("SOCKS5 greeting refused");
    }
    let mut req = vec![5, 1, 0, 3, u8::try_from(host.len())?];
    req.extend_from_slice(host.as_bytes());
    req.extend_from_slice(&port.to_be_bytes());
    s.write_all(&req).await?;
    let mut answer = [0u8; 10];
    s.read_exact(&mut answer).await?;
    if answer[1] != 0 {
        bail!("SOCKS5 CONNECT failed ({})", answer[1]);
    }
    Ok(s)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What a client sending `sent` hears back, and where it goes.
    async fn request(sent: &[u8]) -> (Vec<u8>, Result<(String, u16), SocksError>) {
        let (mut ours, mut theirs) = tokio::io::duplex(1024);
        theirs.write_all(sent).await.unwrap();
        theirs.shutdown().await.unwrap();
        let asked = socks5_request(&mut ours).await;
        drop(ours);
        let mut heard = Vec::new();
        theirs.read_to_end(&mut heard).await.unwrap();
        (heard, asked)
    }

    #[tokio::test]
    async fn socks5_requests_by_address_and_by_name() {
        let (heard, asked) = request(&[5, 1, 0, 5, 1, 0, 1, 10, 0, 0, 7, 0, 22]).await;
        assert_eq!(heard, [5, 0]);
        assert_eq!(asked.unwrap(), ("10.0.0.7".into(), 22));

        let mut v6 = vec![5, 2, 2, 0, 5, 1, 0, 4];
        v6.extend_from_slice(&Ipv6Addr::LOCALHOST.octets());
        v6.extend_from_slice(&443u16.to_be_bytes());
        assert_eq!(request(&v6).await.1.unwrap(), ("::1".into(), 443));

        let mut named = vec![5, 1, 0, 5, 1, 0, 3, 7];
        named.extend_from_slice(b"db.test\x00\x50");
        assert_eq!(request(&named).await.1.unwrap(), ("db.test".into(), 80));
    }

    /// A client that says something else, or stops halfway, gets its
    /// answer and an error, and nothing panics.
    #[tokio::test]
    async fn malformed_socks5_requests_fail() {
        let cases: &[(&[u8], &[u8])] = &[
            // SOCKS4, and a greeting cut short.
            (&[4, 1, 0, 80], &[]),
            (&[5, 3, 0], &[]),
            (&[], &[]),
            // Only user/password: none of ours.
            (&[5, 1, 2], &[5, 0xFF]),
            // BIND, a request in another version, an unknown address type.
            (
                &[5, 1, 0, 5, 2, 0, 1],
                &[5, 0, 5, 7, 0, 1, 0, 0, 0, 0, 0, 0],
            ),
            (
                &[5, 1, 0, 4, 1, 0, 1],
                &[5, 0, 5, 1, 0, 1, 0, 0, 0, 0, 0, 0],
            ),
            (
                &[5, 1, 0, 5, 1, 0, 9],
                &[5, 0, 5, 8, 0, 1, 0, 0, 0, 0, 0, 0],
            ),
            // A name that is not UTF-8, an empty one, one cut short.
            (
                &[5, 1, 0, 5, 1, 0, 3, 2, 0xFF, 0xFE, 0, 80],
                &[5, 0, 5, 4, 0, 1, 0, 0, 0, 0, 0, 0],
            ),
            (
                &[5, 1, 0, 5, 1, 0, 3, 0, 0, 80],
                &[5, 0, 5, 4, 0, 1, 0, 0, 0, 0, 0, 0],
            ),
            (&[5, 1, 0, 5, 1, 0, 3, 200, b'a'], &[5, 0]),
            // No port.
            (&[5, 1, 0, 5, 1, 0, 1, 10, 0, 0, 7, 0], &[5, 0]),
        ];
        for (sent, answer) in cases {
            let (heard, asked) = request(sent).await;
            assert!(asked.is_err(), "{sent:?} → {asked:?}");
            assert_eq!(&heard, answer, "{sent:?}");
        }
    }

    fn at(address: &str, port: u32) -> (String, u32) {
        (address.to_owned(), port)
    }

    /// Two forwards may have the same port at different addresses.
    #[test]
    fn whose_a_forwarded_connection_is() {
        let mut forwards = Forwards::default();
        let mut add = |address: &str, port| {
            let (forward, came) = mpsc::unbounded_channel();
            forwards.set(at(address, port), forward);
            came
        };
        let mut one = add("10.0.0.1", 8080);
        let mut two = add("10.0.0.2", 8080);
        let mut alone = add("localhost", 9090);
        forwards.hand("10.0.0.2", 8080, "exact");
        assert_eq!(two.try_recv(), Ok("exact"));
        // The server says it in its own way.
        forwards.hand("127.0.0.1", 9090, "its way");
        assert_eq!(alone.try_recv(), Ok("its way"));
        // To either: to neither, not to the wrong one.
        forwards.hand("0.0.0.0", 8080, "either");
        assert!(one.try_recv().is_err() && two.try_recv().is_err());
    }

    /// Closing one takes the server a moment, in which it still listens.
    #[test]
    fn what_comes_to_one_that_is_over_is_not_anothers() {
        let mut forwards = Forwards::default();
        let (first, came) = mpsc::unbounded_channel();
        let (other, mut others) = mpsc::unbounded_channel();
        assert!(forwards.expect(at("10.0.0.1", 8080), &first));
        assert!(forwards.expect(at("10.0.0.2", 8080), &other));
        drop(came);
        forwards.hand("10.0.0.1", 8080, "late");
        assert!(others.try_recv().is_err());

        // Opened again before the server answered: that answer is not its.
        let (again, mut came) = mpsc::unbounded_channel();
        assert!(!forwards.expect(at("10.0.0.1", 8080), &again));
        forwards.forget(&at("10.0.0.1", 8080));
        forwards.hand("10.0.0.1", 8080, "new");
        assert_eq!(came.try_recv(), Ok("new"));

        // One in use is not pushed out by who asks for the same.
        let (late, _came) = mpsc::unbounded_channel();
        assert!(!forwards.expect(at("10.0.0.2", 8080), &late));
        forwards.hand("10.0.0.2", 8080, "kept");
        assert_eq!(others.try_recv(), Ok("kept"));

        drop(came);
        forwards.forget(&at("10.0.0.1", 8080));
        assert_eq!(forwards.0.len(), 1);
    }

    /// Failing for a while: it waits and goes on. For good: it gives up, in
    /// time.
    #[tokio::test(start_paused = true)]
    async fn accepting_rides_out_passing_errors() {
        let broken = || std::io::Error::other("broken");
        let mut left = 5;
        let accepted = accept(|| {
            left -= 1;
            let r = if left > 0 { Err(broken()) } else { Ok(7) };
            async move { r }
        })
        .await;
        assert_eq!(accepted.unwrap(), 7);

        let started = tokio::time::Instant::now();
        let given_up = accept(|| async { Err::<(), _>(broken()) }).await;
        assert!(given_up.is_err());
        let took = started.elapsed();
        assert!(
            took >= GIVE_UP && took < GIVE_UP + Duration::from_secs(2),
            "{took:?}"
        );
    }

    /// Out of files it waits for as long as it takes, and says so.
    #[tokio::test(start_paused = true)]
    async fn accepting_waits_for_room_for_more_files() {
        let emfile = || std::io::Error::from_raw_os_error(if cfg!(windows) { 10024 } else { 24 });
        assert!(out_of_files(&emfile()));
        assert!(!out_of_files(&std::io::Error::other("Too many open files")));
        let started = tokio::time::Instant::now();
        let mut told = Vec::new();
        let accepted = accept_telling(
            || {
                let full = started.elapsed() < GIVE_UP * 10;
                async move { if full { Err(emfile()) } else { Ok(7) } }
            },
            |full| told.push(full),
        )
        .await;
        assert_eq!(accepted.unwrap(), 7);
        assert_eq!((told[0], told[told.len() - 1]), (true, false));
        // At once the first times, and then not more often than each second.
        assert!((20..=620).contains(&told.len()), "{}", told.len());
    }

    /// Two listeners of a tunnel share who they tell: while one waits, that
    /// the other found room does not stand.
    #[tokio::test(start_paused = true)]
    async fn waiting_for_room_is_said_each_time_it_looks() {
        let emfile = || std::io::Error::from_raw_os_error(if cfg!(windows) { 10024 } else { 24 });
        let (mut tries, mut looks) = (0, 0);
        let mut told = Vec::new();
        let accepted = accept_with(
            || {
                tries += 1;
                let first = tries == 1;
                async move { if first { Err(emfile()) } else { Ok(7) } }
            },
            |full| told.push(full),
            || {
                looks += 1;
                looks == 4
            },
        )
        .await;
        assert_eq!(accepted.unwrap(), 7);
        assert_eq!(told, [true, true, true, true, false]);
    }

    /// Clients that go before they are taken, one now and then, are not a
    /// listener that fails: the tunnel stays, with what it carries.
    #[tokio::test(start_paused = true)]
    async fn failures_far_apart_are_not_in_a_row() {
        let mut left = 4;
        let accepted = accept(|| {
            left -= 1;
            let r = if left > 0 {
                Err(std::io::Error::from(std::io::ErrorKind::ConnectionAborted))
            } else {
                Ok(7)
            };
            async move {
                tokio::time::sleep(GIVE_UP * 2).await;
                r
            }
        })
        .await;
        assert_eq!(accepted.unwrap(), 7);
    }
}
