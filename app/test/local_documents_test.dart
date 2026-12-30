// Waiting for the disk to have what is kept of this device.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/local_documents.dart';

import 'fakes.dart';

void main() {
  // Each wait holds a worker of the bridge, and there are few.
  test('a disk that does not answer holds one wait for a document, however '
      'many times it is saved', () async {
    final core = FakeOpenWard();
    final first = core.disk = Completer();
    final store = fakeContainer(core).read(localDocumentsProvider);
    int waits() => core.counts['flushLocalDocument'] ?? 0;
    final done = <int>[];
    for (var i = 0; i < 8; i++) {
      unawaited(
        store.written(LocalDocument.sshSessions).then((_) => done.add(i)),
      );
    }
    await pumpEventQueue();
    expect(waits(), 1);
    // Another document has its own.
    unawaited(store.written(LocalDocument.history));
    expect(waits(), 2);

    // What was saved after the first asked needs another, one for all.
    final second = core.disk = Completer();
    first.complete();
    await pumpEventQueue();
    expect(waits(), 3);
    expect(done, [0]);
    second.complete();
    await pumpEventQueue();
    expect(waits(), 3);
    expect(done, [0, 1, 2, 3, 4, 5, 6, 7]);
    // With nothing on its way, one asks at once.
    await store.written(LocalDocument.sshSessions);
    expect(waits(), 4);
  });

  test('one that fails is told, and the next one asks again', () async {
    final core = FakeOpenWard();
    final disk = core.disk = Completer();
    core.diskFailure = StateError('full');
    final store = fakeContainer(core).read(localDocumentsProvider);
    final failed = expectLater(
      store.written(LocalDocument.sshSessions),
      throwsStateError,
    );
    final next = store.written(LocalDocument.sshSessions);
    final freed = core.disk = Completer();
    disk.complete();
    await failed;
    core.diskFailure = null;
    freed.complete();
    await next;
    expect(core.counts['flushLocalDocument'], 2);
  });
}
