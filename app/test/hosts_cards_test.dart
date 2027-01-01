// The cards of the «Hosts» page: where each one goes, and what the keyboard
// and a drag do with them, however many of them there are.

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/hosts/hosts_page.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'lock_fakes.dart';
import 'measure.dart';
import 'phone.dart';

void main() {
  setUpAll(initPhone);

  late LockCore core;
  setUp(() {
    Device.debugMobile = false;
    core = LockCore()..groupList = [];
  });

  Finder key(String k) => find.byKey(ValueKey(k));
  Finder card(String id) => key('hosts.card.$id-1');

  Future<void> show(
    WidgetTester tester,
    Size size, {
    Widget home = const Scaffold(body: HostsPage()),
  }) async {
    await startPhone(tester, phoneContainer(core), size: size, home: home);
    await tester.tap(key('hosts.view.cards'));
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// The choice of the cards outlives the page.
  Future<void> end(WidgetTester tester) async {
    await tester.tap(key('hosts.view.list'));
    await tester.pump(const Duration(milliseconds: 100));
    await endPhone(tester);
  }

  // The outer one: on a phone on its side the search field, which scrolls
  // too, is inside the list.
  ScrollPosition list(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  /// The key of the card or the group that has the focus, on it or on one
  /// of its buttons.
  String? focused() {
    String? found;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      if (e.widget.key case ValueKey(value: final String k)
          when k.startsWith('hosts.card.') || k.startsWith('hosts.group.')) {
        found = k;
        return false;
      }
      return true;
    });
    return found;
  }

  /// Puts the focus on the card or the group that says [text].
  Future<void> focus(WidgetTester tester, String text) async {
    Focus.of(tester.element(find.text(text))).requestFocus();
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump();
  }

  Matcher near(double value) => moreOrLessEquals(value, epsilon: 0.01);

  /// The cards of [ids] are in lines of [columns], [width] wide each, 10
  /// apart both ways, from [left].
  void inLines(
    WidgetTester tester,
    List<String> ids, {
    required int columns,
    required double width,
    double left = 28,
  }) {
    final at = [for (final id in ids) tester.getRect(card(id))];
    for (final (i, rect) in at.indexed) {
      expect(rect.width, near(width), reason: ids[i]);
      expect(
        rect.left,
        near(left + (i % columns) * (width + 10)),
        reason: ids[i],
      );
      expect(
        rect.top,
        near(i < columns ? at.first.top : at[i - columns].bottom + 10),
        reason: ids[i],
      );
    }
  }

  for (final (width, columns, each) in const [
    (1800.0, 6, 1694 / 6),
    (1400.0, 5, 1304 / 5),
    (1000.0, 3, 924 / 3),
    (760.0, 2, 694 / 2),
    (500.0, 1, 444.0),
  ]) {
    testWidgets('$columns to a line in a window of $width', (tester) async {
      core.hostList = manyHosts(columns + 2);
      await show(tester, Size(width, 900));
      inLines(
        tester,
        [for (var i = 0; i < columns + 2; i++) 'host$i'],
        columns: columns,
        width: each,
      );
      await end(tester);
    });
  }

  testWidgets('with very large text, lines as high as they need', (
    tester,
  ) async {
    core.hostList = manyHosts(7);
    final ids = [for (var i = 0; i < 7; i++) 'host$i'];
    await show(tester, const Size(1400, 900));
    inLines(tester, ids, columns: 5, width: 1304 / 5);
    final usual = tester.getSize(card('host0')).height;
    await end(tester);
    await show(
      tester,
      const Size(1400, 900),
      // Twice the size: the test font is twice as wide as a real one.
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1)),
          child: const Scaffold(body: HostsPage()),
        ),
      ),
    );
    inLines(tester, ids, columns: 5, width: 1304 / 5);
    expect(tester.getSize(card('host0')).height, greaterThan(usual));
    await end(tester);
  });

  testWidgets('a card has the soft edge of what is set apart', (tester) async {
    core.hostList = [hostView('web')];
    await show(tester, const Size(1000, 800));
    final around = tester.widget<Material>(
      find.ancestor(of: card('web'), matching: find.byType(Material)).first,
    );
    expect(
      (around.shape! as RoundedRectangleBorder).side.color,
      OwThemes.grafito.colors.outline,
    );
    await end(tester);
  });

  testWidgets('each group has its cards under its title', (tester) async {
    core
      ..groupList = const [
        GroupView(id: 'prod', name: 'prod'),
        GroupView(id: 'eu', name: 'eu', parentId: 'prod'),
      ]
      ..hostList = [
        hostView('loose'),
        for (var i = 0; i < 6; i++) hostView('prod$i', groupId: 'prod'),
        for (var i = 0; i < 2; i++) hostView('eu$i', groupId: 'eu'),
      ];
    await show(tester, const Size(1400, 1200));
    inLines(
      tester,
      [for (var i = 0; i < 6; i++) 'prod$i'],
      columns: 5,
      width: 1304 / 5,
    );
    // A group in another is further in.
    inLines(tester, ['eu0', 'eu1'], columns: 5, width: 1288 / 5, left: 28 + 16);
    inLines(tester, ['loose'], columns: 5, width: 1304 / 5);
    Rect title(String group) => tester.getRect(key('hosts.group.$group'));
    Rect at(String id) => tester.getRect(card(id));
    expect(at('prod0').top, near(title('prod').bottom + 4));
    expect(title('eu').top, near(at('prod5').bottom + 8));
    expect(at('eu0').top, near(title('eu').bottom + 4));
    expect(title('').top, near(at('eu0').bottom + 8));
    expect(at('loose').top, near(title('').bottom + 4));

    // From a card to its title, which folds them all, and back.
    await focus(tester, 'prod0-1');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'hosts.group.prod');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(card('prod0'), findsNothing);
    expect(key('hosts.group.eu'), findsNothing);
    expect(card('loose'), findsOneWidget);
    expect(focused(), 'hosts.group.prod');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(card('prod0'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), startsWith('hosts.card.prod'));
    await end(tester);
  });

  testWidgets('the arrows go to the card beside, over and under', (
    tester,
  ) async {
    core.hostList = manyHosts(12);
    await show(tester, const Size(1400, 900));
    await focus(tester, 'host1-1');
    expect(focused(), 'hosts.card.host1-1');
    for (final (arrow, to) in [
      (LogicalKeyboardKey.arrowRight, 'host2'),
      (LogicalKeyboardKey.arrowDown, 'host7'),
      (LogicalKeyboardKey.arrowUp, 'host2'),
      (LogicalKeyboardKey.arrowLeft, 'host1'),
    ]) {
      await press(tester, arrow);
      expect(focused(), 'hosts.card.$to-1');
    }
    await end(tester);
  });

  testWidgets('a card that goes leaves the keyboard in its place, and on no '
      'other', (tester) async {
    core.hostList = manyHosts(12);
    await show(tester, const Size(1400, 900));
    await focus(tester, 'host1-1');
    await focus(tester, 'host2-1');
    core.hostList = [
      for (final h in core.hostList)
        if (h.id != 'host2') h,
    ];
    ProviderScope.containerOf(tester.element(find.byType(HostsPage)))
        .read(libraryProvider.notifier)
        .refresh();
    await tester.pump();
    expect(card('host2'), findsNothing);
    expect(focused(), isNull);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'hosts.card.host3-1');
    await end(tester);
  });

  testWidgets('Tab goes through them in order', (tester) async {
    core.hostList = manyHosts(12);
    await show(tester, const Size(1400, 900));
    await focus(tester, 'host0-1');
    final seen = <String?>[focused()];
    // Each has buttons of its own.
    for (var i = 0; i < 60 && seen.length < 8; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      if (focused() != seen.last) seen.add(focused());
    }
    expect(seen, [for (var i = 0; i < 8; i++) 'hosts.card.host$i-1']);
    await end(tester);
  });

  testWidgets('the arrows reach the last line, out of view at first', (
    tester,
  ) async {
    core.hostList = manyHosts(60);
    await show(tester, const Size(1400, 900));
    expect(list(tester).maxScrollExtent, greaterThan(0));
    await focus(tester, 'host0-1');
    for (var i = 0; i < 60 && focused() != 'hosts.card.host55-1'; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), 'hosts.card.host55-1');
    // From its star, at its top, to all of it.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'hosts.card.host55-1');
    expect(card('host55').hitTestable(), findsOneWidget);
    await end(tester);
  });

  testWidgets('a window of another width leaves the focus where it was', (
    tester,
  ) async {
    core.hostList = manyHosts(12);
    await show(tester, const Size(1400, 900));
    await focus(tester, 'host7-1');
    final ids = [for (var i = 0; i < 9; i++) 'host$i'];
    // It goes from the second line to the third, and back.
    await turnPhone(tester, const Size(1000, 900));
    inLines(tester, ids, columns: 3, width: 924 / 3);
    expect(focused(), 'hosts.card.host7-1');
    await turnPhone(tester, const Size(1400, 900));
    inLines(tester, ids, columns: 5, width: 1304 / 5);
    expect(focused(), 'hosts.card.host7-1');
    await end(tester);
  });

  testWidgets('dragged to the title of a group, a host goes into it', (
    tester,
  ) async {
    core
      ..groupList = const [GroupView(id: 'prod', name: 'prod')]
      ..hostList = manyHosts(3);
    await show(tester, const Size(1400, 900));
    final drag = await tester.startGesture(
      tester.getCenter(card('host1')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(0, -20));
    await tester.pump();
    await drag.moveTo(tester.getCenter(key('hosts.group.prod')));
    await tester.pump();
    await drag.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect([for (final h in core.hostList) h.groupId], [null, 'prod', null]);
    await end(tester);
  });

  testWidgets('on a phone on its side, the search goes away with them', (
    tester,
  ) async {
    Device.debugMobile = true;
    core.hostList = manyHosts(20);
    await show(tester, landscape);
    inLines(tester, ['host0', 'host1', 'host2'], columns: 3, width: 724 / 3);
    expect(key('hosts.search').hitTestable(), findsOneWidget);
    // However far it turns out to be.
    for (
      var i = 0;
      i < 20 && list(tester).pixels < list(tester).maxScrollExtent;
      i++
    ) {
      list(tester).jumpTo(list(tester).maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(card('host19').hitTestable(), findsOneWidget);
    expect(key('hosts.search').hitTestable(), findsNothing);
    list(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await end(tester);
  });
}
