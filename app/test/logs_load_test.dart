// What the session logs cost the interface (Q5): what is read again, built
// again and thrown away.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/home/start_page.dart';
import 'package:vaelik/logs/logs.dart';
import 'package:vaelik/src/rust/api/local_data.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/welcome/whats_new.dart';

import 'fakes.dart';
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
    core.logEvents.add(id);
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
    expect((whole, one), (0, commands));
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
    expect((start, library), (0, 0));
    // One that begins there does count, and is the one to open.
    core.logList = [logEntry('new', end: LogEnd.open), ...core.logList];
    core.logEvents.add('new');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(builds['$StartPage'], greaterThan(0));
    expect(builds['_LibraryButton'], greaterThan(0));
  });

  /// One of the sessions, begun at [at].
  LogEntry begun(String id, int at, {int commands = 0}) => LogEntry(
    id: id,
    place: LogPlace.local,
    label: '',
    address: '',
    startedMs: at,
    end: LogEnd.closed,
    tmux: false,
    recorded: true,
    bytes: BigInt.zero,
    commands: commands,
    saved: false,
    note: '',
  );

  test('RG-116: what changed goes where the core has it', () {
    final all = [begun('d', 4), begun('b', 2), begun('a', 1)];
    List<String> ids(Map<String, LogEntry?> changed) => [
      for (final e in withChanges(all, changed)) '${e.id}${e.commands}',
    ];
    expect(ids({'b': begun('b', 2, commands: 7)}), ['d0', 'b7', 'a0']);
    expect(ids({'b': null}), ['d0', 'a0']);
    expect(ids({'x': null}), ['d0', 'b0', 'a0']);
    expect(ids({'e': begun('e', 5)}), ['e0', 'd0', 'b0', 'a0']);
    expect(ids({'c': begun('c', 3)}), ['d0', 'c0', 'b0', 'a0']);
    expect(ids({'0': begun('0', 0)}), ['d0', 'b0', 'a0', '00']);
    // At the same moment, by their ids.
    expect(ids({'c': begun('c', 2)}), ['d0', 'c0', 'b0', 'a0']);
    expect(ids({'aa': begun('aa', 2)}), ['d0', 'b0', 'aa0', 'a0']);
    expect(ids({'d': null, 'f': begun('f', 6), 'e': begun('e', 5)}), [
      'f0',
      'e0',
      'b0',
      'a0',
    ]);
  });

  test('RG-116: what changed with the vault locked stays out', () async {
    final core = LockCore()..logList = [logEntry('a')];
    final container = fakeContainer(core);
    final logs = container.read(logsProvider.notifier);
    Future<void> told(String? id) async {
      core.logEvents.add(id);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }

    // Said just before the lock, and read after it.
    core.logEvents.add('a');
    await pumpEventQueue();
    logs.clear();
    await told('a');
    await told(null);
    expect(container.read(logsProvider), isEmpty);
    logs.refresh();
    expect(container.read(logsProvider), hasLength(1));
    core.logList = [logEntry('a', commands: 5)];
    await told('a');
    expect(container.read(logsProvider).single.commands, 5);
  });

  testWidgets('RG-116: the keyboard stays on its row when one begins', (
    tester,
  ) async {
    final core = LockCore()
      ..logList = [for (var i = 0; i < 5; i++) logEntry('log$i')];
    await show(tester, core, PageKind.logs);
    FocusNode focus() => Focus.of(
      tester.element(
        find
            .descendant(of: key('logs.row.log1'), matching: find.byType(Text))
            .first,
      ),
    );
    focus().requestFocus();
    await tester.pump();
    final node = FocusManager.instance.primaryFocus;
    expect(focus(), same(node));
    core.logList = [logEntry('new'), ...core.logList];
    core.logEvents.add('new');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(key('logs.row.new'), findsOneWidget);
    expect(focus(), same(node));
    expect(FocusManager.instance.primaryFocus, same(node));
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
    expect(made, there);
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
      // At once: it may be the first click of two, but it does not wait.
      for (var frames = 0; frames < 3; frames++) {
        await tester.pump();
      }
      expect(find.text('around ${i + 1}.0 in a'), findsOneWidget);
    }
    await tester.pumpAndSettle();
    final previews = core.counts['logPreview'] ?? 0;
    final around = core.counts['logLinesAround'] ?? 0;
    measured('RG-121', 'whole recordings read for 3 matches', previews);
    measured('RG-121', 'reads around a match for 3 matches', around);
    expect((previews, around), (0, 3));
  });

  testWidgets('RG-115: a search that is left stops in the core', (
    tester,
  ) async {
    final core = LockCore()
      ..logList = [logEntry('a')]
      ..looking = Completer();
    final container = await show(tester, core, PageKind.logs);
    Future<void> type(String text) async {
      await tester.enterText(key('logs.search'), text);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    await type('uptime');
    expect(find.textContaining('found uptime here'), findsOneWidget);
    var last = core.searches;
    await type('df');
    expect(core.searches, greaterThan(last), reason: 'another one');
    expect(find.textContaining('found uptime here'), findsNothing);
    expect(find.textContaining('found df here'), findsOneWidget);
    last = core.searches;
    await type('');
    expect(core.searches, greaterThan(last), reason: 'none');
    await type('free');
    last = core.searches;
    container.read(tabsProvider.notifier).close(0);
    await tester.pumpAndSettle();
    expect(core.searches, greaterThan(last), reason: 'the page is gone');
    core.looking!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
