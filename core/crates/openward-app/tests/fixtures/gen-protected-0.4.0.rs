//! What OpenWard 0.4.0-beta.5 keeps encrypted beside the vault: the history
//! (OWLD), a recording (OWLF) and the wrapper of its key. Public test values
//! only. `make.sh` runs it from the tag.
use crate::{
    App, Local,
    logs::{Begin, Config, End, Place},
    vault::Vault,
};
use openward_crypto::{password::KdfParams, unlock::RecoveryKit};

#[test]
fn protected() {
    let dir = std::env::var_os("OPENWARD_FIXTURE").expect("run make.sh");
    let dir = std::path::Path::new(&dir);
    let vault = dir.join("vault.db");
    drop(Vault::open(&vault).unwrap());
    let password = b"public test password";
    drop(
        Vault::migrate_with_recovery(
            &vault,
            password,
            KdfParams::new(65536, 1).unwrap(),
            &RecoveryKit::from_secret(zeroize::Zeroizing::new([42; 32])),
        )
        .unwrap(),
    );
    let app = App::open_as(
        dir,
        Local {
            home: dir.into(),
            user: "fixture".into(),
            ssh_dir: dir.join("ssh"),
            system_ssh_dir: dir.join("system"),
            agent: None,
        },
    )
    .unwrap();
    app.security().unlock(password).unwrap();
    // For good: the tests open it years later.
    app.logs().set_config(Config {
        keep_days: 0,
        ..app.logs().config()
    });
    app.protected()
        .write_document("history", r#"["echo público de prueba"]"#)
        .unwrap();
    let session = app
        .logs()
        .begin(Begin {
            place: Place::Address("test.invalid".into()),
            label: "public test host".into(),
            address: "test.invalid".into(),
            marking: None,
            system: None,
            tmux: false,
            record: true,
            cols: 80,
            rows: 24,
            term: "xterm".into(),
        })
        .unwrap();
    session.output("public test output, not a secret: ñ\r\n".as_bytes());
    session.finish(End::Closed);
}
