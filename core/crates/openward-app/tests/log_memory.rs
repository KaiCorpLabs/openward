//! How much memory opening, exporting and copying a recording take
//! (RG-111). In a binary of its own: the allocator that counts is for all of
//! it.

use std::fs::File;
use std::io::Write;
use std::path::Path;
use std::sync::Arc;
use std::time::Instant;

use flate2::Compression;
use flate2::write::GzEncoder;
use openward_app::logs::cast::Header;
use openward_app::logs::{COPY_LIMIT, Config, End, Entry, Logs, Place};
use openward_measure::{Counting, measure, measured};

#[global_allocator]
static ALLOCATOR: Counting = Counting;

const MIB: usize = 1024 * 1024;

/// The most that going through a recording takes, however long it is: what is
/// read at a time, and the gzip window.
const READING: u64 = MIB as u64;
/// And copying: the text, that doubles its room as it grows.
const COPYING: u64 = 2 * COPY_LIMIT as u64 + READING;

fn id(mib: usize) -> String {
    format!("0190f0f0-0000-7000-8000-{mib:012}")
}

fn create(dir: &Path, id: &str, suffix: &str) -> File {
    File::create(dir.join(format!("{id}.{suffix}"))).unwrap()
}

fn write_entry(dir: &Path, id: &str, commands: u32) {
    let entry = Entry {
        id: id.to_owned(),
        place: Place::Local,
        label: "web-1".into(),
        address: "~".into(),
        marking: None,
        system: None,
        started_ms: 0,
        ended_ms: Some(1),
        end: End::Closed,
        tmux: false,
        recorded: true,
        bytes: 0,
        commands,
        full_screen: Some(false),
        stopped: None,
        saved: None,
    };
    serde_json::to_writer(create(dir, id, "json"), &entry).unwrap();
}

fn open(dir: &Path) -> Arc<Logs> {
    let no_limits = Config {
        record_local: false,
        keep_days: 0,
        max_bytes: 0,
    };
    Logs::open(dir, no_limits).unwrap()
}

/// The first line of a recording.
fn header() -> String {
    let header = Header::new(120, 40, 0, "web-1", "xterm-256color");
    serde_json::to_string(&header).unwrap()
}

/// One of its events, on a line of its own.
fn event(t: f64, code: &str, data: &str) -> String {
    serde_json::to_string(&(t, code, data)).unwrap()
}

/// The files of a session that ended with `mib` of output, as a vault
/// without encryption has them: a command that wrote it all, and one that
/// wrote a line.
fn write_recording(dir: &Path, mib: usize) {
    let id = id(mib);
    let mut cast = GzEncoder::new(create(dir, &id, "cast.gz"), Compression::fast());
    let mut text = GzEncoder::new(create(dir, &id, "txt.gz"), Compression::fast());
    writeln!(cast, "{}", header()).unwrap();
    writeln!(cast, "{}", event(0.0, "m", "$ journalctl")).unwrap();
    let (mut n, mut output) = (0_u32, 0);
    while output < mib * MIB {
        let t = f64::from(n) / 1000.0;
        let line = format!("web-1 app[2231]: GET /api/orders/{n} 200 {}ms", n % 97);
        let data = format!("{line}\r\n");
        writeln!(cast, "{}", event(t, "o", &data)).unwrap();
        writeln!(text, "{t:.3}\t{line}").unwrap();
        output += data.len();
        n += 1;
    }
    let t = f64::from(n) / 1000.0;
    writeln!(cast, "{}", event(t, "m", "$ uptime")).unwrap();
    writeln!(cast, "{}", event(t, "o", "up 3 days\r\n")).unwrap();
    writeln!(text, "{t:.3}\tup 3 days").unwrap();
    cast.finish().unwrap();
    text.finish().unwrap();
    write_entry(dir, &id, 2);
}

/// What `work` gives. The most it had at once is noted, and is no more than
/// `limit`.
fn within<T>(limit: u64, what: &str, mib: usize, work: impl FnOnce() -> T) -> T {
    let (value, stats) = measure(work);
    let what = format!("{what} with {mib} MiB of output, peak bytes");
    measured("RG-111", &what, stats.peak);
    assert!(stats.peak <= limit, "{what}: {}", stats.peak);
    value
}

/// The same limits for both sizes. All in one test, so that the recordings
/// are written once.
#[test]
fn a_long_recording_takes_no_more_memory_than_a_short_one() {
    let dir = tempfile::tempdir().unwrap();
    let out = tempfile::tempdir().unwrap();
    // The text of the first is just under what is copied, and that of the
    // second is well over.
    let sizes = [8, 32];
    for mib in sizes {
        write_recording(dir.path(), mib);
    }
    let logs = open(dir.path());

    for mib in sizes {
        let id = id(mib);
        let to = out.path().join(mib.to_string());
        let written = || std::fs::metadata(&to).unwrap().len();

        let done = within(READING, "export_cast", mib, || logs.export_cast(&id, &to));
        done.unwrap();
        assert!(written() > (mib * MIB) as u64);
        let done = within(READING, "export_text", mib, || logs.export_text(&id, &to));
        done.unwrap();
        let text = written();
        let done = within(READING, "export_command", mib, || {
            logs.export_command(&id, 0, &to)
        });
        done.unwrap();
        assert!(written() > text - 100, "all but the last command");

        let copied = within(COPYING, "copy_text", mib, || logs.copy_text(&id));
        let copied = copied.unwrap().map(|text| text.len() as u64);
        assert_eq!(copied, (mib == 8).then_some(text));
        let copied = within(COPYING, "command_text", mib, || logs.command_text(&id, 0));
        assert_eq!(copied.unwrap().is_some(), mib == 8);
        let copied = within(READING, "command_text of one line", mib, || {
            logs.command_text(&id, 1)
        });
        assert_eq!(copied.unwrap().as_deref(), Some("up 3 days\n"));

        // The terminal's own memory does not count here: its history has a
        // limit.
        let player = within(READING, "opening", mib, || logs.player(&id, 1000)).unwrap();
        assert_eq!(player.markers().len(), 2);
        within(READING, "jumping to the end and back", mib, || {
            player.seek(player.duration());
            assert!(player.terminal().screen_text().contains("up 3 days"));
            player.seek(player.duration() / 2.0);
        });
        assert!(!player.terminal().screen_text().contains("up 3 days"));
    }
}

/// A recording of `mib` of the same line, all at once, and another one a
/// second later. Quick to write: a gzip file may be several in a row.
fn write_long(dir: &Path, mib: usize) {
    let id = id(mib);
    let mut file = create(dir, &id, "cast.gz");
    let mut add = |lines: &str, times: usize| {
        let mut part = GzEncoder::new(Vec::new(), Compression::fast());
        part.write_all(lines.as_bytes()).unwrap();
        let part = part.finish().unwrap();
        for _ in 0..times {
            file.write_all(&part).unwrap();
        }
    };
    add(&format!("{}\n", header()), 1);
    let data = "web-1 app[2231]: GET /api/orders 200 12ms\r\n".repeat(100);
    let line = format!("{}\n", event(1.0, "o", &data));
    add(&line.repeat(MIB / data.len() + 1), mib);
    add(&format!("{}\n", event(2.0, "o", "the end\r\n")), 1);
    write_entry(dir, &id, 0);
}

/// The gate of Q5, with the most that a recording keeps. And, to know what a
/// jump back costs, how long it takes to play 100 MiB again.
#[test]
#[ignore = "a gibibyte: in release, by its own step"]
fn a_gibibyte_of_output_opens() {
    let dir = tempfile::tempdir().unwrap();
    write_long(dir.path(), 100);
    write_long(dir.path(), 1024);
    let logs = open(dir.path());

    let player = within(READING, "opening", 1024, || logs.player(&id(1024), 1000));
    assert_eq!(player.unwrap().duration(), 2.0);

    let player = logs.player(&id(100), 1000).unwrap();
    player.seek(2.0);
    assert!(player.terminal().screen_text().contains("the end"));
    let started = Instant::now();
    player.seek(1.5);
    let took = started.elapsed().as_millis();
    assert!(!player.terminal().screen_text().contains("the end"));
    measured("RG-114", "a jump back over 100 MiB, ms", took);
}
