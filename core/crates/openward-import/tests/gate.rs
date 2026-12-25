//! What every importer owes to whoever brings their servers, one test for
//! all of them: a byte order mark hides nothing, two sessions of one name
//! are two hosts, and a file of something else is nobody's session.

use std::fs;
use std::path::{Path, PathBuf};

use openward_import::bundle::{Bundle, Program};
use openward_import::detect::{self, TermiusKey};

/// A session with a SOCKS tunnel, where the format has them.
struct Session {
    /// For the formats that are a folder; the others have them all together.
    folder: &'static str,
    name: &'static str,
    address: &'static str,
    port: u16,
}

const TWINS: [Session; 2] = [
    Session {
        folder: "Dev",
        name: "web",
        address: "a.example.com",
        port: 1111,
    },
    Session {
        folder: "Prod",
        name: "web",
        address: "b.example.com",
        port: 2222,
    },
];

const TWO: [Session; 2] = [
    Session {
        folder: "Prod",
        name: "db",
        address: "db.example.com",
        port: 1111,
    },
    Session {
        folder: "Prod",
        name: "web",
        address: "web.example.com",
        port: 2222,
    },
];

/// How a program writes its sessions: as one file, or as one for each. The
/// first line of each file is one that counts, so that losing it shows.
struct Format {
    name: &'static str,
    folder: bool,
    /// It can have two sessions of one name.
    twins: bool,
    tunnels: bool,
    files: fn(&[Session]) -> Vec<(String, String)>,
}

fn one(name: &str, head: &str, sessions: impl Iterator<Item = String>, tail: &str) -> Files {
    let body: String = sessions.collect();
    vec![(name.to_owned(), format!("{head}{body}{tail}"))]
}

type Files = Vec<(String, String)>;

/// The registry has a name once in each program's tree, and KiTTY copies
/// there what PuTTY has.
fn reg(sessions: &[Session]) -> Files {
    let each = sessions.iter().enumerate().map(|(n, s)| {
        let tree = ["SimonTatham\\PuTTY", "9bis.com\\KiTTY"][n % 2];
        format!(
            "[HKEY_CURRENT_USER\\Software\\{tree}\\Sessions\\{}]\r\n\"HostName\"=\"{}\"\r\n\"PortForwardings\"=\"D{}\"\r\n\r\n",
            s.name, s.address, s.port
        )
    });
    one(
        "sessions.reg",
        "Windows Registry Editor Version 5.00\r\n\r\n",
        each,
        "",
    )
}

fn putty(sessions: &[Session]) -> Files {
    let each = sessions.iter().map(|s| {
        (
            format!("sessions/{}", s.name),
            format!("HostName={}\nPortForwardings=D{}\n", s.address, s.port),
        )
    });
    each.collect()
}

fn kitty(sessions: &[Session]) -> Files {
    let each = sessions.iter().map(|s| {
        (
            format!("Sessions/{}/{}", s.folder, s.name),
            format!(
                "HostName\\{}\\\nPortForwardings\\D{}\\\n",
                s.address, s.port
            ),
        )
    });
    each.collect()
}

fn securecrt(sessions: &[Session]) -> Files {
    let each = sessions.iter().map(|s| {
        (
            format!("Sessions/{}/{}.ini", s.folder, s.name),
            format!(
                "S:\"Hostname\"={}\r\nS:\"Protocol Name\"=SSH2\r\nZ:\"Port Forward Table V2\"=00000001\r\n proxy|{}|1|socks,|0||\r\n",
                s.address, s.port
            ),
        )
    });
    each.collect()
}

fn securecrt_xml(sessions: &[Session]) -> Files {
    let each = sessions.iter().map(|s| {
        format!(
            "<key name=\"{}\"><string name=\"Hostname\">{}</string><array name=\"Port Forward Table V2\"><string>proxy|{}|1|socks,|0||</string></array></key>",
            s.name, s.address, s.port
        )
    });
    one(
        "sessions.xml",
        "<?xml version=\"1.0\"?><VanDyke version=\"3.0\"><key name=\"Sessions\">",
        each,
        "</key></VanDyke>",
    )
}

fn mobaxterm(sessions: &[Session]) -> Files {
    let each = sessions
        .iter()
        .map(|s| format!("{}=#109#0%{}%22%ana%#x#0# #-1\r\n", s.name, s.address));
    one(
        "sessions.mxtsessions",
        "[Bookmarks]\r\nSubRep=\r\nImgNum=42\r\n",
        each,
        "",
    )
}

/// The id is its name here: a profile copied by hand keeps it.
fn tabby(sessions: &[Session]) -> Files {
    let each = sessions.iter().map(|s| {
        format!(
            "  - id: {0}\n    type: ssh\n    name: {0}\n    options:\n      host: {1}\n      forwardedPorts: [{{type: Dynamic, port: {2}}}]\n",
            s.name, s.address, s.port
        )
    });
    one("config.yaml", "profiles:\n", each, "version: 8\n")
}

fn csv(sessions: &[Session]) -> Files {
    let each = sessions
        .iter()
        .map(|s| format!("{},{},22\r\n", s.name, s.address));
    one("hosts.csv", "Label,Hostname/IP,Port\r\n", each, "")
}

const FORMATS: [Format; 8] = [
    Format {
        name: "PuTTY's registry",
        folder: false,
        twins: true,
        tunnels: true,
        files: reg,
    },
    Format {
        name: "PuTTY's folder",
        folder: true,
        // A file for each name.
        twins: false,
        tunnels: true,
        files: putty,
    },
    Format {
        name: "KiTTY's folder",
        folder: true,
        twins: true,
        tunnels: true,
        files: kitty,
    },
    Format {
        name: "SecureCRT's folder",
        folder: true,
        twins: true,
        tunnels: true,
        files: securecrt,
    },
    Format {
        name: "SecureCRT's export",
        folder: false,
        twins: true,
        tunnels: true,
        files: securecrt_xml,
    },
    Format {
        name: "MobaXterm",
        folder: false,
        twins: true,
        tunnels: false,
        files: mobaxterm,
    },
    Format {
        name: "Tabby",
        folder: false,
        twins: true,
        tunnels: true,
        files: tabby,
    },
    Format {
        name: "CSV",
        folder: false,
        twins: true,
        tunnels: false,
        files: csv,
    },
];

impl Format {
    /// Writes them in `dir`, each file's text through `encode`: what to
    /// give the importer.
    fn write(&self, dir: &Path, sessions: &[Session], encode: fn(&str) -> Vec<u8>) -> PathBuf {
        let files = (self.files)(sessions);
        for (name, text) in &files {
            let path = dir.join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, encode(text)).unwrap();
        }
        if self.folder {
            dir.to_owned()
        } else {
            dir.join(&files[0].0)
        }
    }

    fn read(&self, path: &Path) -> (Program, Bundle) {
        detect::read(path, TermiusKey::Unconfirmed).unwrap_or_else(|e| panic!("{}: {e}", self.name))
    }
}

fn plain(text: &str) -> Vec<u8> {
    text.into()
}

fn marked(text: &str) -> Vec<u8> {
    format!("\u{feff}{text}").into()
}

fn utf16(text: &str) -> Vec<u8> {
    let marked = format!("\u{feff}{text}");
    marked.encode_utf16().flat_map(u16::to_le_bytes).collect()
}

#[test]
fn every_importer_reads_a_byte_order_mark() {
    for format in &FORMATS {
        let read = |encode| {
            let dir = tempfile::tempdir().unwrap();
            format.read(&format.write(dir.path(), &TWO, encode))
        };
        let whole = read(plain);
        assert_eq!(whole.1.hosts.len(), 2, "{}", format.name);
        assert_eq!(read(marked), whole, "{}", format.name);
        // Only Windows' own exports are, and whatever somebody saves again
        // from an editor.
        if !format.folder {
            assert_eq!(read(utf16), whole, "{}", format.name);
        }
    }
}

#[test]
fn every_importer_takes_repeated_names() {
    for format in FORMATS.iter().filter(|f| f.twins) {
        let dir = tempfile::tempdir().unwrap();
        let (_, b) = format.read(&format.write(dir.path(), &TWINS, plain));
        let mut hosts: Vec<_> = b
            .hosts
            .iter()
            .map(|h| (h.label.as_str(), h.address.as_str()))
            .collect();
        hosts.sort_unstable();
        let both = [("web", "a.example.com"), ("web", "b.example.com")];
        assert_eq!(hosts, both, "{}", format.name);
        assert_ne!(b.hosts[0].id, b.hosts[1].id, "{}", format.name);

        assert_eq!(
            b.tunnels.len(),
            if format.tunnels { 2 } else { 0 },
            "{}",
            format.name
        );
        for t in &b.tunnels {
            let host = b.hosts.iter().find(|h| h.id == t.host).unwrap();
            let session = TWINS.iter().find(|s| s.port == t.listen_port).unwrap();
            assert_eq!(host.address, session.address, "{}", format.name);
        }
    }
}

#[test]
fn every_folder_importer_ignores_a_foreign_ini() {
    for format in FORMATS.iter().filter(|f| f.folder) {
        let dir = tempfile::tempdir().unwrap();
        let path = format.write(dir.path(), &TWO, plain);
        let alone = format.read(&path);
        assert_eq!(alone.1.hosts.len(), 2, "{}", format.name);
        // Windows leaves one in any folder.
        let foreign = "[.ShellClassInfo]\r\nIconResource=folder.ico,0\r\n";
        let sessions = ["Sessions", "sessions"].map(|name| path.join(name));
        let sessions = sessions.iter().find(|dir| dir.is_dir()).unwrap();
        for folder in [&path, sessions] {
            fs::write(folder.join("desktop.ini"), foreign).unwrap();
        }
        assert_eq!(format.read(&path), alone, "{}", format.name);
    }
}
