import 'dart:async';

import '../core/connection.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/sftp.dart';
import 'files.dart';
import 'remote_edit.dart';
import 'transfers.dart';

export 'files.dart';

/// What to do with each conflicting source, by its path; a source left out
/// is not copied. `null` cancels the whole copy.
typedef ConflictAnswer = Map<String, ConflictChoice>?;

/// What was there already, and what to do about it.
typedef _Answered = (List<ConflictView>, ConflictAnswer);

/// Which server a connection is with, and as whom.
typedef SftpServer = (String? user, String host, int port, String fingerprint);

/// The answer about a source that exists there, `choice`, copies nothing.
bool leavesOut(ConflictChoice? choice) =>
    choice == null || choice == ConflictChoice.skip;

/// One SFTP tab: the connection, this machine's side and the server's.
class SftpController extends ConnectionController {
  SftpController({
    required super.app,
    required super.label,
    required this.queue,
    super.hostId,
    super.target,
  }) : browser = app.sftp() {
    local = FilePane(Side.local, const LocalFileSystem());
    remote = FilePane(Side.remote, RemoteFileSystem(browser));
    queue.addListener(_onQueue);
    unawaited(local.goHome());
  }

  final SftpBrowser browser;
  final TransferQueue queue;
  late final FilePane local;
  late final FilePane remote;

  /// Remote files opened in an app here, uploaded as they are saved.
  late final RemoteEdits edits = RemoteEdits(
    app: app,
    browser: browser,
    queue: queue,
    server: () => server,
  );

  /// The one it is on; null until it is known. An open tab may come back on
  /// another one: its host was edited meanwhile, or a new one has its address.
  SftpServer? get server => switch (connected) {
    final c? => (c.user, c.host, c.port, c.fingerprint),
    null => null,
  };

  /// Fails unless it is still on `asked`, the [server] there was when the user
  /// was asked something about what is on it. Coming back, which one it will
  /// be is not known.
  void checkStillOn(SftpServer? asked) {
    if (phase == Phase.reconnecting) {
      // The core's own error type (generated), as when it finds it out.
      // ignore: only_throw_errors
      throw const FileError(kind: FileErrorKind.lost, path: '', message: '');
    }
    if (server != asked) throw const ServerChanged();
  }

  /// The side with the keyboard.
  Side active = Side.local;

  /// Copies this tab queued, and the side and folder they go to, to show
  /// them there when they finish.
  final Map<BigInt, (Side, String)> _mine = {};

  /// Those of [_mine] that stopped on the way, and were shown so.
  final _stopped = <BigInt>{};

  FilePane pane(Side side) => side == Side.local ? local : remote;
  FilePane get activePane => pane(active);
  FilePane get otherPane =>
      pane(active == Side.local ? Side.remote : Side.local);

  void focus(Side side) {
    if (active == side) return;
    active = side;
    notify();
  }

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
    if (e.kind == SessionEventKind.connected) {
      // The first time it starts at home; after a reconnection, where it was.
      unawaited(remote.path.isEmpty ? remote.goHome() : remote.refresh());
    }
    if (e.kind
        case SessionEventKind.connected ||
            SessionEventKind.reconnecting ||
            SessionEventKind.closed) {
      // The copies over it go on, or wait for it.
      queue.poke();
    }
  }

  /// What a copy would find there is being looked into, or asked about.
  /// Until that is known another one does not begin: it would be the same
  /// one, asked for again, as nothing showed yet.
  bool get checking =>
      local.doing(FileTaskKind.checking) || remote.doing(FileTaskKind.checking);

  /// Copies `sources` (paths on the `from` side) into `destDir` on the
  /// other, all in one transfer. Those that already exist there are asked
  /// about with `ask`. Returns how many of them were queued: none if this is
  /// [checking] another copy, or is stopped or closed before it knows. Fails
  /// if what was answered is of another server by then ([checkStillOn]).
  Future<int> copy(
    Side from,
    List<String> sources,
    String destDir, {
    required Future<ConflictAnswer> Function(List<ConflictView>) ask,
  }) async {
    if (sources.isEmpty || checking || isDisposed) return 0;
    final direction = from == Side.local
        ? TransferDirection.upload
        : TransferDirection.download;
    final task = FileTask(FileTaskKind.checking, sources.length);
    final server = this.server;
    final List<TransferSource> going;
    try {
      final looking = pane(from).during<_Answered>(task, () async {
        final conflicts = await task.follow(
          browser,
          (work) => browser.conflicts(
            direction: direction,
            sources: sources,
            destDir: destDir,
            work: work,
          ),
        );
        // The rest is up to whoever is asked.
        task.end();
        if (conflicts.isEmpty || task.cancelled) {
          return (conflicts, const <String, ConflictChoice>{});
        }
        return (conflicts, await ask(conflicts));
      });
      // Both sides copy, and neither can now.
      notify();
      final (conflicts, choices) = await looking;
      if (choices == null || task.cancelled || isDisposed) return 0;
      final asked = {for (final c in conflicts) c.source};
      going = [
        for (final s in sources)
          // Nor a transfer that would say «done» having copied nothing. What
          // was not there was not asked about, and the core is told so.
          if (!asked.contains(s) || !leavesOut(choices[s]))
            TransferSource(path: s, onConflict: choices[s]),
      ];
    } finally {
      notify();
    }
    if (going.isEmpty) return 0;
    checkStillOn(server);
    final id = app.transfer(
      browser: browser,
      direction: direction,
      sources: going,
      destDir: destDir,
      interactive: false,
    );
    // It locked right then, and nothing was queued.
    if (id == BigInt.zero) return 0;
    _mine[id] = (from == Side.local ? Side.remote : Side.local, destDir);
    queue.poke();
    return going.length;
  }

  /// Shows what copies brought, if their folder is on view: when one
  /// ends, and when one stops on the way (paused, failed) with what it
  /// copied so far. A stopped one is still followed: it may go on.
  void _onQueue() {
    if (_mine.isEmpty) return;
    final changed = <(Side, String)>{};
    for (final j in queue.jobs) {
      final mine = _mine[j.id];
      if (mine == null) continue;
      if (j.finished) {
        _mine.remove(j.id);
        _stopped.remove(j.id);
      } else if (j.moving) {
        _stopped.remove(j.id);
        continue;
      } else if (!_stopped.add(j.id)) {
        // Stopped before, and shown then.
        continue;
      }
      changed.add(mine);
    }
    for (final (side, dir) in changed) {
      unawaited(pane(side).refreshAt(dir));
    }
  }

  @override
  void dispose() {
    queue.removeListener(_onQueue);
    edits.dispose();
    // What they were asking for stops first.
    local.dispose();
    remote.dispose();
    browser.close();
    browser.dispose();
    super.dispose();
  }
}
