//! What stays of the logs: notes, limits, files taken out, and where a
//! recording opens.

use super::*;

/// The note or the star given to a session going on is still there when
/// it ends.
#[test]
fn a_note_on_a_session_going_on_outlives_it() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let noted = logs.begin(begin(true)).unwrap();
    let taken_back = logs.begin(begin(true)).unwrap();
    logs.save(&noted.id(), " el arreglo ").unwrap();
    logs.save(&taken_back.id(), "nada").unwrap();
    logs.unsave(&taken_back.id()).unwrap();
    // Counted after the note, and kept with it.
    noted.command("ls");
    for s in [&noted, &taken_back] {
        s.finish(End::Closed);
    }
    for logs in [logs, open(dir.path())] {
        let entry = logs.entry(&noted.id()).unwrap();
        assert_eq!(entry.saved.unwrap().note, "el arreglo");
        assert_eq!((entry.end, entry.commands), (End::Closed, 1));
        assert_eq!(logs.entry(&taken_back.id()).unwrap().saved, None);
    }
}

#[test]
fn what_new_limits_would_delete_is_known_before() {
    let dir = tempfile::tempdir().unwrap();
    fake(dir.path(), "a-saved", 20, 100, true);
    fake(dir.path(), "b", 20, 300, false);
    fake(dir.path(), "c", 5, 400, false);
    fake(dir.path(), "d", 1, 500, false);
    let logs = open(dir.path());
    let now = logs.config();
    let with = |keep_days, max_bytes| {
        logs.would_delete(Config {
            keep_days,
            max_bytes,
            ..now
        })
    };
    assert_eq!(logs.would_delete(now), (0, 0));
    assert_eq!(with(90, 0), (0, 0));
    assert_eq!(with(7, now.max_bytes), (1, 300));
    assert_eq!(with(2, now.max_bytes), (2, 700));
    // The oldest until the rest fits, and never the saved one.
    assert_eq!(with(now.keep_days, 600), (2, 700));
    assert_eq!(with(2, 50), (3, 1200));
    assert_eq!(logs.list().len(), 4, "only asked");
    logs.set_config(Config {
        keep_days: 7,
        ..now
    });
    assert_eq!(logs.list().len(), 3);
}

/// A recording that cannot be read whole does not take the place of the
/// file it was to be written over, nor goes out as if it were whole.
#[test]
fn a_damaged_recording_does_not_overwrite_the_file_chosen() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let s = logs.begin(begin(true)).unwrap();
    s.output(b"uno\r\ndos\r\n");
    s.finish(End::Closed);
    let id = s.id();
    let to = dir.path().join("mi-informe");
    fs::write(&to, b"lo de antes").unwrap();
    for ext in ["cast.gz", "txt.gz"] {
        let path = dir.path().join(format!("{id}.{ext}"));
        let whole = fs::read(&path).unwrap();
        fs::write(&path, &whole[..whole.len() - 6]).unwrap();
    }
    assert!(logs.export_cast(&id, &to).is_err());
    assert!(logs.export_text(&id, &to).is_err());
    assert!(logs.export_text("no-such-one", &to).is_err());
    assert!(logs.plain_text(&id).is_err());
    assert_eq!(fs::read(&to).unwrap(), b"lo de antes");

    // One known to end short goes out as far as it goes.
    let path = dir.path().join(format!("{id}.json"));
    let mut entry = logs.entry(&id).unwrap();
    entry.stopped = Some(Stopped {
        stop: Stop::Failed,
        why: None,
    });
    fs::write(&path, serde_json::to_vec(&entry).unwrap()).unwrap();
    let logs = open(dir.path());
    logs.export_text(&id, &to).unwrap();
    assert_eq!(fs::read(&to).unwrap(), b"uno\ndos\n");
    logs.export_cast(&id, &to).unwrap();
    assert!(fs::read(&to).unwrap().starts_with(b"{\"version\""));
}

/// One that ended before anything of it was written has nothing to put in
/// the place of that file.
#[test]
fn a_recording_with_nothing_written_does_not_empty_the_file_chosen() {
    let dir = tempfile::tempdir().unwrap();
    let going_on = open(dir.path()).begin(begin(true)).unwrap();
    let id = going_on.id();
    // As the next start finds it.
    let logs = open(dir.path());
    assert_eq!(logs.entry(&id).unwrap().end, End::AppQuit);
    let to = dir.path().join("mi-informe");
    fs::write(&to, b"lo de antes").unwrap();
    assert!(logs.export_cast(&id, &to).is_err());
    assert!(logs.export_text(&id, &to).is_err());
    assert_eq!(fs::read(&to).unwrap(), b"lo de antes");
    assert_eq!(logs.plain_text(&id).unwrap(), "");
}

/// The file chosen is written over whole, and a link to it stays a link.
#[test]
fn an_export_takes_the_place_of_the_file_chosen() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(&dir.path().join("logs"));
    let s = logs.begin(begin(true)).unwrap();
    s.output(b"uno\r\n");
    s.finish(End::Closed);
    let to = dir.path().join("mi-informe");
    fs::write(&to, b"lo de antes, que era mas largo").unwrap();
    // The one that was there is not touched: this name for it shows it.
    let was = dir.path().join("logs").join("el-de-antes");
    fs::hard_link(&to, &was).unwrap();
    logs.export_text(&s.id(), &to).unwrap();
    assert_eq!(fs::read(&to).unwrap(), b"uno\n");
    assert_eq!(fs::read(&was).unwrap(), b"lo de antes, que era mas largo");
    #[cfg(unix)]
    {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let mode = |path: &Path| fs::metadata(path).unwrap().permissions().mode() & 0o777;
        let set_mode = |path: &Path, mode| {
            fs::set_permissions(path, fs::Permissions::from_mode(mode)).unwrap();
        };
        // For whom it was, it still is.
        set_mode(&to, 0o644);
        let link = dir.path().join("enlace");
        symlink(&to, &link).unwrap();
        logs.export_cast(&s.id(), &link).unwrap();
        assert!(fs::symlink_metadata(&link).unwrap().is_symlink());
        assert!(fs::read(&to).unwrap().starts_with(b"{\"version\""));
        assert_eq!(mode(&to), 0o644);
        // A link to one that is not there yet.
        let new = dir.path().join("nuevo");
        let link = dir.path().join("enlace-a-nuevo");
        symlink(&new, &link).unwrap();
        logs.export_text(&s.id(), &link).unwrap();
        assert!(fs::symlink_metadata(&link).unwrap().is_symlink());
        assert_eq!(fs::read(&new).unwrap(), b"uno\n");
        assert_eq!(mode(&new), 0o600);
        // One that is only to be read, unless whoever runs this can do all.
        set_mode(&new, 0o400);
        if fs::OpenOptions::new().write(true).open(&new).is_err() {
            assert!(logs.export_cast(&s.id(), &new).is_err());
            assert_eq!(fs::read(&new).unwrap(), b"uno\n");
        }
    }
    // Nothing else is left beside it.
    let files = if cfg!(unix) { 5 } else { 2 };
    assert_eq!(fs::read_dir(dir.path()).unwrap().count(), files);
    assert!(logs.export_text(&s.id(), dir.path()).is_err(), "a folder");
    assert!(dir.path().is_dir());
}

/// A pipe is written as it comes, and stays one. What cannot be read whole
/// does not get to it.
#[cfg(unix)]
#[test]
fn a_pipe_takes_an_export() {
    use std::os::unix::fs::FileTypeExt;
    let dir = tempfile::tempdir().unwrap();
    let logs = open(&dir.path().join("logs"));
    let s = logs.begin(begin(true)).unwrap();
    s.output(b"uno\r\n");
    s.finish(End::Closed);
    let id = s.id();
    let pipe = dir.path().join("pipe");
    let made = std::process::Command::new("mkfifo").arg(&pipe).status();
    assert!(made.unwrap().success());
    let reader = std::thread::spawn({
        let pipe = pipe.clone();
        move || fs::read(pipe).unwrap()
    });
    logs.export_text(&id, &pipe).unwrap();
    assert_eq!(reader.join().unwrap(), b"uno\n");
    let text = logs.text_path(&id);
    let whole = fs::read(&text).unwrap();
    fs::write(&text, &whole[..whole.len() - 6]).unwrap();
    // Nobody reads at the other end: it would wait there if it opened it.
    assert!(logs.export_text(&id, &pipe).is_err());
    assert!(fs::metadata(&pipe).unwrap().file_type().is_fifo());
}

/// What is written as it comes is read twice, the first time to know that it
/// comes whole. If the vault locks in between, or the recording is deleted, it
/// still does.
#[cfg(unix)]
#[test]
fn an_export_that_began_is_whole_whatever_happens_to_the_recording() {
    use std::io::Read as _;
    type Export = fn(&Logs, &str, &Path) -> std::io::Result<()>;
    let master = || LocalKey::from_secret(Zeroizing::new([7; 32]));
    let dir = tempfile::tempdir().unwrap();
    let files = protected::Files::new(dir.path(), true);
    files.bind(master());
    let logs = Logs::open_protected(
        &dir.path().join("logs"),
        Config::default(),
        Arc::clone(&files),
    )
    .unwrap();
    let s = logs.begin(begin(true)).unwrap();
    s.output(b"$ ");
    s.command("ls");
    s.output(b"ls\r\nuno\r\n");
    s.finish(End::Closed);
    let id = s.id();
    let pipe = dir.path().join("pipe");
    let made = std::process::Command::new("mkfifo").arg(&pipe).status();
    assert!(made.unwrap().success());
    let through_the_pipe = |export: Export, between: &dyn Fn()| {
        let file = dir.path().join("whole");
        export(&logs, &id, &file).unwrap();
        let whole = fs::read(&file).unwrap();
        let opened = || logs.counts.opened.load(Ordering::Relaxed);
        let before = opened();
        let exporting = std::thread::spawn({
            let (logs, id, pipe) = (Arc::clone(&logs), id.clone(), pipe.clone());
            move || export(&logs, &id, &pipe)
        });
        until("it to be opened", || opened() > before);
        between();
        // Until now there was nobody at the other end: none of it was written.
        // Open for both, it does not wait if the export gave up.
        let mut other_end = File::options().read(true).write(true).open(&pipe).unwrap();
        exporting.join().unwrap().unwrap();
        let mut out = vec![0; whole.len()];
        other_end.read_exact(&mut out).unwrap();
        assert_eq!(out, whole);
    };
    let exports: [Export; 3] = [
        |l, id, to| l.export_cast(id, to),
        |l, id, to| l.export_text(id, to),
        |l, id, to| l.export_command(id, 0, to),
    ];
    for export in exports {
        through_the_pipe(export, &|| {
            logs.lock_private();
            files.lock();
        });
        assert!(logs.plain_text(&id).is_err());
        files.bind(master());
        logs.unlock_private();
    }
    through_the_pipe(exports[1], &|| assert!(logs.delete(&id).unwrap()));
}

/// With the disk full there is no room for the entry either: it is written
/// once there is.
#[test]
fn an_entry_there_was_no_room_for_is_written_later() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let s = logs.begin(begin(true)).unwrap();
    let id = s.id();
    let path = dir.path().join(format!("{id}.json"));
    let was = fs::read(&path).unwrap();
    // Nothing can be written over a folder.
    fs::remove_file(&path).unwrap();
    fs::create_dir(&path).unwrap();
    s.break_writing();
    s.output(b"uno\r\n");
    s.finish(End::Closed);
    let ended = logs.entry(&id).unwrap();
    assert_eq!(ended.stopped.as_ref().unwrap().stop, Stop::Failed);
    logs.prune();
    assert!(path.is_dir());
    fs::remove_dir(&path).unwrap();
    fs::write(&path, &was).unwrap();
    logs.prune();
    assert_eq!(open(dir.path()).entry(&id).unwrap(), ended);
}

/// Nor for why the recording of a session going on stopped: it is written
/// once there is, before OpenWard may be gone.
#[test]
fn a_stop_there_was_no_room_to_note_is_noted_later() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let s = logs.begin(begin(true)).unwrap();
    let id = s.id();
    let path = dir.path().join(format!("{id}.json"));
    let was = fs::read(&path).unwrap();
    // Nothing can be written over a folder.
    fs::remove_file(&path).unwrap();
    fs::create_dir(&path).unwrap();
    s.break_writing();
    s.output(b"uno\r\n");
    until("the stop", || s.stopped().is_some());
    logs.note_stop(&id);
    assert!(path.is_dir());
    fs::remove_dir(&path).unwrap();
    fs::write(&path, &was).unwrap();
    logs.prune();
    let entry = open(dir.path()).entry(&id).unwrap();
    assert_eq!(entry.end, End::AppQuit);
    assert_eq!(entry.stopped.unwrap().stop, Stop::Failed);
}

#[test]
fn a_recording_in_full_screen_opens_before_its_goodbye() {
    let opens = |full, events: Vec<(f64, &str)>| {
        let events: Vec<_> = events
            .into_iter()
            .map(|(t, s)| (t, Event::Output(s.into())))
            .collect();
        play(&events, full).opens_at()
    };
    let bye = "\x1b[?1049l[exited]\r\n";
    let at = opens(true, vec![(0.0, "\x1b[?1049h"), (4.0, "$ ls"), (5.0, bye)]);
    assert!((4.0..5.0).contains(&at), "{at}");
    // Cut and back in it: the last time is the one that counts.
    let at = opens(
        true,
        vec![
            (0.0, "\x1b[?1049h"),
            (1.0, bye),
            (2.0, "\x1b[?1049h"),
            (3.0, "$ ls"),
        ],
    );
    assert_eq!(at, 3.0);
    // The sequence in two pieces, and nothing before it.
    let at = opens(
        true,
        vec![(0.0, "\x1b[?1049h"), (1.0, "\x1b[?10"), (2.0, "49l")],
    );
    assert!((1.0..2.0).contains(&at), "{at}");
    assert_eq!(opens(true, vec![(0.0, "\x1b[?1049h"), (0.0, bye)]), 0.0);
    // A shell opens at its end, whatever ran in it.
    assert_eq!(
        opens(false, vec![(0.0, "\x1b[?1049h"), (1.0, bye), (9.0, "$ ")]),
        9.0
    );
}
