//! How much memory exporting a recording takes (RG-111). In a binary of its
//! own: the allocator that counts is for all of it.

use std::fs::File;
use std::io::Write;
use std::path::Path;

use flate2::Compression;
use flate2::write::GzEncoder;
use openward_app::logs::cast::Header;
use openward_app::logs::{Config, End, Entry, Logs, Place};
use openward_measure::{Counting, measure, measured};

#[global_allocator]
static ALLOCATOR: Counting = Counting;

const MIB: usize = 1024 * 1024;

fn id(mib: usize) -> String {
    format!("0190f0f0-0000-7000-8000-0000000000{mib:02}")
}

/// The files of a session that ended with `mib` of output, as a vault
/// without encryption has them.
fn write_recording(dir: &Path, mib: usize) {
    let id = id(mib);
    let create = |suffix: &str| File::create(dir.join(format!("{id}.{suffix}"))).unwrap();
    let mut cast = GzEncoder::new(create("cast.gz"), Compression::fast());
    let mut text = GzEncoder::new(create("txt.gz"), Compression::fast());
    let header = Header::new(120, 40, 0, "web-1", "xterm-256color");
    writeln!(cast, "{}", serde_json::to_string(&header).unwrap()).unwrap();
    let (mut n, mut output) = (0_u32, 0);
    while output < mib * MIB {
        let t = f64::from(n) / 1000.0;
        let line = format!("web-1 app[2231]: GET /api/orders/{n} 200 {}ms", n % 97);
        let data = format!("{line}\r\n");
        let event = serde_json::to_string(&(t, "o", &data)).unwrap();
        writeln!(cast, "{event}").unwrap();
        writeln!(text, "{t:.3}\t{line}").unwrap();
        output += data.len();
        n += 1;
    }
    cast.finish().unwrap();
    text.finish().unwrap();
    let entry = Entry {
        id: id.clone(),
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
        commands: 0,
        full_screen: Some(false),
        stopped: None,
        saved: None,
    };
    serde_json::to_writer(create("json"), &entry).unwrap();
}

type Export = fn(&Logs, &str, &Path) -> std::io::Result<()>;

#[test]
fn exporting_a_recording_takes_memory() {
    let dir = tempfile::tempdir().unwrap();
    let out = tempfile::tempdir().unwrap();
    let sizes = [8, 32];
    for mib in sizes {
        write_recording(dir.path(), mib);
    }
    let no_limits = Config {
        record_local: false,
        keep_days: 0,
        max_bytes: 0,
    };
    let logs = Logs::open(dir.path(), no_limits).unwrap();

    let exports: [(&str, Export); 2] = [
        ("export_cast", Logs::export_cast),
        ("export_text", Logs::export_text),
    ];
    for (what, export) in exports {
        let [small, large] = sizes.map(|mib| {
            let to = out.path().join(format!("{what}-{mib}"));
            let (done, stats) = measure(|| export(&logs, &id(mib), &to));
            done.unwrap();
            let what = format!("{what} with {mib} MiB of output, peak bytes");
            measured("RG-111", &what, stats.peak);
            stats.peak
        });
        // Today it grows with the recording, which only says that the
        // measure works. The fix of RG-111 turns this into a fixed bound,
        // the same for both sizes.
        assert!(large > small, "{what}: {small} and {large} bytes");
    }
}
