//! SFTP for OpenWard (plan v0.2, B4): browsing and changing files on a
//! server ([`Remote`]) and on this machine ([`local`]) with one model of a
//! listing ([`Entry`]), and a transfer queue ([`Transfers`]) that writes to
//! a `.part` name first, resumes from the offset it reached and checks the
//! size at the end.
//!
//! It drives `russh-sftp`'s raw session itself rather than its file API: it
//! decides how much is in flight from the speed it measures (a fixed number
//! of requests is too little far away and times out on servers with a small
//! window, like Dropbear), and it keeps what listings say of owners. The
//! channel comes from `openward-ssh` (`Session::sftp`).

use std::time::{SystemTime, UNIX_EPOCH};

pub mod entry;
pub mod local;
pub mod remote;
pub mod transfer;

#[cfg(test)]
mod fake;
mod flight;
mod modes;
mod open;
mod pipe;
mod raw;
mod transfer_local;
mod tree;
mod work;

pub use entry::{Entry, Kind};
pub use remote::{Batch, Remote};
pub use transfer::{
    Changes, Conflict, Direction, JobState, JobView, Link, Note, OnConflict, Opener, Request,
    Source, Transfers, Wait, Watch, conflicts,
};
pub use work::Work;

/// What went wrong, as the UI words it.
#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum Error {
    #[error("{0}: not found")]
    NotFound(String),
    #[error("{0}: permission denied")]
    Denied(String),
    #[error("{0}: already exists")]
    Exists(String),
    /// The connection is gone (or never answered): try again once it is back.
    #[error("the connection was lost")]
    Lost,
    /// What was asked for is of another server than the one the connection is
    /// with now, or of another person's on it. Nothing was done.
    #[error("the connection is now to another server, or as another user")]
    Elsewhere,
    /// The file changed while it was being copied.
    #[error("{0}: changed while being copied")]
    Changed(String),
    /// A link to nothing.
    #[error("{0}: a link that leads nowhere")]
    Broken(String),
    /// A link that leads out of the folder being copied, or of the one
    /// copied into: never followed (SF-5).
    #[error("{0}: a link that leads outside the folder")]
    Outside(String),
    /// A link to a folder inside a folder being copied: not followed, as it
    /// could go round for ever or copy the same twice.
    #[error("{0}: a link to a folder, which is not followed")]
    FolderLink(String),
    /// A device, a socket or a pipe where a file was expected.
    #[error("{0}: not a regular file")]
    Special(String),
    /// A name the system it would be written on does not take.
    #[error("{0}: not a valid name there")]
    BadName(String),
    /// No room on this machine's disk. Of a server's, it says no reason.
    #[error("{0}: the disk is full")]
    Full(String),
    #[error("{0}: the disk is read-only")]
    ReadOnly(String),
    #[error("{0}: the disk quota is used up")]
    Quota(String),
    /// Whoever asked for it stopped it ([`Work::cancel`]). Not an answer: of
    /// what was asked, nothing is known.
    #[error("cancelled")]
    Cancelled,
    #[error("{0}")]
    Other(String),
}

pub type Result<T> = std::result::Result<T, Error>;

impl Error {
    /// From an SFTP error about `path`.
    pub(crate) fn sftp(path: &str, e: russh_sftp::client::error::Error) -> Self {
        use russh_sftp::client::error::Error as E;
        use russh_sftp::protocol::StatusCode as C;
        match e {
            E::Status(s) => match s.status_code {
                C::NoSuchFile => Self::NotFound(path.to_owned()),
                C::PermissionDenied => Self::Denied(path.to_owned()),
                C::NoConnection | C::ConnectionLost => Self::Lost,
                _ if s.error_message.is_empty() => {
                    Self::Other(format!("{path}: {}", s.status_code))
                }
                _ => Self::Other(format!("{path}: {}", s.error_message)),
            },
            // The request never got an answer: the channel or the
            // connection under it is gone.
            E::Timeout | E::IO(_) | E::UnexpectedBehavior(_) => Self::Lost,
            other => Self::Other(format!("{path}: {other}")),
        }
    }

    /// [`sftp`](Self::sftp), of a request that takes `path` as a name to
    /// make or look up: OpenSSH calls one it cannot have (too long) a bad
    /// message.
    pub(crate) fn sftp_name(path: &str, e: russh_sftp::client::error::Error) -> Self {
        use russh_sftp::client::error::Error as E;
        use russh_sftp::protocol::StatusCode as C;
        match e {
            E::Status(s) if s.status_code == C::BadMessage => Self::BadName(path.to_owned()),
            e => Self::sftp(path, e),
        }
    }

    /// Whether it says something of that one file or folder, so that the
    /// rest of what is being copied can go on without it. A lost connection
    /// or a full disk does not, nor does an error the system gives no clear
    /// reason for: trying again may work.
    pub(crate) fn is_of_one(&self) -> bool {
        match self {
            Self::NotFound(_)
            | Self::Denied(_)
            | Self::Broken(_)
            | Self::Outside(_)
            | Self::FolderLink(_)
            | Self::Special(_)
            | Self::BadName(_) => true,
            Self::Exists(_)
            | Self::Lost
            | Self::Elsewhere
            | Self::Changed(_)
            | Self::Full(_)
            | Self::ReadOnly(_)
            | Self::Quota(_)
            | Self::Cancelled
            | Self::Other(_) => false,
        }
    }

    /// The same, said of `path`: of what is being copied, not of the part it
    /// is written under.
    pub(crate) fn of(mut self, path: &str) -> Self {
        match &mut self {
            Self::NotFound(p)
            | Self::Denied(p)
            | Self::Exists(p)
            | Self::Changed(p)
            | Self::Broken(p)
            | Self::Outside(p)
            | Self::FolderLink(p)
            | Self::Special(p)
            | Self::BadName(p)
            | Self::Full(p)
            | Self::ReadOnly(p)
            | Self::Quota(p) => path.clone_into(p),
            Self::Lost | Self::Elsewhere | Self::Cancelled | Self::Other(_) => {}
        }
        self
    }

    /// The same, of something with a name a server gave. A name that is not
    /// text comes with `U+FFFD` in the place of what is not: what is not
    /// found by it is there, under a name that cannot be asked for.
    pub(crate) fn of_listed(self) -> Self {
        match self {
            Self::NotFound(p) | Self::Broken(p) if p.contains(char::REPLACEMENT_CHARACTER) => {
                Self::BadName(p)
            }
            e => e,
        }
    }

    /// From a local file system error about `path`.
    pub(crate) fn local(path: &std::path::Path, e: &std::io::Error) -> Self {
        use std::io::ErrorKind as K;
        let path = path.display().to_string();
        match e.kind() {
            // Not the system's: `cap-std` says it of a path that leads out
            // of the folder it holds.
            K::PermissionDenied if e.raw_os_error().is_none() => Self::Outside(path),
            K::InvalidFilename => Self::BadName(path),
            K::NotFound => Self::NotFound(path),
            K::PermissionDenied => Self::Denied(path),
            K::AlreadyExists => Self::Exists(path),
            K::StorageFull => Self::Full(path),
            K::ReadOnlyFilesystem => Self::ReadOnly(path),
            K::QuotaExceeded => Self::Quota(path),
            _ => Self::Other(format!("{path}: {e}")),
        }
    }
}

/// `dir/name` for SFTP paths, which are always `/`-separated.
pub fn join(dir: &str, name: &str) -> String {
    if dir.is_empty() {
        name.to_owned()
    } else if dir.ends_with('/') {
        format!("{dir}{name}")
    } else {
        format!("{dir}/{name}")
    }
}

/// Whether a server's `name` is one name and not a path. A hostile server
/// could list `../../.zshrc` to have a download write outside its folder.
pub(crate) fn is_name(name: &str) -> bool {
    !name.is_empty() && name != "." && name != ".." && !name.contains(['/', '\0'])
}

/// The most bytes a file system takes in a name, with few exceptions.
pub(crate) const NAME_MAX: usize = 255;

/// A name nobody has, for what is called `name` while it is out of its place.
pub(crate) fn name_aside(name: &str, suffix: &str) -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_nanos());
    let mark = format!(".ow-{nanos:x}.{suffix}");
    if name.len() + mark.len() <= NAME_MAX {
        format!("{name}{mark}")
    } else {
        mark
    }
}

/// Whether two names differ, and only in upper and lower case.
pub(crate) fn differ_in_case(a: &str, b: &str) -> bool {
    a != b && a.to_lowercase() == b.to_lowercase()
}

/// Whether a file here can take `name`; `windows` if here is Windows, where
/// some characters and names mean something else.
pub(crate) fn takes_name(name: &str, windows: bool) -> bool {
    if !windows {
        return is_name(name);
    }
    let stem = name.split('.').next().unwrap_or(name).trim_end();
    let device = ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]
        .iter()
        .any(|d| stem.eq_ignore_ascii_case(d))
        || (stem.len() == 4
            && stem.is_char_boundary(3)
            && ["COM", "LPT"]
                .iter()
                .any(|d| stem[..3].eq_ignore_ascii_case(d))
            && stem[3..].bytes().all(|b| (b'1'..=b'9').contains(&b)));
    is_name(name)
        && !device
        && !name.ends_with([' ', '.'])
        && !name.contains(|c: char| c < ' ' || "<>:\"\\|?*".contains(c))
}

/// The directory a remote path is in (`/` for `/x`).
pub fn parent(path: &str) -> String {
    let trimmed = path.trim_end_matches('/');
    match trimmed.rfind('/') {
        Some(0) => "/".to_owned(),
        Some(i) => trimmed[..i].to_owned(),
        None => ".".to_owned(),
    }
}

/// The last part of a remote path.
pub fn file_name(path: &str) -> &str {
    let trimmed = path.trim_end_matches('/');
    trimmed.rsplit('/').next().unwrap_or(trimmed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remote_paths() {
        assert_eq!(join("/var/www", "app"), "/var/www/app");
        assert_eq!(join("/", "etc"), "/etc");
        assert_eq!(join("", "a"), "a");
        assert_eq!(parent("/var/www/app"), "/var/www");
        assert_eq!(parent("/var/"), "/");
        assert_eq!(parent("/etc"), "/");
        assert_eq!(parent("rel"), ".");
        assert_eq!(file_name("/var/www/app/"), "app");
        assert_eq!(file_name("deploy.sh"), "deploy.sh");
    }

    #[test]
    fn names_from_a_server() {
        assert!(is_name("deploy.sh"));
        assert!(is_name(".zshrc"));
        assert!(is_name("a\\b:c"));
        for bad in ["", ".", "..", "../../.zshrc", "a/b", "/etc", "a\0b"] {
            assert!(!is_name(bad), "{bad:?}");
        }
    }

    #[test]
    fn names_for_what_is_out_of_its_place() {
        let aside = name_aside("notes.txt", "old");
        assert!(aside.starts_with("notes.txt.ow-") && aside.ends_with(".old"));
        let aside = name_aside(&"n".repeat(250), "old");
        assert!(aside.starts_with(".ow-") && aside.ends_with(".old"));
        assert!(differ_in_case("Año.txt", "AÑO.txt"));
        assert!(!differ_in_case("a", "a") && !differ_in_case("a", "b"));
    }

    #[test]
    fn what_is_not_found_by_a_name_that_is_not_text() {
        for lost in [Error::NotFound, Error::Broken] {
            let bad = Error::BadName("/a/caf\u{fffd}".into());
            assert_eq!(lost("/a/caf\u{fffd}".into()).of_listed(), bad);
            assert_eq!(lost("/a/café".into()).of_listed(), lost("/a/café".into()));
        }
        let denied = Error::Denied("/a/caf\u{fffd}".into());
        assert_eq!(denied.clone().of_listed(), denied);
    }

    /// What a disk has against writing on it is said, with the file.
    #[test]
    fn what_a_disk_does_not_take() {
        use std::io::ErrorKind as K;
        let error =
            |kind| Error::local(std::path::Path::new("/mnt/a"), &std::io::Error::from(kind));
        for (kind, said) in [
            (K::StorageFull, Error::Full("/mnt/a".into())),
            (K::ReadOnlyFilesystem, Error::ReadOnly("/mnt/a".into())),
            (K::QuotaExceeded, Error::Quota("/mnt/a".into())),
        ] {
            assert!(!said.is_of_one(), "the rest does not fit either");
            assert_eq!(error(kind), said);
        }
        assert_eq!(error(K::StorageFull).of("/b"), Error::Full("/b".into()));
        assert_eq!(Error::Lost.of("/b"), Error::Lost);
    }

    /// What Windows does not take as a file's name, or takes for something
    /// else: a stream, a drive, a device.
    #[test]
    fn names_windows_does_not_take() {
        for name in [
            "a:b", "c:x", "a\\b", "what?", "a|b", "x.", "x ", "nul", "Aux.txt", "COM1", "lpt9.log",
            "tab\tbed",
        ] {
            assert!(!takes_name(name, true), "{name:?}");
            assert!(takes_name(name, false), "{name:?}");
        }
        for name in [
            "deploy.sh",
            ".env",
            "console",
            "com10",
            "COM",
            "nulo.txt",
            "año ñ.txt",
            "com€",
        ] {
            assert!(takes_name(name, true), "{name:?}");
        }
        for name in ["..", "a/b", ""] {
            assert!(!takes_name(name, true) && !takes_name(name, false));
        }
    }
}
