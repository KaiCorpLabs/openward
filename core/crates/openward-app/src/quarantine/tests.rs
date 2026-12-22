use super::*;
use crate::backups::Format;
use crate::logs::{Begin, End, Place as LogPlace};
use crate::vault::Vault;
use crate::vault::proto::{Data, Host};
use crate::{App, Local};
use openward_crypto::{password::KdfParams, unlock::RecoveryKit};
use std::fs;
use std::path::Path;
use zeroize::Zeroizing;

const PASSWORD: &[u8] = b"public password";

fn app(dir: &Path) -> App {
    let path = dir.join("vault.db");
    if !path.exists() {
        drop(Vault::open(&path).unwrap());
        let params = KdfParams::new(65536, 1).unwrap();
        let kit = RecoveryKit::generate().unwrap();
        drop(Vault::migrate_with_recovery(&path, PASSWORD, params, &kit).unwrap());
    }
    let local = Local {
        home: dir.into(),
        user: "fixture".into(),
        ssh_dir: dir.join("ssh"),
        system_ssh_dir: dir.join("system"),
        agent: None,
    };
    App::open_as(dir, local).unwrap()
}

fn host(label: &str) -> Data {
    Data::Host(Host {
        label: label.into(),
        address: format!("{label}.example"),
        ..Host::default()
    })
}

fn recording(app: &App) -> String {
    let session = app
        .logs()
        .begin(Begin {
            place: LogPlace::Address("a.example".into()),
            label: "a".into(),
            address: "a.example".into(),
            marking: None,
            system: None,
            tmux: false,
            record: true,
            cols: 80,
            rows: 24,
            term: "xterm".into(),
        })
        .unwrap();
    session.output(b"public TEST\r\n");
    session.finish(End::Closed);
    session.id()
}

/// A row, a document and a recording damaged at once: the vault opens, says
/// which they are, exports the rest, and lets go of them only when asked.
#[test]
fn everything_damaged_is_told_and_discarded_on_request() {
    let dir = tempfile::tempdir().unwrap();
    let (kept, lost, good, bad) = {
        let app = app(dir.path());
        app.security().unlock(PASSWORD).unwrap();
        let kept = app.vault().create(host("kept")).unwrap();
        let lost = app.vault().create(host("lost")).unwrap();
        app.protected().write_document("history", "{}").unwrap();
        (kept, lost, recording(&app), recording(&app))
    };
    let db = rusqlite::Connection::open(dir.path().join("vault.db")).unwrap();
    let blob: Vec<u8> = db
        .query_row(
            "SELECT envelope FROM items WHERE item_id = ?1",
            [lost.as_bytes().as_slice()],
            |r| r.get(0),
        )
        .unwrap();
    let mut torn = blob.clone();
    torn[12] ^= 1;
    let put = |envelope: &[u8]| {
        db.execute(
            "UPDATE items SET envelope = ?1 WHERE item_id = ?2",
            (envelope, lost.as_bytes().as_slice()),
        )
        .unwrap()
    };
    put(&torn);
    let entry = dir.path().join("logs").join(format!("{bad}.json"));
    fs::write(&entry, b"{ not an entry").unwrap();
    let document = dir.path().join("history.json");
    fs::write(&document, b"OWLD\x01 not one").unwrap();

    let app = app(dir.path());
    assert!(app.quarantine().is_err(), "nothing is told while locked");
    app.security().unlock(PASSWORD).unwrap();
    let found = app.quarantine().unwrap();
    assert_eq!(
        found
            .iter()
            .map(|a| (a.place.clone(), a.damage))
            .collect::<Vec<_>>(),
        [
            (
                Place::Row {
                    row: match found[0].place {
                        Place::Row { row, .. } => row,
                        _ => panic!("{found:?}"),
                    },
                    id: Some(lost)
                },
                Damage::Unauthenticated
            ),
            (
                Place::Document("history.json".into()),
                Damage::Unauthenticated
            ),
            (Place::Recording(bad.clone()), Damage::Malformed),
        ]
    );
    assert!(app.vault().host(kept).is_ok());
    assert!(app.logs().entry(&good).is_some());

    // The copy has the rest, and says how many it has not.
    let copy = dir.path().join("copy.owbackup");
    let left_out = app
        .export_vault_backup(&copy, Format::Encrypted, Zeroizing::default(), false)
        .unwrap();
    assert_eq!(left_out, 1);

    // Damaged as it was: trying again changes nothing.
    assert_eq!(app.retry_quarantine().unwrap(), found);
    assert_eq!(fs::read(&document).unwrap(), b"OWLD\x01 not one");

    // One at a time, and nothing that is not set aside.
    let left = app
        .discard_quarantine(&[
            found[1].place.key(),
            format!("recording:{good}"),
            "document:recent.json".into(),
            "document:../vault.db".into(),
        ])
        .unwrap();
    assert_eq!(left.len(), 2);
    assert!(!document.exists());
    assert!(app.logs().entry(&good).is_some());

    // The row opens by the time it is discarded: it is kept.
    put(&blob);
    let keys: Vec<String> = left.iter().map(|a| a.place.key()).collect();
    assert_eq!(app.discard_quarantine(&keys).unwrap(), []);
    assert!(app.vault().host(lost).is_ok());
    assert!(!entry.exists());
    assert!(!dir.path().join("logs").join(format!("{bad}.key")).exists());
    app.lock_vault().unwrap();
    app.security().unlock(PASSWORD).unwrap();
    assert_eq!(app.quarantine().unwrap(), []);
}
