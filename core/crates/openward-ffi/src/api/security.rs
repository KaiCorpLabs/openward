//! Only public state leaves Rust. Entered passwords move into a zeroizing
//! buffer; native factors and derived/account/vault keys never enter Dart.
use super::{app::OpenWard, vault::VaultError};
use crate::frb_generated::StreamSink;
use flutter_rust_bridge::frb;
use openward_app::security::{Phase, Status};
use zeroize::Zeroizing;

/// A handle's authority is fixed at creation; another OpenWard cannot attach
/// its private connection to a handle protected by a different vault's gate.
#[frb(ignore)]
pub(crate) fn same_owner(
    owner: &std::sync::Arc<openward_app::security::AccessGate>,
    handle: &std::sync::Arc<openward_app::security::AccessGate>,
) -> openward_app::vault::Result<()> {
    if !std::sync::Arc::ptr_eq(owner, handle) {
        return Err(openward_app::vault::Error::Invalid(
            "handle belongs to another vault session",
        ));
    }
    Ok(())
}

/// Stream actions report synchronous denial as a Closed event. FRB's detached
/// normal-result Future cannot safely carry these errors to the stream listener.
/// Retain the sink until after the event, before its last drop closes the stream.
#[frb(ignore)]
pub(crate) fn connection(
    gate: &std::sync::Arc<openward_app::security::AccessGate>,
    handle: Option<&std::sync::Arc<openward_app::security::AccessGate>>,
    events: StreamSink<super::session::SessionEvent>,
    operation: impl FnOnce(
        std::sync::Arc<dyn openward_app::events::EventSink>,
    ) -> Result<(), VaultError>,
) {
    use openward_app::events::{Event, EventSink, Failure};
    let sink: std::sync::Arc<dyn EventSink> = std::sync::Arc::new(super::session::DartSink(events));
    let result: Result<(), VaultError> = (|| {
        if let Some(handle) = handle {
            same_owner(gate, handle)?;
        }
        access(gate, false, || operation(std::sync::Arc::clone(&sink)))?
    })();
    if let Err(error) = result {
        sink.send(Event::Closed {
            exit_code: None,
            signal: None,
            failure: Some(Failure::Other(error.message)),
        });
    }
}

/// `critical` is only for short synchronous UI reads/input enqueues. Blocking
/// I/O uses an epoch ticket so it cannot keep auto-lock waiting for a device.
#[frb(ignore)]
pub(crate) fn access<T>(
    gate: &openward_app::security::AccessGate,
    critical: bool,
    operation: impl FnOnce() -> T,
) -> openward_app::vault::Result<T> {
    if critical {
        let _permission = gate.read()?;
        Ok(operation())
    } else {
        let ticket = gate.ticket()?;
        let result = operation();
        gate.check(ticket)?;
        Ok(result)
    }
}
#[frb(ignore)]
pub(crate) async fn async_access<T>(
    gate: &openward_app::security::AccessGate,
    operation: impl std::future::Future<Output = T>,
) -> openward_app::vault::Result<T> {
    let ticket = gate.ticket()?;
    let result = operation.await;
    gate.check(ticket)?;
    Ok(result)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VaultPhase {
    Legacy,
    Locked,
    Unlocked,
    Changing,
    LegacyPaused,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SecurityView {
    pub phase: VaultPhase,
    pub onboarding_required: bool,
    pub auto_lock_seconds: u64,
    pub native_enabled: bool,
    pub recovery_available: bool,
}
impl From<Status> for SecurityView {
    fn from(s: Status) -> Self {
        Self {
            phase: match s.phase {
                Phase::Legacy => VaultPhase::Legacy,
                Phase::Locked => VaultPhase::Locked,
                Phase::Unlocked => VaultPhase::Unlocked,
                Phase::Changing => VaultPhase::Changing,
                Phase::LegacyPaused => VaultPhase::LegacyPaused,
            },
            onboarding_required: s.onboarding_required,
            auto_lock_seconds: s.auto_lock_seconds,
            native_enabled: s.native_enabled,
            recovery_available: s.recovery_available,
        }
    }
}
impl OpenWard {
    #[frb(sync)]
    pub fn vault_onboarding_required(&self) -> bool {
        self.app.security().onboarding_required()
    }
    #[frb(sync)]
    pub fn vault_needs_password(&self) -> bool {
        self.app.security().needs_password()
    }
    pub fn continue_without_encryption(&self) -> Result<(), VaultError> {
        Ok(self.app.security().continue_without_encryption()?)
    }
    pub fn defer_vault_setup(&self, linux_ack: bool) -> Result<(), VaultError> {
        Ok(self
            .app
            .security()
            .defer_setup(&openward_app::security::device::System, linux_ack)?)
    }
    pub fn unlock_device_vault(&self) -> Result<(), VaultError> {
        Ok(self
            .app
            .security()
            .unlock_device(&openward_app::security::device::System)?)
    }

    #[frb(sync)]
    pub fn security_state(&self) -> SecurityView {
        self.app.security().status().into()
    }
    pub fn watch_security(&self, sink: StreamSink<SecurityView>) {
        let weak = std::sync::Arc::downgrade(self.app.security());
        self.app.security().watch(std::sync::Arc::new(move || {
            if let Some(security) = weak.upgrade() {
                let _ = sink.add(security.status().into());
            }
        }));
    }
    pub fn lock_vault(&self) -> Result<(), VaultError> {
        Ok(self.app.lock_vault()?)
    }
    /// Locks if it has gone unused for as long as was chosen, without
    /// waiting for the next look at it: a phone coming back to the front
    /// asks before showing anything. Whether it did.
    pub fn lock_if_idle(&self) -> Result<bool, VaultError> {
        Ok(self.app.lock_if_idle()?)
    }
    pub fn unlock_vault(&self, password: String) -> Result<(), VaultError> {
        Ok(self
            .app
            .security()
            .unlock_and_review(Zeroizing::new(password))?)
    }
    #[frb(sync)]
    pub fn security_activity(&self) {
        self.app.security().activity();
    }
    pub fn set_auto_lock(&self, seconds: u64) -> Result<(), VaultError> {
        Ok(self.app.security().set_auto_lock(seconds)?)
    }
}

/// How good a master password is, and whether the vault takes it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PasswordStrength {
    /// Characters it has, and the least it has to have.
    pub length: u32,
    pub least: u32,
    /// From 0, the first guess of many, to 4.
    pub score: u8,
    pub enough: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NativeProtection {
    TouchId,
    WindowsHello,
    Biometric,
    SessionKeyring,
    Unsupported,
}
impl OpenWard {
    #[frb(sync)]
    pub fn native_protection(&self) -> NativeProtection {
        use openward_app::security::native::Kind;
        match openward_app::security::native::kind() {
            Kind::TouchId => NativeProtection::TouchId,
            Kind::WindowsHello => NativeProtection::WindowsHello,
            Kind::Biometric => NativeProtection::Biometric,
            Kind::SessionKeyring => NativeProtection::SessionKeyring,
            Kind::Unsupported => NativeProtection::Unsupported,
        }
    }
    pub fn unlock_native(&self) -> Result<(), VaultError> {
        Ok(self
            .app
            .security()
            .unlock_native(&openward_app::security::native::System)?)
    }
    pub fn enable_native(&self, linux_ack: bool) -> Result<(), VaultError> {
        Ok(self
            .app
            .security()
            .enable_native(&openward_app::security::native::System, linux_ack)?)
    }
    pub fn disable_native(&self) -> Result<(), VaultError> {
        Ok(self
            .app
            .security()
            .disable_native(&openward_app::security::native::System)?)
    }
    pub fn recover_vault(&self, kit: String) -> Result<(), VaultError> {
        let kit = Zeroizing::new(kit);
        Ok(self.app.security().recover(&kit)?)
    }
    /// Of a master password being typed.
    pub fn password_strength(&self, password: String) -> Result<PasswordStrength, VaultError> {
        let password = Zeroizing::new(password);
        let s = openward_app::security::VaultSession::password_strength(&password)?;
        Ok(PasswordStrength {
            length: s.length as u32,
            least: s.least as u32,
            score: s.score,
            enough: s.enough,
        })
    }
    pub fn prepare_vault(&self, password: String) -> Result<String, VaultError> {
        let setup = self
            .app
            .security()
            .prepare_setup(Zeroizing::new(password))?;
        Ok(setup.kit.to_string())
    }
    pub fn cancel_vault_setup(&self) {
        self.app.security().cancel_setup();
    }
    pub fn complete_vault_setup(&self, group3: String, group12: String) -> Result<(), VaultError> {
        let group3 = Zeroizing::new(group3);
        let group12 = Zeroizing::new(group12);
        Ok(self.app.security().complete_setup(&group3, &group12)?)
    }
    pub fn prepare_recovery_kit(&self, password: String) -> Result<String, VaultError> {
        let setup = self
            .app
            .security()
            .prepare_recovery(Zeroizing::new(password))?;
        Ok(setup.kit.to_string())
    }
    /// The displayed QR is an intentional recovery-secret presentation, like
    /// the kit text. Derived keys and account/device secrets never cross FFI.
    pub fn prepared_recovery_qr(&self) -> Result<Vec<u8>, VaultError> {
        Ok(self.app.security().prepared_recovery_qr()?)
    }
    /// The sheet to print, in the interface's language. `date` is today's
    /// where the user is, as YYYY-MM-DD.
    pub fn export_prepared_recovery(
        &self,
        path: String,
        spanish: bool,
        date: String,
    ) -> Result<(), VaultError> {
        use openward_app::security::SheetLanguage;
        let language = if spanish {
            SheetLanguage::Spanish
        } else {
            SheetLanguage::English
        };
        Ok(self.app.security().export_prepared_recovery(
            std::path::Path::new(&path),
            language,
            &date,
        )?)
    }
    /// Which kit opens the vault now, as its sheet says it. Not the kit, nor
    /// anything it can be found out from.
    #[frb(sync)]
    pub fn recovery_fingerprint(&self) -> Option<String> {
        let security = self.app.security();
        access(&security.gate(), true, || {
            security.access()?.recovery_fingerprint()
        })
        .and_then(|found| found)
        .ok()
        .flatten()
    }
    pub fn change_vault_password(
        &self,
        authorization: String,
        use_kit: bool,
        password: String,
    ) -> Result<(), VaultError> {
        let authorization = Zeroizing::new(authorization);
        let password = Zeroizing::new(password);
        Ok(self.app.security().change_password(
            authorization.as_bytes(),
            use_kit,
            &password,
            &openward_app::security::native::System,
        )?)
    }
    pub fn resume_legacy_vault(&self) -> Result<(), VaultError> {
        Ok(self.app.security().resume_legacy()?)
    }
}

#[cfg(test)]
mod tests {
    use super::OpenWard;
    use std::sync::Arc;
    #[cfg(unix)]
    use std::time::{Duration, Instant};
    #[cfg(unix)]
    struct Sink;
    #[cfg(unix)]
    impl openward_app::events::EventSink for Sink {
        fn send(&self, _: openward_app::events::Event) {}
    }
    #[test]
    fn handles_from_another_vault_cannot_borrow_the_callers_unlocked_authority() {
        let a = tempfile::tempdir().unwrap();
        let b = tempfile::tempdir().unwrap();
        let first = OpenWard {
            app: Arc::new(openward_app::App::open(a.path()).unwrap()),
        };
        let second = OpenWard {
            app: Arc::new(openward_app::App::open(b.path()).unwrap()),
        };
        let own = first.terminal(80, 24, 100);
        let foreign = second.terminal(80, 24, 100);
        assert!(super::same_owner(&first.app.security().gate(), &own.access).is_ok());
        assert!(super::same_owner(&first.app.security().gate(), &foreign.access).is_err());
        let browser = second.sftp();
        assert_eq!(
            first.transfer(
                &browser,
                String::new(),
                super::super::sftp::TransferDirection::Download,
                vec![super::super::sftp::TransferSource {
                    path: "untrusted-source".into(),
                    on_conflict: Some(super::super::sftp::ConflictChoice::Skip),
                }],
                a.path().display().to_string(),
                false,
            ),
            Ok(0)
        );
        assert!(first.app.transfers().jobs().is_empty());
    }
    /// DT-112, UI-127, UI-150: what the interface asks for while it draws or
    /// quits says «locked», or answers without the vault; nothing throws.
    #[test]
    fn a_locked_vault_is_told_apart_from_an_empty_one() {
        let dir = tempfile::tempdir().unwrap();
        drop(
            openward_app::vault::Vault::create_encrypted(
                &dir.path().join("vault.db"),
                b"public test password",
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
            )
            .unwrap(),
        );
        let ui = OpenWard {
            app: Arc::new(openward_app::App::open(dir.path()).unwrap()),
        };
        assert!(ui.transfers_since(0).is_none());
        ui.unlock_vault("public test password".into()).unwrap();
        assert!(ui.transfers_since(0).unwrap().jobs.is_empty());
        let config = super::super::logs::LogsConfig {
            record_local: true,
            keep_days: 7,
            max_bytes: 1 << 20,
        };
        ui.set_logs_config(config);
        assert!(!ui.lock_if_idle().unwrap());
        ui.lock_vault().unwrap();
        assert!(ui.transfers_since(0).is_none());
        assert_eq!(ui.logs_config(), config);
        assert_eq!(ui.logs_usage(), super::super::logs::LogsUsage::default());
        let live = ui.live_work();
        assert_eq!((live.transfers, live.tunnels), (0, 0));
        assert!(!ui.lock_if_idle().unwrap());
    }
    #[cfg(unix)]
    #[test]
    fn locking_redacts_ffi_and_blocks_input_while_the_real_pty_stays_alive() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault.db");
        drop(
            openward_app::vault::Vault::create_encrypted(
                &path,
                b"public test password",
                openward_crypto::password::KdfParams::new(65536, 1).unwrap(),
            )
            .unwrap(),
        );
        let local = openward_app::Local {
            home: dir.path().into(),
            user: "test".into(),
            ssh_dir: dir.path().join("ssh"),
            system_ssh_dir: dir.path().join("system-ssh"),
            agent: None,
        };
        let app = Arc::new(openward_app::App::open_as(dir.path(), local).unwrap());
        app.security().unlock(b"public test password").unwrap();
        let term = app.terminal(80, 24, 100);
        app.open_local(&term, Some("/bin/cat".into()), Arc::new(Sink))
            .unwrap();
        let ui = super::super::session::TerminalSession {
            term: Arc::clone(&term),
            access: app.security().gate(),
        };
        fn wait_for(ui: &super::super::session::TerminalSession, needle: &str) {
            let until = Instant::now() + Duration::from_secs(5);
            while !ui.screen_text().contains(needle) {
                assert!(
                    Instant::now() < until,
                    "PTY did not produce expected test output"
                );
                std::thread::sleep(Duration::from_millis(10));
            }
        }
        ui.text("before-lock\r".into());
        wait_for(&ui, "before-lock");
        app.lock_vault().unwrap();
        assert!(ui.screen_text().is_empty());
        assert!(ui.poll().is_none());
        assert!(ui.poll_meta().title.is_empty());
        assert!(ui.selection_text().is_none());
        assert!(!ui.has_selection());
        ui.text("forbidden-ui-input\r".into());
        assert!(!ui.paste("forbidden-paste".into(), false));
        // Trusted background output continues. This bypass is deliberately in
        // the test's Rust core; UI handles always go through the access gate.
        term.text("background-still-alive\r");
        app.security().unlock(b"public test password").unwrap();
        wait_for(&ui, "background-still-alive");
        assert!(!ui.screen_text().contains("forbidden-ui-input"));
        assert!(!ui.screen_text().contains("forbidden-paste"));
        ui.text("after-unlock\r".into());
        wait_for(&ui, "after-unlock");
        ui.close();
    }
}
