//! A copy of the vault, encrypted (OWVA version 1) and in JSON, as OpenWard
//! 0.4.0-beta.5 writes them. Public test values only. `make.sh` runs it from
//! the tag.
use openward_crypto::{password::KdfParams, unlock::RecoveryKit};
use openward_vault::{
    SecretKind, Vault,
    proto::{Data, Host},
};

fn main() {
    let out = std::env::args().nth(1).expect("usage: fixture <copy>");
    let out = std::path::Path::new(&out);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vault.db");
    drop(Vault::open(&path).unwrap());
    let password = b"Public D7 fixture password";
    let kit = RecoveryKit::from_secret(zeroize::Zeroizing::new([42; 32]));
    let mut v =
        Vault::migrate_with_recovery(&path, password, KdfParams::new(65536, 1).unwrap(), &kit)
            .unwrap()
            .unlock(password)
            .unwrap();
    v.create(Data::Host(Host {
        label: "Public D7 backup fixture".into(),
        address: "backup.invalid".into(),
        ..Default::default()
    }))
    .unwrap();
    v.save_secret(
        SecretKind::Password,
        "Public fixture secret",
        "fixture:binding",
        "public D7 test secret",
    )
    .unwrap();
    std::fs::write(out, v.export_backup().unwrap().data).unwrap();
    let json = v.export_json(password, true).unwrap().data;
    std::fs::write(out.with_extension("json"), json.as_slice()).unwrap();
}
