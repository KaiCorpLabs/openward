// The one place that hears that the vault changed, from here or from the
// core: what shows something of it listens here, and nobody has to say it.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../src/rust/api/app.dart';
import 'providers.dart';

/// Goes up each time that what is on hand of the vault has to be read again.
///
/// The core keeps a single listener of `watchVault`, and another one would
/// silence it without an error: nobody else calls it. Not a
/// `StreamProvider`, whose subscription stops while nobody watches it.
///
/// A provider of what the vault holds does, in its `build`,
/// `ref.listen(vaultChangesProvider, …)` before it reads. Not `watch`: that
/// builds it anew, and the vault may be locked by the time it is. It hears
/// of changes also while no widget watches it.
class VaultChanges extends Notifier<int> {
  /// The core told of a change that has not been read.
  bool _told = false;

  /// A burst of writes (an import, a drag of favorites) is read once.
  Timer? _pending;

  @override
  int build() {
    final changes = ref.read(vaelikProvider).watchVault().listen((_) {
      _told = true;
      _pending ??= Timer(const Duration(milliseconds: 30), () {
        _pending = null;
        _publish();
      });
    });
    ref.onDispose(() {
      unawaited(changes.cancel());
      _pending?.cancel();
    });
    return 0;
  }

  /// Has what the core told of read now, without waiting for the rest of
  /// the burst. Locked there is nothing to read, and [opened] comes after.
  void _publish() {
    if (_told && vaultOpen(ref.read(vaelikProvider))) _readAgain();
  }

  /// The vault is open again: it may have changed while it was locked.
  void opened() => _readAgain();

  void _readAgain() {
    _pending?.cancel();
    _pending = null;
    _told = false;
    state++;
  }

  /// A change to the vault: each one goes through here. Once it is done,
  /// what it changed has been read: the core tells of it before it answers.
  /// So it has when it fails, for part of it may be done.
  ///
  /// Take the notifier before the first `await`: by the time it is needed
  /// the widget may be gone, and its `ref` with it.
  Future<T> write<T>(Future<T> Function(Vaelik app) change) async {
    final app = ref.read(vaelikProvider);
    try {
      return await change(app);
    } finally {
      if (ref.mounted) _publish();
    }
  }
}

final vaultChangesProvider = NotifierProvider<VaultChanges, int>(
  VaultChanges.new,
);
