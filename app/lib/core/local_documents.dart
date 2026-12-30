// Rust owns local persistence. A failed/locked core never falls back to JSON
// writes from Dart. Only the UI projection exists here while visible.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../security/state.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/local_data.dart';
import 'providers.dart';
export '../src/rust/api/local_data.dart' show LocalDocument;

abstract interface class LocalDocuments {
  bool get visible;
  Object? read(LocalDocument kind);
  void write(LocalDocument kind, Object data);
  void erase(LocalDocument kind);

  /// Until `kind` is on disk as it was last written or erased, which neither
  /// waits for. An error is why it is not. Locked, it answers too.
  Future<void> written(LocalDocument kind);
}

/// Waits for the disk, for all who ask. Each wait holds one of the bridge's
/// workers, as many as the machine has cores and all that the calls to the
/// core have: with a disk that does not answer, one per save would soon leave
/// none to open a recording.
class DocumentFlushes {
  DocumentFlushes(this.app);
  final OpenWard app;
  final _running = <LocalDocument, Future<void>>{};
  final _next = <LocalDocument, Future<void>>{};

  Future<void> written(LocalDocument kind) async {
    final running = _running[kind];
    if (running == null) return _flush(kind);
    // That one may have ended without the last write: another one after it,
    // the same for all who ask meanwhile.
    return _next[kind] ??= _after(running, kind);
  }

  Future<void> _after(Future<void> running, LocalDocument kind) async {
    try {
      await running;
    } catch (_) {
      // Whoever asked for that one is told.
    }
    unawaited(_next.remove(kind));
    return _flush(kind);
  }

  Future<void> _flush(LocalDocument kind) async {
    try {
      await (_running[kind] = app.flushLocalDocument(kind: kind));
    } finally {
      unawaited(_running.remove(kind));
    }
  }
}

/// One for the app: what is on its way outlives a lock.
final _flushesProvider = Provider<DocumentFlushes>(
  (ref) => DocumentFlushes(ref.read(openWardProvider)),
);

class NativeLocalDocuments implements LocalDocuments {
  NativeLocalDocuments(this.app, this.visible, this._flushes);
  final OpenWard app;
  final DocumentFlushes _flushes;
  @override
  final bool visible;
  @override
  Object? read(LocalDocument kind) {
    if (!visible) return null;
    final text = app.readLocalDocument(kind: kind);
    return text == null ? null : jsonDecode(text);
  }

  @override
  void write(LocalDocument kind, Object data) {
    if (!visible) return;
    app.writeLocalDocument(kind: kind, json: jsonEncode(data));
  }

  @override
  void erase(LocalDocument kind) {
    if (!visible) return;
    app.eraseLocalDocument(kind: kind);
  }

  @override
  Future<void> written(LocalDocument kind) => _flushes.written(kind);
}

final localDocumentsProvider = Provider<LocalDocuments>(
  (ref) => NativeLocalDocuments(
    ref.read(openWardProvider),
    vaultVisible(ref.watch(securityProvider)),
    ref.read(_flushesProvider),
  ),
);
