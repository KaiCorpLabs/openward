// An SFTP tab without Rust: a server in memory, and a core whose copies go
// between it and this machine's disk at once.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openward/core/errors.dart' show appNavigator;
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
}

/// The files of a server: their text and when each was last written.
class FakeServer extends Fake implements SftpBrowser {
  final files = <String, (String, int)>{};
  int _clock = 1000;

  /// Thrown by whatever is asked, while set.
  FileError? down;

  /// Done first by the next [stat].
  void Function()? onStat;

  void write(String path, String text) => files[path] = (text, ++_clock);
  String? text(String path) => files[path]?.$1;

  FileEntry _entry(String path) {
    final (text, modified) = files[path]!;
    return fileEntry(
      path.split('/').last,
      size: text.length,
      modified: modified,
    );
  }

  @override
  Future<String> home() async => '/home/demo';

  @override
  Future<List<FileEntry>> list({required String path}) async {
    // The core's own error type, which is neither.
    // ignore: only_throw_errors
    if (down case final e?) throw e;
    return [
      for (final f in files.keys)
        if (f.substring(0, f.lastIndexOf('/')) == path) _entry(f),
    ];
  }

  @override
  Future<FileEntry?> stat({required String path}) async {
    final first = onStat;
    onStat = null;
    first?.call();
    // The core's own error type, which is neither.
    // ignore: only_throw_errors
    if (down case final e?) throw e;
    return files.containsKey(path) ? _entry(path) : null;
  }

  @override
  Future<List<ConflictView>> conflicts({
    required TransferDirection direction,
    required List<String> sources,
    required String destDir,
  }) async => const [];

  @override
  void close() {}

  @override
  void dispose() {}

  @override
  bool get isDisposed => false;
}

class SftpOpenWard extends FakeOpenWard {
  final server = FakeServer();

  /// Done once the next copy is queued.
  void Function()? onTransfer;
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
    final id = BigInt.from(transferList.length + 1);
    final name = source.split(Platform.pathSeparator).last.split('/').last;
    final error = server.down;
    if (error == null) {
      direction == TransferDirection.download
          ? File('$destDir/$name').writeAsStringSync(server.text(source)!)
          : server.write('$destDir/$name', File(source).readAsStringSync());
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
        state: error == null ? TransferState.done : TransferState.failed,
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

/// `child` in an app of its own, with the navigator the questions use.
Widget sftpApp(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: appNavigator,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: materialTheme(OwThemes.grafito),
        home: Scaffold(body: child),
      ),
    );
