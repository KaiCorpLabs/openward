//! What only the logs of an encrypted vault have to do: delete each key with
//! its recording, stop at a lock, and leave nothing to read on the disk.

use std::io::Read as _;

use super::*;

/// A session that is over, with `line` as all its output.
fn recorded(logs: &Arc<Logs>, line: &str) -> String {
    let session = logs.begin(begin(true)).unwrap();
    session.output(format!("{line}\r\n").as_bytes());
    session.finish(End::Closed);
    session.id()
}

/// The names of the files in `dir`, in order.
fn names(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .unwrap()
        .map(|f| f.unwrap().file_name().into_string().unwrap())
        .collect();
    names.sort();
    names
}

#[test]
fn the_limits_delete_encrypted_recordings_with_their_keys() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open_sealed(dir.path());
    let [old, old_saved, oldest_left, newest] =
        ["a", "b", "c", "d"].map(|line| recorded(&logs, line));
    logs.save(&old_saved, "el arreglo").unwrap();
    {
        // Only in the index: how old they are, and the room they take.
        let mut inner = lock(&logs.inner);
        for (id, days_ago, bytes) in [
            (&old, 40, 100),
            (&old_saved, 40, 100),
            (&oldest_left, 3, 400),
            (&newest, 1, 400),
        ] {
            let entry = inner.entries.get_mut(id).unwrap();
            entry.started_ms = now_ms() - days_ago * 24 * 60 * 60 * 1000;
            entry.ended_ms = Some(entry.started_ms + 60_000);
            entry.bytes = bytes;
        }
    }
    assert_eq!(names(dir.path()).len(), 4 * 4);
    logs.choose_config(Config {
        max_bytes: 600,
        ..Config::default()
    });
    logs.prune();

    // One for its age and another for its size; the saved one is older still.
    let ids: Vec<String> = logs.list().into_iter().map(|e| e.id).collect();
    assert_eq!(ids, [newest.clone(), old_saved.clone()]);
    let mut left: Vec<String> = ids
        .iter()
        .flat_map(|id| ["json", "cast.gz", "txt.gz", "key"].map(|ext| format!("{id}.{ext}")))
        .collect();
    left.sort();
    assert_eq!(names(dir.path()), left);

    // What stays still opens, now and after a restart.
    for logs in [logs, open_sealed(dir.path())] {
        assert_eq!(logs.list().len(), 2);
        assert!(logs.set_aside().is_empty());
        assert_eq!(logs.plain_text(&old_saved).unwrap(), "b\n");
        assert_eq!(logs.plain_text(&newest).unwrap(), "d\n");
        let saved = logs.entry(&old_saved).unwrap().saved;
        assert_eq!(saved.unwrap().note, "el arreglo");
    }
}

/// The vault locks when a search has told of its first recording: the ones
/// after it are closed by then.
#[test]
fn a_search_finds_nothing_more_once_the_vault_locks() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open_sealed(dir.path());
    for _ in 0..5 {
        recorded(&logs, "uptime");
    }
    let search = |lock_at_first: bool| {
        let mut found = 0;
        logs.search(logs.begin_search(), "uptime", |f| {
            assert_eq!(f.total, 1);
            found += 1;
            if lock_at_first && found == 1 {
                logs.lock_private(|| logs.cipher.lock());
            }
            true
        });
        found
    };
    assert_eq!(search(false), 5);
    assert_eq!(search(true), 1);
    assert_eq!(search(false), 0, "still locked");
    logs.unlock_private(|| logs.cipher.bind(master()));
    assert_eq!(search(false), 5);
}

/// The files in `dir` where `text` can be read, as they are or decompressed:
/// a recording in the clear is compressed too, and does not show it as it is.
fn showing(dir: &Path, text: &str) -> Vec<String> {
    let has = |bytes: &[u8]| bytes.windows(text.len()).any(|w| w == text.as_bytes());
    let mut names = names(dir);
    names.retain(|name| {
        let bytes = fs::read(dir.join(name)).unwrap();
        let compressed = |at: usize| {
            let mut clear = Vec::new();
            // As far as it goes: it may be cut, or not be one.
            let _ = MultiGzDecoder::new(&bytes[at..]).read_to_end(&mut clear);
            clear
        };
        has(&bytes)
            || (0..bytes.len())
                .filter(|&at| bytes[at..].starts_with(&[0x1f, 0x8b, 8]))
                .any(|at| has(&compressed(at)))
    });
    names
}

#[test]
fn nothing_of_an_encrypted_session_can_be_read_on_the_disk() {
    in_both(|open| {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let session = logs.begin(begin(true)).unwrap();
        let id = session.id();
        session.command("orden-dada");
        session.output(b"visto-en-pantalla\r\n");
        logs.save(&id, "nota-puesta").unwrap();
        until("the first flush", || {
            logs.plain_text(&id)
                .is_ok_and(|text| text.contains("visto-en-pantalla"))
        });
        // Where each thing is in the clear: it is known how to find them.
        let written: [(&str, &[&str]); 5] = [
            ("visto-en-pantalla", &["cast.gz", "txt.gz"]),
            ("orden-dada", &["cast.gz"]),
            ("web-1", &["cast.gz", "json"]),
            ("ops@10.0.4.11", &["json"]),
            ("nota-puesta", &["json"]),
        ];
        let check = |when: &str| {
            for (text, kinds) in written {
                let there: Vec<String> = if logs.cipher.encrypted() {
                    Vec::new()
                } else {
                    kinds.iter().map(|ext| format!("{id}.{ext}")).collect()
                };
                assert_eq!(showing(dir.path(), text), there, "{when}: {text}");
            }
        };
        check("going on");
        session.finish(End::Closed);
        check("over");
    });
}
