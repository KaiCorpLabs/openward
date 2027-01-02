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
mod data_dir;
mod live;
mod local_sessions;
mod login;
mod mosh;
mod private_file;
mod screen_history;
mod session;
mod system;
#[cfg(test)]
mod test_host;
mod tmux;
mod way_out;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, Weak};
use std::time::{Duration, Instant};

use vaelik_vault::Vault;
use vaelik_vault::proto::ItemId;

pub use events::{Answer, Event, EventSink, Failure, Prompt};
pub use local::Local;
pub use logs::Logs;
pub use plan::{Plan, PlanError};
pub use sftp::{Sftp, Site};
pub use terminal::{LogState, Terminal};
pub use tunnels::{ListenScope, Refused, RefusedWhy, TunnelError, TunnelInfo, TunnelState};
pub use vaelik_serial::{PortInfo, ports as serial_ports};
pub use vaelik_sftp as files;
pub use vaelik_vault as vault;

use connect::{Ctx, lock};
use data_dir::create_private_dir;
use events::Prompts;
use live::Registry;
use login::Logins;
use tunnels::Tunnels;
use vaelik_sftp::Transfers;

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

    /// Called (from any thread) whenever the vault changes: from the UI, an
    /// import, or the core itself (a system learned, a key trusted). What
    /// shows items reads them again then.
    pub fn watch_vault(&self, wake: terminal::Waker) {
        self.security.watch_vault(wake);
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

    /// Answers a [`Prompt`]; false if nothing waits for it any more.
    pub fn answer(&self, prompt: u64, answer: Answer) -> bool {
        let gate = self.security.gate();
        let Ok(_permission) = gate.read() else {
            return false;
        };

        self.prompts.answer(prompt, answer)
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

#[cfg(test)]
mod tests {
    use super::*;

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
