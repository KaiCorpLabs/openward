// An SFTP tab without Rust: a server in memory, and a core whose copies go
// between it and this machine's disk at once.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openward/core/errors.dart' show appMessenger, appNavigator;
import 'package:openward/l10n/l10n.dart';
import 'package:openward/sftp/sftp_controller.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/sftp.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/src/rust/api/vault.dart' show ProtocolKind;
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:flutter_test/flutter_test.dart' show Fake;
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

FileEntry fileEntry(
  String name, {
  FileKind kind = FileKind.file,
  int size = 1,
  int? modified,
}) => FileEntry(
  name: name,
  garbled: false,
  kind: kind,
  linkDir: false,
  size: size,
  modified: modified,
);

/// This machine's side as the core tells it: a home with a folder in it.
class LocalSideApi extends Fake implements RustLibApi {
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

/// A server in memory: the text of its files, when each was last written,
/// and the folders, those the files need and those made.
class FakeServer extends Fake implements SftpBrowser {
  final files = <String, (String, int)>{};
  final folders = <String>{'/home/demo'};
  int _clock = 1000;

  /// Nothing can be asked of it any more: as with the core's, that is a
  /// mistake of the app's and no error of a file.
  bool _gone = false;

  void _use() {
    if (_gone) throw StateError('the browser was disposed of');
  }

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

  /// What was asked for, in order.
  final removed = <String>[];
  final renamed = <(String, String)>[];

  void write(String path, String text) => files[path] = (text, ++_clock);
  String? text(String path) => files[path]?.$1;

  bool isFolder(String path) =>
      path == '/' ||
      [...files.keys, ...folders].any((p) => p.startsWith('$path/')) ||
      folders.contains(path);

  bool _exists(String path) => files.containsKey(path) || isFolder(path);

  FileEntry _entry(String path) {
    final name = path.split('/').last;
    final file = files[path];
    if (file == null) return fileEntry(name, kind: FileKind.dir);
    return fileEntry(name, size: file.$1.length, modified: file.$2);
  }

  Never _fail(FileErrorKind kind, String path) =>
      // The core's own error type, which is neither.
      // ignore: only_throw_errors
      throw down ?? FileError(kind: kind, path: path, message: '');

  @override
  Future<String> home() async {
    _use();
    return '/home/demo';
  }

  @override
  Future<List<FileEntry>> list({required String path}) async {
    _use();
    if (slow[path] case final wait?) await wait.future;
    if (down != null || denied.contains(path)) {
      _fail(FileErrorKind.denied, path);
    }
    if (!isFolder(path)) _fail(FileErrorKind.notFound, path);
    final root = path == '/' ? '/' : '$path/';
    final names = {
      for (final p in [...folders, ...files.keys])
        if (p.startsWith(root)) p.substring(root.length).split('/').first,
    };
    return [for (final name in names) _entry('$root$name')];
  }

  @override
  Future<FileEntry?> stat({required String path}) async {
    _use();
    final first = onStat;
    onStat = null;
    first?.call();
    if (down != null) _fail(FileErrorKind.lost, path);
    return _exists(path) ? _entry(path) : null;
  }

  @override
  Future<void> mkdir({required String path}) async {
    _use();
    if (_exists(path)) _fail(FileErrorKind.exists, path);
    folders.add(path);
  }

  @override
  Future<void> rename({required String from, required String to}) async {
    _use();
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
  Future<void> remove({required List<String> paths}) async {
    _use();
    removed.addAll(paths);
    for (final path in paths) {
      if (!_exists(path)) _fail(FileErrorKind.notFound, path);
      bool inside(String p) => p == path || p.startsWith('$path/');
      files.removeWhere((p, _) => inside(p));
      folders.removeWhere(inside);
    }
  }

  @override
  Future<List<ConflictView>> conflicts({
    required TransferDirection direction,
    required List<String> sources,
    required String destDir,
  }) async {
    _use();
    await looking?.future;
    return conflictList;
  }

  @override
  void close() {}

  @override
  void dispose() => _gone = true;

  @override
  bool get isDisposed => _gone;
}

class SftpOpenWard extends FakeOpenWard {
  final server = FakeServer();

  /// Done once the next copy is queued.
  void Function()? onTransfer;

  /// How the copies end, with nothing copied; done, unless told.
  TransferState? ends;
  int _ids = 0;
  // Ends with the test.
  // ignore: close_sinks
  final sftpEvents = StreamController<SessionEvent>();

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
  }) => sftpEvents.stream;

  @override
  BigInt transfer({
    required SftpBrowser browser,
    required TransferDirection direction,
    required String source,
    required String destDir,
    required ConflictChoice onConflict,
  }) {
    calls.add('${direction.name} $source');
    final id = BigInt.from(++_ids);
    final name = source.split(Platform.pathSeparator).last.split('/').last;
    final error = server.down;
    if (error == null && ends == null) {
      // [LocalSideApi]'s files are on no disk.
      if (direction == TransferDirection.upload) {
        final file = File(source);
        final text = file.existsSync() ? file.readAsStringSync() : '';
        server.write('$destDir/$name', text);
      } else if (Directory(destDir).existsSync()) {
        File('$destDir/$name').writeAsStringSync(server.text(source)!);
      }
    }
    transferList = [
      ...transferList,
      TransferView(
        id: id,
        direction: direction,
        name: name,
        source: source,
        destDir: destDir,
        host: 'web-1',
        isDir: false,
        files: 1,
        filesDone: error == null ? 1 : 0,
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
final sftpConnected = event(
  SessionEventKind.connected,
  connected: const ConnectedView(
    protocol: ProtocolKind.ssh,
    mosh: false,
    host: '10.0.0.1',
    port: 22,
    kex: 'mlkem768x25519-sha256',
    postQuantum: true,
    cipher: 'aes256-gcm@openssh.com',
    hostKeyAlgorithm: 'ssh-ed25519',
    fingerprint: 'SHA256:x',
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
        scaffoldMessengerKey: appMessenger,
        navigatorKey: appNavigator,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: materialTheme(OwThemes.grafito),
        home: Scaffold(body: child),
      ),
    );
