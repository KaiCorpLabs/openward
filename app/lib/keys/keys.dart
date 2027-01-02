// The keys in ~/.ssh as the app holds them, and putting a public key on a
// server (what `ssh-copy-id` does): over SFTP, into
// ~/.ssh/authorized_keys, unless it is there already.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/connection.dart';
import '../core/errors.dart' show isVaultError;
import '../core/providers.dart';
import '../core/ssh_files.dart';
import '../core/vault_changes.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/keychain.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/sftp.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import '../tabs/messages.dart' show securityKeyReason;

/// The private keys in `~/.ssh`, by name.
class KeysNotifier extends AsyncNotifier<List<SshKey>> {
  @override
  Future<List<SshKey>> build() {
    // Those kept in the vault, and who uses each one.
    ref.listen(vaultChangesProvider, (_, _) => readFiles());
    ref.listen(sshFilesProvider, (_, _) => readFiles());
    return ref.read(vaelikProvider).keys();
  }

  /// Also for a page that opens, or that tries again: they may have changed
  /// outside this app.
  void readFiles() {
    if (vaultOpen(ref.read(vaelikProvider))) ref.invalidateSelf();
  }
}

final keysProvider = AsyncNotifierProvider<KeysNotifier, List<SshKey>>(
  KeysNotifier.new,
);

/// Kept in the vault or in the Secure Enclave: `path` is a reference to it,
/// which says nothing to anyone, and not a file.
bool isStoredKey(String path) =>
    path.startsWith('vault:') || path.startsWith('enclave:');

/// More than any key, and little enough to read at once.
const _maxKeyFile = 1 << 20;

/// The text of the file at `path`, or null if it is too big to be a key
/// (nothing of it is kept then).
Future<String?> readKeyFile(String path) async {
  final file = await File(path).open();
  try {
    final bytes = await file.read(_maxKeyFile + 1);
    return bytes.length > _maxKeyFile ? null : utf8.decode(bytes);
  } finally {
    await file.close();
  }
}

/// What to say when the core threw instead of answering. One that finds the
/// vault locked as it ends refuses the answer, not the change, which may be
/// made: «could not» would be untrue. [otherwise] is for the rest.
String keyThrownText(AppLocalizations l, Object e, String otherwise) =>
    isVaultError(e, VaultErrorKind.locked) ? l.keyLockedMeanwhile : otherwise;

/// Why a key could not be made or brought in, in words. `stored`: in the
/// vault, where a name is not a file's.
String keyFailureText(
  AppLocalizations l,
  SshKeyFailure f,
  String name, {
  bool stored = false,
}) => switch (f.kind) {
  SshKeyFailureKind.exists =>
    stored ? l.storedKeyNameTaken(name) : l.keyNameTaken(name),
  SshKeyFailureKind.badName =>
    stored ? l.storedKeyNameInvalid : l.keyNameInvalid,
  SshKeyFailureKind.notAKey => l.keyNotReadable,
  SshKeyFailureKind.unsupported => l.keyUnsupported(f.unsupported ?? '?'),
  // The core's words are in «Detalles».
  SshKeyFailureKind.io || SshKeyFailureKind.make => l.keyFailed,
  SshKeyFailureKind.wrongPassphrase => l.wrongPassphrase,
  SshKeyFailureKind.notOpenSsh => l.keyNotOpenSsh,
  SshKeyFailureKind.securityKey => _capital(
    securityKeyReason(l, f.securityKey ?? SecurityKeyKind.other),
  ),
};

String _capital(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}.';

/// A name for a new key of `type` that no file in `~/.ssh` has.
/// On a security key (`securityKey`), OpenSSH's `_sk` names.
String freeKeyName(
  SshKeyType type,
  Iterable<String> taken, {
  bool securityKey = false,
  bool enclaveKey = false,
}) {
  final base =
      switch (type) {
        SshKeyType.ed25519 => 'id_ed25519',
        SshKeyType.ecdsa => 'id_ecdsa',
        SshKeyType.rsa => 'id_rsa',
      } +
      (enclaveKey
          ? '_enclave'
          : securityKey
          ? '_sk'
          : '');
  final names = taken.toSet();
  if (!names.contains(base)) return base;
  for (var i = 2; ; i++) {
    if (!names.contains('${base}_$i')) return '${base}_$i';
  }
}

/// Where a key is being put: how the connection goes, then whether it
/// went in.
enum InstallStep { connecting, installing, done, failed }

/// A connection made only to put one public key on a server; it closes
/// when that is done.
class KeyInstall extends ConnectionController {
  KeyInstall({
    required super.app,
    required super.label,
    required this.line,
    super.hostId,
    super.target,
  }) : browser = app.sftp();

  final SftpBrowser browser;

  /// The `authorized_keys` line.
  final String line;

  InstallStep step = InstallStep.connecting;

  /// Once done: false when the server had the key already.
  bool added = false;

  /// Why it failed once connected (writing the file).
  Object? writeError;

  @override
  Stream<SessionEvent> open() {
    final hostId = this.hostId;
    final target = this.target;
    return hostId != null
        ? app.connectSftp(browser: browser, hostId: hostId)
        : app.connectSftpAddress(
            browser: browser,
            address: target!.address,
            user: target.user,
            port: target.port,
          );
  }

  @override
  void stop() => browser.close();

  @override
  void onEvent(SessionEvent e) {
    super.onEvent(e);
    if (e.kind == SessionEventKind.connected &&
        step == InstallStep.connecting) {
      unawaited(_install());
    } else if (e.kind == SessionEventKind.closed &&
        step == InstallStep.connecting) {
      step = InstallStep.failed;
      notify();
    }
  }

  Future<void> _install() async {
    step = InstallStep.installing;
    notify();
    try {
      final added = await browser.installPublicKey(line: line);
      if (cancelled) return;
      this.added = added;
      step = InstallStep.done;
    } catch (e) {
      if (cancelled) return;
      writeError = e;
      step = InstallStep.failed;
    }
    browser.close();
    notify();
  }

  /// Cancelled while the server was writing: it may have done it.
  bool cancelledWriting = false;

  @override
  void cancel() {
    super.cancel();
    if (step == InstallStep.installing) cancelledWriting = true;
    if (step != InstallStep.done) step = InstallStep.failed;
    notify();
  }
}

/// Starts putting `line` on a saved host or on an address.
KeyInstall startKeyInstall(
  Vaelik app,
  String line, {
  String? hostId,
  QuickTarget? target,
  required String label,
}) => KeyInstall(
  app: app,
  label: label,
  line: line,
  hostId: hostId,
  target: target,
)..start();

/// A key's public half for copying, or null when there is none to read
/// (an encrypted key without its `.pub`).
Future<String?> publicLineOf(WidgetRef ref, SshKey key) =>
    ref.read(vaelikProvider).publicKeyLine(path: key.path);

/// The key's type as people say it.
String keyTypeLabel(SshKeyType t) => switch (t) {
  SshKeyType.ed25519 => 'Ed25519',
  SshKeyType.ecdsa => 'ECDSA P-256',
  SshKeyType.rsa => 'RSA 4096',
};
