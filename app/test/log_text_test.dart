// RG-105: a session that went by in full screen, as in tmux, left no text:
// its row, its preview and its viewer say so.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/l10n/app_localizations_es.dart';
import 'package:openward/logs/log_viewer.dart';
import 'package:openward/src/rust/api/logs.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// Its searches find nothing.
class _NothingFound extends LockCore {
  @override
  Stream<LogFound> searchLogs({required int number, required String query}) =>
      const Stream.empty();
}

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  final l = AppLocalizationsEs();

  void window(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is twice as wide as a real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Finder inRow(String id, String text) => find.descendant(
    of: find.byKey(ValueKey('logs.row.$id')),
    matching: find.textContaining(text),
  );

  testWidgets('its row says that there is no text, not «0 commands»', (
    tester,
  ) async {
    window(tester);
    final core = LockCore()
      ..logList = [
        logEntry('tmux', commands: 0, fullScreen: true),
        logEntry('cut', commands: 0, fullScreen: true, end: LogEnd.lost),
        logEntry('shell', commands: 0, fullScreen: false),
        // From before it was noted.
        logEntry('old', commands: 0),
      ];
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    container.read(tabsProvider.notifier).openPage(PageKind.logs);
    await tester.pumpAndSettle();
    expect(inRow('tmux', l.logsNoText), findsOneWidget);
    expect(inRow('tmux', l.logsCommands(0)), findsNothing);
    expect(inRow('cut', l.logsCut), findsOneWidget);
    expect(inRow('cut', l.logsNoText), findsOneWidget);
    for (final id in ['shell', 'old']) {
      expect(inRow(id, l.logsNoText), findsNothing);
      expect(inRow(id, l.logsCommands(0)), findsOneWidget);
    }
  });

  testWidgets('its preview says it, also of one from before it was noted', (
    tester,
  ) async {
    window(tester);
    final core = LockCore()
      ..full = true
      ..logList = [logEntry('old', commands: 0)];
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    container.read(tabsProvider.notifier).openPage(PageKind.logs);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('logs.row.old')));
    await tester.pumpAndSettle();
    expect(find.text(l.logNoText), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('logs.preview')),
        matching: find.textContaining(l.logsCommands(0)),
      ),
      findsNothing,
    );
  });

  testWidgets('a search that finds nothing says where it does not look', (
    tester,
  ) async {
    window(tester);
    final core = _NothingFound()..logList = [logEntry('a')];
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    container.read(tabsProvider.notifier).openPage(PageKind.logs);
    await tester.pumpAndSettle();
    expect(find.text(l.logsSearchNote), findsNothing);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('logs.search')),
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
      'nginx',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    // In the list, and beside the field.
    expect(find.text(l.logsSearchNone), findsNWidgets(2));
    expect(find.text(l.logsSearchNote), findsOneWidget);
  });

  testWidgets('on a phone with large text, the notice leaves room', (
    tester,
  ) async {
    final core = LockCore()
      ..full = true
      ..logList = [logEntry('a', commands: 0, fullScreen: true)];
    final container = phoneContainer(core);
    await container.read(logViewerProvider.notifier).open(core.logList.single);
    const size = Size(640, 320);
    await startPhone(
      tester,
      container,
      size: size,
      home: Builder(
        // Twice the usual, for the test font.
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.noScaling),
          child: const Scaffold(body: LogViewPage()),
        ),
      ),
    );
    final notice = tester.getSize(find.byKey(const ValueKey('log.noText')));
    expect(notice.height, lessThanOrEqualTo(size.height / 4));
    expect(tester.takeException(), isNull);
    await endPhone(tester);
  });

  for (final full in [true, false]) {
    testWidgets('the viewer of one ${full ? 'in full screen' : 'with text'}', (
      tester,
    ) async {
      window(tester);
      final core = LockCore()
        ..full = full
        ..marks = [
          for (final (at, kind) in [
            (10.0, LogMarkerKind.lost),
            (20.0, LogMarkerKind.back),
          ])
            LogMarker(at: at, kind: kind, command: ''),
        ]
        ..logList = [logEntry('a', commands: 0, fullScreen: full)];
      final container = await pumpApp(tester, core, seenNews: newsVersion);
      await container
          .read(logViewerProvider.notifier)
          .open(core.logList.single);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(l.logNoText), full ? findsOneWidget : findsNothing);
      expect(
        find.text(l.logsCommands(0)),
        full ? findsNothing : findsOneWidget,
      );
      // Its cuts are listed, under no count of commands.
      expect(find.textContaining(l.logMarkLost), findsOneWidget);
      expect(
        find.textContaining(
          RegExp('${l.logCommands} · ', caseSensitive: false),
        ),
        full ? findsNothing : findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('log.export')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      bool enabled(String key) => tester
          .widget<PopupMenuItem<VoidCallback>>(find.byKey(ValueKey(key)))
          .enabled;
      expect(enabled('log.export.cast'), isTrue);
      expect(enabled('log.export.text'), !full);
      expect(enabled('log.copy.text'), !full);
      expect(
        find.text(l.logExportNoText),
        full ? findsNWidgets(2) : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
