// A long recording in its viewer: jumping about in it, playing it, and its
// list of commands.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/logs/log_viewer.dart';
import 'package:openward/src/rust/api/logs.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'measure.dart';

/// [n] commands, one every quarter of a second.
List<LogMarker> _commands(int n) => [
  for (var i = 0; i < n; i++)
    LogMarker(at: i / 4, kind: LogMarkerKind.command, command: 'echo $i'),
];

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  Finder key(String name) => find.byKey(ValueKey(name));

  /// The viewer of a recording with these commands, open at its end. Its
  /// terminal blinks: nothing settles.
  Future<(LogViewer, FakePlayer)> watch(
    WidgetTester tester, {
    int commands = 0,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is twice as wide as a real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final core = LockCore()
      ..marks = _commands(commands)
      ..logList = [logEntry('a', commands: commands)];
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    await container.read(logViewerProvider.notifier).open(core.logList.single);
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

  testWidgets('RG-114: dragging along the timeline', (tester) async {
    final (_, player) = await watch(tester);
    final slow = player.seeking = Completer();
    player.seeks.clear();
    await drag(tester, 50);
    slow.complete();
    await tester.pump();
    measured('RG-114', 'jumps in a drag of 50 moves', player.seeks.length);
    expect(player.seeks.length, greaterThan(40));
  });

  testWidgets('RG-114: jumping while it plays', (tester) async {
    final (viewer, player) = await watch(tester);
    viewer.togglePlay();
    final slow = player.seeking = Completer();
    unawaited(viewer.seek(10));
    player.asked = 0;
    await tester.pump(const Duration(seconds: 1));
    final asked = player.asked;
    measured('RG-114', 'questions to a player that is jumping, in 1 s', asked);
    expect(asked, greaterThan(0));
    slow.complete();
    await tester.pump();
    // It plays, and its button says that it does not.
    final wrong = player.going != viewer.playing;
    measured('RG-114', 'wrong play buttons after a jump', wrong ? 1 : 0);
    expect(wrong, isTrue);
  });

  testWidgets('RG-120: the list of 400 commands', (tester) async {
    final (viewer, player) = await watch(tester, commands: 400);
    expect(viewer.currentCommand, 399);
    final last = [
      for (var i = 0; i < 400; i++)
        if (key('log.command.$i').evaluate().isNotEmpty) i,
    ].last;
    measured('RG-120', 'commands below the list to the one shown', 399 - last);
    expect(last, lessThan(399));

    viewer.togglePlay();
    final builds = countBuilds(under: ListView);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final rows = builds['InkWell'] ?? 0;
    measured('RG-120', 'rows built in 1 s of one command', rows);
    expect(rows, greaterThan(100));
    expect(player.going, isTrue);
    viewer.togglePlay();
  });
}
