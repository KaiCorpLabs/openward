import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/sftp.dart';
import '../terminal/visible_text.dart' show visibleName;

extension TransferViewX on TransferView {
  /// Running or waiting its turn.
  bool get moving =>
      state == TransferState.running || state == TransferState.queued;

  /// It lost its connection, which is being made again: it goes on by itself
  /// then.
  bool get reconnecting => waits == TransferWait.connection;

  /// It moves, or will without being told to.
  bool get underway => moving || reconnecting;

  /// Done or cancelled: nothing more will happen to it.
  bool get finished =>
      state == TransferState.done || state == TransferState.cancelled;

  /// Its name to read, with what it would hide written out. Going up too:
  /// a file here may have come down from a server.
  String get shownName => visibleName(name);
}

/// The app's transfer queue, asked what changed a few times a second while
/// anything moves or is about to. Lives in the core: closing a browser does
/// not stop its copies.
class TransferQueue extends ChangeNotifier {
  TransferQueue(this.app);

  final Vaelik app;
  List<TransferView> jobs = const [];

  /// Those that someone waits for and tells how they went in its own words,
  /// while it waits.
  final Set<BigInt> toldApart = {};

  /// Up to where the core has told of it.
  BigInt _revision = BigInt.zero;
  Timer? _timer;
  bool _disposed = false;

  /// It goes on asking: something moves, or is about to.
  bool get watching => _timer != null;

  /// Asks again now, and keeps asking while anything moves. Call after
  /// queueing or changing a job, and when a connection drops or is back: what
  /// it cut waits for it, and then goes on by itself.
  ///
  /// Whether the core answered. Locked, it does not: the copies go on, those
  /// known stay, and the lock pokes when it opens.
  bool poke() {
    if (_disposed) return false;
    final now = app.transfersSince(revision: _revision);
    final changed = now != null && (now.jobs.isNotEmpty || now.ids != null);
    if (now != null) _revision = now.revision;
    if (changed) _take(now);
    if (now != null && jobs.any((j) => j.underway)) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => poke(),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
    if (changed) notifyListeners();
    return now != null;
  }

  /// Those that `now` tells of in their place, and the rest as they were.
  void _take(TransferChanges now) {
    final known = {
      for (final j in jobs) j.id: j,
      for (final j in now.jobs) j.id: j,
    };
    final Iterable<BigInt> ids = now.ids ?? known.keys;
    jobs = [for (final id in ids) ?known[id]];
  }

  /// Not finished: running, waiting, paused or failed.
  int get active => jobs.where((j) => !j.finished).length;

  int get moving => jobs.where((j) => j.moving).length;

  int get underway => jobs.where((j) => j.underway).length;

  /// How far what moves has got, 0 to 1; null if nothing moves or its size
  /// is not known yet.
  double? get progress {
    var total = 0, done = 0;
    for (final j in jobs.where((j) => j.moving)) {
      total += j.total;
      done += j.done;
    }
    return total == 0 ? null : (done / total).clamp(0, 1);
  }

  void pause(BigInt id) {
    app.pauseTransfer(id: id);
    poke();
  }

  void resume(BigInt id) {
    app.resumeTransfer(id: id);
    poke();
  }

  void cancel(BigInt id) {
    app.cancelTransfer(id: id);
    poke();
  }

  void remove(BigInt id) {
    app.removeTransfer(id: id);
    poke();
  }

  void pauseAll() {
    app.pauseTransfers();
    poke();
  }

  void clearFinished() {
    app.clearFinishedTransfers();
    poke();
  }

  /// All but those that say which file they left half written, and those
  /// that go on when their connection is back.
  void clearFailed() {
    app.clearFailedTransfers();
    poke();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

final transferQueueProvider = Provider<TransferQueue>((ref) {
  final queue = TransferQueue(ref.watch(vaelikProvider));
  ref.onDispose(queue.dispose);
  return queue;
});
