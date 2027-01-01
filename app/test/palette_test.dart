import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/match.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/palette/command_palette.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/keys.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/widgets.dart';

import 'address_fake.dart';
import 'fakes.dart';

HostView _host(
  String id,
  String label, {
  int? favorite,
  String? address,
  EnvironmentView? environment,
}) => HostView(
  id: id,
  label: label,
  address: address ?? '$label.example.com',
  tags: const [],
  user: 'deploy',
  port: 22,
  environment: environment,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
  favorite: favorite,
);

class _Session extends FakeSession {
  int cleared = 0;
  @override
  void clearHistory() => cleared++;
}

class _Core extends FakeVaelik {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = _Session();
    sessions.add(s);
    return s;
  }
}

const _overMosh = ConnectedView(
  protocol: ProtocolKind.ssh,
  mosh: true,
  host: 'web-1.example.com',
  port: 22,
  kex: '',
  postQuantum: true,
  cipher: '',
  hostKeyAlgorithm: '',
  fingerprint: '',
  trust: TrustKind.known,
  ca: '',
  hops: 1,
  connectMs: 42,
);

/// The palette over an empty window; `closed` ends once what was picked ran.
Future<({Future<void> closed})> _open(
  WidgetTester tester,
  ProviderContainer container,
) async {
  late WidgetRef ref;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const Scaffold();
          },
        ),
      ),
    ),
  );
  final context = tester.element(find.byType(Scaffold));
  final closed = showCommandPalette(context, ref);
  await tester.pumpAndSettle();
  return (closed: closed);
}

void main() {
  setUpAll(initAddresses);

  test('the start, a word, anywhere, then the letters in order', () {
    expect(matchScore('web-1', ''), 0);
    expect(matchScore('Web-1', 'web'), 0);
    expect(matchScore('prod-web', 'web'), 1);
    expect(matchScore('db.example.com', 'example'), 1);
    expect(matchScore('cobweb', 'web'), 2);
    expect(matchScore('bastion', 'btn'), 3);
    expect(matchScore('bastion', 'b'), 0);
    expect(matchScore('bastion', 'x'), isNull);
    expect(matchScore('bastion', 'nb'), isNull, reason: 'out of order');
  });

  testWidgets('typed: matching hosts and tabs; `>` only actions; a pick '
      'runs once the palette is gone', (tester) async {
    final app = FakeVaelik()
      ..hostList = [
        _host('h1', 'web-1'),
        _host('h2', 'db-main', favorite: 0),
        _host('h3', 'prod-web'),
      ];
    final container = fakeContainer(app);
    container.read(tabsProvider.notifier).openPage(PageKind.settings);
    final done = await _open(tester, container);
    final query = find.byKey(const ValueKey('palette.query'));
    expect(query, findsOneWidget);
    // Before typing: the favorite, not every host.
    expect(find.byKey(const ValueKey('palette.host.db-main')), findsOneWidget);
    expect(find.byKey(const ValueKey('palette.host.web-1')), findsNothing);

    await tester.enterText(query, 'web');
    await tester.pumpAndSettle();
    final web1 = tester.getTopLeft(
      find.byKey(const ValueKey('palette.host.web-1')),
    );
    final prod = tester.getTopLeft(
      find.byKey(const ValueKey('palette.host.prod-web')),
    );
    expect(web1.dy, lessThan(prod.dy), reason: 'the start before a word');
    expect(find.byKey(const ValueKey('palette.host.db-main')), findsNothing);

    await tester.enterText(query, '>');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('palette.host.web-1')), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('palette.action.'),
      ),
      findsWidgets,
    );

    // A host picked: its tab opens, connecting, once the palette closed.
    await tester.enterText(query, 'prod');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await done.closed;
    expect(query, findsNothing);
    expect(app.calls, contains('connect h3'));
    expect(container.read(tabsProvider).current, isA<SessionTab>());
  });

  final query = find.byKey(const ValueKey('palette.query'));
  Finder entry(String name) => find.byKey(ValueKey('palette.$name'));

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(query, text);
    await tester.pumpAndSettle();
  }

  testWidgets('an action that has the word goes before a host that only has '
      'its letters', (tester) async {
    final app = FakeVaelik()..hostList = [_host('h1', 'the-server-main')];
    final container = fakeContainer(app);
    final palette = await _open(tester, container);
    await type(tester, 'term');
    expect(entry('action.Abrir un terminal local'), findsOneWidget);
    expect(entry('host.the-server-main'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await palette.closed;
    expect(app.calls, [endsWith('local')]);
  });

  testWidgets('scattered letters find a host when nothing else matches', (
    tester,
  ) async {
    final app = FakeVaelik()..hostList = [_host('h1', 'the-server-main')];
    await _open(tester, fakeContainer(app));
    await type(tester, 'tsvmn');
    expect(entry('host.the-server-main'), findsOneWidget);
  });

  testWidgets('a new host is found by the name that its button has', (
    tester,
  ) async {
    await _open(tester, fakeContainer(FakeVaelik()));
    await type(tester, 'nuevo host');
    expect(entry('action.Nuevo host'), findsOneWidget);
  });

  testWidgets('among those that match as well, hosts go before actions', (
    tester,
  ) async {
    final app = FakeVaelik()..hostList = [_host('h1', 'terminator')];
    await _open(tester, fakeContainer(app));
    await type(tester, 'term');
    expect(
      tester.getTopLeft(entry('host.terminator')).dy,
      lessThan(tester.getTopLeft(entry('action.Abrir un terminal local')).dy),
    );
  });

  testWidgets('a whole address goes before the host it is the start of', (
    tester,
  ) async {
    final app = FakeVaelik()
      ..hostList = [_host('h1', 'bd-prod', address: '10.0.0.50')];
    final container = fakeContainer(app);
    var palette = await _open(tester, container);
    await type(tester, '10.0.0.5');
    expect(
      tester.getTopLeft(entry('action.Conectar a 10.0.0.5')).dy,
      lessThan(tester.getTopLeft(entry('host.bd-prod')).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await palette.closed;
    expect(app.calls, ['connect 10.0.0.5']);

    // The one of the host is the host.
    app.calls.clear();
    container.read(tabsProvider.notifier).close(0);
    await tester.pumpAndSettle();
    palette = await _open(tester, container);
    await type(tester, '10.0.0.50');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await palette.closed;
    expect(app.calls, ['connect h1']);
  });

  testWidgets('a whole address goes to its host, and not to what is open or '
      'was used on a longer one', (tester) async {
    final app = FakeVaelik()
      ..hostList = [
        _host('h1', 'web', address: '10.0.0.5'),
        _host('h2', 'bd-prod', address: '10.0.0.50'),
      ];
    final container = fakeContainer(app);
    container
        .read(recentProvider.notifier)
        .add('address:10.0.0.51', '10.0.0.51');
    final tabs = container.read(tabsProvider.notifier)
      ..openHost(app.hostList.last);
    app.calls.clear();
    var palette = await _open(tester, container);
    await type(tester, '10.0.0.5');
    expect(entry('tab.bd-prod'), findsOneWidget);
    expect(entry('recent.10.0.0.51'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await palette.closed;
    expect(app.calls, ['connect h1']);

    // Open already, it is its tab.
    app.calls.clear();
    tabs.select(0);
    palette = await _open(tester, container);
    await type(tester, '10.0.0.5');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await palette.closed;
    expect(app.calls, isEmpty);
    expect(container.read(tabsProvider).currentSession?.hostId, 'h1');
  });

  testWidgets('an address used before keeps a colon in its user', (
    tester,
  ) async {
    final container = fakeContainer(FakeVaelik());
    container
        .read(recentProvider.notifier)
        .add('address:admin:web@warpgate', 'admin:web@warpgate');
    await _open(tester, container);
    expect(entry('recent.admin:web@warpgate'), findsOneWidget);
    await type(tester, 'warpgate');
    expect(entry('recent.admin:web@warpgate'), findsOneWidget);
  });

  testWidgets('a name with no dot is an address when no host has it', (
    tester,
  ) async {
    final app = FakeVaelik()..hostList = [_host('h1', 'web-1')];
    await _open(tester, fakeContainer(app));
    await type(tester, 'nasbox');
    expect(entry('action.Conectar a nasbox'), findsOneWidget);
    await type(tester, 'web');
    expect(entry('host.web-1'), findsOneWidget);
    expect(entry('action.Conectar a web'), findsNothing);
    // With its protocol, however it is written.
    await type(tester, 'ssh://deploy@nasbox');
    expect(entry('action.Conectar a deploy@nasbox'), findsOneWidget);
  });

  testWidgets('the arrows keep the row in view, with large text and rows for '
      'a finger', (tester) async {
    Device.debugMobile = true;
    addTearDown(() => Device.debugMobile = null);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    String name(int i) => 'web-${'$i'.padLeft(2, '0')}';
    final app = FakeVaelik()
      ..hostList = [for (var i = 1; i <= 30; i++) _host('h$i', name(i))];
    await _open(tester, fakeContainer(app));
    await type(tester, 'web');

    Future<void> press(LogicalKeyboardKey key, int times) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
      await tester.pump();
    }

    void inView(int i) {
      final row = entry('host.${name(i)}');
      expect(row, findsOneWidget);
      final list = tester.getRect(
        find.ancestor(of: row, matching: find.byType(Scrollable)).first,
      );
      final at = tester.getRect(row);
      expect(at.top, greaterThanOrEqualTo(list.top - 0.01));
      expect(at.bottom, lessThanOrEqualTo(list.bottom + 0.01));
    }

    await press(LogicalKeyboardKey.arrowDown, 24);
    inView(25);
    await press(LogicalKeyboardKey.arrowUp, 20);
    inView(5);
    // Round from the first to the last, and back.
    await press(LogicalKeyboardKey.arrowUp, 5);
    inView(30);
    await press(LogicalKeyboardKey.arrowDown, 1);
    inView(1);
  });

  /// Picks the action that `text` finds, and waits until it has run.
  Future<void> run(
    WidgetTester tester,
    ProviderContainer container,
    String text,
  ) async {
    final palette = await _open(tester, container);
    await type(tester, '>$text');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await palette.closed;
  }

  group('the tab in front', () {
    final l = AppLocalizationsEs();
    late _Core app;
    late ProviderContainer container;
    late TabsNotifier tabs;
    TabsState state() => container.read(tabsProvider);

    /// A page, and a tab on web-1 in front.
    SessionTab start() {
      app = _Core()..hostList = [_host('h1', 'web-1'), _host('h2', 'db-main')];
      container = fakeContainer(app);
      tabs = container.read(tabsProvider.notifier)
        ..openPage(PageKind.settings)
        ..openHost(app.hostList.first);
      return state().current! as SessionTab;
    }

    /// The same with db-main on its right, which has the keyboard.
    SessionTab startSplit() {
      final tab = start();
      tabs.split(Axis.horizontal);
      tabs.fillPane(tab, tab.panes.active, host: app.hostList.last);
      return tab;
    }

    List<String?> inPanes(SessionTab tab) => [
      for (final p in tab.panes.leaves) p.controller?.label,
    ];

    testWidgets('has what its menu does, and with one pane nothing of '
        'several', (tester) async {
      start();
      await _open(tester, container);
      await type(tester, '>');
      for (final there in [
        l.paletteRenameTab,
        l.paletteDuplicateTab,
        l.closeTab,
        l.paletteCloseOtherTabs,
        l.openOtherHere,
        l.clearScrollback,
      ]) {
        expect(entry('action.$there'), findsOneWidget, reason: there);
      }
      for (final not in [
        l.closePane,
        l.maximizePane,
        l.equalizePanes,
        l.growPane,
        l.shrinkPane,
        l.swapWith('web-1'),
        l.moveToNewTab,
        l.separatePanes,
      ]) {
        expect(entry('action.$not'), findsNothing, reason: not);
      }
    });

    testWidgets('typing in several panes is found by its old name too, which '
        'is not shown', (tester) async {
      start();
      await _open(tester, container);
      await type(tester, 'broadcast');
      expect(entry('action.${l.paletteBroadcast}'), findsOneWidget);
      expect(
        find.descendant(
          of: entry('action.${l.paletteBroadcast}'),
          matching: find.textContaining('roadcast', findRichText: true),
        ),
        findsNothing,
      );
    });

    testWidgets('a page has only how to close it, and the others', (
      tester,
    ) async {
      start();
      tabs.select(0);
      await _open(tester, container);
      await type(tester, '>');
      expect(entry('action.${l.closeTab}'), findsOneWidget);
      expect(entry('action.${l.paletteCloseOtherTabs}'), findsOneWidget);
      expect(entry('action.${l.paletteRenameTab}'), findsNothing);
      expect(entry('action.${l.paletteDuplicateTab}'), findsNothing);
    });

    testWidgets('is renamed and duplicated, and the others closed', (
      tester,
    ) async {
      final tab = start();
      await run(tester, container, 'renombrar');
      await tester.enterText(find.byType(TextField), 'la web');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(tab.controller!.displayTitle, 'la web');

      await run(tester, container, 'duplicar');
      expect(app.calls, ['connect h1', 'connect h1']);
      expect(state().tabs, hasLength(3));
      expect(state().active, 2);

      tabs.select(1);
      await run(tester, container, 'cerrar las dem');
      expect(state().tabs, [same(tab)]);
    });

    testWidgets('one that closes with the palette open leaves its action to '
        'no other', (tester) async {
      start();
      tabs.openHost(app.hostList.last);
      final palette = await _open(tester, container);
      await type(tester, '>duplicar');
      tabs.close(2);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await palette.closed;
      expect(app.calls, ['connect h1', 'connect h2']);
      expect(state().tabs, hasLength(2));
    });

    testWidgets('one that closes with the palette open does not have the '
        'next one closed', (tester) async {
      start();
      tabs
        ..openHost(app.hostList.last)
        ..select(1);
      final palette = await _open(tester, container);
      await type(tester, '>cerrar la pes');
      tabs.close(1);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await palette.closed;
      expect(state().tabs, hasLength(2));
      expect(state().currentSession?.hostId, 'h2');
    });

    testWidgets('a pane that closes with the palette open does not have the '
        'other one closed', (tester) async {
      final tab = startSplit();
      final palette = await _open(tester, container);
      await type(tester, '>cerrar el panel');
      tabs.closePane(tab, tab.panes.active);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await palette.closed;
      expect(state().current, same(tab));
      expect(inPanes(tab), ['web-1']);
    });

    testWidgets('another is picked though one before it closes', (
      tester,
    ) async {
      start();
      tabs
        ..openHost(app.hostList.last)
        ..select(1);
      final palette = await _open(tester, container);
      await type(tester, 'db-main');
      tabs.close(0);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await palette.closed;
      expect(app.calls, ['connect h1', 'connect h2']);
      expect(state().currentSession?.hostId, 'h2');
    });

    testWidgets('its panes change size, and the one shown alone goes back', (
      tester,
    ) async {
      final tab = startSplit();
      final split = tab.panes.root as PaneSplit;
      await run(tester, container, 'agrandar');
      expect(split.ratio, closeTo(0.45, 1e-9));
      await run(tester, container, 'encoger');
      expect(split.ratio, closeTo(0.5, 1e-9));
      tabs.growPane(0.2);
      await run(tester, container, 'igualar');
      expect(split.ratio, closeTo(0.5, 1e-9));

      await run(tester, container, 'maximizar');
      expect(tab.panes.maximized, same(tab.panes.active));
      await _open(tester, container);
      await type(tester, '>');
      expect(entry('action.${l.maximizePane}'), findsNothing);
      expect(entry('action.${l.growPane}'), findsNothing);
      await type(tester, '>volver');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tab.panes.maximized, isNull);
    });

    testWidgets('its panes change places, and get tabs of their own', (
      tester,
    ) async {
      final tab = startSplit();
      await run(tester, container, 'intercambiar con web');
      expect(inPanes(tab), ['db-main', 'web-1']);
      await run(tester, container, 'mover a una');
      expect(inPanes(tab), ['web-1']);
      expect(state().tabs, hasLength(3));
      expect(inPanes(state().current! as SessionTab), ['db-main']);

      tabs
        ..select(1)
        ..splitWith(other: state().tabs[2]);
      expect(inPanes(tab), ['web-1', 'db-main']);
      await run(tester, container, 'separar');
      expect(inPanes(tab), ['db-main'], reason: 'the active one stays');
      expect(state().tabs, hasLength(3));

      await run(tester, container, 'abrir otra');
      expect(inPanes(tab), [null]);
      expect(state().tabs, hasLength(4));
    });

    testWidgets('split, its pane closes, or all of it', (tester) async {
      final tab = startSplit();
      await run(tester, container, 'cerrar el panel');
      expect(inPanes(tab), ['web-1']);
      tabs.split(Axis.horizontal);
      await run(tester, container, 'cerrar la pes');
      expect(state().tabs, hasLength(1));
      expect(state().current, isA<PageTab>());
    });

    testWidgets('closing one that is up on a marked host asks first', (
      tester,
    ) async {
      start();
      app.hostList = [
        _host(
          'h1',
          'web-1',
          environment: const EnvironmentView(
            name: 'Clientes',
            short: 'cli',
            color: 'red',
          ),
        ),
      ];
      container.read(libraryProvider.notifier).refresh();
      state().currentSession!.phase = Phase.connected;
      await run(tester, container, 'cerrar la pes');
      expect(find.text(l.closeMarkedOne('web-1')), findsOneWidget);
      expect(state().tabs, hasLength(2));
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(state().tabs, hasLength(1));
    });

    testWidgets('its scrollback is cleared, but not over Mosh, which keeps '
        'none', (tester) async {
      final session = start().controller!;
      await run(tester, container, 'limpiar');
      expect((app.sessions.single as _Session).cleared, 1);
      session
        ..phase = Phase.connected
        ..connected = _overMosh;
      await _open(tester, container);
      await type(tester, '>');
      expect(entry('action.${l.clearScrollback}'), findsNothing);
    });
  });

  for (final (mac, first, last, down, lock, equal, grow) in [
    (true, '⌘1', '⌘9', '⌘⇧D', '⌘L', '⌘⌥=', '⌘⌥⇧→'),
    (
      false,
      'Ctrl+Alt+1',
      'Ctrl+Alt+9',
      'Ctrl+Mayús+E',
      'Ctrl+Mayús+Alt+L',
      null,
      'Ctrl+Mayús+Alt+→',
    ),
  ]) {
    testWidgets("the keys shown are a ${mac ? 'Mac' : 'PC'}'s", (tester) async {
      addTearDown(() => macShortcuts = isApple);
      final l = AppLocalizationsEs();
      final app = FakeVaelik()..security = securityView(VaultPhase.unlocked);
      final container = fakeContainer(app);
      container
          .read(settingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              shortcutProfile: mac ? ShortcutProfile.mac : ShortcutProfile.pc,
            ),
          );
      final tabs = container.read(tabsProvider.notifier)
        ..openPage(PageKind.settings);
      for (var i = 0; i < 8; i++) {
        tabs.openLocal();
      }
      final palette = await _open(tester, container);
      String? shown(Finder row) => tester
          .widgetList<KeyCap>(
            find.descendant(of: row, matching: find.byType(KeyCap)),
          )
          .firstOrNull
          ?.keys;
      final rows = find.byWidgetPredicate(
        (w) => switch (w.key) {
          ValueKey(:final String value) => value.startsWith('palette.tab.'),
          _ => false,
        },
      );
      expect(rows, findsNWidgets(9));
      expect(shown(rows.first), first);
      expect(shown(rows.last), last);

      await type(tester, '>');
      expect(shown(entry('action.${l.splitDown}')), down);
      expect(shown(entry('action.${l.paletteLockVault}')), lock);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await palette.closed;

      tabs.split(Axis.horizontal);
      await _open(tester, container);
      await type(tester, '>');
      expect(shown(entry('action.${l.equalizePanes}')), equal);
      expect(shown(entry('action.${l.growPane}')), grow);
    });
  }
}
