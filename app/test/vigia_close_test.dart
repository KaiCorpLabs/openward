import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/close_guard.dart' as guard;
import 'package:vaelik/tabs/tabs.dart';

import 'vigia_fixtures.dart';

List<PlatformMenuItem> _commands(List<PlatformMenuItem> entries) => [
  for (final entry in entries)
    if (entry is PlatformMenu)
      ..._commands(entry.menus)
    else if (entry is PlatformMenuItemGroup)
      ..._commands(entry.members)
    else
      entry,
];

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final count in [1, 2, 4]) {
    testWidgets(
      'closing a tab with $count active panes is explicit and cancellable',
      (tester) async {
        final core = VigiaCore();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          connected: true,
          size: count == 4 ? const Size(1024, 680) : const Size(1280, 800),
          scale: count == 4 ? 2 : 1,
        );
        final tabs = ref.read(tabsProvider.notifier);
        tabs.select(0);
        final tab = ref.read(tabsProvider).current! as SessionTab;
        for (var i = 1; i < count; i++) {
          if (i == 3) tabs.focusPaneOf(tab, tab.panes.leaves.first);
          tabs.split(i == 1 ? Axis.horizontal : Axis.vertical);
          tabs.fillPane(tab, tab.panes.active, host: core.hostList[i - 1]);
          tab.controller!.phase = Phase.connected;
        }
        tabs.focusActive(tab);
        await tester.pumpAndSettle();
        final before = tab.controller;
        final focus = primaryFocus;
        final close = find.byKey(
          ValueKey<(String, OpenTab)>(('vigia.closeTab', tab)),
        );
        expect(close, findsOneWidget);
        final label = tester.getSemantics(close).label;
        expect(label, contains('Cerrar pestaña'));
        if (count > 1) expect(label, contains('$count paneles'));
        await tester.tap(close);
        await tester.pumpAndSettle();
        if (count > 1) {
          expect(
            find.textContaining('con $count sesiones activas'),
            findsOneWidget,
          );
          expect(find.textContaining('Producción'), findsWidgets);
          expect(vigiaKey('vigia.keepPanes'), findsOneWidget);
          await captureVigia(tester, 'cierre-$count');
        } else {
          expect(find.text('¿Cerrar la pestaña «Brisa»?'), findsOneWidget);
          expect(find.textContaining('Pruebas'), findsWidgets);
        }
        await tester.sendKeyEvent(
          count == 4 ? LogicalKeyboardKey.enter : LogicalKeyboardKey.escape,
        );
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.keepPanes'), findsNothing);
        expect(ref.read(tabsProvider).sessions, hasLength(count));
        expect(tab.controller, same(before));
        expect(primaryFocus, same(focus));
        if (count > 1) {
          final context = tester.element(vigiaKey('vigia.session.header'));
          final pending = guard.closeCurrent(context);
          await tester.pumpAndSettle();
          expect(find.textContaining('¿Cerrar el panel'), findsOneWidget);
          expect(vigiaKey('vigia.closePanes'), findsNothing);
          await tester.tap(find.text('Cerrar'));
          await tester.pumpAndSettle();
          await pending;
          expect(tab.panes.leaves, hasLength(count - 1));
          expect(tab.panes.controllers, isNot(contains(before)));
          expect(ref.read(tabsProvider).current, same(tab));
        }
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets('a new pane arriving while a group close waits is not lost', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester, connected: true);
    final tabs = ref.read(tabsProvider.notifier);
    tabs.select(0);
    final tab = ref.read(tabsProvider).current! as SessionTab;
    tabs.split(Axis.horizontal);
    tabs.fillPane(tab, tab.panes.active);
    tab.controller!.phase = Phase.running;
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey<(String, OpenTab)>(('vigia.closeTab', tab))),
    );
    await tester.pumpAndSettle();
    tabs.split(Axis.vertical);
    tabs.fillPane(tab, tab.panes.active);
    tab.controller!.phase = Phase.running;
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.closePanes'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).sessions, hasLength(3));
    await tester.tap(
      find.byKey(ValueKey<(String, OpenTab)>(('vigia.closeTab', tab))),
    );
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.closePanes'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).sessions, isEmpty);
    await finishVigia(tester, ref);
  });

  testWidgets('only the active scope of the macOS menu advertises Command W', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester, connected: true);
    final tabs = ref.read(tabsProvider.notifier);
    tabs.select(0);
    await tester.pumpAndSettle();
    PlatformMenuBar bar() => tester.widget(find.byType(PlatformMenuBar));
    expect(
      bar().menus.map((e) => e.label),
      containsAll(['Sesión', 'Panel', 'Pestaña', 'Ventana']),
    );
    PlatformMenuItem named(String name) =>
        _commands(bar().menus).singleWhere((e) => e.label == name);
    expect(named('Cerrar la pestaña').shortcut, isNotNull);
    expect(named('Cerrar el panel').shortcut, isNull);
    tabs.split(Axis.horizontal);
    await tester.pumpAndSettle();
    expect(named('Cerrar el panel').shortcut, isNotNull);
    expect(named('Cerrar la pestaña y sus 2 paneles').shortcut, isNull);
    expect(named('Ir al panel izquierdo').onSelected, isNotNull);
    await finishVigia(tester, ref);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
