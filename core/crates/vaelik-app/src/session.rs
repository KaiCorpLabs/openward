//! A terminal's session, from the connection to its end: the SSH, Telnet,
//! Mosh and serial ones, those of this machine, and the loop that brings a
//! dropped one back.

use std::sync::{Arc, Weak};
use std::time::{Duration, Instant};

use vaelik_pty::{Pty, Spawn};
use vaelik_vault::Vault;
use vaelik_vault::proto::{ItemId, Protocol, SerialLine};

use crate::alive::Timing;
use crate::connect::{self, Ctx, For};
use crate::events::{self, Event, EventSink, Failure, Persistence, Stage};
use crate::local::Local;
use crate::login::{NoRoom, Visit};
use crate::plan::{self, Plan, PlanError};
use crate::terminal::{Exit, Terminal};
use crate::tmux::{self, Probe, tmux_command, tmux_session_name, tmux_state};
use crate::{App, charset, local_sessions, logs, mosh, no_answer, reconnect, vault};

impl App {
    /// Connects `terminal` to a saved host; on a terminal that was
    /// connected before, it reconnects and keeps the screen. Returns at once:
    /// progress, questions and the outcome arrive on `sink`. It has a
    /// connection of its own, unless logging in to the host asks the person
    /// something: its terminals share one then, and what they wait for is
    /// asked once ([`crate::login`]).
    pub fn connect(
        &self,
        terminal: &Arc<Terminal>,
        host: ItemId,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        self.connect_to(terminal, Target::Host(host), sink, false, None)
    }

    /// Reattach only to the tmux session saved for this pane on app exit.
    pub fn resume_ssh(
        &self,
        terminal: &Arc<Terminal>,
        host: ItemId,
        name: &str,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        tmux::check_name(name)?;
        self.connect_to(terminal, Target::Host(host), sink, false, Some(name))
    }

    /// As [`App::connect`], over the connection to the host that is up
    /// already, if one is (another terminal's, an SFTP browser's, a
    /// tunnel's): a new shell, without logging in again. A reconnection
    /// goes by [`App::connect`].
    pub fn connect_reusing(
        &self,
        terminal: &Arc<Terminal>,
        host: ItemId,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        self.connect_to(terminal, Target::Host(host), sink, true, None)
    }

    /// As [`App::connect`], to an address that is not saved, with the
    /// default settings: by SSH or Telnet.
    pub fn connect_address(
        &self,
        terminal: &Arc<Terminal>,
        address: String,
        user: Option<String>,
        port: Option<u16>,
        protocol: Protocol,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        if protocol == Protocol::Serial {
            return Err(PlanError::NotSsh(address));
        }
        self.connect_to(
            terminal,
            Target::Address {
                address,
                user,
                port,
                protocol,
            },
            sink,
            false,
            None,
        )
    }

    /// Opens the serial port at `path` in `terminal`, as a host that is
    /// not saved. Returns at once: the outcome arrives on `sink`.
    pub fn open_serial(
        &self,
        terminal: &Arc<Terminal>,
        path: String,
        line: SerialLine,
        sink: Arc<dyn EventSink>,
    ) {
        let target = Target::Serial { path, line };
        // Only a host can fail to plan; this is not one.
        let _ = self.connect_to(terminal, target, sink, false, None);
    }

    fn connect_to(
        &self,
        terminal: &Arc<Terminal>,
        target: Target,
        sink: Arc<dyn EventSink>,
        reuse: bool,
        resume: Option<&str>,
    ) -> Result<(), PlanError> {
        let gate = self.security.gate();
        let permission = gate.read()?;

        if resume.is_none() {
            let serial = target.serial(&self.vault())?;
            if let Some(serial) = serial {
                self.open_serial_line(terminal, &target, serial, sink);
                return Ok(());
            }
        }
        // Checked now so that a plan that cannot run fails at once.
        let plan = target.plan(&self.vault(), &self.local)?;
        // A reconnection (by hand, too) leaves the tmux session there to
        // find it again under the same name. Its log is a new one.
        terminal.end_log_later(logs::End::Closed);
        terminal.detach();
        let hop = plan.hops.last().expect("a plan ends with its target");
        let address = log_address(plan.protocol, hop);
        let label = hop.label.clone();
        let begin = self.log_begin(&target, &label, address, &plan.term);
        let sink: Arc<dyn EventSink> = logs::LogSink::new(sink, &self.logs, terminal, begin);
        let mut ctx = self.ctx(&sink);
        ctx.hurry = Arc::clone(&terminal.hurry);
        let term = Arc::downgrade(terminal);
        let tmux = terminal.tmux_name(resume, tmux_session_name);
        let mut restoring = resume.is_some();
        let (mut plan, mut epoch) = (plan, permission.epoch());
        let task = self.runtime.spawn(async move {
            let mut reconnect = reconnect::Reconnect::new(restoring);
            let mut first = true;
            let mut made = ctx.live.watch();
            loop {
                made.mark_unchanged();
                if restoring && !plan.persistent {
                    return sink.send(Event::Closed {
                        exit_code: Some(0),
                        signal: None,
                        failure: None,
                    });
                }
                let (exit, failure, connected) = match plan.protocol {
                    Protocol::Telnet => telnet_session(&plan, &ctx, &term).await,
                    _ => session(&plan, &ctx, &term, &tmux, reuse && first, restoring).await,
                };
                first = false;
                // Reconnect an established tmux pane only to its own shell.
                restoring |=
                    connected && plan.persistent && term.upgrade().is_some_and(|t| t.in_tmux());
                let ended = reconnect::Ended {
                    failure,
                    connected,
                    epoch,
                };
                let again = reconnect.next(
                    &ctx,
                    ended,
                    || term.strong_count() > 0,
                    |vault| {
                        target
                            .plan(vault, &ctx.local)
                            .map_err(|e| reconnect::unplannable(e, target.host(), &label))
                    },
                    // Another terminal of the host got there: it is shared.
                    ctx.comes_up(&mut made, &plan, For::Pane),
                );
                match again.await {
                    Ok(next) => (plan, epoch) = next,
                    Err(failure) => {
                        return sink.send(Event::Closed {
                            exit_code: exit.code,
                            signal: exit.signal,
                            failure,
                        });
                    }
                }
            }
        });
        terminal.set_task(task);
        Ok(())
    }

    /// Opens a serial port (a saved host's, or one picked by hand) in
    /// `terminal`. Nothing comes back by itself if the cable is pulled: the
    /// session closes, saying so.
    fn open_serial_line(
        &self,
        terminal: &Arc<Terminal>,
        target: &Target,
        serial: SerialTarget,
        sink: Arc<dyn EventSink>,
    ) {
        terminal.end_log_later(logs::End::Closed);
        terminal.detach();
        terminal.set_coding(serial.coding);
        // A saved host's log names its port; one picked by hand says what
        // it is, for the log to open it again.
        let address = match target {
            Target::Host(_) => serial.path.clone(),
            _ => format!("serial://{}", serial.path),
        };
        let begin = self.log_begin(target, &serial.label, address, "xterm-256color");
        let sink: Arc<dyn EventSink> = logs::LogSink::new(sink, &self.logs, terminal, begin);
        let term = Arc::clone(terminal);
        self.runtime.spawn_blocking(move || {
            let started = Instant::now();
            let SerialTarget {
                label, path, line, ..
            } = serial;
            sink.send(Event::Route {
                hops: vec![label.clone()],
            });
            // Opened again (a reconnection): the last reader lets the port
            // go within a read's wait. Until then it is still ours, busy.
            let mut opened = vaelik_serial::open(&path, &line);
            for _ in 0..5 {
                if !matches!(opened, Err(vaelik_serial::OpenError::Busy(_))) {
                    break;
                }
                std::thread::sleep(vaelik_serial::READ_WAIT);
                opened = vaelik_serial::open(&path, &line);
            }
            let failure = |problem| Failure::Serial {
                port: path.clone(),
                problem,
            };
            let failure = match opened {
                Ok(port) => {
                    let connected = events::Connected {
                        user: None,
                        protocol: Protocol::Serial,
                        mosh: false,
                        agent_forward: false,
                        host: path.clone(),
                        port: 0,
                        kex: String::new(),
                        post_quantum: false,
                        cipher: String::new(),
                        host_key_algorithm: String::new(),
                        fingerprint: String::new(),
                        trust: events::Trust::Known,
                        hops: 1,
                        connect_ms: started.elapsed().as_secs_f64() * 1000.0,
                        shared: false,
                    };
                    match term.attach_serial(&path, port, connected, Arc::clone(&sink)) {
                        Ok(()) => return,
                        Err(e) => failure(events::SerialProblem::Other(e.to_string())),
                    }
                }
                Err(e) => failure(events::SerialProblem::of(&e)),
            };
            sink.send(Event::Closed {
                exit_code: None,
                signal: None,
                failure: Some(failure),
            });
        });
    }

    /// What the log of a connection to `target` (called `label`, at
    /// `address` as the log shows it) begins as.
    fn log_begin(&self, target: &Target, label: &str, address: String, term: &str) -> logs::Begin {
        let vault = self.vault();
        let (place, marking, system, record) = match target {
            Target::Host(id) => {
                let settings = vault.effective(*id).map(|e| e.settings).unwrap_or_default();
                let marking = match settings.environment {
                    Some(vault::proto::Environment::Mark(m)) => Some(logs::Marking {
                        name: m.name,
                        short: m.short,
                        color: m.color,
                    }),
                    _ => None,
                };
                let system = vault
                    .host(*id)
                    .ok()
                    .and_then(|h| h.system.as_ref().map(|s| s.code.clone()));
                (
                    logs::Place::Host(id.to_string()),
                    marking,
                    system,
                    settings.session_log.unwrap_or(false),
                )
            }
            Target::Address { .. } | Target::Serial { .. } => (
                logs::Place::Address(address.clone()),
                None,
                None,
                vault.device_defaults().session_log.unwrap_or(false),
            ),
        };
        logs::Begin {
            place,
            label: label.to_owned(),
            address,
            marking,
            system,
            tmux: false,
            record,
            cols: 0,
            rows: 0,
            term: term.to_owned(),
        }
    }

    /// Runs the user's shell (`program` `None`) or a program on this
    /// machine in `terminal`.
    pub fn open_local(
        &self,
        terminal: &Arc<Terminal>,
        program: Option<String>,
        sink: Arc<dyn EventSink>,
    ) -> anyhow::Result<()> {
        let gate = self.security.gate();
        let _permission = gate.read()?;

        terminal.close();
        self.attach_local(
            terminal,
            Spawn {
                program,
                ..Spawn::default()
            },
            sink,
            None,
        )
    }

    pub(crate) fn attach_local(
        &self,
        terminal: &Arc<Terminal>,
        spawn: Spawn,
        sink: Arc<dyn EventSink>,
        kept: Option<local_sessions::Kept>,
    ) -> anyhow::Result<()> {
        let size = terminal.size();
        let spawn = Spawn {
            cols: size.cols,
            rows: size.rows,
            cwd: Some(self.local.home.clone()),
            ..spawn
        };
        let (pty, reader) = match &kept {
            Some(kept) => kept.server.attach(&spawn)?,
            None => Pty::spawn(&spawn)?,
        };
        let begin = logs::Begin {
            place: logs::Place::Local,
            label: spawn.program.clone().unwrap_or_default(),
            address: "~".into(),
            marking: None,
            system: None,
            tmux: false,
            record: self.logs.config().record_local,
            cols: size.cols,
            rows: size.rows,
            term: "xterm-256color".into(),
        };
        let sink = logs::LogSink::new(sink, &self.logs, terminal, begin);
        terminal.new_shell();
        terminal.attach_pty(spawn, pty, reader, sink, kept)
    }
}

/// Where a session went, as its log says it: an address to be read again
/// and connected to, so an IPv6 one goes in brackets.
fn log_address(protocol: Protocol, hop: &plan::Hop) -> String {
    let host = if hop.address.contains(':') && !hop.address.starts_with('[') {
        format!("[{}]", hop.address)
    } else {
        hop.address.clone()
    };
    match protocol {
        Protocol::Telnet if hop.port == vault::TELNET_PORT => format!("telnet://{host}"),
        Protocol::Telnet => format!("telnet://{host}:{}", hop.port),
        _ if hop.port == 22 => format!("{}@{host}", hop.user),
        _ => format!("{}@{host}:{}", hop.user, hop.port),
    }
}

/// What a connection goes to.
pub(crate) enum Target {
    Host(ItemId),
    Address {
        address: String,
        user: Option<String>,
        port: Option<u16>,
        protocol: Protocol,
    },
    /// A serial port picked by hand.
    Serial {
        path: String,
        line: SerialLine,
    },
}

/// A serial port to open: a host's, or one picked by hand.
struct SerialTarget {
    label: String,
    path: String,
    line: SerialLine,
    coding: charset::Coding,
}

impl Target {
    /// The saved host it is, if it is one.
    pub fn host(&self) -> Option<ItemId> {
        match self {
            Self::Host(id) => Some(*id),
            _ => None,
        }
    }

    pub fn plan(&self, vault: &Vault, local: &Local) -> Result<Plan, PlanError> {
        match self {
            Self::Host(id) => Plan::for_host(vault, *id, local),
            Self::Address {
                address,
                user,
                port,
                protocol,
            } => Ok(Plan::for_address(
                address,
                user.clone(),
                *port,
                *protocol,
                local,
            )),
            Self::Serial { path, .. } => Err(PlanError::NotSsh(path.clone())),
        }
    }

    /// The serial port it is, if it is one.
    fn serial(&self, vault: &Vault) -> Result<Option<SerialTarget>, PlanError> {
        Ok(match self {
            Self::Host(id) => {
                let settings = vault.effective(*id)?.settings;
                if settings.protocol != Some(Protocol::Serial) {
                    return Ok(None);
                }
                let host = vault.host(*id)?;
                Some(SerialTarget {
                    label: host.label.clone(),
                    path: host.address.clone(),
                    coding: charset::Coding::of(&settings),
                    line: settings.serial.unwrap_or_default(),
                })
            }
            Self::Serial { path, line } => Some(SerialTarget {
                label: path.clone(),
                path: path.clone(),
                line: line.clone(),
                coding: charset::Coding::default(),
            }),
            Self::Address { .. } => None,
        })
    }
}

/// How long it takes to know that a server does not answer to one more
/// session on a connection, and does to the rest.
const LETS_IN: Duration = Duration::from_secs(15);

/// A Telnet session: the jumps by SSH, the target's plain stream, and
/// nothing to watch but the stream itself (Telnet has no keepalive of its
/// own).
async fn telnet_session(plan: &Plan, ctx: &Ctx, term: &Weak<Terminal>) -> Went {
    let sink = &ctx.sink;
    sink.send(Event::Route {
        hops: plan.hops.iter().map(|h| h.label.clone()).collect(),
    });
    let started = Instant::now();
    let (jumps, stream) = match connect::telnet(plan, ctx).await {
        Ok(opened) => opened,
        Err(failure) => return (Exit::default(), Some(failure), false),
    };
    let Some(pipe) = term.upgrade().map(|t| {
        t.set_coding(plan.coding);
        t.new_shell();
        t.pipe()
    }) else {
        return (Exit::default(), None, false);
    };
    let target = plan.hops.last().expect("a plan ends with its target");
    // Input goes to the server before anyone hears it is connected.
    let pump = pipe.pump_telnet(Box::new(stream), &plan.term, &target.label);
    drop(pipe);
    ctx.progress.connected(None);
    sink.send(Event::Connected(events::Connected {
        user: None,
        protocol: Protocol::Telnet,
        mosh: false,
        agent_forward: false,
        host: target.address.clone(),
        port: target.port,
        kex: String::new(),
        post_quantum: false,
        cipher: String::new(),
        host_key_algorithm: String::new(),
        fingerprint: String::new(),
        trust: events::Trust::Known,
        hops: plan.hops.len(),
        connect_ms: started.elapsed().as_secs_f64() * 1000.0,
        shared: false,
    }));
    let (exit, failure) = pump.await;
    // The jumps carried it: they go now.
    drop(jumps);
    (exit, failure, true)
}

/// How a session went: how its program ended, why the session did if not
/// for that, and whether it got as far as the shell.
type Went = (Exit, Option<Failure>, bool);

/// One connection, from the first hop to the shell closing. With `reuse`, over
/// one that is up if there is any.
async fn session(
    plan: &Plan,
    ctx: &Ctx,
    term: &Weak<Terminal>,
    tmux: &str,
    reuse: bool,
    restoring: bool,
) -> Went {
    ctx.sink.send(Event::Route {
        hops: plan.hops.iter().map(|h| h.label.clone()).collect(),
    });
    let what = if reuse { For::Session } else { For::Pane };
    let mut round = 0;
    loop {
        round += 1;
        let (live, new) = match connect::over(plan, ctx, what).await {
            Ok(made) => made,
            Err(failure) => return (Exit::default(), Some(failure), false),
        };
        if new {
            ctx.learn_systems(plan, &live);
        }
        // Over one that was asked for as it is, its tunnels are there.
        if new || !reuse {
            ctx.autostart(plan, &live);
        }
        let visit = Visit::new(plan, ctx, (live, new), round);
        let went = if restoring {
            shell(plan, ctx, term, tmux, visit, TmuxMode::Restore).await
        } else if let Some(server) = &plan.mosh {
            mosh_session(plan, ctx, term, tmux, visit, server).await
        } else {
            let mode = if plan.persistent {
                TmuxMode::Enabled
            } else {
                TmuxMode::Off
            };
            shell(plan, ctx, term, tmux, visit, mode).await
        };
        // The server did not let it in there: over another connection.
        if let Ok(went) = went {
            return went;
        }
    }
}

/// The session over Mosh, on a connection that is up: SSH starts the
/// server, then `mosh-client` takes over in the terminal's PTY and the
/// connection goes. Without Mosh here or there, or without UDP, the
/// session goes on over this same connection, in tmux.
async fn mosh_session(
    plan: &Plan,
    ctx: &Ctx,
    term: &Weak<Terminal>,
    tmux: &str,
    visit: Visit,
    server: &str,
) -> Result<Went, NoRoom> {
    use events::MoshFallback;
    let sink = &ctx.sink;
    let last = plan.hops.len() - 1;
    let target_hop = &plan.hops[last];
    sink.send(Event::Stage {
        hop: last,
        hops: plan.hops.len(),
        label: target_hop.label.clone(),
        stage: Stage::OpeningShell,
    });
    let over_ssh = |visit, reason| {
        sink.send(Event::MoshFallback { reason });
        shell(plan, ctx, term, tmux, visit, TmuxMode::Enabled)
    };
    let Some(client) = vaelik_ssh::client::find_program("mosh-client").await else {
        return over_ssh(visit, MoshFallback::NoClient).await;
    };
    // When SSH went straight to the server, it listens where SSH came in and
    // the packets go to that same address: its name may have others. Through
    // jumps, a proxy or a command, it listens everywhere, as the packets come
    // from outside.
    let peer = visit.live().target().peer();
    let command = mosh::server_command(server, peer.is_some());
    let started = tokio::time::timeout(
        mosh::SERVER_START,
        (visit.live().target()).exec_until(&command, |out| mosh::connect_line(out).is_some()),
    )
    .await;
    let (port, key) = match started {
        Ok(Ok(out)) => match mosh::connect_line(&out.text()) {
            Some(found) => found,
            None if visit.is_hung_up().await => return Err(NoRoom),
            None => {
                let problem = mosh::server_problem(&out.text(), out.status);
                return over_ssh(visit, problem).await;
            }
        },
        Ok(Err(e)) if visit.was_refused(&e) || visit.is_hung_up().await => return Err(NoRoom),
        Ok(Err(e)) => return over_ssh(visit, MoshFallback::Other(e.full())).await,
        Err(_) => {
            let silent = no_answer(mosh::SERVER_START);
            return over_ssh(visit, MoshFallback::Other(silent)).await;
        }
    };
    let to = match peer {
        Some(peer) => Some(peer),
        None => mosh::look_up(&target_hop.address, port).await,
    };
    let Some(to) = to else {
        return over_ssh(visit, MoshFallback::NoUdp).await;
    };
    let Some(t) = term.upgrade() else {
        return Ok((Exit::default(), None, false));
    };
    let size = t.size();
    // mosh-client and mosh-server speak UTF-8 between them, whatever the
    // host's settings say.
    t.set_coding(plan.coding.utf8());
    t.new_shell();
    let run = t.run_program(
        Spawn {
            program: Some(client.display().to_string()),
            args: vec![mosh::client_address(to), port.to_string()],
            env: vec![("MOSH_KEY".into(), key)],
            cols: size.cols,
            rows: size.rows,
            ..Spawn::default()
        },
        mosh::CONNECTION_FAILED,
        || {
            let mut connected = visit.connected();
            connected.mosh = true;
            connected.agent_forward = false;
            // The connection goes, and the next session logs in.
            connected.shared = false;
            ctx.progress.connected(target_hop.keepalive);
            sink.send(Event::Connected(connected));
        },
    );
    drop(t);
    let mut program = match run {
        Ok(program) => program,
        Err(e) => return over_ssh(visit, MoshFallback::Other(format!("{e:#}"))).await,
    };
    // The connection stays while the first packets may still not come:
    // without them, the session goes on over it.
    match mosh::client_start(&mut program, || sink.send(Event::MoshUp)).await {
        // It ended early (it could not start, or the user left at once).
        mosh::ClientStart::Exited(code) => return Ok((ended_with(code), None, true)),
        // Nothing came back over UDP.
        mosh::ClientStart::NoUdp => {
            // Not detach: that would end this very session.
            if let Some(t) = term.upgrade() {
                t.end_program();
            }
            return over_ssh(visit, MoshFallback::NoUdp).await;
        }
        mosh::ClientStart::KeepMosh => {}
    }
    // Mosh has it now: the connection goes, unless something else uses it.
    drop(visit);
    let code = program.exited.await.ok().flatten();
    Ok((ended_with(code), None, true))
}

/// How a program ended that left `code`.
fn ended_with(code: Option<u32>) -> Exit {
    Exit { code, signal: None }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum TmuxMode {
    Off,
    Enabled,
    Restore,
}

/// The shell on a connection that is up, optionally inside tmux.
async fn shell(
    plan: &Plan,
    ctx: &Ctx,
    term: &Weak<Terminal>,
    tmux: &str,
    visit: Visit,
    mode: TmuxMode,
) -> Result<Went, NoRoom> {
    let live = Arc::clone(visit.live());
    let sink = &ctx.sink;
    let Some(pipe) = term.upgrade().map(|t| {
        t.set_coding(plan.coding);
        // tmux paints its own again.
        if mode != TmuxMode::Restore {
            t.new_shell();
        }
        t.pipe()
    }) else {
        return Ok((Exit::default(), None, false));
    };
    let last = plan.hops.len() - 1;
    let target_hop = &plan.hops[last];
    sink.send(Event::Stage {
        hop: last,
        hops: plan.hops.len(),
        label: target_hop.label.clone(),
        stage: Stage::OpeningShell,
    });
    let target = live.target();
    let lost = || {
        let failure = Failure::lost(target_hop.label.clone());
        Ok((Exit::default(), Some(failure), false))
    };
    let persistence = if mode != TmuxMode::Off {
        let mut checked = tmux_state(&live, tmux).await;
        if matches!(checked, Probe::Late) && mode == TmuxMode::Enabled {
            // Without tmux the next cut takes the work with it: a server
            // that is only slow is asked twice.
            checked = tmux_state(&live, tmux).await;
        }
        // It may not be busy, but one that says nothing to one session more.
        if matches!(checked, Probe::Late)
            && visit.has_others()
            && let Ok(Err(e @ vaelik_ssh::Error::NoMoreSessions)) =
                tokio::time::timeout(LETS_IN, target.lets_in()).await
        {
            checked = Probe::NoRoom(e);
        }
        // Refused here, it would be again for the shell.
        if let Probe::NoRoom(e) = &checked
            && visit.was_refused(e)
        {
            return Err(NoRoom);
        }
        let state = match (checked, mode) {
            (Probe::Gone, _) if visit.was_hung_up() => return Err(NoRoom),
            (Probe::Gone, _) => return lost(),
            (Probe::Told(Persistence::Resumed), _) => Persistence::Resumed,
            // It ended on the server: so does the tab.
            (Probe::Told(_), TmuxMode::Restore) => return Ok((ended_with(Some(0)), None, false)),
            // Nothing says that it did: asked again later.
            (Probe::Late | Probe::Odd | Probe::NoRoom(_), TmuxMode::Restore) => return lost(),
            (checked, _) => checked.persistence(),
        };
        sink.send(Event::Persistent {
            session: tmux.to_owned(),
            state,
        });
        Some(state)
    } else {
        None
    };
    let in_tmux = matches!(persistence, Some(Persistence::New | Persistence::Resumed));
    let size = pipe.size();
    let (cols, rows) = (u32::from(size.cols), u32::from(size.rows));
    let opening = async {
        let mut channel = if in_tmux {
            let command = if mode == TmuxMode::Restore {
                format!("sh -c 'exec tmux attach-session -t ={tmux}'")
            } else {
                tmux_command(tmux)
            };
            target
                .command_with(
                    &command,
                    &plan.term,
                    cols,
                    rows,
                    &plan.env,
                    plan.agent_forward,
                )
                .await?
        } else {
            target
                .shell_with(&plan.term, cols, rows, &plan.env, plan.agent_forward)
                .await?
        };
        if visit.has_others() {
            // The terminal, and what runs on it.
            channel.is_let_in(2).await?;
        }
        Ok::<_, vaelik_ssh::Error>(channel)
    };
    // Nobody watches the connection yet, and a server that went silent
    // would keep this waiting.
    let silence = async {
        match Timing::from_keepalive(target_hop.keepalive) {
            Some(t) => live.watch(None, t, |_| {}).await,
            None => std::future::pending().await,
        }
    };
    let opened = tokio::select! {
        opened = opening => opened,
        silent = silence => {
            live.mark_lost();
            let failure = Failure::silent(target_hop.label.clone(), silent);
            return Ok((Exit::default(), Some(failure), false));
        }
    };
    let channel = match opened {
        Ok(channel) => channel,
        Err(e) if visit.was_refused(&e) => return Err(NoRoom),
        Err(e) => {
            // Cut in between: the next try may well get there.
            if live.is_gone().await {
                return if visit.was_hung_up() {
                    Err(NoRoom)
                } else {
                    lost()
                };
            }
            let failure = if matches!(e, vaelik_ssh::Error::NoAnswer(_)) {
                Failure::network(target_hop.label.clone(), &e)
            } else {
                Failure::Other(format!("opening the shell: {}", e.full()))
            };
            return Ok((Exit::default(), Some(failure), false));
        }
    };
    // Closing the tab ends the tmux session too; a cut does not.
    if in_tmux && let Some(t) = term.upgrade() {
        let weak = Arc::downgrade(&live);
        let name = tmux.to_owned();
        t.set_forget(move || {
            if let Some(live) = weak.upgrade() {
                let name = name.clone();
                live.runtime()
                    .clone()
                    .spawn(async move { tmux::clear_history(live.target(), &name).await });
            }
        });
        let weak = Arc::downgrade(&live);
        let name = tmux.to_owned();
        t.set_closer(move || {
            let live = weak.upgrade()?;
            Some(
                live.runtime()
                    .clone()
                    .spawn(async move { tmux::end_session(live.target(), &name).await }),
            )
        });
    }
    // Input goes to the shell before anyone hears it is connected.
    let pump = pipe.pump_ssh(channel, size, &target_hop.label);
    let activity = pipe.activity();
    drop(pipe);
    ctx.progress.connected(target_hop.keepalive);
    sink.send(Event::Connected(visit.connected()));
    let watching = async {
        match Timing::from_keepalive(target_hop.keepalive) {
            Some(t) => {
                let health = live.watch(Some(&activity), t, |h| sink.send(Event::Health(h)));
                // Each jump host is asked as often, to tell which part of
                // the route is slow.
                let hops = async {
                    if !live.has_jumps() {
                        return std::future::pending().await;
                    }
                    let mut every = tokio::time::interval(t.every);
                    every.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
                    loop {
                        every.tick().await;
                        let rtt_ms = live.jump_rtts(t.stalled_after).await;
                        sink.send(Event::Hops { rtt_ms });
                    }
                };
                tokio::select! {
                    silent = health => silent,
                    never = hops => never,
                }
            }
            None => std::future::pending().await,
        }
    };
    let (exit, failure) = tokio::select! {
        ended = pump => ended,
        silent = watching => {
            live.mark_lost();
            let failure = Failure::silent(target_hop.label.clone(), silent);
            (Exit::default(), Some(failure))
        }
    };
    // The connection closes now, unless something else still uses it.
    Ok((exit, failure, true))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_address_of_a_log_can_be_read_again() {
        use vault::proto::parse_stored_target;
        let local = Local::from_env();
        let written = |protocol, address: &str, port| {
            let plan = Plan::for_address(address, Some("ops".into()), port, protocol, &local);
            let text = log_address(protocol, plan.hops.last().unwrap());
            let read = parse_stored_target(&text).unwrap();
            assert_eq!((read.protocol, read.port), (protocol, port), "{text}");
            assert_eq!(read.host, address.trim_matches(['[', ']']), "{text}");
            text
        };
        let (ssh, telnet) = (Protocol::Ssh, Protocol::Telnet);
        for (protocol, address, port, text) in [
            (ssh, "2001:db8::1", None, "ops@[2001:db8::1]"),
            (ssh, "2001:db8::1", Some(2222), "ops@[2001:db8::1]:2222"),
            (telnet, "2001:db8::1", None, "telnet://[2001:db8::1]"),
            (telnet, "::1", Some(2323), "telnet://[::1]:2323"),
            // Saved with them.
            (ssh, "[::1]", Some(2222), "ops@[::1]:2222"),
            (ssh, "web.example.com", None, "ops@web.example.com"),
            (telnet, "192.0.2.1", Some(2323), "telnet://192.0.2.1:2323"),
        ] {
            assert_eq!(written(protocol, address, port), text);
        }
        // The user some gateways want.
        let user = Some("admin:web".to_owned());
        let plan = Plan::for_address("warpgate", user.clone(), Some(2222), ssh, &local);
        let text = log_address(ssh, plan.hops.last().unwrap());
        assert_eq!(text, "admin:web@warpgate:2222");
        assert_eq!(parse_stored_target(&text).unwrap().user, user);
    }
}
