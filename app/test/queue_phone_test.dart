// The transfer queue on a phone (MV-113): the strip in two lines, its bar
// clear of the button, and the list's rows and buttons in the width.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/sftp/queue_view.dart';
import 'package:openward/sftp/transfers.dart';
import 'package:openward/src/rust/api/sftp.dart';

import 'phone.dart';

TransferView _job(int id, TransferState state, {String? name}) => TransferView(
  id: BigInt.from(id),
  direction: TransferDirection.upload,
  name: name ?? 'copia-de-seguridad-2026-12-23.tar.gz',
  source: '/data/user/0/files/copia-de-seguridad-2026-12-23.tar.gz',
  sources: 1,
  destDir: '/srv/copias/diarias',
  host: 'web-1.produccion',
  isDir: false,
  files: 1,
  filesDone: 0,
  skipped: 0,
  uncopied: 0,
  uncopiedWhy: const [],
  incomplete: const [],
  notes: const [],
  total: 4000000000,
  done: 1200000000,
  rate: 2500000,
  state: state,
);

void main() {
  setUpAll(initPhone);

  late PhoneCore core;
  late TransferQueue queue;

  Future<void> show(
    WidgetTester tester,
    Size size, {
    bool open = false,
    List<TransferState> states = const [
      TransferState.running,
      TransferState.queued,
      TransferState.failed,
      TransferState.paused,
    ],
    TextScaler? textScaler,
  }) async {
    core = PhoneCore()
      ..transferList = [
        for (final (i, state) in states.indexed) _job(i + 1, state),
      ];
    final ref = phoneContainer(core);
    queue = ref.read(transferQueueProvider)..poke();
    await startPhone(
      tester,
      ref,
      size: size,
      home: Scaffold(
        body: Column(
          children: [
            const Spacer(),
            Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: QueueView(open: open, onToggle: () {}),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> end(WidgetTester tester) async {
    // Nothing left to ask about: the queue stops asking.
    core.transferList = [];
    await endPhone(tester);
  }

  for (final size in [const Size(390, 844), portrait, const Size(320, 568)]) {
    testWidgets('the strip fits ${size.width}', (tester) async {
      await show(tester, size);
      expect(tester.takeException(), isNull);
      final button = tester.getRect(find.byKey(const ValueKey('queue.open')));
      final bar = tester.getRect(find.byType(LinearProgressIndicator));
      expect(bar.overlaps(button), isFalse);
      expect(bar.width, greaterThan(size.width * 0.7));
      expect(button.right, lessThanOrEqualTo(size.width));
      await end(tester);
    });

    testWidgets('the list fits ${size.width}', (tester) async {
      await show(tester, size, open: true);
      expect(tester.takeException(), isNull);
      // The names have room to be read.
      final name = tester.getRect(find.textContaining('copia-de').first);
      expect(name.width, greaterThan(size.width * 0.5));
      await end(tester);
    });
  }

  testWidgets('with large text its buttons leave room for the list', (
    tester,
  ) async {
    await show(
      tester,
      portrait,
      open: true,
      states: [TransferState.running, TransferState.done, TransferState.failed],
      // The test font is twice as wide as a real one: at 1 it takes what
      // that does at 2.
      textScaler: TextScaler.noScaling,
    );
    expect(tester.takeException(), isNull);
    final list = find.byType(ListView);
    expect(tester.getSize(list).height, greaterThan(200));
    for (final button in ['Quitar las fallidas', 'Ocultar']) {
      expect(find.text(button), findsOneWidget);
    }
    // To the last one, with what can be done to it.
    final resume = find.text('Reanudar');
    await tester.scrollUntilVisible(
      resume,
      100,
      scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    await tester.pump();
    expect(resume.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await end(tester);
  });

  testWidgets('the strip marks what a name hides', (tester) async {
    await show(tester, const Size(1000, 700));
    core.transferList = [
      _job(1, TransferState.running, name: 'factura\u202Efdp.exe'),
    ];
    queue.poke();
    await tester.pump();
    expect(find.textContaining('factura⟨RLO⟩fdp.exe'), findsOneWidget);
    await end(tester);
  });

  for (final size in [const Size(320, 568), const Size(1000, 700)]) {
    testWidgets('opened from the tab bar at ${size.width}, the list follows '
        'the queue, and closes', (tester) async {
      core = PhoneCore()
        ..transferList = [
          _job(1, TransferState.running, name: 'uno.iso'),
          _job(2, TransferState.queued, name: 'dos.iso'),
        ];
      final ref = phoneContainer(core);
      queue = ref.read(transferQueueProvider)..poke();
      Device.debugMobile = size.width < 600;
      await startPhone(
        tester,
        ref,
        size: size,
        home: const Scaffold(body: Center(child: TransferIndicator())),
      );
      await tester.tap(find.byKey(const ValueKey('queue.indicator')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('1 en curso · 1 en cola'), findsOneWidget);
      final clear = find.byKey(const ValueKey('queue.clear'));
      expect(clear, findsNothing);

      core.transferList = [
        _job(1, TransferState.done, name: 'uno.iso'),
        _job(2, TransferState.done, name: 'dos.iso'),
      ];
      queue.poke();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Todo terminado'), findsOneWidget);
      expect(find.text('uno.iso'), findsOneWidget);
      await tester.tap(clear);
      await tester.pump();
      expect(find.text('uno.iso'), findsNothing);
      // It does not go from under the pointer.
      expect(find.byType(QueuePanel), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('queue.close')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(QueuePanel), findsNothing);
      await end(tester);
    });
  }

  testWidgets('on its side the strip leaves room for the files, and the list '
      'goes over them', (tester) async {
    // Open, as it was upright: turned, it is a strip all the same.
    await show(tester, landscape, open: true);
    expect(tester.takeException(), isNull);
    expect(find.byType(QueuePanel), findsNothing);
    final strip = tester.getSize(find.byType(QueueView));
    expect(strip.height, lessThanOrEqualTo(landscape.height / 4));

    await tester.tap(find.byKey(const ValueKey('queue.open')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    final list = tester.getRect(find.byType(QueuePanel));
    expect(list.top, greaterThanOrEqualTo(0));
    expect(list.bottom, lessThanOrEqualTo(landscape.height));
    await end(tester);
  });
}
