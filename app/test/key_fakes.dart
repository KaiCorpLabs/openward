// The keys of a core that is not there, and the dialogs of «Claves» over it.

import 'dart:async';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/keys/keys.dart' show isStoredKey;
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/boundary.dart';
import 'package:vaelik/security/lock_routes.dart';
import 'package:vaelik/src/rust/api/credentials.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/notices.dart' show appMessenger;
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

/// What is said of a change whose answer a lock refused.
const lockedMeanwhile =
    'The vault locked before this was confirmed. Check the list of keys: '
    'the change may have been made.';

/// What a key kept in the vault is known by.
const storedPath = 'vault:019a7ed0-c040-73a6-a9ca-cd0680665dce';
const enclavePath = 'enclave:019a7ed0-c040-73a6-a9ca-cd0680665dce';

SshKey sshKey(
  String path,
  String name, {
  List<String> usedBy = const [],
  bool damaged = false,
  bool encrypted = false,
}) => SshKey(
  path: path,
  name: name,
  algorithm: damaged ? null : 'Ed25519',
  fingerprint: damaged ? null : 'SHA256:synthetic',
  encrypted: encrypted,
  securityKey: false,
  hasPublic: !damaged,
  certificate: false,
  usedBy: usedBy,
  damaged: damaged,
);

/// The system's file dialogs, answered.
class Files extends FileSelectorPlatform {
  String? open;
  String? save;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => open == null ? null : XFile(open!);

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => save == null ? null : FileSaveLocation(save!);
}

/// A server that takes its time to write.
class SlowServer extends Fake implements SftpBrowser {
  final written = Completer<bool>();
  bool closed = false;

  @override
  Future<bool> installPublicKey({required String line}) => written.future;

  @override
  void close() => closed = true;

  @override
  void dispose() {}
}

class Core extends FakeVaelik {
  Core() {
    security = securityView(VaultPhase.unlocked);
  }

  List<SshKey> saved = [];
  SshKeyFailure? refuse;

  /// What an import waits for.
  Completer<void>? importing;

  /// Whether the volume keeps what is exported private.
  bool private = true;
  final server = SlowServer();
  // Ends with the test.
  // ignore: close_sinks
  final connection = StreamController<SessionEvent>();

  @override
  Future<List<SshKey>> keys() async => locked ? const [] : saved;
  @override
  String keyComment() => 'test@vaelik';

  /// Times it was locked. As the core does, what was under way when it
  /// locked is done, and its answer refused.
  int _epoch = 0;
  @override
  Future<void> lockVault() {
    _epoch++;
    return super.lockVault();
  }

  @override
  Future<void> unlockVault({required String password}) async {
    security = securityView(VaultPhase.unlocked);
    securityEvents.add(security);
  }

  Future<T> _through<T>(Completer<void>? wait, T Function() change) async {
    final epoch = _epoch;
    await wait?.future;
    final done = change();
    if (epoch != _epoch) {
      throw const VaultError(kind: VaultErrorKind.locked, message: 'locked');
    }
    return done;
  }

  void _replace(String path, SshKey by) {
    saved = [for (final k in saved) k.path == path ? by : k];
    _tell(path);
  }

  /// Those of `~/.ssh` are files: the vault has nothing to say of them.
  void _tell(String path) {
    if (isStoredKey(path)) tellChange();
  }

  /// What a new key waits for.
  Completer<void>? making;
  Future<SshKeyResult> _made(
    String where,
    String path,
    String name,
    SshKeyType kind,
    String? passphrase,
  ) {
    calls.add('make $where $name ${kind.name} $passphrase');
    return _through(making, () {
      if (refuse case final f?) return SshKeyResult(failure: f);
      final key = sshKey(path, name, encrypted: passphrase != null);
      saved = [...saved, key];
      _tell(path);
      return SshKeyResult(key: key);
    });
  }

  @override
  Future<SshKeyResult> generateEnclaveKey({
    required String name,
    required String comment,
  }) => _made('enclave', enclavePath, name, SshKeyType.ecdsa, null);

  @override
  Future<SshKeyResult> generateKey({
    required String name,
    required SshKeyType kind,
    required String comment,
    String? passphrase,
  }) => _made('file', '~/.ssh/$name', name, kind, passphrase);

  @override
  Future<SshKeyResult> generateVaultKey({
    required String name,
    required SshKeyType kind,
    required String comment,
    String? passphrase,
  }) => _made('vault', storedPath, name, kind, passphrase);

  /// What opens an encrypted key.
  static const phrase = 'current phrase';

  /// What another passphrase waits for.
  Completer<void>? changing;
  @override
  Future<SshKeyFailure?> changeKeyPassphrase({
    required String path,
    String? old,
    String? new_,
  }) {
    calls.add('passphrase $path old:$old new:$new_');
    return _through(changing, () {
      final k = saved.firstWhere((k) => k.path == path);
      if (k.encrypted && old != phrase) {
        return const SshKeyFailure(
          kind: SshKeyFailureKind.wrongPassphrase,
          message: 'x',
        );
      }
      _replace(path, sshKey(path, k.name, encrypted: new_ != null));
      return null;
    });
  }

  /// What a copy into the vault waits for.
  Completer<void>? storing;
  @override
  Future<SshKeyResult> storeKeyFile({
    required String path,
    required bool removeSource,
    String? passphrase,
  }) {
    calls.add('store $path remove:$removeSource passphrase:$passphrase');
    return _through(storing, () {
      if (refuse case final f?) return SshKeyResult(failure: f);
      final stored = sshKey(
        storedPath,
        saved.firstWhere((k) => k.path == path).name,
      );
      // The files first, as the core lists them.
      saved = [
        for (final k in saved)
          if (!removeSource || k.path != path) k,
        stored,
      ];
      _tell(storedPath);
      return SshKeyResult(key: stored);
    });
  }

  SshKeyResult _result(String name) =>
      SshKeyResult(key: sshKey(storedPath, name), failure: refuse);

  @override
  Future<SshKeyResult> importVaultKeyFile({
    required String name,
    required String path,
    String? passphrase,
  }) async {
    calls.add('vault file $name $path');
    if (refuse == null) tellChange();
    return _result(name);
  }

  @override
  Future<SshKeyResult> importKey({required String name, required String text}) {
    calls.add('text $name');
    return _through(importing, () => _result(name));
  }

  @override
  Future<bool> exportKey({
    required String path,
    required String to,
    required bool replace,
  }) async {
    calls.add('export $path replace:$replace');
    return private;
  }

  /// What a deletion waits for.
  Completer<void>? deleting;
  @override
  Future<SshKeyFailure?> deleteKey({required String path}) {
    calls.add('delete $path');
    return _through(deleting, () {
      saved = [
        for (final k in saved)
          if (k.path != path) k,
      ];
      _tell(path);
      return null;
    });
  }

  /// What another name waits for.
  Completer<void>? renaming;
  @override
  Future<SshKeyResult> renameKey({required String path, required String name}) {
    calls.add('rename $path $name');
    return _through(renaming, () {
      if (refuse case final f?) return SshKeyResult(failure: f);
      final key = sshKey(path == storedPath ? path : '~/.ssh/$name', name);
      _replace(path, key);
      return SshKeyResult(key: key);
    });
  }

  @override
  Future<void> forgetCredential({required String id}) async {
    calls.add('forget $id');
    tellChange();
  }

  @override
  Future<List<SavedCredential>> savedCredentials() async => const [
    SavedCredential(
      id: 'one',
      label: 'demo@web-1',
      kind: CredentialKind.password,
    ),
  ];

  @override
  SftpBrowser sftp() => server;

  @override
  Stream<SessionEvent> connectSftpAddress({
    required SftpBrowser browser,
    required String address,
    String? user,
    int? port,
  }) => connection.stream;
}

late Files files;

/// [home] over [core]; with [locks], under what covers the app when the
/// vault locks.
Future<void> pump(
  WidgetTester t,
  FakeVaelik core,
  Widget home, {
  TargetPlatform platform = TargetPlatform.macOS,
  bool locks = false,
}) async {
  t.view.physicalSize = const Size(1200, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [vaelikProvider.overrideWithValue(core)],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp(
          scaffoldMessengerKey: appMessenger,
          navigatorObservers: [if (locks) ref.watch(lockRoutesProvider)],
          theme: materialTheme(OwThemes.grafito).copyWith(platform: platform),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (_, child) => locks ? VaultBoundary(child: child!) : child!,
          home: Scaffold(body: home),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

/// Frames for what opens or closes while something waits: its wheel never
/// settles.
Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

/// A page with a button that runs `action`.
Widget opener(void Function(BuildContext) action) => Builder(
  builder: (context) =>
      TextButton(onPressed: () => action(context), child: const Text('open')),
);

Finder keyed(String key) => find.byKey(ValueKey(key));
bool enabled(WidgetTester t, String key) =>
    t
        .widget<FilledButton>(
          find.descendant(of: keyed(key), matching: find.byType(FilledButton)),
        )
        .onPressed !=
    null;
