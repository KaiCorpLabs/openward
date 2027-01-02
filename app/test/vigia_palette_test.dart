import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/snippets/palette.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  final search = vigiaKey('palette.query');
  Future<void> show(WidgetTester tester) async {
    await tester.tap(vigiaKey('vigia.search'));
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
  }

  Future<void> filter(WidgetTester tester, String query) async {
    await tester.enterText(search, query);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'palette keeps the field fixed and distinguishes a new connection at $scale',
      (tester) async {
        final ref = await vigiaDesktop(
          tester,
          connected: true,
          size: scale == 2 ? const Size(760, 480) : const Size(1280, 800),
          scale: scale,
        );
        ref.read(recentProvider.notifier).add('host:brisa', 'Brisa');
        if (scale == 2) {
          ref
              .read(settingsProvider.notifier)
              .update((s) => s.copyWith(motion: MotionChoice.reduce));
        }
        await tester.pumpAndSettle();
        final original = ref.read(tabsProvider).sessions.single;
        await show(tester);
        final location = tester.getTopLeft(search);
        expect(vigiaKey('palette.tab.Brisa'), findsOneWidget);
        expect(vigiaKey('palette.recent.Brisa'), findsNothing);
        expect(vigiaKey('palette.host.Atlas'), findsNothing);
        expect(vigiaKey('palette.recent.Atlas'), findsOneWidget);
        await captureVigia(tester, 'paleta-inicio-${scale.toInt()}');
        for (final query in ['Norte', '>zzzzzz', '', 'Brisa']) {
          await filter(tester, query);
          final change = tester.getTopLeft(search) - location;
          expect(change.distance, lessThanOrEqualTo(1));
          if (query.startsWith('>')) {
            expect(find.text('Nada coincide.'), findsOneWidget);
            expect(find.text('↩'), findsNothing);
            await choose(tester);
            expect(search, findsOneWidget);
            await captureVigia(tester, 'paleta-vacia-${scale.toInt()}');
          }
        }
        expect(vigiaKey('palette.tab.Brisa'), findsOneWidget);
        expect(vigiaKey('palette.host.Brisa'), findsNothing);
        expect(vigiaKey('vigia.another.Brisa'), findsOneWidget);
        await captureVigia(tester, 'paleta-volver-${scale.toInt()}');
        await choose(tester);
        expect(ref.read(tabsProvider).currentSession, same(original));
        expect(ref.read(tabsProvider).sessions, hasLength(1));
        await show(tester);
        await filter(tester, 'Brisa');
        await tester.tap(vigiaKey('vigia.another.Brisa'));
        await tester.pumpAndSettle();
        expect(ref.read(tabsProvider).currentSession?.hostId, 'brisa');
        expect(ref.read(tabsProvider).currentSession, isNot(same(original)));
        expect(ref.read(tabsProvider).sessions, hasLength(2));
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets(
    'the palette returns to the named pane, even when another was focused',
    (tester) async {
      final data = VigiaCore();
      final ref = await vigiaDesktop(tester, data: data, connected: true);
      final tabs = ref.read(tabsProvider.notifier);
      tabs.select(0);
      final tab = ref.read(tabsProvider).current! as SessionTab;
      final first = tab.controller!;
      tabs.split(Axis.horizontal);
      tabs.fillPane(tab, tab.panes.leaves.last, host: data.hostList.first);
      tab.controller!.phase = Phase.connected;
      await tester.pumpAndSettle();
      expect(tab.controller?.hostId, 'atlas');
      await show(tester);
      await filter(tester, 'Brisa');
      await choose(tester);
      expect(ref.read(tabsProvider).currentSession, same(first));
      expect(ref.read(tabsProvider).sessions, hasLength(2));
      await finishVigia(tester, ref);
    },
  );

  testWidgets(
    'command choices say what Enter does and stay bound to their original shell',
    (tester) async {
      final data = VigiaCore();
      final ref = await vigiaDesktop(tester, data: data, connected: true);
      final tabs = ref.read(tabsProvider.notifier);
      tabs.select(0);
      await tester.pumpAndSettle();
      await show(tester);
      await filter(tester, 'Estado del sistema');
      final insert = vigiaKey('palette.snippet.Estado del sistema');
      expect(
        find.descendant(of: insert, matching: find.text('Insertar')),
        findsOneWidget,
      );
      await choose(tester);
      expect(data.sessions.single.pastedTexts, ['uptime']);
      expect(data.sessions.single.sentTexts, isEmpty);
      await show(tester);
      await filter(tester, 'Ver archivos');
      final command = vigiaKey('palette.snippet.Ver archivos');
      expect(
        find.descendant(of: command, matching: find.text('Ejecutar')),
        findsOneWidget,
      );
      await captureVigia(tester, 'paleta-comando');
      tabs.openLocal();
      await tester.pumpAndSettle();
      await choose(tester);
      for (final s in data.sessions) {
        expect(s.sentTexts, isEmpty);
      }
      expect(data.sessions.last.pastedTexts, isEmpty);
      await finishVigia(tester, ref);
    },
  );

  for (final (size, scale) in [
    (const Size(1280, 800), 1.0),
    (const Size(760, 480), 2.0),
  ]) {
    testWidgets(
      'snippets keep the destination, action and field stable at $scale',
      (tester) async {
        final data = VigiaCore();
        final ref = await vigiaDesktop(
          tester,
          data: data,
          connected: true,
          size: size,
          scale: scale,
        );
        final tabs = ref.read(tabsProvider.notifier);
        tabs.select(0);
        ref
            .read(settingsProvider.notifier)
            .update(
              (s) => s.copyWith(
                motion: scale == 1 ? MotionChoice.full : MotionChoice.reduce,
              ),
            );
        await tester.pumpAndSettle();
        final dialog = showSnippetPalette(
          tester.element(vigiaKey('vigia.find')),
        );
        await tester.pumpAndSettle();
        final query = vigiaKey('snippets.query');
        final before = tester.getTopLeft(query);
        expect(
          tester.widget<Text>(vigiaKey('vigia.snippets.destination')).data,
          contains('ops@brisa.example.com:22'),
        );
        expect(
          find.descendant(
            of: vigiaKey('palette.Estado del sistema'),
            matching: find.text('Insertar'),
          ),
          findsOneWidget,
        );
        if (scale == 1) await captureVigia(tester, 'paleta-snippets');
        for (final q in ['nada en absoluto', '', 'archivos']) {
          await tester.enterText(query, q);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(query), before);
        }
        expect(
          find.descendant(
            of: vigiaKey('palette.Ver archivos'),
            matching: find.text('Ejecutar'),
          ),
          findsOneWidget,
        );
        if (scale == 2) await captureVigia(tester, 'paleta-snippets-200');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        await dialog;
        expect(data.sessions.single.sentTexts, isEmpty);
        expect(data.sessions.single.pastedTexts, ['ls -la']);
        expect(tester.takeException(), isNull);
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets(
    'a large snippet library scrolls to the last match and states broadcast scope',
    (tester) async {
      final data = VigiaCore()
        ..snippetList = [
          for (var i = 0; i < 500; i++)
            SnippetView(
              id: 's$i',
              rev: BigInt.one,
              spec: SnippetSpec(label: 'Estado $i', script: 'uptime $i'),
              variables: const SnippetVariables(
                asked: ['argument1', 'argument2', 'argument3', 'argument4'],
                builtins: [],
              ),
            ),
        ];
      final ref = await vigiaDesktop(tester, data: data, connected: true);
      final tabs = ref.read(tabsProvider.notifier);
      tabs.select(0);
      final tab = ref.read(tabsProvider).current! as SessionTab;
      tabs.split(Axis.horizontal);
      tabs.fillPane(tab, tab.panes.leaves.last, host: data.hostList.first);
      tab.controller!.phase = Phase.connected;
      tab.panes.setBroadcast(true);
      await tester.pumpAndSettle();
      final dialog = showSnippetPalette(tester.element(vigiaKey('vigia.find')));
      await tester.pumpAndSettle();
      final scope = tester.widget<Text>(vigiaKey('vigia.snippets.destination'));
      expect(scope.data, contains('2 paneles'));
      expect(scope.semanticsLabel, contains('Brisa'));
      expect(scope.semanticsLabel, contains('Atlas'));
      expect(vigiaKey('palette.Estado 499'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(vigiaKey('palette.Estado 499').hitTestable(), findsOneWidget);
      await tester.enterText(vigiaKey('snippets.query'), 'Estado 10');
      await tester.pumpAndSettle();
      expect(vigiaKey('palette.Estado 10').hitTestable(), findsOneWidget);
      await captureVigia(tester, 'paleta-snippets-difusion');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await dialog;
      for (final s in data.sessions) {
        expect(s.sentTexts, isEmpty);
        expect(s.pastedTexts, isEmpty);
      }
      await finishVigia(tester, ref);
    },
  );
}
