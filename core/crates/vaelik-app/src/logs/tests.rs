use std::sync::atomic::AtomicUsize;
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::{Duration, Instant};

use super::cast::{self, Event, Mark};
use super::*;
use crate::events::Failure;

mod gaps;
mod kept;
mod sealed;
mod waits;

fn open(dir: &Path) -> Arc<Logs> {
    Logs::open(dir, Config::default()).unwrap()
}

/// What an encrypted vault gives to open its recordings.
fn master() -> LocalKey {
    LocalKey::from_secret(Zeroizing::new([7; 32]))
}

/// The logs of an encrypted vault, unlocked. As the app does: they open
/// locked, and what is there is read once there is a key.
fn open_sealed(dir: &Path) -> Arc<Logs> {
    let files = protected::Files::new(dir, true);
    let logs = Logs::open_protected(dir, Config::default(), Arc::clone(&files)).unwrap();
    logs.unlock_private(|| files.bind(master()));
    logs
}

type Open = fn(&Path) -> Arc<Logs>;

/// Runs `test` with the logs in the clear and with the encrypted ones, both
/// even if the first fails, and says which did.
fn in_both(mut test: impl FnMut(Open)) {
    let stores: [(&str, Open); 2] = [("in the clear", open), ("encrypted", open_sealed)];
    let mut failed = Vec::new();
    for (store, open) in stores {
        let run = std::panic::AssertUnwindSafe(|| test(open));
        if std::panic::catch_unwind(run).is_err() {
            failed.push(store);
        }
    }
    assert!(failed.is_empty(), "it failed with the logs {failed:?}");
}

fn begin(record: bool) -> Begin {
    Begin {
        place: Place::Host("0190f0f0-0000-7000-8000-000000000001".into()),
        label: "web-1".into(),
        address: "ops@10.0.4.11".into(),
        marking: Some(Marking {
            name: "Producción".into(),
            short: "prod".into(),
            color: "red".into(),
        }),
        system: Some("deb".into()),
        tmux: false,
        record,
        cols: 80,
        rows: 24,
        term: "xterm-256color".into(),
    }
}

#[test]
fn deleting_all_sweeps_managed_orphans_and_preserves_unrelated_files_and_open_sessions() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let live = logs.begin(begin(true)).unwrap();
    let closed = logs.begin(begin(true)).unwrap();
    closed.finish(End::Closed);
    let orphan = crate::vault::proto::ItemId::new().to_string();
    let corrupt = crate::vault::proto::ItemId::new().to_string();
    for name in [
        format!("{orphan}.cast.gz"),
        format!("{orphan}.txt.gz"),
        format!("{corrupt}.json"),
        format!("{corrupt}.json.tmp"),
    ] {
        fs::write(dir.path().join(name), b"orphan data").unwrap();
    }
    for name in [
        "config.json",
        "config.json.tmp",
        "notes.json",
        "notes.cast.gz",
        "backup.tmp",
    ] {
        fs::write(dir.path().join(name), b"keep").unwrap();
    }
    let folder = format!("{}.json", crate::vault::proto::ItemId::new());
    fs::create_dir(dir.path().join(&folder)).unwrap();
    fs::write(dir.path().join(&folder).join("keep"), b"keep").unwrap();
    assert_eq!(logs.delete_all().unwrap(), 3);
    for id in [&orphan, &corrupt, &closed.id()] {
        for ext in ["json", "json.tmp", "cast.gz", "txt.gz"] {
            assert!(!dir.path().join(format!("{id}.{ext}")).exists());
        }
    }
    for ext in ["json", "cast.gz", "txt.gz"] {
        assert!(dir.path().join(format!("{}.{ext}", live.id())).exists());
    }
    for name in [
        "config.json",
        "config.json.tmp",
        "notes.json",
        "notes.cast.gz",
        "backup.tmp",
    ] {
        assert_eq!(fs::read(dir.path().join(name)).unwrap(), b"keep");
    }
    assert_eq!(
        fs::read(dir.path().join(folder).join("keep")).unwrap(),
        b"keep"
    );
    live.finish(End::Closed);
    assert_eq!(logs.delete_all().unwrap(), 1);
}

#[test]
fn deleting_all_works_with_no_readable_entries_and_can_retry_partial_failures() {
    let dir = tempfile::tempdir().unwrap();
    let id = crate::vault::proto::ItemId::new().to_string();
    fs::write(dir.path().join(format!("{id}.json")), b"broken JSON").unwrap();
    fs::write(dir.path().join(format!("{id}.cast.gz")), b"session data").unwrap();
    let logs = open(dir.path());
    assert_eq!(logs.usage().entries, 0);
    assert_eq!(logs.delete_all().unwrap(), 1);
    assert!(!dir.path().join(format!("{id}.cast.gz")).exists());
    let failed = logs.begin(begin(false)).unwrap();
    failed.finish(End::Closed);
    let good = logs.begin(begin(false)).unwrap();
    good.finish(End::Closed);
    let blocking = logs.cast_path(&failed.id());
    fs::create_dir(&blocking).unwrap();
    assert!(logs.delete_all().is_err());
    assert!(
        logs.entry(&failed.id()).is_some(),
        "failed deletion remains retryable"
    );
    assert!(
        logs.entry(&good.id()).is_none(),
        "other entries are still deleted"
    );
    assert!(blocking.is_dir());
    fs::remove_dir(blocking).unwrap();
    assert_eq!(logs.delete_all().unwrap(), 1);
    assert!(logs.list().is_empty());
}

/// The key goes last: while a file of the recording is still there, it is
/// what reads it.
#[test]
fn a_recording_keeps_its_key_until_its_other_files_are_gone() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let id = crate::vault::proto::ItemId::new().to_string();
    let key = dir.path().join(format!("{id}.key"));
    let cast = dir.path().join(format!("{id}.cast.gz"));
    fs::write(&key, "wrapped key").unwrap();
    // A directory in its place: it does not go as a file does.
    fs::create_dir(&cast).unwrap();
    fs::write(cast.join("in the way"), "").unwrap();
    assert!(logs.remove_files(&id).is_err());
    assert_eq!(fs::read(&key).unwrap(), b"wrapped key");
    fs::remove_dir_all(&cast).unwrap();
    logs.remove_files(&id).unwrap();
    assert!(!key.exists());
}

#[cfg(unix)]
#[test]
fn deleting_an_orphan_symlink_unlinks_only_the_managed_name() {
    let dir = tempfile::tempdir().unwrap();
    let outside = tempfile::tempdir().unwrap();
    let sentinel = outside.path().join("keep");
    fs::write(&sentinel, b"outside").unwrap();
    let id = crate::vault::proto::ItemId::new().to_string();
    let link = dir.path().join(format!("{id}.cast.gz"));
    std::os::unix::fs::symlink(&sentinel, &link).unwrap();
    let logs = open(dir.path());
    assert_eq!(logs.delete_all().unwrap(), 1);
    assert!(!link.symlink_metadata().is_ok());
    assert_eq!(fs::read(&sentinel).unwrap(), b"outside");
}

#[test]
fn failed_session_starts_remove_recording_files_and_leave_no_open_entry() {
    for blocked in ["json.tmp", "txt.gz"] {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let id = crate::vault::proto::ItemId::new().to_string();
        let path = dir.path().join(format!("{id}.{blocked}"));
        fs::create_dir(&path).unwrap();
        assert!(logs.begin_with_id(begin(true), id.clone()).is_err());
        for ext in ["cast.gz", "txt.gz", "json"] {
            if ext != blocked {
                assert!(
                    !dir.path().join(format!("{id}.{ext}")).exists(),
                    "{blocked}: {ext}"
                );
            }
        }
        assert!(logs.list().is_empty());
        assert!(lock(&logs.inner).open.is_empty());
        assert!(
            path.is_dir(),
            "never remove an unrelated directory recursively"
        );
    }
}

#[test]
fn sweeping_does_not_race_session_registration_finishing_or_metadata_writes() {
    use std::sync::Barrier;
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let barrier = Arc::new(Barrier::new(2));
    let theirs = Arc::clone(&logs);
    let start = Arc::clone(&barrier);
    let sessions = std::thread::spawn(move || {
        start.wait();
        for _ in 0..64 {
            let session = theirs.begin(begin(true)).unwrap();
            let id = session.id();
            session.output(b"recording\r\n");
            assert!(theirs.entry(&id).is_some(), "open sessions cannot be swept");
            session.finish(End::Closed);
            // A concurrent sweep may already have removed the closed entry.
            let _ = theirs.save(&id, "saved");
        }
    });
    barrier.wait();
    for _ in 0..64 {
        logs.delete_all().unwrap();
    }
    sessions.join().unwrap();
    logs.delete_all().unwrap();
    assert!(logs.list().is_empty());
    assert!(
        fs::read_dir(dir.path())
            .unwrap()
            .all(|p| managed_id(p.unwrap().file_name().to_str().unwrap()).is_none())
    );
}

fn outputs(rec: &Recording) -> String {
    rec.events
        .iter()
        .filter_map(|(_, e)| match e {
            Event::Output(s) => Some(s.as_str()),
            _ => None,
        })
        .collect()
}

fn markers(rec: &Recording) -> Vec<String> {
    rec.events
        .iter()
        .filter_map(|(_, e)| match e {
            Event::Marker(label) => Some(label.clone()),
            _ => None,
        })
        .collect()
}

fn until(what: &str, mut ok: impl FnMut() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(20);
    while !ok() {
        assert!(Instant::now() < deadline, "waited too long for {what}");
        std::thread::sleep(Duration::from_millis(20));
    }
}

#[test]
fn a_session_records_what_came_out_and_reads_back() {
    in_both(|open| {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("logs");
        let logs = open(&dir);
        let session = logs.begin(begin(true)).unwrap();
        let id = session.id();
        assert_eq!(logs.entry(&id).unwrap().end, End::Open);
        session.output("ops@web-1:~$ ".as_bytes());
        session.command("  ls -la ");
        session.output(b"ls -la\r\n");
        // A character cut between two reads.
        session.output(&"total 8 ñ\r\n".as_bytes()[..9]);
        session.output(&"total 8 ñ\r\n".as_bytes()[9..]);
        session.resize(100, 30);
        session.finish(End::Closed);

        let entry = logs.entry(&id).unwrap();
        assert_eq!(entry.end, End::Closed);
        assert!(entry.recorded && entry.bytes > 0);
        assert_eq!(entry.commands, 1);
        assert_eq!(entry.label, "web-1");
        assert!(entry.ended_ms.unwrap() >= entry.started_ms);

        let rec = logs.read(&id).unwrap();
        assert!(rec.complete);
        assert_eq!((rec.header.width, rec.header.height), (80, 24));
        assert_eq!(rec.header.title, "web-1");
        assert_eq!(outputs(&rec), "ops@web-1:~$ ls -la\r\ntotal 8 ñ\r\n");
        assert_eq!(markers(&rec), ["$ ls -la"]);
        assert!(rec.events.iter().any(|(_, e)| *e == Event::Resize(100, 30)));
        let text: Vec<String> = logs
            .text(&id)
            .unwrap()
            .into_iter()
            .map(|(_, l)| l)
            .collect();
        assert_eq!(text, ["ops@web-1:~$ ls -la", "total 8 ñ"]);

        // On disk, readable by its owner only.
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            for ext in ["json", "cast.gz", "txt.gz"] {
                let mode = fs::metadata(dir.join(format!("{id}.{ext}")))
                    .unwrap()
                    .permissions()
                    .mode();
                assert_eq!(mode & 0o777, 0o600, "{ext}");
            }
            let mode = fs::metadata(&dir).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o700);
        }

        // And again after a restart.
        drop(logs);
        let again = open(&dir);
        assert_eq!(again.entry(&id), Some(entry));
    });
}

#[test]
fn an_entry_alone_has_no_recording() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(false)).unwrap();
    session.output(b"nada\r\n");
    session.command("ls");
    assert!(!session.pause(true, None));
    let id = session.id();
    drop(session);
    let entry = logs.entry(&id).unwrap();
    assert_eq!(entry.end, End::Closed, "dropping it closes it");
    assert!(!entry.recorded);
    assert_eq!((entry.bytes, entry.commands), (0, 0));
    assert!(logs.read(&id).is_err());
    assert!(!dir.path().join(format!("{id}.cast.gz")).exists());
}

#[test]
fn what_comes_out_while_paused_is_not_kept() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    let term = crate::Terminal::new(80, 24, 100);
    term.attach_log(Arc::clone(&session));
    term.feed(b"antes\r\n");
    assert!(term.pause_log(true));
    assert!(!term.pause_log(true), "already paused");
    assert!(session.paused());
    // Not even the command run in the pause.
    term.log_command("cat .env");
    term.feed(b"TOKEN=s3cr3t\r\n");
    assert!(term.pause_log(false));
    term.log_command("ls");
    term.feed(b"despues\r\n");
    term.close();
    logs.settle();
    let id = session.id();
    let rec = logs.read(&id).unwrap();
    let out = outputs(&rec);
    assert!(out.starts_with("antes\r\n") && out.ends_with("despues\r\n"));
    assert!(!out.contains("TOKEN"), "{out:?}");
    assert_eq!(
        markers(&rec),
        [Mark::Pause.label(), Mark::Resume.label(), "$ ls"]
    );
    assert_eq!(logs.entry(&id).unwrap().commands, 1);
    let text: Vec<String> = logs
        .text(&id)
        .unwrap()
        .into_iter()
        .map(|(_, l)| l)
        .collect();
    assert_eq!(text, ["antes", "despues"]);
}

/// UI-164: what is being recorded as the app quits ends as it should, with
/// the last that it showed.
#[test]
fn quitting_ends_what_is_recorded() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    let id = session.id();
    let term = crate::Terminal::new(80, 24, 100);
    term.attach_log(Arc::clone(&session));
    term.feed(b"antes\r\n");
    term.log_command("make");
    term.feed(b"lo ultimo\r\n");
    term.detach_on_exit();

    let after = open(dir.path());
    let entry = after.entry(&id).unwrap();
    assert_eq!((entry.end, entry.commands), (End::Closed, 1));
    assert!(entry.ended_ms.is_some());
    let rec = after.read(&id).unwrap();
    assert!(rec.complete);
    assert!(outputs(&rec).ends_with("lo ultimo\r\n"));
}

/// A session open when the app stops (here, another instance opens the
/// directory) keeps what was flushed, and is closed as such.
#[test]
fn a_sudden_exit_keeps_what_was_flushed() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    let id = session.id();
    session.output(b"uno\r\n");
    session.command("ls");
    // A flush comes every two seconds while there is output: what it wrote
    // reads back.
    until("the first flush", || {
        logs.read(&id)
            .is_ok_and(|rec| outputs(&rec).starts_with("uno\r\n"))
    });
    session.output(b"dos\r\n");
    // Meanwhile, its entry says what it has so far.
    let live = logs.entry(&id).unwrap();
    assert_eq!((live.end, live.commands), (End::Open, 1));
    assert!(live.bytes > 0);
    assert_eq!(logs.list()[0].bytes, live.bytes);
    assert_eq!(logs.usage().bytes, live.bytes);

    let rec = logs.read(&id).unwrap();
    assert!(!rec.complete);
    assert!(outputs(&rec).starts_with("uno\r\n"));

    let after = open(dir.path());
    let entry = after.entry(&id).unwrap();
    assert_eq!(entry.end, End::AppQuit);
    assert!(entry.ended_ms.is_some() && entry.bytes > 0);
    assert_eq!(outputs(&after.read(&id).unwrap()), outputs(&rec));
    drop(session);
}

fn faked(id: &str, days_ago: i64, bytes: u64, saved: bool) -> Entry {
    let started_ms = now_ms() - days_ago * 24 * 60 * 60 * 1000;
    Entry {
        id: id.into(),
        place: Place::Local,
        label: String::new(),
        address: "~".into(),
        marking: None,
        system: None,
        started_ms,
        ended_ms: Some(started_ms + 60_000),
        end: End::Closed,
        tmux: false,
        recorded: bytes > 0,
        bytes,
        commands: 0,
        full_screen: None,
        stopped: None,
        saved: saved.then(|| Saved {
            note: "por si acaso".into(),
            at_ms: started_ms,
        }),
    }
}

fn fake(dir: &Path, id: &str, days_ago: i64, bytes: u64, saved: bool) {
    write_entry(dir, &faked(id, days_ago, bytes, saved)).unwrap();
    if bytes > 0 {
        fs::write(dir.join(format!("{id}.cast.gz")), vec![0; bytes as usize]).unwrap();
    }
}

#[test]
fn old_and_oversized_entries_go_saved_ones_stay() {
    let dir = tempfile::tempdir().unwrap();
    fake(dir.path(), "a-old", 40, 100, false);
    fake(dir.path(), "b-old-saved", 40, 100, true);
    fake(dir.path(), "c", 3, 400, false);
    fake(dir.path(), "d", 2, 400, false);
    fake(dir.path(), "e", 1, 400, false);
    let logs = Logs::open(
        dir.path(),
        Config {
            max_bytes: 1000,
            ..Config::default()
        },
    )
    .unwrap();
    // The 40-day-old one went; of the rest, the oldest until it fits
    // (100 saved + 400 + 400 = 900).
    let ids: Vec<String> = logs.list().into_iter().map(|e| e.id).collect();
    assert_eq!(ids, ["e", "d", "b-old-saved"]);
    assert!(!dir.path().join("a-old.json").exists());
    assert!(!dir.path().join("c.cast.gz").exists());
    assert_eq!(
        logs.usage(),
        Usage {
            bytes: 900,
            entries: 3,
            recorded: 3,
            saved: 1
        }
    );

    // Saving keeps it through tighter limits; taking it back lets it go.
    logs.save("d", "  el arreglo  ").unwrap();
    assert_eq!(logs.entry("d").unwrap().saved.unwrap().note, "el arreglo");
    logs.set_config(Config {
        max_bytes: 450,
        ..Config::default()
    });
    let ids: Vec<String> = logs.list().into_iter().map(|e| e.id).collect();
    assert_eq!(ids, ["d", "b-old-saved"]);
    logs.unsave("d").unwrap();
    assert_eq!(logs.list().len(), 1);
    // No limits: nothing goes, at the next start either.
    logs.set_config(Config {
        keep_days: 0,
        max_bytes: 0,
        ..Config::default()
    });
    fake(dir.path(), "f", 400, 10, false);
    let logs = open(dir.path());
    assert_eq!(logs.list().len(), 2);
}

/// The limits chosen are the ones a start prunes with: kept beside the
/// logs, not the defaults the app opens with.
#[test]
fn the_limits_chosen_hold_at_the_next_start() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let chosen = Config {
        record_local: true,
        keep_days: 90,
        max_bytes: 5 * 1024 * 1024 * 1024,
    };
    logs.set_config(chosen);
    drop(logs);
    fake(dir.path(), "sixty-days", 60, 10, false);
    let logs = open(dir.path());
    assert_eq!(logs.config(), chosen);
    assert_eq!(logs.list().len(), 1, "kept 90 days, not 30");
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = fs::metadata(dir.path().join(CONFIG_FILE))
            .unwrap()
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o600);
    }
    // A file not ours to read: the defaults.
    fs::write(dir.path().join(CONFIG_FILE), "{ no").unwrap();
    assert_eq!(open(dir.path()).config(), Config::default());
}

#[test]
fn deleting_leaves_sessions_going_on() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let done = logs.begin(begin(true)).unwrap();
    done.finish(End::Closed);
    let going = logs.begin(begin(true)).unwrap();
    assert!(!logs.delete(&going.id()).unwrap());
    assert!(logs.delete(&done.id()).unwrap());
    assert!(!logs.delete(&done.id()).unwrap());
    assert!(!dir.path().join(format!("{}.cast.gz", done.id())).exists());
    let done = logs.begin(begin(false)).unwrap();
    done.finish(End::Lost);
    assert_eq!(logs.delete_all().unwrap(), 1);
    assert_eq!(logs.list().len(), 1);
    going.finish(End::Closed);
    assert_eq!(logs.delete_all().unwrap(), 1);
    assert!(logs.list().is_empty());
}

#[test]
fn search_finds_lines_ignoring_case_newest_first() {
    in_both(|open| {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let first = logs.begin(begin(true)).unwrap();
        first.output(b"$ curl -s localhost:8081/health\r\nok\r\n");
        first.finish(End::Closed);
        // Newer by the clock.
        std::thread::sleep(Duration::from_millis(5));
        let second = logs.begin(begin(true)).unwrap();
        second.output(b"LISTEN 0 100 127.0.0.1:8081\r\n");
        for i in 0..30 {
            second.output(format!("line {i} port 8081\r\n").as_bytes());
        }
        second.output(b"\x1b[?1049hvim: 8081\x1b[?1049l");
        second.finish(End::Closed);
        let mut found = Vec::new();
        logs.search(logs.begin_search(), "  PORT 8081 ", |f| {
            found.push(f);
            true
        });
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].entry.id, second.id());
        assert_eq!(found[0].total, 30);
        assert_eq!(found[0].hits.len(), HITS_SHOWN);
        assert_eq!(found[0].hits[0].line, "line 0 port 8081");

        let mut ids = Vec::new();
        logs.search(logs.begin_search(), "8081", |f| {
            ids.push(f.entry.id.clone());
            true
        });
        assert_eq!(ids, [second.id(), first.id()]);
        // Stopping after the first.
        let mut n = 0;
        logs.search(logs.begin_search(), "8081", |_| {
            n += 1;
            false
        });
        assert_eq!(n, 1);
    });
}

#[test]
fn exports_are_asciicast_and_plain_text() {
    in_both(|open| {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let s = logs.begin(begin(true)).unwrap();
        s.output(b"$ ");
        s.command("sudo nginx -t");
        s.output(b"sudo nginx -t\r\nsyntax is ok\r\ntest is successful\r\n$ ");
        std::thread::sleep(Duration::from_millis(30));
        s.command("sudo systemctl reload nginx");
        s.output(b"sudo systemctl reload nginx\r\n$ ");
        s.finish(End::Closed);
        let id = s.id();

        let cast_file = dir.path().join("out.cast");
        logs.export_cast(&id, &cast_file).unwrap();
        let exported = cast::read(BufReader::new(File::open(&cast_file).unwrap())).unwrap();
        assert_eq!(exported, logs.read(&id).unwrap());

        let text_file = dir.path().join("out.txt");
        logs.export_text(&id, &text_file).unwrap();
        assert_eq!(
            fs::read_to_string(&text_file).unwrap(),
            "$ sudo nginx -t\nsyntax is ok\ntest is successful\n$ sudo systemctl reload nginx\n$\n"
        );

        for (index, text) in [
            "$ sudo nginx -t\nsyntax is ok\ntest is successful\n",
            "$ sudo systemctl reload nginx\n",
        ]
        .into_iter()
        .enumerate()
        {
            let copied = logs.command_text(&id, index).unwrap();
            assert_eq!(copied.as_deref(), Some(text));
            logs.export_command(&id, index, &text_file).unwrap();
            assert_eq!(fs::read_to_string(&text_file).unwrap(), text);
        }
        assert!(logs.command_text(&id, 2).is_err());
        assert!(logs.export_command(&id, 2, &text_file).is_err());
    });
}

/// What a recording with these events has.
fn asciicast(events: &[(f64, Event)]) -> String {
    let mut out = Header::new(20, 4, 0, "", "").line();
    for (t, event) in events {
        match event {
            Event::Output(text) => cast::push_event(&mut out, *t, 'o', text),
            Event::Resize(cols, rows) => {
                cast::push_event(&mut out, *t, 'r', &cast::size_data(*cols, *rows));
            }
            Event::Marker(label) => cast::push_event(&mut out, *t, 'm', label),
        }
    }
    out
}

/// A player of these events.
fn play(events: &[(f64, Event)], full_screen: bool) -> Arc<Player> {
    let text = asciicast(events);
    let source = move || -> std::io::Result<player::Input> {
        Ok(Box::new(std::io::Cursor::new(text.clone())))
    };
    let stop = AtomicBool::new(false);
    Player::open(Box::new(source), Some(full_screen), 100, &stop).unwrap()
}

#[test]
fn the_player_shows_the_screen_of_any_moment() {
    let p = play(
        &[
            (0.0, Event::Output("uno\r\n".into())),
            (1.0, Event::Output("dos\r\n".into())),
            (1.5, Event::Marker("$ clear".into())),
            (2.0, Event::Output("\x1b[H\x1b[2Jtres".into())),
            (3.0, Event::Resize(30, 5)),
        ],
        false,
    );
    let screen = || p.terminal().screen_text();
    assert_eq!(p.duration(), 3.0);
    assert_eq!(p.markers(), [(1.5, "$ clear".to_owned())]);
    p.seek(1.2);
    assert!(screen().contains("uno") && screen().contains("dos"));
    p.seek(2.5);
    assert!(screen().contains("tres") && !screen().contains("uno"));
    // Back: from the start again.
    p.seek(0.5);
    assert!(screen().contains("uno") && !screen().contains("dos"));
    assert!(!screen().contains("tres"));
    p.seek(9.0);
    assert_eq!(p.position(), 3.0);
    assert_eq!(p.terminal().size(), vaelik_term::Size::new(30, 5));
    p.seek(0.0);
    assert_eq!(p.terminal().size(), vaelik_term::Size::new(20, 4));
}

#[test]
fn playing_moves_on_and_long_silences_go_short() {
    let p = play(
        &[
            (0.0, Event::Output("uno\r\n".into())),
            (60.0, Event::Output("fin".into())),
        ],
        false,
    );
    let started = Instant::now();
    p.play(8.0);
    assert!(p.playing());
    until("the end", || !p.playing());
    // A minute of silence plays as two seconds, at 8×: a quarter.
    assert!(started.elapsed() < Duration::from_secs(2));
    assert_eq!(p.position(), 60.0);
    assert!(p.terminal().screen_text().contains("fin"));
    // Again from the start.
    p.play(64.0);
    p.pause();
    assert!(!p.playing());
    assert!(p.position() < 60.0);
}

/// Told to play at its end and to stop at once, it is at its start.
#[test]
fn playing_from_the_end_starts_again_though_it_stops_at_once() {
    let p = play(
        &[
            (0.5, Event::Output("uno\r\n".into())),
            (60.0, Event::Output("fin".into())),
        ],
        false,
    );
    let shows = |text: &str| p.terminal().screen_text().contains(text);
    p.seek(60.0);
    assert!(shows("fin"));
    // As in the middle of a replay: it does not move on between the two.
    p.replaying(|| {
        p.play(1.0);
        p.pause();
    });
    assert_eq!(p.position(), 0.0);
    until("the screen of its start", || !shows("fin") && !shows("uno"));
    p.seek(1.0);
    assert!(shows("uno") && !shows("fin"));
}

/// RG-114: what the interface asks of a player, on its own thread, while a
/// long replay goes on.
#[test]
fn a_replay_keeps_nobody_who_asks_waiting() {
    let p = play(&[(1.0, Event::Output("uno".into()))], false);
    let asks: [fn(&Arc<Player>); 4] = [
        |p| {
            p.position();
        },
        |p| {
            p.playing();
        },
        |p| p.pause(),
        |p| p.play(1.0),
    ];
    let (answers, answered) = channel();
    let waiting = p.replaying(|| {
        for ask in asks {
            let (p, answers) = (Arc::clone(&p), answers.clone());
            std::thread::spawn(move || {
                ask(&p);
                let _ = answers.send(());
            });
        }
        // Long only if one of them does wait.
        (0..asks.len())
            .filter(|_| answered.recv_timeout(Duration::from_secs(20)).is_err())
            .count()
    });
    vaelik_measure::measured("RG-114", "questions that wait for a replay, of 4", waiting);
    assert_eq!(waiting, 0);
}

/// A recording read from memory, that at its tenth line may say so and wait.
struct Gated {
    text: std::io::Cursor<String>,
    lines: Arc<AtomicUsize>,
    gate: Option<(Sender<()>, Receiver<()>)>,
}

impl std::io::Read for Gated {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        std::io::Read::read(&mut self.text, buf)
    }
}

impl BufRead for Gated {
    fn fill_buf(&mut self) -> std::io::Result<&[u8]> {
        if self.lines.load(Ordering::Relaxed) == 10
            && let Some((here, go)) = self.gate.take()
        {
            here.send(()).unwrap();
            go.recv().unwrap();
        }
        self.text.fill_buf()
    }

    /// Once per line, all the text being at hand.
    fn consume(&mut self, n: usize) {
        self.lines.fetch_add(1, Ordering::Relaxed);
        self.text.consume(n);
    }
}

/// RG-111, RG-114: closed in the middle of a long replay (its tab, or the
/// vault), it gives up and lets go of the recording.
#[test]
fn a_closed_player_gives_up_and_lets_go() {
    let events: Vec<_> = (0..1000)
        .map(|n| (f64::from(n), Event::Output("uno\r\n".into())))
        .collect();
    let text = asciicast(&events);
    let lines = Arc::new(AtomicUsize::new(0));
    let (here, reached) = channel();
    let (go_on, go) = channel();
    // Not as it opens, but the first time it plays.
    let gates = Mutex::new(vec![Some((here, go)), None]);
    let source = {
        let lines = Arc::clone(&lines);
        move || -> std::io::Result<player::Input> {
            Ok(Box::new(Gated {
                text: std::io::Cursor::new(text.clone()),
                lines: Arc::clone(&lines),
                gate: lock(&gates).pop().flatten(),
            }))
        }
    };
    let p = Player::open(Box::new(source), Some(false), 100, &AtomicBool::new(false)).unwrap();
    assert!(lines.swap(0, Ordering::Relaxed) > 1000);
    let on_a_thread = |work: fn(&Player)| {
        let p = Arc::clone(&p);
        std::thread::spawn(move || work(&p))
    };
    let seeking = on_a_thread(|p| p.seek(p.duration()));
    reached.recv().unwrap();
    let closing = on_a_thread(Player::close);
    until("it to be told", || p.closed());
    go_on.send(()).unwrap();
    seeking.join().unwrap();
    closing.join().unwrap();
    let read = lines.load(Ordering::Relaxed);
    assert!(read < 20, "{read} lines of 1000");
    assert_eq!(Arc::strong_count(&lines), 1, "the recording is let go");
    p.play(1.0);
    assert!(!p.playing());
}

/// RG-111: nor does it go on to the end as it opens, if the vault locks.
#[test]
fn a_player_that_is_opening_gives_up() {
    let events: Vec<_> = (0..1000)
        .map(|n| (f64::from(n), Event::Output("uno\r\n".into())))
        .collect();
    let text = asciicast(&events);
    let lines = Arc::new(AtomicUsize::new(0));
    let (here, reached) = channel();
    let (go_on, go) = channel();
    let gate = Mutex::new(Some((here, go)));
    let source = {
        let lines = Arc::clone(&lines);
        move || -> std::io::Result<player::Input> {
            Ok(Box::new(Gated {
                text: std::io::Cursor::new(text.clone()),
                lines: Arc::clone(&lines),
                gate: lock(&gate).take(),
            }))
        }
    };
    let stop = Arc::new(AtomicBool::new(false));
    let theirs = Arc::clone(&stop);
    let opening =
        std::thread::spawn(move || Player::open(Box::new(source), Some(false), 100, &theirs));
    reached.recv().unwrap();
    stop.store(true, Ordering::Relaxed);
    go_on.send(()).unwrap();
    assert!(opening.join().unwrap().is_err());
    let read = lines.load(Ordering::Relaxed);
    assert!(read < 20, "{read} lines of 1000");
    assert_eq!(Arc::strong_count(&lines), 1, "the recording is let go");
}

/// Of a session that goes on, it plays what there was when it was opened,
/// however many times it is read again.
#[test]
fn a_player_ends_where_the_recording_did_when_it_opened() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    let id = session.id();
    let written = |text: &str| logs.plain_text(&id).is_ok_and(|all| all.contains(text));
    session.output(b"uno\r\n");
    until("the first flush", || written("uno"));
    let p = logs.player(&id, 100).unwrap();
    session.output(b"dos\r\n");
    until("the second flush", || written("dos"));
    p.seek(p.duration());
    p.seek(0.0);
    p.play(64.0);
    until("the end", || !p.playing());
    assert_eq!(p.position(), p.duration());
    let screen = p.terminal().screen_text();
    assert!(screen.contains("uno") && !screen.contains("dos"));
    assert!(!p.complete());
    // Deleted meanwhile, it is still there to watch, or it ends where it
    // cannot be read: never a panic.
    logs.stop_and_delete(&id).unwrap();
    p.seek(0.0);
    p.seek(p.duration());
    assert_eq!(p.position(), p.duration());
}

#[test]
fn a_terminal_feeds_its_log() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let term = crate::Terminal::new(80, 24, 100);
    let session = logs.begin(begin(true)).unwrap();
    term.attach_log(Arc::clone(&session));
    term.feed(b"$ ");
    term.log_command("echo hola");
    term.feed(b"echo hola\r\nhola\r\n");
    term.resize(90, 24);
    assert!(term.pause_log(true));
    let state = term.log_state().unwrap();
    assert!(state.recording && state.paused && state.stopped.is_none());
    assert_eq!(state.id, Some(session.id()));
    term.feed(b"oculto\r\n");
    assert!(term.pause_log(false));
    term.close();
    assert!(term.log_state().is_none());
    logs.settle();
    let rec = logs.read(&session.id()).unwrap();
    let out = outputs(&rec);
    assert!(out.starts_with("$ echo hola\r\nhola\r\n") && !out.contains("oculto"));
    assert!(rec.events.iter().any(|(_, e)| *e == Event::Resize(90, 24)));
    assert_eq!(logs.entry(&session.id()).unwrap().end, End::Closed);
}

/// What tmux sends from its start until its tab closes.
const TMUX: &[u8] = b"\x1b[?1049h\x1b[H\x1b[2J$ ls\r\nnotas\r\n$ ";

/// The three that say it: the entry, the preview and the player.
fn full_screen_of(logs: &Logs, id: &str) -> (Option<bool>, bool, bool) {
    (
        logs.entry(id).unwrap().full_screen,
        logs.preview(id, 10).unwrap().full_screen,
        logs.player(id, 100).unwrap().full_screen(),
    )
}

#[test]
fn a_session_in_full_screen_says_that_it_left_no_text() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let run = |tmux: bool, out: &[u8]| {
        let session = logs
            .begin(Begin {
                tmux,
                ..begin(true)
            })
            .unwrap();
        session.output(out);
        session.finish(End::Closed);
        session.id()
    };
    let tmux = run(true, TMUX);
    let mosh = run(false, TMUX);
    let shell = run(false, b"$ vim notas\r\n\x1b[?1049h~\x1b[?1049l$ exit\r\n");
    // A tmux that its user keeps out of the alternate screen.
    let plain = run(true, b"\x1b[H\x1b[2J$ ls\r\nnotas\r\n");
    for (id, full) in [
        (&tmux, true),
        (&mosh, true),
        (&shell, false),
        (&plain, false),
    ] {
        assert_eq!(full_screen_of(&logs, id), (Some(full), full, full));
    }
    assert!(logs.text(&tmux).unwrap().is_empty());
    // A command that ran is text, even if all it left is one line.
    let last = logs.begin(begin(true)).unwrap();
    last.output(b"\x1b[?1049hmenu\x1b[?1049l$ ");
    last.command("sudo poweroff");
    last.output(b"sudo poweroff\r\n");
    last.finish(End::Closed);
    assert_eq!(
        full_screen_of(&logs, &last.id()),
        (Some(false), false, false)
    );
    // It is all there to watch.
    assert_eq!(outputs(&logs.read(&tmux).unwrap()).as_bytes(), TMUX);

    let entry_only = logs.begin(begin(false)).unwrap();
    entry_only.finish(End::Closed);
    assert_eq!(logs.entry(&entry_only.id()).unwrap().full_screen, None);

    // It is kept. An entry from before it was noted is looked at when it is
    // read.
    let old = dir.path().join(format!("{mosh}.json"));
    let mut json: serde_json::Value = serde_json::from_slice(&fs::read(&old).unwrap()).unwrap();
    assert!(
        json.as_object_mut()
            .unwrap()
            .remove("full_screen")
            .is_some()
    );
    fs::write(&old, json.to_string()).unwrap();
    let again = open(dir.path());
    assert_eq!(full_screen_of(&again, &tmux), (Some(true), true, true));
    assert_eq!(full_screen_of(&again, &shell), (Some(false), false, false));
    assert_eq!(full_screen_of(&again, &mosh), (None, true, true));
}

/// One going on, or cut by a sudden exit, is looked at as far as it is
/// written.
#[test]
fn a_session_going_on_in_full_screen_is_told_as_it_is_read() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    let id = session.id();
    session.output(TMUX);
    until("the first flush", || {
        logs.read(&id).is_ok_and(|rec| !rec.events.is_empty())
    });
    assert_eq!(full_screen_of(&logs, &id), (None, true, true));
    let after = open(dir.path());
    assert_eq!(after.entry(&id).unwrap().end, End::AppQuit);
    assert_eq!(full_screen_of(&after, &id), (None, true, true));
    drop(session);
}

struct Collect(Mutex<Vec<crate::Event>>);

impl crate::EventSink for Collect {
    fn send(&self, event: crate::Event) {
        lock(&self.0).push(event);
    }
}

#[test]
fn a_connection_s_events_begin_mark_and_end_its_log() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let term = crate::Terminal::new(80, 24, 100);
    let ui = Arc::new(Collect(Mutex::new(Vec::new())));
    let sink = LogSink::new(ui.clone(), &logs, &term, begin(true));
    let send = |e: crate::Event| crate::EventSink::send(&*sink, e);
    // Nothing before the shell is up.
    send(crate::Event::Persistent {
        session: "vk-1".into(),
        state: crate::events::Persistence::Resumed,
    });
    assert!(logs.list().is_empty() && term.log_state().is_none());
    send(crate::Event::Started {
        program: "sh".into(),
    });
    let id = term.log_state().unwrap().id.unwrap();
    term.feed(b"uno\r\n");
    send(crate::Event::Reconnecting {
        attempt: 1,
        delay_ms: 1000,
        reason: Failure::lost("web-1".into()),
    });
    send(crate::Event::Reconnecting {
        attempt: 2,
        delay_ms: 2000,
        reason: Failure::lost("web-1".into()),
    });
    send(crate::Event::Started {
        program: "sh".into(),
    });
    assert_eq!(
        term.log_state().unwrap().id.as_ref(),
        Some(&id),
        "the same log goes on"
    );
    term.feed(b"dos\r\n");
    send(crate::Event::Closed {
        exit_code: None,
        signal: None,
        failure: Some(Failure::lost("web-1".into())),
    });
    assert!(term.log_state().is_none());
    logs.settle();
    let entry = logs.entry(&id).unwrap();
    assert_eq!(entry.end, End::Lost);
    assert!(entry.tmux);
    let rec = logs.read(&id).unwrap();
    assert_eq!(outputs(&rec), "uno\r\ndos\r\n");
    assert_eq!(markers(&rec), [Mark::Lost.label(), Mark::Back.label()]);
    // The UI heard everything.
    assert_eq!(lock(&ui.0).len(), 6);

    // A connection that never comes up leaves no entry.
    let sink = LogSink::new(ui, &logs, &term, begin(true));
    crate::EventSink::send(
        &*sink,
        crate::Event::Closed {
            exit_code: None,
            signal: None,
            failure: Some(Failure::Other("no".into())),
        },
    );
    assert_eq!(logs.list().len(), 1);
}

/// Only a session that was never a plain shell has none of its own text
/// around its full screen: a wrong «no text» would hide what is there.
#[test]
fn a_log_knows_whether_its_shells_were_all_in_tmux_or_over_mosh() {
    use crate::events::{Connected, Persistence, Protocol, Trust};
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    enum Step {
        Tmux(Persistence),
        Up { mosh: bool },
        Says(&'static [u8]),
        Cut,
    }
    use Step::{Cut, Says, Tmux, Up};
    const SSH: Step = Up { mosh: false };
    const MOSH: Step = Up { mosh: true };
    const NEW: Step = Tmux(Persistence::New);
    const RESUMED: Step = Tmux(Persistence::Resumed);
    const NO_TMUX: Step = Tmux(Persistence::NoTmux);
    const LOGIN: Step = Says(b"Mantenimiento el lunes\r\nHasta las 9\r\n");
    const WORK: Step = Says(b"$ ls\r\nnotas\r\n$ df\r\n");
    let entry = |steps: Vec<Step>| {
        let term = crate::Terminal::new(80, 24, 100);
        let ui = Arc::new(Collect(Mutex::new(Vec::new())));
        let sink = LogSink::new(ui, &logs, &term, begin(true));
        let send = |e: crate::Event| crate::EventSink::send(&*sink, e);
        let mut id = None;
        for step in steps {
            match step {
                Tmux(state) => send(crate::Event::Persistent {
                    session: "vk-1".into(),
                    state,
                }),
                Up { mosh } => {
                    send(crate::Event::Connected(Connected {
                        user: None,
                        protocol: Protocol::Ssh,
                        mosh,
                        agent_forward: false,
                        host: "10.0.4.11".into(),
                        port: 22,
                        kex: String::new(),
                        post_quantum: false,
                        cipher: String::new(),
                        host_key_algorithm: String::new(),
                        fingerprint: String::new(),
                        trust: Trust::Known,
                        hops: 1,
                        connect_ms: 1.0,
                        shared: false,
                    }));
                    id = term.log_state().and_then(|s| s.id);
                }
                Says(bytes) => term.feed(bytes),
                Cut => {
                    send(crate::Event::Reconnecting {
                        attempt: 1,
                        delay_ms: 1000,
                        reason: Failure::lost("web-1".into()),
                    });
                    term.new_shell();
                }
            }
        }
        send(crate::Event::Closed {
            exit_code: Some(0),
            signal: None,
            failure: None,
        });
        logs.settle();
        logs.entry(&id.unwrap()).unwrap()
    };
    let full_screen = |steps: Vec<Step>| entry(steps).full_screen;
    // In tmux all along, whatever the login prints each time.
    assert_eq!(
        full_screen(vec![
            NEW,
            SSH,
            LOGIN,
            Says(TMUX),
            Cut,
            RESUMED,
            SSH,
            LOGIN,
            Says(TMUX)
        ]),
        Some(true)
    );
    // Over Mosh, left while its server did not answer.
    let offline = b"\x1b[?1049h$ ls\r\n\x1b[?1049l\r\nmosh did not shut down cleanly. Please note that the\r\nmosh-server process may still be running on the server.\r\n[mosh is exiting.]\r\n";
    assert_eq!(full_screen(vec![MOSH, Says(offline)]), Some(true));
    // Mosh without UDP goes on over SSH: in tmux, or in a plain shell.
    let no_udp = b"\x1b[?1049h\x1b[?1049lNothing received from server on UDP port 60001.\r\n[mosh is exiting.]\r\n";
    assert_eq!(
        full_screen(vec![MOSH, Says(no_udp), NEW, SSH, Says(TMUX)]),
        Some(true)
    );
    assert_eq!(
        full_screen(vec![MOSH, Says(no_udp), NO_TMUX, SSH, WORK]),
        Some(false)
    );
    // In a tmux told not to use the full screen, what is done is text:
    // a Mosh before it, or after it, does not hide it.
    assert_eq!(
        full_screen(vec![MOSH, Says(no_udp), NEW, SSH, WORK]),
        Some(false)
    );
    assert_eq!(
        full_screen(vec![
            MOSH,
            Says(no_udp),
            NEW,
            SSH,
            WORK,
            Cut,
            MOSH,
            Says(TMUX)
        ]),
        Some(false)
    );
    // A plain shell first, and tmux once the connection was back.
    assert_eq!(
        full_screen(vec![NO_TMUX, SSH, WORK, Cut, NEW, SSH, Says(TMUX)]),
        Some(false)
    );
    // The server took no shell after saying that tmux was there, and Mosh got
    // in over another connection: it was never in tmux.
    assert!(!entry(vec![NEW, MOSH, Says(offline)]).tmux);
    // The other way: its persistent session was turned off meanwhile.
    assert_eq!(
        full_screen(vec![NEW, SSH, Says(TMUX), Cut, SSH, WORK]),
        Some(false)
    );
}

/// CX-132: with nothing to write, the writer sleeps.
#[test]
fn an_idle_recording_lets_its_writer_sleep() {
    let dir = tempfile::tempdir().unwrap();
    let session = open(dir.path()).begin(begin(true)).unwrap();
    let recorder = session.recorder.as_ref().unwrap();
    let before = recorder.turns();
    std::thread::sleep(Duration::from_millis(1200));
    let turns = recorder.turns() - before;
    vaelik_measure::measured("CX-132", "idle recording for 1.2 s, wakeups", turns);
    assert_eq!(turns, 0);

    // Nor does it stay awake once what came is in the file.
    session.output(b"uno\r\n");
    let logs = &session.logs;
    until("the flush", || {
        (logs.read(&session.id())).is_ok_and(|rec| !rec.events.is_empty())
    });
    let before = recorder.turns();
    std::thread::sleep(Duration::from_millis(1200));
    assert_eq!(recorder.turns(), before);
}

/// CX-132: whatever comes wakes the writer, with nothing after it that would,
/// and reaches the file without the session ending.
#[test]
fn each_thing_that_comes_is_written_by_itself() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    let id = session.id();
    let steps: [&dyn Fn(); 4] = [
        &|| session.output(b"uno\r\n"),
        &|| session.command("ls"),
        &|| session.resize(100, 30),
        &|| assert!(session.pause(true, None)),
    ];
    for (i, step) in steps.iter().enumerate() {
        step();
        until("the flush", || {
            logs.read(&id).is_ok_and(|rec| rec.events.len() == i + 1)
        });
    }
    session.finish(End::Closed);
    let rec = logs.read(&id).unwrap();
    assert!(rec.complete);
    assert_eq!(rec.events.len(), steps.len(), "{:?}", rec.events);
}

/// What recording costs a terminal flooded with output (a `cat` of a big
/// log). A measurement, not a check:
/// `cargo test --release -p vaelik-app --lib recording_costs -- --ignored --nocapture`.
#[test]
#[ignore = "a measurement: run it in release"]
fn recording_costs_little() {
    let mut chunk = Vec::new();
    let mut i = 0;
    while chunk.len() < 64 * 1024 {
        chunk.extend_from_slice(
            format!(
                "\x1b[32m2026-10-28 11:18:{:02}\x1b[0m web-1 app[2231]: GET /api/orders/{i} 200 {}ms\r\n",
                i % 60,
                i % 97
            )
            .as_bytes(),
        );
        i += 1;
    }
    let total: usize = 256 * 1024 * 1024;
    let feed = |term: &crate::Terminal| {
        let started = Instant::now();
        let mut fed = 0;
        while fed < total {
            term.feed(&chunk);
            fed += chunk.len();
        }
        started.elapsed()
    };
    let mb = total as f64 / (1024.0 * 1024.0);
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());

    // Rounds in turn, the best of each: a busy machine or a warm-up
    // should not count against either.
    let (mut without, mut with) = (Duration::MAX, Duration::MAX);
    let (mut id, mut drained) = (String::new(), Duration::ZERO);
    for _ in 0..3 {
        let plain = crate::Terminal::new(120, 40, 10_000);
        without = without.min(feed(&plain));

        let session = logs.begin(begin(true)).unwrap();
        id = session.id();
        let term = crate::Terminal::new(120, 40, 10_000);
        term.attach_log(session);
        with = with.min(feed(&term));
        let drain = Instant::now();
        term.close();
        logs.settle();
        drained = drain.elapsed();
    }
    let entry = logs.entry(&id).unwrap();
    let rec = logs.read(&id).unwrap();
    let kept: usize = rec
        .events
        .iter()
        .map(|(_, e)| match e {
            Event::Output(s) => s.len(),
            _ => 0,
        })
        .sum();
    let omitted = markers(&rec).iter().any(|m| m == Mark::Omitted.label());
    println!(
        "{mb:.0} MB: {:.0} MB/s without recording, {:.0} MB/s with it ({:+.1} %); \
         the writer finished {:.2} s after; kept {:.0} MB of output{}; on disk {:.1} MB",
        mb / without.as_secs_f64(),
        mb / with.as_secs_f64(),
        (with.as_secs_f64() / without.as_secs_f64() - 1.0) * 100.0,
        drained.as_secs_f64(),
        kept as f64 / (1024.0 * 1024.0),
        if omitted { " (some left out)" } else { "" },
        entry.bytes as f64 / (1024.0 * 1024.0),
    );
}

/// Where the writer's time goes, stage by stage, on 64 MB of log lines.
/// `cargo test --release -p vaelik-app --lib writer_stages -- --ignored --nocapture`.
#[test]
#[ignore = "a measurement: run it in release"]
fn writer_stages() {
    use flate2::Compression;
    use flate2::write::GzEncoder;
    let mut chunk = Vec::new();
    let mut i = 0;
    while chunk.len() < 64 * 1024 {
        chunk.extend_from_slice(
            format!(
                "\x1b[32m2026-10-28 11:18:{:02}\x1b[0m web-1 app[2231]: GET /api/orders/{i} 200 {}ms\r\n",
                i % 60,
                i % 97
            )
            .as_bytes(),
        );
        i += 1;
    }
    let n = 1024;
    let mb = (chunk.len() * n) as f64 / (1024.0 * 1024.0);
    let rate = |what: &str, started: Instant| {
        println!("{what}: {:.0} MB/s", mb / started.elapsed().as_secs_f64());
    };
    let mut utf8 = cast::Utf8Stream::default();
    let t = Instant::now();
    let texts: Vec<String> = (0..n).map(|_| utf8.decode(&chunk)).collect();
    rate("decode", t);
    let mut filter = super::text::TextFilter::default();
    let mut lines = String::new();
    let t = Instant::now();
    for s in &texts {
        filter.feed(0.0, s, &mut |t, l| {
            use std::fmt::Write as _;
            let _ = writeln!(lines, "{t:.3}\t{l}");
        });
        if lines.len() > 1 << 20 {
            lines.clear();
        }
    }
    rate("text filter", t);
    let mut out = String::new();
    let t = Instant::now();
    let mut events = Vec::new();
    for s in &texts {
        cast::push_event(&mut out, 1.0, 'o', s);
        events.push(std::mem::take(&mut out));
    }
    rate("json", t);
    for (name, level) in [
        ("gzip default", Compression::default()),
        ("gzip fast", Compression::fast()),
    ] {
        let mut gz = GzEncoder::new(std::io::sink(), level);
        let t = Instant::now();
        for e in &events {
            gz.write_all(e.as_bytes()).unwrap();
        }
        gz.finish().unwrap();
        rate(name, t);
    }
}

#[test]
fn a_preview_has_the_last_lines_and_the_markers() {
    in_both(|open| {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let s = logs.begin(begin(true)).unwrap();
        for i in 0..10 {
            s.output(format!("línea {i}\r\n").as_bytes());
        }
        s.command("df -h");
        s.output(b"/dev/sdb1 95% \"lleno\"\r\n");
        assert!(s.pause(true, None));
        s.finish(End::Lost);
        let id = s.id();

        let p = logs.preview(&id, 3).unwrap();
        let lines: Vec<&str> = p.lines.iter().map(|(_, l)| l.as_str()).collect();
        assert_eq!(lines, ["línea 8", "línea 9", "/dev/sdb1 95% \"lleno\""]);
        let labels: Vec<&str> = p.markers.iter().map(|(_, l)| l.as_str()).collect();
        assert_eq!(labels, ["$ df -h", "pause"]);
        assert_eq!(logs.markers(&id).unwrap(), p.markers);

        assert!(
            logs.plain_text(&id)
                .unwrap()
                .starts_with("línea 0\nlínea 1\n")
        );

        // Around a moment: the lines before it and from it on.
        let s = logs.begin(begin(true)).unwrap();
        s.output(b"uno\r\ndos\r\n");
        std::thread::sleep(Duration::from_millis(50));
        s.output(b"tres\r\ncuatro\r\ncinco\r\n");
        s.finish(End::Closed);
        let text = logs.text(&s.id()).unwrap();
        let around: Vec<String> = logs
            .lines_around(&s.id(), text[2].0, 1, 2)
            .unwrap()
            .into_iter()
            .map(|(_, l)| l)
            .collect();
        assert_eq!(around, ["dos", "tres", "cuatro"]);

        // An entry alone has nothing to show.
        let alone = logs.begin(begin(false)).unwrap();
        alone.finish(End::Closed);
        assert!(logs.preview(&alone.id(), 3).is_err());
    });
}
