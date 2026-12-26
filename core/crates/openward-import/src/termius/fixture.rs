//! Termius's databases as Chromium writes them, for the tests: a table is a
//! database with one store of its name, all in one LevelDB log. Only what
//! [`super::leveldb`], [`super::idb`] and [`super::v8`] read back.

use std::path::Path;

use super::crypto;
use super::v8::Value;

/// The key everything here is encrypted with.
pub const KEY: [u8; 32] = [0x42; 32];

/// A field as Termius encrypts it. The nonce comes from the text: enough
/// for made-up data, and the same on every run.
pub fn enc(text: &str) -> Value {
    let mut nonce = [0; 24];
    for (i, b) in text.bytes().enumerate() {
        nonce[i % 24] ^= b.wrapping_add(i as u8);
    }
    Value::String(crypto::encrypt(&KEY, &nonce, text))
}

pub fn text(s: &str) -> Value {
    Value::String(s.into())
}

pub fn object(fields: Vec<(&str, Value)>) -> Value {
    Value::Object(fields.into_iter().map(|(k, v)| (k.into(), v)).collect())
}

/// How a record points at another, once synced.
pub fn reference(id: i64) -> Value {
    object(vec![("id", Value::Int(id)), ("local_id", Value::Int(id))])
}

fn varint(mut n: u64, out: &mut Vec<u8>) {
    while n >= 128 {
        out.push(n as u8 | 128);
        n >>= 7;
    }
    out.push(n as u8);
}

fn sized(bytes: &[u8], out: &mut Vec<u8>) {
    varint(bytes.len() as u64, out);
    out.extend(bytes);
}

/// A value in V8's format, without its header.
fn v8(value: &Value, out: &mut Vec<u8>) {
    match value {
        Value::Null => out.push(b'0'),
        Value::Bool(b) => out.push(if *b { b'T' } else { b'F' }),
        Value::Int(n) => {
            out.push(b'I');
            varint(((n << 1) ^ (n >> 63)) as u64, out);
        }
        Value::String(s) => {
            assert!(s.is_ascii(), "written as Latin-1");
            out.push(b'"');
            sized(s.as_bytes(), out);
        }
        Value::Object(fields) => {
            out.push(b'o');
            for (name, field) in fields {
                v8(&Value::String(name.clone()), out);
                v8(field, out);
            }
            out.push(b'{');
            varint(fields.len() as u64, out);
        }
        other => panic!("{other:?} is in none of these tables"),
    }
}

/// A record's value: its version, Blink's header and V8's.
pub fn stored(value: &Value) -> Vec<u8> {
    let mut out = vec![1, 0xff, 20, 0xff, 15];
    v8(value, &mut out);
    out
}

/// A string with its length, in UTF-16BE.
fn name(s: &str, out: &mut Vec<u8>) {
    varint(s.encode_utf16().count() as u64, out);
    out.extend(s.encode_utf16().flat_map(u16::to_be_bytes));
}

/// By primary key, each as [`stored`] (or whatever a damaged one holds).
pub type Records = Vec<(i64, Vec<u8>)>;

/// Writes `tables` in `dir`, each its name and its records.
pub fn write(dir: &Path, tables: &[(&str, Records)]) {
    const BLOCK: usize = 32 * 1024;
    const HEADER: usize = 7;
    let mut entries: Vec<(Vec<u8>, Vec<u8>)> = Vec::new();
    for (db, (table, records)) in (1u8..).zip(tables) {
        let mut key = vec![0, 0, 0, 0, 201];
        name("file__0", &mut key);
        name(table, &mut key);
        entries.push((key, vec![db]));
        let store: Vec<u8> = table.encode_utf16().flat_map(u16::to_be_bytes).collect();
        entries.push((vec![0, db, 0, 0, 50, 1, 0], store));
        for (id, value) in records {
            let mut key = vec![0, db, 1, 1, 3];
            key.extend((*id as f64).to_le_bytes());
            entries.push((key, value.clone()));
        }
    }
    // A batch for each entry, cut where a block of the log ends.
    let mut log = Vec::new();
    for (seq, (key, value)) in (1u64..).zip(&entries) {
        let mut batch = seq.to_le_bytes().to_vec();
        batch.extend(1u32.to_le_bytes());
        batch.push(1);
        sized(key, &mut batch);
        sized(value, &mut batch);
        let mut rest = &batch[..];
        let mut first = true;
        while first || !rest.is_empty() {
            let room = BLOCK - log.len() % BLOCK;
            if room < HEADER {
                log.resize(log.len() + room, 0);
                continue;
            }
            let (part, left) = rest.split_at(rest.len().min(room - HEADER));
            log.extend([0; 4]);
            log.extend((part.len() as u16).to_le_bytes());
            log.push(match (first, left.is_empty()) {
                (true, true) => 1,
                (true, false) => 2,
                (false, false) => 3,
                (false, true) => 4,
            });
            log.extend(part);
            rest = left;
            first = false;
        }
    }
    std::fs::write(dir.join("000001.log"), log).unwrap();
}
