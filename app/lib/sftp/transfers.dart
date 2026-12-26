import 'dart:async';

import 'package:flutter/foundation.dart';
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

  /// Whether `other`, what the core said of it before, reads the same. Its
  /// lists are new ones each time, so `==` never says so.
  bool sameAs(TransferView other) =>
      id == other.id &&
      state == other.state &&
      waits == other.waits &&
      done == other.done &&
      total == other.total &&
      rate == other.rate &&
      isDir == other.isDir &&
      files == other.files &&
      filesDone == other.filesDone &&
      skipped == other.skipped &&
      uncopied == other.uncopied &&
      error == other.error &&
      endedAt == other.endedAt &&
      listEquals(uncopiedWhy, other.uncopiedWhy) &&
      listEquals(incomplete, other.incomplete) &&
      listEquals(notes, other.notes);
}

/// The app's transfer queue, asked for a few times a second while anything
/// moves or is about to, and telling only what changed. Lives in the core:
/// closing a browser does not stop its copies.
class TransferQueue extends ChangeNotifier {
  TransferQueue(this.app);

  final OpenWard app;
  List<TransferView> jobs = const [];
  Timer? _timer;
  bool _disposed = false;

  /// Asks again now, and keeps asking while anything moves. Call after
  /// queueing or changing a job, and when a connection drops or is back: what
  /// it cut waits for it, and then goes on by itself.
  void poke() {
    if (_poll()) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _poll(),
      );
    }
  }

  /// Whether to go on asking. Locked, the core does not say: the copies go
  /// on, those known stay, and the lock pokes when it opens.
  bool _poll() {
    if (_disposed) return false;
    final now = app.transfers();
    final changed = now != null && !_same(now, jobs);
    if (changed) jobs = now;
    final more = now != null && jobs.any((j) => j.underway);
    if (!more) {
      _timer?.cancel();
      _timer = null;
    }
    if (changed) notifyListeners();
    return more;
  }

  static bool _same(List<TransferView> a, List<TransferView> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!a[i].sameAs(b[i])) return false;
    }
    return true;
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
  final queue = TransferQueue(ref.watch(openWardProvider));
  ref.onDispose(queue.dispose);
  return queue;
});
