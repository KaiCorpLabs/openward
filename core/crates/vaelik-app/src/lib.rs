//! What the UI asks of the core, and nothing about how it is drawn
//! (ARCHITECTURE §3.2; `arveil-app` in Arveil).
//!
//! [`App`] owns the vault and the runtime SSH runs on. It turns a saved
//! host into a connection plan ([`plan`]), runs it asking the user what it
//! needs through events ([`events`]), and gives back a [`Terminal`] to draw
//! and type into. No secret is kept: passphrases and passwords live as long
//! as the attempt that uses them.

pub mod alive;
pub mod backups;
pub mod charset;
pub mod enclave;
pub mod events;
pub mod highlight;
pub mod import;
pub mod keychain;
pub mod keys;
pub mod known;
pub mod library;
pub mod local;
pub mod logs;
pub mod plan;
pub mod programs;
pub mod protected;
pub mod quarantine;
mod reconnect;
pub mod security;
pub mod sftp;
pub mod snippets;
pub mod start_over;
pub mod terminal;
pub mod tunnels;
pub mod vault_keys;

mod connect;
mod live;
mod local_sessions;
mod login;
mod mosh;
mod private_file;
mod screen_history;
mod system;
#[cfg(test)]
mod test_host;
mod tmux;
mod way_out;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, Weak};
use std::time::{Duration, Instant};

use vaelik_import::ssh_config::{Paths, SshConfig};
use vaelik_pty::{Pty, Spawn};
use vaelik_vault::Vault;
use vaelik_vault::proto::{ItemId, Protocol, SerialLine};

pub use events::{Answer, Event, EventSink, Failure, Prompt};
pub use local::Local;
pub use logs::Logs;
pub use plan::{Plan, PlanError};
pub use sftp::{Sftp, Site};
pub use terminal::{LogState, Terminal};
pub use tunnels::{ListenScope, Refused, RefusedWhy, TunnelError, TunnelState};
pub use vaelik_serial::{PortInfo, ports as serial_ports};
pub use vaelik_sftp as files;
pub use vaelik_vault as vault;

use alive::Timing;
use connect::{Ctx, For, lock};
use events::{Persistence, Prompts, Stage};
use live::{Live, Registry};
use login::{Logins, NoRoom, Visit};
use terminal::Exit;
use tunnels::Tunnels;
use vaelik_sftp::{Request, Transfers};

/// Scrollback lines when settings say nothing.
pub const DEFAULT_SCROLLBACK: usize = 10_000;
/// How long an app that is let go waits for a disk that does not answer.
const DISK_WAIT: Duration = Duration::from_secs(4);

pub struct App {
    data_dir: PathBuf,
    local_clients: Mutex<std::collections::HashMap<String, Weak<local_sessions::LocalServer>>>,
    vault: Arc<Mutex<Vault>>,
    security: Arc<security::VaultSession>,
    protected: Arc<protected::Files>,
    local: Local,
    /// What talks to security keys: the one plugged in, by default.
    security_keys: Mutex<Arc<dyn vaelik_fido::Authenticator>>,
    enclave: Mutex<Arc<dyn enclave::Backend>>,
    prompts: Arc<Prompts>,
    live: Arc<Registry>,
    logins: Arc<Logins>,
    links: Arc<sftp::Links>,
    transfers: Transfers,
    tunnels: Arc<Tunnels>,
    logs: Arc<Logs>,
    runtime: tokio::runtime::Runtime,
}

struct ProtectedResources {
    files: Arc<protected::Files>,
    logs: Arc<Logs>,
}
impl security::Protected for ProtectedResources {
    fn before_encrypt(&self) -> vault::Result<()> {
        // Those of the tabs just closed are about to end.
        self.logs.settle();
        // What they are writing would stay in the clear.
        if self.logs.recording() {
            return Err(vault::Refusal::SessionsOpen.into());
        }
        Ok(())
    }
    fn encrypting(&self) -> vault::Result<security::Barrier> {
        // First: once it is seen that nothing is recorded, nothing begins.
        let barrier = self.logs.begin_encrypting();
        self.before_encrypt()?;
        Ok(Box::new(barrier))
    }
    /// The keys, and the barrier that keeps older versions from writing
    /// these files in the clear, are the vault's: without them it does not
    /// open. A file that is damaged is only set aside.
    fn unlock(&self, vault: &Vault) -> vault::Result<()> {
        vault.require_protected_storage()?;
        let key = vault.local_data_key()?;
        self.logs.unlock_private(|| {
            self.files.bind(key);
            self.files.migrate_documents();
        });
        Ok(())
    }
    fn lock(&self) {
        self.logs.lock_private(|| self.files.lock());
    }
}

fn lock_if_idle(security: &security::VaultSession, prompts: &Prompts) -> vault::Result<bool> {
    let locked = security.enforce_idle()?;
    if locked {
        prompts.cancel_all();
    }
    Ok(locked)
}

/// Whoever opens this folder next finds in it what was saved.
impl Drop for App {
    fn drop(&mut self) {
        let begun = Instant::now();
        self.protected.settle_within(DISK_WAIT);
        // The tabs just closed, whose recordings end on threads of their own.
        self.logs
            .settle_within(DISK_WAIT.saturating_sub(begun.elapsed()));
    }
}

impl App {
    /// Opens (or creates) the app's data in `data_dir`, for the current user.
    pub fn open(data_dir: &Path) -> anyhow::Result<Self> {
        Self::open_as(data_dir, Local::from_env())
    }

    /// As [`App::open`], for a given local user (tests).
    pub fn open_as(data_dir: &Path, local: Local) -> anyhow::Result<Self> {
        let data_dir = create_private_dir(data_dir)?;
        start_over::apply(&data_dir)?;
        let security = Arc::new(security::VaultSession::open(&data_dir.join("vault.db"))?);
        let vault = security.vault();
        let protected = protected::Files::new(
            &data_dir,
            security.status().phase != security::Phase::Legacy,
        );
        let logs = Logs::open_protected(
            &data_dir.join("logs"),
            logs::Config::default(),
            Arc::clone(&protected),
        )?;
        security.protect(Arc::new(ProtectedResources {
            files: Arc::clone(&protected),
            logs: Arc::clone(&logs),
        }));
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("vaelik-net")
            .enable_all()
            .build()?;
        let prompts = Arc::new(Prompts::default());
        let idle_security = Arc::clone(&security);
        let idle_prompts = Arc::clone(&prompts);
        runtime.spawn(async move {
            loop {
                idle_security.may_lock().await;
                // Not until it is due: this clock may stop while the computer
                // sleeps, and that time counts.
                tokio::time::sleep(Duration::from_secs(1)).await;
                lock_if_idle(&idle_security, &idle_prompts).unwrap_or(false);
            }
        });
        Ok(Self {
            data_dir,
            local_clients: Mutex::default(),
            vault,
            security,
            protected,
            local,
            security_keys: Mutex::new(default_security_keys()),
            enclave: Mutex::new(Arc::new(enclave::System)),
            prompts,
            live: Arc::default(),
            logins: Arc::default(),
            links: Arc::default(),
            transfers: Transfers::new(runtime.handle().clone()),
            tunnels: Arc::new(Tunnels::new(runtime.handle().clone())),
            logs,
            runtime,
        })
    }

    pub fn protected(&self) -> &Arc<protected::Files> {
        &self.protected
    }
    pub fn security(&self) -> &Arc<security::VaultSession> {
        &self.security
    }
    pub fn lock_vault(&self) -> vault::Result<()> {
        self.security.lock()?;
        self.prompts.cancel_all();
        Ok(())
    }

    /// Locks now if it has gone unused for as long as was chosen: what the
    /// app looks at every second, asked for at once.
    pub fn lock_if_idle(&self) -> vault::Result<bool> {
        lock_if_idle(&self.security, &self.prompts)
    }

    /// The session logs.
    pub fn logs(&self) -> &Arc<Logs> {
        &self.logs
    }

    /// The vault, locked while the guard lives: keep it short.
    pub fn vault(&self) -> MutexGuard<'_, Vault> {
        lock(&self.vault)
    }

    pub fn local(&self) -> &Local {
        &self.local
    }

    pub fn plan(&self, host: ItemId) -> Result<Plan, PlanError> {
        Plan::for_host(&self.vault(), host, &self.local)
    }

    /// A new terminal, not connected to anything yet.
    pub fn terminal(&self, cols: u16, rows: u16, scrollback: usize) -> Arc<Terminal> {
        Terminal::new(cols, rows, scrollback)
    }

    /// Connects `terminal` to a saved host; on a terminal that was
    /// connected before, it reconnects and keeps the screen. Returns at once:
    /// progress, questions and the outcome arrive on `sink`. It has a
    /// connection of its own, unless logging in to the host asks the person
    /// something: its terminals share one then, and what they wait for is
    /// asked once ([`login`]).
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

    /// Talks to security keys with `keys` from now on (a software key in
    /// tests).
    pub fn set_security_keys(&self, keys: Arc<dyn vaelik_fido::Authenticator>) {
        *lock(&self.security_keys) = keys;
    }

    /// What talks to security keys now.
    pub fn security_keys(&self) -> Arc<dyn vaelik_fido::Authenticator> {
        Arc::clone(&lock(&self.security_keys))
    }

    /// Replace the native backend for tests/embedders, never from the UI.
    pub fn set_enclave(&self, backend: Arc<dyn enclave::Backend>) {
        *lock(&self.enclave) = backend;
    }
    pub fn enclave(&self) -> Arc<dyn enclave::Backend> {
        Arc::clone(&lock(&self.enclave))
    }

    fn ctx(&self, sink: &Arc<dyn EventSink>) -> Ctx {
        Ctx {
            vault: Arc::clone(&self.vault),
            security: Arc::clone(&self.security),
            local: self.local.clone(),
            security_keys: self.security_keys(),
            enclave: self.enclave(),
            prompts: Arc::clone(&self.prompts),
            sink: Arc::clone(sink),
            live: Arc::clone(&self.live),
            logins: Arc::clone(&self.logins),
            login: None,
            tunnels: Arc::clone(&self.tunnels),
            transfers: self.transfers.clone(),
            runtime: self.runtime.handle().clone(),
            unattended: None,
            progress: Arc::default(),
            hurry: Arc::default(),
        }
    }

    /// Called (from any thread) when a tunnel opens, closes, fails, or a
    /// local tunnel's connections change: when to ask [`App::tunnels`].
    pub fn watch_tunnels(&self, wake: terminal::Waker) {
        self.tunnels.set_waker(wake);
    }

    /// Called (from any thread) whenever the vault changes: from the UI, an
    /// import, or the core itself (a system learned, a key trusted). What
    /// shows items reads them again then.
    pub fn watch_vault(&self, wake: terminal::Waker) {
        self.security.watch_vault(wake);
    }

    /// Every saved tunnel with its host's label and its state now, by
    /// label.
    pub fn tunnels(&self) -> Vec<TunnelInfo> {
        let states = self.tunnels.states();
        let vault = self.vault();
        vault
            .port_forwards()
            .into_iter()
            .map(|(id, f)| TunnelInfo {
                id,
                rev: vault.get(id).map_or(0, |i| i.rev),
                host_label: vault
                    .host(f.host)
                    .map(|h| h.label.clone())
                    .unwrap_or_default(),
                spec: f.clone(),
                scope: tunnels::listen_scope(f),
                state: states.get(&id).cloned().unwrap_or(TunnelState::Closed),
            })
            .collect()
    }

    /// How many tunnels are open or coming back by themselves. Not which:
    /// this does not ask the vault.
    pub fn open_tunnels(&self) -> usize {
        self.tunnels
            .states()
            .values()
            .filter(|s| {
                matches!(
                    s,
                    TunnelState::Open { .. } | TunnelState::Reconnecting { waiting: false }
                )
            })
            .count()
    }

    /// Opens a saved tunnel over its host's connection, connecting if none
    /// is up (questions and the outcome of that arrive on `sink`, which
    /// gets `Connected` once it listens). Returns at once. It is open until
    /// it is closed: after a cut it comes back by itself, asking nothing.
    pub fn open_tunnel(&self, id: ItemId, sink: Arc<dyn EventSink>) -> Result<(), PlanError> {
        let gate = self.security.gate();
        let permission = gate.read()?;

        let spec = self.vault().port_forward(id)?.clone();
        let plan = Plan::for_host(&self.vault(), spec.host, &self.local)?.ssh()?;
        // Tells the sink how it ended, however it does.
        let outcome = tunnels::Outcome::new(&sink);
        let Some(opening) = self.tunnels.begin(id, Some(spec.host)) else {
            // Open or opening already: nothing to do here.
            return Ok(());
        };
        let ticket = opening.ticket();
        let made = (plan, permission.epoch());
        let ctx = self.ctx(&sink);
        let task = self
            .runtime
            .spawn(tunnels::open(ctx, (id, spec), opening, made, outcome));
        self.tunnels.set_task(id, ticket, task.abort_handle());
        Ok(())
    }

    /// Deletes an item from the vault. A tunnel, or a host's tunnels (they
    /// go with it), close first.
    pub fn delete(&self, id: ItemId) -> vault::Result<()> {
        let tunnels: Vec<ItemId> = self
            .vault()
            .port_forwards()
            .into_iter()
            .filter(|(fid, f)| *fid == id || f.host == id)
            .map(|(fid, _)| fid)
            .collect();
        self.vault().delete(id)?;
        for t in tunnels {
            self.tunnels.forget(t);
        }
        Ok(())
    }

    /// Brings back the last host, group, snippet or tunnel deleted (see
    /// [`Vault::undo_delete`]). Tunnels come back closed.
    pub fn undo_delete(&self, id: ItemId) -> vault::Result<()> {
        self.vault().undo_delete(id)
    }

    /// Tells the system of a saved host again over its connection, if one
    /// is up (as when it starts reading `/etc/os-release`), and stores it
    /// if it changed. False when there is no connection: it is told on the
    /// next one.
    async fn learn_system(&self, host: ItemId) -> anyhow::Result<bool> {
        let plan = self.plan(host)?.ssh()?;
        let Some(live) = connect::reusable(&plan, &self.live, &self.vault, &self.security) else {
            return Ok(false);
        };
        let vault = Arc::clone(&self.vault);
        self.runtime
            .spawn(async move { connect::learn_systems(&vault, &plan, &live).await })
            .await?;
        Ok(true)
    }

    /// From now on, reads a host's `/etc/os-release` after connecting (its
    /// own setting), and now over its connection if one is up. False when
    /// there is none: it is read on the next one.
    pub async fn read_os_release(&self, host: ItemId) -> anyhow::Result<bool> {
        {
            let mut vault = self.vault();
            let mut h = vault.host(host)?.clone();
            if h.settings.read_os_release != Some(true) {
                h.settings.read_os_release = Some(true);
                let rev = vault.get(host).map_or(0, |item| item.rev);
                vault.update(host, rev, vault::proto::Data::Host(h))?;
            }
        }
        self.learn_system(host).await
    }

    /// Reads `/etc/os-release` after connecting to the hosts that do not
    /// say otherwise (their own setting, a group's), on this device only.
    pub fn set_read_os_release_everywhere(&self, on: bool) {
        let mut vault = self.vault();
        let mut device = vault.device_defaults().clone();
        device.read_os_release = on.then_some(true);
        vault.set_device_defaults(device);
    }

    /// Records the session log of the hosts that do not say otherwise
    /// (their own setting, a group's) and of addresses typed by hand, on
    /// this device only.
    pub fn set_session_log_everywhere(&self, on: bool) {
        let mut vault = self.vault();
        let mut device = vault.device_defaults().clone();
        device.session_log = on.then_some(true);
        vault.set_device_defaults(device);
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

    /// Closes a tunnel; its connection goes too unless something else uses
    /// it.
    pub fn close_tunnel(&self, id: ItemId) {
        self.tunnels.close(id);
    }

    /// A free port here near `port`, to offer to a tunnel that cannot
    /// listen on that one at `address`.
    pub fn free_port_near(&self, address: Option<&str>, port: u16) -> Option<u16> {
        tunnels::free_port_near(address, port)
    }

    /// What would keep a tunnel from listening there right now, if anything.
    pub fn listen_problem(&self, address: Option<&str>, port: u16) -> Option<TunnelError> {
        tunnels::listen_problem(address, port)
    }

    /// A new SFTP browser, not connected yet.
    pub fn sftp(&self) -> Arc<Sftp> {
        Sftp::new(self.runtime.handle().clone())
    }

    /// Connects an SFTP browser to a saved host: over a terminal's
    /// connection to it if one is up, otherwise on its own. Events as for
    /// [`App::connect`]; `Connected` means it can browse.
    pub fn connect_sftp(
        &self,
        sftp: &Arc<Sftp>,
        host: ItemId,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        self.connect_sftp_to(sftp, Target::Host(host), sink)
    }

    /// As [`App::connect_sftp`], to an address that is not saved.
    pub fn connect_sftp_address(
        &self,
        sftp: &Arc<Sftp>,
        address: String,
        user: Option<String>,
        port: Option<u16>,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        let target = Target::Address {
            address,
            user,
            port,
            protocol: Protocol::Ssh,
        };
        self.connect_sftp_to(sftp, target, sink)
    }

    fn connect_sftp_to(
        &self,
        sftp: &Arc<Sftp>,
        target: Target,
        sink: Arc<dyn EventSink>,
    ) -> Result<(), PlanError> {
        let gate = self.security.gate();
        let permission = gate.read()?;

        let plan = target.plan(&self.vault(), &self.local)?.ssh()?;
        let epoch = permission.epoch();
        drop(permission);
        let label = plan.hops.last().map_or("", |h| h.label.as_str());
        let link = self.links.get(&plan, label, |live| {
            connect::reusable_live(&plan, live, &self.vault, &self.security)
        });
        let (label, local) = (label.to_owned(), self.local.clone());
        let plan_of = move |vault: &Vault| {
            target
                .plan(vault, &local)
                .and_then(Plan::ssh)
                .map_err(|e| reconnect::unplannable(e, target.host(), &label))
        };
        let place = sftp::Place::new(sftp, Arc::clone(&self.links), link);
        sftp::start(sftp, (plan, epoch), plan_of, place, self.ctx(&sink));
        Ok(())
    }

    /// The transfer queue, every browser's.
    pub fn transfers(&self) -> &Transfers {
        &self.transfers
    }

    /// Queues a copy from or to the server at `site`; it goes on if the browser
    /// closes, and on no other server.
    pub fn transfer(&self, site: &Site, request: Request) -> u64 {
        self.transfers.add(site.link(), request)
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

    fn attach_local(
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

    /// Answers a [`Prompt`]; false if nothing waits for it any more.
    pub fn answer(&self, prompt: u64, answer: Answer) -> bool {
        let gate = self.security.gate();
        let Ok(_permission) = gate.read() else {
            return false;
        };

        self.prompts.answer(prompt, answer)
    }

    /// Trusts a host key the user has checked, as after a
    /// [`Failure::HostKeyChanged`]. It replaces the old key of the same type.
    /// The trusted host keys, Vaelik's and those of `~/.ssh/known_hosts`,
    /// that match `query` (all of them when it is empty).
    pub fn known_hosts(&self, query: &str) -> Vec<known::KnownEntry> {
        // The vault's part first: the file and the matching go without it.
        let ours = known::Ours::of(&self.vault());
        known::known_hosts(ours, &self.local.known_hosts_file(), query)
    }

    /// How many trusted host keys there are, as [`App::known_hosts`] would
    /// list them with no query: cheap, for a counter.
    pub fn known_host_count(&self) -> usize {
        let ours = known::Ours::of(&self.vault());
        known::known_host_count(&ours, &self.local.known_hosts_file())
    }

    /// Forgets a trusted key: Vaelik's, or the line of `~/.ssh/known_hosts`
    /// that still reads `text` (keeping a copy in `known_hosts.old`).
    pub fn forget_known_host(&self, source: known::KnownSource, text: &str) -> anyhow::Result<()> {
        match source {
            known::KnownSource::Vaelik { id, .. } => self.vault().delete(id)?,
            known::KnownSource::File { line } => {
                known::forget_line(&self.local.known_hosts_file(), line, text)?
            }
        }
        Ok(())
    }

    pub fn trust_host_key(&self, host: &str, port: u16, key: &str) -> vaelik_vault::Result<()> {
        self.rotate_host_key(host, port, key, &[])
    }

    /// Rotation after reviewing a changed-key failure. `previous` carries
    /// the keys from that attempt's actual OpenSSH files (including custom
    /// per-host files); Vaelik never rewrites those external sources.
    pub fn rotate_host_key(
        &self,
        host: &str,
        port: u16,
        key: &str,
        previous: &[String],
    ) -> vaelik_vault::Result<()> {
        use vaelik_ssh::known_hosts::{KnownHosts, Unknown, Verdict, same_key};
        use vaelik_ssh::russh::keys::{PublicKey, PublicKeyOrCertificate};
        let invalid = || vaelik_vault::Error::Invalid("not an OpenSSH public key");
        let new = PublicKey::from_openssh(key).map_err(|_| invalid())?;
        let mut vault = self.vault();
        let mut known = KnownHosts::parse(&vault.known_hosts_text(), Unknown::Reject);
        let offered = PublicKeyOrCertificate::PublicKey {
            key: new.clone(),
            hash_alg: None,
        };
        if known.check(host, port, &offered) == Verdict::Revoked {
            return Err(vaelik_vault::Error::Invalid(
                "the host key is revoked; remove its revocation before trusting it",
            ));
        }
        let mut old: Vec<_> = known.listed(host, port).into_iter().cloned().collect();
        for key in previous {
            old.push(PublicKey::from_openssh(key).map_err(|_| invalid())?);
        }
        let mut revoked: Vec<PublicKey> = Vec::new();
        for old in old {
            if old.algorithm() != new.algorithm()
                || same_key(old.key_data(), new.key_data())
                || revoked
                    .iter()
                    .any(|k| same_key(k.key_data(), old.key_data()))
            {
                continue;
            }
            let offered = PublicKeyOrCertificate::PublicKey {
                key: old.clone(),
                hash_alg: None,
            };
            if known.check(host, port, &offered) != Verdict::Revoked {
                revoked.push(old);
            }
        }
        let revoked: Vec<_> = revoked
            .iter()
            .map(|k| k.to_openssh().map_err(|_| invalid()))
            .collect::<Result<_, _>>()?;
        vault
            .trust_host_key_replacing(host, port, key, &revoked)
            .map(|_| ())
    }

    /// What importing `file` (or `~/.ssh/config`) would bring.
    pub fn preview_ssh_config(&self, file: Option<&Path>) -> Vec<import::Preview> {
        let (paths, file) = self.ssh_config_file(file);
        // Read before taking the vault: the file and its Includes.
        let config = SshConfig::load(&file, &paths);
        import::preview(&self.vault(), &config)
    }

    /// Imports `file`, or `~/.ssh/config`; with `only`, just those aliases
    /// and the hosts they jump through.
    pub fn import_ssh_config(
        &self,
        file: Option<&Path>,
        only: Option<&[String]>,
    ) -> vaelik_vault::Result<import::Report> {
        let (paths, file) = self.ssh_config_file(file);
        let config = SshConfig::load(&file, &paths);
        import::ssh_config(&mut self.vault(), &config, only)
    }

    /// Other programs' data on this computer, ready to import.
    pub fn installed_programs(&self) -> Vec<vaelik_import::detect::Found> {
        vaelik_import::detect::installed(&self.local.home)
    }

    /// Reads another program's file or folder, recognizing whose it is;
    /// Termius's data, as `termius` says.
    pub fn read_program(
        &self,
        path: &Path,
        termius: vaelik_import::detect::TermiusKey,
    ) -> Result<programs::Read, vaelik_import::detect::Error> {
        let (program, bundle) = vaelik_import::detect::read(path, termius)?;
        Ok(programs::read(program, bundle, &self.local))
    }

    pub fn preview_program(&self, read: &programs::Read) -> programs::Preview {
        programs::preview(&self.vault(), read)
    }

    pub fn import_program(
        &self,
        read: &programs::Read,
        choice: &programs::Choice,
    ) -> Result<programs::Report, programs::Error> {
        programs::apply(&mut self.vault(), &self.local, read, choice)
    }

    fn ssh_config_file(&self, file: Option<&Path>) -> (Paths, PathBuf) {
        let paths = Paths {
            home: self.local.home.clone(),
            ssh_dir: self.local.ssh_dir.clone(),
        };
        let file = file.map_or_else(|| paths.user_config(), Path::to_owned);
        (paths, file)
    }
}

/// A saved tunnel as the UI lists it.
#[derive(Clone, Debug, PartialEq)]
pub struct TunnelInfo {
    pub id: ItemId,
    pub rev: u64,
    pub spec: vault::proto::PortForward,
    /// Who its address lets in.
    pub scope: ListenScope,
    pub host_label: String,
    pub state: TunnelState,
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
enum Target {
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
    fn host(&self) -> Option<ItemId> {
        match self {
            Self::Host(id) => Some(*id),
            _ => None,
        }
    }

    fn plan(&self, vault: &Vault, local: &Local) -> Result<Plan, PlanError> {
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

/// The security key plugged in, over HID where the build has it.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn default_security_keys() -> Arc<dyn vaelik_fido::Authenticator> {
    Arc::new(vaelik_fido::hid::HidKeys)
}

/// Phones: no HID. Their keys come over NFC or USB, which nothing here
/// speaks yet, so the system "does not let Vaelik talk to the key".
#[cfg(any(target_os = "android", target_os = "ios"))]
fn default_security_keys() -> Arc<dyn vaelik_fido::Authenticator> {
    struct Unreachable;
    impl vaelik_fido::Authenticator for Unreachable {
        fn ready(&self) -> Result<(), vaelik_fido::FidoError> {
            Err(vaelik_fido::FidoError::NoAccess)
        }
        fn assert(
            &self,
            _: &str,
            _: &[u8],
            _: &[u8],
            _: Option<&str>,
        ) -> Result<vaelik_fido::Assertion, vaelik_fido::FidoError> {
            Err(vaelik_fido::FidoError::NoAccess)
        }
        fn make(
            &self,
            _: vaelik_fido::Kind,
            _: &str,
            _: Option<&str>,
            _: bool,
        ) -> Result<vaelik_fido::Made, vaelik_fido::FidoError> {
            Err(vaelik_fido::FidoError::NoAccess)
        }
    }
    Arc::new(Unreachable)
}

/// Why a connection was given up when the server stopped answering.
pub(crate) fn no_answer(silent: Duration) -> String {
    format!("no answer for {} s", silent.as_secs())
}

/// A distinct session per pane, including panes on the same host.
fn tmux_session_name() -> String {
    format!("vk-{:032x}", rand::random::<u128>())
}

/// What asking a server about tmux tells.
enum Probe {
    Told(Persistence),
    /// It is there and did not say in time: it is busy.
    Late,
    /// It says something else, or nothing at all: it runs no commands, has
    /// no `sh`, or takes its time to let anyone in.
    Odd,
    /// It lets no more sessions in on this connection.
    NoRoom(vaelik_ssh::Error),
    /// The connection went away.
    Gone,
}

impl Probe {
    /// What the check says with the status it ends with.
    fn of(status: Option<u32>) -> Self {
        match status {
            Some(0) => Self::Told(Persistence::Resumed),
            Some(1) => Self::Told(Persistence::New),
            Some(3) => Self::Told(Persistence::NoTmux),
            _ => Self::Odd,
        }
    }

    /// What a shell that need not be the one from before starts in.
    fn persistence(&self) -> Persistence {
        match self {
            Self::Told(state) => *state,
            // Not that it has none: it may, and there may be no installing it.
            Self::Late | Self::Odd | Self::NoRoom(_) | Self::Gone => Persistence::Unknown,
        }
    }
}

/// Check whether tmux and this session exist.
async fn tmux_state(live: &Live, session: &str) -> Probe {
    let check = format!(
        "sh -c 'command -v tmux >/dev/null 2>&1 || exit 3; tmux has-session -t ={session} 2>/dev/null'"
    );
    let asked = tokio::time::timeout(TMUX_CHECK, live.target().exec_short(&check)).await;
    let unclear = match asked {
        Ok(Ok(o)) => match Probe::of(o.status) {
            told @ Probe::Told(_) => return told,
            unclear => unclear,
        },
        Ok(Err(e @ vaelik_ssh::Error::NoMoreSessions)) => return Probe::NoRoom(e),
        Ok(Err(_)) => Probe::Odd,
        Err(_) => Probe::Late,
    };
    match live.answers().await {
        Some(true) => unclear,
        Some(false) => Probe::Gone,
        // Slow, or one that answers no such thing: the shell has its own
        // watch.
        None => Probe::Odd,
    }
}

const TMUX_CHECK: Duration = Duration::from_secs(5);

/// How long it takes to know that a server does not answer to one more
/// session on a connection, and does to the rest.
const LETS_IN: Duration = Duration::from_secs(15);

/// tmux attaching to `session` or making it, without its status bar and
/// with the wheel scrolling its history (those of this session only).
fn tmux_command(session: &str) -> String {
    format!(
        "sh -c 'exec tmux new-session -A -s {session} \\; set-option -q status off \\; set-option -q mouse on'"
    )
}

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

/// The data directory, readable by its owner only on Unix: made so, and
/// made so again when it was there already, as the app's folder is made
/// first by `path_provider`, at 0755 (AM-3). The history, the recent
/// connections and the logs inside are then the owner's alone, whatever
/// their own mode. Refuse an unowned or replaceable location, and propagate
/// failures to tighten it before opening any application data.
fn create_private_dir(dir: &Path) -> std::io::Result<PathBuf> {
    // Phones: the app's own container, which the system's sandbox keeps
    // from other apps; its parents belong to the system (Android's
    // /data/user/0 is `system`'s, 0771), so the desktop's checks of who
    // owns them do not apply. The folder is still the app's alone
    // (docs/plan/movil.md, «Revisar después»: THREAT_MODEL).
    #[cfg(any(target_os = "android", target_os = "ios"))]
    {
        use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dir)?;
        let canonical = std::fs::canonicalize(dir)?;
        std::fs::set_permissions(&canonical, std::fs::Permissions::from_mode(0o700))?;
        Ok(canonical)
    }
    #[cfg(all(unix, not(any(target_os = "android", target_os = "ios"))))]
    {
        use std::io::{Error, ErrorKind};
        use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
        let uid = rustix::process::geteuid().as_raw();
        let denied = || {
            Error::new(
                ErrorKind::PermissionDenied,
                "application data requires a private directory owned by the current user, under trusted directories",
            )
        };
        // Validate from the root down: once a parent is trusted, another
        // user cannot replace its entries. A sticky shared parent is fine
        // only while the next entry (including a symlink) has a trusted owner.
        let check_parents = |path: &Path| -> std::io::Result<()> {
            let parents: Vec<_> = path.ancestors().skip(1).collect();
            for parent in parents.into_iter().rev() {
                let entry = std::fs::symlink_metadata(parent)?;
                if entry.uid() != 0 && entry.uid() != uid {
                    return Err(denied());
                }
                let meta = std::fs::metadata(parent)?;
                if !meta.is_dir()
                    || (meta.uid() != 0 && meta.uid() != uid)
                    || (meta.mode() & 0o022 != 0 && meta.mode() & 0o1000 == 0)
                {
                    return Err(denied());
                }
            }
            Ok(())
        };
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dir)?;
        let absolute = std::path::absolute(dir)?;
        check_parents(&absolute)?;
        let entry = std::fs::symlink_metadata(&absolute)?;
        if entry.uid() != 0 && entry.uid() != uid {
            return Err(denied());
        }
        let canonical = std::fs::canonicalize(&absolute)?;
        check_parents(&canonical)?;
        let before = std::fs::metadata(&canonical)?;
        // A previously writable root may already contain another user's
        // links to data outside it. Tightening its mode cannot undo that.
        if !before.is_dir() || before.uid() != uid || before.mode() & 0o1022 != 0 {
            return Err(denied());
        }
        // The name is now protected by the checked parents. This also
        // repairs an owned mode-000 directory that cannot yet be opened.
        std::fs::set_permissions(&canonical, std::fs::Permissions::from_mode(0o700))?;
        let after = std::fs::File::open(&canonical)?.metadata()?;
        if after.uid() != uid
            || after.mode() & 0o7777 != 0o700
            || (after.dev(), after.ino()) != (before.dev(), before.ino())
        {
            return Err(denied());
        }
        Ok(canonical)
    }
    #[cfg(not(unix))]
    {
        std::fs::create_dir_all(dir)?;
        Ok(dir.to_path_buf())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// ROW-4: only a server that says that it has no tmux has none.
    #[test]
    fn a_server_that_does_not_say_whether_it_has_tmux_is_not_one_without_it() {
        let after = |status| Probe::of(status).persistence();
        assert_eq!(after(Some(0)), Persistence::Resumed);
        assert_eq!(after(Some(1)), Persistence::New);
        assert_eq!(after(Some(3)), Persistence::NoTmux);
        // No `sh`, no commands for this account, or not a word.
        for status in [Some(126), Some(127), Some(255), None] {
            assert_eq!(after(status), Persistence::Unknown, "{status:?}");
        }
        assert_eq!(Probe::Late.persistence(), Persistence::Unknown);
        let full = Probe::NoRoom(vaelik_ssh::Error::NoMoreSessions);
        assert_eq!(full.persistence(), Persistence::Unknown);
    }

    /// AM-3: a data folder made before by someone else, open to all, is
    /// the owner's alone once the app opens it.
    #[cfg(unix)]
    #[test]
    fn the_data_folder_is_made_private_even_when_there_already() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        let mode = |p: &Path| std::fs::metadata(p).unwrap().permissions().mode() & 0o777;
        let there = tmp.path().join("com.hesperialabs.vaelik");
        std::fs::create_dir(&there).unwrap();
        std::fs::set_permissions(&there, std::fs::Permissions::from_mode(0o755)).unwrap();
        create_private_dir(&there).unwrap();
        assert_eq!(mode(&there), 0o700);
        let new = tmp.path().join("a/b");
        create_private_dir(&new).unwrap();
        assert_eq!(mode(&new), 0o700);
    }

    #[cfg(unix)]
    #[test]
    fn an_unowned_data_folder_is_refused_before_writing() {
        use std::os::unix::fs::MetadataExt;
        let shared = std::fs::canonicalize("/tmp").unwrap();
        let metadata = std::fs::metadata(&shared).unwrap();
        // The machine's shared temporary directory belongs to root. Never
        // change it, even if this test is run as root on a CI runner.
        if metadata.uid() == rustix::process::geteuid().as_raw() {
            return;
        }
        let before = (metadata.uid(), metadata.mode());
        assert_eq!(
            create_private_dir(&shared).unwrap_err().kind(),
            std::io::ErrorKind::PermissionDenied
        );
        let after = std::fs::metadata(&shared).unwrap();
        assert_eq!((after.uid(), after.mode()), before);
    }

    #[cfg(unix)]
    #[test]
    fn replaceable_parents_and_aliases_are_refused_before_app_data() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let tmp = tempfile::tempdir().unwrap();
        let shared = tmp.path().join("shared");
        let data = shared.join("data");
        std::fs::create_dir_all(&data).unwrap();
        std::fs::set_permissions(&shared, std::fs::Permissions::from_mode(0o777)).unwrap();
        assert!(App::open_as(&data, Local::from_env()).is_err());
        assert!(!data.join("vault.db").exists());
        assert!(!data.join("logs").exists());
        let private = tmp.path().join("private");
        std::fs::create_dir(&private).unwrap();
        let alias = shared.join("alias");
        symlink(&private, &alias).unwrap();
        assert!(create_private_dir(&alias).is_err());
        // A protected alias pointing through a replaceable ancestor is also unsafe.
        let alias = tmp.path().join("alias");
        symlink(&data, &alias).unwrap();
        assert!(create_private_dir(&alias).is_err());
        assert_eq!(
            std::fs::metadata(&shared).unwrap().permissions().mode() & 0o7777,
            0o777
        );
    }

    #[cfg(unix)]
    #[test]
    fn owned_sticky_parents_and_protected_aliases_keep_working() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let tmp = tempfile::tempdir().unwrap();
        let shared = tmp.path().join("sticky");
        std::fs::create_dir(&shared).unwrap();
        std::fs::set_permissions(&shared, std::fs::Permissions::from_mode(0o1777)).unwrap();
        let data = shared.join("data");
        std::fs::create_dir(&data).unwrap();
        std::fs::set_permissions(&data, std::fs::Permissions::from_mode(0o000)).unwrap();
        assert_eq!(
            create_private_dir(&data).unwrap(),
            std::fs::canonicalize(&data).unwrap()
        );
        assert_eq!(
            std::fs::metadata(&data).unwrap().permissions().mode() & 0o7777,
            0o700
        );
        assert_eq!(
            std::fs::metadata(&shared).unwrap().permissions().mode() & 0o7777,
            0o1777
        );
        let alias = tmp.path().join("alias");
        symlink(&data, &alias).unwrap();
        assert_eq!(
            create_private_dir(&alias).unwrap(),
            std::fs::canonicalize(&data).unwrap()
        );
        let app = App::open_as(&alias, Local::from_env()).unwrap();
        assert!(data.join("vault.db").is_file());
        assert!(data.join("logs").is_dir());
        drop(app);
    }

    #[cfg(unix)]
    #[test]
    fn a_sticky_data_root_is_never_repurposed_as_private_storage() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        std::fs::set_permissions(tmp.path(), std::fs::Permissions::from_mode(0o1777)).unwrap();
        assert!(create_private_dir(tmp.path()).is_err());
        assert!(Logs::open(tmp.path(), logs::Config::default()).is_err());
        assert_eq!(
            std::fs::metadata(tmp.path()).unwrap().permissions().mode() & 0o7777,
            0o1777
        );
    }

    #[cfg(unix)]
    #[test]
    fn a_writable_existing_root_cannot_launder_preplanted_data_links() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let tmp = tempfile::tempdir().unwrap();
        let data = tmp.path().join("data");
        std::fs::create_dir(&data).unwrap();
        std::fs::set_permissions(&data, std::fs::Permissions::from_mode(0o777)).unwrap();
        let outside = tmp.path().join("outside.db");
        std::fs::write(&outside, []).unwrap();
        std::fs::set_permissions(&outside, std::fs::Permissions::from_mode(0o666)).unwrap();
        symlink(&outside, data.join("vault.db")).unwrap();
        assert!(App::open_as(&data, Local::from_env()).is_err());
        assert_eq!(std::fs::metadata(&outside).unwrap().len(), 0);
        assert_eq!(
            std::fs::metadata(&data).unwrap().permissions().mode() & 0o7777,
            0o777
        );
    }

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

    #[test]
    fn the_tunnels_of_a_host_that_comes_back_are_listed_closed() {
        use vault::proto::{Data, ForwardKind, Host, PortForward};
        let dir = tempfile::tempdir().unwrap();
        let app = App::open_as(&dir.path().join("data"), Local::from_env()).unwrap();
        let host = app
            .vault()
            .create(Data::Host(Host {
                label: "db".into(),
                address: "db.example.com".into(),
                ..Host::default()
            }))
            .unwrap();
        let tunnel = app
            .vault()
            .create(Data::PortForward(PortForward {
                label: "proxy".into(),
                host,
                kind: ForwardKind::Dynamic,
                listen_port: 1080,
                listen_address: None,
                dest_host: None,
                dest_port: None,
                autostart: false,
                source: None,
                imported: None,
                extra: Default::default(),
            }))
            .unwrap();
        app.delete(host).unwrap();
        assert!(app.tunnels().is_empty());
        app.undo_delete(host).unwrap();
        let back = app.tunnels();
        assert_eq!(back.len(), 1);
        assert_eq!((back[0].id, &back[0].state), (tunnel, &TunnelState::Closed));
        assert_eq!(back[0].host_label, "db");

        // And so is one that was deleted alone.
        app.delete(tunnel).unwrap();
        assert!(app.tunnels().is_empty());
        app.undo_delete(tunnel).unwrap();
        let back = app.tunnels();
        assert_eq!(back.len(), 1);
        assert_eq!((back[0].id, &back[0].state), (tunnel, &TunnelState::Closed));
    }

    /// Each of this device's defaults is set on its own: turning one on
    /// or off leaves the other as it was.
    #[test]
    fn device_defaults_are_set_one_by_one() {
        let dir = tempfile::tempdir().unwrap();
        let app = App::open_as(&dir.path().join("data"), Local::from_env()).unwrap();
        app.set_session_log_everywhere(true);
        app.set_read_os_release_everywhere(true);
        app.set_session_log_everywhere(false);
        let device = app.vault().device_defaults().clone();
        assert_eq!(device.read_os_release, Some(true));
        assert_eq!(device.session_log, None);
        app.set_session_log_everywhere(true);
        app.set_read_os_release_everywhere(false);
        let device = app.vault().device_defaults().clone();
        assert_eq!(device.read_os_release, None);
        assert_eq!(device.session_log, Some(true));
    }
}
