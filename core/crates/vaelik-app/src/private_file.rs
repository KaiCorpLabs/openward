//! Files that hold a private key: only their owner can open them from the
//! moment they exist, and they last through a power cut once written.

use std::fs;
use std::io::{self, Write as _};
use std::path::{Path, PathBuf};

/// Who can open a file.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum For {
    /// Its owner: a private key.
    Me,
    /// Anyone may read it: a public half.
    Anyone,
}

/// What [`replace`] writes first, beside the file.
const HALF: &str = ".vk-new";
/// What a cut may have left there, now or in 0.4, which is known for one
/// version, 0.5: the next change clears it, and it is never taken for a key.
pub(crate) const HALVES: [&str; 2] = [HALF, ".ow-new"];

/// Makes `path` with `bytes` in it, never over a file that is there. False
/// if it is [`For::Me`] and the volume would not have it so (a USB stick
/// has no permissions): it is written all the same, and to be said.
pub(crate) fn create(path: &Path, bytes: &[u8], who: For) -> io::Result<bool> {
    let mut o = fs::OpenOptions::new();
    o.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        o.mode(if who == For::Me { 0o600 } else { 0o644 });
    }
    let mut file = o.open(path)?;
    // Before the secret is in it.
    let private = who == For::Anyone || only_mine(path);
    let written = file.write_all(bytes).and_then(|()| file.sync_all());
    drop(file);
    if let Err(e) = written {
        let _ = fs::remove_file(path);
        return Err(e);
    }
    #[cfg(test)]
    synced::note(path);
    Ok(private)
}

/// Puts `bytes` in `path`, over what it had: whole or not at all. As
/// [`create`], whether only its owner can open it.
pub(crate) fn replace(path: &Path, bytes: &[u8]) -> io::Result<bool> {
    let beside = |half: &str| {
        let mut name = path.as_os_str().to_owned();
        name.push(half);
        PathBuf::from(name)
    };
    for left in HALVES {
        let _ = fs::remove_file(beside(left));
    }
    let half = beside(HALF);
    let private = create(&half, bytes, For::Me)?;
    if let Err(e) = fs::rename(&half, path) {
        let _ = fs::remove_file(&half);
        return Err(e);
    }
    if let Some(dir) = path.parent() {
        sync_dir(dir);
    }
    Ok(private)
}

/// `dir`, made if it is not there: only for its owner.
pub(crate) fn create_dir(dir: &Path) -> io::Result<()> {
    if dir.is_dir() {
        return Ok(());
    }
    let mut b = fs::DirBuilder::new();
    b.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        b.mode(0o700);
    }
    b.create(dir)
}

/// Makes a new name in `dir` last through a power cut, where the system
/// lets a folder be synced.
pub(crate) fn sync_dir(dir: &Path) {
    #[cfg(unix)]
    if let Ok(d) = fs::File::open(dir) {
        let _ = d.sync_all();
    }
    #[cfg(test)]
    synced::note(dir);
    #[cfg(not(unix))]
    let _ = dir;
}

/// The mode asked for is what the volume kept: FAT and some shares give
/// every file the same one.
#[cfg(unix)]
fn only_mine(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    fs::metadata(path).is_ok_and(|m| m.permissions().mode() & 0o077 == 0)
}

/// Takes away what the file inherits from its folder and leaves its owner,
/// the system and the administrators, as `ssh-keygen` does here: `ssh`
/// refuses a key that others can read. False if Windows would not.
#[cfg(windows)]
fn only_mine(path: &Path) -> bool {
    let Some(me) = windows_user() else {
        return false;
    };
    system_tool("icacls.exe")
        .arg(path)
        .args(["/inheritance:r", "/grant:r"])
        .arg(format!("*{me}:F"))
        // Local System and Administrators, by what they are called in
        // every language.
        .args(["*S-1-5-18:F", "*S-1-5-32-544:F"])
        .output()
        .is_ok_and(|o| o.status.success())
}

#[cfg(not(any(unix, windows)))]
fn only_mine(_: &Path) -> bool {
    false
}

/// A program of Windows' own, from its folder and not from the `PATH`,
/// without a console window.
#[cfg(windows)]
fn system_tool(name: &str) -> std::process::Command {
    use std::os::windows::process::CommandExt as _;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let root = std::env::var_os("SystemRoot").unwrap_or_else(|| r"C:\Windows".into());
    let mut c = std::process::Command::new(PathBuf::from(root).join("System32").join(name));
    c.creation_flags(CREATE_NO_WINDOW);
    c
}

/// The user's security identifier (`S-1-5-21-…`), which no other user of
/// the same name has.
#[cfg(windows)]
fn windows_user() -> Option<&'static str> {
    static SID: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();
    SID.get_or_init(|| {
        let out = system_tool("whoami.exe")
            .args(["/user", "/fo", "csv", "/nh"])
            .output()
            .ok()?;
        sid(&String::from_utf8_lossy(&out.stdout))
    })
    .as_deref()
}

/// The identifier in `"machine\user","S-1-5-21-…"`.
#[cfg(any(windows, test))]
fn sid(line: &str) -> Option<String> {
    let last = line.trim().rsplit(',').next()?.trim_matches('"');
    let ok = last.starts_with("S-1-") && last[1..].bytes().all(|b| b.is_ascii_digit() || b == b'-');
    ok.then(|| last.to_owned())
}

/// What was synced to disk, in order, on this thread: a test cannot cut
/// the power.
#[cfg(test)]
pub(crate) mod synced {
    use std::cell::RefCell;
    use std::path::{Path, PathBuf};

    thread_local! {
        static SYNCED: RefCell<Vec<PathBuf>> = const { RefCell::new(Vec::new()) };
    }

    pub(super) fn note(path: &Path) {
        SYNCED.with_borrow_mut(|s| s.push(path.to_owned()));
    }

    pub(crate) fn take() -> Vec<PathBuf> {
        SYNCED.take()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_private_file_is_made_once_and_replaced_whole() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("key");
        assert!(create(&path, b"one", For::Me).unwrap());
        assert_eq!(
            create(&path, b"two", For::Me).unwrap_err().kind(),
            io::ErrorKind::AlreadyExists
        );
        assert_eq!(fs::read(&path).unwrap(), b"one");
        // One left by a cut does not stand in the way.
        let halves = ["key.vk-new", "key.ow-new"].map(|name| dir.path().join(name));
        for half in &halves {
            fs::write(half, b"half").unwrap();
        }
        assert!(replace(&path, b"two").unwrap());
        assert_eq!(fs::read(&path).unwrap(), b"two");
        assert!(!halves.iter().any(|half| half.exists()));
        // What was there does not lend it its permissions.
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
            assert!(!only_mine(&path));
            assert!(replace(&path, b"three").unwrap());
            let mode = fs::metadata(&path).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
    }

    /// SG-117: on Windows the file does not keep what its folder gives.
    #[cfg(windows)]
    #[test]
    fn a_private_file_inherits_nothing_from_its_folder() {
        let dir = tempfile::tempdir().unwrap();
        // Everyone, for whatever is made inside.
        let shared = system_tool("icacls.exe")
            .arg(dir.path())
            .args(["/grant", "*S-1-1-0:(OI)(CI)F"])
            .output()
            .unwrap();
        assert!(shared.status.success());
        let acl = |path: &Path| {
            let out = system_tool("icacls.exe").arg(path).output().unwrap();
            String::from_utf8_lossy(&out.stdout).into_owned()
        };
        let (open, mine) = (dir.path().join("open"), dir.path().join("mine"));
        create(&open, b"public", For::Anyone).unwrap();
        assert!(acl(&open).contains("(I)"), "{}", acl(&open));
        assert!(create(&mine, b"secret", For::Me).unwrap());
        assert!(!acl(&mine).contains("(I)"), "{}", acl(&mine));
        assert_eq!(fs::read(&mine).unwrap(), b"secret");
        fs::remove_file(&mine).unwrap();
    }

    #[test]
    fn the_user_of_windows_is_read_from_whoami() {
        assert_eq!(
            sid("\"pc\\ana, la de casa\",\"S-1-5-21-1-2-3-1001\"\r\n").as_deref(),
            Some("S-1-5-21-1-2-3-1001")
        );
        for bad in ["", "ERROR: no", "\"pc\\ana\",\"S-1-5-21-1 /grant x\""] {
            assert_eq!(sid(bad), None, "{bad}");
        }
    }
}
