//! Application authority for vault state and synchronous UI access. Network
//! connections outlive locking; access to their UI is separately gated.
use std::marker::PhantomData;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime};

use openward_vault::{Error, Refusal, Result, Vault};

#[cfg(target_os = "android")]
pub mod android;
pub mod device;
pub mod native;
mod recovery_document;

pub use recovery_document::SheetLanguage;

/// Resources that must be authenticated before publishing an unlocked frame.
/// Implementations must not re-enter the vault/session from these callbacks.
pub trait Protected: Send + Sync {
    /// Whether the vault can be encrypted now. Nothing changes yet.
    fn before_encrypt(&self) -> Result<()> {
        Ok(())
    }
    /// Asked again when it is about to be. What it says holds until the answer
    /// is dropped: once the key is at hand, or it is to stay in the clear.
    fn encrypting(&self) -> Result<Barrier> {
        self.before_encrypt()?;
        Ok(Box::new(()))
    }
    fn unlock(&self, vault: &Vault) -> Result<()>;
    fn lock(&self);
}
/// Keeps things as [`Protected::encrypting`] found them.
pub type Barrier = Box<dyn Send>;
pub type Waker = Arc<dyn Fn() + Send + Sync>;

/// Seconds without activity until the vault locks, when nothing says.
const DEFAULT_AUTO_LOCK: u64 = 900;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Legacy,
    Locked,
    Unlocked,
    Changing,
    LegacyPaused,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Status {
    pub phase: Phase,
    pub onboarding_required: bool,
    pub auto_lock_seconds: u64,
    pub native_enabled: bool,
    pub recovery_available: bool,
}

/// Read leases serialize frame/metadata reads and input enqueueing with lock.
/// Async operations retain an epoch ticket and check it after awaiting, never
/// holding this synchronous lease across a network await.
///
/// Nobody waits to get a lease: from the moment a lock begins they are
/// refused, and the lock alone waits, for those given before. So whoever
/// asks for one with the vault's mutex held cannot be part of a circle of
/// waits, whatever the order the rest takes them in.
pub struct AccessGate {
    state: Mutex<GateState>,
    /// The last lease was given back.
    drained: Condvar,
    onboarding: AtomicBool,
    opened: tokio::sync::Notify,
}
struct GateState {
    epoch: u64,
    open: bool,
    leases: usize,
}
impl AccessGate {
    fn new(open: bool) -> Self {
        Self {
            state: Mutex::new(GateState {
                epoch: 0,
                open,
                leases: 0,
            }),
            drained: Condvar::new(),
            onboarding: AtomicBool::new(false),
            opened: tokio::sync::Notify::new(),
        }
    }
    fn state(&self) -> MutexGuard<'_, GateState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }
    pub fn read(&self) -> Result<Access<'_>> {
        let access = self.control_read()?;
        if self.onboarding.load(Ordering::Acquire) {
            return Err(Error::Locked);
        }
        Ok(access)
    }
    fn control_read(&self) -> Result<Access<'_>> {
        let mut state = self.state();
        if !state.open {
            return Err(Error::Locked);
        }
        state.leases += 1;
        Ok(Access {
            gate: self,
            epoch: state.epoch,
            on_this_thread: PhantomData,
        })
    }
    pub fn is_open(&self) -> bool {
        !self.onboarding.load(Ordering::Acquire) && self.state().open
    }
    pub fn ticket(&self) -> Result<u64> {
        Ok(self.read()?.epoch)
    }
    pub fn check(&self, ticket: u64) -> Result<()> {
        if self.ticket()? != ticket {
            return Err(Error::Locked);
        }
        Ok(())
    }
    fn epoch(&self) -> u64 {
        self.state().epoch
    }
    /// Closes if `condition` says so, and then waits for the leases there
    /// are. The condition is looked at once, with no lease given meanwhile
    /// and without waiting for any; it must not ask the gate.
    fn close_when(&self, condition: impl FnOnce() -> bool) -> bool {
        let mut state = self.state();
        if !condition() {
            return false;
        }
        state.epoch = state.epoch.checked_add(1).expect("access epoch exhausted");
        state.open = false;
        while state.leases > 0 {
            state = self.drained.wait(state).unwrap_or_else(|e| e.into_inner());
        }
        true
    }
    fn open(&self, epoch: u64) -> bool {
        let mut state = self.state();
        if state.epoch != epoch {
            return false;
        }
        state.open = true;
        drop(state);
        self.opened.notify_waiters();
        true
    }
    fn set_onboarding(&self, required: bool) {
        self.onboarding.store(required, Ordering::Release);
        self.opened.notify_waiters();
    }
    /// Waits until [`Self::read`] allows. It may be locked again by then:
    /// ask once more.
    pub async fn opened(&self) {
        loop {
            // Listening before looking: opening in between is not missed.
            let mut opened = std::pin::pin!(self.opened.notified());
            opened.as_mut().enable();
            if self.read().is_ok() {
                return;
            }
            opened.await;
        }
    }
}
pub struct Access<'a> {
    gate: &'a AccessGate,
    epoch: u64,
    /// Not to be carried to another thread, nor held across an await.
    on_this_thread: PhantomData<*const ()>,
}
impl Access<'_> {
    pub fn epoch(&self) -> u64 {
        self.epoch
    }
}
impl Drop for Access<'_> {
    fn drop(&mut self) {
        let mut state = self.gate.state();
        state.leases -= 1;
        if state.leases == 0 {
            self.gate.drained.notify_all();
        }
    }
}

/// When the vault was last used, by two clocks. The steady one stands still
/// while the computer sleeps (on macOS, Linux and phones); the one on the
/// wall does not, but it can be set back.
#[derive(Clone, Copy, Debug)]
struct Moment {
    steady: Instant,
    wall: SystemTime,
}
impl Moment {
    fn now() -> Self {
        Self {
            steady: Instant::now(),
            wall: SystemTime::now(),
        }
    }
    /// The longer of the two: a clock put forward locks early, never late.
    fn since(self, earlier: Self) -> Duration {
        let steady = self.steady.saturating_duration_since(earlier.steady);
        let wall = self.wall.duration_since(earlier.wall).unwrap_or_default();
        steady.max(wall)
    }
}

enum SetupKind {
    Migration,
    Rotation(u64),
    Device { epoch: u64, id: String },
}
struct Setup {
    kind: SetupKind,
    password: zeroize::Zeroizing<String>,
    kit: openward_crypto::unlock::RecoveryKit,
    /// Times the groups were not the kit's.
    missed: AtomicU32,
}
impl Setup {
    fn new(
        kind: SetupKind,
        password: zeroize::Zeroizing<String>,
        kit: openward_crypto::unlock::RecoveryKit,
    ) -> Arc<Self> {
        Arc::new(Self {
            kind,
            password,
            kit,
            missed: AtomicU32::new(0),
        })
    }
}
/// How many times the groups of a kit can be given wrong. It is a check of
/// the sheet, not of a secret: enough for a slip or two.
const KIT_TRIES: u32 = 5;
pub struct SetupView {
    pub kit: zeroize::Zeroizing<String>,
    pub confirm_groups: [usize; 2],
}

/// How good a master password is, and whether it is good enough: who asks
/// for one says it as it is typed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Strength {
    /// How many characters it has, and how many it has to have.
    pub length: usize,
    pub least: usize,
    /// zxcvbn's, from 0 to 4.
    pub score: u8,
    pub enough: bool,
}
const LEAST_LENGTH: usize = 12;
const LEAST_SCORE: u8 = 3;

/// Of what the key comes from: an accent typed as two code points is still
/// one character.
fn measure(password: &str) -> Result<Strength> {
    let normal = openward_crypto::password::normalize(password.as_bytes());
    let normal = std::str::from_utf8(&normal).unwrap_or(password);
    let length = normal.chars().count();
    if length > 128 {
        return Err(Error::Invalid("password exceeds 128 characters"));
    }
    let score = u8::from(zxcvbn::zxcvbn(normal, &[]).score());
    Ok(Strength {
        length,
        least: LEAST_LENGTH,
        score,
        enough: length >= LEAST_LENGTH && score >= LEAST_SCORE,
    })
}
fn require_strong(password: &str) -> Result<()> {
    if !measure(password)?.enough {
        return Err(Refusal::WeakPassword.into());
    }
    Ok(())
}

pub struct VaultSession {
    vault: Arc<Mutex<Vault>>,
    path: PathBuf,
    gate: Arc<AccessGate>,
    phase: AtomicU8,
    timeout: AtomicU64,
    native_enabled: AtomicBool,
    recovery_available: AtomicBool,
    needs_password: AtomicBool,
    operation: Mutex<()>,
    setup: Mutex<Option<Arc<Setup>>>,
    /// The vault in hand is not the one at `path`: that one was let go of to
    /// encrypt it, and did not open again.
    detached: AtomicBool,
    /// The cost of the password was looked at in this run.
    reviewed: AtomicBool,
    activity: Mutex<Moment>,
    /// Told when what [`Self::idle_limit`] says may have changed.
    limit_changed: tokio::sync::Notify,
    wake: Mutex<Option<Waker>>,
    vault_wake: Mutex<Option<Waker>>,
    protected: Mutex<Vec<Arc<dyn Protected>>>,
    /// Those of a vault that was encrypted and did not open yet.
    barriers: Mutex<Vec<Barrier>>,
    /// Times that it was looked at, to lock it if nobody uses it.
    #[cfg(test)]
    looks: AtomicU64,
}
impl VaultSession {
    pub fn open(path: &Path) -> Result<Self> {
        let vault = Vault::open_session(path)?;
        let phase = if vault.is_encrypted() {
            Phase::Locked
        } else {
            Phase::Legacy
        };
        // A damaged optional factor must not disable the independent password
        // path. Invalid native identifiers are never sent to an OS store.
        let native_enabled = vault.native_id().ok().flatten().is_some();
        let recovery_available = vault.has_recovery().unwrap_or(false);
        let needs_password = vault.is_device_only()?;
        let policy_path = path.with_extension("security.json");
        // A preference, not a secret: one that cannot be read (its bytes,
        // its permissions, whatever is in its place) is the default, and
        // never keeps the app from starting.
        let timeout = std::fs::metadata(&policy_path)
            .ok()
            .filter(|m| m.is_file() && m.len() <= 32)
            .and_then(|_| std::fs::read_to_string(&policy_path).ok())
            .and_then(|text| text.trim().parse::<u64>().ok())
            .filter(|s| *s <= 86400)
            .unwrap_or(DEFAULT_AUTO_LOCK);
        Ok(Self {
            vault: Arc::new(Mutex::new(vault)),
            path: path.to_owned(),
            gate: Arc::new(AccessGate::new(phase == Phase::Legacy)),
            phase: AtomicU8::new(phase as u8),
            timeout: AtomicU64::new(timeout),
            native_enabled: AtomicBool::new(native_enabled),
            recovery_available: AtomicBool::new(recovery_available),
            needs_password: AtomicBool::new(needs_password),
            operation: Mutex::new(()),
            setup: Mutex::new(None),
            detached: AtomicBool::new(false),
            reviewed: AtomicBool::new(false),
            activity: Mutex::new(Moment::now()),
            limit_changed: tokio::sync::Notify::new(),
            wake: Mutex::new(None),
            vault_wake: Mutex::new(None),
            protected: Mutex::new(Vec::new()),
            barriers: Mutex::new(Vec::new()),
            #[cfg(test)]
            looks: AtomicU64::new(0),
        })
    }
    /// Must be set before exposing the production FFI handle.
    pub fn require_onboarding(&self) -> Result<()> {
        if self.status().phase == Phase::Legacy {
            let required = !self.guard().plaintext_chosen()?;
            self.gate.set_onboarding(required);
        }
        Ok(())
    }
    pub fn continue_without_encryption(&self) -> Result<()> {
        let _busy = self.exclusive()?;
        let access = self.gate.control_read()?;
        if self.status().phase != Phase::Legacy || !self.onboarding_required() {
            return Err(Error::Invalid(
                "not choosing protection for a plaintext vault",
            ));
        }
        let mut vault = self.guard();
        vault.choose_plaintext()?;
        self.cancel_setup();
        self.bind_vault_waker(&mut vault);
        self.gate.set_onboarding(false);
        drop(vault);
        drop(access);
        self.notify();
        Ok(())
    }
    pub fn onboarding_required(&self) -> bool {
        self.gate.onboarding.load(Ordering::Acquire)
    }
    pub fn needs_password(&self) -> bool {
        self.needs_password.load(Ordering::Acquire)
    }
    fn require_password(&self) -> Result<()> {
        if self.needs_password() {
            return Err(Error::Invalid(
                "complete password and recovery kit setup first",
            ));
        }
        Ok(())
    }
    pub fn protect(&self, resource: Arc<dyn Protected>) {
        self.protected
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .push(resource);
    }
    fn resources(&self) -> Vec<Arc<dyn Protected>> {
        self.protected
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }
    pub fn vault(&self) -> Arc<Mutex<Vault>> {
        Arc::clone(&self.vault)
    }
    fn guard(&self) -> MutexGuard<'_, Vault> {
        self.vault.lock().unwrap_or_else(|e| e.into_inner())
    }
    pub fn access(&self) -> Result<MutexGuard<'_, Vault>> {
        let vault = self.guard();
        if self.onboarding_required() || vault.is_locked() || self.detached() {
            return Err(Error::Locked);
        }
        Ok(vault)
    }
    pub fn gate(&self) -> Arc<AccessGate> {
        Arc::clone(&self.gate)
    }
    pub fn status(&self) -> Status {
        let phase = match self.phase.load(Ordering::Acquire) {
            0 => Phase::Legacy,
            1 => Phase::Locked,
            2 => Phase::Unlocked,
            3 => Phase::Changing,
            _ => Phase::LegacyPaused,
        };
        Status {
            phase,
            onboarding_required: self.onboarding_required(),
            auto_lock_seconds: self.timeout.load(Ordering::Acquire),
            native_enabled: self.native_enabled.load(Ordering::Acquire),
            recovery_available: self.recovery_available.load(Ordering::Acquire),
        }
    }
    fn phase(&self, phase: Phase) {
        self.phase.store(phase as u8, Ordering::Release);
        if !matches!(phase, Phase::Locked | Phase::Changing) {
            self.barriers
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .clear();
        }
        self.limit_changed.notify_waiters();
    }
    pub fn watch(&self, wake: Waker) {
        let mut current = self.wake.lock().unwrap_or_else(|e| e.into_inner());
        *current = Some(wake);
        // Initial snapshot and subsequent emissions share one serialization
        // lock: an old unlocked snapshot cannot arrive after a lock event.
        if let Some(wake) = current.as_ref() {
            wake();
        }
    }
    fn notify(&self) {
        let current = self.wake.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(wake) = current.as_ref() {
            wake();
        }
    }
    pub fn watch_vault(&self, wake: Waker) {
        *self.vault_wake.lock().unwrap_or_else(|e| e.into_inner()) = Some(Arc::clone(&wake));
        if let Ok(mut vault) = self.access() {
            vault.on_change(move || wake());
        }
    }
    fn bind_vault_waker(&self, vault: &mut Vault) {
        if let Some(wake) = self
            .vault_wake
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
        {
            vault.on_change(move || wake());
        }
    }
    pub fn activity(&self) {
        if let Ok(_access) = self.gate.read() {
            self.used_now();
        }
    }
    fn used_now(&self) {
        *self.activity.lock().unwrap_or_else(|e| e.into_inner()) = Moment::now();
    }
    pub fn set_auto_lock(&self, seconds: u64) -> Result<()> {
        let _access = self.gate.read()?;
        if seconds > 86400 {
            return Err(Error::Invalid("auto-lock exceeds one day"));
        }
        use std::io::Write;
        let path = self.path.with_extension("security.json");
        let mut file = tempfile::NamedTempFile::new_in(
            path.parent().ok_or(Error::Invalid("invalid vault path"))?,
        )?;
        write!(file, "{seconds}")?;
        file.as_file().sync_all()?;
        file.persist(path).map_err(|e| e.error)?;
        self.timeout.store(seconds, Ordering::Release);
        self.used_now();
        self.limit_changed.notify_waiters();
        drop(_access);
        self.notify();
        Ok(())
    }
    /// One change of the vault's security at a time; the next is told.
    fn exclusive(&self) -> Result<MutexGuard<'_, ()>> {
        Ok(self.operation.try_lock().map_err(|_| Refusal::Busy)?)
    }
    fn detached(&self) -> bool {
        self.detached.load(Ordering::Acquire)
    }
    /// Takes the vault at `path` again, if it had been let go of.
    fn reattach(&self, vault: &mut Vault) -> Result<()> {
        if !self.detached() {
            return Ok(());
        }
        let mut opened = Vault::open_session(&self.path)?;
        let needs_password = opened.is_device_only()?;
        self.bind_vault_waker(&mut opened);
        self.needs_password.store(needs_password, Ordering::Release);
        // As when starting: a damaged kit does not keep the vault closed.
        self.recovery_available
            .store(opened.has_recovery().unwrap_or(false), Ordering::Release);
        *vault = opened;
        self.detached.store(false, Ordering::Release);
        Ok(())
    }
    /// What is closed: an encrypted vault, or one in the clear that waits
    /// for the user to go on.
    fn closed(&self, vault: &Vault) -> Phase {
        if vault.is_encrypted() || self.detached() {
            Phase::Locked
        } else {
            Phase::LegacyPaused
        }
    }
    fn authenticate(&self, operation: impl FnOnce(&mut Vault) -> Result<()>) -> Result<()> {
        let _busy = self.exclusive()?;
        let epoch = self.gate.epoch();
        if self.status().phase == Phase::Unlocked {
            self.notify();
            return Ok(());
        }
        if matches!(self.status().phase, Phase::Legacy | Phase::LegacyPaused) {
            return Err(Error::Invalid("the vault is not encrypted"));
        }
        self.phase(Phase::Changing);
        self.notify();
        let mut vault = self.guard();
        let result = self
            .reattach(&mut vault)
            .and_then(|()| operation(&mut vault));
        self.finish_auth(epoch, &mut vault, result)
    }
    fn finish_auth(&self, epoch: u64, vault: &mut Vault, result: Result<()>) -> Result<()> {
        let result = result.and_then(|()| {
            for resource in self.resources() {
                resource.unlock(vault)?;
            }
            Ok(())
        });
        let result = if result.is_ok() && self.gate.open(epoch) {
            self.gate.set_onboarding(false);
            self.used_now();
            self.phase(Phase::Unlocked);
            Ok(())
        } else {
            for resource in self.resources() {
                resource.lock();
            }
            // Whatever happened, it ends in a phase the user can get out of.
            let _ = vault.lock_in_place();
            self.phase(self.closed(vault));
            result.and(Err(Error::Locked))
        };
        self.notify();
        result
    }
    pub fn unlock(&self, password: &[u8]) -> Result<()> {
        self.unlock_timed(password).map(drop)
    }
    /// How long opening it took; `None` if it was open already.
    fn unlock_timed(&self, password: &[u8]) -> Result<Option<Duration>> {
        let mut took = None;
        self.authenticate(|v| {
            let start = Instant::now();
            v.unlock_in_place(password)?;
            took = Some(start.elapsed());
            Ok(())
        })?;
        Ok(took)
    }
    /// Unlocks, and if this machine can afford a dearer password by now,
    /// seals the password box again behind the unlocked app. It takes a few
    /// seconds, on its own thread, once per run at most.
    pub fn unlock_and_review(self: &Arc<Self>, password: zeroize::Zeroizing<String>) -> Result<()> {
        let Some(took) = self.unlock_timed(password.as_bytes())? else {
            return Ok(());
        };
        let outgrown = self
            .guard()
            .credentials()
            .is_ok_and(|c| c.kdf_params().outgrown(took));
        if outgrown && !self.reviewed.swap(true, Ordering::AcqRel) {
            let session = Arc::clone(self);
            // Without a thread, or if anything fails, the vault is as it was.
            let _ = std::thread::Builder::new()
                .name("password cost".into())
                .spawn(move || {
                    session.review_password_cost(password.as_bytes(), || {
                        Ok(openward_crypto::password::calibrate()?.0)
                    })
                });
        }
        Ok(())
    }
    /// Says whether the password box was sealed again.
    fn review_password_cost(
        &self,
        password: &[u8],
        calibrate: impl FnOnce() -> Result<openward_crypto::password::KdfParams>,
    ) -> Result<bool> {
        let epoch = self.gate.ticket()?;
        let credentials = self.guard().credentials()?;
        let Some(update) = credentials.password_cost(password, calibrate()?)? else {
            return Ok(false);
        };
        let access = self.gate.read()?;
        if access.epoch() != epoch {
            return Err(Error::Locked);
        }
        self.guard().apply_password_cost(update)
    }
    pub fn recover(&self, text: &str) -> Result<()> {
        let kit = openward_crypto::unlock::RecoveryKit::parse(text)?;
        self.authenticate(|v| v.unlock_recovery(&kit))
    }
    pub fn unlock_native(&self, store: &dyn native::Store) -> Result<()> {
        let _busy = self.exclusive()?;
        let epoch = self.gate.epoch();
        if self.status().phase == Phase::Unlocked {
            return Ok(());
        }
        let id = self
            .guard()
            .native_id()?
            .ok_or(Error::Invalid("native unlock is not enabled"))?;
        self.phase(Phase::Changing);
        self.notify();
        // No vault mutex or access lease is held during a native prompt.
        let result = store.read(&id).map_err(native_error);
        let mut vault = self.guard();
        let result = result.and_then(|key| {
            if self.gate.epoch() != epoch {
                return Err(Error::Locked);
            }
            vault.unlock_native(&key)
        });
        self.finish_auth(epoch, &mut vault, result)
    }
    pub fn enable_native(&self, store: &dyn native::Store, linux_ack: bool) -> Result<()> {
        self.require_password()?;
        let _busy = self.exclusive()?;
        let epoch = self.gate.ticket()?;
        if store.kind() == native::Kind::SessionKeyring && !linux_ack {
            return Err(Error::Invalid(
                "acknowledge session keyring protection first",
            ));
        }
        let prefix = self.guard().native_namespace()?;
        let mut random = [0u8; 16];
        getrandom::fill(&mut random)
            .map_err(|_| Error::Invalid("secure randomness unavailable"))?;
        let suffix: String = random.iter().map(|b| format!("{b:02x}")).collect();
        let id = format!("{prefix}{suffix}");
        let key = store.create(&id).map_err(native_error)?;
        let result = (|| {
            let _access = self.gate.read()?;
            if _access.epoch() != epoch {
                return Err(Error::Locked);
            }
            let mut vault = self.guard();
            let old = vault.native_id().ok().flatten();
            vault.enroll_native(&id, &key)?;
            self.native_enabled.store(true, Ordering::Release);
            Ok(old)
        })();
        match result {
            Ok(old) => {
                if let Some(old) = old {
                    let _ = store.remove(&old);
                }
                self.notify();
                Ok(())
            }
            Err(e) => {
                let _ = store.remove(&id);
                Err(e)
            }
        }
    }
    pub fn disable_native(&self, store: &dyn native::Store) -> Result<()> {
        let _busy = self.exclusive()?;
        let _access = self.gate.read()?;
        let id = {
            let mut v = self.guard();
            let id = v.native_id().ok().flatten();
            v.disable_native()?;
            id
        };
        self.native_enabled.store(false, Ordering::Release);
        drop(_access);
        self.notify();
        if let Some(id) = id {
            store.remove(&id).map_err(native_error)?;
        }
        Ok(())
    }
    pub fn password_strength(password: &str) -> Result<Strength> {
        measure(password)
    }
    pub fn prepare_setup(&self, password: zeroize::Zeroizing<String>) -> Result<SetupView> {
        let _busy = self.exclusive()?;
        let access = self.gate.control_read()?;
        let kind = if self.status().phase == Phase::Legacy {
            SetupKind::Migration
        } else if self.status().phase == Phase::Unlocked && self.needs_password() {
            SetupKind::Device {
                epoch: access.epoch(),
                id: self.guard().device_id()?.ok_or(Error::Locked)?,
            }
        } else {
            return Err(Error::Invalid("the vault is already encrypted"));
        };
        require_strong(&password)?;
        // Said before there is a kit to save, not once it is on paper.
        if matches!(kind, SetupKind::Migration) {
            for resource in self.resources() {
                resource.before_encrypt()?;
            }
        }
        let kit = openward_crypto::unlock::RecoveryKit::generate()?;
        let text = kit.text();
        *self.setup.lock().unwrap_or_else(|e| e.into_inner()) =
            Some(Setup::new(kind, password, kit));
        Ok(SetupView {
            kit: text,
            confirm_groups: [3, 12],
        })
    }
    pub fn cancel_setup(&self) {
        self.setup.lock().unwrap_or_else(|e| e.into_inner()).take();
    }
    pub fn complete_setup(&self, group3: &str, group12: &str) -> Result<()> {
        self.complete_setup_using(group3, group12, &device::System)
    }
    /// Puts the prepared kit into use, if the groups are its. Until then, and
    /// if anything fails that leaves the vault as it was, the kit goes on
    /// waiting: its sheet may already be on paper.
    pub fn complete_setup_using(
        &self,
        group3: &str,
        group12: &str,
        store: &dyn native::Store,
    ) -> Result<()> {
        let _busy = self.exclusive()?;
        let setup = self.prepared()?;
        let text = setup.kit.text();
        let groups: Vec<_> = text.split('-').collect();
        if !groups[3].eq_ignore_ascii_case(group3.trim())
            || !groups[12].eq_ignore_ascii_case(group12.trim())
        {
            if setup.missed.fetch_add(1, Ordering::AcqRel) + 1 >= KIT_TRIES {
                self.cancel_setup();
                return Err(Refusal::SetupExpired.into());
            }
            return Err(Refusal::KitGroups.into());
        }
        let result = self.apply_setup(&setup, store);
        let waiting = match setup.kind {
            SetupKind::Migration => self.status().phase == Phase::Legacy,
            SetupKind::Rotation(epoch) | SetupKind::Device { epoch, .. } => {
                self.gate.control_read().is_ok_and(|a| a.epoch() == epoch)
            }
        };
        if result.is_ok() || !waiting {
            self.cancel_setup();
        }
        result
    }
    fn prepared(&self) -> Result<Arc<Setup>> {
        let setup = self.setup.lock().unwrap_or_else(|e| e.into_inner());
        Ok(setup.clone().ok_or(Refusal::SetupExpired)?)
    }
    fn apply_setup(&self, setup: &Setup, store: &dyn native::Store) -> Result<()> {
        if let SetupKind::Device { epoch, ref id } = setup.kind {
            // Fresh OS-session proof; no access lease across native interaction.
            let key = store.read(id).map_err(device_error)?;
            let (params, _) = openward_crypto::password::calibrate()?;
            let credentials = self.guard().credentials()?;
            let update = credentials.device_password(
                key.as_ref(),
                setup.password.as_bytes(),
                params,
                &setup.kit,
            )?;
            let access = self.gate.read()?;
            if access.epoch() != epoch {
                return Err(Error::Locked);
            }
            self.guard().apply_credential_update(update)?;
            self.needs_password.store(false, Ordering::Release);
            self.recovery_available.store(true, Ordering::Release);
            self.native_enabled.store(false, Ordering::Release);
            drop(access);
            self.notify();
            let _ = store.remove(id);
            return Ok(());
        }
        if let SetupKind::Rotation(epoch) = setup.kind {
            let credentials = self.guard().credentials()?;
            let update = credentials.recovery_rotation(setup.password.as_bytes(), &setup.kit)?;
            let access = self.gate.read()?;
            if access.epoch() != epoch {
                return Err(Error::Locked);
            }
            self.guard().apply_credential_update(update)?;
            self.recovery_available.store(true, Ordering::Release);
            drop(access);
            self.notify();
            return Ok(());
        }
        let (params, _) = openward_crypto::password::calibrate()?;
        self.install_legacy(setup.password.as_bytes(), false, || {
            Vault::migrate_with_recovery(&self.path, setup.password.as_bytes(), params, &setup.kit)
        })
    }
    /// Optional device protection for a vault without a master password.
    pub fn defer_setup(&self, store: &dyn native::Store, linux_ack: bool) -> Result<()> {
        let _busy = self.exclusive()?;
        if self.status().phase != Phase::Legacy {
            return Err(Error::Locked);
        }
        if store.kind() == native::Kind::Unsupported {
            return Err(device_error(native::Error::Unavailable));
        }
        if cfg!(target_os = "linux") && !linux_ack {
            return Err(Error::Invalid("acknowledge Linux session protection first"));
        }
        let mut random = [0; 16];
        getrandom::fill(&mut random)
            .map_err(|_| Error::Invalid("secure randomness unavailable"))?;
        let suffix: String = random.iter().map(|b| format!("{b:02x}")).collect();
        let id = format!("{}{suffix}", self.guard().device_namespace()?);
        let epoch = self.gate.epoch();
        let key = store.create(&id).map_err(device_error)?;
        // A faulty/unavailable store must fail before any plaintext replacement.
        let proof = store.read(&id).map_err(device_error);
        if self.gate.epoch() != epoch || !proof.as_ref().is_ok_and(|p| p.as_ref() == key.as_ref()) {
            let _ = store.remove(&id);
            return Err(device_error(native::Error::Unavailable));
        }
        self.cancel_setup();
        let result = self.install_legacy(key.as_ref(), true, || {
            Vault::migrate_device(&self.path, key.as_ref(), &id)
        });
        // Never delete the only key after an encrypted installation, even if reopening failed.
        if result.is_err() && self.status().phase == Phase::Legacy {
            let _ = store.remove(&id);
        }
        result
    }
    pub fn unlock_device(&self, store: &dyn native::Store) -> Result<()> {
        let _busy = self.exclusive()?;
        if self.status().phase == Phase::Unlocked {
            return Ok(());
        }
        let epoch = self.gate.epoch();
        let id = {
            let mut vault = self.guard();
            self.reattach(&mut vault)?;
            if !vault.is_encrypted() {
                self.phase(self.closed(&vault));
                self.notify();
            }
            vault.device_id()?
        }
        .ok_or(Error::Invalid("device protection is not enabled"))?;
        self.phase(Phase::Changing);
        self.notify();
        let key = store.read(&id).map_err(device_error);
        let mut vault = self.guard();
        let result = key.and_then(|key| {
            if self.gate.epoch() != epoch {
                return Err(Error::Locked);
            }
            vault.unlock_in_place(key.as_ref())
        });
        self.finish_auth(epoch, &mut vault, result)
    }
    fn install_legacy(
        &self,
        password: &[u8],
        device_only: bool,
        install: impl FnOnce() -> Result<openward_vault::LockedVault>,
    ) -> Result<()> {
        let epoch = self.gate.epoch();
        if self.status().phase != Phase::Legacy {
            return Err(Error::Locked);
        }
        // Whatever way this ends, a panic too, they go with it.
        let barriers = self
            .resources()
            .iter()
            .map(|resource| resource.encrypting())
            .collect::<Result<Vec<_>>>()?;
        let result = self.install_closed(epoch, password, device_only, install);
        // Unless it may be encrypted already, and its key is not at hand: until
        // it opens, what is protected would still be written in the clear.
        if self.status().phase == Phase::Locked {
            *self.barriers.lock().unwrap_or_else(|e| e.into_inner()) = barriers;
        }
        result
    }
    fn install_closed(
        &self,
        epoch: u64,
        password: &[u8],
        device_only: bool,
        install: impl FnOnce() -> Result<openward_vault::LockedVault>,
    ) -> Result<()> {
        if self.gate.epoch() != epoch {
            return Err(Error::Locked);
        }
        // What takes its place meanwhile, before there is anything to undo.
        let nothing = Vault::open_in_memory()?;
        // Revoke all old async results before replacing the on-disk authority.
        if !self
            .gate
            .close_when(|| self.status().phase == Phase::Legacy)
        {
            return Err(Error::Locked);
        }
        let install_epoch = epoch.checked_add(1).ok_or(Error::Locked)?;
        self.phase(Phase::Changing);
        self.notify();
        let mut vault = self.guard();
        drop(std::mem::replace(&mut *vault, nothing));
        self.detached.store(true, Ordering::Release);
        // Release migration's retained process lock before opening the same path.
        let result = install().map(drop);
        if let Err(e) = self.reattach(&mut vault) {
            // Closed, with what opens it at hand: that tries again.
            self.needs_password.store(device_only, Ordering::Release);
            self.recovery_available
                .store(!device_only, Ordering::Release);
            self.phase(Phase::Locked);
            self.notify();
            return Err(e);
        }
        if !vault.is_encrypted() {
            // A pre-install failure restores the original complete plaintext vault.
            if self.gate.open(install_epoch) {
                self.phase(Phase::Legacy);
            } else {
                self.phase(Phase::LegacyPaused);
            }
            self.notify();
            return result;
        }
        let unlocked = result.and_then(|()| vault.unlock_in_place(password));
        self.finish_auth(install_epoch, &mut vault, unlocked)
    }
    /// Rotation requires the current password, including on a biometrically
    /// unlocked session. The old kit stays active until confirmation commits.
    pub fn prepare_recovery(&self, password: zeroize::Zeroizing<String>) -> Result<SetupView> {
        self.require_password()?;
        let _busy = self.exclusive()?;
        let epoch = self.gate.ticket()?;
        let credentials = self.guard().credentials()?;
        credentials.verify_password(password.as_bytes())?;
        let kit = openward_crypto::unlock::RecoveryKit::generate()?;
        let text = kit.text();
        let access = self.gate.read()?;
        if access.epoch() != epoch {
            return Err(Error::Locked);
        }
        *self.setup.lock().unwrap_or_else(|e| e.into_inner()) =
            Some(Setup::new(SetupKind::Rotation(epoch), password, kit));
        Ok(SetupView {
            kit: text,
            confirm_groups: [3, 12],
        })
    }
    pub fn change_password(
        &self,
        authorization: &[u8],
        use_kit: bool,
        password: &str,
        store: &dyn native::Store,
    ) -> Result<()> {
        let _busy = self.exclusive()?;
        self.require_password()?;
        let epoch = self.gate.ticket()?;
        require_strong(password)?;
        let (params, _) = openward_crypto::password::calibrate()?;
        // Seconds of Argon2id on a copy: the vault stays free meanwhile, and
        // the gate always comes before it.
        let (credentials, id) = {
            let vault = self.guard();
            (vault.credentials()?, vault.native_id().ok().flatten())
        };
        let update =
            credentials.password_change(authorization, use_kit, password.as_bytes(), params)?;
        let access = self.gate.read()?;
        if access.epoch() != epoch {
            return Err(Error::Locked);
        }
        self.guard().apply_credential_update(update)?;
        self.native_enabled.store(false, Ordering::Release);
        self.recovery_available.store(true, Ordering::Release);
        self.cancel_setup();
        drop(access);
        self.notify();
        // The obsolete OS item has no active database wrapper after commit.
        // Failure to remove an orphan cannot make the old factor usable again.
        if let Some(id) = id {
            let _ = store.remove(&id);
        }
        Ok(())
    }
    /// Only the currently prepared kit can be printed. No active kit is exposed
    /// merely because biometrics previously opened the vault.
    pub fn prepared_recovery_qr(&self) -> Result<Vec<u8>> {
        let _access = self.gate.control_read()?;
        recovery_document::qr(&self.prepared()?.kit)
    }
    /// `date`: today's where the user is, as YYYY-MM-DD.
    pub fn export_prepared_recovery(
        &self,
        path: &Path,
        language: SheetLanguage,
        date: &str,
    ) -> Result<()> {
        let epoch = self.gate.control_read()?.epoch();
        if path.extension().and_then(|s| s.to_str()) != Some("pdf") {
            return Err(Error::Invalid("choose a new .pdf file"));
        }
        let document = recovery_document::pdf(&self.prepared()?.kit, language, date)?;
        let parent = path.parent().ok_or(Error::Invalid("invalid PDF path"))?;
        let mut file = tempfile::NamedTempFile::new_in(parent)?;
        use std::io::Write;
        file.write_all(&document)?;
        file.as_file().sync_all()?;
        let access = self.gate.control_read()?;
        if access.epoch() != epoch {
            return Err(Error::Locked);
        }
        // Never overwrite a vault, a symlink, or a previously saved kit.
        file.persist_noclobber(path).map_err(|e| e.error)?;
        Ok(())
    }
    pub fn resume_legacy(&self) -> Result<()> {
        let _busy = self.exclusive()?;
        if self.status().phase != Phase::LegacyPaused || self.guard().is_encrypted() {
            return Err(Error::Invalid("not a paused plaintext vault"));
        }
        self.gate.open(self.gate.epoch());
        self.phase(Phase::Legacy);
        self.notify();
        Ok(())
    }
    pub fn lock(&self) -> Result<()> {
        self.cancel_setup();
        if self.status().phase == Phase::Legacy {
            self.gate.close_when(|| true);
            self.gate.open(self.gate.epoch());
            return Err(Error::Invalid("encrypt the vault before locking"));
        }
        self.gate.close_when(|| true);
        self.lock_closed()
    }
    fn lock_closed(&self) -> Result<()> {
        self.cancel_setup();
        self.phase(Phase::Locked);
        self.notify();
        for resource in self.resources() {
            resource.lock();
        }
        let mut v = self.guard();
        if v.is_encrypted() {
            v.lock_in_place()?;
        } else if self.closed(&v) == Phase::LegacyPaused {
            self.phase(Phase::LegacyPaused);
            self.notify();
        }
        Ok(())
    }
    /// How long it may go unused before it locks, if it is to lock by itself.
    fn idle_limit(&self) -> Option<Duration> {
        let limit = Duration::from_secs(self.timeout.load(Ordering::Acquire));
        let locks = !limit.is_zero() && self.status().phase == Phase::Unlocked;
        locks.then_some(limit)
    }
    /// Waits until it is one that locks by itself: until then there is no use
    /// in [`Self::enforce_idle`].
    pub(crate) async fn may_lock(&self) {
        loop {
            // Listening before looking: an unlock in between is not missed.
            let mut changed = std::pin::pin!(self.limit_changed.notified());
            changed.as_mut().enable();
            if self.idle_limit().is_some() {
                return;
            }
            changed.await;
        }
    }
    /// Locks if nobody has used the vault for as long as was chosen. Asked
    /// every second while [it may](Self::may_lock), and by a phone as it comes
    /// back to the front: until then it neither waits for a read nor holds one
    /// up.
    pub fn enforce_idle(&self) -> Result<bool> {
        #[cfg(test)]
        self.looks.fetch_add(1, Ordering::Relaxed);
        self.enforce_idle_at(Moment::now())
    }
    fn enforce_idle_at(&self, now: Moment) -> Result<bool> {
        let Some(limit) = self.idle_limit() else {
            return Ok(false);
        };
        let due = || {
            let last = *self.activity.lock().unwrap_or_else(|e| e.into_inner());
            now.since(last) >= limit
        };
        if !self.gate.close_when(due) {
            return Ok(false);
        }
        self.lock_closed()?;
        Ok(true)
    }
    #[cfg(test)]
    pub(crate) fn looks(&self) -> u64 {
        self.looks.load(Ordering::Relaxed)
    }
    pub fn path(&self) -> &Path {
        &self.path
    }
}

fn device_error(_: native::Error) -> Error {
    Refusal::SystemKey(
        "device key unavailable; unlock the original OS keyring or finish password setup before moving the vault",
    )
    .into()
}
fn native_error(error: native::Error) -> Error {
    Refusal::SystemKey(match error {
        native::Error::Cancelled => "native authentication cancelled",
        native::Error::Unavailable => "native authentication unavailable; use your password",
        native::Error::Missing => "native unlock key missing; use your password",
        native::Error::Failed(_) => "native authentication failed; use your password",
    })
    .into()
}

impl Drop for VaultSession {
    fn drop(&mut self) {
        self.gate.close_when(|| true);
        for resource in self.resources() {
            resource.lock();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use openward_vault::proto::{Data, Host};
    fn session() -> (tempfile::TempDir, VaultSession) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let mut v = Vault::create_encrypted(
            &path,
            b"public test password",
            openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
        )
        .unwrap();
        v.create(Data::Host(Host {
            label: "private host".into(),
            address: "private.example".into(),
            ..Host::default()
        }))
        .unwrap();
        drop(v);
        (dir, VaultSession::open(&path).unwrap())
    }
    #[test]
    fn locked_at_start_wrong_password_retains_process_lock_and_roundtrips() {
        let (_dir, s) = session();
        assert_eq!(s.status().phase, Phase::Locked);
        assert!(matches!(s.access(), Err(Error::Locked)));
        assert!(s.unlock(b"wrong password").is_err());
        assert!(matches!(
            Vault::open_locked(s.path()),
            Err(Error::OpenElsewhere)
        ));
        s.unlock(b"public test password").unwrap();
        assert_eq!(s.access().unwrap().items().count(), 1);
        s.lock().unwrap();
        assert!(s.gate.ticket().is_err());
        assert!(s.access().is_err());
        s.unlock(b"public test password").unwrap();
        assert_eq!(s.access().unwrap().hosts()[0].1.label, "private host");
    }
    fn params(passes: u32) -> openward_crypto::password::KdfParams {
        openward_crypto::password::KdfParams::new(65536, passes).unwrap()
    }
    #[test]
    fn a_dearer_password_box_replaces_the_old_one_and_opens_the_same_vault() {
        let (_dir, s) = session();
        s.unlock(b"public test password").unwrap();
        let cost = |s: &VaultSession| s.guard().credentials().unwrap().kdf_params();
        assert_eq!(cost(&s), params(1));
        // Nothing to gain, or a password that is not this vault's.
        assert!(
            !s.review_password_cost(b"public test password", || Ok(params(1)))
                .unwrap()
        );
        assert!(
            s.review_password_cost(b"another password", || Ok(params(2)))
                .is_err()
        );
        assert_eq!(cost(&s), params(1));
        // Locked meanwhile: what was being prepared is dropped.
        assert!(
            s.review_password_cost(b"public test password", || {
                s.lock().unwrap();
                s.unlock(b"public test password").unwrap();
                Ok(params(2))
            })
            .is_err()
        );
        assert_eq!(cost(&s), params(1));
        assert!(
            s.review_password_cost(b"public test password", || Ok(params(2)))
                .unwrap()
        );
        assert_eq!(cost(&s), params(2));
        let path = s.path().to_owned();
        drop(s);
        let s = VaultSession::open(&path).unwrap();
        assert!(s.unlock(b"wrong password").is_err());
        s.unlock(b"public test password").unwrap();
        assert_eq!(cost(&s), params(2));
        assert_eq!(s.access().unwrap().hosts()[0].1.label, "private host");
    }
    #[test]
    fn initial_security_snapshot_cannot_overtake_a_lock_notification() {
        let (_dir, s) = session();
        let s = Arc::new(s);
        s.unlock(b"public test password").unwrap();
        let (entered, wait) = std::sync::mpsc::channel();
        let (resume, rx) = std::sync::mpsc::channel();
        let rx = Mutex::new(rx);
        let phases = Arc::new(Mutex::new(Vec::new()));
        let initial = AtomicBool::new(true);
        std::thread::scope(|scope| {
            let weak = Arc::downgrade(&s);
            let observed = Arc::clone(&phases);
            let watcher_session = Arc::clone(&s);
            let watcher = scope.spawn(move || {
                watcher_session.watch(Arc::new(move || {
                    let phase = weak.upgrade().unwrap().status().phase;
                    if initial.swap(false, Ordering::AcqRel) {
                        entered.send(()).unwrap();
                        rx.lock().unwrap().recv().unwrap();
                    }
                    observed.lock().unwrap().push(phase);
                }))
            });
            wait.recv_timeout(Duration::from_secs(3)).unwrap();
            let locked = scope.spawn(|| s.lock());
            let deadline = Instant::now() + Duration::from_secs(3);
            while s.status().phase != Phase::Locked {
                assert!(Instant::now() < deadline, "lock did not revoke access");
                std::thread::sleep(Duration::from_millis(1));
            }
            resume.send(()).unwrap();
            watcher.join().unwrap();
            locked.join().unwrap().unwrap();
        });
        assert_eq!(*phases.lock().unwrap(), [Phase::Unlocked, Phase::Locked]);
    }
    /// The auto-lock time is a preference: a file that cannot be read is
    /// the default one, never an app that does not start.
    #[test]
    fn an_unreadable_auto_lock_setting_is_the_default_and_can_be_set_again() {
        let (_dir, s) = session();
        let path = s.path().to_owned();
        let policy = path.with_extension("security.json");
        drop(s);
        std::fs::write(&policy, [0xff, 0xfe, 0x00, 0x39]).unwrap();
        let s = VaultSession::open(&path).unwrap();
        assert_eq!(s.status().auto_lock_seconds, 900);
        s.unlock(b"public test password").unwrap();
        s.set_auto_lock(60).unwrap();
        drop(s);
        let s = VaultSession::open(&path).unwrap();
        assert_eq!(s.status().auto_lock_seconds, 60);
    }
    #[test]
    fn activity_deadline_and_stale_async_tickets() {
        let (_dir, s) = session();
        s.unlock(b"public test password").unwrap();
        let ticket = s.gate.ticket().unwrap();
        let start = *s.activity.lock().unwrap();
        let after = |awake, asleep| later(start, awake, asleep);
        assert!(!s.enforce_idle_at(after(899, 0)).unwrap());
        assert!(s.enforce_idle_at(after(900, 0)).unwrap());
        s.unlock(b"public test password").unwrap();
        assert!(s.gate.check(ticket).is_err());
        s.set_auto_lock(0).unwrap();
        assert!(!s.enforce_idle_at(after(100_000, 0)).unwrap());
    }
    /// `awake` seconds of both clocks and `asleep` of the wall's alone.
    fn later(from: Moment, awake: u64, asleep: u64) -> Moment {
        Moment {
            steady: from.steady + Duration::from_secs(awake),
            wall: from.wall + Duration::from_secs(awake + asleep),
        }
    }
    /// SG-105: the lid closed after two minutes, and opened eight hours on.
    #[test]
    fn the_time_asleep_counts_as_time_without_use() {
        let (_dir, s) = session();
        s.unlock(b"public test password").unwrap();
        let start = *s.activity.lock().unwrap();
        assert!(!s.enforce_idle_at(later(start, 120, 700)).unwrap());
        assert!(s.enforce_idle_at(later(start, 120, 8 * 3600)).unwrap());
        assert_eq!(s.status().phase, Phase::Locked);
        // The wall's clock set back an hour does not put it off either.
        s.unlock(b"public test password").unwrap();
        let start = *s.activity.lock().unwrap();
        let back = Moment {
            steady: start.steady + Duration::from_secs(900),
            wall: start.wall - Duration::from_secs(3600),
        };
        assert!(s.enforce_idle_at(back).unwrap());
    }
    /// Runs `f` on a thread of its own: true if it ends in time. One that
    /// does not is left there, so that the test fails instead of hanging.
    fn ends(f: impl FnOnce() + Send + 'static) -> bool {
        let (done, wait) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            f();
            let _ = done.send(());
        });
        wait.recv_timeout(Duration::from_secs(3)).is_ok()
    }
    /// SG-104: the timer looked at the deadline with the gate in its hands,
    /// so one long read held it, and it held every read after it.
    #[test]
    fn the_idle_timer_waits_for_nobody_while_nothing_is_due() {
        let (_dir, s) = session();
        let s = Arc::new(s);
        s.unlock(b"public test password").unwrap();
        let reading = s.gate.read().unwrap();
        let timer = Arc::clone(&s);
        assert!(ends(move || assert!(!timer.enforce_idle().unwrap())));
        let reader = Arc::clone(&s);
        assert!(ends(move || drop(reader.gate.read().unwrap())));
        drop(reading);
    }
    /// SG-104: one that holds the vault asks the gate, and one that the gate
    /// let in asks for the vault. With a lock on its way in between, each
    /// waited for the next.
    #[test]
    fn a_lock_on_its_way_never_closes_a_circle_of_waits() {
        let (_dir, s) = session();
        let s = Arc::new(s);
        s.unlock(b"public test password").unwrap();
        let (step, steps) = std::sync::mpsc::channel();
        let (resume, resumed) = std::sync::mpsc::channel::<()>();
        let holds_vault = Arc::clone(&s);
        let first = step.clone();
        let backwards = std::thread::spawn(move || {
            let _vault = holds_vault.guard();
            first.send(()).unwrap();
            resumed.recv().unwrap();
            // Whatever it says, it says it.
            holds_vault.gate.read().is_ok()
        });
        steps.recv_timeout(Duration::from_secs(3)).unwrap();
        let reads = Arc::clone(&s);
        let reading = std::thread::spawn(move || {
            let _permission = reads.gate.read().unwrap();
            step.send(()).unwrap();
            drop(reads.guard());
        });
        steps.recv_timeout(Duration::from_secs(3)).unwrap();
        let locks = Arc::clone(&s);
        let locking = std::thread::spawn(move || locks.lock().unwrap());
        // Until the lock is waiting for the reader.
        let deadline = Instant::now() + Duration::from_secs(3);
        while s.gate.is_open() {
            assert!(Instant::now() < deadline, "the lock did not begin");
            std::thread::sleep(Duration::from_millis(1));
        }
        resume.send(()).unwrap();
        assert!(
            ends(move || {
                assert!(!backwards.join().unwrap(), "no lease once it is closing");
                reading.join().unwrap();
                locking.join().unwrap();
            }),
            "the lock, the reader and who holds the vault wait for each other"
        );
        assert_eq!(s.status().phase, Phase::Locked);
        s.unlock(b"public test password").unwrap();
    }
}

#[cfg(test)]
mod factor_tests {
    use super::*;
    use native::{Key, Kind, Store};
    struct FakeStore {
        kind: Kind,
        keys: Mutex<std::collections::HashMap<String, [u8; 32]>>,
        fail: AtomicBool,
    }
    impl FakeStore {
        fn new(kind: Kind) -> Self {
            Self {
                kind,
                keys: Mutex::default(),
                fail: AtomicBool::new(false),
            }
        }
    }
    impl Store for FakeStore {
        fn kind(&self) -> Kind {
            self.kind
        }
        fn create(&self, id: &str) -> std::result::Result<Key, native::Error> {
            self.keys.lock().unwrap().insert(id.into(), [19; 32]);
            Ok(zeroize::Zeroizing::new([19; 32]))
        }
        fn read(&self, id: &str) -> std::result::Result<Key, native::Error> {
            if self.fail.load(Ordering::Acquire) {
                return Err(native::Error::Cancelled);
            }
            self.keys
                .lock()
                .unwrap()
                .get(id)
                .copied()
                .map(zeroize::Zeroizing::new)
                .ok_or(native::Error::Missing)
        }
        fn remove(&self, id: &str) -> std::result::Result<(), native::Error> {
            self.keys.lock().unwrap().remove(id);
            Ok(())
        }
    }
    fn session() -> (tempfile::TempDir, Arc<VaultSession>) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        drop(
            Vault::create_encrypted(
                &path,
                b"public test password",
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
            )
            .unwrap(),
        );
        let s = Arc::new(VaultSession::open(&path).unwrap());
        (dir, s)
    }
    /// SG-104: it held the vault through seconds of Argon2id and then asked
    /// for the gate, the other way round from everyone else. With somebody
    /// reading and the idle timer asking to write, the three waited forever.
    #[test]
    fn changing_the_password_never_waits_in_a_circle() {
        let (_dir, s) = session();
        s.unlock(b"public test password").unwrap();
        s.setup.lock().unwrap().replace(Setup::new(
            SetupKind::Rotation(s.gate.epoch()),
            zeroize::Zeroizing::new("public test password".into()),
            openward_crypto::unlock::RecoveryKit::from_secret(zeroize::Zeroizing::new([7; 32])),
        ));
        let done = Arc::new(AtomicBool::new(false));
        let reads = Arc::new(AtomicU64::new(0));
        for idle in [false, true] {
            let (s, done, reads) = (Arc::clone(&s), Arc::clone(&done), Arc::clone(&reads));
            std::thread::spawn(move || {
                while !done.load(Ordering::Acquire) {
                    if idle {
                        s.gate.close_when(|| false);
                    } else {
                        let _access = s.gate.read().unwrap();
                        drop(s.access().unwrap());
                        reads.fetch_add(1, Ordering::AcqRel);
                    }
                    std::thread::sleep(Duration::from_millis(1));
                }
            });
        }
        let (finished, wait) = std::sync::mpsc::channel();
        let writer = Arc::clone(&s);
        std::thread::spawn(move || {
            let kit =
                openward_crypto::unlock::RecoveryKit::from_secret(zeroize::Zeroizing::new([7; 32]))
                    .text();
            let groups: Vec<_> = kit.split('-').collect();
            writer.complete_setup(groups[3], groups[12]).unwrap();
            writer
                .change_password(
                    b"public test password",
                    false,
                    "Meteor-7-Parchment-Unfurl-Quartz-92!",
                    &FakeStore::new(Kind::TouchId),
                )
                .unwrap();
            finished.send(()).unwrap();
        });
        let result = wait.recv_timeout(Duration::from_secs(60));
        done.store(true, Ordering::Release);
        assert!(result.is_ok(), "deadlock, after {reads:?} reads");
        // It kept reading all along, not only before and after.
        assert!(reads.load(Ordering::Acquire) > 20, "{reads:?}");
    }
    #[test]
    fn onboarding_blocks_plaintext_and_later_requires_a_working_keystore() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let s = VaultSession::open(&path).unwrap();
        s.require_onboarding().unwrap();
        assert!(s.onboarding_required());
        assert!(s.gate.read().is_err());
        assert!(s.access().is_err());
        let store = FakeStore::new(Kind::SessionKeyring);
        if cfg!(target_os = "linux") {
            assert!(s.defer_setup(&store, false).is_err());
        }
        store.fail.store(true, Ordering::Release);
        assert!(s.defer_setup(&store, true).is_err());
        assert!(store.keys.lock().unwrap().is_empty());
        assert!(!s.guard().is_encrypted());
        assert!(s.gate.read().is_err());
        store.fail.store(false, Ordering::Release);
        s.defer_setup(&store, true).unwrap();
        assert!(s.needs_password());
        assert!(!s.onboarding_required());
        assert!(s.gate.read().is_ok());
        assert!(
            s.prepare_recovery(zeroize::Zeroizing::new("wrong".into()))
                .is_err()
        );
        assert!(s.enable_native(&store, true).is_err());
        s.lock().unwrap();
        store.fail.store(true, Ordering::Release);
        assert!(s.unlock_device(&store).is_err());
        assert!(s.gate.read().is_err());
        store.fail.store(false, Ordering::Release);
        s.unlock_device(&store).unwrap();
        drop(s);
        let s = VaultSession::open(&path).unwrap();
        assert!(s.needs_password());
        assert!(s.gate.read().is_err());
        s.unlock_device(&store).unwrap();
        let pending = s
            .prepare_setup(zeroize::Zeroizing::new(
                "D8-Conductor-Marzipan-Fjord-87!".into(),
            ))
            .unwrap();
        let groups: Vec<_> = pending.kit.split('-').collect();
        store.fail.store(true, Ordering::Release);
        assert!(
            s.complete_setup_using(groups[3], groups[12], &store)
                .is_err()
        );
        assert!(s.needs_password());
        // The same kit: its sheet may be on paper by now.
        store.fail.store(false, Ordering::Release);
        s.complete_setup_using(groups[3], groups[12], &store)
            .unwrap();
        assert!(!s.needs_password());
        assert!(store.keys.lock().unwrap().is_empty());
        s.lock().unwrap();
        assert!(s.unlock_device(&store).is_err());
        s.recover(&pending.kit).unwrap();
        assert!(s.gate.read().is_ok());
    }
    #[test]
    fn plaintext_choice_persists_and_discards_an_unfinished_setup() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let s = VaultSession::open(&path).unwrap();
        s.require_onboarding().unwrap();
        let pending = s
            .prepare_setup(zeroize::Zeroizing::new(
                "D8-Conductor-Marzipan-Fjord-87!".into(),
            ))
            .unwrap();
        s.continue_without_encryption().unwrap();
        let groups: Vec<_> = pending.kit.split('-').collect();
        assert!(s.complete_setup(groups[3], groups[12]).is_err());
        assert!(!s.guard().is_encrypted());
        assert!(s.gate.read().is_ok());
        drop(s);

        let s = VaultSession::open(&path).unwrap();
        s.require_onboarding().unwrap();
        assert!(!s.status().onboarding_required);
        assert!(!s.needs_password());
        assert!(!s.guard().is_device_only().unwrap());
        assert!(s.access().is_ok());
    }
    #[test]
    fn choosing_encryption_requires_a_confirmed_password_and_kit() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let s = VaultSession::open(&path).unwrap();
        s.require_onboarding().unwrap();
        let pending = s
            .prepare_setup(zeroize::Zeroizing::new(
                "D8-Conductor-Marzipan-Fjord-87!".into(),
            ))
            .unwrap();
        assert!(!s.prepared_recovery_qr().unwrap().is_empty());
        assert!(s.gate.ticket().is_err());
        let groups: Vec<_> = pending.kit.split('-').collect();
        s.complete_setup(groups[3], groups[12]).unwrap();
        assert!(!s.onboarding_required());
        assert!(!s.needs_password());
        assert!(s.gate.read().is_ok());
        s.lock().unwrap();
        s.recover(&pending.kit).unwrap();
    }
    #[test]
    fn recovery_confirmation_cancellation_and_password_reauthorization() {
        let (dir, s) = session();
        s.unlock(b"public test password").unwrap();
        assert!(
            s.prepare_recovery(zeroize::Zeroizing::new("wrong".into()))
                .is_err()
        );
        let pending = s
            .prepare_recovery(zeroize::Zeroizing::new("public test password".into()))
            .unwrap();
        let groups: Vec<_> = pending.kit.split('-').collect();
        assert!(!s.prepared_recovery_qr().unwrap().is_empty());
        let pdf = dir.path().join("kit.pdf");
        let export = || s.export_prepared_recovery(&pdf, SheetLanguage::Spanish, "2026-12-24");
        export().unwrap();
        assert!(std::fs::read(&pdf).unwrap().starts_with(b"%PDF-1.4"));
        assert!(export().is_err());
        s.lock().unwrap();
        assert!(s.complete_setup(groups[3], groups[12]).is_err());
        assert!(s.recover(&pending.kit).is_err());
        s.unlock(b"public test password").unwrap();
        let pending = s
            .prepare_recovery(zeroize::Zeroizing::new("public test password".into()))
            .unwrap();
        let groups: Vec<_> = pending.kit.split('-').collect();
        assert!(matches!(
            s.complete_setup("WRNG", groups[12]),
            Err(Error::Refused(Refusal::KitGroups))
        ));
        s.complete_setup(groups[3], groups[12]).unwrap();
        assert!(s.prepared_recovery_qr().is_err());
        // The one of the sheet is the one that opens it.
        let kit = openward_crypto::unlock::RecoveryKit::parse(&pending.kit).unwrap();
        assert_eq!(
            s.access().unwrap().recovery_fingerprint().unwrap(),
            Some(kit.fingerprint())
        );
        let store = FakeStore::new(Kind::TouchId);
        s.enable_native(&store, false).unwrap();
        const NEXT: &str = "Meteor-7-Parchment-Unfurl-Quartz-92!";
        assert!(s.change_password(b"wrong", false, NEXT, &store).is_err());
        assert!(s.status().native_enabled);
        assert!(
            s.change_password(b"public test password", false, "weak", &store)
                .is_err()
        );
        s.change_password(pending.kit.as_bytes(), true, NEXT, &store)
            .unwrap();
        assert!(!s.status().native_enabled);
        assert!(store.keys.lock().unwrap().is_empty());
        s.lock().unwrap();
        assert!(s.unlock(b"public test password").is_err());
        s.recover(&pending.kit).unwrap();
        s.lock().unwrap();
        s.unlock(NEXT.as_bytes()).unwrap();
    }
    #[test]
    fn damaged_optional_factors_leave_password_unlock_and_reenrollment_available() {
        let (dir, s) = session();
        drop(s);
        let path = dir.path().join("vault.db");
        let db = rusqlite::Connection::open(&path).unwrap();
        for name in ["local_native_v1", "local_recovery_v1"] {
            db.execute(
                "INSERT INTO meta VALUES (?1,?2)",
                rusqlite::params![name, vec![0u8; 65536]],
            )
            .unwrap();
        }
        drop(db);
        let s = VaultSession::open(&path).unwrap();
        assert_eq!(s.status().phase, Phase::Locked);
        assert!(!s.status().native_enabled);
        assert!(!s.status().recovery_available);
        assert!(s.access().is_err());
        s.unlock(b"public test password").unwrap();
        let store = FakeStore::new(Kind::TouchId);
        s.enable_native(&store, false).unwrap();
        s.lock().unwrap();
        s.unlock_native(&store).unwrap();
        assert_eq!(s.status().phase, Phase::Unlocked);
    }
    #[test]
    fn native_cancel_and_linux_ack_keep_password_fallback_and_default_off() {
        let (_dir, s) = session();
        let store = FakeStore::new(Kind::SessionKeyring);
        assert!(!s.status().native_enabled);
        s.unlock(b"public test password").unwrap();
        assert!(s.enable_native(&store, false).is_err());
        assert!(store.keys.lock().unwrap().is_empty());
        s.enable_native(&store, true).unwrap();
        assert!(s.status().native_enabled);
        s.lock().unwrap();
        store.fail.store(true, Ordering::Release);
        assert!(s.unlock_native(&store).is_err());
        assert_eq!(s.status().phase, Phase::Locked);
        assert!(s.gate.ticket().is_err());
        s.unlock(b"public test password").unwrap();
        s.lock().unwrap();
        store.fail.store(false, Ordering::Release);
        s.unlock_native(&store).unwrap();
        s.disable_native(&store).unwrap();
        assert!(!s.status().native_enabled);
        assert!(store.keys.lock().unwrap().is_empty());
    }
    struct Paused<'a> {
        inner: &'a FakeStore,
        entered: std::sync::mpsc::Sender<()>,
        resume: Mutex<std::sync::mpsc::Receiver<()>>,
    }
    impl Store for Paused<'_> {
        fn kind(&self) -> Kind {
            Kind::TouchId
        }
        fn create(&self, id: &str) -> std::result::Result<Key, native::Error> {
            self.inner.create(id)
        }
        fn remove(&self, id: &str) -> std::result::Result<(), native::Error> {
            self.inner.remove(id)
        }
        fn read(&self, id: &str) -> std::result::Result<Key, native::Error> {
            self.entered.send(()).unwrap();
            self.resume.lock().unwrap().recv().unwrap();
            self.inner.read(id)
        }
    }
    #[test]
    fn pending_native_auth_cannot_reopen_after_suspend_or_block_the_lock() {
        let (_dir, s) = session();
        let store = FakeStore::new(Kind::TouchId);
        s.unlock(b"public test password").unwrap();
        s.enable_native(&store, false).unwrap();
        s.lock().unwrap();
        let (entered, wait) = std::sync::mpsc::channel();
        let (resume, rx) = std::sync::mpsc::channel();
        let paused = Paused {
            inner: &store,
            entered,
            resume: Mutex::new(rx),
        };
        std::thread::scope(|scope| {
            let handle = scope.spawn(|| s.unlock_native(&paused));
            wait.recv_timeout(Duration::from_secs(3)).unwrap();
            s.lock().unwrap();
            assert!(s.unlock(b"public test password").is_err());
            resume.send(()).unwrap();
            assert!(handle.join().unwrap().is_err());
        });
        assert_eq!(s.status().phase, Phase::Locked);
        assert!(s.access().is_err());
        s.unlock(b"public test password").unwrap();
    }
    #[test]
    fn mandatory_kit_is_installed_atomically_and_timeout_survives_restart() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let s = VaultSession::open(&path).unwrap();
        assert!(
            s.prepare_setup(zeroize::Zeroizing::new("password1234".into()))
                .is_err()
        );
        let setup = s
            .prepare_setup(zeroize::Zeroizing::new(
                "Meteor-7-Parchment-Unfurl-Quartz-92!".into(),
            ))
            .unwrap();
        let kit = setup.kit;
        let groups: Vec<_> = kit.split('-').collect();
        s.complete_setup(groups[3], groups[12]).unwrap();
        assert_eq!(s.status().phase, Phase::Unlocked);
        assert!(s.status().recovery_available);
        s.set_auto_lock(60).unwrap();
        assert!(s.set_auto_lock(86401).is_err());
        s.lock().unwrap();
        s.recover(&kit).unwrap();
        drop(s);
        let s = VaultSession::open(&path).unwrap();
        assert_eq!(s.status().auto_lock_seconds, 60);
        assert_eq!(s.status().phase, Phase::Locked);
        s.recover(&kit).unwrap();
    }
    #[test]
    fn cancelling_setup_erases_the_pending_secret_and_preserves_legacy() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let s = VaultSession::open(&path).unwrap();
        let setup = s
            .prepare_setup(zeroize::Zeroizing::new(
                "Meteor-7-Parchment-Unfurl-Quartz-92!".into(),
            ))
            .unwrap();
        let groups: Vec<_> = setup.kit.split('-').collect();
        s.cancel_setup();
        assert!(s.complete_setup(groups[3], groups[12]).is_err());
        assert_eq!(s.status().phase, Phase::Legacy);
        assert!(!s.guard().is_encrypted());
    }

    const STRONG: &str = "Meteor-7-Parchment-Unfurl-Quartz-92!";
    fn plain() -> (tempfile::TempDir, VaultSession) {
        let dir = tempfile::tempdir().unwrap();
        let s = VaultSession::open(&dir.path().join("vault.db")).unwrap();
        s.access()
            .unwrap()
            .create(openward_vault::proto::Data::Host(
                openward_vault::proto::Host {
                    label: "kept".into(),
                    address: "kept.invalid".into(),
                    ..Default::default()
                },
            ))
            .unwrap();
        (dir, s)
    }
    fn hosts(s: &VaultSession) -> usize {
        s.access().unwrap().hosts().len()
    }
    /// SG-109: a slip in the groups lost the kit, with its sheet already on
    /// paper.
    #[test]
    fn a_slip_in_the_groups_does_not_cost_the_kit() {
        let (_dir, s) = plain();
        let prepare = || {
            s.prepare_setup(zeroize::Zeroizing::new(STRONG.into()))
                .unwrap()
                .kit
        };
        let kit = prepare();
        let groups: Vec<_> = kit.split('-').collect();
        for _ in 1..KIT_TRIES {
            assert!(matches!(
                s.complete_setup(groups[3], "WRNG"),
                Err(Error::Refused(Refusal::KitGroups))
            ));
            assert!(s.prepared_recovery_qr().is_ok());
        }
        // Not forever: whoever keeps guessing does not have the sheet.
        for _ in 0..2 {
            assert!(matches!(
                s.complete_setup("WRNG", groups[12]),
                Err(Error::Refused(Refusal::SetupExpired))
            ));
        }
        assert!(matches!(
            s.complete_setup(groups[3], groups[12]),
            Err(Error::Refused(Refusal::SetupExpired))
        ));
        assert_eq!(s.status().phase, Phase::Legacy);
        let kit = prepare();
        let groups: Vec<_> = kit.split('-').collect();
        assert!(s.complete_setup("", "").is_err());
        s.complete_setup(&groups[3].to_lowercase(), groups[12])
            .unwrap();
        assert!(s.prepared_recovery_qr().is_err());
        s.lock().unwrap();
        s.recover(&kit).unwrap();
        assert_eq!(hosts(&s), 1);
    }
    struct Recording(AtomicBool);
    impl Protected for Recording {
        fn before_encrypt(&self) -> Result<()> {
            if self.0.load(Ordering::Acquire) {
                return Err(Refusal::SessionsOpen.into());
            }
            Ok(())
        }
        fn unlock(&self, _: &Vault) -> Result<()> {
            Ok(())
        }
        fn lock(&self) {}
    }
    /// SG-109: open sessions were only told at the end, and cost the kit too.
    #[test]
    fn open_sessions_are_told_before_there_is_a_kit_and_never_lose_it() {
        let (_dir, s) = plain();
        let recording = Arc::new(Recording(AtomicBool::new(true)));
        s.protect(Arc::clone(&recording) as Arc<dyn Protected>);
        let prepare = || s.prepare_setup(zeroize::Zeroizing::new(STRONG.into()));
        assert!(matches!(
            prepare().map(drop),
            Err(Error::Refused(Refusal::SessionsOpen))
        ));
        recording.0.store(false, Ordering::Release);
        let kit = prepare().unwrap().kit;
        let groups: Vec<_> = kit.split('-').collect();
        // One that came back on its own in the meantime.
        recording.0.store(true, Ordering::Release);
        assert!(matches!(
            s.complete_setup(groups[3], groups[12]),
            Err(Error::Refused(Refusal::SessionsOpen))
        ));
        assert_eq!(s.status().phase, Phase::Legacy);
        recording.0.store(false, Ordering::Release);
        s.complete_setup(groups[3], groups[12]).unwrap();
        assert_eq!(hosts(&s), 1);
    }
    /// What keeps sessions from beginning in the clear goes on until the key is
    /// at hand or there is not to be one, and no longer.
    #[test]
    fn what_waits_for_the_encryption_is_let_go_on_every_way_out() {
        struct Waits(Arc<()>);
        impl Protected for Waits {
            fn encrypting(&self) -> Result<Barrier> {
                Ok(Box::new(Arc::clone(&self.0)))
            }
            fn unlock(&self, _: &Vault) -> Result<()> {
                Ok(())
            }
            fn lock(&self) {}
        }
        let password = STRONG.as_bytes();
        let params = openward_crypto::password::KdfParams::new(65536, 1).unwrap();
        let session = || {
            let (dir, s) = plain();
            let barrier = Arc::new(());
            s.protect(Arc::new(Waits(Arc::clone(&barrier))));
            (dir, s, barrier)
        };
        // This one, the resource's and, while there is one, the barrier.
        let up = |barrier: &Arc<()>| Arc::strong_count(barrier) > 2;

        let (_dir, s, barrier) = session();
        let failed = s.install_legacy(password, false, || {
            assert!(up(&barrier));
            Err(Error::Invalid("test"))
        });
        assert!(failed.is_err());
        assert_eq!(s.status().phase, Phase::Legacy);
        assert!(!up(&barrier));
        s.install_legacy(password, false, || {
            Vault::migrate_encrypted(s.path(), password, params)
        })
        .unwrap();
        assert!(!up(&barrier));

        let (_dir, s, barrier) = session();
        let panicked = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            s.install_legacy(password, false, || panic!("test"))
        }));
        assert!(panicked.is_err());
        assert!(!up(&barrier));

        // Encrypted, or it may be, and it does not open yet.
        for encrypted in [true, false] {
            let (_dir, s, barrier) = session();
            let mut held = None;
            let failed = s.install_legacy(password, false, || {
                if encrypted {
                    drop(Vault::migrate_encrypted(s.path(), password, params)?);
                }
                held = Some(openward_vault::hold(s.path())?);
                Err(Error::Invalid("test"))
            });
            assert!(failed.is_err());
            assert!(s.unlock(password).is_err());
            assert_eq!(s.status().phase, Phase::Locked);
            assert!(up(&barrier));
            drop(held);
            if encrypted {
                assert!(s.unlock(b"wrong password").is_err());
                assert!(up(&barrier));
                s.unlock(password).unwrap();
            } else {
                assert!(s.unlock(password).is_err());
                assert_eq!(s.status().phase, Phase::LegacyPaused);
            }
            assert!(!up(&barrier));
        }
    }
    /// SG-122: whatever fails once the vault was let go of, the session ends
    /// in a phase that the user can get out of.
    #[test]
    fn a_vault_that_does_not_open_again_is_locked_until_it_does() {
        let password = STRONG.as_bytes();
        let params = openward_crypto::password::KdfParams::new(65536, 1).unwrap();
        let locked = |s: &VaultSession| {
            assert_eq!(s.status().phase, Phase::Locked);
            assert!(matches!(s.access(), Err(Error::Locked)));
            assert!(s.gate.read().is_err());
        };
        // Encrypted, and somebody else takes it before it opens again.
        let (_dir, s) = plain();
        let mut held = None;
        let failed = s.install_legacy(password, false, || {
            drop(Vault::migrate_encrypted(s.path(), password, params)?);
            held = Some(openward_vault::hold(s.path())?);
            Err(Error::MigrationInstalled("test".into()))
        });
        assert!(matches!(failed, Err(Error::OpenElsewhere)), "{failed:?}");
        locked(&s);
        // It is not taken for an empty vault in the clear.
        s.lock().unwrap();
        locked(&s);
        assert!(s.resume_legacy().is_err());
        assert!(s.unlock(password).is_err());
        locked(&s);
        drop(held);
        assert!(s.unlock(b"wrong password").is_err());
        locked(&s);
        s.unlock(password).unwrap();
        assert_eq!(hosts(&s), 1);

        // The same with the system's key.
        let (_dir, s) = plain();
        let store = FakeStore::new(Kind::SessionKeyring);
        let id = format!(
            "{}{}",
            s.guard().device_namespace().unwrap(),
            "0".repeat(32)
        );
        let key = store.create(&id).unwrap();
        let mut held = None;
        let failed = s.install_legacy(key.as_ref(), true, || {
            drop(Vault::migrate_device(s.path(), key.as_ref(), &id)?);
            held = Some(openward_vault::hold(s.path())?);
            Err(Error::MigrationInstalled("test".into()))
        });
        assert!(failed.is_err() && s.needs_password());
        assert!(s.unlock_device(&store).is_err());
        locked(&s);
        drop(held);
        s.unlock_device(&store).unwrap();
        assert_eq!(hosts(&s), 1);

        // Not encrypted after all: it waits for the user, whole.
        for device in [false, true] {
            let (_dir, s) = plain();
            let mut held = None;
            let failed = s.install_legacy(password, device, || {
                held = Some(openward_vault::hold(s.path())?);
                Err(Error::Invalid("test"))
            });
            assert!(failed.is_err());
            locked(&s);
            drop(held);
            if device {
                assert!(s.unlock_device(&store).is_err());
            } else {
                assert!(s.unlock(password).is_err());
            }
            assert_eq!(s.status().phase, Phase::LegacyPaused);
            assert!(!s.needs_password());
            s.resume_legacy().unwrap();
            assert_eq!(hosts(&s), 1);
        }
    }
}
