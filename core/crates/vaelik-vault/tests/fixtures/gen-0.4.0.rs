//! An encrypted vault (format 3) as OpenWard 0.4.0-beta.5 writes it: a
//! password with its accents typed as separate marks, a kit, saved secrets
//! and the native unlock enabled. Public test values only. `make.sh` runs
//! it from the tag.
include!("items-0.3.4.rs");
use openward_crypto::{password::KdfParams, unlock::RecoveryKit};
use openward_vault::SecretKind;

fn main() {
    let path = std::env::args().nth(1).expect("usage: fixture <vault.sqlite>");
    let path = std::path::Path::new(&path);
    fill(&mut Vault::open(path).unwrap());
    let password = "contrasen\u{303}a pu\u{301}blica de prueba";
    let kit = RecoveryKit::from_secret(zeroize::Zeroizing::new([42; 32]));
    let mut v = Vault::migrate_with_recovery(
        path,
        password.as_bytes(),
        KdfParams::new(65536, 1).unwrap(),
        &kit,
    )
    .unwrap()
    .unlock(password.as_bytes())
    .unwrap();
    v.require_protected_storage().unwrap();
    for (kind, label, binding, value) in [
        (SecretKind::Password, "web", "web.example.com:2222:ops:fp", "public test password"),
        (SecretKind::Passphrase, "id_deploy", "SHA256:test", "public test passphrase"),
        (SecretKind::PrivateKey, "clave", "SHA256:other", "public test text, not a key"),
    ] {
        v.save_secret(kind, label, binding, value).unwrap();
    }
    let id = format!("{}{}", v.native_namespace().unwrap(), "ab".repeat(16));
    v.enroll_native(&id, &[9; 32]).unwrap();
}
