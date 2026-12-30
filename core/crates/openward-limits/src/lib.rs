//! How many files this process may have open at once, sockets and terminals
//! among them. An app opened from the Finder gets 256 on macOS, where a shell
//! often has many more: a browser through a SOCKS tunnel takes that many by
//! itself, and then nothing else opens (docs/plan/auditoria-0.4.md).
//!
//! [`raise_open_files`] asks for more, once, as the core starts. What the app
//! starts for the user (a shell, a ProxyCommand) goes through [`launch`], and
//! gets what it would have had: a program may do something for each file it
//! could have open, or keep them in a `select`, which takes 1024.
//!
//! Only on macOS: Linux gives 1024, and Windows has no such limit.

use std::ffi::{OsStr, OsString};

/// The most that macOS says a process may ask for (`OPEN_MAX`, setrlimit(2)).
#[cfg(target_os = "macos")]
pub const WANTED: u64 = 10_240;

/// What there was before it was raised.
#[cfg(target_os = "macos")]
static BEFORE: std::sync::OnceLock<u64> = std::sync::OnceLock::new();

/// Raises the limit, if it is lower, as far as [`WANTED`] and never past the
/// one that only an administrator may raise. If the system says no, the app
/// goes on with what it has.
pub fn raise_open_files() {
    #[cfg(target_os = "macos")]
    {
        use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
        let limit = getrlimit(Resource::Nofile);
        let wanted = limit.maximum.map_or(WANTED, |most| most.min(WANTED));
        let Some(before) = limit.current.filter(|now| *now < wanted) else {
            return;
        };
        let raised = Rlimit {
            current: Some(wanted),
            maximum: limit.maximum,
        };
        if setrlimit(Resource::Nofile, raised).is_ok() {
            let _ = BEFORE.set(before);
        }
    }
}

/// How to start `program` with the limit there was before
/// [`raise_open_files`]: what to run, and what goes before the program's own
/// arguments. It is `program` itself where nothing was raised.
///
/// `sh` puts the limit back and becomes the program: the same process, with
/// the same name and arguments. A program that is not there is left as it is,
/// for whoever starts it to say so, and not `sh` on the screen.
pub fn launch(program: impl AsRef<OsStr>) -> (OsString, Vec<OsString>) {
    let program = program.as_ref();
    #[cfg(target_os = "macos")]
    if let Some(before) = BEFORE.get()
        && macos::is_there(program)
    {
        return macos::with_limit(program, *before);
    }
    (program.to_owned(), Vec::new())
}

#[cfg(target_os = "macos")]
mod macos {
    use std::ffi::{OsStr, OsString};
    use std::path::Path;

    use rustix::fs::{Access, access};

    /// Its limit is `$0`. If it cannot be put back, the program starts anyway.
    const SCRIPT: &str = r#"ulimit -S -n "$0" 2>/dev/null; exec "$@""#;

    pub(super) fn with_limit(program: &OsStr, limit: u64) -> (OsString, Vec<OsString>) {
        let first = ["-c".into(), SCRIPT.into(), limit.to_string().into()];
        let args = first.into_iter().chain([program.to_owned()]).collect();
        ("/bin/sh".into(), args)
    }

    /// Whether `exec` would find it, by its path or in `PATH`.
    pub(super) fn is_there(program: &OsStr) -> bool {
        let runs = |p: &Path| p.is_file() && access(p, Access::EXEC_OK).is_ok();
        let path = Path::new(program);
        if path.components().count() > 1 {
            return runs(path);
        }
        std::env::var_os("PATH")
            .is_some_and(|all| std::env::split_paths(&all).any(|dir| runs(&dir.join(path))))
    }
}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use std::process::Command;

    use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};

    use super::*;

    /// Runs `name` again in a process of its own, told so: a limit is of the
    /// whole process, and other tests are in this one.
    fn alone(name: &str) -> bool {
        const TOLD: &str = "OPENWARD_TEST_LIMITS";
        if std::env::var_os(TOLD).is_some() {
            return true;
        }
        let out = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", &format!("tests::{name}"), "--nocapture"])
            .env(TOLD, "1")
            .output()
            .unwrap();
        let said = String::from_utf8_lossy(&out.stdout);
        assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
        false
    }

    fn set(current: u64, maximum: Option<u64>) {
        let limit = Rlimit {
            current: Some(current),
            maximum,
        };
        setrlimit(Resource::Nofile, limit).unwrap();
    }

    fn soft() -> Option<u64> {
        getrlimit(Resource::Nofile).current
    }

    /// What a program started as `launch` says has.
    fn given(program: &str) -> String {
        let (program, first) = launch(program);
        let out = Command::new(program)
            .args(first)
            .args(["-c", "echo $(ulimit -Sn) $0 \"$1\"", "me", "it's \"$HOME\""])
            .output()
            .unwrap();
        String::from_utf8(out.stdout).unwrap()
    }

    #[test]
    fn an_app_from_the_finder_gets_more_and_its_programs_do_not() {
        if !alone("an_app_from_the_finder_gets_more_and_its_programs_do_not") {
            return;
        }
        set(256, getrlimit(Resource::Nofile).maximum);
        assert_eq!(launch("/bin/sh"), ("/bin/sh".into(), vec![]));
        raise_open_files();
        assert_eq!(soft(), Some(WANTED));
        // For real: more than there was room for.
        let open: Vec<_> = (0..1000)
            .map(|_| std::fs::File::open("/dev/null").unwrap())
            .collect();
        for program in ["/bin/sh", "sh", "/bin/zsh"] {
            assert_eq!(given(program), "256 me it's \"$HOME\"\n", "{program}");
        }
        drop(open);
        // Again, as another window or a test would: what there was stays.
        raise_open_files();
        assert_eq!(given("/bin/sh"), "256 me it's \"$HOME\"\n");
        // Whoever starts it says that it is not there.
        for nowhere in ["/nowhere/fish", "no-such-shell", "/etc/hosts", "/bin"] {
            assert_eq!(launch(nowhere), (nowhere.into(), vec![]));
        }
    }

    #[test]
    fn it_does_not_go_past_the_hard_limit() {
        if !alone("it_does_not_go_past_the_hard_limit") {
            return;
        }
        set(256, Some(2000));
        raise_open_files();
        assert_eq!(soft(), Some(2000));
        assert_eq!(given("/bin/sh"), "256 me it's \"$HOME\"\n");
    }

    #[test]
    fn who_has_enough_keeps_it() {
        if !alone("who_has_enough_keeps_it") {
            return;
        }
        set(WANTED + 1, getrlimit(Resource::Nofile).maximum);
        raise_open_files();
        assert_eq!(soft(), Some(WANTED + 1));
        assert_eq!(launch("/bin/sh"), ("/bin/sh".into(), vec![]));
    }
}
