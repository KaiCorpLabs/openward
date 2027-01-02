import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'lock_fakes.dart';
import 'measure.dart';
import 'vigia_fixtures.dart';

/// UI-119 on the desktop shell. Count live widgets (including cached rows)
/// instead of relying on the speed of a particular CI runner.
void main() {
  const size = Size(1400, 900);
  const n = 2000;
  const limit = 80;

  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  Future<void> toEnd(WidgetTester tester, String scrollKey) async {
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: vigiaKey(scrollKey),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(size.height));
    for (var i = 0; i < 50 && position.pixels < position.maxScrollExtent; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
  }

  void checkBudget(String what, int count) {
    measured('UI-119', 'Vigía $what with $n hosts', count);
    expect(count, inInclusiveRange(1, limit), reason: what);
  }

  testWidgets(
    'desktop pins use on-demand rows and keep quick connect reachable',
    (tester) async {
      final core = VigiaCore()
        ..hostList = [
          for (var i = 0; i < n; i++) hostView('host$i', favorite: i),
        ]
        ..workspaceList = [];
      final ref = await vigiaDesktop(tester, size: size, data: core);
      expect(vigiaKey('start.favorite.host0-1'), findsOneWidget);
      checkBudget('pins mounted at start', mounted('HostPortrait'));
      final builds = countBuilds();
      await toEnd(tester, 'start.scroll');
      checkBudget(
        'pins built in a scrollbar jump',
        builds['HostPortrait'] ?? 0,
      );
      expect(
        vigiaKey('start.favorite.host1999-1').hitTestable(),
        findsOneWidget,
      );
      checkBudget('pins mounted at end', mounted('HostPortrait'));
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(vigiaKey('quick.address').hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: vigiaKey('quick.address'),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      checkBudget('pins after focus returns', mounted('HostPortrait'));
      await tester.tap(vigiaKey('sidebar.fold'));
      await tester.pumpAndSettle();
      checkBudget('pins with favorites rail', mounted('HostPortrait'));
      await finishVigia(tester, ref);
    },
    semanticsEnabled: false,
  );

  for (final (view, item) in [('list', 'row'), ('cards', 'card')]) {
    testWidgets('desktop hosts in $view stay bounded on search and scroll', (
      tester,
    ) async {
      final core = VigiaCore()
        ..hostList = manyHosts(n)
        ..workspaceList = [];
      final ref = await vigiaDesktop(tester, size: size, data: core);
      ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('hosts.view.$view'));
      await tester.pumpAndSettle();
      expect(vigiaKey('hosts.$item.host0-1'), findsOneWidget);
      checkBudget('$view at start', mounted('HostItem'));
      final builds = countBuilds();
      await tester.enterText(vigiaKey('hosts.search'), 'host');
      await tester.pumpAndSettle();
      checkBudget('$view builds for a search', builds['HostItem'] ?? 0);
      builds.clear();
      await toEnd(tester, 'hosts.list');
      checkBudget('$view built in a scrollbar jump', builds['HostItem'] ?? 0);
      expect(vigiaKey('hosts.$item.host1999-1').hitTestable(), findsOneWidget);
      checkBudget('$view at end', mounted('HostItem'));
      await tester.tap(vigiaKey('hosts.view.list'));
      await tester.pumpAndSettle();
      await finishVigia(tester, ref);
    }, semanticsEnabled: false);
  }
}
