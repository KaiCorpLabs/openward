// What can be done with the logs: deleting one, also of a session that
// goes on; the actions of each row; the limits; and the viewer's keyboard.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/logs/logs.dart';
import 'package:vaelik/logs/logs_page.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/sftp/format.dart' show formatSize;
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart' show VaultError, VaultErrorKind;
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/environment.dart';
import 'package:vaelik/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// It keeps how fast it was told to play, and from its end it starts again,
/// as the core's.
class _Player extends FakePlayer {
  final speeds = <double>[];

  @override
  void play({required double speed}) {
    speeds.add(speed);
    if (at >= duration()) at = 0;
    super.play(speed: speed);
  }
}

class _Core extends LockCore {
  final player = _Player();
  @override
  Future<LogPlayer> openLog({
    required String id,
    required int scrollback,
  }) async => player;

  bool unsaveFails = false;

  /// It is past the limits: taken back, it goes at once.
  bool prunes = false;
  @override
  Future<void> unsaveLog({required String id}) async {
    if (unsaveFails) {
      throw const VaultError(
        kind: VaultErrorKind.storage,
        message: 'read-only',
      );
    }
    logList = [
      for (final e in logList)
        if (e.id != id) e else if (!prunes) logEntry(id),
    ];
    logEvents.add(id);
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  final l = AppLocalizationsEs();
  Finder key(String name) => find.byKey(ValueKey(name));

  /// The app at [page], in a window that takes the preview.
  Future<ProviderContainer> show(
    WidgetTester tester,
    LockCore core,
    PageKind page, {
    double text = 0.5,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is twice as wide as a real one.
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    container.read(tabsProvider.notifier).openPage(page);
    await tester.pumpAndSettle();
    return container;
  }

  /// A log in its viewer. Its terminal blinks: nothing settles.
  Future<LogViewer> watch(
    WidgetTester tester,
    ProviderContainer container,
    LogEntry e,
  ) async {
    await container.read(logViewerProvider.notifier).open(e);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    final viewer = container.read(logViewerProvider);
    return viewer!;
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.tap(key(name));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  bool viewerOpen(ProviderContainer container) => container
      .read(tabsProvider)
      .tabs
      .any((t) => t is PageTab && t.page == PageKind.log);

  testWidgets('RG-101: deleting the log of a session that goes on says that '
      'it stops', (tester) async {
    final core = LockCore()..logList = [logEntry('live', end: LogEnd.open)];
    final container = await show(tester, core, PageKind.logs);
    await watch(tester, container, core.logList.single);
    await tap(tester, 'log.more');
    await tap(tester, 'log.delete');
    expect(find.text(l.logDeleteOpenBody), findsOneWidget);
    expect(find.text(l.logStopAndDelete), findsOneWidget);
    await tester.tap(find.text(l.cancel));
    await tester.pump(const Duration(milliseconds: 500));
    expect(core.deleted, isEmpty);
    expect(viewerOpen(container), isTrue);

    // It ended meanwhile: it is told as it is now.
    core.logList = [logEntry('live')];
    await tap(tester, 'log.more');
    await tap(tester, 'log.delete');
    expect(find.text(l.logDeleteBody), findsOneWidget);
    await tap(tester, 'log.delete.confirm');
    expect(core.deleted, ['live']);
    expect(viewerOpen(container), isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('RG-110: a session without a recording is deleted from its '
      'row', (tester) async {
    final core = LockCore()
      ..logList = [logEntry('bare', recorded: false), logEntry('a')];
    await show(tester, core, PageKind.logs);
    await tap(tester, 'logs.more.bare');
    expect(key('logs.menu.open'), findsNothing);
    expect(key('logs.menu.export.cast'), findsNothing);
    expect(key('logs.menu.save'), findsOneWidget);
    await tap(tester, 'logs.menu.delete');
    expect(find.text(l.logDeleteEntryBody), findsOneWidget);
    await tap(tester, 'log.delete.confirm');
    await tester.pumpAndSettle();
    expect(core.deleted, ['bare']);
    expect(key('logs.row.bare'), findsNothing);
    expect(key('logs.row.a'), findsOneWidget);
  });

  testWidgets('RG-110: with a right click, or with Supr on the one chosen', (
    tester,
  ) async {
    final core = LockCore()
      ..logList = [logEntry('a'), logEntry('b', fullScreen: true)];
    await show(tester, core, PageKind.logs);
    await tester.tapAt(
      tester.getCenter(key('logs.row.b')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(key('logs.menu.open'), findsOneWidget);
    // In full screen there is no text to export.
    bool enabled(String name) => tester
        .widget<PopupMenuItem<VoidCallback>>(key('logs.menu.$name'))
        .enabled;
    expect(enabled('export.cast'), isTrue);
    expect(enabled('export.text'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(key('logs.menu.open'), findsNothing);

    // Not while it is typed in the search.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text(l.logDeleteTitle), findsNothing);
    await tester.tap(key('logs.row.b'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text(l.logDeleteTitle), findsOneWidget);
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(core.deleted, ['b']);
  });

  testWidgets('a click chooses a log at once, and a second one opens it', (
    tester,
  ) async {
    final core = LockCore()
      ..logList = [logEntry('a'), logEntry('b', label: 'db-1')];
    final container = await show(tester, core, PageKind.logs);
    Finder preview(String text) =>
        find.descendant(of: key('logs.preview'), matching: find.text(text));
    Future<void> click(String id) async {
      await tester.tap(key('logs.row.$id'));
      await tester.pump();
    }

    await click('b');
    expect(preview('db-1.example.com'), findsOneWidget);
    await click('a');
    expect(preview('web-1.example.com'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await click('a');
    await tester.pump(const Duration(milliseconds: 600));
    expect(viewerOpen(container), isFalse, reason: 'two clicks far apart');
    await click('b');
    await tester.pump(const Duration(milliseconds: 100));
    await click('b');
    await tester.pump(const Duration(milliseconds: 100));
    expect(viewerOpen(container), isTrue);
    expect(container.read(logViewerProvider)?.entry.id, 'b');
  });

  testWidgets('a line found is chosen at once, and a second click opens the '
      'log there', (tester) async {
    final core = LockCore()..logList = [logEntry('a'), logEntry('b')];
    final container = await show(tester, core, PageKind.logs);
    await tester.enterText(key('logs.search'), 'uptime');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    Future<void> click() async {
      await tester.tap(
        find.descendant(
          of: key('logs.row.b'),
          matching: find.text('found uptime here'),
        ),
      );
      await tester.pump();
    }

    await click();
    expect(find.text(l.logsOpenHere), findsOneWidget);
    expect(viewerOpen(container), isFalse);
    await tester.pump(const Duration(milliseconds: 100));
    await click();
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(logViewerProvider)?.entry.id, 'b');
    expect(core.players.single.seeks, [1.5]);
  });

  testWidgets('the menu key and Shift+F10 open the menu of the row with the '
      'keyboard', (tester) async {
    final core = LockCore()..logList = [logEntry('a'), logEntry('b')];
    await show(tester, core, PageKind.logs);
    await tester.tap(key('logs.row.b'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(key('logs.menu.delete'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(key('logs.menu.delete'), findsNothing);

    // The keyboard is back on the row.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await tester.tap(key('logs.menu.delete'));
    await tester.pumpAndSettle();
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(core.deleted, ['b']);
  });

  testWidgets('a log deleted with Supr leaves the next Supr to no other', (
    tester,
  ) async {
    final core = LockCore()
      ..logList = [logEntry('a'), logEntry('b'), logEntry('c')];
    await show(tester, core, PageKind.logs);
    for (final id in ['a', 'b']) {
      await tester.tap(key('logs.row.$id'));
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(core.deleted, ['b']);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text(l.logDeleteTitle), findsNothing);
  });

  testWidgets('RG-110: a vault that locks with the question open does not '
      'answer it', (tester) async {
    final core = LockCore()..logList = [logEntry('a'), logEntry('b')];
    await show(tester, core, PageKind.logs);
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.delete');
    core.phase(VaultPhase.locked);
    await tester.pumpAndSettle();
    core.phase(VaultPhase.unlocked);
    await tester.pumpAndSettle();
    expect(find.text(l.logDeleteBody), findsOneWidget);
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(core.deleted, ['a']);
    expect(key('logs.row.a'), findsNothing);
    expect(key('logs.row.b'), findsOneWidget);
  });

  group('asked from the viewer, that a lock takes away', () {
    Future<(LockCore, ProviderContainer)> ask(
      WidgetTester tester,
      List<String> taps,
    ) async {
      final core = LockCore()..logList = [logEntry('a'), logEntry('b')];
      final container = await show(tester, core, PageKind.logs);
      await watch(tester, container, core.logList.first);
      for (final name in taps) {
        await tap(tester, name);
      }
      return (core, container);
    }

    Future<void> lockAndBack(WidgetTester tester, LockCore core) async {
      for (final phase in [VaultPhase.locked, VaultPhase.unlocked]) {
        core.phase(phase);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    testWidgets('a log is deleted, and its tab goes', (tester) async {
      final (core, container) = await ask(tester, ['log.more', 'log.delete']);
      await lockAndBack(tester, core);
      expect(container.read(logViewerProvider)?.entry.id, 'a');
      await tap(tester, 'log.delete.confirm');
      expect(core.deleted, ['a']);
      expect(viewerOpen(container), isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('one deleted while it opens again is not shown', (
      tester,
    ) async {
      final (core, container) = await ask(tester, ['log.more', 'log.delete']);
      final opening = core.opening = Completer();
      await lockAndBack(tester, core);
      await tap(tester, 'log.delete.confirm');
      expect(core.deleted, ['a']);
      opening.complete();
      await tester.pumpAndSettle();
      expect(container.read(logViewerProvider), isNull);
    });

    for (final slow in [false, true]) {
      testWidgets(
        'a note is kept${slow ? ', also while it opens again' : ''}',
        (tester) async {
          final (core, container) = await ask(tester, ['log.save']);
          await tester.enterText(find.byType(TextField).last, 'el arreglo');
          final opening = Completer<void>();
          if (slow) core.opening = opening;
          await lockAndBack(tester, core);
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(l.save),
            ),
          );
          await tester.pump(const Duration(milliseconds: 500));
          expect(core.logList.first.note, 'el arreglo');
          opening.complete();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          expect(container.read(logViewerProvider)!.entry.note, 'el arreglo');
        },
      );
    }
  });

  testWidgets('one in full screen has no text to export, though its entry '
      'does not know', (tester) async {
    final core = LockCore()
      ..full = true
      ..logList = [logEntry('a', end: LogEnd.appQuit)];
    await show(tester, core, PageKind.logs);
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.export.text');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text(l.logExportNoText), findsOneWidget);
  });

  testWidgets('a match goes with its log', (tester) async {
    final core = LockCore()..logList = [logEntry('a'), logEntry('b')];
    await show(tester, core, PageKind.logs);
    await tester.enterText(key('logs.search'), 'uptime');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: key('logs.row.a'),
        matching: find.textContaining('found', findRichText: true),
      ),
    );
    await tester.pumpAndSettle();
    Finder open(String text) =>
        find.descendant(of: key('logs.open'), matching: find.text(text));
    expect(open(l.logsOpenHere), findsOneWidget);
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.delete');
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(core.deleted, ['a']);
    expect(open(l.logsOpen), findsOneWidget);
  });

  testWidgets('RG-110: one that cannot be deleted says so', (tester) async {
    final core = LockCore()..logList = [logEntry('a')];
    await show(tester, core, PageKind.logs);
    core.deleteFails = true;
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.delete');
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(find.textContaining(l.deleteFailed('')), findsOneWidget);
    expect(key('logs.row.a'), findsOneWidget);
  });

  testWidgets('RG-110: what is done from a search shows in it', (tester) async {
    final core = LockCore()..logList = [logEntry('a'), logEntry('b')];
    await show(tester, core, PageKind.logs);
    await tester.enterText(key('logs.search'), 'uptime');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    String status() => tester.widget<Text>(key('logs.search.status')).data!;
    expect(status(), l.logsHitsInLogs(2, 2));
    await tap(tester, 'logs.more.b');
    await tap(tester, 'logs.menu.save');
    await tester.enterText(find.byType(TextField).last, 'el arreglo');
    await tester.tap(find.text(l.save));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: key('logs.row.b'),
        matching: find.text('«el arreglo»'),
      ),
      findsOneWidget,
    );
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.delete');
    await tester.tap(key('log.delete.confirm'));
    await tester.pumpAndSettle();
    expect(key('logs.row.a'), findsNothing);
    expect(status(), l.logsHitsInLogs(1, 1));
  });

  testWidgets('RG-110: on a phone, one with nothing to open has its menu', (
    tester,
  ) async {
    final core = LockCore()..logList = [logEntry('bare', recorded: false)];
    await startPhone(
      tester,
      phoneContainer(core),
      home: const Scaffold(body: LogsPage()),
    );
    await tester.tap(key('logs.row.bare'));
    await tester.pumpAndSettle();
    expect(key('logs.menu.delete'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await endPhone(tester);
  });

  testWidgets('RG-102: one that stopped short says it in its row, its '
      'preview and its viewer', (tester) async {
    final failed = logEntry(
      'failed',
      stopped: LogStop.failed,
      stopReason: 'No space left on device',
    );
    final core = LockCore()
      ..whole = false
      ..logList = [
        failed,
        logEntry('cut', stopped: LogStop.full, end: LogEnd.lost),
        logEntry('never', recorded: false, stopped: LogStop.notStarted),
        logEntry('live', stopped: LogStop.full, end: LogEnd.open),
        logEntry('whole'),
      ];
    final container = await show(tester, core, PageKind.logs);
    Finder inRow(String id, String text) =>
        find.descendant(of: key('logs.row.$id'), matching: find.text(text));
    expect(inRow('failed', l.logsIncomplete), findsOneWidget);
    expect(inRow('cut', l.logsIncomplete), findsOneWidget);
    expect(inRow('cut', l.logsCut), findsOneWidget);
    expect(inRow('never', l.logsNotStarted), findsOneWidget);
    expect(inRow('live', l.logsIncomplete), findsOneWidget);
    expect(inRow('live', l.logsLive), findsNothing);
    expect(inRow('whole', l.logsIncomplete), findsNothing);
    expect(
      find.descendant(
        of: key('logs.preview.stopped'),
        matching: find.textContaining(l.logStopFailedText),
      ),
      findsOneWidget,
    );
    await watch(tester, container, failed);
    expect(key('log.stopped'), findsOneWidget);
    expect(find.text(l.logIncomplete), findsNothing);
    await tester.tap(find.text(l.details));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('No space left on device'), findsOneWidget);
  });

  testWidgets('RG-108: a limit that deletes something says what, and asks', (
    tester,
  ) async {
    final core = LockCore()..logList = [logEntry('a')];
    final container = await show(tester, core, PageKind.logs);
    container.read(settingsSectionProvider.notifier).show(SettingsSection.logs);
    container.read(tabsProvider.notifier).openPage(PageKind.settings);
    await tester.pumpAndSettle();
    Future<void> choose(String field, String text) async {
      await tester.ensureVisible(key(field));
      await tester.tap(key(field));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    // Nothing goes: nothing is asked.
    await choose('settings.logDays', l.logsKeepDays(90));
    expect(core.limits.keepDays, 90);
    core.doomed = LogsDoomed(entries: 12, bytes: BigInt.from(3 << 20));
    await choose('settings.logDays', l.logsKeepDays(7));
    expect(find.text(l.logsLimitTitle(12)), findsOneWidget);
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(core.limits.keepDays, 90);
    expect(
      tester.widget<DropdownButton<int>>(key('settings.logDays')).value,
      90,
    );
    await choose('settings.logDays', l.logsKeepDays(7));
    // RG-117: it holds at once, and what deletes goes on meanwhile.
    final disk = core.applying = Completer();
    core.counts.clear();
    await tester.tap(key('settings.logLimit.confirm'));
    await tester.pumpAndSettle();
    expect(core.limits.keepDays, 7);
    expect(
      tester.widget<DropdownButton<int>>(key('settings.logDays')).value,
      7,
    );
    expect(core.counts['applyLogsConfig'], 1);
    expect(core.counts['logs'], isNull, reason: 'they are still there');
    disk.complete();
    await tester.pumpAndSettle();
    expect(core.counts['logs'], 1);
    await choose('settings.logSpace', l.logsNoLimit);
    expect(find.text(l.logsLimitTitle(12)), findsOneWidget);
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(core.limits.maxBytes, BigInt.from(1 << 30));
  });

  testWidgets('RG-109: the find bar has its keys, and playing its own', (
    tester,
  ) async {
    final core = LockCore()
      ..logList = [logEntry('a')]
      ..marks = [
        for (final at in [10.0, 20.0])
          LogMarker(at: at, kind: LogMarkerKind.command, command: 'ls'),
      ];
    final container = await show(tester, core, PageKind.logs);
    final v = await watch(tester, container, core.logList.single);
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(v.currentCommand, 1);
    v.terminal.openFind();
    await tester.pump();
    await tester.pump();
    // Asked for from the terminal, it takes the keyboard from it.
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'find');
    await press(LogicalKeyboardKey.space);
    await press(LogicalKeyboardKey.arrowUp);
    expect((v.playing, v.currentCommand), (false, 1));

    v.terminal.closeFind();
    await tester.pump();
    await tester.pump();
    await press(LogicalKeyboardKey.arrowUp);
    expect(v.currentCommand, 0);
    await press(LogicalKeyboardKey.space);
    expect(v.playing, isTrue);
    await press(LogicalKeyboardKey.space);
    expect(v.playing, isFalse);
  });

  testWidgets('its buttons play it, pause it and change how fast it goes', (
    tester,
  ) async {
    final core = _Core()..logList = [logEntry('a')];
    final player = core.player;
    final container = await show(tester, core, PageKind.logs);
    await watch(tester, container, core.logList.single);
    Finder speed(String text) =>
        find.descendant(of: key('log.speed'), matching: find.text(text));
    final paused = find.byTooltip(l.logPlay);
    final playing = find.byTooltip(l.logPausePlayback);
    expect(paused, findsOneWidget);
    expect(speed('1×'), findsOneWidget);

    await tap(tester, 'log.play');
    expect(player.going, isTrue);
    expect(playing, findsOneWidget);
    player.at = 12;
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('0:12'), findsOneWidget, reason: 'the clock goes with it');
    for (final text in ['2×', '8×', '1×', '2×']) {
      await tap(tester, 'log.speed');
      expect(speed(text), findsOneWidget);
    }
    expect(player.speeds, [1, 2, 8, 1, 2]);

    // Paused, another speed is for when it plays again.
    await tap(tester, 'log.play');
    expect(player.going, isFalse);
    expect(paused, findsOneWidget);
    await tap(tester, 'log.speed');
    expect(speed('8×'), findsOneWidget);
    expect(player.going, isFalse);
    await tap(tester, 'log.play');
    expect(player.going, isTrue);
    expect(player.speeds, [1, 2, 8, 1, 2, 8]);

    // It got to its end.
    player
      ..at = 100
      ..going = false;
    await tester.pump(const Duration(milliseconds: 100));
    expect(paused, findsOneWidget);
  });

  testWidgets('a saved log is taken back from its viewer', (tester) async {
    final core = _Core()..logList = [logEntry('a', saved: true)];
    final container = await show(tester, core, PageKind.logs);
    await watch(tester, container, core.logList.single);
    expect(key('log.saved'), findsOneWidget);
    expect(key('log.note'), findsOneWidget);
    await tap(tester, 'log.more');
    await tap(tester, 'log.unsave');
    expect(core.logList.single.saved, isFalse);
    expect(key('log.saved'), findsNothing);
    expect(key('log.note'), findsNothing);
    expect(key('log.save'), findsOneWidget);
    // There is nothing to take back any more.
    await tap(tester, 'log.more');
    expect(key('log.delete'), findsOneWidget);
    expect(key('log.unsave'), findsNothing);
  });

  testWidgets('and from its row, or it says why not', (tester) async {
    final core = _Core()
      ..unsaveFails = true
      ..logList = [logEntry('a', saved: true), logEntry('b', saved: true)];
    await show(tester, core, PageKind.logs);
    await tap(tester, 'logs.filter.saved');
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.unsave');
    expect(find.text(l.saveFailed(l.errStorage)), findsOneWidget);
    expect(key('logs.row.a'), findsOneWidget);

    core.unsaveFails = false;
    await tap(tester, 'logs.more.a');
    await tap(tester, 'logs.menu.unsave');
    await tester.pumpAndSettle();
    expect(key('logs.row.a'), findsNothing, reason: 'it is not a saved one');
    expect(key('logs.row.b'), findsOneWidget);
  });

  group('a saved log that the limits would delete', () {
    _Core past() => _Core()
      ..prunes = true
      ..limits = LogsConfig(
        recordLocal: false,
        keepDays: 30,
        maxBytes: BigInt.one,
      )
      ..logList = [logEntry('a', saved: true), logEntry('b', saved: true)];

    testWidgets('asks before it is taken back from its viewer, which goes '
        'with it', (tester) async {
      final core = past();
      final container = await show(tester, core, PageKind.logs);
      await watch(tester, container, core.logList.first);
      await tap(tester, 'log.more');
      await tap(tester, 'log.unsave');
      expect(find.text(l.logUnsaveDeletesBody), findsOneWidget);
      await tester.tap(find.text(l.cancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(core.logList, hasLength(2));
      expect(key('log.saved'), findsOneWidget);

      await tap(tester, 'log.more');
      await tap(tester, 'log.unsave');
      await tap(tester, 'log.unsave.confirm');
      expect(core.logList.single.id, 'b');
      expect(viewerOpen(container), isFalse);
      expect(find.text(l.logUnsaveDeleted), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('asks from its row too', (tester) async {
      final core = past();
      await show(tester, core, PageKind.logs);
      await tap(tester, 'logs.more.a');
      await tap(tester, 'logs.menu.unsave');
      expect(core.logList, hasLength(2));
      await tap(tester, 'log.unsave.confirm');
      await tester.pumpAndSettle();
      expect(key('logs.row.a'), findsNothing);
      expect(key('logs.row.b'), findsOneWidget);
    });

    testWidgets('is said to be gone if nobody could tell before', (
      tester,
    ) async {
      final core = _Core()
        ..prunes = true
        ..logList = [logEntry('a', saved: true)];
      final container = await show(tester, core, PageKind.logs);
      await watch(tester, container, core.logList.single);
      await tap(tester, 'log.more');
      await tap(tester, 'log.unsave');
      expect(viewerOpen(container), isFalse);
      expect(find.text(l.logUnsaveDeleted), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });

  test('what the limits delete once it is not saved, as the core does', () {
    final now = DateTime(2026, 6, 30);
    LogEntry log(
      String id,
      int daysAgo, {
      bool saved = false,
      LogEnd end = LogEnd.closed,
    }) {
      final at = now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch;
      return LogEntry(
        id: id,
        place: LogPlace.local,
        label: '',
        address: '',
        startedMs: at,
        endedMs: end == LogEnd.open ? null : at,
        end: end,
        tmux: false,
        recorded: true,
        bytes: BigInt.from(100),
        commands: 0,
        saved: saved,
        note: '',
      );
    }

    bool goes(LogEntry e, List<LogEntry> others, {int days = 0, int max = 0}) =>
        expiresUnsaved(
          e,
          [e, ...others],
          LogsConfig(
            recordLocal: false,
            keepDays: days,
            maxBytes: BigInt.from(max),
          ),
          now: now,
        );

    final kept = log('k', 40, saved: true);
    expect(goes(kept, const []), isFalse, reason: 'there are no limits');
    expect(goes(kept, const [], days: 30), isTrue);
    expect(goes(kept, const [], days: 50), isFalse);
    // It is the oldest of those that do not fit.
    expect(goes(kept, [log('n', 1)], max: 100), isTrue);
    expect(goes(kept, [log('n', 1)], max: 200), isFalse);
    // An older one goes before it, unless it is saved.
    expect(goes(kept, [log('o', 50)], max: 100), isFalse);
    expect(goes(kept, [log('o', 50, saved: true)], max: 100), isTrue);
    final live = log('l', 40, saved: true, end: LogEnd.open);
    expect(goes(live, const [], days: 30, max: 1), isFalse);
  });

  testWidgets('a recording in full screen opens before its goodbye', (
    tester,
  ) async {
    final core = LockCore()
      ..full = true
      ..logList = [logEntry('a', commands: 0, fullScreen: true)];
    final container = await show(tester, core, PageKind.logs);
    final v = await watch(tester, container, core.logList.single);
    expect(v.position, 97);
  });

  testWidgets('with large text, the preview takes its buttons', (tester) async {
    final core = LockCore()..logList = [logEntry('a')];
    await show(tester, core, PageKind.logs, text: 1);
    expect(key('logs.open'), findsOneWidget);
    expect(key('logs.connect'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RG-122: a local session has the mark of this computer', (
    tester,
  ) async {
    final core = LockCore()..logList = [logEntry('a', place: LogPlace.local)];
    await show(tester, core, PageKind.logs);
    final badge = tester.widget<SystemBadge>(
      find.descendant(
        of: key('logs.row.a'),
        matching: find.byType(SystemBadge),
      ),
    );
    expect(badge.code, Device.system);
  });

  group('DS-153: what is saved, and how much there is', () {
    for (final (name, size) in [
      ('a wide window', const Size(1400, 900)),
      ('a narrow one', const Size(600, 900)),
    ]) {
      testWidgets('a saved log says so, and its note is edited below, in '
          '$name', (tester) async {
        final core = LockCore()..logList = [logEntry('a', saved: true)];
        final container = await show(tester, core, PageKind.logs);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await watch(tester, container, core.logList.single);
        expect(key('log.saved'), findsOneWidget);
        expect(key('log.save'), findsNothing);
        expect(
          find.descendant(
            of: key('log.saved'),
            matching: find.bySubtype<InkResponse>(),
          ),
          findsNothing,
          reason: 'it is not a button',
        );
        await tap(tester, 'log.note.edit');
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'el arreglo');
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(l.save),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(core.logList.single.note, 'el arreglo');
        expect(tester.takeException(), isNull);
      });
    }

    String summary(WidgetTester tester) =>
        tester.widget<Text>(key('logs.summary')).data!;

    testWidgets('the header is one line, with its button at the end', (
      tester,
    ) async {
      final core = LockCore()..logList = [logEntry('a')];
      final container = await show(tester, core, PageKind.logs);
      expect(summary(tester), startsWith('1 registro · '));
      expect(summary(tester), endsWith(' · se guardan 30 días'));
      final title = tester.getRect(find.text(l.logs).last);
      final words = tester.getRect(key('logs.summary'));
      final button = tester.getRect(key('logs.settings'));
      final page = tester.getRect(find.byType(LogsPage));
      expect(words.center.dy, closeTo(title.center.dy, title.height / 2));
      expect(words.right, lessThan(button.left));
      expect(page.right - button.right, lessThan(40), reason: 'at the end');
      // Those that a filter hides are still there, and still take room.
      core.logList = [logEntry('a', saved: true), logEntry('b', label: 'db-1')];
      container.read(logsProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(summary(tester), startsWith('2 registros · '));
      await tap(tester, 'logs.filter.saved');
      expect(key('logs.row.b'), findsNothing);
      expect(summary(tester), startsWith('2 registros · '));
    });

    for (final (size, text) in [
      (const Size(700, 900), 0.5),
      (const Size(1400, 900), 1.5),
    ]) {
      testWidgets('it fits ${size.width.round()} px, text at $text', (
        tester,
      ) async {
        final core = LockCore()..logList = [logEntry('a')];
        await show(tester, core, PageKind.logs, text: text);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final page = tester.getRect(find.byType(LogsPage));
        for (final name in ['logs.summary', 'logs.settings']) {
          final box = tester.getRect(key(name));
          expect(box.left, greaterThanOrEqualTo(page.left));
          expect(box.right, lessThanOrEqualTo(page.right));
        }
      });
    }

    testWidgets('it says only the limits that there are', (tester) async {
      final core = LockCore()..logList = [logEntry('a')];
      core.limits = LogsConfig(
        recordLocal: false,
        keepDays: 0,
        maxBytes: BigInt.zero,
      );
      await show(tester, core, PageKind.logs);
      expect(summary(tester), '1 registro · ${formatSize(l, 2048)}');
    });
  });

  test('RG-122: the code of this computer', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final (platform, code) in [
      (TargetPlatform.macOS, 'mac'),
      (TargetPlatform.windows, 'win'),
      (TargetPlatform.linux, 'lnx'),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(Device.system, code);
    }
  });

  test('RG-123: the name of an exported file keeps its letters', () {
    String name(String label) =>
        exportName(l, logEntry('a', label: label), 'cast');
    expect(name('Producción Málaga'), startsWith('Producción-Málaga 20'));
    expect(name('Продакшн'), startsWith('Продакшн 20'));
    expect(name('root@[::1]:22'), startsWith('root@[-1]-22 20'));
    expect(name(r'a/b\c<d>|e'), startsWith('a-b-c-d-e 20'));
    for (final empty in ['..', '/', '-']) {
      expect(name(empty), startsWith('${l.logTab} 20'));
    }
    expect(name('x'), endsWith('.cast'));
  });
}
