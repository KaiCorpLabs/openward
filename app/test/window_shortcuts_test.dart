// The whole window on a computer: its shortcuts with each keyboard, and its
// sidebar without dragging and while it peeks.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart' show appNavigator;
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart' show searchProvider;
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/keys.dart';
import 'package:vaelik/window/shortcuts.dart';
import 'package:vaelik/window/sidebar_state.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// Its sessions take keys.
class _Core extends LockCore {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = PhoneSession();
    sessions.add(s);
    return s;
  }
}

const _ctrl = LogicalKeyboardKey.controlLeft;
const _shift = LogicalKeyboardKey.shiftLeft;
const _alt = LogicalKeyboardKey.altLeft;
const _meta = LogicalKeyboardKey.metaLeft;

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String k) => find.byKey(ValueKey(k));

  late ProviderContainer ref;
  setUp(() {
    Device.debugMobile = false;
    ref = phoneContainer(_Core());
  });
  tearDown(() => macShortcuts = isApple);

  void set(Settings Function(Settings) change) =>
      ref.read(settingsProvider.notifier).update(change);

  /// The keys down in order and up again, and what comes of them.
  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyDownEvent(key);
    }
    for (final key in keys.reversed) {
      await tester.sendKeyUpEvent(key);
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  for (final mac in [true, false]) {
    final whose = mac ? "a Mac's" : "a PC's";
    const t = LogicalKeyboardKey.keyT;

    testWidgets('over a terminal the window hears $whose shortcuts', (
      tester,
    ) async {
      set(
        (s) => s.copyWith(
          shortcutProfile: mac ? ShortcutProfile.mac : ShortcutProfile.pc,
        ),
      );
      await startPhone(tester, ref, size: tablet);
      TabsState state() => ref.read(tabsProvider);
      final local = mac ? [_meta, t] : [_ctrl, _shift, t];
      await press(tester, local);
      await press(tester, local);
      expect(state().tabs, hasLength(2));
      List<LogicalKeyboardKey> tab(LogicalKeyboardKey digit) =>
          mac ? [_meta, digit] : [_ctrl, _alt, digit];
      await press(tester, tab(LogicalKeyboardKey.digit1));
      expect(state().active, 0);
      await press(tester, tab(LogicalKeyboardKey.digit9));
      expect(state().active, 1);
      await press(tester, [_ctrl, LogicalKeyboardKey.tab]);
      expect(state().active, 0);
      await press(
        tester,
        mac
            ? [_meta, LogicalKeyboardKey.keyW]
            : [_ctrl, _shift, LogicalKeyboardKey.keyW],
      );
      expect(state().tabs, hasLength(1));
      await press(tester, mac ? [_meta, _shift, t] : [_ctrl, _shift, _alt, t]);
      expect(state().tabs, hasLength(2));

      // The pane with the keyboard, larger and smaller.
      ref.read(tabsProvider.notifier).split(Axis.horizontal);
      await tester.pump(const Duration(milliseconds: 100));
      final panes = (state().current! as SessionTab).panes;
      double share() => (panes.root as PaneSplit).ratio;
      final held = mac ? [_meta, _alt, _shift] : [_ctrl, _shift, _alt];
      await press(tester, [...held, LogicalKeyboardKey.arrowRight]);
      expect(share(), closeTo(0.45, 1e-9));
      await press(tester, [...held, LogicalKeyboardKey.arrowLeft]);
      expect(share(), closeTo(0.5, 1e-9));
      await endPhone(tester);
    });
  }

  testWidgets(
    "with a PC's, the arrows select words in a field before they change pane",
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
    (tester) async {
      set(
        (s) => s.copyWith(
          shortcutProfile: ShortcutProfile.pc,
          sidebarOnSession: SidebarOnSession.keep,
        ),
      );
      await startPhone(tester, ref, size: tablet);
      final tabs = ref.read(tabsProvider.notifier);
      final search = key('sidebar.search');
      String selected() {
        final value = tester
            .widget<EditableText>(
              find.descendant(of: search, matching: find.byType(EditableText)),
            )
            .controller
            .value;
        return value.selection.textInside(value.text);
      }

      const left = [_ctrl, _shift, LogicalKeyboardKey.arrowLeft];
      tabs.openLocal();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(search, 'web prod');
      await tester.pump();
      await press(tester, left);
      expect(selected(), 'prod');

      tabs.split(Axis.horizontal);
      await tester.pump(const Duration(milliseconds: 100));
      final panes = (ref.read(tabsProvider).current! as SessionTab).panes;
      expect(panes.active, same(panes.leaves.last));
      await tester.enterText(search, 'db prod');
      await tester.pump();
      await press(tester, left);
      expect(selected(), 'prod');
      expect(panes.active, same(panes.leaves.last));

      // With nothing to select, as in a pane that asks what to open.
      await tester.enterText(search, '');
      await tester.pump();
      await press(tester, left);
      expect(panes.active, same(panes.leaves.first));
      await endPhone(tester);
    },
  );

  testWidgets('the sheet keeps its keys inside in a narrow window', (
    tester,
  ) async {
    set((s) => s.copyWith(shortcutProfile: ShortcutProfile.pc));
    // The font of the tests is about twice as wide as a real one.
    await startPhone(
      tester,
      ref,
      size: const Size(420, 800),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.noScaling),
          child: const Scaffold(body: ShortcutsSheet()),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(key('shortcut.${es.vaultLock}'), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets("a screen reader changes the sidebar's width by steps", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await startPhone(tester, ref, size: tablet);
    final edge = find.semantics.byLabel(es.sidebarWidth);
    expect(
      edge.evaluate().single,
      isSemantics(
        isSlider: true,
        value: es.pixels(272),
        increasedValue: es.pixels(292),
        decreasedValue: es.pixels(252),
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    tester.semantics.increase(edge);
    await tester.pump();
    expect(ref.read(settingsProvider).sidebarWidth, 292);
    tester.semantics.decrease(edge);
    await tester.pump();
    expect(ref.read(settingsProvider).sidebarWidth, 272);

    // At its narrowest it only grows.
    ref.read(sidebarProvider.notifier).resizeBy(-400);
    await tester.pump();
    expect(
      edge.evaluate().single,
      isSemantics(
        value: es.pixels(220),
        hasIncreaseAction: true,
        hasDecreaseAction: false,
      ),
    );
    semantics.dispose();
    await endPhone(tester);
  });

  testWidgets('the settings have a button for each way', (tester) async {
    await startPhone(
      tester,
      ref,
      size: const Size(1280, 3000),
      home: const Scaffold(body: SettingsPage()),
    );
    double width() => ref.read(settingsProvider).sidebarWidth;
    final wider = key('settings.sidebarWider');
    final narrower = key('settings.sidebarNarrower');
    await tester.tap(wider);
    await tester.pump();
    expect(width(), 292);
    await tester.tap(narrower);
    await tester.pump();
    expect(width(), 272);
    ref.read(sidebarProvider.notifier).resizeBy(400);
    await tester.pump();
    expect(tester.widget<IconButton>(wider).onPressed, isNull);
    expect(tester.widget<IconButton>(narrower).onPressed, isNotNull);
    await endPhone(tester);
  });

  testWidgets('the sidebar that peeks waits for the menu of one of its rows, '
      'and for what it opens', (tester) async {
    set((s) => s.copyWith(sidebar: SidebarMode.hidden));
    await startPhone(tester, ref, size: const Size(1280, 900));
    final peek = key('sidebar.peek');
    // Over the start page, which has the favorites, its own are folded.
    ref.read(searchProvider.notifier).set('db');
    ref.read(sidebarProvider.notifier).setPeek(true);
    await tester.pump();
    final at = tester.getCenter(
      find.descendant(of: peek, matching: key('sidebar.host.db-1')),
    );
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.addPointer(location: at);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.down(at);
    await mouse.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(peek, findsOneWidget);

    await tester.tap(find.text(es.editEllipsis));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(key('host.label'), findsOneWidget);
    expect(peek, findsOneWidget);
    expect(tester.takeException(), isNull);

    // Nothing over it any more, and the pointer is elsewhere.
    await mouse.moveTo(const Offset(900, 600));
    appNavigator.currentState!.pop(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(key('host.label'), findsNothing);
    expect(peek, findsNothing);
    await endPhone(tester);
  });
}
