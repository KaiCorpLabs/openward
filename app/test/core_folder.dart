// The folder a test opens a real core in, deleted once nothing writes there.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:openward/src/rust/api/app.dart';
import 'package:openward/src/rust/api/local_data.dart';

/// Deletes `dir`, where `core` keeps its data, once what `core` was still
/// writing is on disk. Without `core`, or with one already disposed, there is
/// nothing to wait for: it waits by itself as it goes.
///
/// Closing a terminal does not wait for the disk, and a test that ends with
/// one open closes it right before this, as its window goes: the end of its
/// session (`logs/<id>.json`, recorded or not) is written behind, and so are
/// the history and the like. A file that comes up in a folder being deleted
/// makes that fail: «Directory not empty».
///
/// What the core cannot be asked about, such as a session that began as its
/// tab closed, has `patience` to end. Then the error goes on: a folder that
/// cannot be deleted fails its test.
Future<void> deleteCoreFolder(
  Directory dir, {
  OpenWard? core,
  Duration patience = const Duration(seconds: 5),
}) async {
  // As `TabsNotifier.leaveApp` when the app quits.
  if (core != null && !core.isDisposed) {
    await core.settleLogs();
    for (final kind in LocalDocument.values) {
      await core.flushLocalDocument(kind: kind);
    }
  }
  final waited = Stopwatch()..start();
  for (var tries = 1; ; tries++) {
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
      return;
    } on FileSystemException catch (e) {
      final last = waited.elapsed >= patience;
      if (tries == 1 || last) {
        final next = last ? 'It stays' : 'Trying again';
        debugPrint('$e\n$next, with: ${_listing(dir)}');
      }
      if (last) rethrow;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// What is in `dir`, for whoever reads why it could not be deleted.
String _listing(Directory dir) {
  try {
    final left = [for (final f in dir.listSync(recursive: true)) f.path];
    return left.isEmpty ? 'nothing' : left.join(', ');
  } on FileSystemException catch (e) {
    return '$e';
  }
}
