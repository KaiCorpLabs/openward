//! What someone may hand over as a copy of a vault: any bytes are read or
//! refused, never a panic or memory without end. Nothing here goes through
//! a password, whose derivation would take most of the time.

use proptest::collection::vec;
use proptest::prelude::*;
use proptest::sample::{Index, select};
use serde_json::json;
use vaelik_crypto::{password::KdfParams, unlock::RecoveryKit};
use vaelik_vault::{Vault, backup::Snapshot};
use zeroize::Zeroizing;

const JSON: &str = include_str!("fixtures/vault-d7.json");
const ARCHIVE: &[u8] = include_bytes!("fixtures/vault-d7.vaelik");
/// Private metadata with one entry: `device_defaults`, of two bytes.
const METADATA: &[u8] = b"VKPM\x01\0\0\0\x01\0\0\0\x0fdevice_defaults\0\0\0\x02\x07\x08";

/// Of the fixtures, as their README says.
fn kit() -> Zeroizing<String> {
    RecoveryKit::from_secret(Zeroizing::new([42; 32])).text()
}

/// Something done to bytes that were right.
#[derive(Clone, Debug)]
enum Edit {
    /// Another byte in its place: never the same one.
    Flip(Index, u8),
    Put(Index, u8),
    Insert(Index, u8),
    Cut(Index),
    /// A stretch of it, again right after.
    Repeat(Index, usize),
}

/// The bytes put are most often ones that mean something in JSON.
fn edit() -> impl Strategy<Value = Edit> {
    let byte = || prop_oneof![select(&b"0123456789abcdef\"\\{}[]:,-. \n"[..]), any::<u8>(),];
    prop_oneof![
        4 => (any::<Index>(), 1..=u8::MAX).prop_map(|(at, x)| Edit::Flip(at, x)),
        4 => (any::<Index>(), byte()).prop_map(|(at, b)| Edit::Put(at, b)),
        2 => (any::<Index>(), byte()).prop_map(|(at, b)| Edit::Insert(at, b)),
        1 => any::<Index>().prop_map(Edit::Cut),
        1 => (any::<Index>(), 1..64usize).prop_map(|(at, n)| Edit::Repeat(at, n)),
    ]
}

fn edited(bytes: &[u8], edits: &[Edit]) -> Vec<u8> {
    let mut out = bytes.to_vec();
    for edit in edits {
        if out.is_empty() {
            break;
        }
        match edit {
            Edit::Flip(at, x) => *at.get_mut(&mut out) ^= x,
            Edit::Put(at, b) => *at.get_mut(&mut out) = *b,
            Edit::Insert(at, b) => out.insert(at.index(out.len()), *b),
            Edit::Cut(at) => out.truncate(at.index(out.len())),
            Edit::Repeat(at, n) => {
                let from = at.index(out.len());
                let to = out.len().min(from + n);
                let rest = out.split_off(to);
                out.extend_from_within(from..);
                out.extend(rest);
            }
        }
    }
    out
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap())
        .collect()
}

/// The id and the CBOR of each item of the fixture.
fn items() -> Vec<(String, Vec<u8>)> {
    let copy: serde_json::Value = serde_json::from_str(JSON).unwrap();
    let text = |v: &serde_json::Value| v.as_str().unwrap().to_owned();
    copy["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| (text(&i["id"]), unhex(&text(&i["body_cbor_hex"]))))
        .collect()
}

/// A copy of these items without their previews, which would give away any
/// change in them before it is looked at.
fn copy(items: &[(String, Vec<u8>)], metadata: &[u8]) -> Vec<u8> {
    let items: Vec<_> = items
        .iter()
        .map(|(id, body)| json!({"id": id, "revision": 1, "body_cbor_hex": hex(body)}))
        .collect();
    serde_json::to_vec(&json!({
        "format": "vaelik-vault",
        "version": 1,
        "private_metadata_hex": hex(metadata),
        "items": items,
    }))
    .unwrap()
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(256))]

    #[test]
    fn any_bytes_are_refused(bytes in vec(any::<u8>(), 0..2048)) {
        prop_assert!(Snapshot::parse(&bytes).is_err());
        prop_assert!(Snapshot::open(&bytes, kit().as_bytes(), true).is_err());
    }

    /// The file says what is in it twice, and the two must agree: what is
    /// still taken has the two items it had.
    #[test]
    fn a_changed_copy_in_json_is_read_or_refused(edits in vec(edit(), 1..4)) {
        if let Ok(snapshot) = Snapshot::parse(&edited(JSON.as_bytes(), &edits)) {
            prop_assert_eq!(snapshot.summary().items, 2);
        }
    }

    /// All of it is authenticated: no byte of it may be another, and none
    /// may be missing.
    #[test]
    fn a_changed_encrypted_copy_never_opens(at in any::<Index>(), x in 1..=u8::MAX) {
        for edit in [Edit::Flip(at, x), Edit::Cut(at)] {
            let bytes = edited(ARCHIVE, &[edit]);
            prop_assert!(Snapshot::open(&bytes, kit().as_bytes(), true).is_err());
        }
    }
}

/// Past the checks of the file itself: items and metadata that are not what
/// any version wrote, up to the last step before they are saved.
#[test]
fn changed_items_are_prepared_or_refused() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("target.db");
    drop(Vault::open(&path).unwrap());
    let password = b"Public D7 fixture password";
    // One for all the cases: preparing writes nothing.
    let target = Vault::migrate_with_recovery(
        &path,
        password,
        KdfParams::new(65536, 1).unwrap(),
        &RecoveryKit::from_secret(Zeroizing::new([93; 32])),
    )
    .unwrap()
    .unlock(password)
    .unwrap();

    let items = items();
    // As they are, they are taken: what is refused below is for its changes.
    let whole = Snapshot::parse(&copy(&items, METADATA)).unwrap();
    assert_eq!((whole.summary().items, whole.summary().secrets), (2, 1));
    target.prepare_restore(whole).unwrap();

    let edits = || vec(edit(), 0..4);
    proptest!(ProptestConfig::with_cases(256), |(
        host in edits(),
        secret in edits(),
        metadata in prop_oneof![3 => Just(Vec::new()), 1 => edits()],
    )| {
        let mut items = items.clone();
        items[0].1 = edited(&items[0].1, &host);
        items[1].1 = edited(&items[1].1, &secret);
        let metadata = edited(METADATA, &metadata);
        if let Ok(snapshot) = Snapshot::parse(&copy(&items, &metadata)) {
            prop_assert_eq!(snapshot.summary().items, 2);
            let _ = target.prepare_restore(snapshot);
        }
    });
    target.empty_for_restore().unwrap();
}

/// Said twice, one of the two would be ignored without a word.
#[test]
fn a_repeated_key_or_half_a_byte_is_refused() {
    let lines: Vec<&str> = JSON.lines().collect();
    Snapshot::parse(lines.join("\n").as_bytes()).unwrap();
    for key in [
        "format",
        "version",
        "private_metadata_hex",
        "id",
        "revision",
        "body_cbor_hex",
    ] {
        let start = format!("\"{key}\": ");
        let at = lines
            .iter()
            .position(|l| l.trim_start().starts_with(&start))
            .unwrap();
        let mut twice = lines.clone();
        twice.insert(at, lines[at]);
        assert!(
            Snapshot::parse(twice.join("\n").as_bytes()).is_err(),
            "{key}"
        );
        if key.ends_with("_hex") {
            let short = lines[at].replacen("\",", "", 1);
            let short = format!("{}\",", &short[..short.len() - 1]);
            let mut odd = lines.clone();
            odd[at] = &short;
            assert!(Snapshot::parse(odd.join("\n").as_bytes()).is_err(), "{key}");
        }
    }
}

/// Nested deeper than any copy is: refused, without running out of stack.
#[test]
fn deep_nesting_does_not_overflow() {
    let deep = 100_000;
    let (open, close) = ("[".repeat(deep), "]".repeat(deep));
    let id = items().remove(0).0;
    let empty = hex(b"VKPM\x01\0\0\0\0");
    let around = |items: &str| {
        format!(
            r#"{{"format":"vaelik-vault","version":1,"private_metadata_hex":"{empty}","items":{items}}}"#
        )
    };
    // The frame is right: without items, it is a copy.
    Snapshot::parse(around("[]").as_bytes()).unwrap();
    for json in [
        format!("{open}{close}"),
        "{\"a\":".repeat(deep),
        around(&format!("{open}{close}")),
        around(&format!(
            r#"[{{"id":"{id}","revision":1,"body_cbor_hex":"a0","body":{{"type":"host","x":{open}{close}}}}}]"#
        )),
    ] {
        assert!(Snapshot::parse(json.as_bytes()).is_err());
    }

    // In CBOR: lists, maps whose key is a map, and tags.
    for (each, last) in [(0x81, 0x80), (0xa1, 0xa0), (0xc1, 0x00)] {
        // {"x": …}, as a body is a map.
        let mut body = b"\xa1\x61x".to_vec();
        body.extend(std::iter::repeat_n(each, deep));
        body.push(last);
        if each == 0xa1 {
            // The value of each of those keys.
            body.extend(std::iter::repeat_n(0x00, deep));
        }
        let bytes = copy(&[(id.clone(), body)], b"VKPM\x01\0\0\0\0");
        assert!(Snapshot::parse(&bytes).is_err(), "{each:x}");
    }
}
