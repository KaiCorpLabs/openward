// The whole app over a core that locks: what locking hides, closes and
// brings back, without Rust.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/programs.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';

import 'address_fake.dart';
import 'fakes.dart';

const lockedError = VaultError(kind: VaultErrorKind.locked, message: 'locked');

class LockApi extends Fake with CoreAddresses implements RustLibApi {
  @override
  String crateApiAppCoreVersion() => '0.4.0-test';
}

/// A session with a pane that draws it: an empty screen.
class QuietSession extends FakeSession {
  @override
  TermFrame? poll() => null;

  /// What answers yes or no has to: null is neither.
  @override
  bool key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
  }) => true;
  @override
  bool pauseLog({required bool paused}) => true;
  @override
  bool sendBreak() => false;

  /// The rest (the size, the theme, the focus) is nothing to these tests.
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class FakePlayer extends Fake implements LogPlayer {
  final terminal = QuietSession();
  double at = 0;
  bool disposed = false;

  /// All of it in full screen, as in tmux.
  bool full = false;
  List<LogMarker> marks = const [];

  /// It is playing.
  bool going = false;

  @override
  bool fullScreen() => full;
  @override
  double opensAt() => full ? 97 : 100;
  @override
  List<LogMarker> markers() => marks;
  @override
  double duration() => 100;

  /// It was closed as it should.
  bool whole = true;
  @override
  bool complete() => whole;
  @override
  TerminalSession session() => terminal;

  /// Times it was asked where it is, or whether it plays.
  int asked = 0;
  @override
  double position() {
    asked++;
    return at;
  }

  @override
  bool playing() {
    asked++;
    return going;
  }

  @override
  void play({required double speed}) => going = true;
  @override
  void pause() => going = false;

  /// Where it was told to go, in order.
  final seeks = <double>[];

  /// What going there waits for: a long recording takes its time.
  Completer<void>? seeking;
  @override
  Future<void> seek({required double at}) async {
    seeks.add(at);
    await seeking?.future;
    this.at = at;
  }

  /// It let go of the recording.
  bool closed = false;
  @override
  void close() {
    closed = true;
    going = false;
  }

  @override
  void dispose() => disposed = true;
  @override
  bool get isDisposed => disposed;
}

LogEntry logEntry(
  String id, {
  String label = 'web-1',
  int commands = 1,
  LogEnd end = LogEnd.closed,
  bool? fullScreen,
  bool recorded = true,
  LogStop? stopped,
  String? stopReason,
  LogPlace place = LogPlace.host,
  bool saved = false,
}) => LogEntry(
  id: id,
  place: place,
  hostId: place == LogPlace.host ? 'web' : null,
  label: label,
  address: '$label.example.com',
  startedMs: DateTime.now().millisecondsSinceEpoch - 60000,
  endedMs: end == LogEnd.open ? null : DateTime.now().millisecondsSinceEpoch,
  end: end,
  tmux: false,
  recorded: recorded,
  stopped: stopped,
  stopReason: stopReason,
  bytes: BigInt.from(2048),
  commands: commands,
  fullScreen: fullScreen,
  saved: saved,
  note: '',
);

HostView hostView(String id, {String? groupId, int? favorite}) => HostView(
  id: id,
  label: '$id-1',
  address: '$id.example.com',
  groupId: groupId,
  tags: const [],
  user: 'deploy',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
  favorite: favorite,
);

/// Answers as the core does with the gate closed: nothing, or an error.
class LockCore extends FakeVaelik {
  LockCore() {
    security = securityView(VaultPhase.unlocked);
    groupList = [const GroupView(id: 'prod', name: 'Producción')];
    hostList = [hostView('web', groupId: 'prod'), hostView('db', favorite: 0)];
  }

  void phase(VaultPhase phase) {
    security = securityView(phase);
    securityEvents.add(security);
  }

  void _gate() {
    if (locked) throw lockedError;
  }

  // Closed with the test.
  // ignore: close_sinks
  final vaultEvents = StreamController<bool>.broadcast();
  // ignore: close_sinks
  final logEvents = StreamController<String?>.broadcast();

  List<LogEntry> logList = [];
  List<SshKey> keyList = [];
  final players = <FakePlayer>[];

  /// Its recordings are all in full screen, as in tmux.
  bool full = false;

  /// They were closed as they should.
  bool whole = true;

  /// What they have marked.
  List<LogMarker> marks = const [];

  /// What reading another program's file comes to.
  Completer<ProgramRead>? reading;

  int saved = 0;
  bool idle = false;

  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = QuietSession();
    sessions.add(s);
    return s;
  }

  @override
  Future<bool> lockIfIdle() async {
    calls.add('idle?');
    if (idle) phase(VaultPhase.locked);
    return idle;
  }

  @override
  Future<void> unlockVault({required String password}) async =>
      phase(VaultPhase.unlocked);
  @override
  Stream<bool> watchVault() => vaultEvents.stream;
  @override
  Stream<String?> watchLogs() => logEvents.stream;
  @override
  Stream<bool> watchTunnels() => const Stream.empty();

  List<TunnelView> tunnelList = [];
  @override
  List<TunnelView> tunnels() => locked ? const [] : tunnelList;
  @override
  Future<List<SshKey>> keys() async => locked ? const [] : keyList;
  @override
  String keyComment() => 'test@vaelik';
  @override
  Future<List<IdentityView>> identities() async {
    _gate();
    return const [];
  }

  @override
  Future<List<FoundProgram>> installedPrograms() async => const [];
  @override
  Future<int> knownHostCount() async => 0;

  /// As [logs], for what the core itself looks up in them: not counted.
  List<LogEntry> get _logs => locked ? const [] : logList;
  @override
  List<LogEntry> logs() {
    count('logs');
    return _logs;
  }

  @override
  LogEntry? log({required String id}) {
    count('log');
    return locked ? null : logList.where((e) => e.id == id).firstOrNull;
  }

  @override
  Future<LogPreview> logPreview({
    required String id,
    required int lines,
  }) async {
    count('logPreview');
    _gate();
    return LogPreview(lines: const [], markers: const [], fullScreen: full);
  }

  @override
  Future<List<LogLine>> logLinesAround({
    required String id,
    required double at,
    required int before,
    required int after,
  }) async {
    count('logLinesAround');
    return [LogLine(at: at, text: 'around $at in $id')];
  }

  /// The matches of each session that a search finds.
  int matches = 1;
  @override
  int beginLogSearch() {
    count('beginLogSearch');
    return ++searches;
  }

  /// The number of the last search.
  int searches = 0;

  /// What a search is still going over, after what it found; none.
  Completer<void>? looking;
  @override
  Stream<LogFound> searchLogs({
    required int number,
    required String query,
  }) async* {
    for (final found in _found(query)) {
      yield found;
    }
    await looking?.future;
  }

  List<LogFound> _found(String query) => [
    for (final e in _logs)
      LogFound(
        entry: e,
        hits: [
          for (var i = 1; i <= matches; i++)
            LogHit(at: i.toDouble(), line: 'found $query here'),
        ],
        total: matches,
      ),
  ];

  /// What opening a recording waits for: a long one takes its time.
  Completer<void>? opening;
  @override
  Future<LogPlayer> openLog({
    required String id,
    required int scrollback,
  }) async {
    _gate();
    await opening?.future;
    final p = FakePlayer()
      ..full = full
      ..whole = whole
      ..marks = marks;
    players.add(p);
    return p;
  }

  /// What copying gives: nothing if it is too long.
  String? text = 'uptime';
  @override
  Future<String?> logText({required String id}) async => text;
  @override
  Future<String?> logCommandText({
    required String id,
    required int index,
  }) async => text;

  /// What was exported, and where to.
  final exported = <String>[];
  @override
  Future<void> exportLog({
    required String id,
    required String path,
    required LogFormat format,
  }) async => exported.add('$id ${format.name} $path');
  @override
  Future<void> exportLogCommand({
    required String id,
    required int index,
    required String path,
  }) async => exported.add('$id command $index $path');

  LogEntry _noted(LogEntry e, String? note) => LogEntry(
    id: e.id,
    place: e.place,
    hostId: e.hostId,
    label: e.label,
    address: e.address,
    startedMs: e.startedMs,
    endedMs: e.endedMs,
    end: e.end,
    tmux: e.tmux,
    recorded: e.recorded,
    stopped: e.stopped,
    stopReason: e.stopReason,
    bytes: e.bytes,
    commands: e.commands,
    fullScreen: e.fullScreen,
    saved: note != null,
    note: note ?? '',
  );

  @override
  Future<void> saveLog({required String id, required String note}) async {
    _gate();
    logList = [for (final e in logList) e.id == id ? _noted(e, note) : e];
  }

  /// The sessions deleted, one by one.
  final deleted = <String>[];

  /// The disk does not let it.
  bool deleteFails = false;
  @override
  Future<bool> deleteLog({required String id}) async {
    _gate();
    if (deleteFails) throw Exception('read-only');
    deleted.add(id);
    final before = logList.length;
    logList = [
      for (final e in logList)
        if (e.id != id) e,
    ];
    return logList.length < before;
  }

  LogsConfig limits = LogsConfig(
    recordLocal: false,
    keepDays: 30,
    maxBytes: BigInt.from(1024 * 1024 * 1024),
  );
  @override
  LogsConfig logsConfig() => limits;
  @override
  void setLogsConfig({required LogsConfig config}) => limits = config;

  /// What deleting past the limits waits for, as a slow disk; none.
  Completer<void>? applying;
  @override
  Future<void> applyLogsConfig() async {
    count('applyLogsConfig');
    await applying?.future;
  }

  /// What any other limits would delete.
  LogsDoomed doomed = LogsDoomed(entries: 0, bytes: BigInt.zero);
  @override
  LogsDoomed logsWouldDelete({required LogsConfig config}) => doomed;
  @override
  LogsUsage logsUsage() => LogsUsage(
    entries: _logs.length,
    recorded: _logs.length,
    saved: 0,
    bytes: BigInt.from(_logs.length * 2048),
  );

  @override
  List<LogSetIn> logsSetIn() => const [];
  @override
  String logsDir() => '/tmp/vaelik-logs';
  @override
  int unreadableItems() => 0;
  @override
  List<String> charsets() => const [];
  @override
  List<TagCount> tags() => const [];
  @override
  HostDetail host({required String id}) {
    _gate();
    final h = hostList.firstWhere((h) => h.id == id);
    return HostDetail(
      id: id,
      rev: BigInt.one,
      spec: HostSpec(label: h.label, address: h.address, groupId: h.groupId),
      effective: const SettingsSpec(),
      origins: const [],
    );
  }

  /// What each group sets, by its id; nothing by default.
  final groupSettings = <String, SettingsSpec>{};
  @override
  GroupDetail group({required String id}) {
    _gate();
    final g = groupList.firstWhere((g) => g.id == id);
    return GroupDetail(
      id: id,
      rev: BigInt.one,
      spec: GroupSpec(
        name: g.name,
        parentId: g.parentId,
        // Its lists are new ones, as those that come from the core.
        settings: groupSettings[id] ?? SettingsSpec(jumps: List.of(const [])),
      ),
    );
  }

  /// What there was before the last host or group was deleted.
  ({
    String id,
    List<HostView> hosts,
    List<GroupView> groups,
    List<TunnelView> tunnels,
  })?
  _lastDeleted;

  /// A host goes with its tunnels; what is in a group, to the one above it.
  @override
  Future<void> delete({required String id}) async {
    _gate();
    calls.add('delete $id');
    _lastDeleted = (
      id: id,
      hosts: hostList,
      groups: groupList,
      tunnels: tunnelList,
    );
    final parent = groupList.where((g) => g.id == id).firstOrNull?.parentId;
    hostList = [
      for (final h in hostList)
        if (h.id != id) h.groupId == id ? _placed(h, parent, h.favorite) : h,
    ];
    groupList = [
      for (final g in groupList)
        if (g.id != id)
          g.parentId == id
              ? GroupView(id: g.id, name: g.name, parentId: parent)
              : g,
    ];
    tunnelList = [
      for (final t in tunnelList)
        if (t.spec.hostId != id) t,
    ];
  }

  @override
  Future<void> undoDelete({required String id}) async {
    calls.add('undo delete $id');
    final last = _lastDeleted;
    if (locked || last == null || last.id != id) {
      throw const VaultError(
        kind: VaultErrorKind.notFound,
        message: 'not found',
      );
    }
    _lastDeleted = null;
    hostList = last.hosts;
    groupList = last.groups;
    tunnelList = last.tunnels;
  }

  @override
  Future<void> setFavorite({required String id, required bool favorite}) async {
    _gate();
    hostList = [
      for (final h in hostList)
        h.id == id ? _placed(h, h.groupId, favorite ? 9 : null) : h,
    ];
  }

  static HostView _placed(HostView h, String? groupId, int? favorite) =>
      HostView(
        id: h.id,
        label: h.label,
        address: h.address,
        groupId: groupId,
        tags: h.tags,
        user: h.user,
        port: h.port,
        importedAlias: h.importedAlias,
        environment: h.environment,
        system: h.system,
        favorite: favorite,
        protocol: h.protocol,
        serial: h.serial,
        terminalScheme: h.terminalScheme,
        startupSnippet: h.startupSnippet,
      );

  @override
  Future<String> createHost({required HostSpec spec}) async {
    _gate();
    final id = 'new${hostList.length}';
    hostList = [...hostList, _ofSpec(id, spec)];
    return id;
  }

  static HostView _ofSpec(String id, HostSpec spec) => HostView(
    id: id,
    label: spec.label,
    address: spec.address,
    groupId: spec.groupId,
    tags: const [],
    user: 'deploy',
    port: 22,
    protocol: ProtocolKind.ssh,
    terminalScheme: '',
    startupSnippet: '',
  );

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) {
    count('inherited');
    _gate();
    return const InheritedView(effective: SettingsSpec(), origins: []);
  }

  @override
  Future<BigInt> updateHost({
    required String id,
    required BigInt rev,
    required HostSpec spec,
    HostSpec? base,
  }) async {
    _gate();
    saved++;
    hostList = [for (final h in hostList) h.id == id ? _ofSpec(id, spec) : h];
    return BigInt.two;
  }

  @override
  Future<ProgramRead> readProgram({
    required String path,
    required bool termiusConfirmed,
  }) => (reading = Completer()).future;
}

/// The app itself, unlocked, with its settings in a folder of the test's.
/// Its container. Unless [seenNews] is this version, what is new in it
/// opens over the window.
Future<ProviderContainer> pumpApp(
  WidgetTester tester,
  LockCore core, {
  bool welcomed = true,
  String seenNews = '',
  ShortcutProfile shortcuts = ShortcutProfile.system,
}) async {
  final dir = Directory.systemTemp.createTempSync('vaelik-lock-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/settings.json')
    ..writeAsStringSync(
      '{"welcomed": $welcomed, "seen_news": "$seenNews", "language": "es", '
      '"shortcut_profile": "${shortcuts.name}"}',
    );
  final container = ProviderContainer(
    overrides: [
      vaelikProvider.overrideWithValue(core),
      settingsFileProvider.overrideWithValue(file),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const VaelikApp()),
  );
  await tester.pumpAndSettle();
  return container;
}

/// Its password typed, the vault opens.
Future<void> unlock(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('vault.password')),
    'test password',
  );
  await tester.tap(find.byKey(const ValueKey('vault.unlock')));
  await tester.pumpAndSettle();
}
