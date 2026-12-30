//! Who waits for the disk, and for how much work: ending and beginning a
//! recording, the limits, the search and the index (Q5).

use std::sync::mpsc::channel;

use openward_measure::measured;

use super::*;

/// What does not wait is over by then.
const LIMIT: Duration = Duration::from_millis(500);

/// Whether `act` is still going on after [`LIMIT`], and only ends once let
/// go of.
fn waits(act: impl FnOnce() + Send + 'static, let_go: impl FnOnce()) -> bool {
    let (tx, rx) = channel();
    let acting = std::thread::spawn(move || {
        act();
        let _ = tx.send(());
    });
    let waited = rx.recv_timeout(LIMIT).is_err();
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

fn hold(session: &Session, held: bool) {
    session.recorder.as_ref().unwrap().hold(held);
}

/// RG-113: what is left to write of a recording is not waited for by who
/// closes its tab.
#[test]
fn closing_a_tab_while_its_recording_is_written() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let tab = Connection::up(&logs);
    let session = tab.session(&logs);
    tab.term.feed(b"lo ultimo\r\n");
    hold(&session, true);
    let term = Arc::clone(&tab.term);
    let waited = waits(move || term.close(), || hold(&session, false));
    measured(
        "RG-113",
        "tabs that wait for their recording to close, of 1",
        u8::from(waited),
    );
    let entry = logs.entry(&session.id()).unwrap();
    assert_eq!(entry.end, End::Closed);
    let rec = logs.read(&entry.id).unwrap();
    assert!(rec.complete);
    assert_eq!(outputs(&rec), "lo ultimo\r\n");
}

/// RG-113: nor by the other connections, when two end at once.
#[test]
fn connections_that_end_while_their_recordings_are_written() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let both = [Connection::up(&logs), Connection::up(&logs)];
    let sessions = [&both[0], &both[1]].map(|c| c.session(&logs));
    for s in &sessions {
        hold(s, true);
    }
    let held = hold_the_network([both[0].closed(), both[1].closed()], || {
        for s in &sessions {
            hold(s, false);
        }
    });
    measured(
        "RG-113",
        "network threads busy while 2 recordings end, of 2",
        2 * u8::from(held),
    );
    for s in &sessions {
        assert_eq!(logs.entry(&s.id()).unwrap().end, End::Lost);
    }
}

/// RG-113: nor when two begin, and the disk is busy.
#[test]
fn connections_that_begin_while_the_disk_is_busy() {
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
    for c in &both {
        // What comes out goes in from the start.
        assert!(c.term.log_state().unwrap().recording);
        c.closed()();
    }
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
fn the_limits_delete_many() {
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
    assert!(deleted <= 300);
}

/// RG-115: a search goes on when what it looked for is no longer wanted.
#[test]
fn a_search_when_another_one_comes() {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    for _ in 0..20 {
        let session = logs.begin(begin(true)).unwrap();
        session.output(b"uptime\r\n");
        session.finish(End::Closed);
    }
    let opened = || logs.counts.opened.load(Ordering::Relaxed);
    let mut then = None;
    logs.search("uptime", |_| {
        // Here comes the other one.
        then.get_or_insert_with(opened);
        true
    });
    let after = opened() - then.unwrap();
    measured(
        "RG-115",
        "recordings of 20 opened after another search came",
        after,
    );
    assert!(after <= 19);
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
