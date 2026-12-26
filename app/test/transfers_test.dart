import 'package:flutter_test/flutter_test.dart';
import 'package:openward/sftp/transfers.dart';
import 'package:openward/src/rust/api/security.dart';
import 'package:openward/src/rust/api/sftp.dart';

import 'fakes.dart';

TransferView _job(
  int id,
  TransferState state, {
  int total = 100,
  int done = 0,
  TransferWait? waits,
}) => TransferView(
  id: BigInt.from(id),
  direction: TransferDirection.upload,
  name: 'file$id',
  source: '/tmp/file$id',
  sources: 1,
  destDir: '/srv',
  host: 'web-1',
  isDir: false,
  files: 1,
  filesDone: 0,
  skipped: 0,
  uncopied: 0,
  // New ones each time, as they come from the core.
  uncopiedWhy: [
    if (state == TransferState.failed)
      const FileError(kind: FileErrorKind.denied, path: '/a', message: ''),
  ],
  incomplete: [if (state == TransferState.failed) '/srv/a'],
  notes: [
    if (state == TransferState.failed)
      const TransferNote(kind: TransferNoteKind.notKept, path: '/srv/b'),
  ],
  total: total,
  done: done,
  rate: 0,
  state: state,
  waits: waits,
);

void main() {
  testWidgets('asked a few times a second while anything moves, and no '
      'more once nothing does', (tester) async {
    List<TransferView> list(int done) => [
      _job(1, TransferState.running, total: 200, done: done),
      _job(2, TransferState.queued, total: 200),
      _job(3, TransferState.failed),
      _job(4, TransferState.done, total: 10, done: 10),
    ];
    final app = FakeOpenWard()..transferList = list(50);
    final q = TransferQueue(app);
    addTearDown(q.dispose);
    var told = 0;
    q.addListener(() => told++);
    q.poke();
    expect(q.moving, 2);
    expect(q.active, 3, reason: 'the failed one waits for the user');
    expect(q.progress, 50 / 400);

    app.transferList = list(60);
    await tester.pump(const Duration(milliseconds: 260));
    expect(told, 2, reason: 'asked again on its own');
    expect(q.progress, 60 / 400);
    app.transferList = list(60);
    await tester.pump(const Duration(seconds: 2));
    expect(told, 2, reason: 'the same is no news');

    app.transferList = [_job(1, TransferState.done, total: 200, done: 200)];
    await tester.pump(const Duration(milliseconds: 260));
    expect(q.moving, 0);
    expect(q.progress, isNull);
    final quiet = told;
    await tester.pump(const Duration(seconds: 2));
    expect(told, quiet, reason: 'nothing moves: no more asking');
  });

  testWidgets('keeps asking while a copy waits for its connection', (
    tester,
  ) async {
    TransferView cut(TransferWait? waits) =>
        _job(1, TransferState.failed, done: 40, waits: waits);
    final app = FakeOpenWard()..transferList = [cut(TransferWait.connection)];
    final q = TransferQueue(app);
    addTearDown(q.dispose);
    q.poke();
    expect((q.moving, q.underway, q.progress), (0, 1, null));
    // It goes on by itself, and nobody else says so.
    app.transferList = [_job(1, TransferState.running, done: 40)];
    await tester.pump(const Duration(milliseconds: 260));
    expect((q.moving, q.underway, q.progress), (1, 1, 0.4));

    // With its tab closed it waits for somebody.
    for (final waits in [TransferWait.browser, null]) {
      app.transferList = [cut(waits)];
      await tester.pump(const Duration(milliseconds: 260));
      expect(q.underway, 0);
      app.transferList = [_job(1, TransferState.running, done: 50)];
      await tester.pump(const Duration(seconds: 2));
      expect(q.moving, 0, reason: 'not asked again');
      q.poke();
      expect(q.moving, 1);
    }
    app.transferList = [];
    await tester.pump(const Duration(milliseconds: 260));
    expect(q.jobs, isEmpty);
  });

  testWidgets('with the vault locked it is not taken for empty, and goes on '
      'once it opens', (tester) async {
    final app = FakeOpenWard()
      ..security = securityView(VaultPhase.unlocked)
      ..transferList = [_job(1, TransferState.running, done: 10)];
    final q = TransferQueue(app);
    addTearDown(q.dispose);
    q.poke();
    app.security = securityView(VaultPhase.locked);
    await tester.pump(const Duration(milliseconds: 260));
    expect(q.moving, 1);
    expect(q.progress, 0.1);
    // Nothing to ask for until it opens.
    var told = 0;
    q.addListener(() => told++);
    await tester.pump(const Duration(minutes: 5));
    expect(told, 0);

    app
      ..transferList = [_job(1, TransferState.running, done: 70)]
      ..security = securityView(VaultPhase.unlocked);
    q.poke();
    expect(q.progress, 0.7);
    app.transferList = [_job(1, TransferState.done, done: 100)];
    await tester.pump(const Duration(milliseconds: 260));
    expect(q.moving, 0);
  });

  testWidgets('each action goes to the core, then asks again', (tester) async {
    final app = FakeOpenWard();
    final q = TransferQueue(app);
    addTearDown(q.dispose);
    final id = BigInt.from(9);
    q
      ..pause(id)
      ..resume(id)
      ..cancel(id)
      ..remove(id)
      ..pauseAll()
      ..clearFinished()
      ..clearFailed();
    expect(app.calls, [
      'pause 9',
      'resume 9',
      'cancel 9',
      'remove 9',
      'pause all',
      'clear finished',
      'clear failed',
    ]);
    expect(q.jobs, isEmpty);
  });
}
