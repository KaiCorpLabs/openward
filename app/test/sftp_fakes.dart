// An SFTP tab without Rust: a server in memory, and a core whose copies go
// between it and this machine's disk at once.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/sftp/sftp_controller.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart' show ProtocolKind;
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:flutter_test/flutter_test.dart' show Fake;
import 'package:vaelik/ui/notices.dart' show appMessenger, appNavigator;
import 'package:vaelik/ui/themes.dart';

import 'address_fake.dart';
import 'fakes.dart';

FileEntry fileEntry(
  String name, {
  FileKind kind = FileKind.file,
  int size = 1,
  int? modified,
  bool garbled = false,
  bool linkDir = false,
  int? mode,
}) => FileEntry(
  name: name,
  garbled: garbled,
  kind: kind,
  linkDir: linkDir,
  size: size,
  modified: modified,
  mode: mode,
);

/// This machine's side as the core tells it: a home with a folder in it.
class LocalSideApi extends Fake with CoreAddresses implements RustLibApi {
  final tree = <String, List<FileEntry>>{
    '/home/me': [fileEntry('docs', kind: FileKind.dir), fileEntry('here.txt')],
    '/home': [fileEntry('me', kind: FileKind.dir)],
  };

  @override
  String crateApiSftpLocalHome() => '/home/me';

  @override
  Future<List<FileEntry>> crateApiSftpLocalList({required String path}) async =>
      tree[path] ?? const [];

  @override
  Future<void> crateApiSftpLocalRename({
    required String from,
    required String to,
  }) async => File(from).renameSync(to);
}

/// What follows a long operation: [done] of [found], as the test says.
class FakeWork extends Fake implements FileWork {
  bool cancelled = false;
  int done = 0;
  int found = 0;

  @override
  void cancel() => cancelled = true;

  @override
  WorkProgress progress() => WorkProgress(done: done, found: found);

  /// The core's answer to whoever stopped it.
  void check() {
    if (!cancelled) return;
    // The core's own error type, which is neither.
    // ignore: only_throw_errors
    throw const FileError(kind: FileErrorKind.cancelled, path: '', message: '');
  }
}

/// A server in memory: the text of its files, when each was last written,
/// and the folders, those the files need and those made.
class FakeServer extends Fake implements SftpBrowser {
  final files = <String, (String, int)>{};
  final folders = <String>{'/home/demo'};
  int _clock = 1000;

  /// Times that it was asked not to wait for the next try.
  int hurried = 0;
  @override
  void retryNow() => hurried++;

  /// The one that answers now.
  String on = 'web-1';
  final _others = <String, (Map<String, (String, int)>, Set<String>)>{};

  /// Another one answers from now on. The first time it has what this one
  /// does.
  void become(String other) {
    if (other == on) return;
    final here = _others[on] = ({...files}, {...folders});
    final (its, folds) = _others.remove(other) ?? here;
    on = other;
    files
      ..clear()
      ..addAll(its);
    folders
      ..clear()
      ..addAll(folds);
  }

  /// Nothing can be asked of it any more: as with the core's, that is a
  /// mistake of the app's and no error of a file.
  bool _gone = false;

  /// `server`, if it is asked something of it, must be the one that answers.
  void _use([String? server]) {
    if (_gone) throw StateError('the browser was disposed of');
    if (server == null || server == on) return;
    // The core's own error type, which is neither.
    // ignore: only_throw_errors
    throw const FileError(kind: FileErrorKind.elsewhere, path: '', message: '');
  }

  @override
  String? server() => on;

  /// Thrown by whatever is asked, while set.
  FileError? down;

  /// Folders that do not let themselves be listed.
  final denied = <String>{};

  /// Folders whose listing waits.
  final slow = <String, Completer<void>>{};

  /// Done first by the next [stat].
  void Function()? onStat;

  /// What [conflicts] finds there already.
  List<ConflictView> conflictList = const [];

  /// It takes until then to look.
  Completer<void>? looking;

  /// It takes until then to delete.
  Completer<void>? deleting;

  /// It takes until then to change permissions.
  Completer<void>? changing;

  /// Folders of which only so many entries come at first, and the rest once
  /// [slow] says.
  final first = <String, int>{};

  /// Whose names are not text.
  final garbled = <String>{};

  /// The permissions of the folders it says them of.
  final modes = <String, int>{};

  /// Links, and where they lead: said after the rest, once [slow] says.
  final links = <String, String>{};

  /// What is being asked, or was, the latest at the end.
  final works = <FakeWork>[];

  @override
  FileWork work() {
    _use();
    final work = FakeWork();
    works.add(work);
    return work;
  }

  /// What was asked for, in order.
  final removed = <String>[];
  final renamed = <(String, String)>[];

  void write(String path, String text) => files[path] = (text, ++_clock);
  String? text(String path) => files[path]?.$1;

  bool isFolder(String path) =>
      path == '/' ||
      [...files.keys, ...folders].any((p) => p.startsWith('$path/')) ||
      folders.contains(path);

  bool _exists(String path) =>
      files.containsKey(path) || links.containsKey(path) || isFolder(path);

  FileEntry _entry(String path) {
    final name = path.split('/').last;
    final file = files[path];
    final garbled = this.garbled.contains(path);
    if (links.containsKey(path)) return fileEntry(name, kind: FileKind.link);
    if (file == null) {
      return fileEntry(
        name,
        kind: FileKind.dir,
        garbled: garbled,
        mode: modes[path],
      );
    }
    return fileEntry(
      name,
      size: file.$1.length,
      modified: file.$2,
      garbled: garbled,
    );
  }

  Never _fail(FileErrorKind kind, String path) =>
      // The core's own error type, which is neither.
      // ignore: only_throw_errors
      throw down ?? FileError(kind: kind, path: path, message: '');

  @override
  Future<String> home({required String server}) async {
    _use(server);
    return '/home/demo';
  }

  @override
  Stream<ListBatch> list({
    required String server,
    required String path,
    required FileWork work,
  }) async* {
    _use();
    ListBatch part(
      List<FileEntry> entries, {
      bool links = false,
      bool done = false,
    }) => ListBatch(entries: entries, links: links, done: done);
    try {
      _use(server);
      final first = this.first[path] ?? 0;
      if (first > 0) yield part(_inside(path).take(first).toList());
      if (slow[path] case final wait?) await wait.future;
      (work as FakeWork).check();
      final rest = _inside(path);
      yield part(rest.skip(first).toList());
      yield part([
        for (final e in rest)
          if (e.kind == FileKind.link)
            fileEntry(
              e.name,
              kind: FileKind.link,
              linkDir: isFolder(links['$path/${e.name}']!),
            ),
      ], links: true);
      yield part(const [], done: true);
    } on FileError catch (error) {
      yield ListBatch(
        entries: const [],
        links: false,
        done: false,
        error: error,
      );
    }
  }

  List<FileEntry> _inside(String dir) {
    final path = links[dir] ?? dir;
    if (down != null || denied.contains(path)) {
      _fail(FileErrorKind.denied, path);
    }
    if (!isFolder(path)) _fail(FileErrorKind.notFound, path);
    final root = path == '/' ? '/' : '$path/';
    final names = {
      for (final p in [...folders, ...files.keys, ...links.keys])
        if (p.startsWith(root)) p.substring(root.length).split('/').first,
    };
    return [for (final name in names) _entry('$root$name')];
  }

  @override
  Future<FileEntry?> stat({
    required String server,
    required String path,
  }) async {
    final first = onStat;
    onStat = null;
    first?.call();
    _use(server);
    if (down != null) _fail(FileErrorKind.lost, path);
    final target = links[path] ?? path;
    return _exists(target) ? _entry(target) : null;
  }

  @override
  Future<void> mkdir({required String server, required String path}) async {
    _use(server);
    if (_exists(path)) _fail(FileErrorKind.exists, path);
    folders.add(path);
  }

  @override
  Future<void> rename({
    required String server,
    required String from,
    required String to,
  }) async {
    _use(server);
    renamed.add((from, to));
    if (!_exists(from)) _fail(FileErrorKind.notFound, from);
    if (_exists(to)) _fail(FileErrorKind.exists, to);
    String moved(String p) => '$to${p.substring(from.length)}';
    bool inside(String p) => p == from || p.startsWith('$from/');
    for (final p in files.keys.where(inside).toList()) {
      files[moved(p)] = files.remove(p)!;
    }
    for (final p in folders.where(inside).toList()) {
      folders
        ..remove(p)
        ..add(moved(p));
    }
  }

  @override
  Future<void> remove({
    required String server,
    required List<String> paths,
    required FileWork work,
  }) async {
    _use(server);
    removed.addAll(paths);
    await deleting?.future;
    (work as FakeWork).check();
    for (final path in paths) {
      if (!_exists(path)) _fail(FileErrorKind.notFound, path);
      bool inside(String p) => p == path || p.startsWith('$path/');
      files.removeWhere((p, _) => inside(p));
      folders.removeWhere(inside);
    }
  }

  @override
  Future<PlatformInt64> chmod({
    required String server,
    required String path,
    required int mode,
    required bool recursive,
    bool? preserveSpecial,
    required FileWork work,
  }) async {
    _use(server);
    await changing?.future;
    (work as FakeWork).check();
    return PlatformInt64Util.from(1);
  }

  @override
  Future<List<ConflictView>> conflicts({
    required String server,
    required TransferDirection direction,
    required List<String> sources,
    required String destDir,
    required FileWork work,
  }) async {
    _use(server);
    await looking?.future;
    (work as FakeWork).check();
    return conflictList;
  }

  @override
  void close() {}

  @override
  void dispose() => _gone = true;

  @override
  bool get isDisposed => _gone;
}

class SftpVaelik extends FakeVaelik {
  final server = FakeServer();

  /// Done once the next copy is queued.
  void Function()? onTransfer;

  /// What was to be copied, and what was answered about it, a list for each
  /// transfer.
  final asked = <List<TransferSource>>[];

  /// How the copies end, with nothing copied; done, unless told.
  TransferState? ends;
  int _ids = 0;
  // Ends with the test.
  // ignore: close_sinks
  var sftpEvents = StreamController<SessionEvent>();
  bool _connected = false;

  /// The tab comes back on another server, in the place of the one it was on.
  void moves() {
    server.become('another');
    sftpEvents.add(sftpMoved);
  }

  /// And then on the first one.
  void movesBack() {
    server.become('web-1');
    sftpEvents.add(sftpConnected);
  }

  @override
  SftpBrowser sftp() => server;

  @override
  List<TunnelView> tunnels() => const [];

  @override
  Stream<bool> watchTunnels() => const Stream.empty();

  @override
  Stream<SessionEvent> connectSftp({
    required SftpBrowser browser,
    required String hostId,
  }) {
    // Each time it is another session.
    if (_connected) sftpEvents = StreamController();
    _connected = true;
    return sftpEvents.stream;
  }

  @override
  BigInt transfer({
    required SftpBrowser browser,
    required String server,
    required TransferDirection direction,
    required List<TransferSource> sources,
    required String destDir,
    required bool interactive,
  }) {
    final there = this.server.._use(server);
    final id = BigInt.from(++_ids);
    String nameOf(String path) =>
        path.split(Platform.pathSeparator).last.split('/').last;
    final error = there.down;
    asked.add(sources);
    for (final TransferSource(path: source) in sources) {
      calls.add('${direction.name} $source');
      if (error != null || ends != null) continue;
      final name = nameOf(source);
      // [LocalSideApi]'s files are on no disk.
      if (direction == TransferDirection.upload) {
        final file = File(source);
        final text = file.existsSync() ? file.readAsStringSync() : '';
        there.write('$destDir/$name', text);
      } else if (Directory(destDir).existsSync()) {
        File('$destDir/$name').writeAsStringSync(there.text(source)!);
      }
    }
    final count = sources.length;
    transferList = [
      ...transferList,
      TransferView(
        id: id,
        direction: direction,
        name: nameOf(sources.first.path),
        source: sources.first.path,
        sources: count,
        destDir: destDir,
        host: 'web-1',
        isDir: false,
        files: count,
        filesDone: error == null ? count : 0,
        skipped: 0,
        uncopied: 0,
        uncopiedWhy: const [],
        incomplete: const [],
        notes: const [],
        total: 1,
        done: 1,
        rate: 0,
        state: error != null
            ? TransferState.failed
            : ends ?? TransferState.done,
        error: error,
      ),
    ];
    final then = onTransfer;
    onTransfer = null;
    then?.call();
    return id;
  }
}

/// The server answers.
final sftpConnected = _connected('10.0.0.1', 'SHA256:x');

/// Another one does, in its place: its host was edited.
final sftpMoved = _connected('10.0.0.2', 'SHA256:y');

/// The connection dropped, and the core is making it again.
final sftpCut = sftpCutBy(null);

SessionEvent sftpCutBy(NetKind? net) => event(
  SessionEventKind.reconnecting,
  reconnecting: ReconnectingView(
    attempt: 1,
    delayMs: BigInt.from(1000),
    reason: FailureView(
      kind: FailureKind.network,
      net: net,
      message: 'no answer for 20 s',
      label: 'web-1',
      host: 'web-1.example.com',
      port: 22,
      user: 'deploy',
      algorithm: '',
      fingerprint: '',
      key: '',
      methods: const [],
      reason: '',
      previous: const [],
      seconds: 20,
      expiredCertificate: '',
    ),
    awaitingUnlock: false,
  ),
);

SessionEvent _connected(String host, String fingerprint) => event(
  SessionEventKind.connected,
  connected: ConnectedView(
    protocol: ProtocolKind.ssh,
    mosh: false,
    host: host,
    port: 22,
    kex: 'mlkem768x25519-sha256',
    postQuantum: true,
    cipher: 'aes256-gcm@openssh.com',
    hostKeyAlgorithm: 'ssh-ed25519',
    fingerprint: fingerprint,
    trust: TrustKind.known,
    ca: '',
    hops: 0,
    connectMs: 1,
  ),
);

/// Opens an SFTP tab on `app`'s server, in front.
SftpController openSftpTab(ProviderContainer container) {
  container.read(tabsProvider.notifier).openSftp(hostId: 'web', label: 'web-1');
  return (container.read(tabsProvider).current! as SftpTab).controller;
}

/// `child` in an app of its own, with the navigator the questions use and
/// where the notices of what is not on view go.
Widget sftpApp(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: appMessenger,
        navigatorKey: appNavigator,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: materialTheme(OwThemes.grafito),
        home: Scaffold(body: child),
      ),
    );
