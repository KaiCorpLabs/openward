import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/home.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'a11y.dart';
import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final page in <PageKind?>[
    null,
    PageKind.hosts,
    PageKind.sessions,
    PageKind.workspaces,
    PageKind.tunnels,
    PageKind.snippets,
    PageKind.settings,
  ]) {
    final name = page?.name ?? 'start';
    testWidgets('traverse desktop $name by keyboard in both directions', (
      tester,
    ) async {
      final ref = await vigiaDesktop(tester);
      if (page != null) {
        ref.read(tabsProvider.notifier).openPage(page);
        await tester.pumpAndSettle();
      }
      final semantics = tester.ensureSemantics();
      try {
        final problems = await tabWalk(
          tester,
          look: 'Vigía',
          screen: name,
          leap: page == PageKind.hosts ? LogicalKeyboardKey.f6 : null,
          inside: find.byType(Home),
        );
        expect(problems, isEmpty, reason: name);
      } finally {
        semantics.dispose();
        await finishVigia(tester, ref);
      }
    });
  }

  testWidgets(
    'F6 enters the details of the host we picked, then returns to that same row',
    (tester) async {
      final ref = await vigiaDesktop(tester);
      ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('hosts.row.Norte'));
      await tester.pumpAndSettle();
      final row = primaryFocus;
      expect(row, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pumpAndSettle();
      expect(primaryFocus?.debugLabel, 'HostInspector.first');
      expect(vigiaKey('vigia.inspector.norte'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pumpAndSettle();
      expect(primaryFocus, same(row));
      expect(vigiaKey('vigia.inspector.norte'), findsOneWidget);
      await finishVigia(tester, ref);
    },
  );
}
