//! What deleting an item and choosing an identity cost when they change
//! little or nothing (DT-160). In a binary of its own: the allocator that
//! counts is for all of it.

use std::collections::HashSet;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use openward_measure::{Counting, measure, measured};
use openward_vault::proto::{Data, Group, Host, Identity, ItemId};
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
        assert!(stats.allocations < 100 * HOSTS as u64, "{what}: {stats:?}");
    }
    assert_eq!(v.hosts().len(), HOSTS);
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
    assert!(told <= 1, "{told}");
}
