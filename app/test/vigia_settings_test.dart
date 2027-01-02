import 'package:vaelik/settings/open.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/core/version.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/vaelik_signature.dart';
import 'package:vaelik/ui/vigia.dart';
import 'package:vaelik/ui/vigia_dialog.dart';
import 'package:vaelik/window/sidebar_state.dart';
import 'package:vaelik/window/vigia_sidebar.dart';

import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });
  for (final (size, scale, lang) in [
    (const Size(1280, 800), 1.0, Language.es),
    (const Size(760, 480), 2.0, Language.es),
    (const Size(1024, 680), 1.5, Language.en),
    (const Size(1660, 980), 1.0, Language.en),
  ]) {
    testWidgets('navigate settings on a desktop at $size × $scale / $lang', (
      tester,
    ) async {
      final ref = await vigiaDesktop(
        tester,
        size: size,
        scale: scale,
        language: lang,
      );
      ref.read(tabsProvider.notifier).openPage(PageKind.settings);
      await tester.pumpAndSettle();
      expect(
        Vigia.accountOf(tester.element(find.byType(SettingsPage))),
        isNull,
      );
      expect(vigiaKey('settings.account'), findsNothing);
      for (final section in SettingsSection.values) {
        final menu = vigiaKey('vigia.sections');
        if (tester.any(menu)) {
          await tester.tap(menu);
          await tester.pumpAndSettle();
        }
        final choice = vigiaKey('settings.section.${section.name}');
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(ref.read(settingsSectionProvider), section);
        expect(tester.takeException(), isNull, reason: section.name);
        if (scale == 1 && lang == Language.es ||
            section == SettingsSection.appearance && scale != 2) {
          await captureVigia(
            tester,
            'ajustes-${section.name}-${size.width.toInt()}',
          );
        }
        final body = find.byKey(
          PageStorageKey('settings.body.${section.name}'),
        );
        await tester.drag(body, const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: section.name);
      }
      await tester.tap(vigiaKey('settings.about'));
      await tester.pumpAndSettle();
      expect(vigiaKey('about.report'), findsOneWidget);
      final l = tester.element(vigiaKey('about.report')).l10n;
      final build = l.vigiaBuild(appVersion, packageBuild);
      expect(find.text(build), findsOneWidget);
      expect(find.byType(VaelikSignature), findsOneWidget);
      final capture = scale == 1 && lang == Language.es;
      if (capture) await captureVigia(tester, 'acerca-de');
      Future<void> open(String key) async {
        final target = vigiaKey(key);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Finder inTopDialog(Finder child) =>
          find.descendant(of: find.byType(VigiaDialog).last, matching: child);
      await open('about.news');
      expect(inTopDialog(find.text(build)), findsOneWidget);
      expect(inTopDialog(find.byType(VaelikSignature)), findsOneWidget);
      expect(find.text(l.vigiaNewsTitle), findsOneWidget);
      expect(find.text(l.newsNameTitle), findsNothing);
      expect(
        find.descendant(
          of: vigiaKey('news.start'),
          matching: find.text(l.close),
        ),
        findsOneWidget,
      );
      expect(vigiaKey('news.all'), findsOneWidget);
      if (capture) await captureVigia(tester, 'novedades');
      await open('news.all');
      expect(find.text(l.newsNameTitle), findsOneWidget);
      expect(vigiaKey('news.all'), findsNothing);
      await open('news.start');
      expect(vigiaKey('about.report'), findsOneWidget);
      await open('about.report');
      expect(vigiaKey('report.copy'), findsOneWidget);
      expect(
        tester
            .widget<SelectableText>(inTopDialog(find.byType(SelectableText)))
            .data,
        contains(build),
      );
      if (capture) await captureVigia(tester, 'diagnostico');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await finishVigia(tester, ref);
    });
  }

  testWidgets(
    'sidebar preference matches the live edge, including an explicit 272 px',
    (tester) async {
      final ref = await vigiaDesktop(tester, size: const Size(1280, 1080));
      ref.read(tabsProvider.notifier).openPage(PageKind.settings);
      await tester.pumpAndSettle();

      double width() => tester.getSize(find.byType(VigiaSidebar)).width;
      expect(width(), 224);
      expect(find.text('224 px'), findsOneWidget);
      await tester.tap(vigiaKey('settings.sidebarWider'));
      await tester.pumpAndSettle();
      expect(width(), 244);
      expect(ref.read(settingsProvider).sidebarWidth, 244);

      final sidebar = ref.read(sidebarProvider.notifier);
      sidebar.drag(272);
      await tester.pump();
      expect(width(), 272);
      sidebar.endDrag();
      await tester.pumpAndSettle();
      expect(width(), 272);
      final saved = Settings.fromJson(ref.read(settingsProvider).toJson());
      expect(saved.automaticSidebarWidth, isFalse);
      expect(saved.sidebarWidth, 272);
      expect(find.text('272 px'), findsOneWidget);

      await tester.tap(vigiaKey('settings.sidebarWidthReset'));
      await tester.pumpAndSettle();
      expect(width(), 224);
      expect(ref.read(settingsProvider).automaticSidebarWidth, isTrue);
      tester.view.physicalSize = const Size(1440, 1080);
      await tester.pumpAndSettle();
      expect(width(), 252);

      sidebar.resizeBy(200);
      await tester.pumpAndSettle();
      expect(width(), 420);
      tester.view.physicalSize = const Size(760, 1080);
      await tester.pumpAndSettle();
      expect(width(), 310);
      final plus = vigiaKey('settings.sidebarWider');
      await tester.ensureVisible(plus);
      expect(tester.widget<IconButton>(plus).onPressed, isNull);
      tester.view.physicalSize = const Size(1280, 1080);
      await tester.pumpAndSettle();
      expect(width(), 420);
      await finishVigia(tester, ref);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('preview scrolls away on a short desktop at $scale', (
      tester,
    ) async {
      final ref = await vigiaDesktop(
        tester,
        size: const Size(920, 390),
        scale: scale,
      );
      ref.read(tabsProvider.notifier).openPage(PageKind.settings);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.sections'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('settings.section.appearance'));
      await tester.pumpAndSettle();
      final slot = vigiaKey('theme.slot.light');
      final hint = find.text(tester.element(slot).l10n.previewLive);
      expect(hint, findsOneWidget);
      await tester.ensureVisible(slot);
      await tester.pumpAndSettle();
      expect(hint.hitTestable(), findsNothing);
      expect(slot.hitTestable(), findsOneWidget);
      await tester.tap(slot);
      await tester.pumpAndSettle();
      await captureVigia(tester, 'apariencia-baja-${scale.toInt()}');
      await finishVigia(tester, ref);
    });
  }
}
