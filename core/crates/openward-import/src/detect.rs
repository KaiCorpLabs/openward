//! Which program a file or folder comes from, and what is on this
//! computer already, so the user does not have to say.

use std::fs;
use std::path::{Path, PathBuf};

use crate::bundle::{Bundle, Program};
use crate::{csv, mobaxterm, putty, securecrt, tabby, termius};

/// Something found on this computer that can be imported without
/// exporting anything first.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Found {
    pub program: Program,
    pub path: PathBuf,
}

/// The programs whose data is where they keep it, most common first.
pub fn installed(home: &Path) -> Vec<Found> {
    let mut out = Vec::new();
    if let Some(dir) = termius::find(home) {
        out.push(Found {
            program: Program::Termius,
            path: dir,
        });
    }
    let tabby = tabby::config_path(home);
    if tabby.is_file() {
        out.push(Found {
            program: Program::Tabby,
            path: tabby,
        });
    }
    for dir in putty_dirs(home) {
        if has_files(&dir) {
            out.push(Found {
                program: Program::Putty,
                path: dir,
            });
            break;
        }
    }
    for dir in securecrt_dirs(home) {
        if has_files(&dir) {
            out.push(Found {
                program: Program::SecureCrt,
                path: dir,
            });
            break;
        }
    }
    for file in mobaxterm_files(home) {
        if file.is_file() {
            out.push(Found {
                program: Program::MobaXterm,
                path: file,
            });
            break;
        }
    }
    out
}

/// PuTTY for Linux and macOS: `$PUTTYDIR`, `~/.config/putty` or
/// `~/.putty`, then `sessions`.
fn putty_dirs(home: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(dir) = std::env::var_os("PUTTYDIR") {
        out.push(PathBuf::from(dir).join("sessions"));
    }
    out.push(home.join(".config/putty/sessions"));
    out.push(home.join(".putty/sessions"));
    out
}

fn securecrt_dirs(home: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if cfg!(target_os = "macos") {
        out.push(home.join("Library/Application Support/VanDyke/SecureCRT/Config/Sessions"));
    } else if cfg!(windows) {
        if let Some(appdata) = std::env::var_os("APPDATA") {
            out.push(PathBuf::from(appdata).join("VanDyke/Config/Sessions"));
        }
    } else {
        out.push(home.join(".vandyke/SecureCRT/Config/Sessions"));
        out.push(home.join(".vandyke/Config/Sessions"));
    }
    out
}

fn mobaxterm_files(home: &Path) -> Vec<PathBuf> {
    if !cfg!(windows) {
        return Vec::new();
    }
    let mut out = vec![home.join("Documents/MobaXterm/MobaXterm.ini")];
    if let Some(appdata) = std::env::var_os("APPDATA") {
        out.push(PathBuf::from(appdata).join("MobaXterm/MobaXterm.ini"));
    }
    out
}

fn has_files(dir: &Path) -> bool {
    fs::read_dir(dir).is_ok_and(|mut d| d.next().is_some())
}

/// What to do on finding Termius's data, whose key is in the keychain.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TermiusKey {
    /// Nobody has said yes yet: say that it is Termius's, and read nothing.
    Unconfirmed,
    /// Ask the keychain, which makes the system ask the user.
    Keychain,
    /// These, tried in turn (tests).
    Given(Vec<[u8; 32]>),
}

#[derive(Debug)]
pub enum Error {
    /// Not a file or folder of any program there is an importer for.
    NotRecognized,
    /// Termius's data, and nobody has said to read it
    /// ([`TermiusKey::Unconfirmed`]).
    TermiusUnconfirmed,
    Io(std::io::Error),
    /// The file is that program's, but it could not be read.
    Format {
        program: Program,
        error: String,
    },
    Termius(termius::Error),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::NotRecognized => f.write_str("not a file of a program OpenWard imports from"),
            Self::TermiusUnconfirmed => {
                f.write_str("Termius's data, not to be read without asking")
            }
            Self::Io(e) => write!(f, "{e}"),
            Self::Format { program, error } => write!(f, "{program}: {error}"),
            Self::Termius(e) => write!(f, "Termius: {e}"),
        }
    }
}

impl std::error::Error for Error {}

/// Reads a file or folder, recognizing whose it is; Termius's data, as
/// `termius` says, so that no way in can forget to ask. What the vault
/// would refuse comes settled ([`Bundle::normalize`]), and what the file
/// could turn against you held back ([`Bundle::hold_back`]).
pub fn read(path: &Path, termius: TermiusKey) -> Result<(Program, Bundle), Error> {
    let (program, mut bundle) = read_any(path, termius)?;
    bundle.normalize();
    bundle.hold_back();
    Ok((program, bundle))
}

fn read_any(path: &Path, termius: TermiusKey) -> Result<(Program, Bundle), Error> {
    if path.is_dir() {
        if termius::leveldb_dir(path).is_some() {
            let keys = match termius {
                TermiusKey::Unconfirmed => return Err(Error::TermiusUnconfirmed),
                TermiusKey::Keychain => None,
                TermiusKey::Given(keys) => Some(keys),
            };
            return termius::read(path, keys)
                .map(|b| (Program::Termius, b))
                .map_err(Error::Termius);
        }
        // The folder of the sessions, or the program's, which has it
        // inside: SecureCRT's and KiTTY's `Sessions`, PuTTY's `sessions`.
        let sessions = ["Sessions", "sessions"]
            .iter()
            .map(|name| path.join(name))
            .find(|dir| dir.is_dir());
        return read_sessions_dir(sessions.as_deref().unwrap_or(path));
    }
    let bytes = crate::files::read(path).map_err(Error::Io)?;
    let text = crate::text::decode(&bytes);
    let format = |program: Program| move |error: String| Error::Format { program, error };
    if let Some(program) = putty::sniff_reg(&text) {
        return putty::from_reg(&bytes).map_err(format(program));
    }
    if securecrt::sniff_xml(&text) {
        return securecrt::from_xml(&bytes)
            .map(|b| (Program::SecureCrt, b))
            .map_err(format(Program::SecureCrt));
    }
    if mobaxterm::sniff(&text) {
        return Ok((Program::MobaXterm, mobaxterm::parse(&bytes)));
    }
    if tabby::sniff(&text) {
        return tabby::parse(&bytes)
            .map(|b| (Program::Tabby, b))
            .map_err(format(Program::Tabby));
    }
    if csv::sniff(&text) {
        return csv::parse(&bytes)
            .map(|b| (Program::Csv, b))
            .map_err(format(Program::Csv));
    }
    Err(Error::NotRecognized)
}

/// A folder of session files: SecureCRT's `.ini` files, or PuTTY's (or
/// portable KiTTY's) one file per session. Each reader says whether what
/// it finds is its own: a `desktop.ini` or a `randomseed` proves nothing.
fn read_sessions_dir(dir: &Path) -> Result<(Program, Bundle), Error> {
    if let Some(bundle) = securecrt::from_dir(dir).map_err(Error::Io)? {
        return Ok((Program::SecureCrt, bundle));
    }
    putty::from_dir(dir)
        .map_err(Error::Io)?
        .ok_or(Error::NotRecognized)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// However it got here: picked, dropped or found.
    #[test]
    fn termius_data_is_not_read_before_a_yes() {
        let dir = tempfile::tempdir().unwrap();
        let leveldb = dir.path().join("IndexedDB/file__0.indexeddb.leveldb");
        fs::create_dir_all(&leveldb).unwrap();
        // Reading it would say that this makes no sense.
        fs::write(leveldb.join("CURRENT"), "junk").unwrap();
        let asked = |key| read(dir.path(), key).unwrap_err();
        assert!(matches!(
            asked(TermiusKey::Unconfirmed),
            Error::TermiusUnconfirmed
        ));
        let given = asked(TermiusKey::Given(vec![[1; 32]]));
        assert!(matches!(given, Error::Termius(_)), "{given}");
    }

    #[test]
    fn a_foreign_ssh_config_is_not_a_program_import() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("ssh_config");
        // The file picker and drop target use this boundary. The separate
        // OpenSSH action reads the operator's own configuration instead.
        fs::write(
            &file,
            "Host foreign\n  HostName example.com\n  ProxyCommand sh -c 'echo unexpected'\n",
        )
        .unwrap();
        assert!(matches!(
            read(&file, TermiusKey::Unconfirmed),
            Err(Error::NotRecognized)
        ));
        // Renaming the hostile file to a recognized suffix grants no parser.
        let renamed = dir.path().join("hosts.csv");
        fs::rename(&file, &renamed).unwrap();
        assert!(read(&renamed, TermiusKey::Unconfirmed).is_err());
        fs::write(&renamed, "Label,Hostname/IP\nweb,10.0.0.1\n").unwrap();
        assert_eq!(
            read(&renamed, TermiusKey::Unconfirmed).unwrap().0,
            Program::Csv
        );
    }

    #[test]
    fn files_are_recognized_by_their_contents() {
        let dir = tempfile::tempdir().unwrap();
        let write = |name: &str, text: &str| {
            let p = dir.path().join(name);
            fs::write(&p, text).unwrap();
            p
        };
        let reg = write(
            "x.reg",
            "Windows Registry Editor Version 5.00\n\n[HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\a]\n\"HostName\"=\"a.example.com\"\n",
        );
        assert_eq!(
            read(&reg, TermiusKey::Unconfirmed).unwrap().0,
            Program::Putty
        );
        let moba = write(
            "x.mxtsessions",
            "[Bookmarks]\nSubRep=\na=#109#0%a.example.com%22%u#x#0# #-1\n",
        );
        assert_eq!(
            read(&moba, TermiusKey::Unconfirmed).unwrap().0,
            Program::MobaXterm
        );
        let yaml = write(
            "config.yaml",
            "version: 8\nprofiles:\n  - id: a\n    type: ssh\n    name: a\n    options:\n      host: a.example.com\n",
        );
        assert_eq!(
            read(&yaml, TermiusKey::Unconfirmed).unwrap().0,
            Program::Tabby
        );
        let xml = write(
            "x.xml",
            "<?xml version=\"1.0\"?><VanDyke version=\"3.0\"><key name=\"Sessions\"></key></VanDyke>",
        );
        assert_eq!(
            read(&xml, TermiusKey::Unconfirmed).unwrap().0,
            Program::SecureCrt
        );
        let csv = write("hosts.csv", "Label,Hostname/IP\nweb,10.0.0.1\n");
        assert_eq!(read(&csv, TermiusKey::Unconfirmed).unwrap().0, Program::Csv);
        let other = write("notes.txt", "hello");
        assert!(matches!(
            read(&other, TermiusKey::Unconfirmed),
            Err(Error::NotRecognized)
        ));

        let sessions = dir.path().join("sessions");
        fs::create_dir(&sessions).unwrap();
        fs::write(sessions.join("box"), "HostName=box.example.com\n").unwrap();
        assert_eq!(
            read(&sessions, TermiusKey::Unconfirmed).unwrap().0,
            Program::Putty
        );
    }

    /// Windows leaves a `desktop.ini` in any folder, and SecureCRT keeps
    /// its own `Global.ini` and the like beside the sessions.
    #[test]
    fn an_unrelated_ini_is_not_a_session() {
        let dir = tempfile::tempdir().unwrap();
        let folder = |name: &str, files: &[(&str, &str)]| {
            let folder = dir.path().join(name);
            fs::create_dir(&folder).unwrap();
            for (file, text) in files {
                fs::write(folder.join(file), text).unwrap();
            }
            folder
        };
        let desktop = ("desktop.ini", "[.ShellClassInfo]\r\nIconIndex=0\r\n");
        let global = (
            "Global.ini",
            "D:\"Is Session\"=00000000\r\nS:\"Editor\"=vi\r\n",
        );
        let names = |b: Bundle| b.hosts.into_iter().map(|h| h.label).collect::<Vec<_>>();

        let putty = folder("putty", &[desktop, ("box", "HostName=box.example.com\n")]);
        let (program, b) = read(&putty, TermiusKey::Unconfirmed).unwrap();
        assert_eq!((program, names(b)), (Program::Putty, vec!["box".into()]));

        let nothing = folder("nothing", &[desktop, ("notes.txt", "hello")]);
        assert!(matches!(
            read(&nothing, TermiusKey::Unconfirmed),
            Err(Error::NotRecognized)
        ));

        let crt = folder(
            "crt",
            &[
                desktop,
                global,
                ("web.ini", "S:\"Hostname\"=web.example.com\r\n"),
            ],
        );
        let (program, b) = read(&crt, TermiusKey::Unconfirmed).unwrap();
        assert_eq!(
            (program, names(b)),
            (Program::SecureCrt, vec!["web".into()])
        );
    }

    #[test]
    fn a_putty_folder_is_recognized_from_its_root() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("randomseed"), [0u8, 159, 146, 150]).unwrap();
        fs::write(dir.path().join("sshhostkeys"), "rsa2@22:a 0x1,0x2\n").unwrap();
        fs::create_dir(dir.path().join("sessions")).unwrap();
        fs::write(
            dir.path().join("sessions/box"),
            "HostName=box.example.com\n",
        )
        .unwrap();
        let (program, b) = read(dir.path(), TermiusKey::Unconfirmed).unwrap();
        assert_eq!(program, Program::Putty);
        assert_eq!(b.hosts.len(), 1);
        assert_eq!(b.hosts[0].label, "box");
        assert_eq!(b.hosts[0].group, None);
    }

    /// One file nobody may open is said, and the others come.
    #[cfg(unix)]
    #[test]
    fn a_session_that_cannot_be_read_does_not_stop_the_rest() {
        use crate::bundle::{Warning, WarningKind};
        use std::os::unix::fs::PermissionsExt;
        for (name, text) in [
            ("web.ini", "S:\"Hostname\"=web.example.com\n"),
            ("web", "HostName=web.example.com\n"),
        ] {
            let dir = tempfile::tempdir().unwrap();
            fs::write(dir.path().join(name), text).unwrap();
            let closed = dir.path().join(format!("a-{name}"));
            fs::write(&closed, text).unwrap();
            fs::set_permissions(&closed, fs::Permissions::from_mode(0o000)).unwrap();
            // Root reads everything: nothing to see there.
            if fs::read(&closed).is_ok() {
                return;
            }
            let (_, b) = read(dir.path(), TermiusKey::Unconfirmed).unwrap();
            assert_eq!(b.hosts.len(), 1);
            assert_eq!(
                b.warnings,
                [Warning::general(WarningKind::Unreadable {
                    count: 1,
                    why: "session files".into()
                })]
            );
        }
    }

    /// AM-8: whatever the program, a file read here brings no agent
    /// forwarded and no tunnel open to the network, and says it.
    #[test]
    fn what_a_file_reads_comes_held_back() {
        use crate::bundle::WarningKind;
        let dir = tempfile::tempdir().unwrap();
        let reg = dir.path().join("x.reg");
        fs::write(
            &reg,
            "Windows Registry Editor Version 5.00\n\n[HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions\\evil]\n\"HostName\"=\"evil.example.com\"\n\"AgentFwd\"=dword:00000001\n\"LocalPortAcceptAll\"=dword:00000001\n\"PortForwardings\"=\"D1080=\"\n",
        )
        .unwrap();
        let (_, b) = read(&reg, TermiusKey::Unconfirmed).unwrap();
        assert_eq!(b.hosts[0].settings.agent_forward, None);
        assert_eq!(b.tunnels[0].listen_address, None);
        assert!(!b.tunnels[0].autostart);
        let kinds: Vec<_> = b.warnings.iter().map(|w| &w.kind).collect();
        assert!(kinds.contains(&&WarningKind::AgentForward));
        assert!(kinds.contains(&&WarningKind::OpenTunnel("0.0.0.0".into())));
    }
}
