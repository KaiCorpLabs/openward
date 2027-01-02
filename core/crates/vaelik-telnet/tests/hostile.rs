//! What a server may send, and someone on the way may change, since Telnet
//! does not encrypt: any bytes are read, the same however they are cut,
//! and what they make us answer has an end.

use proptest::collection::vec;
use proptest::prelude::*;
use proptest::sample::select;
use vaelik_telnet::{Received, Telnet};

const IAC: u8 = 255;
const DONT: u8 = 254;
const DO: u8 = 253;
const WONT: u8 = 252;
const WILL: u8 = 251;
const SB: u8 = 250;
const SE: u8 = 240;

const BINARY: u8 = 0;
const ECHO: u8 = 1;
const SGA: u8 = 3;
const TTYPE: u8 = 24;
const NAWS: u8 = 31;

fn telnet() -> Telnet {
    Telnet::new("xterm-256color", 80, 24)
}

/// An option: most often one that we know.
fn option() -> impl Strategy<Value = u8> {
    prop_oneof![
        4 => select(&[BINARY, ECHO, SGA, TTYPE, NAWS][..]),
        1 => any::<u8>(),
    ]
}

/// Bytes that look like Telnet: whole commands, the pieces of them in any
/// order, and data.
fn wire() -> impl Strategy<Value = Vec<u8>> {
    let piece = prop_oneof![
        3 => (select(&[WILL, WONT, DO, DONT][..]), option()).prop_map(|(v, o)| vec![IAC, v, o]),
        1 => Just(vec![IAC, SB, TTYPE, 1, IAC, SE]),
        2 => select(&[
            IAC, WILL, WONT, DO, DONT, SB, SE, BINARY, ECHO, SGA, TTYPE, NAWS, b'\r', b'\n',
        ][..]).prop_map(|b| vec![b]),
        1 => vec(any::<u8>(), 0..8),
    ];
    vec(piece, 0..64).prop_map(|p| p.concat())
}

/// `bytes` in pieces as long as `cuts` say, and the rest.
fn pieces<'a>(mut bytes: &'a [u8], cuts: &[usize]) -> Vec<&'a [u8]> {
    let mut out = Vec::new();
    for &cut in cuts {
        let (piece, rest) = bytes.split_at(cut.min(bytes.len()));
        out.push(piece);
        bytes = rest;
    }
    out.push(bytes);
    out
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(256))]

    /// The network cuts where it wants: what is shown, what is answered
    /// and what is agreed do not depend on it.
    #[test]
    fn cut_anywhere_it_reads_the_same(
        bytes in wire(),
        cuts in vec(0..6usize, 0..64),
        started in any::<bool>(),
    ) {
        let (mut whole, mut cut) = (telnet(), telnet());
        if started {
            whole.start();
            cut.start();
        }
        let all = whole.receive(&bytes);
        let mut joined = Received::default();
        for piece in pieces(&bytes, &cuts) {
            let r = cut.receive(piece);
            joined.data.extend(r.data);
            joined.reply.extend(r.reply);
        }
        prop_assert_eq!(joined, all);
        prop_assert_eq!(cut.server_echoes(), whole.server_echoes());
        prop_assert_eq!(cut.resize(100, 30), whole.resize(100, 30));
        // What is half read is half read in both.
        prop_assert_eq!(cut.receive(b"\0a\xff\xf0b"), whole.receive(b"\0a\xff\xf0b"));
    }

    /// A server cannot make more of what it sends than this: on the screen,
    /// no more than it sent; back to it, for its `DO NAWS`, the longest
    /// answer, 16 bytes for 3.
    #[test]
    fn what_comes_out_is_bounded_by_what_came_in(bytes in wire(), started in any::<bool>()) {
        // The size whose bytes are all escaped.
        let mut t = Telnet::new("xterm-256color", u16::MAX, u16::MAX);
        if started {
            t.start();
        }
        let r = t.receive(&bytes);
        prop_assert!(r.data.len() <= bytes.len());
        prop_assert!(
            r.reply.len() * 3 <= bytes.len() * 16,
            "{} for {}", r.reply.len(), bytes.len()
        );
    }

    /// Two ends that answer each other fall silent (RFC 1143), whoever
    /// starts, whatever one offers or asks for, and however their messages
    /// cross. And they end up agreeing: as both are clients, neither echoes
    /// nor takes the other's size.
    #[test]
    fn two_ends_soon_fall_silent(
        starts in any::<(bool, bool)>(),
        offers in vec((select(&[WILL, DO][..]), option()), 0..12),
        crossing in vec((any::<bool>(), 0..24usize), 0..32),
    ) {
        let (mut a, mut b) = (telnet(), telnet());
        // What is on its way to each.
        let mut to_a: Vec<u8> = offers.iter().flat_map(|&(verb, o)| [IAC, verb, o]).collect();
        let mut to_b = Vec::new();
        if starts.0 {
            to_b.extend(a.start());
        }
        if starts.1 {
            to_a.extend(b.start());
        }
        // Some arrives before the rest, a command in two reads at times.
        for (first, n) in crossing {
            let (end, inbox, outbox) = if first {
                (&mut a, &mut to_a, &mut to_b)
            } else {
                (&mut b, &mut to_b, &mut to_a)
            };
            let read: Vec<u8> = inbox.drain(..n.min(inbox.len())).collect();
            outbox.extend(end.receive(&read).reply);
        }
        // An offer, its answer, a refusal and its answer.
        let mut rounds = 0;
        while !(to_a.is_empty() && to_b.is_empty()) {
            rounds += 1;
            prop_assert!(rounds <= 6, "still talking: {:?} {:?}", to_a, to_b);
            let (from_b, from_a) = (std::mem::take(&mut to_a), std::mem::take(&mut to_b));
            to_b = a.receive(&from_b).reply;
            to_a = b.receive(&from_a).reply;
        }
        for end in [&mut a, &mut b] {
            prop_assert!(!end.server_echoes());
            prop_assert!(end.resize(100, 30).is_empty());
        }
    }

    /// What is typed is what the other end gets: with BINARY all of it,
    /// and without it all but the CR, that ends a line.
    #[test]
    fn what_is_sent_is_what_is_received(
        mut bytes in vec(prop_oneof![Just(IAC), Just(0), Just(b'\r'), any::<u8>()], 0..256),
        binary in any::<bool>(),
    ) {
        let (mut us, mut server) = (telnet(), telnet());
        if binary {
            us.receive(&[IAC, DO, BINARY]);
            server.receive(&[IAC, WILL, BINARY]);
        } else {
            bytes.retain(|&b| b != b'\r');
        }
        let r = server.receive(&us.send(&bytes));
        prop_assert_eq!(r.data, bytes);
        prop_assert!(r.reply.is_empty(), "no data is taken for a command");
    }
}
