//! What deleting an item and choosing an identity cost when they change
//! little or nothing (DT-160), and how many times a change of password
//! derives a key (SG-124). In a binary of its own: the allocator that counts
//! is for all of it.

use std::collections::HashSet;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use openward_measure::{Counting, measure, measured};
use openward_vault::proto::{Data, Group, Host, Identity, ItemId, UseIdentity};
use openward_vault::{SecretKind, Vault};

#[global_allocator]
static ALLOCATOR: Counting = Counting;

const HOSTS: usize = 1000;

fn host(n: usize) -> Data {
    Data::Host(Host {
        label: format!("web-{n}"),
        address: format!("web-{n}.example.com"),
        ..Host::default()
    })
}

fn identity() -> Data {
    Data::Identity(Identity {
        label: "deploy".into(),
        ..Identity::default()
    })
}

/// A vault with keys, which an unencrypted one does not take.
fn vault(dir: &std::path::Path) -> Vault {
    Vault::create_encrypted(
        &dir.join("vault.db"),
        b"public test password",
        openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
    )
    .unwrap()
}

#[test]
fn deleting_what_nobody_uses_among_many_hosts() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = vault(dir.path());
    v.create_all((0..HOSTS).map(|n| (ItemId::new(), host(n))).collect())
        .unwrap();
    let group = v
        .create(Data::Group(Group {
            name: "empty".into(),
            ..Group::default()
        }))
        .unwrap();
    let identity = v.create(identity()).unwrap();
    let key = v
        .create_secret(SecretKind::PrivateKey, "unused", "x", "value-TEST")
        .unwrap()
        .parse()
        .unwrap();
    for (what, id) in [("group", group), ("identity", identity), ("key", key)] {
        let (done, stats) = measure(|| v.delete(id));
        done.unwrap();
        measured(
            "DT-160",
            &format!("allocations to delete a {what} nobody uses, with {HOSTS} hosts"),
            stats.allocations,
        );
        // Copying a host takes at least two: its name and its address.
        assert!(stats.allocations < HOSTS as u64, "{what}: {stats:?}");
    }
    assert_eq!(v.hosts().len(), HOSTS);
}

/// Those that used it change, and no other.
#[test]
fn deleting_what_few_use_leaves_the_rest_alone() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = vault(dir.path());
    let group = v
        .create(Data::Group(Group {
            name: "servers".into(),
            ..Group::default()
        }))
        .unwrap();
    let identity = v.create(identity()).unwrap();
    let key = v
        .create_secret(SecretKind::PrivateKey, "key", "x", "value-TEST")
        .unwrap();
    let mut using = |n: usize, set: fn(&mut Host, ItemId, &str), id: ItemId| {
        let Data::Host(mut h) = host(n) else {
            unreachable!()
        };
        set(&mut h, id, &format!("vault:{key}"));
        v.create(Data::Host(h)).unwrap()
    };
    let in_group = using(0, |h, id, _| h.group = Some(id), group);
    let as_identity = using(
        1,
        |h, id, _| h.settings.identity = Some(UseIdentity::Id(id)),
        identity,
    );
    let with_key = using(
        2,
        |h, _, key| h.settings.identity_files = Some(vec!["~/.ssh/a".into(), key.into()]),
        group,
    );
    let other = using(3, |_, _, _| {}, group);
    let revs = |v: &Vault| [in_group, as_identity, with_key, other].map(|h| v.get(h).unwrap().rev);

    v.delete(group).unwrap();
    assert_eq!(v.host(in_group).unwrap().group, None);
    assert_eq!(revs(&v), [2, 1, 1, 1]);
    v.delete(identity).unwrap();
    assert_eq!(v.host(as_identity).unwrap().settings.identity, None);
    assert_eq!(revs(&v), [2, 2, 1, 1]);
    v.delete(key.parse().unwrap()).unwrap();
    assert_eq!(
        v.host(with_key).unwrap().settings.identity_files,
        Some(vec!["~/.ssh/a".to_owned()])
    );
    assert_eq!(revs(&v), [2, 2, 2, 1]);
}

#[test]
fn choosing_the_identity_that_is_chosen_already() {
    let mut v = Vault::open_in_memory().unwrap();
    let deploy = v.create(identity()).unwrap();
    let web = v.create(host(0)).unwrap();
    let choosers = HashSet::from([web]);
    let told = Arc::new(AtomicUsize::new(0));
    let count = Arc::clone(&told);
    v.on_change(move || {
        count.fetch_add(1, Ordering::Relaxed);
    });
    assert_eq!(v.use_identity(deploy, &choosers).unwrap(), 1);
    assert_eq!(told.swap(0, Ordering::Relaxed), 1);

    assert_eq!(v.use_identity(deploy, &choosers).unwrap(), 0);
    let told = told.load(Ordering::Relaxed);
    measured(
        "DT-160",
        "writes told by choosing an identity again, with nothing to change",
        told,
    );
    assert_eq!(told, 0);
    assert_eq!(v.get(web).unwrap().rev, 2);
    // It is still looked at: this is no identity.
    assert!(v.use_identity(web, &choosers).is_err());
}

/// SG-124: a derivation is slow on purpose, and the only thing here that asks
/// for its 64 MiB. Four are what a change of password needs: to open what
/// there is, to seal the vault's header, to seal the account package, and to
/// open that one again as whoever recovers the account will, which is not
/// given up to save one. Nobody waits for them: they are made on a copy of
/// the credentials, with the vault free.
#[test]
fn a_change_of_password_derives_four_keys() {
    use openward_crypto::{password::KdfParams, unlock::RecoveryKit};
    const MEMORY_KIB: u32 = 65536;
    const OLD: &[u8] = b"old public password";
    const NEW: &[u8] = b"new public password";
    let params = KdfParams::new(MEMORY_KIB, 1).unwrap();
    let kit = RecoveryKit::generate().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vault.db");
    drop(Vault::open(&path).unwrap());
    drop(Vault::migrate_with_recovery(&path, OLD, params, &kit).unwrap());
    let mut v = Vault::open_session(&path).unwrap();
    v.unlock_in_place(OLD).unwrap();

    let text = kit.text();
    for (with, authorization, use_kit, most) in [
        ("the password", OLD, false, 4),
        ("the kit", text.as_bytes(), true, 3),
    ] {
        let credentials = v.credentials().unwrap();
        let (update, stats) =
            measure(|| credentials.password_change(authorization, use_kit, NEW, params));
        update.unwrap();
        let derived = stats.bytes / (u64::from(MEMORY_KIB) * 1024);
        measured(
            "SG-124",
            &format!("keys derived to change the password with {with}"),
            derived,
        );
        assert_eq!(derived, most, "{with}: {stats:?}");
    }
}
