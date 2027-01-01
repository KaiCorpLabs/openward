// The bar of tabs: pressing, closing and renaming them, the menu of one that
// is no longer where it was, and more tabs than fit.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/tabs/drag.dart';
import 'package:vaelik/tabs/tab_strip.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/palette.dart';
import 'package:vaelik/ui/double_click.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';

import 'phone.dart';

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String k) => find.byKey(ValueKey(k));

  late ProviderContainer ref;
  late TabsNotifier tabs;
  setUp(() {
    Device.debugMobile = false;
    ref = phoneContainer(PhoneCore());
    tabs = ref.read(tabsProvider.notifier);
  });

  String nameOf(OpenTab? t) => (t! as SessionTab).controller!.displayTitle;
  List<String> names() => ref.read(tabsProvider).tabs.map(nameOf).toList();
  String front() => nameOf(ref.read(tabsProvider).current);

  Finder tab(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byType(WindowDraggable),
  );
  Finder cross(String name) =>
      find.descendant(of: tab(name), matching: find.byIcon(Icons.close));

  Future<void> show(
    WidgetTester tester,
    List<String> names, {
    OwTheme? theme,
  }) async {
    for (final (i, name) in names.indexed) {
      tabs
        ..openLocal()
        ..rename(i, name);
    }
    await startPhone(
      tester,
      ref,
      size: tablet,
      theme: theme,
      home: const Scaffold(
        body: Align(alignment: Alignment.topLeft, child: TabStrip()),
      ),
    );
  }

  Future<void> end(WidgetTester tester) async {
    while (ref.read(tabsProvider).tabs.isNotEmpty) {
      tabs.close(0);
    }
    await endPhone(tester);
  }

  /// A menu or a dialog opens or goes.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// The box that a tab is drawn on.
  BoxDecoration box(WidgetTester tester, String name) =>
      tester
              .widgetList<Container>(
                find.ancestor(
                  of: find.text(name),
                  matching: find.byType(Container),
                ),
              )
              .first
              .decoration!
          as BoxDecoration;

  for (final style in [TabStyle.block, TabStyle.pill]) {
    testWidgets('the active tab reads on its fill (${style.name})', (
      tester,
    ) async {
      // Its accent and its main button ask for different inks.
      final theme = OwThemes.papel.copyWith(shape: OwShape(tabs: style));
      await show(tester, ['a', 'b'], theme: theme);
      final ink = tester.widget<Text>(find.text('b')).style!.color!;
      expect(
        TermPalette.contrast(ink, box(tester, 'b').color!),
        greaterThanOrEqualTo(4.5),
      );
      await end(tester);
    });
  }

  testWidgets('a theme of square corners has square tabs', (tester) async {
    final theme = OwThemes.grafito.copyWith(
      shape: const OwShape(radiusSmall: 0, radius: 0, radiusLarge: 0),
    );
    await show(tester, ['a', 'b'], theme: theme);
    expect(box(tester, 'b').borderRadius, BorderRadius.zero);
    await end(tester);
  });

  testWidgets('the × of a tab behind closes it at once, and leaves the one '
      'in front', (tester) async {
    await show(tester, ['a', 'b', 'c']);
    tabs.select(0);
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 500));
    addTearDown(mouse.removePointer);
    final at = tester.getCenter(cross('c'));
    await mouse.moveTo(at);
    await tester.pump();
    await mouse.down(at);
    await tester.pump();
    expect(front(), 'a');
    await mouse.up();
    // With no time for a second click.
    await tester.pump();
    await tester.pump();
    expect(names(), ['a', 'b']);
    expect(front(), 'a');
    await end(tester);
  });

  testWidgets('two quick clicks on the × do not ask for a name', (
    tester,
  ) async {
    await show(tester, ['a', 'b', 'c']);
    tabs.select(1);
    await tester.pump();
    final at = tester.getCenter(cross('b'));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(names(), isNot(contains('b')));
    await end(tester);
  });

  testWidgets('a double click on its name asks for another, for that tab '
      'wherever it is by then', (tester) async {
    await show(tester, ['a', 'b', 'c']);
    final at = tester.getCenter(find.text('b'));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await settle(tester);
    expect(find.text(es.renameTabTitle), findsOneWidget);
    tabs.close(0);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'db');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(names(), ['db', 'c']);
    await end(tester);
  });

  for (final closes in [true, false]) {
    testWidgets('the name is for the pane it was asked about, though '
        '${closes ? 'it closes' : 'another is active'} meanwhile', (
      tester,
    ) async {
      await show(tester, ['a']);
      final split = ref.read(tabsProvider).tabs.single as SessionTab;
      tabs
        ..split(Axis.horizontal)
        ..fillSame(split, split.panes.active);
      final [a, b] = split.panes.leaves;
      final (first, second) = (a.controller!, b.controller!);
      tabs.focusPaneOf(split, a);
      await tester.pump();
      renameTab(tester.element(find.byType(TabStrip)), 0).ignore();
      await settle(tester);
      closes ? tabs.closePane(split, a) : tabs.focusPaneOf(split, b);
      await tester.pump();
      expect(split.controller, second);
      await tester.enterText(find.byType(TextField), 'db');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(second.customTitle, isNull);
      expect(first.customTitle, closes ? 'a' : 'db');
      await end(tester);
    });
  }

  testWidgets('with its active pane still asking what to open, a tab has no '
      'name to change', (tester) async {
    await show(tester, ['a']);
    tabs.split(Axis.horizontal);
    await tester.pump();
    final at = tester.getCenter(find.byType(WindowDraggable));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapAt(at, buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text(es.duplicateTab), findsOneWidget);
    expect(find.text(es.renameTab), findsNothing);
    await tester.tap(find.text(es.closeTab));
    await settle(tester);
    await end(tester);
  });

  for (final (gone, left) in [
    ('a', ['c']),
    ('b', ['a', 'c']),
  ]) {
    testWidgets('closing from the menu of «b» after «$gone» ended by itself '
        'leaves ${left.join(' and ')}', (tester) async {
      await show(tester, ['a', 'b', 'c']);
      await tester.tap(find.text('b'), buttons: kSecondaryButton);
      await settle(tester);
      tabs.close(names().indexOf(gone));
      await tester.pump();
      await tester.tap(find.text(es.closeTab));
      await settle(tester);
      expect(names(), left);
      await end(tester);
    });
  }

  group('with more tabs than fit', () {
    final many = [for (var i = 0; i < 15; i++) 't$i'];
    final row = find.descendant(
      of: find.byType(TabStrip),
      matching: find.byType(SingleChildScrollView),
    );
    Rect view(WidgetTester tester) => tester.getRect(row);
    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(of: row, matching: find.byType(Scrollable)),
        )
        .position;

    void expectInView(WidgetTester tester, String name) {
      final at = tester.getRect(tab(name));
      final all = view(tester);
      expect(at.left, greaterThanOrEqualTo(all.left - 0.5), reason: name);
      expect(at.right, lessThanOrEqualTo(all.right + 0.5), reason: name);
    }

    /// The first one in front and the bar at its start, but for what it
    /// takes to have 30 px of «t9» in view.
    Future<Offset> halfOut(WidgetTester tester) async {
      await show(tester, many);
      tabs.select(0);
      await tester.pump();
      await tester.pump();
      final all = view(tester);
      final by = tester.getRect(tab('t9')).left - (all.right - 30);
      expect(by, greaterThan(0));
      position(tester).jumpTo(by);
      await tester.pump();
      return Offset(all.right - 15, all.center.dy);
    }

    testWidgets('the one in front is always in view', (tester) async {
      await show(tester, many);
      await tester.pump();
      expect(view(tester).width, lessThan(15 * 96));
      expectInView(tester, 't14');
      expect(key('tabs.moreBefore'), findsOneWidget);
      expect(key('tabs.moreAfter'), findsNothing);
      for (final i in [0, 14, 7]) {
        tabs.select(i);
        await tester.pump();
        await tester.pump();
        expectInView(tester, 't$i');
      }
      tabs.select(0);
      await tester.pump();
      await tester.pump();
      expect(key('tabs.moreBefore'), findsNothing);
      expect(key('tabs.moreAfter'), findsOneWidget);

      // A narrower window too.
      tabs.select(7);
      await tester.pump();
      await tester.pump();
      await turnPhone(tester, const Size(500, 768));
      expectInView(tester, 't7');
      await end(tester);
    });

    testWidgets('the wheel goes through them', (tester) async {
      await show(tester, many);
      tabs.select(0);
      await tester.pump();
      await tester.pump();
      final left = tester.getRect(tab('t0')).left;
      final mouse = TestPointer(1, PointerDeviceKind.mouse)
        ..hover(view(tester).center);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 200)));
      await tester.pump();
      expect(tester.getRect(tab('t0')).left, closeTo(left - 200, 0.5));
      await end(tester);
    });

    testWidgets('pressed half out of view, it waits for a second click before '
        'it moves', (tester) async {
      final at = await halfOut(tester);
      final was = position(tester).pixels;
      await tester.tapAt(at);
      await tester.pump();
      await tester.pump();
      expect(front(), 't9');
      expect(position(tester).pixels, was);
      await tester.pump(DoubleClicks.time);
      await tester.pump();
      expectInView(tester, 't9');
      await end(tester);
    });

    testWidgets('and counts from letting go of the first', (tester) async {
      final at = await halfOut(tester);
      final was = position(tester).pixels;
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await mouse.up();
      // Past the time since it was pressed, not since it was let go.
      await tester.pump(const Duration(milliseconds: 250));
      expect(position(tester).pixels, was);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await settle(tester);
      expect(find.text(es.renameTabTitle), findsOneWidget);
      expect(names(), many);
      expect(front(), 't9');
      await tester.tap(find.text(es.cancel));
      await settle(tester);
      await end(tester);
    });

    testWidgets('held, it does not move until it is let go', (tester) async {
      final at = await halfOut(tester);
      final was = position(tester).pixels;
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(DoubleClicks.time * 2);
      expect(position(tester).pixels, was);
      await mouse.up();
      await tester.pump(DoubleClicks.time);
      await tester.pump();
      expectInView(tester, 't9');
      await end(tester);
    });

    testWidgets('the one in front stays in view as one before it goes', (
      tester,
    ) async {
      await show(tester, many);
      tabs.select(3);
      await tester.pump();
      await tester.pump();
      // The first one in view.
      final by = tester.getRect(tab('t3')).left - view(tester).left;
      position(tester).jumpTo(position(tester).pixels + by);
      await tester.pump();
      expect(tester.getRect(tab('t3')).left, closeTo(view(tester).left, 0.5));
      tabs.close(0);
      await tester.pump();
      await tester.pump();
      expect(front(), 't3');
      expectInView(tester, 't3');
      await end(tester);
    });

    testWidgets('but not if it was out of view', (tester) async {
      await show(tester, many);
      tabs.select(0);
      await tester.pump();
      await tester.pump();
      position(tester).jumpTo(position(tester).maxScrollExtent / 2);
      await tester.pump();
      final was = position(tester).pixels;
      expect(tester.getRect(tab('t0')).right, lessThan(view(tester).left));
      tabs.close(14);
      await tester.pump();
      await tester.pump();
      expect(position(tester).maxScrollExtent, greaterThan(was));
      expect(position(tester).pixels, was);
      await end(tester);
    });

    testWidgets('dragged from there, the bar stays as it was', (tester) async {
      final at = await halfOut(tester);
      final was = position(tester).pixels;
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(front(), 't9');
      for (var i = 0; i < 3; i++) {
        await mouse.moveBy(const Offset(0, 60));
        await tester.pump();
      }
      expect(front(), 't0');
      await tester.pump(const Duration(milliseconds: 400));
      expect(position(tester).pixels, was);
      await mouse.up();
      await tester.pump();
      await tester.pump(DoubleClicks.time);
      expect(position(tester).pixels, was);
      await end(tester);
    });
  });
}
