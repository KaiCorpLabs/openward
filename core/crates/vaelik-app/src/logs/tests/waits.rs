//! Who waits for the disk, and for how much work: ending and beginning a
//! recording, the limits, the search and the index (Q5).

use std::sync::mpsc::channel;

use vaelik_measure::measured;

use super::*;

/// What does not wait is over by then, however busy the machine.
const LIMIT: Duration = Duration::from_secs(10);

/// Long enough to see that something does wait.
const A_WHILE: Duration = Duration::from_millis(300);

/// Whether `act` is still going on after `limit`, and only ends once let go
/// of.
fn waits(limit: Duration, act: impl FnOnce() + Send + 'static, let_go: impl FnOnce()) -> bool {
    let (tx, rx) = channel();
    let acting = std::thread::spawn(move || {
        act();
        let _ = tx.send(());
    });
    let waited = rx.recv_timeout(limit).is_err();
    let_go();
    acting.join().unwrap();
    waited
}

type Act = Box<dyn FnOnce() + Send>;

/// Whether the network, that has two threads, does nothing else while both
/// `acts` go on. It returns once they are over.
fn hold_the_network(acts: [Act; 2], let_go: impl FnOnce()) -> bool {
    let network = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .build()
        .unwrap();
    let (tx, rx) = channel();
    for act in acts {
        let begun = tx.clone();
        network.spawn(async move {
            let _ = begun.send(());
            act();
        });
    }
    for _ in 0..2 {
        rx.recv().unwrap();
    }
    // What another session has to do.
    network.spawn(async move {
        let _ = tx.send(());
    });
    let held = rx.recv_timeout(LIMIT).is_err();
    let_go();
    drop(network);
    held
}

/// A connection up, with its log.
struct Connection {
    term: Arc<crate::Terminal>,
    sink: Arc<LogSink>,
}

impl Connection {
    /// Not up yet.
    fn new(logs: &Arc<Logs>) -> Self {
        let term = crate::Terminal::new(80, 24, 100);
        let ui = Arc::new(Collect(Mutex::new(Vec::new())));
        let sink = LogSink::new(ui, logs, &term, begin(true));
        Self { term, sink }
    }

    fn up(logs: &Arc<Logs>) -> Self {
        let new = Self::new(logs);
        new.started()();
        new
    }

    fn started(&self) -> Act {
        self.says(crate::Event::Started {
            program: "sh".into(),
        })
    }

    fn closed(&self) -> Act {
        self.says(crate::Event::Closed {
            exit_code: None,
            signal: None,
            failure: Some(Failure::lost("web-1".into())),
        })
    }

    fn says(&self, event: crate::Event) -> Act {
        let sink = Arc::clone(&self.sink);
        Box::new(move || crate::EventSink::send(&*sink, event))
    }

    fn session(&self, logs: &Logs) -> Arc<Session> {
        let id = self.term.log_state().unwrap().id.unwrap();
        lock(&logs.inner).open[&id].session.upgrade().unwrap()
    }
}

/// RG-113: what is left to write of a recording is not waited for by who
/// closes its tab, and nothing of it is lost.
#[test]
fn closing_a_tab_does_not_wait_for_its_recording() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let tab = Connection::up(&logs);
    let session = tab.session(&logs);
    tab.term.feed(b"lo ultimo\r\n");
    session.hold_writing(true);
    let term = Arc::clone(&tab.term);
    let (theirs, id) = (Arc::clone(&logs), session.id());
    let mut let_go = 0;
    let waited = waits(
        LIMIT,
        move || {
            term.close();
            assert!(term.log_state().is_none());
            assert_eq!(theirs.entry(&id).unwrap().end, End::Open, "not yet");
        },
        || {
            // Whoever needs it whole does wait: the app as it quits.
            let theirs = Arc::clone(&logs);
            let settling = waits(
                A_WHILE,
                move || theirs.settle(),
                || {
                    let_go = now_ms();
                    session.hold_writing(false);
                },
            );
            assert!(settling);
        },
    );
    measured(
        "RG-113",
        "tabs that wait for their recording to close, of 1",
        u8::from(waited),
    );
    assert!(!waited);
    let entry = logs.entry(&session.id()).unwrap();
    assert_eq!(entry.end, End::Closed);
    // When its tab was closed, not when it was all written.
    assert!(entry.ended_ms.unwrap() < let_go);
    let rec = logs.read(&entry.id).unwrap();
    assert!(rec.complete);
    assert_eq!(outputs(&rec), "lo ultimo\r\n");
}

/// RG-113: nor by who looks at its session meanwhile, or changes it.
#[test]
fn a_session_that_is_ending_keeps_nobody_waiting() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let session = logs.begin(begin(true)).unwrap();
    session.hold_writing(true);
    Arc::clone(&session).end_later(End::Closed);
    // Once it takes nothing more, only the disk is left.
    until("its end to begin", || {
        !session.pause(!session.paused(), None)
    });
    let theirs = Arc::clone(&session);
    let waited = waits(
        LIMIT,
        move || theirs.set_tmux(true),
        || session.hold_writing(false),
    );
    assert!(!waited);
    logs.settle();
    let entry = logs.entry(&session.id()).unwrap();
    assert_eq!((entry.end, entry.tmux), (End::Closed, true));
}

/// RG-113: nor by the other connections, when two end at once.
#[test]
fn recordings_that_end_leave_the_network_free() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let both = [Connection::up(&logs), Connection::up(&logs)];
    let sessions = [&both[0], &both[1]].map(|c| c.session(&logs));
    for s in &sessions {
        s.hold_writing(true);
    }
    let held = hold_the_network([both[0].closed(), both[1].closed()], || {
        for s in &sessions {
            s.hold_writing(false);
        }
    });
    measured(
        "RG-113",
        "network threads busy while 2 recordings end, of 2",
        2 * u8::from(held),
    );
    assert!(!held);
    logs.settle();
    for s in &sessions {
        assert_eq!(logs.entry(&s.id()).unwrap().end, End::Lost);
    }
}

/// RG-113: nor when two begin, and the disk is busy.
#[test]
fn recordings_that_begin_leave_the_network_free() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let both = [Connection::new(&logs), Connection::new(&logs)];
    let files = lock(&logs.files);
    let held = hold_the_network([both[0].started(), both[1].started()], move || drop(files));
    measured(
        "RG-113",
        "network threads busy while 2 recordings begin, of 2",
        2 * u8::from(held),
    );
    assert!(!held);
    for c in &both {
        // What comes out goes in from the start.
        assert!(c.term.log_state().unwrap().recording);
        c.closed()();
    }
}

/// RG-113: one whose tab was just closed goes with the rest.
#[test]
fn deleting_all_takes_the_one_just_closed() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let tab = Connection::up(&logs);
    let session = tab.session(&logs);
    session.hold_writing(true);
    tab.term.close();
    let theirs = Arc::clone(&logs);
    let waited = waits(
        A_WHILE,
        move || assert_eq!(theirs.delete_all().unwrap(), 1),
        || session.hold_writing(false),
    );
    assert!(waited);
    assert!(logs.list().is_empty());
}

/// RG-113: whoever reads the recording of a tab just closed has it whole,
/// and does not wait for the ones that go on.
#[test]
fn a_recording_that_is_ending_is_read_whole() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let (tab, other) = (Connection::up(&logs), Connection::up(&logs));
    let (session, going) = (tab.session(&logs), other.session(&logs));
    tab.term.feed(b"$ ls\r\n");
    tab.term.log_command("ls");
    tab.term.feed(b"lo ultimo\r\n");
    session.hold_writing(true);
    tab.term.close();
    let reads: [fn(&Logs, &str, &Path) -> String; 9] = [
        |l, id, _| outputs(&l.read(id).unwrap()),
        |l, id, _| format!("{:?}", l.text(id).unwrap()),
        |l, id, _| l.plain_text(id).unwrap(),
        |l, id, _| l.copy_text(id).unwrap().unwrap(),
        |l, id, _| l.command_text(id, 0).unwrap().unwrap(),
        |l, id, _| format!("{:?}", l.preview(id, 5).unwrap().lines),
        |l, id, _| format!("{:?}", l.lines_around(id, 0.0, 5, 5).unwrap()),
        |l, id, to| {
            l.export_text(id, &to.join("out.txt")).unwrap();
            fs::read_to_string(to.join("out.txt")).unwrap()
        },
        |l, id, to| {
            l.export_cast(id, &to.join("out.cast")).unwrap();
            fs::read_to_string(to.join("out.cast")).unwrap()
        },
    ];
    let out = tempfile::tempdir().unwrap();
    let (theirs, id, to) = (Arc::clone(&logs), session.id(), out.path().to_owned());
    let waited = waits(
        A_WHILE,
        move || {
            std::thread::scope(|scope| {
                for (i, read) in reads.into_iter().enumerate() {
                    let (logs, id, to) = (&theirs, &id, &to);
                    scope.spawn(move || {
                        let all = read(logs, id, to);
                        assert!(all.contains("lo ultimo"), "{i}: {all}");
                    });
                }
                scope.spawn(|| assert!(theirs.player(&id, 100).unwrap().complete()));
                scope.spawn(|| assert_eq!(theirs.markers(&id).unwrap().len(), 1));
            });
        },
        || {
            // This one goes on: as far as it is written, if anything is.
            let _ = logs.plain_text(&going.id());
            session.hold_writing(false);
        },
    );
    assert!(waited);
}

/// RG-111: what lets go of the recordings being watched finds those that are
/// being opened too.
#[test]
fn a_recording_does_not_open_once_it_was_let_go() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let tab = Connection::up(&logs);
    let session = tab.session(&logs);
    tab.term.feed(b"uno\r\n");
    // It takes its time to open: until its session has ended.
    session.hold_writing(true);
    tab.term.close();
    let (theirs, id) = (Arc::clone(&logs), session.id());
    let opening = std::thread::spawn(move || theirs.player(&id, 100).is_ok());
    until("it to begin", || !lock(&logs.watched).opening.is_empty());
    logs.close_players();
    session.hold_writing(false);
    assert!(!opening.join().unwrap());
    assert!(lock(&logs.watched).players.is_empty());
    assert!(
        logs.player(&session.id(), 100).is_ok(),
        "another time it is"
    );
}

/// `n` sessions of ten days ago, that take 100 bytes each.
fn crowd(logs: &Logs, n: usize) {
    let mut inner = lock(&logs.inner);
    for i in 0..n {
        let entry = faked(&format!("old-{i:04}"), 10, 100, false);
        inner.entries.insert(entry.id.clone(), entry);
    }
}

/// RG-117: what the limits delete, others wait for: a session that begins
/// or ends, a note.
#[test]
fn the_limits_let_others_in_as_they_delete() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    crowd(&logs, 300);
    let limits = Config {
        keep_days: 7,
        ..Config::default()
    };
    assert_eq!(logs.would_delete(limits), (300, 30_000));
    logs.set_config(limits);
    assert!(logs.list().is_empty());
    let deleted = logs.counts.deleted.load(Ordering::Relaxed);
    measured(
        "RG-117",
        "entries of 300 deleted without letting others in",
        deleted,
    );
    assert_eq!(deleted, DELETED_AT_ONCE);
}

/// One whose files do not go stays, and does not keep the limits trying.
#[test]
fn an_entry_that_cannot_be_deleted_does_not_stop_the_limits() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    crowd(&logs, 2 * DELETED_AT_ONCE);
    // A folder in the place of its recording.
    fs::create_dir(logs.cast_path("old-0003")).unwrap();
    logs.set_config(Config {
        keep_days: 7,
        ..Config::default()
    });
    let left: Vec<String> = logs.list().into_iter().map(|e| e.id).collect();
    assert_eq!(left, ["old-0003"]);
}

/// What is chosen holds at once, and nothing goes until it is applied.
#[test]
fn choosing_the_limits_does_not_touch_the_disk() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    crowd(&logs, 3);
    let chosen = Config {
        record_local: true,
        keep_days: 7,
        ..Config::default()
    };
    // Another one has the files, and it does not wait for them.
    let files = lock(&logs.files);
    logs.choose_config(chosen);
    drop(files);
    assert_eq!(logs.config(), chosen);
    assert_eq!(logs.list().len(), 3);
    assert!(!dir.path().join(CONFIG_FILE).exists());
    logs.apply_config();
    assert!(logs.list().is_empty());
    assert_eq!(open(dir.path()).config(), chosen);
}

/// Whoever quits right after choosing them finds them the next time, and
/// waits neither for what they delete nor for whoever was to save them.
#[test]
fn quitting_saves_the_limits_just_chosen() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    crowd(&logs, 3);
    let chosen = Config {
        keep_days: 7,
        ..Config::default()
    };
    logs.choose_config(chosen);
    logs.settle();
    assert_eq!(open(dir.path()).config(), chosen);
    assert_eq!(logs.list().len(), 3, "not deleted yet");
    logs.apply_config();
    assert!(logs.list().is_empty());
    // If they cannot be saved it does not wait either.
    fs::create_dir(dir.path().join(format!("{CONFIG_FILE}.tmp"))).unwrap();
    logs.choose_config(Config::default());
    logs.settle();
    assert_eq!(open(dir.path()).config(), chosen);
}

/// RG-116: who shows the logs reads again only what changed.
#[test]
fn each_change_says_which_entry_it_is_of() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let told: Arc<Mutex<Vec<Option<String>>>> = Arc::default();
    let changes = Arc::clone(&told);
    logs.watch(Arc::new(move |id: Option<&str>| {
        lock(&changes).push(id.map(str::to_owned));
    }));
    let session = logs.begin(begin(true)).unwrap();
    let id = session.id();
    session.command("ls");
    logs.save(&id, "nota").unwrap();
    session.finish(End::Closed);
    assert!(logs.delete(&id).unwrap());
    let mine = Some(id);
    assert_eq!(std::mem::take(&mut *lock(&told)), vec![mine; 5]);
    // Many at once: all of them.
    crowd(&logs, 3);
    logs.set_config(Config {
        keep_days: 7,
        ..Config::default()
    });
    logs.delete_all().unwrap();
    assert_eq!(*lock(&told), [None, None]);
}

/// RG-115: a search stops when what it looked for is no longer wanted.
#[test]
fn a_search_stops_when_another_one_comes() {
    in_both(|open| {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        for _ in 0..20 {
            let session = logs.begin(begin(true)).unwrap();
            session.output(b"uptime\r\n");
            session.finish(End::Closed);
        }
        let opened = || logs.counts.opened.load(Ordering::Relaxed);
        let mut found = 0;
        let mut then = 0;
        let first = logs.begin_search();
        logs.search(first, "uptime", |_| {
            found += 1;
            then = opened();
            // Here comes the other one.
            logs.begin_search();
            true
        });
        let after = opened() - then;
        measured(
            "RG-115",
            "recordings of 20 opened after another search came",
            after,
        );
        assert_eq!((found, after), (1, 0));
        // One that comes to run late finds nothing, nor stops the last one.
        let last = logs.begin_search();
        logs.search(first, "uptime", |_| panic!("not wanted"));
        let mut found = 0;
        logs.search(last, "uptime", |_| {
            found += 1;
            true
        });
        assert_eq!(found, 20);
    });
}

/// RG-115: nor does it go on to the end of a long recording, or tell half of
/// what it has.
#[test]
fn a_search_stops_in_the_middle_of_a_recording() {
    in_both(|open| {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let session = logs.begin(begin(true)).unwrap();
        session.output("uptime\r\n".repeat(10 * LINES_AT_ONCE).as_bytes());
        session.finish(End::Closed);
        let mut asked = 0;
        let found = logs.matches(&session.id(), "uptime", || {
            asked += 1;
            asked < 3
        });
        assert_eq!((found, asked), (None, 3));
        let (hits, total) = logs.matches(&session.id(), "uptime", || true).unwrap();
        assert_eq!((hits.len(), total), (HITS_SHOWN, 10 * LINES_AT_ONCE));
    });
}

/// RG-115: each encrypted recording is gone over once to authenticate it,
/// and then read. What the first time is, of all that a search does.
#[test]
#[ignore = "a measurement: run it in release"]
fn authenticating_first_is_little_of_a_search() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("a.txt.gz");
    let key = Arc::new(LocalKey::generate().unwrap());
    let file = protected::Writer::create(&path, Some(Arc::clone(&key))).unwrap();
    let mut gz =
        flate2::write::GzEncoder::new(std::io::BufWriter::new(file), flate2::Compression::fast());
    for i in 0..1_000_000 {
        writeln!(
            gz,
            "{}.{:03}\tweb-1 app[2231]: GET /api/orders/{i} 200 {}ms",
            i / 1000,
            i % 1000,
            i % 97
        )
        .unwrap();
    }
    let mut file = gz.finish().unwrap();
    file.flush().unwrap();
    file.get_mut().finish().unwrap();
    // The best of each: a busy machine should not count.
    let (mut first, mut whole) = (Duration::MAX, Duration::MAX);
    for _ in 0..3 {
        let started = Instant::now();
        let input = protected::reader(&path, Some(Arc::clone(&key)), false).unwrap();
        first = first.min(started.elapsed());
        let mut lines = 0;
        for_each_input(input, |_, line| {
            assert!(!line.to_lowercase().contains("not there"));
            lines += 1;
            true
        })
        .unwrap();
        whole = whole.min(started.elapsed());
        assert_eq!(lines, 1_000_000);
    }
    let share = first.as_secs_f64() / whole.as_secs_f64() * 100.0;
    measured(
        "RG-115",
        "authenticating first, % of what a search takes",
        format!("{share:.1}"),
    );
    // From there on it would be worth reading them once.
    assert!(share < 25.0, "{share:.1} %");
}

/// RG-116: what the interface still waits for as it starts and as the vault
/// opens: every entry, read once.
#[test]
#[ignore = "a measurement: run it in release"]
fn reading_every_entry() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    crowd(&logs, 5000);
    let (mut list, mut usage) = (Duration::MAX, Duration::MAX);
    for _ in 0..20 {
        let started = Instant::now();
        assert_eq!(logs.list().len(), 5000);
        list = list.min(started.elapsed());
        let started = Instant::now();
        assert_eq!(logs.usage().entries, 5000);
        usage = usage.min(started.elapsed());
    }
    measured("RG-116", "list() of 5000 entries, µs", list.as_micros());
    measured("RG-116", "usage() of 5000 entries, µs", usage.as_micros());
}

/// The key comes and goes with the files held: a lock while the recordings
/// from before the vault was encrypted are being sealed waits for them all,
/// and leaves none in the clear.
#[test]
fn the_key_does_not_go_while_old_recordings_are_sealed() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let held = || logs.files.try_lock().is_err();
    let (mut coming, mut going) = (false, false);
    logs.unlock_private(|| coming = held());
    logs.lock_private(|| going = held());
    assert!(coming && going);
    assert!(logs.files.try_lock().is_ok());
}
