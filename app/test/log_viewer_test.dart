// A long recording in its viewer: jumping about in it, playing it, and its
// list of commands.

import 'dart:async';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/find_bar.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'measure.dart';

/// [n] commands, one every quarter of a second.
List<LogMarker> _commands(int n) => [
  for (var i = 0; i < n; i++)
    LogMarker(at: i / 4, kind: LogMarkerKind.command, command: 'echo $i'),
];

/// The user saves a file where it is always saved.
class _Save extends FileSelectorPlatform {
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => const FileSaveLocation('/tmp/log.txt');
}

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  final l = AppLocalizationsEs();
  Finder key(String name) => find.byKey(ValueKey(name));

  late ProviderContainer container;

  /// The app, with two recordings.
  Future<LockCore> start(
    WidgetTester tester, {
    int commands = 0,
    List<LogMarker>? marks,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is twice as wide as a real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final core = LockCore()
      ..marks = marks ?? _commands(commands)
      ..logList = [
        for (final id in ['a', 'b'])
          logEntry(id, commands: commands, fullScreen: false),
      ];
    container = await pumpApp(tester, core, seenNews: newsVersion);
    return core;
  }

  /// The viewer of a recording with these commands, open at its end. Its
  /// terminal blinks: nothing settles.
  Future<(LogViewer, FakePlayer)> watch(
    WidgetTester tester, {
    int commands = 0,
    List<LogMarker>? marks,
  }) async {
    final core = await start(tester, commands: commands, marks: marks);
    await container.read(logViewerProvider.notifier).open(core.logList.first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    return (container.read(logViewerProvider)!, core.players.single);
  }

  /// Drags along the timeline, in [n] moves, while a jump takes its time.
  Future<void> drag(WidgetTester tester, int n) async {
    final track = tester.getRect(key('log.timeline'));
    final finger = await tester.startGesture(
      track.centerLeft + const Offset(5, 0),
    );
    // Past what a finger may move and still be a tap.
    await finger.moveBy(const Offset(30, 0));
    for (var i = 0; i < n; i++) {
      await finger.moveBy(const Offset(5, 0));
      await tester.pump(const Duration(milliseconds: 1));
    }
    await finger.up();
    await tester.pump();
  }

  testWidgets('the find bar keeps to the recording in a narrow window', (
    tester,
  ) async {
    final (viewer, _) = await watch(tester, commands: 3);
    tester.view.physicalSize = const Size(900, 900);
    viewer.terminal.openFind();
    await tester.pump();
    await tester.pump();
    final commands = tester.getRect(find.byType(CustomScrollView));
    final bar = tester.getRect(find.byType(FindBar));
    expect(bar.left, greaterThan(commands.right));
    expect(bar.right, lessThan(900));
    expect(tester.takeException(), isNull);
  });

  testWidgets('RG-114: dragging along the timeline', (tester) async {
    final (viewer, player) = await watch(tester);
    final slow = player.seeking = Completer();
    player.seeks.clear();
    await drag(tester, 50);
    // It shows where it goes, without waiting to be there.
    final to = viewer.position;
    expect(to, greaterThan(20));
    slow.complete();
    await tester.pump();
    // The one it was at, and the last one asked for.
    measured('RG-114', 'jumps in a drag of 50 moves', player.seeks.length);
    expect(player.seeks, hasLength(2));
    expect((player.at, viewer.position), (to, to));
  });

  testWidgets('RG-114: jumping while it plays', (tester) async {
    final (viewer, player) = await watch(tester);
    viewer.togglePlay();
    var slow = player.seeking = Completer();
    unawaited(viewer.seek(10));
    await tester.pump();
    player.asked = 0;
    await tester.pump(const Duration(seconds: 1));
    final asked = player.asked;
    measured('RG-114', 'questions to a player that is jumping, in 1 s', asked);
    expect(asked, 0);
    expect((player.going, viewer.playing), (false, true));
    slow.complete();
    await tester.pump();
    final wrong = player.going != viewer.playing;
    measured('RG-114', 'wrong play buttons after a jump', wrong ? 1 : 0);
    expect(wrong, isFalse);
    // Its clock goes on, and stops with it.
    player.at = 11;
    await tester.pump(const Duration(milliseconds: 100));
    expect(viewer.position, 11);
    player
      ..at = 100
      ..going = false;
    await tester.pump(const Duration(milliseconds: 100));
    expect((viewer.position, viewer.playing), (100, false));

    // Told to play and to stop on the way, it does the last at its end.
    slow = player.seeking = Completer();
    unawaited(viewer.seek(20));
    viewer
      ..togglePlay()
      ..nextSpeed();
    await tester.pump();
    expect((player.going, viewer.playing), (false, true));
    viewer.togglePlay();
    slow.complete();
    await tester.pump();
    expect((player.going, viewer.playing), (false, false));
    expect(viewer.position, 20);
  });

  testWidgets('RG-114: closing the tab in the middle of a jump', (
    tester,
  ) async {
    final (viewer, player) = await watch(tester, commands: 4);
    final slow = player.seeking = Completer();
    unawaited(viewer.jumpTo(1));
    unawaited(viewer.seek(30));
    await tester.pump();
    final tabs = container.read(tabsProvider.notifier);
    tabs.close(container.read(tabsProvider).active);
    await tester.pump();
    await tester.pump();
    // It is not waited for: the player gives up.
    expect((player.closed, player.disposed), (true, true));
    final before = player.seeks.length;
    slow.complete();
    await tester.pump();
    expect(player.seeks, hasLength(before));
    expect(tester.takeException(), isNull);
  });

  group('RG-111', () {
    bool tab() => container
        .read(tabsProvider)
        .tabs
        .any((t) => t is PageTab && t.page == PageKind.log);

    testWidgets('one that takes a while to open says so in its tab', (
      tester,
    ) async {
      final core = await start(tester);
      final viewers = container.read(logViewerProvider.notifier);
      var opening = core.opening = Completer();
      var asked = viewers.open(core.logList.first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tab(), isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tab(), isTrue);
      expect(key('log.opening'), findsOneWidget);
      expect(find.text(l.logOpening), findsOneWidget);
      opening.complete();
      await asked;
      await tester.pump(const Duration(milliseconds: 100));
      expect(key('log.opening'), findsNothing);
      expect(key('log.timeline'), findsOneWidget);

      // Another one, with its tab closed before it opens: it stays closed.
      opening = core.opening = Completer();
      asked = viewers.open(core.logList.last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(key('log.opening'), findsOneWidget);
      container
          .read(tabsProvider.notifier)
          .close(container.read(tabsProvider).active);
      opening.complete();
      await asked;
      await tester.pump();
      await tester.pump();
      expect(tab(), isFalse);
      expect(container.read(logViewerProvider), isNull);
      expect(core.players.every((p) => p.closed && p.disposed), isTrue);
    });

    testWidgets('its tab comes to the front only once', (tester) async {
      final core = await start(tester);
      final tabs = container.read(tabsProvider.notifier);
      PageKind? front() => switch (container.read(tabsProvider)) {
        TabsState(:final tabs, :final active) when active >= 0 =>
          switch (tabs[active]) {
            PageTab(:final page) => page,
            _ => null,
          },
        _ => null,
      };
      final opening = core.opening = Completer();
      final asked = container
          .read(logViewerProvider.notifier)
          .open(core.logList.first);
      await tester.pump(const Duration(milliseconds: 500));
      expect(front(), PageKind.log);
      // The user goes on with something else while it is read.
      tabs.openPage(PageKind.hosts);
      await tester.pump();
      opening.complete();
      await asked;
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(logViewerProvider)!.entry.id, 'a');
      expect(front(), PageKind.hosts);

      // One that opens at once is shown, its tab there or not.
      core.opening = null;
      await container.read(logViewerProvider.notifier).open(core.logList.last);
      await tester.pump(const Duration(milliseconds: 100));
      expect(front(), PageKind.log);
    });

    testWidgets('if it cannot be opened, its tab does not stay', (
      tester,
    ) async {
      final core = await start(tester);
      final opening = core.opening = Completer();
      final asked = expectLater(
        container.read(logViewerProvider.notifier).open(core.logList.first),
        throwsStateError,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tab(), isTrue);
      opening.completeError(StateError('damaged'));
      await asked;
      await tester.pump();
      expect(tab(), isFalse);
    });

    testWidgets('of two asked for, the last one is shown', (tester) async {
      final core = await start(tester);
      final viewers = container.read(logViewerProvider.notifier);
      final slow = core.opening = Completer();
      final first = viewers.open(core.logList.first);
      core.opening = null;
      await viewers.open(core.logList.last);
      slow.complete();
      await first;
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(logViewerProvider)!.entry.id, 'b');
      expect(core.players, hasLength(2));
      expect([for (final p in core.players) p.closed], [false, true]);
    });

    testWidgets('one being opened as the vault locks opens after it', (
      tester,
    ) async {
      final core = await start(tester);
      core.opening = Completer();
      unawaited(
        container
            .read(logViewerProvider.notifier)
            .open(core.logList.first, at: 42),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final before = core.opening!;
      core.opening = null;
      core.phase(VaultPhase.locked);
      await tester.pump();
      before.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(logViewerProvider), isNull);
      core.phase(VaultPhase.unlocked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(logViewerProvider)!.position, 42);
      expect(tester.takeException(), isNull);
    });

    testWidgets('text too long to copy is offered as a file', (tester) async {
      final was = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _Save();
      addTearDown(() => FileSelectorPlatform.instance = was);
      final copied = <String?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String?);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      Future<void> tap(String name) async {
        await tester.tap(key(name));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      final (_, player) = await watch(tester, commands: 3);
      expect(player.marks, hasLength(3));
      final core = container.read(vaelikProvider) as LockCore;
      await tap('log.export');
      await tap('log.copy.text');
      expect(copied, ['uptime']);
      expect(find.text(l.logCopied), findsOneWidget);

      core.text = null;
      await tap('log.export');
      await tap('log.copy.text');
      expect(find.text(l.logCopyLongText), findsOneWidget);
      await tap('log.copy.export');
      await tap('log.export');
      await tap('log.copy.command');
      expect(find.text(l.logCopyLongCommand), findsOneWidget);
      await tap('log.copy.export');
      expect(core.exported, [
        'a text /tmp/log.txt',
        'a command 2 /tmp/log.txt',
      ]);
      // Not to do it does nothing.
      await tap('log.export');
      await tap('log.copy.text');
      await tester.tap(find.text(l.cancel));
      await tester.pump(const Duration(milliseconds: 500));
      expect(core.exported, hasLength(2));
      expect(copied, hasLength(1));
    });
  });

  group('RG-120', () {
    /// The numbers of the commands there is a row for, on the screen or
    /// near it.
    List<int> rows() => [
      for (var i = 0; i < 400; i++)
        if (key('log.command.$i').evaluate().isNotEmpty) i,
    ];
    bool inView(WidgetTester tester, int i) {
      final row = key('log.command.$i');
      if (row.evaluate().isEmpty) return false;
      final list = tester.getRect(find.byType(CustomScrollView));
      final at = tester.getRect(row);
      return at.top >= list.top && at.bottom <= list.bottom;
    }

    testWidgets('the list of 400 commands goes along', (tester) async {
      final (viewer, player) = await watch(tester, commands: 400);
      expect(viewer.currentCommand, 399);
      measured(
        'RG-120',
        'commands below the list to the one shown',
        399 - rows().last,
      );
      expect(inView(tester, 399), isTrue);
      expect(rows().length, lessThan(60));

      // Playing, in the middle of one of them.
      Future<void> goOn(double at) async {
        player.at = at;
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(OwMotion.slow);
      }

      viewer.togglePlay();
      await goOn(50.1);
      expect(viewer.currentCommand, 200);
      expect(inView(tester, 200), isTrue);
      final builds = countBuilds(under: CustomScrollView);
      for (var i = 1; i <= 10; i++) {
        player.at = 50.1 + i / 100;
        await tester.pump(const Duration(milliseconds: 100));
      }
      final built = builds['InkWell'] ?? 0;
      measured('RG-120', 'rows built in 1 s of one command', built);
      expect(built, 0);
      expect(viewer.position, closeTo(50.2, 1e-6));

      // The user looks at what came before: it is not taken from them.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 3000));
      await goOn(60.1);
      expect(viewer.currentCommand, 240);
      expect(inView(tester, 240), isFalse);
      // Unless they jump.
      unawaited(viewer.jumpTo(100));
      await tester.pump();
      await tester.pump(OwMotion.slow);
      expect(inView(tester, 100), isTrue);
      // After a while it goes along again.
      await tester.pump(const Duration(seconds: 4));
      await goOn(75.1);
      expect(viewer.currentCommand, 300);
      expect(inView(tester, 300), isTrue);
      viewer.togglePlay();
    });

    testWidgets('an arrow held down goes on past what is on the screen', (
      tester,
    ) async {
      final (viewer, _) = await watch(tester, commands: 400);
      Focus.of(tester.element(find.text('echo 399'))).requestFocus();
      await tester.pump();
      for (var i = 0; i < 60; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        // One frame for each: an animation that starts now has not moved.
        await tester.pump(OwMotion.slow);
        expect(inView(tester, viewer.currentCommand! + 1), isTrue);
      }
      await tester.pump(OwMotion.slow);
      expect(viewer.currentCommand, 339);
      expect(inView(tester, 339), isTrue);
    });

    testWidgets('a row reached with the keyboard keeps its place', (
      tester,
    ) async {
      final (viewer, player) = await watch(tester, commands: 400);
      FocusNode row(int i) => Focus.of(tester.element(find.text('echo $i')));
      int? keyboard() =>
          rows().where((i) => row(i).hasPrimaryFocus).firstOrNull;
      Future<void> goOn(double at) async {
        player.at = at;
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(OwMotion.slow);
      }

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }

      viewer.togglePlay();
      await goOn(50.1);
      expect(inView(tester, 200), isTrue);
      row(205).requestFocus();
      await tester.pump();
      await press(LogicalKeyboardKey.tab);
      expect(keyboard(), 206);
      await goOn(60.1);
      expect(viewer.currentCommand, 240);
      expect((keyboard(), inView(tester, 240)), (206, false));

      // A jump is gone to, and gone along with from there.
      await press(LogicalKeyboardKey.arrowDown);
      await tester.pump(OwMotion.slow);
      expect(viewer.currentCommand, 241);
      expect(inView(tester, 241), isTrue);
      await goOn(70.1);
      expect(viewer.currentCommand, 280);
      expect(inView(tester, 280), isTrue);

      // So is pressing a row, though it keeps the keyboard.
      row(283).requestFocus();
      await tester.pump();
      await press(LogicalKeyboardKey.enter);
      await tester.pump(OwMotion.slow);
      expect((viewer.currentCommand, keyboard()), (283, 283));
      await goOn(82.6);
      expect(viewer.currentCommand, 330);
      expect(inView(tester, 330), isTrue);

      // The list waits at a row until the keyboard leaves it.
      row(333).requestFocus();
      await tester.pump();
      await goOn(92.6);
      expect(viewer.currentCommand, 370);
      expect((keyboard(), inView(tester, 370)), (333, false));
      row(333).unfocus();
      await tester.pump();
      await goOn(97.6);
      expect(viewer.currentCommand, 390);
      expect(inView(tester, 390), isTrue);
      viewer.togglePlay();
    });

    testWidgets('the cuts and the pauses keep their place among them', (
      tester,
    ) async {
      final (viewer, _) = await watch(
        tester,
        marks: [
          for (final m in _commands(400)) ...[
            m,
            for (final kind in [
              LogMarkerKind.lost,
              LogMarkerKind.pause,
              LogMarkerKind.resume,
              LogMarkerKind.omitted,
            ])
              LogMarker(at: m.at, kind: kind, command: ''),
          ],
        ],
      );
      expect(inView(tester, 399), isTrue);
      for (final i in [0, 123, 398]) {
        await viewer.jumpTo(i);
        await tester.pump();
        await tester.pump(OwMotion.slow);
        expect(inView(tester, i), isTrue);
      }
      expect(find.textContaining(l.logMarkPause), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
