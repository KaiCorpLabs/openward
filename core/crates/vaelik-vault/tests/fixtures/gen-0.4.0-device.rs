//! A vault protected by the device alone (format 4) as OpenWard
//! 0.4.0-beta.5 writes it, with a public test key. `make.sh` runs it from
//! the tag.
include!("items-0.3.4.rs");

fn main() {
    let path = std::env::args().nth(1).expect("usage: fixture <vault.sqlite>");
    let path = std::path::Path::new(&path);
    let mut v = Vault::open(path).unwrap();
    fill(&mut v);
    let id = format!("{}{}", v.device_namespace().unwrap(), "cd".repeat(16));
    drop(v);
    let v = Vault::migrate_device(path, &[53; 32], &id)
        .unwrap()
        .unlock(&[53; 32])
        .unwrap();
    v.require_protected_storage().unwrap();
}
