use rusqlite::params;
use vaelik_proto::{
    ForwardKind, Group, Host, Identity, Jump, KnownHost, PortForward, Route, Settings, UseIdentity,
};

use super::*;
use crate::backup::Snapshot;

const PASSWORD: &[u8] = b"public password";

fn encrypted(path: &std::path::Path) -> Vault {
    drop(Vault::open(path).unwrap());
    Vault::migrate_with_recovery(
        path,
        PASSWORD,
        vaelik_crypto::password::KdfParams::new(65536, 1).unwrap(),
        &vaelik_crypto::unlock::RecoveryKit::generate().unwrap(),
    )
    .unwrap()
    .unlock(PASSWORD)
    .unwrap()
}

fn host(label: &str, group: Option<ItemId>, settings: Settings) -> Data {
    Data::Host(Host {
        label: label.into(),
        address: format!("{label}.example.com"),
        group,
        settings,
        ..Host::default()
    })
}

fn group(name: &str, parent: Option<ItemId>) -> Data {
    Data::Group(Group {
        name: name.into(),
        parent,
        ..Group::default()
    })
}

fn identity(user: &str) -> Data {
    Data::Identity(Identity {
        label: user.into(),
        settings: Settings {
            user: Some(user.into()),
            ..Settings::default()
        },
        ..Identity::default()
    })
}

fn stored(v: &Vault, id: ItemId) -> Vec<u8> {
    v.store
        .conn()
        .query_row(
            "SELECT envelope FROM items WHERE item_id=?1",
            [&id.as_bytes()[..]],
            |r| r.get(0),
        )
        .unwrap()
}

fn store(v: &Vault, id: ItemId, envelope: &[u8]) {
    v.store
        .conn()
        .execute(
            "UPDATE items SET envelope=?2 WHERE item_id=?1",
            params![&id.as_bytes()[..], envelope],
        )
        .unwrap();
}

/// Flips a bit of `id`'s ciphertext, which comes first in the envelope.
fn damage(v: &Vault, id: ItemId) -> Vec<u8> {
    let mut bytes = stored(v, id);
    bytes[12] ^= 1;
    store(v, id, &bytes);
    bytes
}

fn reopen(v: &mut Vault) {
    v.lock_in_place().unwrap();
    assert!(v.set_aside().is_empty(), "a locked vault says nothing");
    v.unlock_in_place(PASSWORD).unwrap();
}

fn rows(v: &Vault) -> i64 {
    v.store
        .conn()
        .query_row("SELECT count(*) FROM items", [], |r| r.get(0))
        .unwrap()
}

#[test]
fn a_damaged_row_does_not_keep_the_vault_closed() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let healthy = v.create(host("web", None, Settings::default())).unwrap();
    let lost = v.create(host("db", None, Settings::default())).unwrap();
    assert_eq!(v.host_keys_in_doubt(), None);
    let bytes = damage(&v, lost);
    reopen(&mut v);

    assert!(v.host(healthy).is_ok());
    assert!(matches!(v.host(lost), Err(Error::SetAside(id)) if id == lost));
    assert_eq!(v.unreadable(), 0, "damaged is not newer");
    let [aside] = v.set_aside() else {
        panic!("{:?}", v.set_aside())
    };
    assert_eq!(
        (aside.id, aside.damage, aside.bytes),
        (Some(lost), Damage::Unauthenticated, bytes.len() as u64)
    );
    assert_eq!(v.host_keys_in_doubt(), Some(Doubt::Damage));

    // Working on the rest leaves it byte for byte as it was.
    let rev = v.get(healthy).unwrap().rev;
    v.update(healthy, rev, host("web-2", None, Settings::default()))
        .unwrap();
    v.create(host("new", None, Settings::default())).unwrap();
    assert!(v.create_all(vec![(lost, group("no", None))]).is_err());
    assert!(v.delete(lost).is_err());
    reopen(&mut v);
    assert_eq!(stored(&v, lost), bytes);
    assert_eq!(v.set_aside().len(), 1);
}

/// Whatever is wrong with a row stays in that row.
#[test]
fn every_kind_of_damage_is_set_aside() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let healthy = v.create(host("web", None, Settings::default())).unwrap();
    let other = v.create(host("other", None, Settings::default())).unwrap();
    let sealed = stored(&v, other);
    let vault = v.id();
    let put = |vault: &[u8], item: &[u8], rev: i64, envelope: &[u8]| {
        v.store
            .conn()
            .execute(
                "INSERT INTO items VALUES (?1,?2,?3,?4)",
                params![vault, item, rev, envelope],
            )
            .unwrap();
    };
    let id = || ItemId::new().as_bytes().to_vec();
    let vault = vault.as_bytes().to_vec();
    put(&vault, b"short", 1, &sealed);
    put(&id(), &id(), 1, &sealed);
    put(&vault, &id(), -1, &sealed);
    put(&vault, &id(), 1, b"");
    put(&vault, &id(), 1, b"not an envelope");
    // Another item's, whole, in a place that is not its own.
    put(&vault, &id(), 1, &sealed);
    // As an unencrypted vault stores it: never read here.
    let plain = vaelik_proto::envelope::seal_plain(&v.get(healthy).unwrap().body);
    put(&vault, &id(), 1, &plain);
    // Another version's envelope: its number is not authentic either.
    let mut version = sealed.clone();
    let at = version.windows(2).position(|w| w == b"av").unwrap() + 2;
    version[at] = 2;
    put(&vault, &id(), 1, &version);
    reopen(&mut v);

    assert_eq!(v.items().count(), 2);
    assert_eq!(v.set_aside().len(), 8, "{:?}", v.set_aside());
    assert_eq!(v.unreadable(), 0);
    let export = v
        .export_backup(crate::backup::Opens::PasswordOrKit)
        .unwrap();
    assert_eq!(export.left_out, 8);
}

/// Header and private metadata stay as they were: without them nothing says
/// that the keys are the right ones.
#[test]
fn a_damaged_header_or_private_metadata_keeps_the_vault_closed() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vault.db");
    let mut v = encrypted(&path);
    v.create(host("web", None, Settings::default())).unwrap();
    let meta = |v: &Vault, key: &str| -> Vec<u8> {
        v.store
            .conn()
            .query_row("SELECT value FROM meta WHERE key=?1", [key], |r| r.get(0))
            .unwrap()
    };
    let set = |v: &Vault, key: &str, value: &[u8]| {
        v.store
            .conn()
            .execute("UPDATE meta SET value=?2 WHERE key=?1", params![key, value])
            .unwrap();
    };
    let good = meta(&v, store::PRIVATE);
    let mut bad = good.clone();
    bad[12] ^= 1;
    set(&v, store::PRIVATE, &bad);
    v.lock_in_place().unwrap();
    assert!(v.unlock_in_place(PASSWORD).is_err());
    assert!(v.is_locked() && v.items().count() == 0);
    set(&v, store::PRIVATE, &good);
    v.unlock_in_place(PASSWORD).unwrap();

    let mut header = meta(&v, store::CRYPTO);
    *header.last_mut().unwrap() ^= 1;
    set(&v, store::CRYPTO, &header);
    drop(v);
    assert!(Vault::open_encrypted(&path, PASSWORD).is_err());
}

/// What refers to a damaged item does not go on without it, and can still
/// be edited.
#[test]
fn nothing_goes_on_without_what_was_set_aside() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let team = v.create(group("team", None)).unwrap();
    let ops = v.create(identity("ops")).unwrap();
    let bastion = v
        .create(host("bastion", None, Settings::default()))
        .unwrap();
    let grouped = v
        .create(host("grouped", Some(team), Settings::default()))
        .unwrap();
    let login = Settings {
        identity: Some(UseIdentity::Id(ops)),
        ..Settings::default()
    };
    let named = v.create(host("named", None, login.clone())).unwrap();
    let route = Settings {
        route: Some(Route::Jump(vec![Jump::Host(bastion)])),
        ..Settings::default()
    };
    let jumped = v.create(host("jumped", None, route.clone())).unwrap();
    let tunnel = v
        .create(Data::PortForward(PortForward {
            label: "db".into(),
            host: bastion,
            kind: ForwardKind::Dynamic,
            listen_port: 1080,
            listen_address: None,
            dest_host: None,
            dest_port: None,
            autostart: false,
            source: None,
            imported: None,
            extra: Default::default(),
        }))
        .unwrap();
    for id in [team, ops, bastion] {
        damage(&v, id);
    }
    reopen(&mut v);
    assert_eq!(v.set_aside().len(), 3);

    let fails = |v: &Vault, id, by| {
        let e = v.effective(id).unwrap_err();
        assert!(matches!(e, Error::SetAside(i) if i == by), "{e}");
    };
    fails(&v, grouped, team);
    // Not as the local user, nor with the usual keys: damaged is not none.
    fails(&v, named, ops);

    // The rest of each can change; a new reference has to exist.
    for (id, data) in [
        (grouped, host("grouped-2", Some(team), Settings::default())),
        (named, host("named-2", None, login.clone())),
        (jumped, host("jumped-2", None, route)),
    ] {
        let rev = v.get(id).unwrap().rev;
        v.update(id, rev, data).unwrap();
    }
    assert!(matches!(
        v.create(host("other", Some(team), Settings::default())),
        Err(Error::SetAside(_))
    ));
    let rev = v.get(jumped).unwrap().rev;
    assert!(v.update(jumped, rev, host("jumped", None, login)).is_err());

    // Discarded, it is as if they had been deleted; but the route is not
    // changed for one that goes straight to the target.
    let numbers: Vec<i64> = v.set_aside().iter().map(|a| a.row).collect();
    assert_eq!(v.discard_set_aside(&numbers).unwrap(), 3);
    assert!(v.set_aside().is_empty() && v.host_keys_in_doubt().is_none());
    assert_eq!(v.host(grouped).unwrap().group, None);
    assert!(v.effective(grouped).is_ok());
    assert_eq!(v.host(named).unwrap().settings.identity, None);
    assert!(v.get(tunnel).is_none());
    assert!(matches!(
        &v.host(jumped).unwrap().settings.route,
        Some(Route::Jump(j)) if *j == [Jump::Host(bastion)]
    ));
    reopen(&mut v);
    assert_eq!(rows(&v), 3);
}

/// A row whose own id is the damage: what was filed under it cannot be told
/// from it, but once it is discarded nothing stays pointing nowhere.
#[test]
fn discarding_a_row_without_a_name_leaves_no_host_stranded() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let team = v.create(group("team", None)).unwrap();
    let other = v.create(group("other", None)).unwrap();
    let grouped = v
        .create(host("grouped", Some(team), Settings::default()))
        .unwrap();
    let elsewhere = v
        .create(host("elsewhere", Some(other), Settings::default()))
        .unwrap();
    v.store
        .conn()
        .execute(
            "UPDATE items SET item_id = x'00' WHERE item_id = ?1",
            params![team.as_bytes()],
        )
        .unwrap();
    damage(&v, other);
    reopen(&mut v);
    assert!(v.effective(grouped).is_err() && v.effective(elsewhere).is_err());

    let nameless = v.set_aside().iter().find(|a| a.id.is_none()).unwrap().row;
    assert_eq!(v.discard_set_aside(&[nameless]).unwrap(), 1);
    assert_eq!(v.host(grouped).unwrap().group, None);
    assert!(v.effective(grouped).is_ok());
    // Under one that is still set aside: as it was.
    assert_eq!(v.host(elsewhere).unwrap().group, Some(other));
}

/// It would come back into a group that is nowhere.
#[test]
fn a_deleted_host_does_not_come_back_once_something_is_discarded() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let team = v.create(group("team", None)).unwrap();
    let web = v
        .create(host("web", Some(team), Settings::default()))
        .unwrap();
    damage(&v, team);
    reopen(&mut v);
    // Until then it comes back as it was, in the group set aside.
    v.delete(web).unwrap();
    v.undo_delete(web).unwrap();
    assert_eq!(v.host(web).unwrap().group, Some(team));

    v.delete(web).unwrap();
    let numbers: Vec<i64> = v.set_aside().iter().map(|a| a.row).collect();
    assert_eq!(v.discard_set_aside(&numbers).unwrap(), 1);
    assert!(matches!(v.undo_delete(web), Err(Error::NotFound(_))));
    assert!(v.hosts().is_empty());
}

#[test]
fn a_row_that_opens_again_comes_back_and_is_never_discarded() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let pin = v.trust_host_key("db", 22, "ssh-ed25519 AAAA").unwrap();
    let web = v.create(host("web", None, Settings::default())).unwrap();
    let good = stored(&v, pin);
    damage(&v, pin);
    damage(&v, web);
    reopen(&mut v);
    assert!(v.known_hosts().is_empty() && v.host_keys_in_doubt().is_some());
    assert_eq!(v.retry_set_aside().unwrap(), 0);
    assert_eq!(v.set_aside().len(), 2);

    let numbers: Vec<i64> = v.set_aside().iter().map(|a| a.row).collect();
    store(&v, pin, &good);
    // It opens by now: asking to discard it finds it whole.
    assert_eq!(v.discard_set_aside(&numbers).unwrap(), 1);
    assert_eq!(v.known_hosts().len(), 1);
    assert!(v.set_aside().is_empty());
    assert_eq!(v.discard_set_aside(&numbers).unwrap(), 0);
    reopen(&mut v);
    assert_eq!((v.items().count(), rows(&v)), (1, 1));
    v.lock_in_place().unwrap();
    assert!(matches!(v.retry_set_aside(), Err(Error::Locked)));
    assert!(matches!(v.discard_set_aside(&numbers), Err(Error::Locked)));
}

/// A copy of what opens, that can be restored, and how many are not in it.
#[test]
fn the_rest_can_be_exported_and_restored() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let team = v.create(group("team", None)).unwrap();
    let web = v
        .create(host("web", Some(team), Settings::default()))
        .unwrap();
    assert_eq!(
        v.export_backup(crate::backup::Opens::PasswordOrKit)
            .unwrap()
            .left_out,
        0
    );
    damage(&v, team);
    reopen(&mut v);
    let archive = v
        .export_backup(crate::backup::Opens::PasswordOrKit)
        .unwrap();
    let json = v
        .export_json(
            &v.credentials().unwrap().verify_password(PASSWORD).unwrap(),
            true,
        )
        .unwrap();
    assert_eq!((archive.left_out, json.left_out), (1, 1));
    for (n, copy) in [
        Snapshot::open(&archive.data, PASSWORD, false).unwrap(),
        Snapshot::parse(&json.data).unwrap(),
    ]
    .into_iter()
    .enumerate()
    {
        assert_eq!(copy.summary().items, 1);
        let mut target = encrypted(&dir.path().join(format!("target-{n}.db")));
        let import = target.prepare_restore(copy).unwrap();
        target.apply_restore(import).unwrap();
        // The host is there; its group is not, and it says so.
        assert_eq!(target.host(web).unwrap().group, Some(team));
        assert!(matches!(target.effective(web), Err(Error::NotFound(id)) if id == team));
    }
}

/// The signature is not checked to open (ADR-005): the item works. A copy
/// takes only what carries it, and says that this one does not.
#[test]
fn an_item_with_a_bad_signature_stays_out_of_a_copy() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let web = v.create(host("web", None, Settings::default())).unwrap();
    let mut bytes = stored(&v, web);
    let at = bytes.windows(4).position(|w| w == b"csig").unwrap() + 10;
    bytes[at] ^= 1;
    store(&v, web, &bytes);
    reopen(&mut v);
    assert!(v.host(web).is_ok() && v.set_aside().is_empty());
    assert_eq!(
        v.export_backup(crate::backup::Opens::PasswordOrKit)
            .unwrap()
            .left_out,
        1
    );
    // Written again, it is signed again.
    let rev = v.get(web).unwrap().rev;
    v.update(web, rev, host("web", None, Settings::default()))
        .unwrap();
    assert_eq!(
        v.export_backup(crate::backup::Opens::PasswordOrKit)
            .unwrap()
            .left_out,
        0
    );
}

/// An unencrypted vault with a row that is not an item opens as before, and
/// says it as well.
#[test]
fn a_malformed_row_of_an_unencrypted_vault_is_set_aside() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vault.db");
    let mut v = Vault::open(&path).unwrap();
    v.create(Data::KnownHost(KnownHost {
        hosts: "db".into(),
        key: "ssh-ed25519 AAAA".into(),
        ..KnownHost::default()
    }))
    .unwrap();
    let web = v.create(host("web", None, Settings::default())).unwrap();
    store(&v, web, b"not CBOR");
    drop(v);
    let mut v = Vault::open(&path).unwrap();
    assert_eq!((v.set_aside().len(), v.unreadable()), (1, 0));
    assert_eq!(v.set_aside()[0].damage, Damage::Malformed);
    assert_eq!(v.host_keys_in_doubt(), Some(Doubt::Damage));
    let numbers = [v.set_aside()[0].row];
    assert_eq!(v.discard_set_aside(&numbers).unwrap(), 1);
    assert_eq!(v.host_keys_in_doubt(), None);
    assert_eq!(v.known_hosts().len(), 1);
}

/// Puts in `id` what a newer version would write: authentic, and not for
/// this one to read.
fn from_a_newer_version(v: &Vault, id: ItemId, body: ciborium::Value) {
    use vaelik_crypto::{
        envelope::{Envelope, Header},
        plaintext,
    };
    let (header, keys) = (
        v.store.header.as_ref().unwrap(),
        v.store.keys.as_ref().unwrap(),
    );
    let mut raw = Vec::new();
    ciborium::into_writer(&body, &mut raw).unwrap();
    let sealed = Envelope::seal(
        Header {
            vault: header.vault_id(),
            item: *id.as_bytes(),
            device: header.device_id(),
            key_gen: header.generation(),
            parents: vec![],
        },
        &plaintext::snapshot(&raw, v.store.clock).unwrap(),
        &keys.vault,
        keys.device.signer(),
    )
    .unwrap()
    .to_bytes();
    store(v, id, &sealed);
}
/// Of a type this version does not know.
fn unknown_type() -> ciborium::Value {
    ciborium::Value::Map(vec![
        ("type".into(), "from_the_future".into()),
        ("created".into(), 1.into()),
        ("modified".into(), 1.into()),
    ])
}
/// Written in a way that not even its type can be told.
fn unknown_shape() -> ciborium::Value {
    ciborium::Value::Map(vec![("kind".into(), 7.into())])
}

/// What a newer version wrote is there, and only this one cannot read it:
/// discarding something else does not take it for lost.
#[test]
fn discarding_a_row_without_a_name_spares_what_refers_to_a_newer_version_s() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let team = v.create(group("team", None)).unwrap();
    let ops = v.create(identity("ops")).unwrap();
    let web = v
        .create(host(
            "web",
            Some(team),
            Settings {
                identity: Some(UseIdentity::Id(ops)),
                ..Settings::default()
            },
        ))
        .unwrap();
    let bastion = v
        .create(host("bastion", None, Settings::default()))
        .unwrap();
    let tunnel = v
        .create(Data::PortForward(PortForward {
            label: "db".into(),
            host: bastion,
            kind: ForwardKind::Dynamic,
            listen_port: 1080,
            listen_address: None,
            dest_host: None,
            dest_port: None,
            autostart: false,
            source: None,
            imported: None,
            extra: Default::default(),
        }))
        .unwrap();
    let nameless = v.create(host("lost", None, Settings::default())).unwrap();
    from_a_newer_version(&v, team, unknown_type());
    from_a_newer_version(&v, ops, unknown_type());
    from_a_newer_version(&v, bastion, unknown_shape());
    v.store
        .conn()
        .execute(
            "UPDATE items SET item_id = x'00' WHERE item_id = ?1",
            params![nameless.as_bytes()],
        )
        .unwrap();
    reopen(&mut v);
    assert_eq!((v.unreadable(), v.set_aside().len()), (3, 1));

    let row = v.set_aside()[0].row;
    assert_eq!(v.discard_set_aside(&[row]).unwrap(), 1);
    let kept = v.host(web).unwrap();
    assert_eq!(kept.group, Some(team));
    assert_eq!(kept.settings.identity, Some(UseIdentity::Id(ops)));
    assert!(v.get(tunnel).is_some());
    // Nor does a new item take the place of one of them.
    assert!(v.create_all(vec![(team, group("no", None))]).is_err());
    reopen(&mut v);
    assert_eq!((v.unreadable(), rows(&v)), (3, 5));
}

/// A key of a newer version may be missing from the ones that are read, so
/// there is a doubt; but nothing is damaged.
#[test]
fn the_doubt_says_whether_it_is_damage_or_a_newer_version() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = encrypted(&dir.path().join("vault.db"));
    let web = v.create(host("web", None, Settings::default())).unwrap();
    let other = v.create(host("other", None, Settings::default())).unwrap();
    assert_eq!(v.host_keys_in_doubt(), None);
    // Its type can be told, and it is not a host key.
    from_a_newer_version(&v, web, unknown_type());
    reopen(&mut v);
    assert_eq!(v.host_keys_in_doubt(), None);
    from_a_newer_version(&v, web, unknown_shape());
    reopen(&mut v);
    assert_eq!(v.host_keys_in_doubt(), Some(Doubt::NewerVersion));
    damage(&v, other);
    reopen(&mut v);
    assert_eq!(v.host_keys_in_doubt(), Some(Doubt::Damage));
}
