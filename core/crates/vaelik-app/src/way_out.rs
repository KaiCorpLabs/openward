//! Whether this computer has a way out to the network, and from which
//! address: how a connection that waits for its next try hears that the
//! network is back, or is another one. Asking for it is the same on every
//! system, where each has its own notices of a change.
//!
//! What it does not see: a router that lost its own way out, or a VPN that
//! only takes some addresses. For those there is the next try.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, UdpSocket};
use std::time::Duration;

/// How often it looks, while something waits.
const LOOK: Duration = Duration::from_secs(2);

/// What a network that just came up needs before its names resolve.
const SETTLE: Duration = Duration::from_millis(500);

/// The address this computer goes out from, over IPv4 and over IPv6; none
/// where there is no way out.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct WayOut {
    v4: Option<IpAddr>,
    v6: Option<IpAddr>,
}

impl WayOut {
    pub fn now() -> Self {
        // Addresses kept for documentation (RFC 5737, RFC 3849): they are
        // nobody's, and nothing is sent to them.
        let v4 = Ipv4Addr::new(192, 0, 2, 1);
        let v6 = Ipv6Addr::new(0x2001, 0xdb8, 0, 0, 0, 0, 0, 1);
        Self {
            v4: source(SocketAddr::new(v4.into(), 9)),
            v6: source(SocketAddr::new(v6.into(), 9)),
        }
    }

    pub fn any(&self) -> bool {
        self.v4.is_some() || self.v6.is_some()
    }
}

/// Where a packet for `to` would leave from. Connecting a UDP socket only
/// makes the system choose a route.
fn source(to: SocketAddr) -> Option<IpAddr> {
    let any: IpAddr = if to.is_ipv4() {
        Ipv4Addr::UNSPECIFIED.into()
    } else {
        Ipv6Addr::UNSPECIFIED.into()
    };
    let socket = UdpSocket::bind(SocketAddr::new(any, 0)).ok()?;
    socket.connect(to).ok()?;
    let from = socket.local_addr().ok()?.ip();
    (!from.is_unspecified()).then_some(from)
}

/// Whether there is a way from this computer to `to`.
pub(crate) fn leads_to(to: SocketAddr) -> bool {
    source(to).is_some()
}

/// Waits until there is a way out that is not the `last` one seen, which it
/// keeps up to date.
pub(crate) async fn changed(last: &mut WayOut, look: impl Fn() -> WayOut) {
    loop {
        tokio::time::sleep(LOOK).await;
        let now = look();
        if now != std::mem::replace(last, now) && now.any() {
            return tokio::time::sleep(SETTLE).await;
        }
    }
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;

    use super::*;

    fn from(last: u8) -> WayOut {
        WayOut {
            v4: Some(Ipv4Addr::new(10, 0, 0, last).into()),
            v6: None,
        }
    }

    #[test]
    fn the_address_it_goes_out_from() {
        let here = IpAddr::from(Ipv4Addr::LOCALHOST);
        assert_eq!(source(SocketAddr::new(here, 9)), Some(here));
    }

    /// `None` when it had heard nothing after `within`.
    async fn hears(last: &mut WayOut, seen: &[WayOut], within: Duration) -> Option<Duration> {
        let looks = Cell::new(0);
        let look = || {
            let at = looks.get();
            looks.set(at + 1);
            seen[at.min(seen.len() - 1)]
        };
        let start = tokio::time::Instant::now();
        tokio::time::timeout(within, changed(last, look))
            .await
            .ok()
            .map(|()| start.elapsed())
    }

    #[tokio::test(start_paused = true)]
    async fn another_network_is_heard_of() {
        let mut last = from(1);
        let minute = Duration::from_secs(60);
        assert_eq!(
            hears(&mut last, &[from(1), from(1), from(2)], minute).await,
            Some(LOOK * 3 + SETTLE)
        );
        assert_eq!(last, from(2));
        // The same one from then on: nothing to say.
        assert_eq!(hears(&mut last, &[from(2)], minute).await, None);
    }

    #[tokio::test(start_paused = true)]
    async fn a_network_that_goes_is_heard_of_when_it_is_back() {
        let mut last = from(1);
        let gone = WayOut::default();
        let minute = Duration::from_secs(60);
        assert_eq!(
            hears(&mut last, &[gone, gone, gone, from(1)], minute).await,
            Some(LOOK * 4 + SETTLE)
        );
        // Gone, and it stays so: there is nowhere to try from.
        let mut last = from(1);
        assert_eq!(hears(&mut last, &[gone], minute).await, None);
    }
}
