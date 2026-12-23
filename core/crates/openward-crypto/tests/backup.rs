//! What opens a copy is what its version says, and nothing else in it helps.
use openward_crypto::{
    Error,
    backup::{Opens, open, seal},
    hierarchy::{KemSuite, UnlockedKeys, VaultHeader, VaultIdentity},
    password::KdfParams,
    unlock::{Purpose, RecoveryKit, UnlockBox},
};

const PASSWORD: &[u8] = b"public test password";

fn vault() -> (VaultHeader, UnlockedKeys, RecoveryKit, Vec<u8>) {
    let (header, keys) = VaultHeader::create(
        [1; 16],
        [2; 16],
        PASSWORD,
        KdfParams::new(65536, 1).unwrap(),
        KemSuite::X25519Rfc9180,
    )
    .unwrap();
    let kit = RecoveryKit::generate().unwrap();
    let recovery = UnlockBox::seal(&header, &keys, kit.secret(), Purpose::Recovery)
        .unwrap()
        .to_bytes();
    (header, keys, kit, recovery)
}

#[test]
fn a_kit_only_copy_has_nothing_to_try_a_password_against() {
    let (header, keys, kit, recovery) = vault();
    let both = seal(
        &header,
        &recovery,
        &keys.vault,
        b"items",
        Opens::PasswordOrKit,
    )
    .unwrap();
    let only = seal(&header, &recovery, &keys.vault, b"items", Opens::KitOnly).unwrap();
    assert_eq!(Opens::of(&both), Ok(Opens::PasswordOrKit));
    assert_eq!(Opens::of(&only), Ok(Opens::KitOnly));
    let has = |bytes: &[u8], what: &[u8]| bytes.windows(what.len()).any(|w| w == what);
    assert!(has(&both, b"OWKB") && has(&both, b"OWVH"));
    assert!(!has(&only, b"OWKB") && !has(&only, b"OWVH"));
    let kit = kit.text();
    for copy in [&both, &only] {
        assert_eq!(*open(copy, kit.as_bytes(), true).unwrap(), b"items");
    }
    assert_eq!(*open(&both, PASSWORD, false).unwrap(), b"items");
    assert_eq!(open(&only, PASSWORD, false), Err(Error::Credential));
    let other = RecoveryKit::generate().unwrap().text();
    assert_eq!(open(&only, other.as_bytes(), true), Err(Error::Credential));
}

#[test]
fn a_copy_does_not_open_altered_or_as_another_version() {
    let (header, keys, kit, recovery) = vault();
    let kit = kit.text();
    for opens in [Opens::PasswordOrKit, Opens::KitOnly] {
        let good = seal(&header, &recovery, &keys.vault, b"items", opens).unwrap();
        for at in 0..good.len() {
            let mut bad = good.clone();
            bad[at] ^= 1;
            assert!(open(&bad, kit.as_bytes(), true).is_err(), "{opens:?} {at}");
        }
        for len in 0..good.len() {
            assert!(open(&good[..len], kit.as_bytes(), true).is_err());
        }
        let mut long = good.clone();
        long.push(0);
        assert!(open(&long, kit.as_bytes(), true).is_err());
        let mut newer = good;
        newer[4] = 3;
        assert_eq!(Opens::of(&newer), Err(Error::Version(3)));
        assert_eq!(open(&newer, kit.as_bytes(), true), Err(Error::Version(3)));
    }
    // A header where the identity goes, or the other way round.
    assert!(VaultIdentity::from_bytes(&header.to_bytes()).is_err());
    assert!(VaultHeader::from_bytes(&header.identity().to_bytes()).is_err());
    assert_eq!(
        VaultIdentity::from_bytes(&header.identity().to_bytes()).as_ref(),
        Ok(header.identity())
    );
}

#[test]
fn a_copy_never_takes_the_wrapper_of_this_machines_biometrics() {
    let (header, keys, _, _) = vault();
    let native = UnlockBox::seal(&header, &keys, &[7; 32], Purpose::Native)
        .unwrap()
        .to_bytes();
    for opens in [Opens::PasswordOrKit, Opens::KitOnly] {
        assert_eq!(
            seal(&header, &native, &keys.vault, b"items", opens),
            Err(Error::Context)
        );
    }
}
