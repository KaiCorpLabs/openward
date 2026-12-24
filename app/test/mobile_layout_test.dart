// The phone's window: the layout by the short side, and the keys its
// keyboard lacks under every session, on its side too (MV-108).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/security/boundary.dart';
import 'package:openward/security/onboarding.dart';
import 'package:openward/security/quarantine.dart';
import 'package:openward/src/rust/api/quarantine.dart';
import 'package:openward/tabs/status_bar.dart';
import 'package:openward/tabs/tab_strip.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/terminal/key_bar.dart';
import 'package:openward/terminal/renderer.dart' show TerminalGrid;
import 'package:openward/terminal/terminal_pane.dart';
import 'package:openward/ui/themes.dart';

import 'phone.dart';
import 'sftp_fakes.dart' show sftpConnected;

void main() {
  setUpAll(initPhone);

  late PhoneCore core;
  late ProviderContainer ref;
  setUp(() => ref = phoneContainer(core = PhoneCore()));

  Finder key(String k) => find.byKey(ValueKey(k));

  /// Where the terminal's last line ends. Not the grid's own box: with more
  /// lines than fit, that one is cut.
  double lastLine(WidgetTester tester) {
    final grid = find.byType(TerminalGrid);
    final w = tester.widget<TerminalGrid>(grid);
    return tester.getTopLeft(grid).dy + w.rows * w.renderer.metrics.height;
  }

  testWidgets('a phone on its side is still a phone, with its key bar', (
    tester,
  ) async {
    await startPhone(tester, ref, size: landscape);
    expect(key('mobile.topBar'), findsOneWidget);
    expect(find.byType(TabStrip), findsNothing);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(key('keyBar'), findsOneWidget);
    expect(tester.getBottomLeft(key('keyBar')).dy, landscape.height);
    await endPhone(tester);
  });

  testWidgets('turning the phone keeps the session and its keys', (
    tester,
  ) async {
    await startPhone(tester, ref);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    final session = ref.read(tabsProvider).currentSession;
    expect(key('keyBar'), findsOneWidget);
    await turnPhone(tester, landscape);
    expect(key('mobile.topBar'), findsOneWidget);
    expect(key('keyBar'), findsOneWidget);
    expect(ref.read(tabsProvider).currentSession, same(session));
    await endPhone(tester);
  });

  // The second one draws the terminal in a card, with margins.
  for (final theme in [OwThemes.grafito, OwThemes.papel]) {
    testWidgets('typing on a phone on its side leaves room for the terminal, '
        'in ${theme.id}', (tester) async {
      await startPhone(tester, ref, size: landscape, theme: theme);
      // The system's own bar, over the app.
      tester.view.padding = const FakeViewPadding(top: 24);
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
      await tester.pump(const Duration(milliseconds: 100));
      final pane = tester.state(find.byType(TerminalPane));
      expect(find.byType(StatusBar), findsOneWidget);

      // Android's keyboard takes some 210 of the 360 there.
      await raiseKeyboard(tester, 210);
      expect(key('mobile.topBar'), findsNothing);
      expect(find.byType(StatusBar), findsNothing);
      expect(tester.getBottomLeft(key('keyBar')).dy, landscape.height - 210);
      // Lines enough to see what one types, and none under the keys: the
      // last one is where the cursor is.
      expect(
        tester.widget<TerminalGrid>(find.byType(TerminalGrid)).rows,
        greaterThanOrEqualTo(4),
      );
      expect(lastLine(tester), lessThanOrEqualTo(landscape.height - 210 - 52));
      // The same pane: another one would drop the keyboard.
      expect(tester.state(find.byType(TerminalPane)), same(pane));

      await raiseKeyboard(tester, 0);
      expect(key('mobile.topBar'), findsOneWidget);
      expect(find.byType(StatusBar), findsOneWidget);
      expect(tester.state(find.byType(TerminalPane)), same(pane));
      await endPhone(tester);
    });
  }

  testWidgets('with letters too big for four lines, fewer, all in sight', (
    tester,
  ) async {
    ref.read(settingsProvider.notifier).update((s) => s.copyWith(fontSize: 24));
    await startPhone(tester, ref, size: landscape);
    tester.view.padding = const FakeViewPadding(top: 24);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    await raiseKeyboard(tester, 210);
    expect(lastLine(tester), lessThanOrEqualTo(landscape.height - 210 - 52));
    await endPhone(tester);
  });

  testWidgets(
    'on its side, the notices of the vault give way to the keyboard',
    (tester) async {
      core
        ..needsPassword = true
        ..damaged = const [
          QuarantineView(
            key: 'row:a',
            kind: QuarantineKind.record,
            damage: DamageKind.unauthenticated,
            name: 'a',
          ),
        ];
      await startPhone(tester, ref, size: landscape, home: const VaultHome());
      await tester.pump(const Duration(milliseconds: 100));
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
      await tester.pump(const Duration(milliseconds: 100));
      final pane = tester.state(find.byType(TerminalPane));
      expect(find.byType(VaultReminder), findsOneWidget);
      expect(find.byType(QuarantineNotice), findsOneWidget);
      await raiseKeyboard(tester, 210);
      expect(find.byType(VaultReminder), findsNothing);
      expect(find.byType(QuarantineNotice), findsNothing);
      // With them, no line was left.
      expect(
        tester.widget<TerminalGrid>(find.byType(TerminalGrid)).rows,
        greaterThanOrEqualTo(4),
      );
      expect(tester.state(find.byType(TerminalPane)), same(pane));
      // They were not closed: only put off.
      await raiseKeyboard(tester, 0);
      expect(find.byType(VaultReminder), findsOneWidget);
      expect(find.byType(QuarantineNotice), findsOneWidget);
      expect(tester.state(find.byType(TerminalPane)), same(pane));
      // Upright there is room for both.
      await turnPhone(tester, portrait);
      await raiseKeyboard(tester, 300);
      expect(find.byType(VaultReminder), findsOneWidget);
      await endPhone(tester);
    },
  );

  testWidgets('upright, the keyboard takes no bar away', (tester) async {
    await startPhone(tester, ref);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    await raiseKeyboard(tester, 300);
    expect(key('mobile.topBar'), findsOneWidget);
    expect(find.byType(StatusBar), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets("the bar's last key opens the keyboard, or closes it", (
    tester,
  ) async {
    await startPhone(tester, ref);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    KeyBar bar() => tester.widget(find.byType(KeyBar));
    expect(bar().keyboard, isFalse);
    await raiseKeyboard(tester, 300);
    expect(bar().keyboard, isTrue);
    await endPhone(tester);
  });

  testWidgets('no shortcuts in the status bar of a phone', (tester) async {
    await startPhone(tester, ref, size: landscape);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    core.lastEvents.add(sftpConnected);
    await tester.pump(const Duration(milliseconds: 100));
    // Wide enough on its side to write its actions out.
    expect(key('status.snippets'), findsOneWidget);
    expect(find.textContaining('Snippets'), findsOneWidget);
    expect(find.textContaining('⇧'), findsNothing);
    expect(find.textContaining('Mayús'), findsNothing);
    await endPhone(tester);
  });

  testWidgets('the drawer fits a phone on its side', (tester) async {
    await startPhone(tester, ref, size: landscape);
    await tester.tap(key('mobile.menu'));
    await tester.pumpAndSettle();
    expect(key('mobile.drawer'), findsOneWidget);
    await endPhone(tester);
  });

  for (final size in [tablet, const Size(600, 960), const Size(960, 600)]) {
    testWidgets('a tablet of ${size.width}×${size.height} keeps the window, '
        'with the keys under a session', (tester) async {
      await startPhone(tester, ref, size: size);
      expect(find.byType(TabStrip), findsOneWidget);
      expect(key('mobile.topBar'), findsNothing);
      expect(key('keyBar'), findsNothing);
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(key('keyBar'), findsOneWidget);
      await endPhone(tester);
    });
  }

  testWidgets('a tablet keeps its keys clear of its own bars', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
    await startPhone(tester, ref, size: tablet);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getBottomLeft(key('keyBar')).dy, tablet.height - 20);
    expect(tester.getTopLeft(find.byType(TabStrip)).dy, 24);
    await endPhone(tester);
  });

  testWidgets('a new pane offers no terminal of the phone itself', (
    tester,
  ) async {
    await startPhone(tester, ref);
    final tabs = ref.read(tabsProvider.notifier)
      ..openHost(phoneHost('h1', 'web-1'))
      ..split(Axis.vertical);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('web-1'), findsWidgets);
    expect(find.text('Terminal local'), findsNothing);
    // Nor by another way: the host of the pane it was split from is gone.
    final tab = ref.read(tabsProvider).current! as SessionTab;
    tabs.fillPane(tab, tab.panes.active);
    expect(tab.panes.active.controller, isNull);
    await endPhone(tester);
  });

  testWidgets('a computer has no key bar', (tester) async {
    Device.debugMobile = false;
    await startPhone(tester, ref, size: tablet);
    ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(key('keyBar'), findsNothing);
    await endPhone(tester);
  });
}
