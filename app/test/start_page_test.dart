// The start page in the windows it is really seen in.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/src/rust/frb_generated.dart';

import 'lock_fakes.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  for (final shortcuts in [ShortcutProfile.mac, ShortcutProfile.pc]) {
    // A PC's, «Ctrl+Mayús+T», take far more than a Mac's «⌘T»: on Windows
    // and Linux the line ran off a small window with big text. The font of
    // the tests is about as wide as the real one at twice its size.
    testWidgets('its shortcuts fit in a small window, ${shortcuts.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpApp(tester, LockCore(), shortcuts: shortcuts);
      expect(tester.takeException(), isNull);
      final all = find.byKey(const ValueKey('start.shortcuts'));
      expect(all, findsOneWidget);
      expect(tester.getRect(all).right, lessThanOrEqualTo(800));
    });
  }
}
