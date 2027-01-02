import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/vigia_art.dart';

import 'a11y.dart';
import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final entry in OwThemes.all.values) {
    final family = OwThemes.familyOf(entry);
    final light = entry.colors.brightness == Brightness.light;
    testWidgets(
      'accessible surfaces in ${entry.id}, including split theme families',
      (tester) async {
        final ref = await vigiaDesktop(tester, connected: true);
        ref
            .read(settingsProvider.notifier)
            .update(
              (s) => s.copyWith(
                theme: light ? ThemeChoice.light : ThemeChoice.dark,
                lightTheme: light ? family.id : null,
                darkTheme: light ? null : family.id,
                motion: MotionChoice.reduce,
              ),
            );
        final tabs = ref.read(tabsProvider.notifier);
        final semantics = tester.ensureSemantics();
        final results = <String>[];
        Future<void> check(String screen) async {
          await tester.pumpAndSettle();
          final anchor = tester.element(vigiaKey('vigia.nav.start'));
          expect(anchor.ow.id, entry.id);
          expect(MediaQuery.disableAnimationsOf(anchor), isTrue);
          if (family.id == 'papel' || family.id == 'contraste' && !light) {
            await captureVigia(tester, '$screen-${entry.id}');
          } else {
            results.addAll(
              await a11yProblems(tester, look: entry.id, screen: screen),
            );
          }
        }

        try {
          await check('inicio');
          tabs.openPage(PageKind.hosts);
          await check('hosts');
          await tester.tap(vigiaKey('hosts.view.cards'));
          await check('tarjetas');
          await tester.tap(vigiaKey('hosts.view.list'));
          await tester.pumpAndSettle();
          tabs.select(0);
          await check('terminal');
          expect(results, isEmpty);
        } finally {
          semantics.dispose();
          await finishVigia(tester, ref);
        }
      },
    );
  }

  testWidgets(
    'watch portrait blinks once on hover, respects reduced motion and goes idle',
    (tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<void> draw({
        bool reduce = false,
        VigiaPose pose = VigiaPose.watch,
      }) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: Center(child: VigiaPortrait(pose: pose, height: 140)),
          ),
        );
      }

      await draw();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      await mouse.moveTo(tester.getCenter(find.byType(VigiaPortrait)));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 5));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await mouse.moveTo(Offset.zero);
      await draw(reduce: true);
      await mouse.moveTo(tester.getCenter(find.byType(VigiaPortrait)));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      await mouse.moveTo(Offset.zero);
      await draw(pose: VigiaPose.asleep);
      await mouse.moveTo(tester.getCenter(find.byType(VigiaPortrait)));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
