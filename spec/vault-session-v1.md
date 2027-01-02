# Local vault session v1 (D4)

D4 introduced opt-in setup; D8 completes [mandatory onboarding and explicit
beta “Later”](vault-onboarding-v1.md). Production access to legacy data is gated
until encryption succeeds. D5 adds the [kit and credential flows](recovery-v1.md),
D6 protects derived local data, and D7 implements portable backups.

## Authority and lifetime

`VaultSession` owns one process-locked SQLite vault and an epoch access gate.
Encrypted files open without keys or an item index. Password authentication runs
Argon2id on a Rust worker, authenticates private metadata, and loads the index
before opening access. Wrong credentials retain the file and process lock, and
are reported as wrong credentials, apart from damaged data and from a system
factor that is missing or was cancelled. A damaged wrapper cannot be told from a
wrong password; the kit has a wrapper of its own.
Rows and derived files that do not open are set aside instead of keeping the
vault closed: see [vault format2](vault-sqlite-v2.md#rows-set-aside) and
[protected local data](protected-local-v1.md#files-set-aside).
Locking revokes access, invalidates pending results, drops keys and the item
index, clears device defaults and cancels pending connection questions. Keys
and KDF buffers use `Zeroizing`. Dropping the index is not a forensic guarantee
that all previously allocated application strings have been overwritten.

Terminal/SFTP handles retain their owning gate. Cross-instance connection and
transfer calls reject foreign handles before touching a connection or queue.
Short FFI frame/metadata reads and input enqueues hold a read lease. Closing
refuses new leases from the moment it begins and waits only for those already
held: a reader is told that the vault is locked, it never waits for a lock or an
unlock in progress. The check for inactivity takes no write lease unless the
time is up. Blocking native, file and network work keeps an epoch ticket
and rejects results after revocation. Native prompts hold neither the vault
mutex nor a read lease. An old authentication completion cannot reopen a newer
lock epoch. Initial and subsequent security events are serialized so an old
unlocked snapshot cannot follow a newer locked notification.

Connection actions report synchronous denial as a Closed event carrying its
reason. The Rust sink is retained until that event is sent; errors are not
returned on FRB's detached normal-result Future outside the stream listener.
This applies to SSH, SFTP, serial, local shells and tunnel startup.

Established SSH/PTY/SFTP sessions, transfers and tunnels continue. Their live
Rust state is an explicit exception to “no plaintext while locked”: terminating
connections is not the lock operation. A connection that drops while locked is
not made again until the unlock; the transfers it cut wait for it, and go on by
themselves then. UI terminal frame, selection, search and input APIs return
empty/denied results while locked; trusted network output continues. Flutter
hides the entire navigator, including dialogs, from painting, focus, input and
semantics, and drops cached terminal pictures/text. Home is not mounted on an
initial locked startup.

Hidden is not closed: tabs, pages, editors and dialogs stay as they were, and
what was being typed is there after unlocking, with the keyboard focus where it
was. Closed at the lock, and answered as cancelled:

- the recovery kit, setting up or changing the password and exporting a copy;
- whatever asks for a credential: a dialog with an obscured field, a session's
  or an SFTP connection's question, a pasted private key;
- the question about quitting, which is asked again in front of the lock screen;
- the notice that offers to undo the last deletion: what was deleted is kept in
  memory to bring it back, and the lock drops it;
- everything opened on top of one of them.

One that opens once locked closes too. `lock_routes.dart` finds them by what
they hold; a dialog with a secret of another shape wraps it in `ClosesOnLock`.

Names, addresses and labels already read (the host list, snippets, identities,
workspaces, tunnels) stay in memory, unseen, and are read again on unlock: an
editor cannot outlive the lock without the lists it is drawn from. Session logs
do not: the list, its search and the open recording are dropped at the lock and
read again after it. Nor does what a screen reader was about to be told of a
terminal's output: it is dropped, and nothing is said by name over the lock. Nothing asked of a locked vault is taken for an empty one:
the transfer queue answers that it is locked, and Transfers, Session logs and
remote editing go on when it opens.

Quitting while locked says how much is running (sessions, transfers, tunnels)
and how many remote files have changes that the server lacks, never which.

A connection that drops while the vault is locked cannot be planned again: its
host, keys and credentials are in it. A terminal or an SFTP browser then waits
for the vault: it reports that it awaits the unlock, spends none of its
attempts, sets no timer, and goes on with the first one as soon as access opens. It
reads the host again then. If locking comes between two attempts, the one that was
due waits in the same way and the count is kept. Closing the tab ends the wait. A
host that is no longer in an open vault is something else: the connection closes
and says that the host was deleted; one that depends on a damaged record closes
and says that.

The Rust timer checks inactivity every second, by two clocks: the monotonic one
and the system's. The longer time counts: the monotonic one stops while macOS,
Linux or a phone sleeps, and the system's can be set back. Setting the clock
forward can only lock early. Only keyboard/pointer
activity reported by the app resets it, not network output. Default: 900 seconds;
0 disables idle locking, maximum 86400. `vault.security.json` holds only the
bounded timeout, written by private temporary-file replacement. One that cannot
be read or is out of bounds means the default timeout: it never prevents startup
and never disables idle locking. A same-user
malicious process is outside this protection boundary.

Manual locking: Settings → Security, ⌘L, or Ctrl+Shift+Alt+L and Ctrl+Alt+L with
the left Alt: AltGr types. Some Linux desktops keep the second one for their own
lock. Native runners cover the
old surface immediately on suspend/session-lock signals, then request Rust
locking; they uncover it only after Flutter paints the privacy screen. Ordinary
focus loss is not a lock event: native authentication itself can change focus.
macOS observes NSWorkspace sleep/session changes and screen-lock notification;
Windows observes power and WTS session changes; Linux observes login1 sleep,
GNOME/Cinnamon/freedesktop ScreenSaver signals and, of its own login1 session,
`Lock` and `LockedHint`. The session is looked up (`GetSession("auto")`, else
`GetSessionByPID`) because login1 signals from its real path, not from
`session/auto`. A screen locker started directly, without `loginctl
lock-session` or `LockedHint`, tells nobody: there the time without use is what
locks. iOS tells of its lock only to an app that is running; one that was
suspended keeps its cover on the way back until the time without use has been
checked and the result is on the screen, also when the timer locked first. It
asks once the scene is active, since Flutter has no surface to draw on before,
and the answer waits for the GPU: a frame that was built is not yet seen. The
keyboard, which is over any cover and suggests from what was typed, is put away
when the app leaves. Delivery depends on desktop services and OS scheduling; no
claim is made that a sleeping process executes before the OS freezes it.
Manual/idle locking remains available everywhere.

### Order of locks

Whoever needs both takes the access gate **before** the vault mutex, never the
other way round. Password change, kit rotation, setup, export and restore derive
passwords on a copy of the records, holding neither; then they take the gate, check
that the epoch and the records are still the same, and commit. The reverse order
deadlocked with a frame being read and the idle timer waiting to lock (SG-104).
Unlocking is the exception: it holds the mutex from the derivation until it opens
the gate, which is closed meanwhile, so nobody can be holding a lease.

## Setup and alternate factors

Setup accepts 12–128 Unicode characters and zxcvbn score ≥3, displays strength,
requires the repeated password and presents a fresh 256-bit recovery kit. The
user must save it and confirm groups 3 and 12 after the full kit is hidden; wrong
ones can be given again, as [recovery-v1](recovery-v1.md#user-contract) says.
No clipboard copy of the kit is offered. Closing/cancelling setup drops its
pending Rust secrets. The kit wrapper is serialized, authenticated and inserted
inside the staged migration transaction before the atomic installation point.
There is no interval with a newly encrypted vault but no recovery wrapper.

Encrypting lets go of the file and opens it again. Whatever fails, the session ends
in a phase with a way out: back as it was, if nothing was installed; locked, if the
file does not open again. Then there is no vault in hand, no copy or change is
offered, and each try to unlock opens the file first. If it turns out that nothing
was installed, the vault is in the clear as before and the user is asked to go on.

A **VKLU** record is exactly 174 bytes: `VKLU` + version, purpose byte,
32-byte context digest, random 24-byte nonce, 112-byte XChaCha20-Poly1305
ciphertext/tag. The plaintext is the 64-byte account seed and 32-byte device
seed. Header reconstruction verifies the account/device certificate and vault
key. Purpose 1 is native unlock and purpose 2 is local recovery. Purpose substitution
is rejected. Recovery records are version 1, and native ones version 2: both bind to
the stable vault/device/account/certificate/generation, under the domain
`vaelik alternate local unlock v1\0` for recovery records or
`vaelik alternate local unlock v2\0` for native ones, so sealing the password box
again at another Argon2id cost leaves them valid. The context digest is SHA-256 of
the domain, the purpose byte, vault UUID, device UUID, generation (`u32`, big
endian), VKAP and VKDC. Native records up to 0.4.0-beta.5 are version 1 and bind to
the whole header instead: theirs is SHA-256 of `vaelik alternate local unlock v1\0`,
the purpose byte and the whole VKVH. They still open, and the first native unlock
replaces them with version 2. The AAD is the 62 bytes before the ciphertext, and the
key is the native factor or the 32-byte secret of the kit, as it is.
A password *change* still removes the native factor, in the same transaction: that is a rule, no longer a side effect.

`meta.local_native_v1` contains the 101-byte native identifier and its VKLU record.
The identifier is `v1-<vault UUID hex>-<device UUID hex>-<random 128-bit hex>`;
it is checked against the current header before any OS read or deletion.
`meta.local_recovery_v1` contains the purpose-2 VKLU1 record. Both are bounded
before allocation. No clear factor key or password is stored in SQLite.

The kit text is `VKRK1`, sixteen groups of four uppercase hex digits, and an
8-hex-digit checksum: the first 4 bytes of SHA-256 of `vaelik recovery kit checksum
v1\0` and the 32-byte secret. Parsing is ASCII/bounded, accepts
case/whitespace and rejects checksum errors. The kit can open this vault copy
without the password. **This local wrapper is not a remote account package**:
[D5](recovery-v1.md) implements the password+kit HKDF account package, rotation,
password changes and QR/PDF. Full data backup/export remains D7. Derived keys never
enter Dart. Entered passwords and deliberately displayed kit text do enter
Flutter; fields/controllers are cleared, but immutable Dart strings cannot be
reliably overwritten (the existing D6 memory-copy limitation).

## Native protection (off by default)

- **macOS:** a random 32-byte factor in the Data Protection Keychain, not
  synchronized, AccessibleWhenUnlockedThisDeviceOnly + biometryCurrentSet.
  Enrollment must read the protected item successfully before committing its
  wrapper. There is no silent fallback to ordinary Keychain protection. The Keychain
  service is `com.hesperialabs.vaelik.local-unlock.v1`, and the account is the
  identifier.
- **iOS:** the same code as macOS, with Face ID or Touch ID.
- **Windows:** a dedicated Windows Hello KeyCredential performs an RSA-2048
  PKCS#1/SHA-256 signature. The credential is named
  `com.hesperialabs.vaelik.local-unlock.v1/<identifier>`. It signs
  `com.hesperialabs.vaelik.local-unlock.v1\0local encryption only\0<identifier>`, and
  the factor is SHA-256 of `vaelik Hello local KEK v1\0` and the 256-byte signature,
  which is deterministic and kept in a zeroizing buffer. Neither this
  signature nor its key is used for remote authentication. This uses an actual protected operation, not a consent boolean
  followed by an unprotected key read. Unpackaged Windows applications share the
  OS-user boundary; this does not isolate against malware running as that user.
- **Linux:** Secret Service with encrypted D-Bus session, no shell command or
  plaintext file fallback. The UI explicitly requires acknowledgement that an
  unlocked OS session may release the factor without another authentication.
  It is not labelled biometrics. Missing keyring/service leaves password unlock.
  The item's attributes are `application`, with the same service name as on macOS,
  and `id`, with the identifier.
- **Android:** the factor is 32 random bytes, encrypted with an AES-256-GCM key that
  does not leave the Android Keystore. That key asks for a strong biometric on every
  use and is invalidated when a new one is enrolled. The file
  `keystore/<alias>.bin` in `noBackupFilesDir` holds the 12-byte IV, the 32 encrypted
  bytes and the 16-byte tag. The alias, also the name of the Keystore key, is
  `vaelik.unlock.<identifier>`. The key of a vault
  [without a password](vault-onboarding-v1.md#optional-device-encryption) is kept the
  same way under `vaelik.device.<identifier>`, and asks for nothing.

New OS keys are removed if enrollment cannot commit. Disabling first removes
the vault wrapper, then deletes the OS item, so an OS deletion error cannot leave
native unlock enabled. Missing/cancelled/unavailable factors preserve password
and kit access. Damaged optional factor records disable that factor at startup
without disabling password authentication; authenticated enrollment can replace
a bad native record without issuing OS operations for its invalid identifier. A crash can leave an unreferenced OS item; it cannot enable a
factor without its authenticated wrapper. Unreferenced-item cleanup is future
maintenance, not an automatic scan/delete of the user's Keychain.

Pinned additions: security-framework 3.7.0, windows 0.62.2, secret-service
6.0.0 (zbus 6; 5.2.0 brought three unmaintained dependencies and was rejected),
zxcvbn 3.1.2. No advisory exceptions were added. The distributed license inventory
is regenerated for all targets.

Native API contracts: [Apple biometryCurrentSet](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/biometrycurrentset),
[Windows KeyCredential.RequestSignAsync](https://learn.microsoft.com/en-us/uwp/api/windows.security.credentials.keycredential.requestsignasync),
[Secret Service API](https://specifications.freedesktop.org/secret-service-spec/latest/),
[WTS session notifications](https://learn.microsoft.com/en-us/windows/win32/termserv/wm-wtssession-change),
[login1 sleep signals](https://www.freedesktop.org/software/systemd/man/latest/org.freedesktop.login1.html).

## Evidence and remaining gates

Local checks: complete Rust/Flutter suites and focused concurrency/install-failure
regressions, strict clippy/analyze, dependency
policy and macOS Debug build. New tests cover password retry/process locking,
idle deadlines, stale epochs/native cancellation, Linux acknowledgement,
mandatory kit setup, factor bounds/tampering, recovery/native roundtrips and
locked deletion rejection, notification ordering and pre/post-install failures. A real `/bin/cat` PTY test proves that FFI input is
rejected and content is redacted during lock while background output and the
same session survive. Widget tests cover hidden semantics/state preservation,
password error, native cancellation and suspend. Desktop CI is a separate gate
before merge; mocks and compilation do not prove hardware authentication.

Ad-hoc probe on 2026-11-12 (`tool/probe-macos-vault.swift`):
`biometryAvailable=false policyError=-4` (SystemCancel),
`secureEnclaveAvailable=true`, `ephemeralPrivateKeyExportable=false`,
`touchIdAuthentication=notPerformed`. It created only an ephemeral key and read
no existing Keychain item. Reproduce with `swiftc -module-cache-path /tmp/vk-swift
 tool/probe-macos-vault.swift -o /tmp/vk-vault-probe`, `codesign --sign -
 /tmp/vk-vault-probe`, then run it. This does not validate protected Keychain
readability in the shipped bundle or physical Touch ID/Hello. Those remain
manual gates before a Developer ID decision. No certificate was purchased.

Issue #33 stays open for its original mockup review (no source available in this
workspace) and physical native authentication in the real bundle. The subsequent
[Secure Enclave SSH signer](secure-enclave-ssh-v1.md) implements device-bound
P-256 signing; this earlier probe is not physical validation of that feature.
D6 subsequently encrypts history/recent/log files; D8 completes onboarding and
settings. Windows ACL/DACL work and external cryptographic review retain their
existing gates.

## D5 continuation

[Recovery v1](recovery-v1.md) completes the printable kit, QR, password changes,
kit regeneration and two-factor portable account package. Its local kit cache
and atomic updates extend these records without changing VKLU1/VKRK1 or item
ciphertext. A vault without the D5 records gets them with the active kit or with a
password-authorized kit regeneration.

## D7 backup integration

[Vault backup v1](vault-backup-v1.md) now specifies portable encrypted and JSON
copies. Restoration re-encrypts logical items under a new destination identity;
it preserves that destination's password/kit. Device-local history/recordings and
external key files are excluded. The original D4/D5/D6 scope above is historical.
