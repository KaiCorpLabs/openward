//! What the published versions keep encrypted beside the vault
//! (`tests/fixtures/protected-*`, made by `make.sh` from their tags): the
//! history (VKLD), a recording (VKLF) and the wrapper of its key, with the
//! names of today inside. This version reads them as they are. A change of the format, of a label or of
//! how a key is derived fails here, before an update finds the user's own
//! (PR-107; `spec/protected-local-v1.md`).

use std::path::{Path, PathBuf};

use vaelik_app::{App, Local};

/// A copy of a fixture to open, without the `.bin` of its names: opening
/// may write.
fn copy(version: &str) -> (tempfile::TempDir, App) {
    let from = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures")
        .join(format!("protected-{version}"));
    let dir = tempfile::tempdir().unwrap();
    for (from, to) in [
        (from.clone(), PathBuf::from(dir.path())),
        (from.join("logs"), dir.path().join("logs")),
    ] {
        std::fs::create_dir_all(&to).unwrap();
        for file in std::fs::read_dir(from).unwrap() {
            let path = file.unwrap().path();
            if path.is_file() {
                std::fs::copy(&path, to.join(path.file_stem().unwrap())).unwrap();
            }
        }
    }
    let app = App::open_as(
        dir.path(),
        Local {
            home: dir.path().into(),
            user: "fixture".into(),
            ssh_dir: dir.path().join("ssh"),
            system_ssh_dir: dir.path().join("system"),
            agent: None,
        },
    )
    .unwrap();
    (dir, app)
}

#[test]
fn the_history_and_the_recordings_of_0_4_0_open_as_they_are() {
    const HISTORY: &str = r#"["echo público de prueba"]"#;
    let (_dir, app) = copy("0.4.0");
    app.security().unlock(b"public test password").unwrap();
    assert!(app.quarantine().unwrap().is_empty());
    let history = || app.protected().document("history").unwrap().unwrap();
    assert_eq!(history().as_str(), HISTORY);
    assert_eq!(app.logs().config().keep_days, 0);
    let [entry] = &app.logs().list()[..] else {
        panic!("one recording");
    };
    assert_eq!(entry.label, "public test host");
    assert!(
        app.logs()
            .plain_text(&entry.id)
            .unwrap()
            .contains("public test output, not a secret: ñ")
    );
    assert!(app.logs().read(&entry.id).is_ok());

    // And they are still there after a lock, written over by this version.
    app.protected().write_document("history", "[]").unwrap();
    app.security().lock().unwrap();
    assert!(app.protected().document("history").is_err());
    app.security().unlock(b"public test password").unwrap();
    assert_eq!(history().as_str(), "[]");
    assert_eq!(app.logs().list().len(), 1);
}
