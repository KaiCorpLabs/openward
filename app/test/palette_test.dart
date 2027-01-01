import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/match.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/palette/command_palette.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/themes.dart';

import 'address_fake.dart';
import 'fakes.dart';

HostView _host(String id, String label, {int? favorite, String? address}) =>
    HostView(
      id: id,
      label: label,
      address: address ?? '$label.example.com',
      tags: const [],
      user: 'deploy',
      port: 22,
      protocol: ProtocolKind.ssh,
      terminalScheme: '',
      startupSnippet: '',
      favorite: favorite,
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
}
