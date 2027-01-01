// The sidebar's library folds, the «+» of the tabs goes to the hosts, and
// their page opens a terminal of this machine.
import 'dart:convert';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart' show libraryProvider;
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/hosts/hosts_page.dart';
import 'package:vaelik/hosts/sidebar.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart' show GroupView;
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/keys.dart' show macShortcuts;
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart' show OwSize;
import 'package:vaelik/ui/widgets.dart' show KeyCap;
import 'package:vaelik/ui/wolf.dart';

import 'lock_fakes.dart' show logEntry;
import 'phone.dart';
import 'tunnels_test.dart' show tunnel;

class _Core extends PhoneCore {
  List<LogEntry> logList = const [];
  @override
  List<LogEntry> logs() => logList;
}

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String k) => find.byKey(ValueKey(k));

  late _Core core;
  late ProviderContainer ref;
  setUp(() {
    Device.debugMobile = false;
    core = _Core()..hostList = [phoneHost('h1', 'web-1')];
    ref = phoneContainer(core);
  });

  group('the library', () {
    late FocusNode focus;
    setUp(() => focus = FocusNode());
    tearDown(() => focus.dispose());

    Future<void> show(
      WidgetTester tester, {
      Size size = tablet,
      double width = 260,
    }) => startPhone(
      tester,
      ref,
      size: size,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: Sidebar(searchFocus: focus),
          ),
        ),
      ),
    );

    testWidgets('the search over it has an edge to be seen', (tester) async {
      await show(tester);
      final field = tester.widget<TextField>(key('sidebar.search'));
      expect(
        field.decoration!.enabledBorder!.borderSide.color,
        OwThemes.grafito.colors.control,
      );
      await endPhone(tester);
    });

    testWidgets('folds to its title and leaves its room, also the next time', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await show(tester);
      double hosts() => tester.getTopLeft(key('sidebar.hosts')).dy;
      final open = hosts();
      expect(key('library.keys'), findsOneWidget);
      expect(
        tester.getSemantics(key('sidebar.library')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );

      await tester.tap(key('sidebar.library'));
      await tester.pump();
      expect(key('library.keys'), findsNothing);
      expect(key('sidebar.library'), findsOneWidget);
      // At least its four rows of two.
      expect(hosts() - open, greaterThanOrEqualTo(4 * 28));
      expect(
        tester.getSemantics(key('sidebar.library')),
        isSemantics(hasExpandedState: true, isExpanded: false),
      );

      // As it was left, in the settings and in another window.
      final saved =
          jsonDecode(ref.read(settingsFileProvider).readAsStringSync()) as Map;
      expect(saved['library_folded'], isTrue);
      await endPhone(tester);
      await show(tester);
      expect(key('library.keys'), findsNothing);

      await tester.tap(key('sidebar.library'));
      await tester.pump();
      expect(key('library.keys'), findsOneWidget);
      expect(hosts(), open);
      expect(ref.read(settingsProvider).libraryFolded, isFalse);
      semantics.dispose();
      await endPhone(tester);
    });

    testWidgets('how many hosts there are goes before their shortcut', (
      tester,
    ) async {
      // The long one: «Ctrl+Mayús+H».
      final was = macShortcuts;
      macShortcuts = false;
      addTearDown(() => macShortcuts = was);
      core
        ..hostList = [for (var i = 0; i < 4; i++) phoneHost('h$i', 'web-$i')]
        ..groupList = const [GroupView(id: 'g', name: 'prod')];
      ref.read(libraryProvider.notifier).refresh();
      Finder inEntry(Finder what) =>
          find.descendant(of: key('sidebar.hosts'), matching: what);
      for (final (width, shortcut) in [(260.0, false), (420.0, true)]) {
        await show(tester, width: width);
        final summary = tester.renderObject<RenderParagraph>(
          inEntry(find.text(es.hostsSummary(4, 1))),
        );
        expect(summary.didExceedMaxLines, isFalse, reason: 'at $width');
        expect(
          inEntry(find.byType(KeyCap)),
          shortcut ? findsOneWidget : findsNothing,
          reason: 'at $width',
        );
        await endPhone(tester);
      }
    });

    testWidgets('the menu of an open tab closes that one, though another '
        'went meanwhile', (tester) async {
      final tabs = ref.read(tabsProvider.notifier);
      for (final (i, name) in ['a', 'b', 'c'].indexed) {
        tabs
          ..openLocal()
          ..rename(i, name);
      }
      List<String> names() => [
        for (final t in ref.read(tabsProvider).tabs)
          (t as SessionTab).controller!.displayTitle,
      ];
      await show(tester);
      // The last one: its row goes as the others move up.
      await tester.tap(key('sidebar.open.c'), buttons: kSecondaryButton);
      // One starts the menu, the other gives it time to open.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      tabs.close(0);
      await tester.pump();
      await tester.tap(find.text(es.closeTab));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(names(), ['b']);
      tabs.close(0);
      await endPhone(tester);
    });

    testWidgets('folded, it still says that a tunnel is open', (tester) async {
      core.tunnelList = [tunnel(TunnelKind.local, state: TunnelStateKind.open)];
      await show(tester);
      expect(find.text(es.openCount(1)), findsNothing);
      await tester.tap(key('sidebar.library'));
      await tester.pump();
      expect(find.text(es.openCount(1)), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('folded, what is being recorded does not pass for a tunnel', (
      tester,
    ) async {
      core.logList = [logEntry('1', end: LogEnd.open)];
      await show(tester);
      await tester.tap(key('sidebar.library'));
      await tester.pump();
      expect(find.text(es.openCount(1)), findsNothing);
      await endPhone(tester);
    });

    // The smallest window, with the text twice as large (the test font is
    // twice as wide as a real one).
    Future<void> showLow(WidgetTester tester) => startPhone(
      tester,
      ref,
      size: const Size(760, 480),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 420, child: Sidebar(searchFocus: focus)),
            ),
          ),
        ),
      ),
    );

    testWidgets('in a low window Tab goes through all that scrolls, and then '
        'to the buttons', (tester) async {
      await showLow(tester);
      focus.requestFocus();
      await tester.pump();
      final keys = <String>{};

      /// From the search and back to it: whether each stop scrolls.
      Future<List<bool>> round({bool back = false}) async {
        final went = <bool>[];
        for (var i = 0; i < 60; i++) {
          if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          if (focus.hasPrimaryFocus) return went;
          final at = primaryFocus!.context!;
          went.add(at.findAncestorWidgetOfExactType<ListView>() != null);
          at.visitAncestorElements((e) {
            if (e.widget.key case ValueKey<String>(:final value)) {
              keys.add(value);
            }
            return true;
          });
        }
        fail('it never comes round: $went');
      }

      // «Nuevo host», the menu, the settings and the one that folds it.
      const buttons = [false, false, false, false];
      final down = await round();
      expect(keys, containsAll(['sidebar.hosts', 'library.logs']));
      expect(down, [...List.filled(down.length - 4, true), ...buttons]);
      // Now what is over the view is behind the search.
      final again = await round();
      expect(again, [...List.filled(again.length - 4, true), ...buttons]);
      final up = await round(back: true);
      expect(up, [...buttons, ...List.filled(up.length - 4, true)]);
      await endPhone(tester);
    });

    testWidgets('in a low window it scrolls with the rest', (tester) async {
      await showLow(tester);
      await tester.dragUntilVisible(
        key('library.logs'),
        find.byType(ListView),
        const Offset(0, -60),
      );
      expect(key('sidebar.fold'), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('in the drawer of a very small phone too', (tester) async {
      Device.debugMobile = true;
      // Under its status bar.
      tester.view.padding = const FakeViewPadding(top: 20);
      await startPhone(tester, ref, size: const Size(320, 568));
      await tester.tap(key('mobile.menu'));
      await tester.pumpAndSettle();
      final drawer = find.descendant(
        of: key('mobile.drawer'),
        matching: find.byType(ListView),
      );
      // What is open and the favorites have more than half of it.
      expect(tester.getSize(drawer).height, greaterThan(568 / 2));
      await tester.dragUntilVisible(
        key('library.logs'),
        drawer,
        const Offset(0, -60),
      );
      await endPhone(tester);
    });

    testWidgets('on a tablet with its keyboard up, a search has room', (
      tester,
    ) async {
      Device.debugMobile = true;
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await startPhone(tester, ref, size: const Size(1280, 800));
      final sidebar = find.byType(Sidebar);
      await tester.enterText(
        find.descendant(of: sidebar, matching: find.byType(EditableText)),
        'web',
      );
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: sidebar,
        matching: find.byType(ListView),
      );
      expect(tester.getSize(list).height, greaterThan(200));
      expect(
        find.descendant(of: list, matching: find.text('web-1')),
        findsOneWidget,
      );
      await endPhone(tester);
    });

    for (final typed in ['web', 'zzz']) {
      testWidgets('with little height it is under what «$typed» finds', (
        tester,
      ) async {
        Device.debugMobile = true;
        await startPhone(tester, ref, size: const Size(320, 568));
        await tester.tap(key('mobile.menu'));
        await tester.pumpAndSettle();
        final drawer = key('mobile.drawer');
        await tester.enterText(
          find.descendant(of: drawer, matching: find.byType(EditableText)),
          typed,
        );
        await tester.pumpAndSettle();
        await tester.dragUntilVisible(
          key('library.logs'),
          find.descendant(of: drawer, matching: find.byType(ListView)),
          const Offset(0, -60),
        );
        await endPhone(tester);
      });
    }

    testWidgets('its title is enough for a finger', (tester) async {
      Device.debugMobile = true;
      await show(tester);
      final title = tester.getSize(key('sidebar.library'));
      expect(title.height, greaterThanOrEqualTo(OwSize.touch));
      await endPhone(tester);
    });
  });

  for (final mobile in [false, true]) {
    testWidgets('«+» goes to the hosts on a ${mobile ? 'tablet' : 'computer'}, '
        'and to the same tab the next time', (tester) async {
      Device.debugMobile = mobile;
      await startPhone(tester, ref, size: tablet);
      final tabs = ref.read(tabsProvider.notifier);
      expect(
        tester.widget<IconButton>(key('tabs.new')).tooltip,
        startsWith(es.openHosts),
      );
      await tester.tap(key('tabs.new'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(HostsPage), findsOneWidget);
      expect(core.sessions, isEmpty, reason: 'no terminal of its own');

      tabs.openHost(phoneHost('h1', 'web-1'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(HostsPage), findsNothing);
      await tester.tap(key('tabs.new'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(HostsPage), findsOneWidget);
      expect(ref.read(tabsProvider).tabs, hasLength(2));
      tabs.close(1);
      await endPhone(tester);
    });
  }

  group('the page of the hosts', () {
    Future<void> show(WidgetTester tester, Size size) => startPhone(
      tester,
      ref,
      size: size,
      home: const Scaffold(body: HostsPage()),
    );

    for (final size in [tablet, const Size(760, 480)]) {
      testWidgets('with no hosts yet, it has the wolf, in $size', (
        tester,
      ) async {
        core.hostList = [];
        await startPhone(tester, ref, size: size);
        await tester.tap(key('tabs.new'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          tester.widget<Wolf>(find.byType(Wolf)).pose,
          WolfPose.calm,
          reason: 'one on the page, none in the sidebar beside it',
        );
        expect(
          find.descendant(
            of: find.byType(HostsPage),
            matching: find.text(es.noHostsTitle),
          ),
          findsOneWidget,
        );
        await endPhone(tester);
      });
    }

    testWidgets('opens a terminal of this machine', (tester) async {
      await show(tester, tablet);
      await tester.tap(key('hosts.local'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.sessions, hasLength(1));
      final tab = ref.read(tabsProvider).current;
      expect(tab, isA<SessionTab>());
      expect((tab! as SessionTab).panes.active.controller!.hostId, isNull);
      ref.read(tabsProvider.notifier).close(0);
      await endPhone(tester);
    });

    testWidgets('has none to open on a phone or a tablet', (tester) async {
      Device.debugMobile = true;
      await show(tester, tablet);
      expect(key('hosts.new'), findsOneWidget);
      expect(key('hosts.local'), findsNothing);
      await endPhone(tester);
      await show(tester, portrait);
      expect(key('hosts.new'), findsOneWidget);
      expect(key('hosts.local'), findsNothing);
      await endPhone(tester);
    });

    testWidgets('keeps every button as the room goes, and the texts of the '
        'main ones the longest', (tester) async {
      await show(tester, const Size(1100, 800));
      bool says(String button, String text) => tester.any(
        find.descendant(of: key(button), matching: find.text(text)),
      );
      final seen = <(bool, bool, bool)>{};
      // From a large window to the smallest beside the widest sidebar. An
      // overflow fails the test by itself.
      for (var width = 1100.0; width >= 330; width -= 10) {
        await turnPhone(tester, Size(width, 800));
        for (final k in ['local', 'import', 'newGroup', 'new']) {
          expect(key('hosts.$k'), findsOneWidget, reason: '$k at $width');
        }
        final row = (
          says('hosts.import', es.importEllipsis),
          says('hosts.local', es.localTerminal),
          says('hosts.new', es.newHost),
        );
        expect(says('hosts.newGroup', es.newGroup), row.$1);
        seen.add(row);
      }
      expect(seen, containsAll([(true, true, true), (false, true, true)]));
      // Never the lesser ones' without the others'.
      expect(seen, isNot(contains((true, false, true))));
      expect(seen, isNot(contains((true, true, false))));
      expect(seen, isNot(contains((false, true, false))));
      await endPhone(tester);
    });

    testWidgets('with very large text, its name goes over the buttons', (
      tester,
    ) async {
      await startPhone(
        tester,
        ref,
        size: const Size(334, 800),
        // Twice the size: the test font is twice as wide as a real one.
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1)),
            child: const Scaffold(body: HostsPage()),
          ),
        ),
      );
      expect(
        tester.getTopLeft(key('hosts.local')).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.text(es.hosts)).dy),
      );
      expect(key('hosts.new'), findsOneWidget);
      await endPhone(tester);
    });
  });
}
