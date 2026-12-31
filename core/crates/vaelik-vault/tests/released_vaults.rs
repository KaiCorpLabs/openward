//! Vaults as the published versions wrote them (`tests/fixtures`, made by
//! `make.sh` from their tags): this version opens them, reads every item
//! and writes over them without losing anything. Renaming or retyping a
//! field fails here, before a `brew upgrade` finds it. Those encrypted by
//! 0.4 have the names of today inside (`new-formats.sh`).

use std::path::{Path, PathBuf};

use vaelik_crypto::{password::KdfParams, unlock::RecoveryKit};
use vaelik_vault::Vault;
use vaelik_vault::proto::{
    Agent, Backspace, Data, Environment, FlowControl, ForwardKind, HostKeyPolicy, Jump, Marker,
    Parity, Protocol, Proxy, Route, Source, SystemSource, UseIdentity,
};

/// A copy of a fixture to open: opening may write.
fn copy(version: &str) -> (tempfile::TempDir, PathBuf) {
    let from = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures")
        .join(format!("vault-{version}.sqlite"));
    let dir = tempfile::tempdir().unwrap();
    let to = dir.path().join("vault.db");
    std::fs::copy(&from, &to).unwrap();
    (dir, to)
}

fn named<'a, T>(
    items: &[(vaelik_vault::proto::ItemId, &'a T)],
    name: impl Fn(&T) -> &str,
    want: &str,
) -> (vaelik_vault::proto::ItemId, &'a T) {
    *items
        .iter()
        .find(|(_, t)| name(t) == want)
        .unwrap_or_else(|| panic!("no {want}"))
}

/// What 0.3.0 already had, and so every fixture.
fn check_common(v: &Vault) {
    check_shared(v, 12);
}
fn check_shared(v: &Vault, items: usize) {
    assert_eq!(v.unreadable(), 0, "every row read");
    assert_eq!(v.items().count(), items);

    let identities = v.identities();
    let (deploy, identity) = named(&identities, |i| &i.label, "deploy");
    assert_eq!(
        identity.settings.agent,
        Some(Agent::Socket("~/agent.sock".into()))
    );
    assert_eq!(identity.settings.identities_only, Some(true));
    assert_eq!(identity.imported.as_ref().unwrap().from, "termius");

    let groups = v.groups();
    let (prod, group) = named(&groups, |g| &g.name, "prod");
    let Some(Proxy::Socks5(proxy)) = &group.settings.proxy else {
        panic!("no proxy")
    };
    assert_eq!(
        (proxy.host.as_str(), proxy.port),
        ("proxy.example.com", 1080)
    );
    assert_eq!(group.settings.identity, Some(UseIdentity::Id(deploy)));
    assert_eq!(group.settings.host_key_policy, Some(HostKeyPolicy::Strict));
    let (_, eu) = named(&groups, |g| &g.name, "eu");
    assert_eq!(eu.parent, Some(prod));

    let hosts = v.hosts();
    let (bastion, _) = named(&hosts, |h| &h.label, "bastion");
    let (web, host) = named(&hosts, |h| &h.label, "web");
    assert_eq!(host.tags, ["web", "eu"]);
    assert_eq!(host.notes.as_deref(), Some("La web pública"));
    assert!(matches!(&host.source, Some(Source::SshConfig { alias, .. }) if alias == "web"));
    let Some(Route::Jump(jumps)) = &host.settings.route else {
        panic!("no jumps")
    };
    assert_eq!(jumps[0], Jump::Host(bastion));
    assert!(
        matches!(&jumps[1], Jump::Address { host, port: Some(2200), .. } if host == "10.0.0.1")
    );
    assert_eq!(host.settings.env.as_ref().unwrap()["LANG"], "C.UTF-8");
    let (_, db) = named(&hosts, |h| &h.label, "db");
    assert!(matches!(&db.settings.route, Some(Route::Command(c)) if c.contains("%h")));
    assert_eq!(db.settings.proxy, Some(Proxy::None));

    // Inheritance reads them as before: the group's user and proxy.
    let effective = v.effective(web).unwrap().settings;
    assert_eq!(effective.user.as_deref(), Some("ops"));
    assert_eq!(effective.port, Some(2222));
    assert!(matches!(effective.proxy, Some(Proxy::Socks5(_))));

    let tunnels = v.port_forwards();
    let (_, pg) = named(&tunnels, |t| &t.label, "postgres");
    assert_eq!(
        (pg.host, pg.kind, pg.listen_port, pg.autostart),
        (web, ForwardKind::Local, 5432, true)
    );
    let (_, socks) = named(&tunnels, |t| &t.label, "socks");
    assert_eq!(socks.kind, ForwardKind::Dynamic);

    let snippets = v.snippets();
    let (_, snippet) = named(&snippets, |s| &s.label, "Reiniciar");
    assert_eq!(snippet.defaults["servicio"], "nginx");
    assert!(snippet.type_only);

    let workspaces = v.workspaces();
    let (_, w) = named(&workspaces, |w| &w.name, "Mañana");
    assert_eq!((w.tabs.len(), w.active), (2, 1));
    let split = w.tabs[0].panes.as_ref().unwrap().split.as_ref().unwrap();
    assert!(split.vertical);
    assert_eq!(split.first.target.as_ref().unwrap().host, Some(web));
    assert_eq!(
        split.second.target.as_ref().unwrap().user.as_deref(),
        Some("root")
    );
    assert_eq!(w.tabs[1].sftp.as_ref().unwrap().host, Some(bastion));

    let known = v.known_hosts();
    assert_eq!(known.len(), 2);
    assert!(
        known
            .iter()
            .any(|(_, k)| k.marker == Some(Marker::CertAuthority))
    );
    assert!(
        v.known_hosts_text()
            .contains("[web.example.com]:2222 ssh-ed25519")
    );
}

/// What 0.3.2, 0.3.3 and 0.3.4 added, field by field.
fn check_0_3_4(v: &Vault, items: usize) {
    check_shared(v, items);
    let snippets = v.snippets();
    let (restart, _) = named(&snippets, |s| &s.label, "Reiniciar");
    let hosts = v.hosts();
    let (_, host) = named(&hosts, |h| &h.label, "mainframe");
    let s = &host.settings;
    assert_eq!(s.connect_timeout_secs, Some(20));
    assert_eq!(
        s.known_hosts_files.as_deref(),
        Some(&["~/.ssh/known_hosts_viejo".to_owned()][..])
    );
    assert_eq!(
        s.global_known_hosts_files.as_deref(),
        Some(&["/etc/ssh/otro_known_hosts".to_owned()][..])
    );
    assert_eq!(s.legacy_host_keys, Some(true));
    assert_eq!(s.session_log, Some(true));
    assert_eq!(s.protocol, Some(Protocol::Telnet));
    assert_eq!(s.mosh, Some(true));
    assert_eq!(
        s.mosh_server.as_deref(),
        Some("/opt/homebrew/bin/mosh-server")
    );
    assert_eq!(s.encoding.as_deref(), Some("iso-8859-1"));
    assert_eq!(s.backspace, Some(Backspace::ControlH));
    assert_eq!(s.terminal_scheme.as_deref(), Some("Dracula"));
    assert_eq!(s.startup_snippet, Some(restart.to_string()));
    let (_, serial) = named(&hosts, |h| &h.label, "consola");
    assert_eq!(serial.settings.protocol, Some(Protocol::Serial));
    let line = serial.settings.serial.as_ref().unwrap();
    assert_eq!((line.baud, line.data_bits, line.stop_bits), (115_200, 7, 2));
    assert_eq!(
        (line.parity, line.flow),
        (Parity::Even, FlowControl::Hardware)
    );
}

fn update_all(v: &mut Vault) {
    let ids: Vec<_> = v
        .items()
        .map(|i| (i.id, i.rev, i.body.data.clone()))
        .collect();
    for (id, rev, data) in ids {
        v.update(id, rev, data).unwrap();
    }
}

/// Written over by this version and opened again: still all there.
fn rewrite(path: &Path, check: impl Fn(&Vault)) {
    update_all(&mut Vault::open(path).unwrap());
    check(&Vault::open(path).unwrap());
}

#[test]
fn a_vault_of_0_3_0() {
    let (_dir, path) = copy("0.3.0");
    check_common(&Vault::open(&path).unwrap());
    rewrite(&path, check_common);
}

#[test]
fn a_vault_of_0_3_1() {
    let (_dir, path) = copy("0.3.1");
    let v = Vault::open(&path).unwrap();
    check_common(&v);
    let groups = v.groups();
    let (_, prod) = named(&groups, |g| &g.name, "prod");
    let Some(Environment::Mark(mark)) = &prod.settings.environment else {
        panic!("no mark")
    };
    assert_eq!(
        (mark.name.as_str(), mark.color.as_str()),
        ("Producción", "red")
    );
    assert_eq!(prod.settings.read_os_release, Some(true));
    let hosts = v.hosts();
    let (_, web) = named(&hosts, |h| &h.label, "web");
    let system = web.system.as_ref().unwrap();
    assert_eq!(
        (system.code.as_str(), system.source),
        ("deb", SystemSource::OsRelease)
    );
    assert_eq!(web.favorite, Some(0));
    assert_eq!(web.settings.persistent_session, Some(true));
    assert_eq!(web.settings.environment, Some(Environment::None));
    drop(v);
    rewrite(&path, check_common);
    let v = Vault::open(&path).unwrap();
    assert!(v.hosts().iter().any(|(_, h)| h.favorite == Some(0)));
    assert!(v.items().all(|i| !matches!(i.body.data, Data::Unsupported)));
}

#[test]
fn a_vault_of_0_3_4() {
    let (_dir, path) = copy("0.3.4");
    let check = |v: &Vault| check_0_3_4(v, 14);
    check(&Vault::open(&path).unwrap());
    rewrite(&path, check);
}

/// The names inside what 0.4 encrypted were others, and it does not open:
/// it says so, and leaves the file as it was.
#[test]
fn a_vault_that_0_4_encrypted_is_told_apart_from_a_damaged_one() {
    for version in ["0.4.0", "0.4.0-device"] {
        let (_dir, path) = copy(version);
        let mut bytes = std::fs::read(&path).unwrap();
        // What a page no longer uses may have another.
        let at: Vec<_> = (0..bytes.len() - 5)
            .filter(|&i| bytes[i..].starts_with(b"VKVH\x01"))
            .collect();
        assert!(!at.is_empty(), "{version}: no header");
        for i in at {
            bytes[i..i + 2].copy_from_slice(b"OW");
        }
        std::fs::write(&path, &bytes).unwrap();
        assert!(matches!(
            Vault::open_session(&path),
            Err(vaelik_vault::Error::BeforeRename)
        ));
        assert_eq!(std::fs::read(&path).unwrap(), bytes, "{version}");
    }
}

/// Encrypted as 0.4.0-beta.5 did, its password typed with separate accents.
#[test]
fn an_encrypted_vault_of_0_4_0() {
    const COMPOSED: &str = "contraseña pública de prueba";
    const DECOMPOSED: &str = "contrasen\u{303}a pu\u{301}blica de prueba";
    let (_dir, path) = copy("0.4.0");
    let kit = RecoveryKit::from_secret(zeroize::Zeroizing::new([42; 32]));
    let mut v = Vault::open_session(&path).unwrap();
    assert!(v.is_locked());
    // SG-111: either way of typing it opens it.
    for password in [COMPOSED, DECOMPOSED] {
        v.unlock_in_place(password.as_bytes()).unwrap();
        check_0_3_4(&v, 17);
        v.lock_in_place().unwrap();
    }
    assert!(
        v.unlock_in_place("contrasena publica de prueba".as_bytes())
            .is_err()
    );
    v.unlock_recovery(&kit).unwrap();
    let mut secrets: Vec<_> = v
        .secret_infos()
        .unwrap()
        .into_iter()
        .map(|i| {
            let value = v.secret(&i.id).unwrap().value.to_string();
            (i.label, i.binding, value)
        })
        .collect();
    secrets.sort();
    assert_eq!(
        secrets,
        [
            ("clave", "SHA256:other", "public test text, not a key"),
            ("id_deploy", "SHA256:test", "public test passphrase"),
            ("web", "web.example.com:2222:ops:fp", "public test password"),
        ]
        .map(|(a, b, c)| (a.to_owned(), b.to_owned(), c.to_owned()))
    );
    update_all(&mut v);
    check_0_3_4(&v, 17);
    v.lock_in_place().unwrap();

    // SG-107: the box is sealed again at another cost, but not while the
    // native unlock that version set up would stop working with it.
    let dearer = KdfParams::new(64 * 1024, 2).unwrap();
    let cost = |v: &Vault| {
        v.credentials()
            .unwrap()
            .password_cost(COMPOSED.as_bytes(), dearer)
            .unwrap()
            .unwrap()
    };
    v.unlock_in_place(COMPOSED.as_bytes()).unwrap();
    assert!(!v.apply_password_cost(cost(&v)).unwrap());
    v.lock_in_place().unwrap();
    v.unlock_native(&[9; 32]).unwrap();
    assert!(v.apply_password_cost(cost(&v)).unwrap());
    assert_eq!(v.credentials().unwrap().kdf_params(), dearer);
    drop(v);

    let mut v = Vault::open_session(&path).unwrap();
    assert!(v.unlock_native(&[8; 32]).is_err());
    v.unlock_native(&[9; 32]).unwrap();
    v.lock_in_place().unwrap();
    v.unlock_recovery(&kit).unwrap();
    v.lock_in_place().unwrap();
    for password in [COMPOSED, DECOMPOSED] {
        v.unlock_in_place(password.as_bytes()).unwrap();
        check_0_3_4(&v, 17);
        v.lock_in_place().unwrap();
    }
}

#[test]
fn a_vault_of_0_4_0_protected_by_the_device() {
    let (_dir, path) = copy("0.4.0-device");
    let mut v = Vault::open_session(&path).unwrap();
    assert!(v.is_device_only().unwrap());
    assert!(v.unlock_in_place(&[54; 32]).is_err());
    v.unlock_in_place(&[53; 32]).unwrap();
    check_0_3_4(&v, 14);
    let kit = RecoveryKit::generate().unwrap();
    let update = v
        .credentials()
        .unwrap()
        .device_password(
            &[53; 32],
            b"public fixture test password",
            KdfParams::new(64 * 1024, 1).unwrap(),
            &kit,
        )
        .unwrap();
    v.apply_credential_update(update).unwrap();
    update_all(&mut v);
    drop(v);
    let mut v = Vault::open_session(&path).unwrap();
    assert!(!v.is_device_only().unwrap());
    v.unlock_in_place(b"public fixture test password").unwrap();
    check_0_3_4(&v, 14);
}

#[test]
fn published_vaults_migrate_encrypt_rewrite_and_reopen_without_loss() {
    let password = b"public fixture test password";
    for version in ["0.3.0", "0.3.1", "0.3.4"] {
        let check = |v: &Vault| {
            if version == "0.3.4" {
                check_0_3_4(v, 14);
            } else {
                check_common(v);
            }
        };
        let (_dir, path) = copy(version);
        let before = Vault::open(&path).unwrap();
        let bodies: Vec<_> = before
            .items()
            .map(|i| (i.id, i.rev, i.body.to_cbor()))
            .collect();
        drop(before);
        let mut v = Vault::migrate_encrypted(
            &path,
            password,
            vaelik_crypto::password::KdfParams::new(64 * 1024, 1).unwrap(),
        )
        .unwrap()
        .unlock(password)
        .unwrap();
        check(&v);
        for (id, rev, body) in bodies {
            let i = v.items().find(|i| i.id == id).unwrap();
            assert_eq!(i.rev, rev);
            assert_eq!(i.body.to_cbor(), body);
            v.update(id, rev, i.body.data.clone()).unwrap();
        }
        check(&v.lock().unwrap().unlock(password).unwrap());
        check(&Vault::open_encrypted(&path, password).unwrap());
    }
}
