import 'dart:async';

import 'package:flutter/foundation.dart';

import '../src/rust/api/sftp.dart';

enum FileTaskKind {
  /// Asking what a copy would find in its place.
  checking,
  deleting,
  permissions,
}

/// Something asked of many files, which may take long: how far it has got,
/// and a way to stop it.
class FileTask extends ChangeNotifier {
  FileTask(this.kind, this.count);

  final FileTaskKind kind;

  /// How many things it was asked for.
  final int count;

  int done = 0;

  /// What there is to do, as far as is known: it grows with each folder that
  /// is opened. 0 if nobody counts.
  int found = 0;

  bool cancelled = false;

  /// It has been seen, and a screen reader told of it: it ends for it too.
  bool told = false;

  FileWork? _work;
  Timer? _look;
  bool _ended = false;

  /// There is nothing more to wait for.
  bool get ended => _ended;

  /// This machine's files are not counted, and that is not to be stopped.
  bool get canCancel => _work != null && !cancelled;

  /// Does `op` with a [FileWork] of `browser`'s, which it follows.
  Future<T> follow<T>(
    SftpBrowser browser,
    Future<T> Function(FileWork work) op,
  ) async {
    final work = _work = browser.work();
    if (cancelled) work.cancel();
    _look = Timer.periodic(const Duration(milliseconds: 250), (_) => _count());
    notifyListeners();
    try {
      return await op(work);
    } finally {
      _look?.cancel();
      _count();
    }
  }

  void _count() {
    final WorkProgress(:done, :found) = _work!.progress();
    if (done == this.done && found == this.found) return;
    this.done = done;
    this.found = found;
    _notify();
  }

  /// Stops it soon: what is on its way to the server is done.
  void cancel() {
    if (cancelled || _ended) return;
    cancelled = true;
    _work?.cancel();
    _notify();
  }

  void _notify() {
    if (!_ended) notifyListeners();
  }

  /// There is nothing more to it. Its numbers stay.
  void end() {
    if (_ended) return;
    _ended = true;
    _look?.cancel();
    notifyListeners();
  }
}

/// Does `op`, that `task` follows if there is one.
Future<T> withWork<T>(
  SftpBrowser browser,
  FileTask? task,
  Future<T> Function(FileWork work) op,
) => task == null ? op(browser.work()) : task.follow(browser, op);
