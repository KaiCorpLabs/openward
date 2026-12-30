//! Session logs as Dart sees them: the entries, the search, saving and
//! exporting, and a player for a recording (docs/plan/registros.md).

use std::path::Path;
use std::sync::Arc;

use flutter_rust_bridge::frb;
use openward_app::logs::{self, End, Entry, Place, Player, Stop, Stopped, cast};

use super::app::OpenWard;
use super::session::TerminalSession;
use super::vault::{VaultError, VaultErrorKind};
use crate::frb_generated::StreamSink;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogPlace {
    Host,
    Address,
    Local,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogEnd {
    /// Still going.
    Open,
    Closed,
    /// The connection went away and did not come back.
    Lost,
    /// OpenWard closed without ending it.
    AppQuit,
}

/// What kept a recording from holding all of its session.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogStop {
    /// It could not begin: there is none.
    NotStarted,
    /// It could not be written any more (a full disk).
    Failed,
    /// It took all that a recording may.
    Full,
    /// It could not begin: the vault was being encrypted.
    Encrypting,
}

/// Which, and what the system said (in English, for «Detalles»).
pub(crate) fn stop_view(s: Option<Stopped>) -> (Option<LogStop>, Option<String>) {
    let Some(Stopped { stop, why }) = s else {
        return (None, None);
    };
    let stop = match stop {
        Stop::NotStarted => LogStop::NotStarted,
        Stop::Failed => LogStop::Failed,
        Stop::Full => LogStop::Full,
        Stop::Encrypting => LogStop::Encrypting,
    };
    (Some(stop), why)
}

/// How the host was marked when the session began.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LogMarking {
    pub name: String,
    pub short: String,
    /// A palette color by name, as in a host's environment.
    pub color: String,
}

/// A session, recorded or not.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LogEntry {
    pub id: String,
    pub place: LogPlace,
    /// With [`LogPlace::Host`].
    pub host_id: Option<String>,
    /// The host's name or the address when it began; a local program's
    /// name, or empty for the shell.
    pub label: String,
    /// `user@host[:port]`, or `~` for a local terminal.
    pub address: String,
    pub marking: Option<LogMarking>,
    /// The system's code, if it was known.
    pub system: Option<String>,
    pub started_ms: i64,
    pub ended_ms: Option<i64>,
    pub end: LogEnd,
    pub tmux: bool,
    /// What came out is recorded, not only the entry.
    pub recorded: bool,
    pub bytes: u64,
    pub commands: u32,
    /// All of it went by in full screen, as in tmux, GNU Screen or Mosh: it
    /// can be watched, but it left no text and no commands. Null when it is
    /// not known without reading it: its preview and its player tell.
    pub full_screen: Option<bool>,
    /// It was to be recorded, and what came out from some moment on is
    /// not in the recording.
    pub stopped: Option<LogStop>,
    /// What the system said of that, if it was an error.
    pub stop_reason: Option<String>,
    /// Kept until taken back, whatever the limits.
    pub saved: bool,
    pub note: String,
}

fn entry_view(e: Entry) -> LogEntry {
    let (place, host_id) = match e.place {
        Place::Host(id) => (LogPlace::Host, Some(id)),
        Place::Address(_) => (LogPlace::Address, None),
        Place::Local => (LogPlace::Local, None),
    };
    let (stopped, stop_reason) = stop_view(e.stopped);
    LogEntry {
        id: e.id,
        place,
        host_id,
        label: e.label,
        address: e.address,
        marking: e.marking.map(|m| LogMarking {
            name: m.name,
            short: m.short,
            color: m.color,
        }),
        system: e.system,
        started_ms: e.started_ms,
        ended_ms: e.ended_ms,
        end: match e.end {
            End::Open => LogEnd::Open,
            End::Closed => LogEnd::Closed,
            End::Lost => LogEnd::Lost,
            End::AppQuit => LogEnd::AppQuit,
        },
        tmux: e.tmux,
        recorded: e.recorded,
        bytes: e.bytes,
        commands: e.commands,
        full_screen: e.full_screen,
        stopped,
        stop_reason,
        saved: e.saved.is_some(),
        note: e.saved.map(|s| s.note).unwrap_or_default(),
    }
}

/// A line that matched.
#[derive(Clone, Debug, PartialEq)]
pub struct LogHit {
    /// Seconds from the start, to open the recording there.
    pub at: f64,
    pub line: String,
}

/// A session with matches: the first ones, and how many in all.
#[derive(Clone, Debug, PartialEq)]
pub struct LogFound {
    pub entry: LogEntry,
    pub hits: Vec<LogHit>,
    pub total: u32,
}

/// A line of what was seen, with the moment it began.
#[derive(Clone, Debug, PartialEq)]
pub struct LogLine {
    pub at: f64,
    pub text: String,
}

fn lines_view(lines: Vec<(f64, String)>) -> Vec<LogLine> {
    lines
        .into_iter()
        .map(|(at, text)| LogLine { at, text })
        .collect()
}

/// What the page shows of a recorded session, without opening it.
#[derive(Clone, Debug, PartialEq)]
pub struct LogPreview {
    /// The last lines.
    pub lines: Vec<LogLine>,
    pub markers: Vec<LogMarker>,
    /// All of it went by in full screen: those lines are none of it.
    pub full_screen: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LogsUsage {
    pub bytes: u64,
    pub entries: u32,
    pub recorded: u32,
    pub saved: u32,
}

/// This device's choices for the logs, from Ajustes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LogsConfig {
    /// Record local terminals too.
    pub record_local: bool,
    /// Days kept; 0 keeps them.
    pub keep_days: u32,
    /// The most the logs take; 0 for no limit.
    pub max_bytes: u64,
}

impl From<LogsConfig> for logs::Config {
    fn from(c: LogsConfig) -> Self {
        Self {
            record_local: c.record_local,
            keep_days: c.keep_days,
            max_bytes: c.max_bytes,
        }
    }
}

/// What some limits would delete.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LogsDoomed {
    pub entries: u32,
    pub bytes: u64,
}

/// A group or a host that turns the session log on or off itself.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LogSetIn {
    /// A group; a host otherwise.
    pub group: bool,
    pub id: String,
    pub enabled: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogFormat {
    /// asciicast v2, what asciinema plays.
    Cast,
    /// What was seen, as plain text.
    Text,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogMarkerKind {
    Command,
    /// The user paused the recording: nothing was kept until `Resume`.
    Pause,
    Resume,
    /// The connection stopped answering.
    Lost,
    Back,
    /// Some output was left out (it came faster than the disk took it).
    Omitted,
    /// The recording reached its most: nothing after this.
    Full,
    Other,
}

#[derive(Clone, Debug, PartialEq)]
pub struct LogMarker {
    pub at: f64,
    pub kind: LogMarkerKind,
    /// With [`LogMarkerKind::Command`].
    pub command: String,
}

fn marker_view((at, label): (f64, String)) -> LogMarker {
    if let Some(command) = cast::command_of(&label) {
        return LogMarker {
            at,
            kind: LogMarkerKind::Command,
            command: command.to_owned(),
        };
    }
    let kind = match cast::Mark::from_label(&label) {
        Some(cast::Mark::Pause) => LogMarkerKind::Pause,
        Some(cast::Mark::Resume) => LogMarkerKind::Resume,
        Some(cast::Mark::Lost) => LogMarkerKind::Lost,
        Some(cast::Mark::Back) => LogMarkerKind::Back,
        Some(cast::Mark::Omitted) => LogMarkerKind::Omitted,
        Some(cast::Mark::Full) => LogMarkerKind::Full,
        None => LogMarkerKind::Other,
    };
    LogMarker {
        at,
        kind,
        command: String::new(),
    }
}

impl From<std::io::Error> for VaultError {
    fn from(e: std::io::Error) -> Self {
        Self {
            kind: if e.kind() == std::io::ErrorKind::NotFound {
                VaultErrorKind::NotFound
            } else {
                VaultErrorKind::Storage
            },
            message: e.to_string(),
        }
    }
}

impl OpenWard {
    /// Every session, the newest first.
    #[frb(sync)]
    pub fn logs(&self) -> Vec<LogEntry> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            self.app.logs().list().into_iter().map(entry_view).collect()
        })
        .unwrap_or_default()
    }

    #[frb(sync)]
    pub fn log(&self, id: String) -> Option<LogEntry> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || self.app.logs().entry(&id).map(entry_view))
            .unwrap_or_default()
    }

    /// The id of each session that begins, ends, changes or goes, to read it
    /// again then; none when any of them may have.
    pub fn watch_logs(&self, changes: StreamSink<Option<String>>) {
        self.app.logs().watch(Arc::new(move |id: Option<&str>| {
            let _ = changes.add(id.map(str::to_owned));
        }));
    }

    /// Waits until the recordings of what was just closed are whole on disk:
    /// the app quits then.
    pub fn settle_logs(&self) {
        self.app.logs().settle();
    }

    /// What they take; nothing while the vault is locked.
    #[frb(sync)]
    pub fn logs_usage(&self) -> LogsUsage {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            let u = self.app.logs().usage();
            LogsUsage {
                bytes: u.bytes,
                entries: u.entries,
                recorded: u.recorded,
                saved: u.saved,
            }
        })
        .unwrap_or_default()
    }

    /// This device's choices: not the vault's, so they are told while it is
    /// locked too.
    #[frb(sync)]
    pub fn logs_config(&self) -> LogsConfig {
        let c = self.app.logs().config();
        LogsConfig {
            record_local: c.record_local,
            keep_days: c.keep_days,
            max_bytes: c.max_bytes,
        }
    }

    /// From Ajustes, for what begins from now on. The limits delete, and all
    /// is kept for the next start, with [`Self::apply_logs_config`].
    #[frb(sync)]
    pub fn set_logs_config(&self, config: LogsConfig) {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            self.app.logs().choose_config(config.into());
        })
        .unwrap_or_default()
    }

    /// Off the interface: it may delete thousands of files. If the vault
    /// locks meanwhile it is done all the same, as it was asked before.
    pub fn apply_logs_config(&self) {
        self.app.logs().apply_config();
    }

    /// What going by the limits of `config` would delete, to ask first:
    /// nothing if the ones of now would delete it anyway.
    #[frb(sync)]
    pub fn logs_would_delete(&self, config: LogsConfig) -> LogsDoomed {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            let (entries, bytes) = self.app.logs().would_delete(config.into());
            LogsDoomed { entries, bytes }
        })
        .unwrap_or_default()
    }

    /// The folder the logs are in, to show it.
    #[frb(sync)]
    pub fn logs_dir(&self) -> String {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            self.app.logs().dir().to_string_lossy().into_owned()
        })
        .unwrap_or_default()
    }

    /// The groups, then the hosts, that set the session log themselves
    /// (by name): what Ajustes lists beside «on every host».
    #[frb(sync)]
    pub fn logs_set_in(&self) -> Vec<LogSetIn> {
        let gate = self.app.security().gate();
        super::security::access(&gate, true, || {
            let vault = self.app.vault();
            let groups = vault.groups().into_iter().filter_map(|(id, g)| {
                g.settings.session_log.map(|enabled| LogSetIn {
                    group: true,
                    id: id.to_string(),
                    enabled,
                })
            });
            let hosts = vault.hosts().into_iter().filter_map(|(id, h)| {
                h.settings.session_log.map(|enabled| LogSetIn {
                    group: false,
                    id: id.to_string(),
                    enabled,
                })
            });
            groups.chain(hosts).collect()
        })
        .unwrap_or_default()
    }

    /// The number for the next [`Self::search_logs`]. Whatever search was
    /// going on stops here: Dart leaving its stream does not reach it until
    /// it finds something.
    #[frb(sync)]
    pub fn begin_log_search(&self) -> u32 {
        self.app.logs().begin_search()
    }

    /// Looks for `query` (ignoring case) in what was seen, the newest
    /// sessions first; each one with matches comes on the stream as it is
    /// found, and the stream ends with the search.
    pub fn search_logs(&self, number: u32, query: String, found: StreamSink<LogFound>) {
        let gate = self.app.security().gate();
        let Ok(ticket) = gate.ticket() else { return };
        self.app.logs().search(number, &query, |f| {
            let Ok(permission) = gate.read() else {
                return false;
            };
            if permission.epoch() != ticket {
                return false;
            }
            found
                .add(LogFound {
                    entry: entry_view(f.entry),
                    hits: f
                        .hits
                        .into_iter()
                        .map(|h| LogHit {
                            at: h.at,
                            line: h.line,
                        })
                        .collect(),
                    total: f.total as u32,
                })
                // Nobody listens any more: stop.
                .is_ok()
        });
    }

    /// Keeps a session for good with a note, or changes its note.
    pub fn save_log(&self, id: String, note: String) -> Result<(), VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || Ok(self.app.logs().save(&id, &note)?))?
    }

    /// Lets the limits delete it again.
    pub fn unsave_log(&self, id: String) -> Result<(), VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || Ok(self.app.logs().unsave(&id)?))?
    }

    /// That of a session still going on too: it goes on, and nothing more
    /// of it is recorded. False if it was not there.
    pub fn delete_log(&self, id: String) -> Result<bool, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || Ok(self.app.logs().stop_and_delete(&id)?))?
    }

    /// Every session but those going on, saved ones too; how many went.
    pub fn delete_all_logs(&self) -> Result<u32, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || Ok(self.app.logs().delete_all()?))?
    }

    pub fn export_log(
        &self,
        id: String,
        path: String,
        format: LogFormat,
    ) -> Result<(), VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let logs = self.app.logs();
            let to = Path::new(&path);
            match format {
                LogFormat::Cast => logs.export_cast(&id, to)?,
                LogFormat::Text => logs.export_text(&id, to)?,
            }
            Ok(())
        })?
    }

    /// Exports as text what [`Self::log_command_text`] gives, however long.
    pub fn export_log_command(
        &self,
        id: String,
        index: u32,
        path: String,
    ) -> Result<(), VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let logs = self.app.logs();
            Ok(logs.export_command(&id, index as usize, Path::new(&path))?)
        })?
    }

    /// The `index`th command (from 0) of a recording, with what came out
    /// of it, as text to copy. Null from 8 MiB on: it is to be exported.
    pub fn log_command_text(&self, id: String, index: u32) -> Result<Option<String>, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            Ok(self.app.logs().command_text(&id, index as usize)?)
        })?
    }

    /// The last `lines` lines of a recording and its markers.
    pub fn log_preview(&self, id: String, lines: u32) -> Result<LogPreview, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let p = self.app.logs().preview(&id, lines as usize)?;
            Ok(LogPreview {
                lines: lines_view(p.lines),
                markers: p.markers.into_iter().map(marker_view).collect(),
                full_screen: p.full_screen,
            })
        })?
    }

    /// The lines around a moment (a search's match): `before` lines that
    /// began earlier and `after` from it on.
    pub fn log_lines_around(
        &self,
        id: String,
        at: f64,
        before: u32,
        after: u32,
    ) -> Result<Vec<LogLine>, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let lines = self
                .app
                .logs()
                .lines_around(&id, at, before as usize, after as usize)?;
            Ok(lines_view(lines))
        })?
    }

    /// What was seen as plain text, to copy. Null from 8 MiB on: it is to be
    /// exported.
    pub fn log_text(&self, id: String) -> Result<Option<String>, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || Ok(self.app.logs().copy_text(&id)?))?
    }

    /// A player for a recording, at its start.
    pub fn open_log(&self, id: String, scrollback: u32) -> Result<LogPlayer, VaultError> {
        let gate = self.app.security().gate();
        super::security::access(&gate, false, || {
            let player = self.app.logs().player(&id, scrollback as usize)?;
            Ok(LogPlayer {
                player,
                access: self.app.security().gate(),
            })
        })?
    }
}

/// A recording played back into a terminal of its own.
#[frb(opaque)]
pub struct LogPlayer {
    player: Arc<Player>,
    access: Arc<openward_app::security::AccessGate>,
}

impl LogPlayer {
    /// Its terminal, to draw like any other (never to type into).
    #[frb(sync)]
    pub fn session(&self) -> TerminalSession {
        TerminalSession {
            term: self.player.terminal(),
            access: Arc::clone(&self.access),
        }
    }

    #[frb(sync)]
    pub fn duration(&self) -> f64 {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || self.player.duration()).unwrap_or_default()
    }

    /// False when it stops short (OpenWard closed suddenly).
    #[frb(sync)]
    pub fn complete(&self) -> bool {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || self.player.complete()).unwrap_or_default()
    }

    /// The moment to show it at first: its end, or what was on screen
    /// before the goodbye of what took it whole (tmux, Mosh).
    #[frb(sync)]
    pub fn opens_at(&self) -> f64 {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || self.player.opens_at()).unwrap_or_default()
    }

    /// All of it went by in full screen: it left no text and no commands.
    #[frb(sync)]
    pub fn full_screen(&self) -> bool {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || self.player.full_screen()).unwrap_or_default()
    }

    #[frb(sync)]
    pub fn markers(&self) -> Vec<LogMarker> {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || {
            self.player.markers().into_iter().map(marker_view).collect()
        })
        .unwrap_or_default()
    }

    #[frb(sync)]
    pub fn position(&self) -> f64 {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || self.player.position()).unwrap_or_default()
    }

    #[frb(sync)]
    pub fn playing(&self) -> bool {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || self.player.playing()).unwrap_or_default()
    }

    /// The screen as it was at `at` seconds. Off the UI thread: going back
    /// plays everything before again. Meanwhile, the rest of what there is
    /// here answers at once.
    pub fn seek(&self, at: f64) {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, false, || {
            self.player.seek(at);
        })
        .unwrap_or_default()
    }

    /// Plays on, `speed` times as fast (from the start, if at the end).
    #[frb(sync)]
    pub fn play(&self, speed: f64) {
        let gate = std::sync::Arc::clone(&self.access);
        super::security::access(&gate, true, || {
            self.player.play(speed);
        })
        .unwrap_or_default()
    }

    #[frb(sync)]
    pub fn pause(&self) {
        self.player.pause();
    }

    /// Lets go of the recording, for good: a jump going on gives up.
    #[frb(sync)]
    pub fn close(&self) {
        self.player.close();
    }
}
