//! What a recording has of the output it left out: a pause, a disk that is
//! too slow, and one that takes no more.

use super::*;

enum Step {
    Says(&'static [u8]),
    Pause,
    Resume,
    Resize(u16, u16),
}
use Step::{Pause, Resize, Resume, Says};

/// What is left of a session.
struct Seen {
    /// The rows on its screen at the end, and on the recording's.
    live: Vec<String>,
    played: Vec<String>,
    out: String,
    text: Vec<String>,
    entry: Entry,
}

fn rows(screen: &str) -> Vec<String> {
    screen
        .split('\n')
        .map(|l| l.trim_end().to_owned())
        .collect()
}

fn seen(logs: &Logs, term: &crate::Terminal, id: &str) -> Seen {
    let player = logs.player(id, 100).unwrap();
    player.seek(player.duration());
    Seen {
        live: rows(&term.screen_text()),
        played: rows(&player.terminal().screen_text()),
        out: outputs(&logs.read(id).unwrap()),
        text: logs
            .text(id)
            .unwrap()
            .into_iter()
            .map(|(_, l)| l.trim().to_owned())
            .collect(),
        entry: logs.entry(id).unwrap(),
    }
}

/// What is left of these `steps`: the same encrypted as in the clear.
fn run(steps: &[Step]) -> Seen {
    let mut both = Vec::new();
    in_both(|open| both.push(run_in(open, steps)));
    let (sealed, clear) = (both.pop().unwrap(), both.pop().unwrap());
    assert_eq!(sealed.live, clear.live);
    assert_eq!(sealed.played, clear.played, "encrypted, in the clear");
    assert_eq!(sealed.out, clear.out, "encrypted, in the clear");
    assert_eq!(sealed.text, clear.text, "encrypted, in the clear");
    assert_eq!(sealed.entry.full_screen, clear.entry.full_screen);
    sealed
}

fn run_in(open: Open, steps: &[Step]) -> Seen {
    let dir = tempfile::tempdir().unwrap();
    let logs = open(dir.path());
    let term = crate::Terminal::new(80, 24, 100);
    let session = logs.begin(begin(true)).unwrap();
    term.attach_log(Arc::clone(&session));
    for step in steps {
        match step {
            Says(bytes) => term.feed(bytes),
            Pause => assert!(term.pause_log(true)),
            Resume => assert!(term.pause_log(false)),
            Resize(cols, rows) => term.resize(*cols, *rows),
        }
    }
    term.end_log(End::Closed);
    seen(&logs, &term, &session.id())
}

#[test]
fn leaving_a_program_in_a_pause_does_not_hide_what_comes_later() {
    let s = run(&[
        Says(b"$ vim notas\r\n\x1b[?1049h\x1b[H\x1b[2J~ borrador\x1b[2;5r"),
        Pause,
        Says(b"\x1b[r\x1b[?1049l$ cat .env\r\nTOKEN=s3cr3t\r\n$ "),
        Resume,
        Says(b"ls\r\nnotas\r\n$ "),
    ]);
    assert!(!s.out.contains("s3cr3t") && !s.out.contains(".env"));
    assert_eq!(s.text, ["$ vim notas", "ls", "notas", "$"]);
    assert_eq!(s.entry.full_screen, Some(false));
    // Each thing where it was, and nothing of what the pause hid.
    assert_eq!(s.live[2], "TOKEN=s3cr3t");
    assert!(s.played[..3].iter().all(String::is_empty), "{:?}", s.played);
    assert_eq!(s.played[3].trim(), "ls");
    assert_eq!(s.played[4..], s.live[4..]);
}

#[test]
fn a_program_entered_in_a_pause_is_drawn_in_its_place() {
    let into: &[u8] = b"vim claves\r\n\x1b[?1049h\x1b[H\x1b[2Jsecreto\x1b[2;5r\x1b[?7l\x1b[4;1H";
    let steps = |end: &'static [u8]| {
        vec![
            Says(b"$ "),
            Pause,
            Says(into),
            Resume,
            Says(b"abc\r\ndef\r\nghi"),
            Says(end),
        ]
    };
    let s = run(&steps(b""));
    assert_eq!(s.live[..5], ["secreto", "", "abc", "def", "ghi"]);
    assert_eq!(s.played[..5], ["", "", "abc", "def", "ghi"]);
    assert!(!s.out.contains("secreto") && !s.out.contains("claves"));
    // Out of it, the shell that was there, and its text.
    let s = run(&steps(b"\x1b[r\x1b[?1049l$ fin\r\n"));
    assert_eq!(s.text, ["$", "$ fin"]);
    assert!(s.played[0].ends_with("$ fin"), "{:?}", s.played);
}

#[test]
fn what_a_pause_leaves_as_it_was_stays() {
    let screen: &[u8] = b"\x1b[?1049h\x1b[H\x1b[2Jcabecera\r\nuno\r\ndos\x1b[24;1Hestado";
    let s = run(&[
        Says(screen),
        Pause,
        Says(b"\x1b[2;1Hsecreto"),
        Resume,
        Says(b"\x1b[5;1Htres"),
    ]);
    assert_eq!(s.live[..5], ["cabecera", "secreto", "dos", "", "tres"]);
    assert_eq!(s.played[..5], ["cabecera", "", "dos", "", "tres"]);
    assert_eq!(s.played[23], "estado");
    assert!(!s.out.contains("secreto"));

    // Nothing came out: nothing to say.
    let s = run(&[Says(b"uno"), Pause, Resume, Says(b"dos")]);
    assert_eq!(s.out, "unodos");
    // Resized meanwhile, nothing is where it was.
    let s = run(&[
        Says(b"uno\r\n"),
        Pause,
        Resize(40, 10),
        Says(b"secreto\r\n"),
        Resume,
        Says(b"dos\r\n"),
    ]);
    assert_eq!(s.text, ["uno", "dos"]);
    assert_eq!(s.played.len(), 10);
    assert_eq!(s.played[2], "dos");
}

/// A pause that ends in the middle of a sequence goes on after it: its
/// other half would be read as text.
#[test]
fn a_pause_over_half_a_sequence_goes_on_after_it() {
    let s = run(&[
        Says(b"uno\r\n"),
        Pause,
        Says(b"oculto\r\n\x1b[3"),
        Resume,
        Says(b"1m"),
        Says(b"rojo\r\n"),
    ]);
    assert_eq!(s.text, ["uno", "rojo"]);
    assert_eq!(s.played[2], "rojo");
    // Or of a character, the ñ.
    let s = run(&[Pause, Says(b"\xc3"), Resume, Says(b"\xb1x"), Says(b"y\r\n")]);
    assert_eq!(s.text, ["xy"]);
    // One begun before the pause, and never ended in it.
    let s = run(&[
        Says(b"uno\r\n\x1b]0;tit"),
        Pause,
        Says(b"ulo\x07oculto\r\n"),
        Resume,
        Says(b"dos\r\n"),
    ]);
    assert_eq!(s.text, ["uno", "dos"]);
}

/// A connection up, with its log, as the app has it.
struct Up {
    _dir: tempfile::TempDir,
    logs: Arc<Logs>,
    term: Arc<crate::Terminal>,
    ui: Arc<Collect>,
    sink: Arc<LogSink>,
    id: String,
}

impl Up {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let logs = open(dir.path());
        let term = crate::Terminal::new(80, 24, 100);
        let ui = Arc::new(Collect(Mutex::new(Vec::new())));
        let sink = LogSink::new(ui.clone(), &logs, &term, begin(true));
        let up = Self {
            _dir: dir,
            logs,
            term,
            ui,
            sink,
            id: String::new(),
        };
        up.send(crate::Event::Started {
            program: "sh".into(),
        });
        let id = up.term.log_state().unwrap().id.unwrap();
        Self { id, ..up }
    }

    fn send(&self, e: crate::Event) {
        crate::EventSink::send(&*self.sink, e);
    }

    fn session(&self) -> Arc<Session> {
        lock(&self.logs.inner).open[&self.id]
            .session
            .upgrade()
            .unwrap()
    }

    fn recorder<T>(&self, f: impl FnOnce(&Recorder) -> T) -> T {
        f(self.session().recorder.as_ref().unwrap())
    }

    /// Something comes out faster than it can be written, once.
    fn overflow(&self, bytes: &[u8]) {
        self.recorder(|r| r.limit(8, 1 << 30));
        self.term.feed(bytes);
        until("room", || self.recorder(|r| r.behind(false).is_some()));
        self.recorder(|r| r.limit(1 << 20, 1 << 30));
    }

    fn told(&self) -> bool {
        lock(&self.ui.0).contains(&crate::Event::LogChanged)
    }

    fn close(&self) {
        self.send(crate::Event::Closed {
            exit_code: Some(0),
            signal: None,
            failure: None,
        });
        self.logs.settle();
    }
}

#[test]
fn output_too_fast_for_the_disk_is_told_and_the_screen_drawn_again() {
    let up = Up::new();
    up.term.feed(b"antes\r\n");
    assert!(!up.term.log_state().unwrap().omitted);
    up.recorder(|r| r.limit(8, 1 << 30));
    up.term.feed(b"\x1b[?25lmucho mas de lo que cabe\r\n");
    up.term.feed(b"\x1b[31mla ultima l\xc3");
    until("the notice", || up.told());
    assert!(up.term.log_state().unwrap().omitted);
    // It has caught up.
    until("room", || up.recorder(|r| r.behind(false).is_some()));
    up.recorder(|r| r.limit(1 << 20, 1 << 30));
    up.term.feed(b"\xadnea\r\nsigue\r\n");
    up.close();
    let s = seen(&up.logs, &up.term, &up.id);
    assert_eq!(s.live[2], "la ultima línea");
    assert_eq!(s.played, s.live);
    let markers = markers(&up.logs.read(&up.id).unwrap());
    assert!(!markers.is_empty() && markers.iter().all(|m| m == Mark::Omitted.label()));
    // Drawn, not said again: its text goes by lines.
    assert_eq!(s.text, ["antes", "nea", "sigue"]);
    assert_eq!(s.entry.stopped, None, "it went on");
}

/// A long read goes into the terminal by pieces, and into the recording with
/// it: all of it or, when some does not fit, what draws the same screen.
#[test]
fn a_long_read_leaves_the_recording_as_the_terminal() {
    let long: String = (0..10_000).map(|i| format!("línea {i}\r\n")).collect();
    for fits in [true, false] {
        let up = Up::new();
        if !fits {
            up.recorder(|r| r.limit(40 * 1024, 1 << 30));
        }
        up.term.feed(long.as_bytes());
        up.close();
        let s = seen(&up.logs, &up.term, &up.id);
        assert_eq!(s.live[22], "línea 9999");
        assert_eq!(s.played, s.live);
        if fits {
            assert_eq!(s.out, long);
        }
    }
}

/// Once a pause is over, what it hid may still be on screen: that one is
/// not drawn again.
#[test]
fn the_screen_is_not_drawn_again_with_what_a_pause_hid() {
    let up = Up::new();
    up.term.feed(b"\x1b[?1049h\x1b[H\x1b[2Jcabecera");
    assert!(up.term.pause_log(true));
    up.term.feed(b"\x1b[2;1HTOKEN=s3cr3t");
    assert!(up.term.pause_log(false));
    up.term.feed(b"\x1b[3;1Huno");
    up.overflow(b"\x1b[4;1Hmucho mas de lo que cabe");
    up.term.feed(b"\x1b[5;1Hdos");
    up.close();
    let s = seen(&up.logs, &up.term, &up.id);
    assert_eq!(s.live[1], "TOKEN=s3cr3t");
    assert!(!s.out.contains("s3cr3t"), "{:?}", s.out);
    assert!(s.played[..4].iter().all(String::is_empty), "{:?}", s.played);
    assert_eq!(s.played[4], "dos");
}

/// Nor what another session left in the same tab: it may not have been
/// recorded, or its log may be deleted.
#[test]
fn the_screen_is_not_drawn_again_with_what_an_earlier_session_left() {
    let up = Up::new();
    up.term.feed(b"TOKEN=s3cr3t\r\n");
    up.close();
    let next = up.logs.begin(begin(true)).unwrap();
    up.term.attach_log(Arc::clone(&next));
    let up = Up {
        id: next.id(),
        ..up
    };
    up.term.feed(b"uno\r\n");
    up.overflow(b"mucho mas de lo que cabe\r\n");
    up.term.feed(b"dos\r\n");
    up.term.end_log(End::Closed);
    let s = seen(&up.logs, &up.term, &up.id);
    assert_eq!(s.live[0], "TOKEN=s3cr3t");
    assert!(!s.out.contains("s3cr3t"), "{:?}", s.out);
    assert_eq!(s.text, ["uno", "dos"]);
}

/// A pause hides what is on screen, even if part of it did not fit before.
#[test]
fn a_pause_over_omitted_output_shows_nothing_of_it() {
    let up = Up::new();
    up.recorder(|r| r.limit(8, 1 << 30));
    up.term.feed(b"mucho mas de lo que cabe\r\n");
    assert!(up.term.pause_log(true));
    up.term.feed(b"TOKEN=s3cr3t\r\n");
    up.recorder(|r| r.limit(1 << 20, 1 << 30));
    assert!(up.term.pause_log(false));
    up.term.feed(b"dos\r\n");
    up.close();
    let s = seen(&up.logs, &up.term, &up.id);
    assert!(!s.out.contains("s3cr3t"));
    assert_eq!(s.text, ["dos"]);
    assert_eq!(s.played[2], "dos");
}

#[test]
fn a_recording_that_takes_no_more_says_so() {
    let up = Up::new();
    up.term.feed(b"uno\r\n");
    up.recorder(|r| r.limit(1 << 20, 10));
    up.term.feed(b"no cabe entero\r\n");
    until("the notice", || up.told());
    let full = Some(Stopped {
        stop: Stop::Full,
        why: None,
    });
    let state = up.term.log_state().unwrap();
    assert!(state.recording && state.stopped == full);
    assert_eq!(
        up.logs.entry(&up.id).unwrap().stopped,
        full,
        "as it goes on"
    );
    // Nothing more goes in, and nothing says that it does.
    assert!(!up.term.pause_log(true));
    up.term.log_command("ls");
    up.term.resize(90, 30);
    up.close();
    let rec = up.logs.read(&up.id).unwrap();
    assert!(rec.complete);
    assert_eq!(rec.events.len(), 2, "{:?}", rec.events);
    assert_eq!(markers(&rec), [Mark::Full.label()]);
    let entry = up.logs.entry(&up.id).unwrap();
    assert_eq!((entry.stopped, entry.commands), (full, 0));
}

#[test]
fn a_recording_that_cannot_be_written_says_why_and_keeps_the_rest() {
    let up = Up::new();
    up.term.feed(b"antes\r\n");
    until("the first flush", || {
        up.logs.read(&up.id).is_ok_and(|rec| !rec.events.is_empty())
    });
    up.session().break_writing();
    up.term.feed(b"despues\r\n");
    until("the notice", || up.told());
    let failed = Some(Stopped {
        stop: Stop::Failed,
        why: Some("no space left".into()),
    });
    assert_eq!(up.term.log_state().unwrap().stopped, failed);
    // Its entry has it already, if Vaelik is gone before the session.
    let entry = open(up.logs.dir()).entry(&up.id).unwrap();
    assert_eq!((entry.end, entry.stopped), (End::AppQuit, failed.clone()));
    assert!(!up.term.pause_log(true));
    up.term.log_command("ls");
    up.close();
    assert!(up.term.log_state().is_none());
    // It ended as the session did, and it is known to be short.
    let entry = up.logs.entry(&up.id).unwrap();
    assert_eq!((entry.end, entry.commands), (End::Closed, 0));
    assert_eq!(entry.stopped, failed);
    let s = seen(&up.logs, &up.term, &up.id);
    assert_eq!(s.text, ["antes"]);
    let again = open(up.logs.dir());
    assert_eq!(again.entry(&up.id).unwrap().stopped, failed);
}

#[test]
fn a_recording_that_cannot_begin_says_why() {
    let up = Up::new();
    up.close();
    // Its entry can be made: it is what tells.
    let session = up
        .logs
        .begin_unrecorded(begin(true), "no space left".into())
        .unwrap();
    up.term.attach_log(Arc::clone(&session));
    let state = up.term.log_state().unwrap();
    let stopped = Some(Stopped {
        stop: Stop::NotStarted,
        why: Some("no space left".into()),
    });
    assert!(!state.recording && state.stopped == stopped);
    up.term.end_log(End::Closed);
    let entry = up.logs.entry(&session.id()).unwrap();
    assert!(!entry.recorded && entry.stopped == stopped);

    // Nor even that: the folder is gone.
    fs::remove_dir_all(up.logs.dir()).unwrap();
    let sink = LogSink::new(up.ui.clone(), &up.logs, &up.term, begin(true));
    let send = |e: crate::Event| crate::EventSink::send(&*sink, e);
    send(crate::Event::Started {
        program: "sh".into(),
    });
    let state = up.term.log_state().unwrap();
    assert!(state.id.is_none() && !state.recording);
    assert_eq!(state.stopped.unwrap().stop, Stop::NotStarted);
    send(crate::Event::Closed {
        exit_code: Some(0),
        signal: None,
        failure: None,
    });
    assert!(up.term.log_state().is_none());
    // One that was not to be recorded has nothing to tell.
    let sink = LogSink::new(up.ui.clone(), &up.logs, &up.term, begin(false));
    crate::EventSink::send(
        &*sink,
        crate::Event::Started {
            program: "sh".into(),
        },
    );
    assert!(up.term.log_state().is_none());
}

#[test]
fn deleting_a_session_going_on_stops_its_recording() {
    let up = Up::new();
    up.term.feed(b"antes\r\n");
    assert!(!up.logs.delete(&up.id).unwrap(), "not without saying it");
    assert!(up.logs.stop_and_delete(&up.id).unwrap());
    assert!(up.told());
    assert!(up.logs.list().is_empty());
    let files = || fs::read_dir(up.logs.dir()).unwrap().count();
    assert_eq!(files(), 0);
    let state = up.term.log_state().unwrap();
    assert_eq!(state.id.as_ref(), Some(&up.id));
    assert!(!state.recording && state.stopped.is_none());
    // The session goes on without it, and does not bring it back.
    up.term.feed(b"despues\r\n");
    up.term.log_command("ls");
    assert!(!up.term.pause_log(true));
    up.close();
    assert!(up.logs.list().is_empty());
    assert_eq!(files(), 0);
    assert!(!up.logs.stop_and_delete(&up.id).unwrap(), "already gone");
    // One that is over, as «delete» does.
    let done = up.logs.begin(begin(true)).unwrap();
    done.finish(End::Closed);
    assert!(up.logs.stop_and_delete(&done.id()).unwrap());
    assert_eq!(files(), 0);
    // And one that ends at the same time.
    for _ in 0..40 {
        let ending = up.logs.begin(begin(true)).unwrap();
        let id = ending.id();
        let ends = std::thread::spawn(move || ending.finish(End::Lost));
        assert!(up.logs.stop_and_delete(&id).unwrap());
        assert!(up.logs.list().is_empty());
        ends.join().unwrap();
        assert!(up.logs.list().is_empty());
        assert_eq!(files(), 0);
    }
}
