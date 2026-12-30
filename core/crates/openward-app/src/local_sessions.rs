//! Local shells owned by a detached GNU Screen server. Only its client
//! lives on OpenWard's PTY. The server's sockets are the live registry.
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::{Context, ensure};
use openward_pty::{Pty, Spawn};
use openward_vault::proto::ItemId;
use sha2::{Digest, Sha256};

use crate::logs::End;
use crate::{App, EventSink, Terminal, create_private_dir, lock, screen_history};

fn screen() -> Option<&'static str> {
    if !cfg!(any(target_os = "macos", target_os = "linux")) {
        return None;
    }
    [
        "/usr/bin/screen",
        "/bin/screen",
        "/opt/homebrew/bin/screen",
        "/usr/local/bin/screen",
    ]
    .into_iter()
    .find(|p| Path::new(p).is_file())
}

pub(crate) struct LocalServer {
    executable: &'static str,
    sockets: PathBuf,
    config: PathBuf,
    id: String,
}

impl LocalServer {
    fn command(&self) -> Command {
        // Its server is the parent of the shells.
        let (screen, first) = openward_limits::launch(self.executable);
        let mut c = Command::new(screen);
        c.args(first);
        c.env("SCREENDIR", &self.sockets)
            .env_remove("STY")
            .env("TERM", "xterm-256color")
            .stdin(Stdio::null());
        c
    }

    fn start(&self, home: &Path, history: usize) -> anyhow::Result<()> {
        // Screen defaults to intercepting Ctrl+A and disabling the alternate
        // screen. Use a prefix outside UTF-8 so editing keys reach the TUI.
        // Screen rereads its rc file when a client reattaches after app exit.
        let mut config = tempfile::NamedTempFile::new_in(
            self.config
                .parent()
                .context("Missing local profile directory")?,
        )?;
        config
            .write_all(b"startup_message off\nautodetach on\naltscreen on\nescape \\377\\377\n")?;
        config.persist(&self.config)?;
        let mut start = self.command();
        if let Some(lang) = openward_pty::fallback_locale() {
            start.env("LANG", lang);
        }
        let result = start
            .current_dir(home)
            .env("TERM_PROGRAM", "OpenWard")
            .env("TERM_PROGRAM_VERSION", env!("CARGO_PKG_VERSION"))
            .env_remove("COLORTERM")
            .arg("-c")
            .arg(&self.config)
            .args([
                "-U",
                "-h",
                &history.max(1).to_string(),
                "-T",
                "screen-256color",
                "-dmS",
                &self.id,
                &openward_pty::default_shell(),
                "-l",
            ])
            .output()?;
        ensure!(
            result.status.success(),
            "GNU Screen could not start the local shell: {}",
            String::from_utf8_lossy(&result.stderr)
        );
        // -dmS forks. Wait for the server to accept a client before opening
        // its PTY, including when the login shell exits during startup.
        let until = Instant::now() + Duration::from_secs(2);
        loop {
            if self.detached()?.contains(&self.id) {
                return Ok(());
            }
            ensure!(
                Instant::now() < until,
                "The persistent local shell did not start"
            );
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    fn detached(&self) -> anyhow::Result<Vec<String>> {
        #[cfg(target_os = "macos")]
        if self.executable == "/usr/bin/screen" {
            return self.apple_detached_sessions();
        }
        // Screen's -ls exit status varies by version even for a nonempty list.
        let out = self.command().env("LC_ALL", "C").arg("-ls").output()?;
        let mut ids = Vec::new();
        for line in String::from_utf8_lossy(&out.stdout).lines() {
            let mut fields = line.split_whitespace();
            let Some((pid, id)) = fields.next().and_then(|f| f.split_once('.')) else {
                continue;
            };
            if pid.parse::<u32>().is_ok() && valid_id(id) && fields.any(|f| f == "(Detached)") {
                ids.push(id.to_owned());
            }
        }
        ids.sort_unstable();
        Ok(ids)
    }

    #[cfg(target_os = "macos")]
    fn apple_detached_sessions(&self) -> anyhow::Result<Vec<String>> {
        use std::os::unix::fs::{FileTypeExt, MetadataExt};

        // Apple's Screen reopens its FIFO after each message. Even `screen -ls`
        // opens and closes the writer, so a concurrent attach message can be
        // discarded when Screen closes the old reader. Inspect its mode and
        // check that the recorded PID actually holds this endpoint open.
        let dir = self.sockets.canonicalize()?;
        let mut ids = Vec::new();
        for entry in std::fs::read_dir(dir)? {
            let entry = entry?;
            let name = entry.file_name();
            let Some((pid, id)) = name.to_str().and_then(|n| n.split_once('.')) else {
                continue;
            };
            if !pid.parse::<u32>().is_ok_and(|p| p > 1)
                || !valid_id(id)
                || (!self.id.is_empty() && id != self.id)
            {
                continue;
            }
            let meta = match entry.metadata() {
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => continue,
                result => result?,
            };
            if !(meta.file_type().is_fifo() || meta.file_type().is_socket())
                || meta.uid() != rustix::process::geteuid().as_raw()
                || meta.mode() & 0o777 != 0o600
            {
                continue;
            }
            let open = Command::new("/usr/sbin/lsof")
                .args(["-nP", "-p", pid, "-Fn"])
                .output()?;
            let path = entry.path();
            if String::from_utf8_lossy(&open.stdout)
                .lines()
                .any(|line| line.strip_prefix('n').map(Path::new) == Some(&path))
            {
                ids.push(id.to_owned());
            }
        }
        ids.sort_unstable();
        Ok(ids)
    }

    /// The programs in the foreground of its shell; none if it cannot be
    /// told.
    pub(crate) fn foreground(&self) -> Vec<String> {
        let server = std::fs::read_dir(&self.sockets)
            .into_iter()
            .flatten()
            .find_map(|entry| {
                let name = entry.ok()?.file_name().into_string().ok()?;
                let (pid, id) = name.split_once('.')?;
                (id == self.id).then(|| pid.to_owned())
            });
        let Some(server) = server else {
            return Vec::new();
        };
        let mut ps = Command::new("ps");
        ps.arg("-A").stdin(Stdio::null());
        for column in ["pid=", "ppid=", "pgid=", "tpgid=", "comm="] {
            ps.args(["-o", column]);
        }
        ps.output().map_or_else(
            |_| Vec::new(),
            |out| screen_history::foreground(&String::from_utf8_lossy(&out.stdout), &server),
        )
    }

    fn client(&self) -> Spawn {
        Spawn {
            program: Some(self.executable.into()),
            args: ["-c", &self.config.to_string_lossy(), "-U", "-r", &self.id]
                .map(String::from)
                .into(),
            env: vec![("SCREENDIR".into(), self.sockets.display().to_string())],
            ..Spawn::default()
        }
    }

    #[cfg(unix)]
    pub(crate) fn attach(
        &self,
        spawn: &Spawn,
    ) -> anyhow::Result<(Pty, Box<dyn std::io::Read + Send>)> {
        let mut retried = false;
        loop {
            let (pty, reader) = Pty::spawn(spawn)?;
            // Screen puts this client's PTY in raw mode after accepting its
            // attach message. Until then input would only echo on the PTY.
            let deadline = Instant::now() + Duration::from_secs(2);
            while pty.exit_code().is_none() && Instant::now() < deadline {
                if pty.is_raw_input() {
                    return Ok((pty, reader));
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            pty.kill();
            let deadline = Instant::now() + Duration::from_secs(2);
            while pty.exit_code().is_none() && Instant::now() < deadline {
                std::thread::sleep(Duration::from_millis(10));
            }
            ensure!(pty.exit_code().is_some(), "GNU Screen client did not exit");
            // Only replace the failed client. A completed shell or a session
            // claimed by another display must never be restarted or taken over.
            ensure!(
                !retried && self.detached()?.contains(&self.id),
                "GNU Screen could not attach to the persistent local session"
            );
            retried = true;
        }
    }

    #[cfg(not(unix))]
    pub(crate) fn attach(&self, _: &Spawn) -> anyhow::Result<(Pty, Box<dyn std::io::Read + Send>)> {
        anyhow::bail!("GNU Screen is unavailable on this platform")
    }

    fn end(&self) -> anyhow::Result<()> {
        let out = self
            .command()
            .args(["-S", &self.id, "-X", "quit"])
            .output()?;
        // The shell may already have exited. Screen removes its socket on exit.
        if !out.status.success() {
            for entry in std::fs::read_dir(&self.sockets)? {
                let name = entry?.file_name();
                ensure!(
                    name.to_str()
                        .and_then(|n| n.split_once('.'))
                        .is_none_or(|(_, id)| id != self.id),
                    "Could not end the persistent local session: {}",
                    String::from_utf8_lossy(&out.stdout)
                );
            }
        }
        Ok(())
    }
}

fn valid_id(id: &str) -> bool {
    id.parse::<ItemId>()
        .is_ok_and(|uuid| uuid.to_string() == id)
}

/// A shell that GNU Screen keeps, for a terminal to join it.
pub(crate) struct Kept {
    pub(crate) server: Arc<LocalServer>,
    /// The lines of history that it was asked to keep.
    pub(crate) history: usize,
    /// It was there before the terminal.
    pub(crate) resumed: bool,
}

#[derive(Default)]
pub(crate) struct LocalAttachment {
    server: Option<Arc<LocalServer>>,
    ended: bool,
}

impl Terminal {
    /// Closing a pane ends its server, even if its open request is still
    /// queued. Dropping the application only closes the client PTY.
    pub fn end_persistent_local(&self) -> anyhow::Result<()> {
        // Now, and not once its pane is gone: the app may quit before that.
        self.end_log_later(End::Closed);
        let mut local = lock(&self.local_attachment);
        local.ended = true;
        if let Some(server) = &local.server {
            server.end()?;
        }
        local.server = None;
        Ok(())
    }
}

impl App {
    pub fn local_persistence_available(&self) -> bool {
        screen().is_some()
    }

    fn local_server(&self, id: String) -> anyhow::Result<LocalServer> {
        let executable =
            screen().context("Install GNU Screen to use persistent local terminals")?;
        // A short path fits Unix-domain sockets even with a long profile path.
        // A replaced vault or a copy in another profile has a separate namespace.
        let mut hash = Sha256::new();
        hash.update(self.data_dir.as_os_str().as_encoded_bytes());
        hash.update(self.vault().id().as_bytes());
        let prefix = u128::from_be_bytes(hash.finalize()[..16].try_into()?);
        let sockets = PathBuf::from(format!("/tmp/ow-{prefix:032x}"));
        Ok(LocalServer {
            executable,
            sockets,
            config: self.data_dir.join("local-screenrc"),
            id,
        })
    }

    pub fn detached_local_sessions(&self) -> anyhow::Result<Vec<String>> {
        // Screen and lsof take their time, which a lock does not wait for.
        let gate = self.security.gate();
        let ticket = gate.ticket()?;
        if screen().is_none() {
            return Ok(Vec::new());
        }
        let server = self.local_server(String::new())?;
        if !server.sockets.try_exists()? {
            return Ok(Vec::new());
        }
        create_private_dir(&server.sockets)?;
        let mut detached = server.detached()?;
        let mut clients = lock(&self.local_clients);
        clients.retain(|_, client| client.strong_count() != 0);
        detached.retain(|id| !clients.contains_key(id));
        gate.check(ticket)?;
        Ok(detached)
    }

    pub fn open_persistent_local(
        &self,
        term: &Arc<Terminal>,
        resume: Option<String>,
        scrollback: usize,
        sink: Arc<dyn EventSink>,
    ) -> anyhow::Result<()> {
        // Starting the shell takes up to two seconds and joining it as many
        // again: a lock does not wait for that, and what it finds still
        // starting does not go on.
        let gate = self.security.gate();
        let ticket = gate.ticket()?;
        let mut local = lock(&term.local_attachment);
        ensure!(!local.ended, "This local terminal was closed");
        let create = resume.is_none();
        let id = resume.unwrap_or_else(|| ItemId::new().to_string());
        ensure!(valid_id(&id), "Invalid persistent local session");
        let server = Arc::new(self.local_server(id)?);
        create_private_dir(&server.sockets)?;
        {
            // A startup scan can overlap the creation of a new tab.
            let mut clients = lock(&self.local_clients);
            clients.retain(|_, client| client.strong_count() != 0);
            ensure!(
                !clients.contains_key(&server.id),
                "This local session is already open"
            );
            clients.insert(server.id.clone(), Arc::downgrade(&server));
        }
        if let Some(previous) = &local.server {
            previous.end()?;
        }
        local.server = None;
        term.close();
        if create {
            if let Err(e) = server.start(&self.local.home, scrollback) {
                let _ = server.end();
                return Err(e);
            }
        } else {
            ensure!(
                server.detached()?.contains(&server.id),
                "This local session has ended or is already attached"
            );
        }
        let attached = gate.check(ticket).map_err(Into::into).and_then(|()| {
            let kept = Kept {
                server: Arc::clone(&server),
                history: scrollback.max(1),
                resumed: !create,
            };
            self.attach_local(term, server.client(), sink, Some(kept))
        });
        if let Err(e) = attached {
            if create {
                let _ = server.end();
            }
            return Err(e);
        }
        local.server = Some(server);
        Ok(())
    }
}

#[cfg(all(test, any(target_os = "macos", target_os = "linux")))]
mod tests {
    use super::*;
    use crate::Event;

    const TIMEOUT: Duration = Duration::from_secs(8);

    struct Sink;
    impl EventSink for Sink {
        fn send(&self, _: Event) {}
    }

    fn wait_for_line(term: &Terminal, text: &str) {
        let deadline = Instant::now() + TIMEOUT;
        loop {
            let display = term.screen_text();
            if display.lines().any(|line| line.trim() == text) {
                return;
            }
            assert!(Instant::now() < deadline, "waiting for {text}: {display}");
            std::thread::sleep(Duration::from_millis(25));
        }
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn apple_registry_requires_a_detached_fifo_held_by_its_named_process() {
        use rustix::fs::{Mode, OFlags, open};
        use std::os::unix::fs::PermissionsExt;

        let dir = tempfile::tempdir().unwrap();
        let id = ItemId::new().to_string();
        let path = dir.path().join(format!("{}.{id}", std::process::id()));
        let server = LocalServer {
            executable: "/usr/bin/screen",
            sockets: dir.path().into(),
            config: dir.path().join("screenrc"),
            id: id.clone(),
        };
        assert!(
            Command::new("/usr/bin/mkfifo")
                .args(["-m", "600"])
                .arg(&path)
                .status()
                .unwrap()
                .success()
        );
        let reader = open(&path, OFlags::RDONLY | OFlags::NONBLOCK, Mode::empty()).unwrap();
        assert_eq!(server.detached().unwrap(), [id]);
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(server.detached().unwrap().is_empty());
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
        drop(reader);
        // Even with a live PID, a leftover FIFO cannot be resumed.
        assert!(server.detached().unwrap().is_empty());
    }

    #[test]
    fn same_local_process_after_restart() {
        if screen().is_none() {
            return;
        }
        const PROFILE: &str = "OPENWARD_TEST_PERSISTENT_PROFILE";
        const PHASE: &str = "OPENWARD_TEST_PERSISTENT_PHASE";
        if let Some(profile) = std::env::var_os(PROFILE) {
            let profile = Path::new(&profile);
            let app = App::open(profile).unwrap();
            match std::env::var(PHASE).unwrap().as_str() {
                "start" => start_foreground_process(&app, profile),
                "resume" => resume_foreground_process(&app, profile),
                phase => panic!("unexpected test phase: {phase}"),
            }
            return;
        }

        // Run each application in its own process with the same login shell.
        // Neither Screen client shares the parallel test runner's process.
        let profile = tempfile::tempdir().unwrap();
        for phase in ["start", "resume"] {
            let status = Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "local_sessions::tests::same_local_process_after_restart",
                    "--nocapture",
                ])
                .env(PROFILE, profile.path())
                .env(PHASE, phase)
                .env("SHELL", "/bin/sh")
                .status()
                .unwrap();
            assert!(status.success(), "application {phase} failed: {status}");
        }
    }

    fn start_foreground_process(app: &App, profile: &Path) {
        let term = app.terminal(80, 24, 1000);
        app.open_persistent_local(&term, None, 1000, Arc::new(Sink))
            .unwrap();
        // Replace the login shell with a foreground application whose state
        // is held only in memory. Its PID and tag must survive the restart.
        term.text("exec sh -c 'tag=42; echo; echo ready-$tag-$$; echo started-$tag; while read line; do echo $line-$tag-$$; done'\n");
        wait_for_line(&term, "started-42");
        let display = term.screen_text();
        let pid = display
            .lines()
            .find_map(|line| line.trim().strip_prefix("ready-42-")?.parse::<u32>().ok())
            .unwrap_or_else(|| panic!("no foreground PID on screen:\n{display}"));
        std::fs::write(profile.join("test-pid"), pid.to_string()).unwrap();
    }

    fn resume_foreground_process(app: &App, profile: &Path) {
        // The old application has exited, but its Screen server releases the
        // client asynchronously. Wait until it advertises the saved session.
        let deadline = Instant::now() + TIMEOUT;
        let ids = loop {
            let ids = app.detached_local_sessions().unwrap();
            if !ids.is_empty() {
                break ids;
            }
            assert!(
                Instant::now() < deadline,
                "Screen did not detach after app exit"
            );
            std::thread::sleep(Duration::from_millis(25));
        };
        assert_eq!(
            ids.len(),
            1,
            "the detached shell outlives the first process"
        );
        let term = app.terminal(80, 24, 1000);
        let session = app.local_server(ids[0].clone()).unwrap();
        struct Cleanup(LocalServer);
        impl Drop for Cleanup {
            fn drop(&mut self) {
                let _ = self.0.end();
                let _ = std::fs::remove_dir(&self.0.sockets);
            }
        }
        let _cleanup = Cleanup(session);
        app.open_persistent_local(&term, Some(ids[0].clone()), 1000, Arc::new(Sink))
            .unwrap();
        let pid = std::fs::read_to_string(profile.join("test-pid")).unwrap();
        // A single request immediately after open must reach the old process.
        term.text("resumed\n");
        wait_for_line(&term, &format!("resumed-42-{pid}"));
        term.end_persistent_local().unwrap();
        term.close();
        assert!(app.detached_local_sessions().unwrap().is_empty());
        assert!(
            app.open_persistent_local(
                &app.terminal(80, 24, 1000),
                Some(ids[0].clone()),
                1000,
                Arc::new(Sink)
            )
            .is_err()
        );
    }

    /// The shell's parent is Screen's server, which outlives the app: it does
    /// not keep the limit of open files that the app raised for itself.
    #[cfg(target_os = "macos")]
    #[test]
    fn a_persistent_shell_has_the_limit_of_open_files_it_always_had() {
        if screen().is_none() {
            return;
        }
        const CHILD: &str = "OPENWARD_TEST_SCREEN_LIMIT";
        if std::env::var_os(CHILD).is_none() {
            // As the Finder opens the app.
            let out = Command::new("/bin/sh")
                .args(["-c", "ulimit -S -n 256; exec \"$@\"", "sh"])
                .arg(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "local_sessions::tests::a_persistent_shell_has_the_limit_of_open_files_it_always_had",
                    "--nocapture",
                ])
                .env(CHILD, "1")
                .env("SHELL", "/bin/sh")
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
            return;
        }
        openward_limits::raise_open_files();
        let dir = tempfile::tempdir().unwrap();
        let app = App::open(dir.path()).unwrap();
        let term = app.terminal(80, 24, 1000);
        app.open_persistent_local(&term, None, 1000, Arc::new(Sink))
            .unwrap();
        term.text("echo; echo has-$(ulimit -Sn)-files\n");
        wait_for_line(&term, "has-256-files");
        term.end_persistent_local().unwrap();
        term.close();
    }

    /// What scrolled away is in Screen, not in the terminal: the wheel shows
    /// it, typing goes back, and it can be forgotten.
    #[test]
    fn what_screen_keeps_can_be_seen_and_forgotten() {
        if screen().is_none() {
            return;
        }
        // In a process of its own, for a login shell that reads nothing.
        const CHILD: &str = "OPENWARD_TEST_SCREEN_HISTORY";
        if std::env::var_os(CHILD).is_none() {
            let home = tempfile::tempdir().unwrap();
            let out = Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "local_sessions::tests::what_screen_keeps_can_be_seen_and_forgotten",
                    "--nocapture",
                ])
                .env(CHILD, "1")
                .env("HOME", home.path())
                .env("SHELL", "/bin/sh")
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
            return;
        }

        fn wait(term: &Terminal, what: &str, done: impl Fn(&[&str]) -> bool) {
            let deadline = Instant::now() + TIMEOUT;
            loop {
                let display = term.screen_text();
                let lines: Vec<_> = display.lines().map(str::trim).collect();
                if done(&lines) {
                    return;
                }
                assert!(Instant::now() < deadline, "waiting for {what}:\n{display}");
                std::thread::sleep(Duration::from_millis(25));
            }
        }
        /// Waits for the screen to be `first` … `last`, without the blank
        /// rows around.
        fn shows(term: &Terminal, first: &str, last: &str) {
            wait(term, &format!("{first} … {last}"), |lines| {
                let mut lines = lines.iter().filter(|l| !l.is_empty());
                (lines.next(), lines.next_back()) == (Some(&first), Some(&last))
            });
        }
        /// Shift with a movement key.
        fn shift(term: &Terminal, key: u32) {
            let shift = openward_ghostty::mods::SHIFT;
            let down = crate::terminal::KeyKind::Down;
            assert!(term.key(0x0007_0000 | key, down, shift, String::new(), 0));
        }
        const HOME: u32 = 0x4a;
        const PAGE_UP: u32 = 0x4b;
        const END: u32 = 0x4d;
        const PAGE_DOWN: u32 = 0x4e;

        let dir = tempfile::tempdir().unwrap();
        let app = App::open(dir.path()).unwrap();
        let term = app.terminal(80, 24, 1000);
        app.open_persistent_local(&term, None, 1000, Arc::new(Sink))
            .unwrap();
        let wheel = |lines| term.wheel(lines, 1.0, 1.0, 0);
        let first = |line: &str| wait(&term, line, |lines| lines.first() == Some(&line));

        // What `clear` takes away is kept too: from an empty one, once the
        // shell is there.
        term.text("PS1='$ '; echo; echo ready-$((6*7))\n");
        wait_for_line(&term, "ready-42");
        term.text("clear\n");
        first("$");
        term.clear_history();

        // Nothing went by yet: the wheel holds nothing of what comes.
        const FIRST: &str = "$ ( (sleep 2; echo; echo late) & )";
        term.text(&format!("{}\n", &FIRST[2..]));
        shows(&term, FIRST, "$");
        wheel(3);
        wait_for_line(&term, "late");

        term.text("seq 1 200\n");
        shows(&term, "178", "$");
        // Nothing below, and no command of before at the prompt. What was
        // selected is not there any more.
        wheel(-2);
        std::thread::sleep(Duration::from_millis(500));
        shows(&term, "178", "$");
        term.select_all();
        assert!(term.selection_text().is_some());
        wheel(5);
        shows(&term, "173", "196");
        assert_eq!(term.selection_text(), None);
        wheel(2);
        shows(&term, "171", "194");
        wheel(-3);
        shows(&term, "174", "197");
        // Back where it was, without Screen's notice over the prompt.
        wheel(-4);
        shows(&term, "178", "$");

        // Typing goes back, whole.
        wheel(5);
        shows(&term, "173", "196");
        term.text("echo typed-$((6*7))\n");
        shows(&term, "180", "$");
        wait_for_line(&term, "typed-42");

        // As far as there is, and no farther: as many lines down are enough
        // to be back, and what comes shows.
        for _ in 0..12 {
            wheel(50);
        }
        first(FIRST);
        std::thread::sleep(Duration::from_secs(1));
        for _ in 0..5 {
            wheel(-50);
        }
        shows(&term, "180", "$");
        term.text("echo more-$((6*7))\n");
        wait_for_line(&term, "more-42");

        // With the keys: a page, and each end.
        shift(&term, PAGE_UP);
        shows(&term, "159", "182");
        shift(&term, PAGE_DOWN);
        shows(&term, "182", "$");
        shift(&term, HOME);
        first(FIRST);
        wheel(-1);
        first("$");
        shift(&term, END);
        shows(&term, "182", "$");

        // Another size, looking at it.
        wheel(5);
        shows(&term, "177", "200");
        term.resize(80, 20);
        term.text("echo sized-$((6*7))\n");
        // A shell that hears of the size with this already typed writes its
        // line again, and the answer comes after it.
        wait(&term, "sized-42", |lines| {
            lines.iter().any(|l| l.ends_with("sized-42"))
        });
        term.resize(80, 24);

        // A program of the whole screen gets arrows, and those keys.
        term.text("clear; seq 1 300 > page; less page\n");
        shows(&term, "1", "page");
        wheel(-3);
        wait_for_line(&term, "26");
        wheel(1);
        first("3");
        term.text("q");
        wait(&term, "the prompt", |lines| {
            lines.iter().rfind(|l| !l.is_empty()) == Some(&"$")
        });
        term.text("clear; seq 1 200\n");
        shows(&term, "178", "$");
        wheel(1);
        shows(&term, "177", "200");

        // Forgotten, with the live screen as it is; what comes later is kept
        // again.
        term.clear_history();
        shows(&term, "178", "$");
        shift(&term, HOME);
        std::thread::sleep(Duration::from_secs(2));
        shows(&term, "178", "$");
        term.text("seq 1001 1100\n");
        shows(&term, "1078", "$");
        shift(&term, HOME);
        first("178");

        // Left there, the next one finds its prompt.
        let id = lock(&term.local_attachment)
            .server
            .as_ref()
            .unwrap()
            .id
            .clone();
        term.close();
        drop(term);
        let deadline = Instant::now() + TIMEOUT;
        while app.detached_local_sessions().unwrap().is_empty() {
            assert!(Instant::now() < deadline, "Screen did not detach");
            std::thread::sleep(Duration::from_millis(25));
        }
        let term = app.terminal(80, 24, 1000);
        app.open_persistent_local(&term, Some(id), 1000, Arc::new(Sink))
            .unwrap();
        term.text("echo again-$((6*7))\n");
        wait_for_line(&term, "again-42");
        let sockets = app.local_server(String::new()).unwrap().sockets;
        term.end_persistent_local().unwrap();
        let _ = std::fs::remove_dir(sockets);
    }

    /// SG-104: starting a shell and listing those there are take seconds,
    /// and a lock waited for them. Now it does not, and what was under way
    /// ends there: no list, and no shell left running that nobody sees.
    #[test]
    fn a_lock_does_not_wait_for_a_slow_local_shell() {
        if screen().is_none() {
            return;
        }
        // In a process of its own, for a login shell that reads nothing.
        const CHILD: &str = "OPENWARD_TEST_LOCKED_LOCAL";
        if std::env::var_os(CHILD).is_none() {
            let out = Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "local_sessions::tests::a_lock_does_not_wait_for_a_slow_local_shell",
                    "--nocapture",
                ])
                .env(CHILD, "1")
                .env("SHELL", "/bin/sh")
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(out.status.success() && said.contains("1 passed"), "{out:?}");
            return;
        }

        const PASSWORD: &[u8] = b"public password";
        let dir = tempfile::tempdir().unwrap();
        let params = openward_crypto::password::KdfParams::new(65536, 1).unwrap();
        drop(
            crate::vault::Vault::create_encrypted(&dir.path().join("vault.db"), PASSWORD, params)
                .unwrap(),
        );
        let app = Arc::new(App::open(dir.path()).unwrap());
        app.security().unlock(PASSWORD).unwrap();
        struct Sockets(PathBuf);
        impl Drop for Sockets {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir(&self.0);
            }
        }
        let sockets = Sockets(app.local_server(String::new()).unwrap().sockets);
        let locks_at_once = || {
            let (done, wait) = std::sync::mpsc::channel();
            let app = Arc::clone(&app);
            std::thread::spawn(move || done.send(app.security().lock().is_ok()));
            wait.recv_timeout(Duration::from_secs(3)) == Ok(true)
        };
        let is_locked = |e: anyhow::Error| {
            matches!(
                e.downcast_ref::<openward_vault::Error>(),
                Some(openward_vault::Error::Locked)
            )
        };

        // Both need the list of open ones, past the gate: held here, they
        // take as long as the test wants.
        let slow = lock(&app.local_clients);
        let (opener, term) = (Arc::clone(&app), app.terminal(80, 24, 1000));
        let opening = std::thread::spawn(move || {
            opener.open_persistent_local(&term, None, 1000, Arc::new(Sink))
        });
        let deadline = Instant::now() + TIMEOUT;
        while !sockets.0.exists() {
            assert!(Instant::now() < deadline, "the shell did not begin to open");
            std::thread::sleep(Duration::from_millis(5));
        }
        let at_once = locks_at_once();
        drop(slow);
        assert!(at_once, "the lock waited for the shell");
        assert!(is_locked(opening.join().unwrap().unwrap_err()));

        app.security().unlock(PASSWORD).unwrap();
        let deadline = Instant::now() + TIMEOUT;
        while !app.detached_local_sessions().unwrap().is_empty() {
            assert!(Instant::now() < deadline, "the shell was left running");
            std::thread::sleep(Duration::from_millis(25));
        }

        let slow = lock(&app.local_clients);
        let lister = Arc::clone(&app);
        let listing = std::thread::spawn(move || lister.detached_local_sessions());
        // Time to get past the gate; were it short, it is refused there.
        std::thread::sleep(Duration::from_millis(200));
        let at_once = locks_at_once();
        drop(slow);
        assert!(at_once, "the lock waited for the list");
        assert!(is_locked(listing.join().unwrap().unwrap_err()));
    }
}
