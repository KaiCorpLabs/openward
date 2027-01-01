// What a new pane asks with: the highlight goes round all that it offers,
// and what is highlighted is always in view; and when it has the keyboard.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/tabs/pane_header.dart';
import 'package:vaelik/tabs/session_view.dart';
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

  bool searching(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const ValueKey('pane.search')))
      .focusNode!
      .hasPrimaryFocus;

  testWidgets('the highlight goes where Tab does, and Enter opens that one', (
    tester,
  ) async {
    final pane = await show(tester, 3);
    await press(tester, LogicalKeyboardKey.tab, 2);
    expect(searching(tester), isFalse);
    expectOn('web-02');
    // The arrows go on from there, with the keyboard back in the search.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(searching(tester), isTrue);
    expectOn('web-03');
    await press(tester, LogicalKeyboardKey.tab, 2);
    expectOn('web-02');
    await press(tester, LogicalKeyboardKey.enter);
    expect(pane.controller?.hostId, 'h2');
    await endPhone(tester);
  });

  group('beside a terminal', () {
    late PhoneCore core;
    late TabsNotifier tabs;
    late SessionTab tab;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
    }

    /// A tab with a terminal, on view.
    Future<void> start(WidgetTester tester) async {
      core = PhoneCore()..hostList = [phoneHost('h1', 'web-01')];
      final ref = phoneContainer(core);
      tabs = ref.read(tabsProvider.notifier)..openLocal();
      tab = ref.read(tabsProvider).current! as SessionTab;
      await startPhone(
        tester,
        ref,
        size: const Size(800, 600),
        home: Scaffold(body: TabView(tab: tab)),
      );
      await settle(tester);
    }

    testWidgets('what is typed goes to the search once its pane is the '
        'active one', (tester) async {
      await start(tester);
      tabs.split(Axis.horizontal);
      final pane = tab.panes.active;
      await settle(tester);
      expect(searching(tester), isTrue);
      tabs.focusPane(AxisDirection.left);
      await settle(tester);
      expect(searching(tester), isFalse);
      // A click on it, away from its field.
      await tester.tap(find.text('¿Qué abres en este panel?'));
      await settle(tester);
      expect(tab.panes.active, same(pane));
      expect(searching(tester), isTrue);

      tabs.focusPane(AxisDirection.left);
      await settle(tester);
      tabs.focusPane(AxisDirection.right);
      await settle(tester);
      expect(searching(tester), isTrue);
      tester.testTextInput.enterText('web');
      await tester.pump();
      expectOn('web-01');
      await press(tester, LogicalKeyboardKey.enter);
      expect(pane.controller?.hostId, 'h1');
      expect((core.sessions.first as PhoneSession).sent, isEmpty);
      await endPhone(tester);
    });

    testWidgets('it takes the keyboard back when the pane is given it', (
      tester,
    ) async {
      await start(tester);
      tabs.split(Axis.horizontal);
      await settle(tester);
      FocusManager.instance.primaryFocus!.unfocus();
      await settle(tester);
      expect(searching(tester), isFalse);
      tabs.toggleBroadcast();
      await settle(tester);
      expect(searching(tester), isTrue);
      await endPhone(tester);
    });

    testWidgets('a new pane has it, not the terminal that had it before', (
      tester,
    ) async {
      await start(tester);
      tabs.split(Axis.horizontal);
      tabs.fillPane(tab, tab.panes.active);
      await settle(tester);
      tabs.focusPane(AxisDirection.left);
      await settle(tester);
      tabs.focusPane(AxisDirection.right);
      await settle(tester);
      tabs.split(Axis.vertical);
      await settle(tester);
      expect(searching(tester), isTrue);
      await endPhone(tester);
    });
  });
}
