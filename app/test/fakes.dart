// A core that is not there: the Dart that drives it (tabs, connections,
// the transfer queue, workspaces) tested on its own, without Rust. Only what
// those tests call is here; anything else fails loudly, as a Fake does.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Uint64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/sftp/transfers.dart' show TransferViewX;
import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/src/rust/api/backups.dart';
import 'package:vaelik/src/rust/api/local_data.dart';
import 'package:vaelik/src/rust/api/quarantine.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';

class FakeSession extends Fake implements TerminalSession {
  final notes = <String>[];
  final sentTexts = <String>[];
  final pastedTexts = <String>[];
  bool closed = false;
  bool _disposed = false;
  final _wakes = StreamController<bool>.broadcast();

  /// What a hidden tab hears when it next looks, after [wake].
  TermMeta meta = const TermMeta(title: '', bell: false, inputLost: false);
  void wake() => _wakes.add(true);

  @override
  TermMeta pollMeta() => meta;

  @override
  Stream<bool> watch() => _wakes.stream;

  @override
  void note({required String text}) => notes.add(text);

  @override
  void text({required String text}) => sentTexts.add(text);

  @override
  bool paste({required String text, required bool allowUnsafe}) {
    pastedTexts.add(text);
    return true;
  }

  /// No session log is kept.
  @override
  LogStateView? logState() => null;

  @override
  bool hasSelection() => false;

  @override
  void close() => closed = true;

  @override
  void redraw() {}

  /// Its client was let go, and what it showed goes on.
  bool detached = false;
  @override
  void detachOnExit() => detached = true;

  /// What [leave] waits for, as a disk that does not answer; none.
  Completer<void>? leaving;
  @override
  Future<void> leave() async {
    detached = true;
    await leaving?.future;
  }

  /// The local session it showed was ended.
  bool endedLocal = false;
  @override
  Future<void> endPersistentLocal() async => endedLocal = true;

  /// Whether the server says that the tmux session ended: not without a
  /// connection.
  bool endsPersistent = true;
  @override
  Future<bool> endPersistentSsh() async => endsPersistent;

  /// Times that it was asked not to wait for the next try.
  int hurried = 0;
  @override
  void retryNow() => hurried++;

  @override
  void dispose() {
    _disposed = true;
    unawaited(_wakes.close());
  }

  @override
  bool get isDisposed => _disposed;
}

/// A vault with a password, in `phase`.
SecurityView securityView(VaultPhase phase) => SecurityView(
  phase: phase,
  onboardingRequired: false,
  autoLockSeconds: BigInt.from(900),
  nativeEnabled: false,
  recoveryAvailable: true,
);

class FakeVaelik extends Fake implements Vaelik {
  final _localDocuments = <LocalDocument, String>{};
  @override
  String? readLocalDocument({required LocalDocument kind}) {
    count('readLocalDocument');
    return _localDocuments[kind];
  }

  @override
  void writeLocalDocument({required LocalDocument kind, required String json}) {
    count('writeLocalDocument');
    _localDocuments[kind] = json;
  }

  @override
  void eraseLocalDocument({required LocalDocument kind}) =>
      _localDocuments.remove(kind);

  /// What [settleLogs] waits for: a recording still being written; none.
  Completer<void>? settling;
  @override
  Future<void> settleLogs() async {
    count('settleLogs');
    await settling?.future;
  }

  /// Its disk: does not answer until this completes, if there is one.
  Completer<void>? disk;

  /// Why nothing gets to it.
  Object? diskFailure;
  @override
  Future<void> flushLocalDocument({required LocalDocument kind}) async {
    count('flushLocalDocument');
    await disk?.future;
    // Whatever a test says it is.
    // ignore: only_throw_errors
    if (diskFailure case final failure?) throw failure;
  }

  /// What did not open with the vault.
  List<QuarantineView> damaged = [];
  @override
  Future<List<QuarantineView>> quarantine() async => damaged;
  @override
  bool localPersistenceAvailable() => true;
  @override
  Future<List<String>> detachedLocalSessions() async => [];
  bool onboardingRequired = false;
  bool needsPassword = false;
  @override
  bool vaultOnboardingRequired() => onboardingRequired;
  @override
  bool vaultNeedsPassword() => needsPassword;
  SecurityView security = SecurityView(
    onboardingRequired: false,
    phase: VaultPhase.legacy,
    autoLockSeconds: BigInt.from(900),
    nativeEnabled: false,
    recoveryAvailable: false,
  );
  final securityEvents = StreamController<SecurityView>.broadcast();
  @override
  SecurityView securityState() {
    count('securityState');
    return security;
  }

  @override
  Stream<SecurityView> watchSecurity() => securityEvents.stream;
  @override
  NativeProtection nativeProtection() => NativeProtection.touchId;
  @override
  void securityActivity() {}
  @override
  void setReadOsReleaseEverywhere({required bool enabled}) {}
  @override
  void setSessionLogEverywhere({required bool enabled}) {}
  @override
  Future<void> lockVault() async {
    security = SecurityView(
      onboardingRequired: false,
      phase: VaultPhase.locked,
      autoLockSeconds: security.autoLockSeconds,
      nativeEnabled: security.nativeEnabled,
      recoveryAvailable: security.recoveryAvailable,
    );
    securityEvents.add(security);
  }

  @override
  Future<void> cancelVaultSetup() async {}

  /// Long enough is good enough: these tests are not about zxcvbn.
  @override
  Future<PasswordStrength> passwordStrength({required String password}) async {
    final enough = password.length >= 12;
    return PasswordStrength(
      length: password.length,
      least: 12,
      score: enough ? 4 : 1,
      enough: enough,
    );
  }

  /// Of the kit in use, if the vault kept it.
  String? kitFingerprint;
  @override
  String? recoveryFingerprint() => kitFingerprint;

  /// Whether the vault is empty, and so a copy can be restored in it.
  bool takesARestore = true;
  bool nextIsNew = false;
  List<PreviousVaultView> previous = [];
  @override
  bool vaultTakesARestore() => takesARestore;
  @override
  bool startsOver() => nextIsNew;
  @override
  Future<void> startOver() async => nextIsNew = true;
  @override
  Future<void> cancelStartOver() async => nextIsNew = false;
  @override
  List<PreviousVaultView> previousVaults() => previous;
  @override
  Future<void> deletePreviousVault({required String name}) async => previous = [
    for (final p in previous)
      if (p.name != name) p,
  ];

  /// Where it tells of its changes. At once, for the core tells of each one
  /// before it answers who made it (`integration_test/ffi_test.dart`).
  // Closed with the test.
  // ignore: close_sinks
  final vaultEvents = StreamController<bool>.broadcast(sync: true);

  /// The vault changed: each fake says so in what writes to it.
  void tellChange() => vaultEvents.add(true);
  @override
  Stream<bool> watchVault() {
    count('watchVault');
    return vaultEvents.stream;
  }

  List<HostView> hostList = [];
  List<GroupView> groupList = [];
  List<TransferView> transferList = [];
  List<WorkspaceView> workspaceList = [];
  List<SnippetView> snippetList = [];

  /// As the core: while it is locked nothing of the vault comes out.
  bool get locked =>
      security.phase != VaultPhase.legacy &&
      security.phase != VaultPhase.unlocked;
  List<T> _open<T>(List<T> all) => locked ? const [] : all;

  /// Each session started, and where its events come from.
  final sessions = <FakeSession>[];
  final events = <FakeSession, StreamController<SessionEvent>>{};

  /// What was asked of the core, in order: `answer 7`, `pause 3`…
  final calls = <String>[];

  /// How often each thing was read or kept, by its method's name: apart from
  /// [calls], which tests compare whole. What a test's own core answers
  /// itself is not here.
  final counts = <String, int>{};
  void count(String name) =>
      counts.update(name, (n) => n + 1, ifAbsent: () => 1);

  /// The events of the last session started.
  StreamController<SessionEvent> get lastEvents => events[sessions.last]!;

  @override
  List<HostView> hosts() {
    count('hosts');
    return _open(hostList);
  }

  @override
  List<GroupView> groups() => _open(groupList);

  @override
  List<WorkspaceView> workspaces() => _open(workspaceList);

  @override
  List<SnippetView> snippetsForExecution() => _open(snippetList);

  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = FakeSession();
    sessions.add(s);
    return s;
  }

  Stream<SessionEvent> _events(TerminalSession session, String call) {
    calls.add(call);
    // Closed by the tests that end a session.
    // ignore: close_sinks
    final c = StreamController<SessionEvent>();
    events[session as FakeSession] = c;
    return c.stream;
  }

  @override
  Stream<SessionEvent> openLocal({required TerminalSession session}) =>
      _events(session, 'local');

  @override
  Stream<SessionEvent> openPersistentLocal({
    required TerminalSession session,
    String? resume,
    required int scrollback,
  }) => _events(session, 'persistent local');

  @override
  Stream<SessionEvent> connect({
    required TerminalSession session,
    required String hostId,
  }) => _events(session, 'connect $hostId');

  @override
  Stream<SessionEvent> resumeSsh({
    required TerminalSession session,
    required String hostId,
    required String tmux,
  }) => _events(session, 'resume $hostId $tmux');

  /// The tmux sessions that the server says are gone, of those asked for;
  /// null for all.
  Set<String>? endable;
  @override
  Future<List<String>> endSshSessions({
    required String hostId,
    required List<String> names,
  }) async {
    calls.add('end $hostId ${names.join(' ')}');
    return [
      for (final name in names)
        if (endable?.contains(name) ?? true) name,
    ];
  }

  @override
  Stream<SessionEvent> connectReusing({
    required TerminalSession session,
    required String hostId,
  }) => _events(session, 'reuse $hostId');

  @override
  Stream<SessionEvent> connectAddress({
    required TerminalSession session,
    required String address,
    String? user,
    int? port,
    required ProtocolKind protocol,
  }) => _events(
    session,
    protocol == ProtocolKind.ssh
        ? 'connect $address'
        : 'connect ${protocol.name} $address',
  );

  /// What [serialPorts] finds.
  List<SerialPortView> ports = const [];

  @override
  Future<List<SerialPortView>> serialPorts() async => ports;

  @override
  Stream<SessionEvent> openSerial({
    required TerminalSession session,
    required String path,
    required SerialLineSpec line,
  }) => _events(session, 'serial $path ${line.baud} ${line.dataBits}');

  @override
  bool answer({required BigInt promptId, required PromptAnswer answer}) {
    calls.add('answer $promptId');
    return true;
  }

  /// What [transfersSince] told, and at which revision.
  final _told = <BigInt, (TransferView, int)>{};
  List<BigInt> _toldIds = const [];
  int _toldIdsAt = 0;
  int _revision = 0;

  /// Compares [transferList] with what it told before, as the core does.
  @override
  TransferChanges? transfersSince({required BigInt revision}) {
    count('transfersSince');
    if (locked) return null;
    final next = _revision + 1;
    for (final j in transferList) {
      if (_told[j.id] case (final before, _) when _same(before, j)) continue;
      _told[j.id] = (j, next);
      _revision = next;
    }
    final ids = [for (final j in transferList) j.id];
    if (!listEquals(ids, _toldIds)) {
      _toldIds = ids;
      _toldIdsAt = next;
      _revision = next;
    }
    final since = revision.toInt();
    return TransferChanges(
      revision: BigInt.from(_revision),
      jobs: [
        for (final j in transferList)
          if (_told[j.id]!.$2 > since) j,
      ],
      ids: _toldIdsAt > since
          ? Uint64List.fromList([for (final id in ids) id.toInt()])
          : null,
    );
  }

  /// Its lists are new ones each time, so `==` never says so.
  static bool _same(TransferView a, TransferView b) =>
      a.state == b.state &&
      a.waits == b.waits &&
      a.name == b.name &&
      a.done == b.done &&
      a.total == b.total &&
      a.rate == b.rate &&
      a.isDir == b.isDir &&
      a.files == b.files &&
      a.filesDone == b.filesDone &&
      a.skipped == b.skipped &&
      a.uncopied == b.uncopied &&
      a.error == b.error &&
      a.endedAt == b.endedAt &&
      listEquals(a.uncopiedWhy, b.uncopiedWhy) &&
      listEquals(a.incomplete, b.incomplete) &&
      listEquals(a.notes, b.notes);

  /// Tunnels open, for [liveWork].
  int openTunnels = 0;

  /// Counted locked or not, as the core does (`Transfers::at_stake`).
  @override
  LiveWork liveWork() => LiveWork(
    transfers: transferList
        .where(
          (j) => switch (j.state) {
            TransferState.queued ||
            TransferState.running ||
            TransferState.paused => true,
            TransferState.failed => j.incomplete.isNotEmpty,
            _ => false,
          },
        )
        .length,
    tunnels: openTunnels,
  );

  @override
  void pauseTransfer({required BigInt id}) => calls.add('pause $id');

  @override
  void resumeTransfer({required BigInt id}) => calls.add('resume $id');

  @override
  void cancelTransfer({required BigInt id}) => calls.add('cancel $id');

  @override
  void removeTransfer({required BigInt id}) => calls.add('remove $id');

  @override
  void pauseTransfers() => calls.add('pause all');

  @override
  void clearFinishedTransfers() {
    calls.add('clear finished');
    transferList = [
      for (final j in transferList)
        if (!j.finished) j,
    ];
  }

  @override
  void clearFailedTransfers() => calls.add('clear failed');
}

/// A container with [app] for the core and its files in a folder of its
/// own, removed after the test.
ProviderContainer fakeContainer(FakeVaelik app) {
  final dir = Directory.systemTemp.createTempSync('vaelik-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final container = ProviderContainer(
    overrides: [
      vaelikProvider.overrideWithValue(app),
      settingsFileProvider.overrideWithValue(File('${dir.path}/settings.json')),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// The password of `web-1`.
final passwordPrompt = PromptView(
  id: BigInt.one,
  kind: PromptKind.password,
  label: 'web-1',
  host: '10.0.0.1',
  port: 22,
  user: 'deploy',
  algorithm: '',
  fingerprint: '',
  key: '',
  name: '',
  instructions: '',
  questions: const [],
  retry: false,
  knownTypes: const [],
  inDoubt: null,
);

/// More than fits in the place that it has.
final longBanner = event(
  SessionEventKind.banner,
  banner: BannerView(label: 'web-1', text: 'line\n' * 60),
);

SessionEvent event(
  SessionEventKind kind, {
  List<String> route = const [],
  StageView? stage,
  BannerView? banner,
  PromptView? prompt,
  BigInt? promptGone,
  int? together,
  ConnectedView? connected,
  ReconnectingView? reconnecting,
  HealthView? health,
  PersistentView? persistent,
  ClosedView? closed,
  List<String> unknownSystems = const [],
}) => SessionEvent(
  kind: kind,
  route: route,
  stage: stage,
  banner: banner,
  prompt: prompt,
  promptGone: promptGone,
  together: together,
  connected: connected,
  reconnecting: reconnecting,
  health: health,
  hopRttMs: const [],
  persistent: persistent,
  closed: closed,
  unknownSystems: unknownSystems,
);

/// The server of `web-1` shows another key than the one kept of it.
SessionEvent keyChanged() => event(
  SessionEventKind.closed,
  closed: const ClosedView(
    failure: FailureView(
      kind: FailureKind.hostKeyChanged,
      message: '',
      label: 'web-1',
      host: '10.0.0.1',
      port: 22,
      user: 'deploy',
      algorithm: 'ssh-ed25519',
      fingerprint: 'SHA256:received',
      key: 'ssh-ed25519 AAAA',
      methods: [],
      reason: '',
      previous: [
        PreviousKeyView(
          fingerprint: 'SHA256:saved',
          source: KeySourceKind.vaelik,
          key: 'ssh-ed25519 BBBB',
        ),
      ],
      seconds: 0,
      expiredCertificate: '',
    ),
  ),
);
