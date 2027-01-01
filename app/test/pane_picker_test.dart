// What a new pane asks with: the highlight goes round all that it offers,
// and what is highlighted is always in view.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/tabs/pane_header.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/widgets.dart';

import 'phone.dart';

void main() {
  setUpAll(initPhone);
  setUp(() => Device.debugMobile = false);
  tearDown(() => Device.debugMobile = null);

  Finder choice(String title) => find.byKey(ValueKey('pane.choice.$title'));
  const local = 'Terminal local';

  /// The picker of a tab split in two, with so many hosts saved.
  Future<Pane> show(WidgetTester tester, int hosts) async {
    final core = PhoneCore()
      ..hostList = [
        for (var i = 1; i <= hosts; i++)
          phoneHost('h$i', 'web-${'$i'.padLeft(2, '0')}'),
      ];
    final ref = phoneContainer(core);
    final tabs = ref.read(tabsProvider.notifier)..openLocal();
    final tab = ref.read(tabsProvider).current! as SessionTab;
    tabs.split(Axis.horizontal);
    final pane = tab.panes.active;
    await startPhone(
      tester,
      ref,
      size: const Size(800, 600),
      home: Scaffold(
        body: PanePicker(tab: tab, pane: pane),
      ),
    );
    await tester.pump();
    return pane;
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    int times = 1,
  ]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump();
    }
  }

  /// Highlighted, and where it can be seen.
  void expectOn(String title) {
    expect(choice(title).hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: choice(title), matching: find.byType(KeyCap)),
      findsOneWidget,
    );
    expect(find.byType(KeyCap), findsOneWidget);
  }

  testWidgets('the arrows go through all there is, and round', (tester) async {
    final pane = await show(tester, 20);
    expectOn('web-01');
    await press(tester, LogicalKeyboardKey.arrowDown, 15);
    expectOn('web-16');
    await press(tester, LogicalKeyboardKey.arrowDown, 5);
    expectOn(local);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expectOn('web-01');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expectOn(local);
    expect(pane.controller, isNull);
    await press(tester, LogicalKeyboardKey.numpadEnter);
    expect(pane.controller?.isLocal, isTrue);
    await endPhone(tester);
  });

  testWidgets('typing starts again from the first, in view', (tester) async {
    await show(tester, 20);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expectOn(local);
    await tester.enterText(find.byKey(const ValueKey('pane.search')), 'web');
    await tester.pump();
    expect(choice(local), findsNothing);
    expectOn('web-01');
    await endPhone(tester);
  });

  testWidgets('with nothing found the arrows and Enter do nothing', (
    tester,
  ) async {
    final pane = await show(tester, 2);
    await tester.enterText(find.byKey(const ValueKey('pane.search')), 'zzz');
    await tester.pump();
    expect(find.byType(KeyCap), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.enter);
    expect(tester.takeException(), isNull);
    expect(pane.controller, isNull);
    await endPhone(tester);
  });

  testWidgets('with many hosts, a local terminal is still offered', (
    tester,
  ) async {
    await show(tester, 120);
    expect(choice('web-50'), findsOneWidget);
    expect(choice('web-51'), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expectOn(local);
    // The others, by their name.
    await tester.enterText(
      find.byKey(const ValueKey('pane.search')),
      'web-117',
    );
    await tester.pump();
    expectOn('web-117');
    await endPhone(tester);
  });
}
