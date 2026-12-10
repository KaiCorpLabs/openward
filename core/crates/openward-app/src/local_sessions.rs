//! Local shells owned by a detached GNU Screen server. Only its client
//! lives on OpenWard's PTY. The server's sockets are the live registry.
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::{Context, ensure};
use openward_pty::Spawn;
use openward_vault::proto::ItemId;
use sha2::{Digest, Sha256};

use crate::{App, EventSink, Terminal, create_private_dir, lock};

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
        let mut c = Command::new(self.executable);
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

#[derive(Default)]
pub(crate) struct LocalAttachment {
    server: Option<Arc<LocalServer>>,
    ended: bool,
}

impl Terminal {
    /// Closing a pane ends its server, even if its open request is still
    /// queued. Dropping the application only closes the client PTY.
    pub fn end_persistent_local(&self) -> anyhow::Result<()> {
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
        let gate = self.security.gate();
        let _permission = gate.read()?;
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
        Ok(detached)
    }

    pub fn open_persistent_local(
        &self,
        term: &Arc<Terminal>,
        resume: Option<String>,
        scrollback: usize,
        sink: Arc<dyn EventSink>,
    ) -> anyhow::Result<()> {
        let gate = self.security.gate();
        let _permission = gate.read()?;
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
        if let Err(e) = self.attach_local(term, server.client(), sink) {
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

    struct Sink;
    impl EventSink for Sink {
        fn send(&self, _: Event) {}
    }

    fn wait_for(term: &Terminal, text: &str) {
        let deadline = Instant::now() + Duration::from_secs(8);
        while !term.screen_text().contains(text) {
            assert!(
                Instant::now() < deadline,
                "waiting for {text}: {}",
                term.screen_text()
            );
            std::thread::sleep(Duration::from_millis(25));
        }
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
        wait_for(&term, "started-42");
        let display = term.screen_text();
        let pid = display
            .lines()
            .find_map(|line| line.trim().strip_prefix("ready-42-")?.parse::<u32>().ok())
            .unwrap_or_else(|| panic!("no foreground PID on screen:\n{display}"));
        std::fs::write(profile.join("test-pid"), pid.to_string()).unwrap();
    }

    fn resume_foreground_process(app: &App, profile: &Path) {
        let ids = app.detached_local_sessions().unwrap();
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
        let cleanup = Cleanup(session);
        app.open_persistent_local(&term, Some(ids[0].clone()), 1000, Arc::new(Sink))
            .unwrap();
        let pid = std::fs::read_to_string(profile.join("test-pid")).unwrap();
        let response = format!("resumed-42-{pid}");
        // Screen may attach before it repaints, or discard input while setting
        // up the client PTY. Ask the foreground process for a fresh response.
        let deadline = Instant::now() + Duration::from_secs(8);
        loop {
            term.text("resumed\n");
            std::thread::sleep(Duration::from_millis(100));
            let display = term.screen_text();
            if display.lines().any(|line| line.trim() == response) {
                break;
            }
            assert!(
                Instant::now() < deadline,
                "waiting for {response}: {display}\nScreen: {:?}\nforeground process: {:?}",
                cleanup.0.command().arg("-ls").output(),
                Command::new("ps")
                    .args(["-p", pid.trim(), "-o", "pid=,ppid=,pgid=,stat=,comm="])
                    .output(),
            );
        }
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
}
