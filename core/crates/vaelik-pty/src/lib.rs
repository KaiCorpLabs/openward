//! Local terminal for desktop: a shell on a pseudo-terminal (ConPTY on
//! Windows), with the environment a modern terminal advertises.
//!
//! The reader is handed to the caller, which runs it on its own thread and
//! feeds the terminal engine; writes, resizes and the child's lifetime go
//! through [`Pty`].

use std::io::{Read, Write};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

#[cfg(not(windows))]
use portable_pty::ExitStatus;
use portable_pty::{Child, ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};

/// How long a program that ignores the hang-up has before it is killed.
const GRACE: Duration = Duration::from_secs(1);
/// How many times, 50 ms apart, a killed program is looked for to reap it;
/// after that, [`Pty::exit_code`] does.
const REAP_TRIES: u32 = 100;

/// What to start and how.
#[derive(Clone, Debug, Default)]
pub struct Spawn {
    /// Program to run; `None` for the user's shell ([`default_shell`]).
    pub program: Option<String>,
    pub args: Vec<String>,
    /// Extra environment, on top of the inherited one and the terminal's.
    pub env: Vec<(String, String)>,
    /// Working directory; the home directory if `None`.
    pub cwd: Option<PathBuf>,
    pub cols: u16,
    pub rows: u16,
}

/// The user's login shell: `$SHELL` on Unix, PowerShell on Windows.
pub fn default_shell() -> String {
    if cfg!(windows) {
        "powershell.exe".to_owned()
    } else {
        std::env::var("SHELL").unwrap_or_else(|_| "/bin/sh".to_owned())
    }
}

/// The terminal's own side. On Windows it goes as soon as the program does
/// (see `windows::end_with_the_program`); elsewhere it stays.
type Master = Arc<Mutex<Option<Box<dyn MasterPty + Send>>>>;

type Program = Mutex<Box<dyn Child + Send + Sync>>;

pub struct Pty {
    // Mutexes: callers share a Pty across threads; these are only Send.
    master: Master,
    writer: Mutex<Box<dyn Write + Send>>,
    child: Arc<Program>,
    /// Signals the program without waiting, as the child's own kill does
    /// (on Unix, its process groups are signalled instead).
    #[cfg_attr(unix, allow(dead_code))]
    killer: Mutex<Box<dyn ChildKiller + Send + Sync>>,
}

fn lock<T: ?Sized>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// How the program ended; `None` while it has not.
#[cfg(not(windows))]
fn ended(child: &Program) -> std::io::Result<Option<ExitStatus>> {
    lock(child).try_wait()
}
#[cfg(windows)]
use windows::ended;

fn size(cols: u16, rows: u16) -> PtySize {
    PtySize {
        rows: rows.max(1),
        cols: cols.max(1),
        pixel_width: 0,
        pixel_height: 0,
    }
}

impl Pty {
    /// Starts the program. Returns the PTY and its output stream; reading
    /// it blocks, and it ends (EOF or error) when the program exits.
    pub fn spawn(spawn: &Spawn) -> anyhow::Result<(Self, Box<dyn Read + Send>)> {
        let pair = native_pty_system().openpty(size(spawn.cols, spawn.rows))?;
        let program = spawn.program.clone().unwrap_or_else(default_shell);
        let (program, first) = vaelik_limits::launch(program);
        let mut cmd = CommandBuilder::new(program);
        cmd.args(first);
        if spawn.program.is_none() && !cfg!(windows) {
            cmd.arg("-l"); // a login shell, as terminal apps start it
        }
        cmd.args(&spawn.args);
        cmd.env("TERM", "xterm-256color");
        cmd.env("COLORTERM", "truecolor");
        cmd.env("TERM_PROGRAM", "Vaelik");
        cmd.env("TERM_PROGRAM_VERSION", env!("CARGO_PKG_VERSION"));
        if let Some(lang) = fallback_locale() {
            cmd.env("LANG", lang);
        }
        for (k, v) in &spawn.env {
            cmd.env(k, v);
        }
        match &spawn.cwd {
            Some(dir) => cmd.cwd(dir),
            None => {
                let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" });
                if let Some(home) = home {
                    cmd.cwd(home);
                }
            }
        }
        let child = Arc::new(Mutex::new(pair.slave.spawn_command(cmd)?));
        let killer = lock(&child).clone_killer();
        drop(pair.slave);
        #[cfg(unix)]
        let reader: Box<dyn Read + Send> = Box::new(unix::Output::new(&*pair.master, &child)?);
        #[cfg(not(unix))]
        let reader = pair.master.try_clone_reader()?;
        let writer = pair.master.take_writer()?;
        #[cfg(unix)]
        let writer: Box<dyn Write + Send> =
            Box::new(unix::Input::new(writer, &*pair.master, &child)?);
        let master: Master = Arc::new(Mutex::new(Some(pair.master)));
        #[cfg(windows)]
        windows::end_with_the_program(&child, &master)?;
        Ok((
            Self {
                master,
                writer: Mutex::new(writer),
                child,
                killer: Mutex::new(killer),
            },
            reader,
        ))
    }

    /// Writes all of `bytes`, waiting for the program to read when the
    /// terminal can hold no more: 1 KiB on macOS, some 8 KiB on Linux, and
    /// a program may never read. Not for the UI's thread. It fails once
    /// the program has gone.
    pub fn write(&self, bytes: &[u8]) -> std::io::Result<()> {
        let mut w = lock(&self.writer);
        w.write_all(bytes)?;
        w.flush()
    }

    pub fn resize(&self, cols: u16, rows: u16) -> anyhow::Result<()> {
        match &*lock(&self.master) {
            Some(master) => master.resize(size(cols, rows)),
            // The program has gone: nobody to tell.
            None => Ok(()),
        }
    }

    /// The exit code once the program has finished.
    pub fn exit_code(&self) -> Option<u32> {
        ended(&self.child).ok().flatten().map(|s| s.exit_code())
    }

    /// A full-screen client has taken over input on this PTY.
    #[cfg(unix)]
    pub fn is_raw_input(&self) -> bool {
        use nix::libc::{ECHO, ICANON};
        lock(&self.master)
            .as_ref()
            .and_then(|master| master.get_termios())
            .is_some_and(|mode| mode.local_flags.bits() & (ECHO | ICANON) == 0)
    }

    /// Ends the program without making the caller (the UI) wait: a hang-up
    /// now, as closing a terminal window sends, and from a thread of its
    /// own, a kill if it is still there a moment later. On Unix both go to
    /// the shell's process group and to the one in the foreground (`vim`,
    /// `top`, a pipeline), as the kernel does when a terminal goes away. On
    /// Windows the console closes behind it, with whatever else it held.
    pub fn kill(&self) {
        // Already gone and reaped: its pid may be someone else's now.
        if !matches!(ended(&self.child), Ok(None)) {
            return;
        }
        #[cfg(unix)]
        let groups = {
            let shell = lock(&self.child).process_id();
            let front = lock(&self.master)
                .as_ref()
                .and_then(|master| master.process_group_leader());
            let groups = unix::Groups::new(shell, front);
            groups.signal(nix::sys::signal::Signal::SIGHUP);
            groups
        };
        #[cfg(not(unix))]
        let _ = lock(&self.killer).kill();
        let child = Arc::clone(&self.child);
        let _ = std::thread::Builder::new()
            .name("vaelik-pty-kill".into())
            .spawn(move || {
                std::thread::sleep(GRACE);
                let running = || matches!(ended(&child), Ok(None));
                if !running() {
                    return;
                }
                #[cfg(unix)]
                groups.signal(nix::sys::signal::Signal::SIGKILL);
                #[cfg(not(unix))]
                let _ = lock(&child).kill();
                // Reaped without holding the lock while it waits: on macOS
                // a shell on its way out waits for its last output to be
                // read, and the reader needs the lock to see it go.
                for _ in 0..REAP_TRIES {
                    if !running() {
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(50));
                }
            });
    }
}

impl Drop for Pty {
    fn drop(&mut self) {
        self.kill();
    }
}

/// `LANG` for a program started without one: the system's language with
/// UTF-8 (macOS keeps it in `AppleLocale`, not in the environment), when
/// that locale exists; else one that always does.
/// Apps started from Finder or a launcher often have no locale.
pub fn fallback_locale() -> Option<String> {
    let missing = !cfg!(windows)
        && ["LANG", "LC_ALL", "LC_CTYPE"]
            .iter()
            .all(|v| std::env::var_os(v).is_none());
    missing.then(system_locale)
}

fn system_locale() -> String {
    static LOCALE: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    LOCALE
        .get_or_init(|| {
            if cfg!(target_os = "macos") {
                let asked = std::process::Command::new("/usr/bin/defaults")
                    .args(["read", "-g", "AppleLocale"])
                    .output()
                    .ok()
                    .filter(|o| o.status.success())
                    .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned());
                // `es_ES@rg=eszzzz`: the region settings go.
                let name = asked
                    .as_deref()
                    .and_then(|l| l.split('@').next())
                    .map(|l| format!("{l}.UTF-8"));
                match name {
                    Some(n) if std::path::Path::new("/usr/share/locale").join(&n).is_dir() => n,
                    _ => "en_US.UTF-8".to_owned(),
                }
            } else {
                // In every glibc since 2.35 and in musl.
                "C.UTF-8".to_owned()
            }
        })
        .clone()
}

#[cfg(unix)]
mod unix {
    use std::io::{self, Read, Write};
    use std::os::fd::{AsFd, BorrowedFd, OwnedFd};
    use std::sync::{Arc, Mutex};

    use nix::fcntl::{FcntlArg, OFlag, fcntl};
    use nix::poll::{PollFd, PollFlags, PollTimeout, poll};
    use nix::sys::signal::{Signal, killpg};
    use nix::unistd::Pid;
    use portable_pty::{Child, MasterPty};

    use super::lock;

    /// How often a quiet terminal, or one whose program reads nothing,
    /// checks that its shell is still there.
    const CHECK_MS: u16 = 250;

    /// A descriptor of our own for the terminal.
    fn duplicate(master: &dyn MasterPty) -> io::Result<OwnedFd> {
        let fd = master
            .as_raw_fd()
            .ok_or_else(|| io::Error::other("no descriptor for the terminal"))?;
        // SAFETY: `master` owns `fd` and outlives this borrow, which only
        // lasts for the `dup` that gives us a descriptor of our own.
        #[allow(unsafe_code)]
        let borrowed = unsafe { BorrowedFd::borrow_raw(fd) };
        borrowed.try_clone_to_owned()
    }

    /// The terminal's output. It ends when the program has exited, even if
    /// something it left behind (`nohup job &`) still holds the terminal
    /// and no end of file would ever come.
    pub(super) struct Output {
        file: std::fs::File,
        child: Arc<Mutex<Box<dyn Child + Send + Sync>>>,
    }

    impl Output {
        pub(super) fn new(
            master: &dyn MasterPty,
            child: &Arc<Mutex<Box<dyn Child + Send + Sync>>>,
        ) -> io::Result<Self> {
            Ok(Self {
                file: std::fs::File::from(duplicate(master)?),
                child: Arc::clone(child),
            })
        }
    }

    impl Read for Output {
        fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
            loop {
                let mut fds = [PollFd::new(self.file.as_fd(), PollFlags::POLLIN)];
                match poll(&mut fds, PollTimeout::from(CHECK_MS)) {
                    // Output, or the terminal hung up: the read says which.
                    Ok(n) if n > 0 => match self.file.read(buf) {
                        // Never waits (see `Input`): nothing there after all.
                        Err(e) if e.kind() == io::ErrorKind::WouldBlock => {}
                        read => return read,
                    },
                    Ok(_) => {
                        if !matches!(lock(&self.child).try_wait(), Ok(None)) {
                            return Ok(0);
                        }
                    }
                    Err(nix::errno::Errno::EINTR) => {}
                    Err(e) => return Err(e.into()),
                }
            }
        }
    }

    /// The program's input. A plain write waits for as long as the program
    /// does not read, on Linux even after it has gone: this one waits a
    /// moment at a time, and gives up when the program is no longer there.
    pub(super) struct Input {
        writer: Box<dyn Write + Send>,
        fd: OwnedFd,
        child: Arc<Mutex<Box<dyn Child + Send + Sync>>>,
    }

    impl Input {
        /// The terminal stops waiting for every descriptor of this side,
        /// the reader's too: they share its flags. That includes the end
        /// of file `writer` sends when it is dropped.
        pub(super) fn new(
            writer: Box<dyn Write + Send>,
            master: &dyn MasterPty,
            child: &Arc<Mutex<Box<dyn Child + Send + Sync>>>,
        ) -> io::Result<Self> {
            let fd = duplicate(master)?;
            let flags = OFlag::from_bits_retain(fcntl(&fd, FcntlArg::F_GETFL)?);
            fcntl(&fd, FcntlArg::F_SETFL(flags | OFlag::O_NONBLOCK))?;
            Ok(Self {
                writer,
                fd,
                child: Arc::clone(child),
            })
        }
    }

    impl Write for Input {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            loop {
                match self.writer.write(buf) {
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {}
                    done => return done,
                }
                let mut fds = [PollFd::new(self.fd.as_fd(), PollFlags::POLLOUT)];
                match poll(&mut fds, PollTimeout::from(CHECK_MS)) {
                    Ok(_) | Err(nix::errno::Errno::EINTR) => {}
                    Err(e) => return Err(e.into()),
                }
                if !matches!(lock(&self.child).try_wait(), Ok(None)) {
                    return Err(io::ErrorKind::BrokenPipe.into());
                }
            }
        }

        fn flush(&mut self) -> io::Result<()> {
            self.writer.flush()
        }
    }

    /// The process groups to signal: the shell's (it leads its session)
    /// and the foreground one, when it is another.
    pub(super) struct Groups(Vec<Pid>);

    impl Groups {
        pub(super) fn new(shell: Option<u32>, front: Option<i32>) -> Self {
            let mut groups: Vec<Pid> = shell
                .and_then(|p| i32::try_from(p).ok())
                .into_iter()
                .chain(front)
                .filter(|&g| g > 1)
                .map(Pid::from_raw)
                .collect();
            groups.dedup();
            Self(groups)
        }

        pub(super) fn signal(&self, signal: Signal) {
            for &g in &self.0 {
                let _ = killpg(g, signal);
            }
        }
    }
}

#[cfg(windows)]
mod windows {
    use std::io;
    use std::os::windows::io::{AsHandle, AsRawHandle, BorrowedHandle};
    use std::sync::Arc;

    use portable_pty::{Child, ExitStatus};
    use windows_sys::Win32::Foundation::{WAIT_OBJECT_0, WAIT_TIMEOUT};
    use windows_sys::Win32::System::Threading::{INFINITE, WaitForSingleObject};

    use super::{Master, Program, lock};

    /// The program's own handle.
    fn handle(child: &(dyn Child + Send + Sync)) -> io::Result<BorrowedHandle<'_>> {
        let handle = child
            .as_raw_handle()
            .ok_or_else(|| io::Error::other("no handle for the program"))?;
        // SAFETY: `child` owns `handle`, and keeps it open for as long as it
        // is borrowed here.
        #[allow(unsafe_code)]
        let borrowed = unsafe { BorrowedHandle::borrow_raw(handle) };
        Ok(borrowed)
    }

    /// Waits up to `millis` for the program to end; whether it did.
    fn wait(program: BorrowedHandle<'_>, millis: u32) -> io::Result<bool> {
        // SAFETY: `program` is an open handle for as long as this waits.
        #[allow(unsafe_code)]
        let waited = unsafe { WaitForSingleObject(program.as_raw_handle(), millis) };
        match waited {
            WAIT_OBJECT_0 => Ok(true),
            WAIT_TIMEOUT => Ok(false),
            _ => Err(io::Error::last_os_error()),
        }
    }

    /// How the program ended; `None` while it has not, or when that cannot
    /// be told. Its exit code alone does not tell: it can be read before the
    /// program ends (up to 72 ms before, with PowerShell), and 259 is also
    /// what a program that goes on has.
    pub(super) fn ended(child: &Program) -> io::Result<Option<ExitStatus>> {
        let mut child = lock(child);
        if !matches!(handle(child.as_ref()).and_then(|h| wait(h, 0)), Ok(true)) {
            return Ok(None);
        }
        // It has: this does not wait.
        child.wait().map(Some)
    }

    /// Closes the console once the program has gone, and the output ends
    /// with it: ConPTY keeps it open for as long as somebody holds the
    /// console, whether or not there is a program in it (measured on
    /// Windows Server 2022 and 2025). What the program wrote before it left
    /// still comes out.
    ///
    /// It waits for the process itself, not for its exit code (see
    /// [`ended`]): closing the console in between kills the program and
    /// changes the code, to `0xC000013A`.
    ///
    /// A thread of its own: up to Windows 11 23H2 closing waits for the
    /// output to be read, which is the reader's work, and must not hold the
    /// lock that a new size waits for.
    pub(super) fn end_with_the_program(child: &Program, master: &Master) -> io::Result<()> {
        let program = handle(lock(child).as_ref())?.try_clone_to_owned()?;
        let master = Arc::clone(master);
        std::thread::Builder::new()
            .name("vaelik-pty-end".into())
            .spawn(move || {
                if !matches!(wait(program.as_handle(), INFINITE), Ok(true)) {
                    return;
                }
                let console = lock(&master).take();
                drop(console);
            })?;
        Ok(())
    }
}

#[cfg(all(test, windows))]
mod windows_tests {
    use super::*;
    use std::sync::mpsc::{Receiver, channel};
    use std::time::Instant;

    /// How long to wait for what has to come. Only a hang spends it: in CI,
    /// PowerShell has once taken more than 30 s to start.
    const PATIENCE: Duration = Duration::from_secs(120);

    /// A program on a terminal, read as the app does: by a thread that
    /// holds the terminal too.
    struct Console {
        pty: Arc<Pty>,
        seen: Arc<Mutex<Vec<u8>>>,
        ended: Receiver<()>,
    }

    impl Console {
        fn start(program: &str, args: &[&str]) -> Self {
            let (pty, mut reader) = Pty::spawn(&Spawn {
                program: Some(program.into()),
                args: args.iter().map(|a| (*a).to_owned()).collect(),
                cols: 80,
                rows: 24,
                ..Spawn::default()
            })
            .unwrap();
            let pty = Arc::new(pty);
            let seen = Arc::new(Mutex::new(Vec::new()));
            let (done, ended) = channel();
            let (reading, saying) = (Arc::clone(&pty), Arc::clone(&seen));
            std::thread::spawn(move || {
                let mut buf = [0u8; 4096];
                while let Ok(n) = reader.read(&mut buf) {
                    if n == 0 {
                        break;
                    }
                    // The console asks where the cursor is before anything
                    // else.
                    if buf[..n].windows(4).any(|w| w == b"\x1b[6n") {
                        let _ = reading.write(b"\x1b[1;1R");
                    }
                    lock(&saying).extend_from_slice(&buf[..n]);
                }
                let _ = done.send(());
            });
            Self { pty, seen, ended }
        }

        fn said(&self) -> String {
            String::from_utf8_lossy(&lock(&self.seen)).into_owned()
        }

        /// All that it said, once it ends.
        fn to_the_end(&self) -> String {
            let end = self.ended.recv_timeout(PATIENCE);
            assert!(end.is_ok(), "no end: {:?}", self.said());
            self.said()
        }
    }

    /// The output ends when the program does, with all that it said, and
    /// not when the console is let go of, which its own reader holds.
    #[test]
    fn the_output_ends_with_the_program() {
        let console = Console::start("cmd.exe", &["/c", "echo T=%TERM% P=%TERM_PROGRAM%& exit 3"]);
        let out = console.to_the_end();
        assert!(out.contains("T=xterm-256color P=Vaelik"), "{out:?}");
        assert_eq!(console.pty.exit_code(), Some(3));
        // A late change of size has nobody to go to, and says nothing.
        console.pty.resize(120, 40).unwrap();
    }

    /// Something that the shell left in the console (`start /b`) does not
    /// keep it open.
    #[test]
    fn the_output_ends_with_the_shell_not_with_its_jobs() {
        let console = Console::start(
            "cmd.exe",
            &["/c", "start /b ping -n 60 127.0.0.1 >nul& exit 4"],
        );
        console.to_the_end();
        assert_eq!(console.pty.exit_code(), Some(4));
    }

    /// Closed too soon, the console changes the code of a program that has
    /// one and has not quite ended: now and then, so this asks many times.
    #[test]
    fn the_exit_code_is_the_program_s_own() {
        std::thread::scope(|s| {
            for _ in 0..4 {
                s.spawn(|| {
                    for _ in 0..8 {
                        let args = ["-NoProfile", "-Command", "exit 3"];
                        let console = Console::start("powershell.exe", &args);
                        console.to_the_end();
                        assert_eq!(console.pty.exit_code(), Some(3));
                    }
                });
            }
        });
    }

    /// Windows says 259 of a program that goes on, too.
    #[test]
    fn a_program_may_end_with_259() {
        let console = Console::start("cmd.exe", &["/c", "exit 259"]);
        console.to_the_end();
        assert_eq!(console.pty.exit_code(), Some(259));
    }

    #[test]
    fn closing_ends_the_program_and_its_output() {
        let console = Console::start("cmd.exe", &["/k", "echo ready"]);
        let deadline = Instant::now() + PATIENCE;
        while !console.said().contains("ready") {
            assert!(Instant::now() < deadline, "{:?}", console.said());
            std::thread::sleep(Duration::from_millis(20));
        }
        // It stays while the program does.
        let end = console.ended.recv_timeout(Duration::from_secs(1));
        assert!(end.is_err(), "{:?}", console.said());
        assert_eq!(console.pty.exit_code(), None);
        console.pty.resize(100, 30).unwrap();
        console.pty.kill();
        console.to_the_end();
        assert!(console.pty.exit_code().is_some());
    }

    /// The program is told of a change of size, not only the console.
    #[test]
    fn a_program_sees_the_new_size() {
        let console = Console::start("cmd.exe", &["/k", "echo ready"]);
        let deadline = Instant::now() + PATIENCE;
        let wait = |until: Instant, seen: &dyn Fn(&str) -> bool| {
            while !seen(&console.said()) {
                if Instant::now() >= until {
                    return false;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            true
        };
        let ready = wait(deadline, &|said| said.contains("ready"));
        assert!(ready, "{:?}", console.said());
        console.pty.resize(137, 41).unwrap();
        // The words of `mode` are in the language of Windows, its numbers are
        // not. In what moves the cursor, one is followed by `;` or a letter.
        let told = |said: &str| {
            said.match_indices("137")
                .any(|(at, n)| said[at + n.len()..].starts_with([' ', '\r', '\n', '\x1b']))
        };
        // The console takes the size and what is typed by different ways: one
        // typed later may come first, so it is asked again.
        loop {
            console.pty.write(b"mode con\r").unwrap();
            if wait(Instant::now() + Duration::from_secs(2), &told) {
                break;
            }
            assert!(Instant::now() < deadline, "{:?}", console.said());
        }
        console.pty.kill();
        console.to_the_end();
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    fn read_until(reader: &mut dyn Read, needle: &str) -> String {
        let deadline = Instant::now() + Duration::from_secs(5);
        let mut seen = Vec::new();
        let mut buf = [0u8; 4096];
        while !String::from_utf8_lossy(&seen).contains(needle) {
            assert!(
                Instant::now() < deadline,
                "{}",
                String::from_utf8_lossy(&seen)
            );
            match reader.read(&mut buf) {
                Ok(0) | Err(_) => break,
                Ok(n) => seen.extend_from_slice(&buf[..n]),
            }
        }
        String::from_utf8_lossy(&seen).into_owned()
    }

    #[test]
    fn runs_a_program_with_terminal_environment_and_size() {
        let (pty, mut reader) = Pty::spawn(&Spawn {
            program: Some("/bin/sh".into()),
            cols: 100,
            rows: 30,
            ..Default::default()
        })
        .unwrap();
        pty.write(b"echo T=$TERM P=$TERM_PROGRAM; stty size\n")
            .unwrap();
        let out = read_until(&mut *reader, "30 100");
        assert!(out.contains("T=xterm-256color P=Vaelik"), "{out}");
        pty.resize(120, 40).unwrap();
        pty.write(b"stty size; exit 3\n").unwrap();
        read_until(&mut *reader, "40 120");
        // Drain to EOF, as the reader thread does: the program has exited.
        let mut rest = Vec::new();
        let _ = reader.read_to_end(&mut rest);
        let deadline = Instant::now() + Duration::from_secs(5);
        while pty.exit_code().is_none() {
            assert!(Instant::now() < deadline);
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(pty.exit_code(), Some(3));
    }

    /// What the app raises for itself, its programs do not see: `ulimit` says
    /// what it does in any other terminal.
    #[cfg(target_os = "macos")]
    #[test]
    fn a_program_has_the_limit_of_open_files_it_always_had() {
        use std::process::Command;
        const TOLD: &str = "VAELIK_TEST_PTY_LIMIT";
        if std::env::var_os(TOLD).is_none() {
            // As the Finder opens the app, and in a process of its own: the
            // limit is of all of it.
            let out = Command::new("/bin/sh")
                .args(["-c", "ulimit -S -n 256; exec \"$@\"", "sh"])
                .arg(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "tests::a_program_has_the_limit_of_open_files_it_always_had",
                    "--nocapture",
                ])
                .env(TOLD, "1")
                .env("SHELL", "/bin/sh")
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
            return;
        }
        vaelik_limits::raise_open_files();
        let own = Command::new("/bin/sh").args(["-c", "ulimit -Sn"]).output();
        let own = String::from_utf8(own.unwrap().stdout).unwrap();
        assert_eq!(own.trim(), vaelik_limits::WANTED.to_string());
        let start = |program: Option<&str>| {
            Pty::spawn(&Spawn {
                program: program.map(str::to_owned),
                cols: 80,
                rows: 24,
                ..Spawn::default()
            })
        };
        // The user's shell, and one that is asked for.
        for program in [None, Some("/bin/sh")] {
            let (pty, mut reader) = start(program).unwrap();
            pty.write(b"echo has-$(ulimit -Sn)-files\n").unwrap();
            let out = read_until(&mut *reader, "has-256-files");
            assert!(out.contains("has-256-files"), "{program:?}: {out}");
        }
        // It is still an error, and not a terminal where `sh` complains.
        assert!(start(Some("/nowhere/fish")).is_err());
    }

    /// A write nobody reads ends with the program, even if something it
    /// left behind still holds the terminal: a plain one would wait for
    /// ever on Linux, and keep its thread and the terminal with it.
    #[test]
    fn a_write_nobody_reads_ends_with_the_program() {
        for script in [
            "echo ready; exec sleep 60",
            "set -m; (trap '' HUP; exec sleep 5) & echo ready; exec sleep 60",
        ] {
            let (pty, mut reader) = Pty::spawn(&Spawn {
                program: Some("/bin/sh".into()),
                args: vec!["-c".into(), script.into()],
                cols: 80,
                rows: 24,
                ..Spawn::default()
            })
            .unwrap();
            read_until(&mut *reader, "ready");
            let pty = Arc::new(pty);
            let (writing, (done, wrote)) = (Arc::clone(&pty), std::sync::mpsc::channel());
            std::thread::spawn(move || {
                let _ = done.send(writing.write("0123456789\n".repeat(100_000).as_bytes()));
            });
            std::thread::spawn(move || {
                let mut buf = [0u8; 4096];
                while reader.read(&mut buf).is_ok_and(|n| n > 0) {}
            });
            assert!(wrote.recv_timeout(Duration::from_millis(500)).is_err());
            pty.kill();
            let ended = wrote.recv_timeout(Duration::from_secs(3));
            assert!(ended.expect("still waiting").is_err(), "{script}");
        }
    }
}

#[cfg(all(test, unix))]
mod kill_tests {
    use super::*;
    use std::time::Instant;

    /// How long to wait for what has to come. Only a hang spends it: a
    /// loaded runner takes seconds to start a shell.
    const PATIENCE: Duration = Duration::from_secs(30);

    fn spawn(program: &str, args: &[&str]) -> Pty {
        Pty::spawn(&Spawn {
            program: Some(program.into()),
            args: args.iter().map(|a| (*a).to_owned()).collect(),
            cols: 80,
            rows: 24,
            ..Spawn::default()
        })
        .unwrap()
        .0
    }

    /// Closing returns at once; a program that ignores the hang-up still
    /// goes, a moment later.
    #[test]
    fn closing_does_not_wait_and_ignoring_the_hangup_does_not_help() {
        let pid_file = tempfile_dir().join("trapped");
        // Written once the trap is set.
        let script = format!("trap '' HUP; echo $$ > {}; sleep 30", pid_file.display());
        let pty = spawn("sh", &["-c", &script]);
        pid_in(&pid_file);
        let started = Instant::now();
        pty.kill();
        // It takes GRACE or more when it waits for the kill.
        assert!(started.elapsed() < GRACE, "{:?}", started.elapsed());
        let deadline = Instant::now() + PATIENCE;
        while pty.exit_code().is_none() && lock(&pty.child).try_wait().ok().flatten().is_none() {
            assert!(Instant::now() < deadline, "still running");
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    /// Whether process `pid` is still there.
    fn alive(pid: i32) -> bool {
        nix::sys::signal::kill(nix::unistd::Pid::from_raw(pid), None).is_ok()
    }

    /// What `pid_file` says, once something has written it.
    fn pid_in(pid_file: &std::path::Path) -> i32 {
        let deadline = Instant::now() + PATIENCE;
        loop {
            if let Ok(text) = std::fs::read_to_string(pid_file)
                && let Ok(pid) = text.trim().parse()
            {
                return pid;
            }
            assert!(Instant::now() < deadline, "no pid");
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// A job left holding the terminal (`nohup`, a daemon that forgot to
    /// let go) does not keep it open once the shell is gone.
    #[test]
    fn the_output_ends_with_the_shell_not_with_its_jobs() {
        let dir = tempfile_dir();
        let pid_file = dir.join("job");
        // The shell waits for the job to be started: it may not see the
        // hang-up coming before it has ignored it.
        let script = format!(
            "(trap '' HUP; sh -c 'echo $$ > {f}; exec sleep 20') & \
             while [ ! -s {f} ]; do sleep 0.05; done; exit 4",
            f = pid_file.display()
        );
        let (pty, mut reader) = Pty::spawn(&Spawn {
            program: Some("/bin/sh".into()),
            args: vec!["-c".into(), script],
            cols: 80,
            rows: 24,
            ..Spawn::default()
        })
        .unwrap();
        let job = pid_in(&pid_file);
        let started = Instant::now();
        let mut rest = Vec::new();
        let _ = reader.read_to_end(&mut rest);
        assert!(
            started.elapsed() < Duration::from_secs(3),
            "{:?}",
            started.elapsed()
        );
        // The end can come a moment before the shell is reaped.
        let deadline = Instant::now() + Duration::from_secs(5);
        while pty.exit_code().is_none() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(pty.exit_code(), Some(4));
        assert!(alive(job), "the job itself is left alone, as nohup wants");
        let _ = nix::sys::signal::kill(
            nix::unistd::Pid::from_raw(job),
            nix::sys::signal::Signal::SIGKILL,
        );
    }

    /// Closing reaches the program in the foreground too, not only the
    /// shell that started it.
    #[test]
    fn closing_hangs_up_on_the_foreground_program() {
        let dir = tempfile_dir();
        let pid_file = dir.join("front");
        let (pty, mut reader) = Pty::spawn(&Spawn {
            program: Some("/bin/sh".into()),
            args: vec!["-i".into()],
            cols: 80,
            rows: 24,
            ..Spawn::default()
        })
        .unwrap();
        pty.write(format!("sh -c 'echo $$ > {}; exec sleep 20'\n", pid_file.display()).as_bytes())
            .unwrap();
        let front = pid_in(&pid_file);
        // Read, as the app does: a shell on its way out waits for that.
        let drain = std::thread::spawn(move || {
            let mut rest = Vec::new();
            let _ = reader.read_to_end(&mut rest);
        });
        std::thread::sleep(Duration::from_millis(200));
        let started = Instant::now();
        pty.kill();
        while alive(front) {
            assert!(
                started.elapsed() < Duration::from_secs(5),
                "the program is still running"
            );
            std::thread::sleep(Duration::from_millis(50));
        }
        // The hang-up did it, not the kill a moment later.
        assert!(started.elapsed() < GRACE, "{:?}", started.elapsed());
        drain.join().unwrap();
    }

    fn tempfile_dir() -> std::path::PathBuf {
        static NEXT: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("vaelik-pty-{}-{n}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn a_locale_that_exists() {
        let l = system_locale();
        assert!(l.ends_with(".UTF-8"), "{l}");
        #[cfg(target_os = "macos")]
        assert!(std::path::Path::new("/usr/share/locale").join(&l).is_dir());
    }
}
