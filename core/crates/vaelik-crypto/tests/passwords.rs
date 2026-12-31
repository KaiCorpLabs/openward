//! A password is the same one whichever way a keyboard spells its accents.
use vaelik_crypto::{
    Error,
    hierarchy::{AccountKey, KemSuite},
    password::{KdfParams, PasswordBox, normalize},
    recovery::AccountPackage,
    unlock::RecoveryKit,
};
use zeroize::Zeroizing;

const COMPOSED: &str = "contraseña pública del ñandú";
const DECOMPOSED: &str = "contrasen\u{303}a pu\u{301}blica del n\u{303}andu\u{301}";

fn params() -> KdfParams {
    KdfParams::new(65536, 1).unwrap()
}
fn vectors(file: &str) -> serde_json::Value {
    serde_json::from_str(file).unwrap()
}
fn bytes(v: &serde_json::Value) -> Vec<u8> {
    hex::decode(v.as_str().unwrap()).unwrap()
}
fn kit() -> RecoveryKit {
    RecoveryKit::from_secret(Zeroizing::new([42; 32]))
}

/// Sealed as 0.4.0-beta.5 did, which used the bytes as typed.
#[test]
fn records_of_released_versions_open_with_either_spelling() {
    let v = vectors(include_str!("vectors/passwords-v1.json"));
    let records = v["records"].as_array().unwrap();
    assert_eq!(records.len(), 2);
    for r in records {
        let key_box = PasswordBox::from_bytes(&bytes(&r["key_box"])).unwrap();
        let package = AccountPackage::from_bytes(&bytes(&r["package"])).unwrap();
        for typed in [COMPOSED, DECOMPOSED] {
            let form = &r["form"];
            assert_eq!(
                key_box
                    .open(typed.as_bytes(), b"public context")
                    .unwrap_or_else(|e| panic!("sealed {form}, typed {typed:?}: {e}"))
                    .as_slice(),
                b"public secret"
            );
            package
                .open(typed.as_bytes(), &kit())
                .unwrap_or_else(|e| panic!("sealed {form}, typed {typed:?}: {e}"));
        }
        assert_eq!(
            key_box.open("contrasena publica del nandu".as_bytes(), b"public context"),
            Err(Error::Credential)
        );
        // Read and written back, a record keeps its version.
        assert_eq!(key_box.to_bytes(), bytes(&r["key_box"]));
        assert_eq!(package.to_bytes(), bytes(&r["package"]));
    }
}

#[test]
fn new_records_open_with_either_spelling() {
    let account = AccountKey::generate(KemSuite::X25519Rfc9180).unwrap();
    for sealed in [COMPOSED, DECOMPOSED] {
        let b = PasswordBox::seal(sealed.as_bytes(), params(), b"c", b"secret").unwrap();
        let p = AccountPackage::seal(&account, sealed.as_bytes(), &kit(), params()).unwrap();
        let b = PasswordBox::from_bytes(&b.to_bytes()).unwrap();
        let p = AccountPackage::from_bytes(&p.to_bytes()).unwrap();
        for typed in [COMPOSED, DECOMPOSED] {
            assert_eq!(
                b.open(typed.as_bytes(), b"c").unwrap().as_slice(),
                b"secret"
            );
            p.open(typed.as_bytes(), &kit()).unwrap();
        }
    }
}

/// The form on disk of version 2, and its derivation as OpenSSL does it.
#[test]
fn frozen_records_of_version_2_open_on_every_platform() {
    let v = vectors(include_str!("vectors/passwords-v2.json"));
    let nfc = normalize(&bytes(&v["typed_utf8_hex"]));
    assert_eq!(*nfc, bytes(&v["nfc_utf8_hex"]));
    assert_eq!(*nfc, COMPOSED.as_bytes());
    let salt = bytes(&v["salt_hex"]).try_into().unwrap();
    assert_eq!(
        params().derive(&nfc, &salt).unwrap().as_slice(),
        bytes(&v["argon2id_hex"])
    );
    let key_box = bytes(&v["key_box"]);
    let package = bytes(&v["package"]);
    assert_eq!((key_box[4], package[4]), (2, 2));
    for typed in [COMPOSED, DECOMPOSED] {
        let b = PasswordBox::from_bytes(&key_box).unwrap();
        assert_eq!(
            b.open(typed.as_bytes(), b"public context")
                .unwrap()
                .as_slice(),
            b"public secret"
        );
        let account = AccountPackage::from_bytes(&package)
            .unwrap()
            .open(typed.as_bytes(), &kit())
            .unwrap();
        assert_eq!(account.secret().as_slice(), bytes(&v["account_secret_hex"]));
    }
}

/// The version is authenticated: passing one record for another does not
/// open it, not even with an ASCII password, where both derive the same key.
#[test]
fn a_record_does_not_open_as_another_version() {
    let account = AccountKey::generate(KemSuite::X25519Rfc9180).unwrap();
    let mut b = PasswordBox::seal(b"ascii password", params(), b"c", b"secret")
        .unwrap()
        .to_bytes();
    let mut p = AccountPackage::seal(&account, b"ascii password", &kit(), params())
        .unwrap()
        .to_bytes();
    b[4] = 1;
    p[4] = 1;
    assert_eq!(
        PasswordBox::from_bytes(&b)
            .unwrap()
            .open(b"ascii password", b"c"),
        Err(Error::Credential)
    );
    assert!(
        AccountPackage::from_bytes(&p)
            .unwrap()
            .open(b"ascii password", &kit())
            .is_err()
    );
    for unknown in [0, 3] {
        b[4] = unknown;
        p[4] = unknown;
        assert_eq!(
            PasswordBox::from_bytes(&b),
            Err(Error::Version(unknown.into()))
        );
        assert_eq!(
            AccountPackage::from_bytes(&p),
            Err(Error::Version(unknown.into()))
        );
    }
}
