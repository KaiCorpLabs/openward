// The status line: its name with no room for its words, and its size.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/tabs/status_bar.dart';
import 'package:vaelik/terminal/controller.dart';

import 'fakes.dart' show event;
import 'phone.dart';
import 'sftp_fakes.dart' show sftpConnected;

void main() {
  setUpAll(initPhone);

  testWidgets('what does not fit scrolls, and the line keeps its name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final core = PhoneCore();
    final ref = phoneContainer(core);
    final c = TerminalController(
      app: core,
      label: 'web-1',
      target: const QuickTarget(address: '10.0.0.1'),
    )..start();
    Device.debugMobile = false;
    await startPhone(
      tester,
      ref,
      size: const Size(200, 400),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => StatusBar(controller: c),
        ),
      ),
    );
    core.lastEvents.add(sftpConnected);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    final line = find.bySemanticsLabel('Conectado, poscuántico');
    expect(line, findsOneWidget);
    final data = tester.getSemantics(line).getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.flagsCollection.isButton, isTrue);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('with room, the latency is big enough to press', (tester) async {
    final core = PhoneCore();
    final ref = phoneContainer(core);
    final c = TerminalController(
      app: core,
      label: 'web-1',
      target: const QuickTarget(address: '10.0.0.1'),
    )..start();
    Device.debugMobile = false;
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => StatusBar(controller: c),
        ),
      ),
    );
    core.lastEvents
      ..add(sftpConnected)
      ..add(
        event(
          SessionEventKind.health,
          health: HealthView(stalled: false, silentMs: BigInt.zero, rttMs: 20),
        ),
      );
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    final latency = find.descendant(
      of: find.byKey(const ValueKey('status.latency')),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(latency).height, greaterThanOrEqualTo(28));
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  });
}
