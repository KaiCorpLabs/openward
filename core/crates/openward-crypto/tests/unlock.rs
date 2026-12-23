use openward_crypto::{
    Error,
    hierarchy::{KemSuite, VaultHeader},
    password::KdfParams,
    unlock::{Purpose, RecoveryKit, UnlockBox},
};

#[test]
fn native_and_recovery_are_separate_and_both_survive_a_password_rewrap() {
    let params = KdfParams::new(65536, 1).unwrap();
    let (header, keys) = VaultHeader::create(
        [1; 16],
        [2; 16],
        b"public password",
        params,
        KemSuite::XWingDraft06Pq05,
    )
    .unwrap();
    let kit = RecoveryKit::generate().unwrap();
    let native = UnlockBox::seal(&header, &keys, kit.secret(), Purpose::Native).unwrap();
    let recovery = UnlockBox::seal(&header, &keys, kit.secret(), Purpose::Recovery).unwrap();
    assert_eq!(
        native
            .open(&header, kit.secret(), Purpose::Native)
            .unwrap()
            .vault
            .secret(),
        keys.vault.secret()
    );
    assert!(matches!(
        native.open(&header, kit.secret(), Purpose::Recovery),
        Err(Error::Context)
    ));
    let changed =
        VaultHeader::from_keys([1; 16], [2; 16], 1, b"different password", params, &keys).unwrap();
    // Not tied to the password box: changing the password removes it.
    assert!(native.survives_rewrap() && recovery.survives_rewrap());
    assert_eq!(
        native
            .open(&changed, kit.secret(), Purpose::Native)
            .unwrap()
            .vault
            .secret(),
        keys.vault.secret()
    );
    let foreign =
        VaultHeader::from_keys([1; 16], [3; 16], 1, b"public password", params, &keys).unwrap();
    assert!(
        native
            .open(&foreign, kit.secret(), Purpose::Native)
            .is_err()
    );
    assert_eq!(
        recovery
            .open(&changed, kit.secret(), Purpose::Recovery)
            .unwrap()
            .vault
            .secret(),
        keys.vault.secret()
    );
    for at in 0..174 {
        let mut bytes = recovery.to_bytes();
        bytes[at] ^= 1;
        assert!(
            UnlockBox::from_bytes(&bytes)
                .and_then(|b| b.open(&header, kit.secret(), Purpose::Recovery))
                .is_err()
        );
    }
    for n in 0..174 {
        assert!(UnlockBox::from_bytes(&recovery.to_bytes()[..n]).is_err());
    }
    assert!(recovery.open(&header, &[0; 32], Purpose::Recovery).is_err());
}

#[test]
fn recovery_kit_roundtrips_with_checksum_and_rejects_typoes_and_oversized_text() {
    let kit = RecoveryKit::generate().unwrap();
    let text = kit.text();
    assert_eq!(
        RecoveryKit::parse(&text.to_ascii_lowercase())
            .unwrap()
            .secret(),
        kit.secret()
    );
    let mut typo = text.to_string();
    typo.replace_range(6..7, if &text[6..7] == "0" { "1" } else { "0" });
    assert!(RecoveryKit::parse(&typo).is_err());
    assert!(RecoveryKit::parse(&"x".repeat(257)).is_err());
    assert!(RecoveryKit::parse("OWRK1-🤷").is_err());
}

#[test]
fn a_kit_has_one_text() {
    let kit = RecoveryKit::from_secret(zeroize::Zeroizing::new([0x0a; 32]));
    let text = kit.text();
    // No room to grow into: nothing was copied while writing it.
    assert_eq!(text.capacity(), text.len());
    assert!(RecoveryKit::parse(&text).is_ok());
    for (at, with) in [(6, "+A"), (8, "+A"), (text.len() - 8, "+")] {
        let mut signed = text.to_string();
        signed.replace_range(at..at + with.len(), with);
        assert!(RecoveryKit::parse(&signed).is_err(), "{signed}");
    }
}

#[test]
fn another_cost_keeps_the_vault_and_its_other_factors() {
    let params = KdfParams::new(65536, 1).unwrap();
    let password = "contrasen\u{303}a pública";
    let (header, keys) = VaultHeader::create(
        [1; 16],
        [2; 16],
        password.as_bytes(),
        params,
        KemSuite::X25519Rfc9180,
    )
    .unwrap();
    let native = UnlockBox::seal(&header, &keys, &[7; 32], Purpose::Native).unwrap();
    let more = KdfParams::new(65536, 2).unwrap();
    let next = header
        .with_params("contraseña pública".as_bytes(), more)
        .unwrap();
    assert_eq!(next.kdf_params(), more);
    assert!(next.identity() == header.identity() && next != header);
    assert_eq!(
        next.unlock(password.as_bytes()).unwrap().vault.secret(),
        keys.vault.secret()
    );
    native.open(&next, &[7; 32], Purpose::Native).unwrap();
    assert!(header.with_params(b"another password", more).is_err());
    let other =
        VaultHeader::from_keys([1; 16], [3; 16], 1, password.as_bytes(), params, &keys).unwrap();
    assert_ne!(other.identity(), header.identity());
}
