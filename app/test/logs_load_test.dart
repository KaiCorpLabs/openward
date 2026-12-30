// What the session logs cost the interface (Q5): what is read again, built
// again and thrown away.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/home/start_page.dart';
import 'package:openward/logs/logs.dart';
import 'package:openward/src/rust/api/local_data.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'measure.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  Finder key(String name) => find.byKey(ValueKey(name));

  /// The app at [page], or at its start, in a window that takes the preview.
  Future<ProviderContainer> show(
    WidgetTester tester,
    LockCore core, [
    PageKind? page,
  ]) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is twice as wide as a real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    if (page != null) {
      container.read(tabsProvider.notifier).openPage(page);
      await tester.pumpAndSettle();
    }
    return container;
  }

  /// The session [id] ran one more command, and the core says so.
  Future<void> command(WidgetTester tester, LockCore core, String id) async {
    core.logList = [
      for (final e in core.logList)
        e.id == id ? logEntry(id, commands: e.commands + 1) : e,
    ];
    core.logEvents.add(true);
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('RG-116: what is read again with each command', (tester) async {
    final core = LockCore()..logList = manyLogs(5000);
    final container = await show(tester, core);
    expect(container.read(logsProvider), hasLength(5000));
    core.counts.clear();
    const commands = 20;
    for (var i = 0; i < commands; i++) {
      await command(tester, core, 'log7');
    }
    final whole = core.counts['logs'] ?? 0;
    final one = core.counts['log'] ?? 0;
    measured('RG-116', 'times all are read in $commands commands', whole);
    measured('RG-116', 'times one is read in $commands commands', one);
    expect(
      container.read(logsProvider).firstWhere((e) => e.id == 'log7').commands,
      1 + commands,
    );
    expect(whole, inInclusiveRange(1, commands));
  }, semanticsEnabled: false);

  testWidgets('RG-116: what is built again with each command', (tester) async {
    final core = LockCore()
      ..logList = [logEntry('web'), logEntry('other')]
      ..writeLocalDocument(
        kind: LocalDocument.recent,
        json: jsonEncode({
          'connections': [
            {'where': 'host:web', 'label': 'web-1', 'at': 1},
          ],
        }),
      );
    await show(tester, core);
    expect(key('recent.log.host:web'), findsOneWidget);
    final builds = countBuilds();
    await command(tester, core, 'web');
    final start = builds['$StartPage'] ?? 0;
    // One for each of its pages.
    final library = builds['_LibraryButton'] ?? 0;
    measured('RG-116', 'Inicio builds for one command', start);
    measured('RG-116', 'library buttons built for one command', library);
    expect(start, lessThanOrEqualTo(1));
    expect(library, lessThanOrEqualTo(7));
  });

  testWidgets('RG-116: the rows made for the page', (tester) async {
    const sessions = 5000;
    final core = LockCore()..logList = manyLogs(sessions);
    await show(tester, core, PageKind.logs);
    final there = mounted('_Row');
    // Those that are only made, and wait to be shown.
    final list = tester.widget<ListView>(
      find.ancestor(of: key('logs.row.log0'), matching: find.byType(ListView)),
    );
    final made = switch (list.childrenDelegate) {
      SliverChildListDelegate(:final children) => children.length,
      _ => there,
    };
    measured('RG-116', 'rows mounted with $sessions logs', there);
    measured('RG-116', 'rows made with $sessions logs', made);
    expect(there, inInclusiveRange(1, 80));
    expect(made, inInclusiveRange(1, sessions + 1));
  }, semanticsEnabled: false);

  testWidgets('RG-121: what is read for each match', (tester) async {
    final core = LockCore()
      ..logList = [logEntry('a')]
      ..matches = 3;
    await show(tester, core, PageKind.logs);
    await tester.enterText(key('logs.search'), 'uptime');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final lines = find.descendant(
      of: key('logs.row.a'),
      matching: find.textContaining('found uptime here'),
    );
    expect(lines, findsNWidgets(3));
    core.counts.clear();
    for (var i = 0; i < 3; i++) {
      await tester.tap(lines.at(i));
      // It may be the first click of two.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('around ${i + 1}.0 in a'), findsOneWidget);
    }
    final previews = core.counts['logPreview'] ?? 0;
    final around = core.counts['logLinesAround'] ?? 0;
    measured('RG-121', 'whole recordings read for 3 matches', previews);
    measured('RG-121', 'reads around a match for 3 matches', around);
    expect(previews, inInclusiveRange(0, 3));
    expect(around, 3);
  });
}
