//! A TCP connection to a name that may have several addresses. They are
//! tried a moment apart, IPv6 and IPv4 by turns, and the first that answers
//! stays (RFC 8305, «Happy Eyeballs»). One after the other, as the system's
//! own connect does, an IPv6 that leads nowhere would take all the time
//! there is, and the IPv4 that works would never be tried.

use std::future::Future;
use std::io::{Error, ErrorKind, Result};
use std::net::SocketAddr;
use std::time::Duration;

use tokio::net::TcpStream;
use tokio::task::JoinSet;
use tokio::time::Instant;

/// How long an address has to itself before the next one is tried as well:
/// what RFC 8305 recommends.
const HEAD_START: Duration = Duration::from_millis(250);

/// How long the tries still going have once an address has refused and there
/// are no more to try: the server is there and says no, so what is silent
/// most likely leads nowhere.
const AFTER_REFUSAL: Duration = Duration::from_secs(2);

/// A connection to `host:port`, over whichever of its addresses answers
/// first. How long it may take is up to the caller.
pub async fn connect(host: &str, port: u16) -> Result<TcpStream> {
    let found = tokio::net::lookup_host((host, port)).await?.collect();
    let stream = first(by_turns(found), TcpStream::connect).await?;
    // Terminal traffic is many tiny writes: Nagle would hold keystrokes.
    let _ = stream.set_nodelay(true);
    Ok(stream)
}

/// The addresses of each family by turns, starting with the first one's: the
/// system puts first what it would rather use.
fn by_turns(found: Vec<SocketAddr>) -> Vec<SocketAddr> {
    let v6_first = found.first().is_some_and(SocketAddr::is_ipv6);
    let (preferred, other): (Vec<_>, Vec<_>) =
        found.into_iter().partition(|a| a.is_ipv6() == v6_first);
    let mut other = other.into_iter();
    let mut turns = Vec::new();
    for address in preferred {
        turns.push(address);
        turns.extend(other.next());
    }
    turns.extend(other);
    turns
}

/// What `dial` gets from the first of `addresses` that answers; the tries
/// still going are dropped. If none does, the error that says the most.
async fn first<T, F>(addresses: Vec<SocketAddr>, dial: impl Fn(SocketAddr) -> F) -> Result<T>
where
    T: Send + 'static,
    F: Future<Output = Result<T>> + Send + 'static,
{
    let mut addresses = addresses.into_iter();
    let mut tries = JoinSet::new();
    let mut failed: Option<Error> = None;
    let mut give_up: Option<Instant> = None;
    loop {
        match addresses.next() {
            Some(address) => {
                tries.spawn(dial(address));
            }
            None if tries.is_empty() => {
                return Err(failed.unwrap_or_else(|| {
                    Error::new(ErrorKind::NotFound, "the name has no address")
                }));
            }
            None => {}
        }
        let more = addresses.len() > 0;
        let refused = |e: &Error| e.kind() == ErrorKind::ConnectionRefused;
        if !more && failed.as_ref().is_some_and(refused) {
            give_up.get_or_insert_with(|| Instant::now() + AFTER_REFUSAL);
        }
        // One that fails makes room for the next at once.
        tokio::select! {
            Some(done) = tries.join_next() => match done.unwrap_or_else(|e| Err(Error::other(e))) {
                Ok(connected) => return Ok(connected),
                Err(e) => {
                    if failed.as_ref().is_none_or(|f| says(&e) > says(f)) {
                        failed = Some(e);
                    }
                }
            },
            () = tokio::time::sleep(HEAD_START), if more => {}
            () = tokio::time::sleep_until(give_up.unwrap_or_else(Instant::now)), if give_up.is_some() => {
                tries = JoinSet::new();
            }
        }
    }
}

/// How much an error says about the server: that it refused, that nothing
/// came back, or only that from here there is no way to that address. Before
/// any of those, that an address was not tried, with no room for another
/// file: it may be the one that answers.
fn says(e: &Error) -> u8 {
    match e.kind() {
        _ if crate::forward::out_of_files(e) => 3,
        ErrorKind::ConnectionRefused => 2,
        ErrorKind::NetworkUnreachable | ErrorKind::NetworkDown | ErrorKind::AddrNotAvailable => 0,
        _ => 1,
    }
}

#[cfg(test)]
mod tests {
    use std::pin::Pin;

    use tokio::time::Instant;

    use super::*;

    fn at(address: &str) -> SocketAddr {
        SocketAddr::new(address.parse().unwrap(), 22)
    }

    const V6: &str = "2001:db8::1";
    const V6_B: &str = "2001:db8::2";
    const V4: &str = "192.0.2.1";
    const V4_B: &str = "192.0.2.2";

    #[test]
    fn the_families_take_turns() {
        let turns = |found: &[&str]| by_turns(found.iter().map(|a| at(a)).collect());
        let all = |wanted: &[&str]| wanted.iter().map(|a| at(a)).collect::<Vec<_>>();
        assert_eq!(turns(&[V6, V6_B, V4, V4_B]), all(&[V6, V4, V6_B, V4_B]));
        // The system would rather use IPv4 here.
        assert_eq!(turns(&[V4, V6, V6_B]), all(&[V4, V6, V6_B]));
        assert_eq!(turns(&[V4, V4_B]), all(&[V4, V4_B]));
        assert_eq!(turns(&[]), []);
    }

    /// What an address does when it is dialed, and after how long.
    type Does = (&'static str, u64, std::result::Result<(), ErrorKind>);

    /// Never: the packets are lost on the way.
    const SILENT: u64 = u64::MAX;

    /// Who answered, or the error, and how long it took.
    async fn dialed(
        found: &'static [Does],
    ) -> (std::result::Result<SocketAddr, ErrorKind>, Duration) {
        let start = Instant::now();
        let addresses = found.iter().map(|(a, ..)| at(a)).collect();
        let got = first(addresses, |address| {
            let (_, after, does) = *found.iter().find(|(a, ..)| at(a) == address).unwrap();
            let answer: Pin<Box<dyn Future<Output = Result<SocketAddr>> + Send>> =
                Box::pin(async move {
                    if after == SILENT {
                        std::future::pending::<()>().await;
                    }
                    tokio::time::sleep(Duration::from_millis(after)).await;
                    does.map(|()| address).map_err(Error::from)
                });
            answer
        })
        .await;
        (got.map_err(|e| e.kind()), start.elapsed())
    }

    /// CX-114: a network that gives out IPv6 but leads nowhere.
    #[tokio::test(start_paused = true)]
    async fn an_ipv6_that_leads_nowhere_does_not_hold_up_ipv4() {
        let (got, took) = dialed(&[(V6, SILENT, Ok(())), (V4, 30, Ok(()))]).await;
        assert_eq!(got, Ok(at(V4)));
        assert_eq!(took, HEAD_START + Duration::from_millis(30));
    }

    #[tokio::test(start_paused = true)]
    async fn the_first_to_answer_stays() {
        // Far away, but sooner than the other one.
        let far = &[(V6, 400, Ok(())), (V4, 300, Ok(()))];
        let (got, took) = dialed(far).await;
        assert_eq!(got, Ok(at(V6)));
        assert_eq!(took, Duration::from_millis(400));
    }

    #[tokio::test(start_paused = true)]
    async fn one_that_fails_makes_room_at_once() {
        let (got, took) = dialed(&[
            (V6, 0, Err(ErrorKind::NetworkUnreachable)),
            (V4, 0, Err(ErrorKind::ConnectionRefused)),
            (V4_B, 10, Ok(())),
        ])
        .await;
        assert_eq!(got, Ok(at(V4_B)));
        assert_eq!(took, Duration::from_millis(10));
    }

    /// Whatever the order: that the server refused says more than a network
    /// without IPv6.
    #[tokio::test(start_paused = true)]
    async fn when_none_answers_the_error_that_says_the_most() {
        use ErrorKind::{ConnectionRefused, NetworkUnreachable, TimedOut};
        let refused = &[
            (V4, 0, Err(ConnectionRefused)),
            (V6, 0, Err(NetworkUnreachable)),
        ];
        assert_eq!(dialed(refused).await.0, Err(ConnectionRefused));
        let silent = &[(V6, 0, Err(NetworkUnreachable)), (V4, 5, Err(TimedOut))];
        assert_eq!(dialed(silent).await.0, Err(TimedOut));
        assert_eq!(dialed(&[]).await.0, Err(ErrorKind::NotFound));
    }

    /// `localhost` is two addresses, and what listens may do so on one: that
    /// the other refused does not say that it is not there.
    #[test]
    fn an_address_that_was_not_tried_says_more_than_a_refusal() {
        let emfile = Error::from_raw_os_error(if cfg!(windows) { 10024 } else { 24 });
        assert!(says(&emfile) > says(&ErrorKind::ConnectionRefused.into()));
    }

    /// The server is there and nothing listens: it is said, without waiting
    /// for the IPv6 that leads nowhere until the time there is runs out.
    #[tokio::test(start_paused = true)]
    async fn a_refusal_is_not_lost_behind_a_silent_address() {
        let refused = Err(ErrorKind::ConnectionRefused);
        let (got, took) = dialed(&[
            (V6, SILENT, Ok(())),
            (V4, 0, Err(ErrorKind::ConnectionRefused)),
        ])
        .await;
        assert_eq!((got, took), (refused, HEAD_START + AFTER_REFUSAL));
        // One that is only slow still has its chance.
        let (got, took) = dialed(&[
            (V6, 1500, Ok(())),
            (V4, 0, Err(ErrorKind::ConnectionRefused)),
        ])
        .await;
        assert_eq!((got, took), (Ok(at(V6)), Duration::from_millis(1500)));
    }

    #[tokio::test]
    async fn by_name_and_by_address() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let here = listener.local_addr().unwrap();
        for host in ["localhost", "127.0.0.1"] {
            let stream = connect(host, here.port()).await.unwrap();
            assert_eq!(stream.peer_addr().unwrap(), here);
            assert!(stream.nodelay().unwrap());
        }
        drop(listener);
        let gone = connect("127.0.0.1", here.port()).await.unwrap_err();
        assert_eq!(gone.kind(), ErrorKind::ConnectionRefused);
    }
}
