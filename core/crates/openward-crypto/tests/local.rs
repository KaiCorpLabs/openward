use openward_crypto::{VaultKey, local::LocalKey};
#[test]
fn blobs_are_separated_by_vault_domain_and_name_and_authenticate_every_byte() {
    let a = VaultKey::generate().unwrap();
    let b = VaultKey::generate().unwrap();
    let key = LocalKey::derive(&a, b"device one").unwrap();
    let other = LocalKey::derive(&b, b"device one").unwrap();
    let device = LocalKey::derive(&a, b"device two").unwrap();
    let sealed = key.seal(b"history", b"synthetic private command").unwrap();
    assert_eq!(
        key.open(b"history", &sealed).unwrap().as_slice(),
        b"synthetic private command"
    );
    assert!(key.open(b"recent", &sealed).is_err());
    assert!(other.open(b"history", &sealed).is_err());
    assert!(device.open(b"history", &sealed).is_err());
    assert_ne!(
        key.seal(b"history", b"synthetic private command").unwrap(),
        sealed
    );
    for i in 0..sealed.len() {
        let mut changed = sealed.clone();
        changed[i] ^= 1;
        assert!(key.open(b"history", &changed).is_err());
    }
    for i in 0..sealed.len() {
        assert!(key.open(b"history", &sealed[..i]).is_err());
    }
    assert!(key.seal(&[0; 513], b"secret").is_err());
}

/// DT-114: what the interface does itself each time it saves the history, the
/// longest there can be: to look whether it is JSON, and to encrypt it. The
/// disk is apart.
#[test]
#[ignore = "release-mode measurement: a time, not a count"]
fn sealing_the_longest_history() {
    let commands: Vec<_> = (0..2000)
        .map(|n| {
            serde_json::json!({
                "command": format!("kubectl -n production logs deploy/api-{n} --tail=200 --since=1h"),
                "where": "host:0192f0c1-2d3e-7a4b-8c5d-6e7f8091a2b3",
                "label": format!("web-{n} · deploy@web-{n}.example.com:22"),
                "at": 1_798_000_000_000_u64 + n,
                "origin": "own",
                "binding": "[\"ssh\",\"web.example.com\",22,\"SHA256:0123456789abcdef\",\"deploy\"]",
            })
        })
        .collect();
    let text = serde_json::json!({ "version": 1, "commands": commands }).to_string();
    let key = LocalKey::generate().unwrap();
    let mut took: Vec<_> = (0..50)
        .map(|_| {
            let start = std::time::Instant::now();
            serde_json::from_str::<serde::de::IgnoredAny>(&text).unwrap();
            std::hint::black_box(key.seal(b"history", text.as_bytes()).unwrap());
            start.elapsed()
        })
        .collect();
    took.sort();
    let what = format!(
        "microseconds to seal a history of {} KiB",
        text.len() / 1024
    );
    openward_measure::measured("DT-114", &what, took[25].as_micros());
    // Less than a frame, with room for a slow machine.
    assert!(took[25] < std::time::Duration::from_millis(16), "{took:?}");
}
