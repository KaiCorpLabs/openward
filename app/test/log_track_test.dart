// The timeline of a recording: how much of it was played.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/welcome/whats_new.dart';

import 'lock_fakes.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  testWidgets('what was played is thicker than the rest, and not only of '
      'another color', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is twice as wide as a real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final core = LockCore()
      ..logList = [logEntry('a', commands: 0, fullScreen: false)];
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    await container.read(logViewerProvider.notifier).open(core.logList.first);
    // Its terminal blinks: nothing settles.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final timeline = find.byKey(const ValueKey('log.timeline'));
    final c = tester.element(timeline).ow.colors;
    expect(
      find.descendant(of: timeline, matching: find.byType(CustomPaint)),
      paints
        ..line(color: c.control, strokeWidth: 2)
        ..line(color: c.primary, strokeWidth: 4),
    );
  });
}
