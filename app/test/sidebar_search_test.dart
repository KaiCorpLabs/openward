// The sidebar with the keyboard: what Enter does with what is typed in its
// search, and the keys of its rows.

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/hosts/editor/settings_fields.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/hosts/sidebar.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// Called `bd-prod`, in an address that begins like another.
const _prod = HostView(
  id: 'prod',
  label: 'bd-prod',
  address: '10.0.0.50',
  tags: [],
  user: 'deploy',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String k) => find.byKey(ValueKey(k));
  final typed = key('sidebar.connectTyped');

  late LockCore core;
  late ProviderContainer ref;
  setUp(() {
    Device.debugMobile = false;
    core = LockCore()
      ..groupList = []
      ..hostList = [hostView('web'), _prod];
    ref = phoneContainer(core);
  });

  Future<void> show(WidgetTester tester, {Size size = tablet}) {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    return startPhone(
      tester,
      ref,
      size: size,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 260, child: Sidebar(searchFocus: focus)),
        ),
      ),
    );
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(key('sidebar.search'), text);
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump();
  }

  /// Enter in the search, as the system tells the field: a phone's keyboard
  /// sends no key, and the one of the numbers is another.
  Future<void> submit(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
  }

  /// The keyboard on the row, or the button in it, that shows [what].
  Future<void> focus(WidgetTester tester, Finder what) async {
    Focus.of(tester.element(what)).requestFocus();
    await tester.pump();
  }

  /// A menu opens or closes.
  Future<void> menu(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// The sessions close, and with them what counts their time.
  Future<void> end(WidgetTester tester) async {
    while (ref.read(tabsProvider).tabs.isNotEmpty) {
      ref.read(tabsProvider.notifier).close(0);
    }
    await endPhone(tester);
  }

  testWidgets('a whole address goes before a host that begins like it', (
    tester,
  ) async {
    await show(tester);
    await type(tester, '10.0.0.5');
    expect(
      tester.getTopLeft(typed).dy,
      lessThan(tester.getTopLeft(key('sidebar.host.bd-prod')).dy),
    );
    await submit(tester);
    expect(core.calls, ['connect 10.0.0.5']);
    expect(ref.read(searchProvider), isEmpty);
    await end(tester);
  });

  testWidgets('the address of a saved host is that host', (tester) async {
    await show(tester);
    await type(tester, '10.0.0.50');
    expect(typed, findsNothing);
    await submit(tester);
    expect(core.calls, ['connect prod']);
    await end(tester);
  });

  testWidgets('part of a name finds the host', (tester) async {
    await show(tester);
    await type(tester, 'web.exam');
    expect(typed, findsNothing);
    await submit(tester);
    expect(core.calls, ['connect web']);
    await end(tester);
  });

  for (final address in ['nas', '2001:db8::1']) {
    testWidgets('$address, which is no host, is connected to', (tester) async {
      await show(tester);
      await type(tester, address);
      expect(typed, findsOneWidget);
      await submit(tester);
      expect(core.calls, ['connect $address']);
      await end(tester);
    });
  }

  testWidgets('so it is with the keyboard of a phone', (tester) async {
    Device.debugMobile = true;
    await show(tester);
    await type(tester, 'nas');
    await submit(tester);
    expect(core.calls, ['connect nas']);
    await end(tester);
  });

  testWidgets('Enter goes by what the field says, drawn or not', (
    tester,
  ) async {
    await show(tester);
    await type(tester, 'web');
    await tester.enterText(key('sidebar.search'), 'bd-prod');
    await submit(tester);
    expect(core.calls, ['connect prod']);
    await end(tester);
  });

  testWidgets('with no host saved, what is typed can be connected to', (
    tester,
  ) async {
    core.hostList = [];
    await show(tester);
    expect(find.text(es.noHostsTitle), findsOneWidget);
    await type(tester, 'nas');
    expect(find.text(es.noHostsTitle), findsNothing);
    expect(typed, findsOneWidget);
    await end(tester);
  });

  testWidgets('what is no address says so, and Enter does nothing', (
    tester,
  ) async {
    await show(tester);
    for (final (text, said) in [
      ('dos palabras', es.noResults),
      ('ops:secret@nas', es.addressWithPassword),
    ]) {
      await type(tester, text);
      expect(find.text(said), findsOneWidget);
      expect(typed, findsNothing);
      await submit(tester);
      expect(ref.read(tabsProvider).tabs, isEmpty);
    }
    expect(core.calls, isEmpty);
    await end(tester);
  });

  testWidgets('an address saved as a host keeps its protocol', (tester) async {
    // Tall enough for the editor.
    await show(tester, size: const Size(1280, 4000));
    await type(tester, 'telnet://sw-1.lan');
    await focus(tester, find.text(es.connectToAddress('telnet://sw-1.lan')));
    await press(tester, LogicalKeyboardKey.contextMenu);
    await menu(tester);
    await tester.tap(find.text(es.saveAsHost));
    await tester.pumpAndSettle();
    final form = tester.widget<SettingsFields>(find.byType(SettingsFields));
    expect(form.form.protocol, ProtocolKind.telnet);
    await end(tester);
  });

  testWidgets('it is saved also once the sidebar over the window is gone', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final over = ValueNotifier(true);
    addTearDown(over.dispose);
    await startPhone(
      tester,
      ref,
      size: const Size(1280, 4000),
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: over,
          builder: (context, shown, _) => shown
              ? Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 260,
                    child: Sidebar(searchFocus: focus, overWindow: true),
                  ),
                )
              : const SizedBox(),
        ),
      ),
    );
    await type(tester, 'nas.lan');
    await tester.tap(typed, buttons: kSecondaryButton);
    await menu(tester);
    await tester.tap(find.text(es.saveAsHost));
    await tester.pumpAndSettle();
    over.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(Sidebar), findsNothing);
    await tester.tap(find.text(es.save));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsFields), findsNothing);
    expect(ref.read(libraryProvider).hosts.last.address, 'nas.lan');
    expect(tester.takeException(), isNull);
    await end(tester);
  });

  testWidgets('a recent address with a colon in its user is there, and two '
      'quick clicks connect to it', (tester) async {
    const gateway = 'admin:web@warpgate:2222';
    ref.read(recentProvider.notifier).add('address:$gateway', gateway);
    await show(tester);
    await tester.tap(key('sidebar.recent'));
    await tester.pump();
    final row = key('sidebar.recent.$gateway');
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 400));
    expect(core.calls, isEmpty, reason: 'one click only picks it');
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(row);
    await tester.pump();
    expect(core.calls, ['connect warpgate']);
    await end(tester);
  });

  testWidgets('two quick clicks on the star of a row are for the star', (
    tester,
  ) async {
    await show(tester);
    await type(tester, 'web');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(key('sidebar.host.web-1')));
    await tester.pump();
    for (final starred in [true, false]) {
      await tester.tap(key('host.favorite.web-1'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      final web = ref.read(libraryProvider).host('web')!;
      expect(web.favorite != null, starred);
    }
    expect(core.calls, isEmpty);
    // And on the row, they connect.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('web-1'));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(core.calls, ['connect web']);
    await end(tester);
  });

  testWidgets('Enter on the star of a row is for the star', (tester) async {
    await show(tester);
    await type(tester, 'web');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(key('sidebar.host.web-1')));
    await tester.pump();
    await focus(tester, find.byIcon(Icons.star_outline_rounded));
    await press(tester, LogicalKeyboardKey.enter);
    await tester.pump();
    expect(ref.read(libraryProvider).host('web')!.favorite, isNotNull);
    expect(core.calls, isEmpty);

    await focus(tester, find.text('web-1'));
    await press(tester, LogicalKeyboardKey.enter);
    expect(core.calls, ['connect web']);
    await end(tester);
  });

  testWidgets('the menu of a host opens with the keyboard', (tester) async {
    await show(tester);
    await type(tester, 'web');
    await focus(tester, find.text('web-1'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await menu(tester);
    expect(find.text(es.duplicate), findsOneWidget);
    // Closed, the keyboard is back on the row.
    await press(tester, LogicalKeyboardKey.escape);
    await menu(tester);
    expect(find.text(es.duplicate), findsNothing);
    await press(tester, LogicalKeyboardKey.enter);
    expect(core.calls, ['connect web']);
    await end(tester);
  });

  testWidgets('so does that of an open tab, which closes it', (tester) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    await focus(
      tester,
      find.descendant(
        of: key('sidebar.open.web-1'),
        matching: find.text('web-1'),
      ),
    );
    await press(tester, LogicalKeyboardKey.contextMenu);
    await menu(tester);
    await tester.tap(find.text(es.closeTab));
    await menu(tester);
    expect(ref.read(tabsProvider).tabs, isEmpty);
    await end(tester);
  });

  testWidgets('a host that goes does not leave its keyboard to the next', (
    tester,
  ) async {
    core.hostList = [hostView('web', favorite: 0), hostView('db', favorite: 1)];
    await show(tester);
    await tester.tap(key('sidebar.favorites'));
    await tester.pump();
    // The one that had it before is still there.
    await focus(tester, find.text('db-1'));
    await focus(tester, find.text('web-1'));
    await core.setFavorite(id: 'web', favorite: false);
    ref.read(libraryProvider.notifier).refresh();
    await tester.pump();
    expect(key('sidebar.host.web-1'), findsNothing);
    await press(tester, LogicalKeyboardKey.enter);
    expect(core.calls, isEmpty);
    // The next arrow goes on from there.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(core.calls, ['connect db']);
    await end(tester);
  });
}
