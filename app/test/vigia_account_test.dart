import 'package:vaelik/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import '../tool/vigia_account_preview.dart';
import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final (size, scale, language) in [
    (const Size(1280, 800), 1.0, Language.es),
    (const Size(760, 480), 2.0, Language.en),
  ]) {
    testWidgets('isolated account review in Settings at $size × $scale', (
      tester,
    ) async {
      final core = VigiaCore();
      final ref = await vigiaDesktop(
        tester,
        size: size,
        scale: scale,
        language: language,
        data: core,
        accountPreview: accountPreview,
      );
      ref.read(tabsProvider.notifier).openPage(PageKind.settings);
      await tester.pumpAndSettle();
      final settings = ref.read(settingsProvider);
      final security = core.security;

      Future<void> press(String id) async {
        final target = vigiaKey(
          id == 'open' ? 'settings.account' : 'account.$id',
        );
        expect(target, findsOneWidget, reason: id);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: id);
        if (tester.any(find.byType(Dialog))) {
          expect(
            find.descendant(
              of: find.byType(Dialog),
              matching: find.byType(EditableText),
            ),
            findsNothing,
          );
        }
      }

      Future<void> view(String step) async {
        expect(vigiaKey('account.view.$step'), findsOneWidget);
        if (scale == 1) await captureVigia(tester, 'cuenta-$step');
      }

      await press('open');
      await view('local');
      await press('local');
      expect(find.byType(Dialog), findsNothing);
      await press('open');
      await press('create');
      await view('register');
      await press('register');
      await view('verify');
      await press('change');
      await press('register');
      await press('verify');
      await view('devices');
      expect(vigiaKey('account.sync'), findsNothing);
      await press('enroll');
      await view('authorize');
      await press('deny');
      expect(vigiaKey('account.sync'), findsNothing);
      await press('enroll');
      await press('approve');
      await press('sync');
      await view('plan');
      await press('activate');
      await view('syncing');
      await press('toggle');
      await view('paused');
      await press('toggle');
      await press('devices');
      await press('unlink');
      await view('unlink');
      await press('cancel');
      await press('unlink');
      await press('remove');
      expect(vigiaKey('account.sync'), findsNothing);
      await press('logout');
      await press('login');
      await view('signIn');
      await press('recover');
      await view('recover');
      await press('link');
      await view('reset');
      await press('reset');
      await press('access');
      expect(vigiaKey('account.enroll'), findsOneWidget);
      expect(vigiaKey('account.sync'), findsNothing);
      await press('close');
      await press('open');
      expect(vigiaKey('account.view.local'), findsOneWidget);
      await press('close');
      expect(ref.read(settingsProvider), same(settings));
      expect(core.security, same(security));
      expect(ref.read(tabsProvider).tabs, hasLength(1));
      await finishVigia(tester, ref);
    });
  }
}
