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

#[test]
fn a_recording_in_full_screen_opens_before_its_goodbye() {
    let opens = |full, events: Vec<(f64, &str)>| {
        let events = events
            .into_iter()
            .map(|(t, s)| (t, Event::Output(s.into())))
            .collect();
        Player::new(recording(events), full, 100).opens_at()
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
