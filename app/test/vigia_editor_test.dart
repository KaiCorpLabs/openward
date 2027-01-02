import 'package:vaelik/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/vigia_controls.dart';

import 'vigia_fixtures.dart';

class _Api extends VigiaApi {
  @override
  SnippetVariables crateApiSnippetsSnippetVariables({required String script}) =>
      SnippetVariables(
        asked: script.contains('{{name}}') ? ['name'] : [],
        builtins: const [],
      );
}

class _Core extends VigiaCore {
  SnippetSpec? savedSnippet;
  @override
  Future<String> createSnippet({required SnippetSpec spec}) async {
    savedSnippet = spec;
    return 'new';
  }

  @override
  Future<TunnelErrorView?> listenProblem({
    String? listenAddress,
    required int port,
  }) async => null;
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: _Api());
    await loadVigiaFonts();
  });
  Future<void> tap(WidgetTester tester, String name) async {
    final button = vigiaKey(name);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  for (final (scale, size, lang) in [
    (1.0, const Size(1280, 800), Language.es),
    (2.0, const Size(760, 480), Language.es),
    (1.5, const Size(1024, 680), Language.en),
  ]) {
    testWidgets('tunnel paths only narrate complete inputs at $scale', (
      tester,
    ) async {
      final ref = await vigiaDesktop(
        tester,
        data: _Core(),
        scale: scale,
        size: size,
        language: lang,
      );
      ref.read(tabsProvider.notifier).openPage(PageKind.tunnels);
      await tester.pumpAndSettle();
      await tap(tester, 'tunnels.new');
      String sentence() =>
          tester.widget<Text>(vigiaKey('vigia.tunnelSummary')).data!;
      expect(
        sentence(),
        contains(lang == Language.es ? 'Elige un host' : 'Choose a host'),
      );
      expect(sentence(), isNot(contains('localhost:')));
      await captureVigia(tester, 'tunel-nuevo-$scale');
      await tap(tester, 'tunnel.host');
      await tap(tester, 'picker.row.Atlas');
      await tester.enterText(vigiaKey('tunnel.listen'), '15432');
      await tester.enterText(vigiaKey('tunnel.destPort'), '5432');
      await tester.pumpAndSettle();
      expect(
        sentence(),
        allOf(contains('Atlas'), contains('15432'), contains('localhost:5432')),
      );
      await tester.ensureVisible(vigiaKey('vigia.tunnelSummary'));
      await tester.pumpAndSettle();
      await captureVigia(tester, 'tunel-local-$scale');
      await tap(tester, 'vigia.kind.TunnelKind.remote');
      expect(
        sentence(),
        allOf(contains('Atlas'), contains('15432'), contains('localhost:5432')),
      );
      await tap(tester, 'vigia.scope.TunnelScope.network');
      expect(find.textContaining('GatewayPorts'), findsOneWidget);
      await tap(tester, 'vigia.kind.TunnelKind.dynamic_');
      expect(
        sentence(),
        allOf(
          contains('SOCKS5'),
          contains('15432'),
          isNot(contains('localhost:5432')),
        ),
      );
      expect(vigiaKey('tunnel.destPort'), findsNothing);
      await tester.ensureVisible(vigiaKey('vigia.tunnelSummary'));
      await tester.pumpAndSettle();
      await captureVigia(tester, 'tunel-dinamico-$scale');
      await finishVigia(tester, ref);
    });

    testWidgets(
      'a new snippet defaults to review and saving sends nothing at $scale',
      (tester) async {
        final core = _Core();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          connected: true,
          scale: scale,
          size: size,
          language: lang,
        );
        if (scale == 1) {
          ref.read(tabsProvider.notifier).select(0);
          await tester.pumpAndSettle();
          await tap(tester, 'vigia.tools.new');
          expect(find.textContaining('1 destinatario'), findsOneWidget);
          expect(find.textContaining('brisa.example.com:22'), findsWidgets);
        } else {
          ref.read(tabsProvider.notifier).openPage(PageKind.snippets);
          await tester.pumpAndSettle();
          await tap(tester, 'snippets.new');
        }
        expect(
          tester
              .widget<TextField>(vigiaKey('snippet.script'))
              .decoration!
              .hintText,
          'uptime',
        );
        bool selected() =>
            tester.widget<VigiaChoices<bool>>(vigiaKey('snippet.enter')).value;
        expect(selected(), isFalse);
        await captureVigia(tester, 'snippet-nuevo-$scale');
        await tester.enterText(vigiaKey('snippet.label'), 'Test');
        await tester.enterText(vigiaKey('snippet.script'), 'echo {{name}}');
        await tester.pumpAndSettle();
        await tap(tester, 'vigia.enter.true');
        expect(selected(), isTrue);
        await tap(tester, 'vigia.enter.false');
        expect(selected(), isFalse);
        await tester.tap(
          find.text(lang == Language.es ? 'Guardar' : 'Save').last,
        );
        await tester.pumpAndSettle();
        expect(core.savedSnippet?.typeOnly, isTrue);
        expect(core.savedSnippet?.script, 'echo {{name}}');
        expect(core.sessions.single.pastedTexts, isEmpty);
        expect(core.sessions.single.sentTexts, isEmpty);
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets('existing snippets keep both modes', (tester) async {
    final ref = await vigiaDesktop(tester, data: _Core());
    ref.read(tabsProvider.notifier).openPage(PageKind.snippets);
    await tester.pumpAndSettle();
    for (final title in ['Estado del sistema', 'Ver archivos']) {
      final edit = find.descendant(
        of: vigiaKey(title),
        matching: find.byWidgetPredicate(
          (w) => w is VigiaAction && w.icon == Glyph.pencil,
        ),
      );
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(
        tester.widget<VigiaChoices<bool>>(vigiaKey('snippet.enter')).value,
        title == 'Ver archivos',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
    await finishVigia(tester, ref);
  });
}
