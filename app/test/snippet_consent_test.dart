import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart' show appMessenger, appNavigator;
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/snippets/run_on_hosts.dart';
import 'package:vaelik/snippets/snippets.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

// The renderer is native and tested there. These tests exercise consent and
// delivery with opaque output, including output that changes after review.
class _Renderer extends Fake implements RustLibApi {
  String output = '';

  /// What the last one was filled in with.
  Map<String, String> values = {};
  @override
  String crateApiSnippetsRenderSnippet({
    required String script,
    required List<SnippetValue> values,
  }) {
    this.values = {for (final v in values) v.name: v.value};
    return output;
  }
}

SnippetView _snippet({
  bool imported = true,
  List<String> builtins = const [],
  List<String> asked = const [],
  List<SnippetValue> defaults = const [],
  bool typeOnly = false,
}) => SnippetView(
  id: 's1',
  rev: BigInt.one,
  spec: SnippetSpec(
    label: 'Status',
    script: 'opaque template',
    defaults: defaults,
    typeOnly: typeOnly,
  ),
  variables: SnippetVariables(asked: asked, builtins: builtins),
  requiresReview: imported,
);

HostView _host(String id, {ProtocolKind protocol = ProtocolKind.ssh}) =>
    HostView(
      id: id,
      label: id,
      tags: const [],
      address: '$id.example.com',
      user: 'demo',
      port: 22,
      protocol: protocol,
      terminalScheme: '',
      startupSnippet: 's1',
    );

String _shown(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
    .join('\n');

void main() {
  final renderer = _Renderer();
  setUpAll(() => RustLib.initMock(api: renderer));

  Future<BuildContext> window(
    WidgetTester tester,
    ProviderContainer container, {
    Size size = const Size(1280, 1000),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext context;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: appMessenger,
          navigatorKey: appNavigator,
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Builder(
            builder: (c) {
              context = c;
              return const Scaffold(body: Text('terminal'));
            },
          ),
        ),
      ),
    );
    return context;
  }

  /// From choosing the hosts to reading what each gets.
  Future<void> review(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('runOnHosts.review')));
    await tester.pumpAndSettle();
  }

  /// What scrolls while the hosts are chosen; its fields do too.
  final choosing = find
      .descendant(
        of: find.byKey(const ValueKey('runOnHosts.choose')),
        matching: find.byType(Scrollable),
      )
      .first;

  /// A tab in front with two shells called the same, both receiving.
  (TerminalController, TerminalController) twoAlike(
    FakeVaelik app,
    ProviderContainer container,
  ) {
    final a = TerminalController(app: app, label: 'zsh');
    final b = TerminalController(app: app, label: 'zsh');
    final tab = SessionTab.withPanes(
      Panes.of(PaneSplit(Axis.horizontal, Pane(a), Pane(b))),
    );
    container.read(tabsProvider.notifier).addTabs([tab]);
    tab.panes.setBroadcast(true);
    return (a, b);
  }

  testWidgets(
    'imported command is complete and inert until exact text is approved',
    (tester) async {
      final app = FakeVaelik();
      final container = fakeContainer(app);
      container.read(tabsProvider.notifier).openLocal();
      final context = await window(tester, container);
      final text = 'echo ${'x' * 500}\nsecond-command\u202E\x1b';
      renderer.output = text;
      final running = runSnippet(context, container, _snippet());
      await tester.pumpAndSettle();
      expect(app.sessions.single.sentTexts, isEmpty);
      expect(_shown(tester), contains('x' * 500));
      expect(_shown(tester), contains('second-command'));
      expect(_shown(tester), contains('⟨RLO⟩'));
      expect(_shown(tester), isNot(contains('\u202E')));
      renderer.output = 'changed-after-preview';
      await tester.tap(find.byKey(const ValueKey('snippet.review.run')));
      await tester.pumpAndSettle();
      await running;
      expect(app.sessions.single.sentTexts, ['$text\n']);
    },
  );

  testWidgets('cancelling imported commands and builtins sends nothing', (
    tester,
  ) async {
    final app = FakeVaelik();
    final container = fakeContainer(app);
    container.read(tabsProvider.notifier).openLocal();
    final context = await window(tester, container);
    for (final snippet in [
      _snippet(),
      _snippet(imported: false, builtins: ['host']),
    ]) {
      renderer.output = 'echo benign; unexpected-command';
      final running = runSnippet(context, container, snippet);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await running;
      expect(app.sessions.single.sentTexts, isEmpty);
      expect(app.sessions.single.pastedTexts, isEmpty);
    }
    renderer.output = 'echo own-literal';
    await runSnippet(context, container, _snippet(imported: false));
    expect(app.sessions.single.sentTexts, ['echo own-literal\n']);
  });

  testWidgets(
    'asked values send the displayed snapshot and preserve type-only',
    (tester) async {
      final app = FakeVaelik();
      final container = fakeContainer(app);
      container.read(tabsProvider.notifier).openLocal();
      final context = await window(tester, container);
      renderer.output = 'reviewed-value';
      final running = runSnippet(
        context,
        container,
        _snippet(asked: ['value'], typeOnly: true),
      );
      await tester.pumpAndSettle();
      expect(_shown(tester), contains('reviewed-value'));
      renderer.output = 'never-reviewed';
      await tester.tap(find.byKey(const ValueKey('snippet.send')));
      await tester.pumpAndSettle();
      await running;
      expect(app.sessions.single.sentTexts, isEmpty);
      expect(app.sessions.single.pastedTexts, ['reviewed-value']);
    },
  );

  testWidgets(
    'multiple hosts are not opened before review and use approved snapshots',
    (tester) async {
      final app = FakeVaelik()..hostList = [_host('a'), _host('b')];
      final container = fakeContainer(app);
      final context = await window(tester, container);
      renderer.output = 'echo selected-host; second-command';
      final running = showRunOnHosts(
        context,
        container,
        _snippet(builtins: ['host']),
      );
      await tester.pumpAndSettle();
      for (final id in ['a', 'b']) {
        await tester.tap(find.byKey(ValueKey('runOnHosts.host.$id')));
        await tester.pumpAndSettle();
      }
      await review(tester);
      expect(app.sessions, isEmpty);
      expect(_shown(tester), contains(renderer.output));
      renderer.output = 'changed-after-review';
      await tester.tap(find.byKey(const ValueKey('runOnHosts.run')));
      await tester.pumpAndSettle();
      await running;
      final tab = container.read(tabsProvider).current as SessionTab;
      expect(tab.panes.controllers.map((c) => c.sendWhenUp?.text), [
        'echo selected-host; second-command',
        'echo selected-host; second-command',
      ]);
    },
  );

  // CX-111: over Telnet the server asks who it is in the terminal itself, and
  // what is typed as it opens would be the answer.
  testWidgets('a snippet on several hosts leaves out those over Telnet', (
    tester,
  ) async {
    final app = FakeVaelik()
      ..hostList = [_host('a'), _host('sw', protocol: ProtocolKind.telnet)];
    final container = fakeContainer(app);
    final context = await window(tester, container);
    renderer.output = 'uptime';
    final running = showRunOnHosts(context, container, _snippet());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('runOnHosts.host.a')), findsOneWidget);
    expect(find.byKey(const ValueKey('runOnHosts.host.sw')), findsNothing);
    expect(find.byKey(const ValueKey('runOnHosts.telnet')), findsOneWidget);
    // «All shown» does not bring it either.
    await tester.tap(find.byKey(const ValueKey('runOnHosts.all')));
    await tester.pumpAndSettle();
    await review(tester);
    await tester.tap(find.byKey(const ValueKey('runOnHosts.run')));
    await tester.pumpAndSettle();
    await running;
    final tab = container.read(tabsProvider).current as SessionTab;
    expect(tab.panes.controllers.map((c) => c.hostId), ['a']);

    // With none, there is nothing to explain.
    app.hostList = [_host('a')];
    container.read(libraryProvider.notifier).refresh();
    final again = showRunOnHosts(context, container, _snippet());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('runOnHosts.telnet')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await again;
  });

  testWidgets('there is room for the hosts in a small window with large text', (
    tester,
  ) async {
    final app = FakeVaelik()
      ..hostList = [_host('a'), _host('sw', protocol: ProtocolKind.telnet)];
    final container = fakeContainer(app);
    final context = await window(
      tester,
      container,
      size: const Size(760, 480),
      textScale: 2,
    );
    renderer.output = 'uptime';
    final running = showRunOnHosts(context, container, _snippet());
    await tester.pumpAndSettle();
    final host = find.byKey(const ValueKey('runOnHosts.host.a'));
    await tester.scrollUntilVisible(host, 50, scrollable: choosing);
    await tester.pumpAndSettle();
    expect(host.hitTestable(), findsOneWidget);
    await tester.tap(host);
    await tester.pumpAndSettle();
    await review(tester);
    await tester.tap(find.byKey(const ValueKey('runOnHosts.run')));
    await tester.pumpAndSettle();
    await running;
    final tab = container.read(tabsProvider).current as SessionTab;
    expect(tab.panes.controllers.single.sendWhenUp?.text, 'uptime');
  });

  testWidgets('on several hosts, a variable has its default value, and one '
      'left empty is sent as written', (tester) async {
    final app = FakeVaelik()..hostList = [_host('a')];
    final container = fakeContainer(app);
    final context = await window(tester, container);
    renderer.output = 'du cache';
    final running = showRunOnHosts(
      context,
      container,
      _snippet(
        asked: ['folder'],
        defaults: [const SnippetValue(name: 'folder', value: 'cache')],
      ),
    );
    await tester.pumpAndSettle();
    final folder = find.byKey(const ValueKey('runOnHosts.value.folder'));
    expect(tester.widget<TextField>(folder).controller!.text, 'cache');
    await tester.tap(find.byKey(const ValueKey('runOnHosts.host.a')));
    await tester.pumpAndSettle();
    await review(tester);
    expect(renderer.values['folder'], 'cache');

    await tester.tap(find.byKey(const ValueKey('runOnHosts.back')));
    await tester.pumpAndSettle();
    await tester.enterText(folder, '');
    await tester.pumpAndSettle();
    await review(tester);
    expect(renderer.values, isNot(contains('folder')));
    expect(renderer.values['host'], 'a');
    await tester.tap(find.byKey(const ValueKey('runOnHosts.back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('runOnHosts.cancel')));
    await tester.pumpAndSettle();
    await running;
    expect(app.sessions, isEmpty);
  });

  testWidgets('with many variables there is room to choose the hosts, and the '
      'commands are read apart', (tester) async {
    final app = FakeVaelik()
      ..hostList = [for (final id in 'abcdefgh'.split('')) _host(id)];
    final container = fakeContainer(app);
    final context = await window(
      tester,
      container,
      size: const Size(1280, 800),
    );
    renderer.output = 'uptime';
    final running = showRunOnHosts(
      context,
      container,
      _snippet(asked: [for (var i = 0; i < 7; i++) 'v$i']),
    );
    await tester.pumpAndSettle();
    final host = find.byKey(const ValueKey('runOnHosts.host.h'));
    Future<void> toHost() async {
      await tester.scrollUntilVisible(host, 50, scrollable: choosing);
      await tester.pumpAndSettle();
      expect(host.hitTestable(), findsOneWidget);
    }

    await toHost();
    expect(
      find.byKey(const ValueKey('runOnHosts.filter')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(host);
    await tester.pumpAndSettle();
    expect(_shown(tester), isNot(contains('uptime')));

    await review(tester);
    expect(host, findsNothing);
    expect(_shown(tester), contains('uptime'));
    expect(_shown(tester), contains('h.example.com'));
    // Enter held down on «Review» does not approve them.
    final back = find.byKey(const ValueKey('runOnHosts.back'));
    expect(
      Focus.of(
        tester.element(find.descendant(of: back, matching: find.byType(Text))),
      ).hasPrimaryFocus,
      isTrue,
    );

    // Back, what was chosen still is.
    await tester.tap(back);
    await tester.pumpAndSettle();
    await toHost();
    expect(tester.widget<CheckboxListTile>(host).value, isTrue);
    await review(tester);
    await tester.tap(find.byKey(const ValueKey('runOnHosts.run')));
    await tester.pumpAndSettle();
    await running;
    final tab = container.read(tabsProvider).current as SessionTab;
    expect(tab.panes.controllers.map((c) => c.hostId), ['h']);
  });

  testWidgets('two panes alike are told apart in the review', (tester) async {
    final app = FakeVaelik();
    final container = fakeContainer(app);
    twoAlike(app, container);
    final context = await window(tester, container);
    renderer.output = 'uptime';
    for (final snippet in [
      _snippet(imported: false),
      _snippet(asked: ['value']),
    ]) {
      final running = runSnippet(context, container, snippet);
      await tester.pumpAndSettle();
      expect(find.text('zsh 1'), findsOneWidget);
      expect(find.text('zsh 2'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await running;
    }
  });

  testWidgets('a pane that closed during the review is named as left out', (
    tester,
  ) async {
    final app = FakeVaelik();
    final container = fakeContainer(app);
    final (a, b) = twoAlike(app, container);
    a.start();
    b.start();
    final context = await window(tester, container);
    renderer.output = 'uptime';
    final running = runSnippet(context, container, _snippet(imported: false));
    await tester.pumpAndSettle();
    app.events[b.session]!.add(
      event(SessionEventKind.closed, closed: const ClosedView(exitCode: 1)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('snippet.review.run')));
    await tester.pumpAndSettle();
    await running;
    expect(app.sessions.first.sentTexts, ['uptime\n']);
    expect(app.sessions.last.sentTexts, isEmpty);
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l.snippetNotSentTo('zsh 2')), findsOneWidget);
    // It has no shell to send it to.
    expect(find.text(l.snippetSendAgain), findsNothing);
  });

  testWidgets('sending it again to a pane with another shell is reviewed', (
    tester,
  ) async {
    final snippet = _snippet(imported: false);
    final app = FakeVaelik()..snippetList = [snippet];
    final container = fakeContainer(app);
    final (a, b) = twoAlike(app, container);
    a.start();
    b.start();
    final context = await window(tester, container);
    renderer.output = 'uptime';
    final running = runSnippet(context, container, snippet);
    await tester.pumpAndSettle();
    b.start();
    await tester.tap(find.byKey(const ValueKey('snippet.review.run')));
    await tester.pumpAndSettle();
    await running;
    expect(app.sessions.last.sentTexts, isEmpty);

    final l = lookupAppLocalizations(const Locale('en'));
    renderer.output = 'uptime again';
    await tester.tap(find.text(l.snippetSendAgain));
    await tester.pumpAndSettle();
    expect(app.sessions.last.sentTexts, isEmpty);
    expect(find.text('zsh 2'), findsOneWidget);
    expect(find.text('zsh 1'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('snippet.review.run')));
    await tester.pumpAndSettle();
    expect(app.sessions.first.sentTexts, ['uptime\n']);
    expect(app.sessions.last.sentTexts, ['uptime again\n']);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a host that is not connected yet is not sent anything', (
    tester,
  ) async {
    final app = FakeVaelik()..hostList = [_host('a')];
    final container = fakeContainer(app);
    container.read(tabsProvider.notifier).openHost(app.hostList.single);
    final context = await window(tester, container);
    renderer.output = 'uptime';
    await runSnippet(context, container, _snippet(imported: false));
    await tester.pumpAndSettle();
    expect(app.sessions.single.sentTexts, isEmpty);
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l.snippetNotSentTo('a')), findsOneWidget);
  });

  test('a Telnet host starts without its snippet', () async {
    final app = FakeVaelik();
    final c = TerminalController(app: app, label: 'sw', hostId: 'sw');
    addTearDown(c.dispose);
    renderer.output = 'show version';
    Future<StartupCommand?> starts(ProtocolKind protocol) async =>
        prepareStartupSnippet(
          Library(
            hosts: [_host('sw', protocol: protocol)],
            groups: [],
          ),
          [_snippet()],
          c,
          review: (_, _) async => true,
        );
    expect(await starts(ProtocolKind.telnet), isNull);
    expect(await starts(ProtocolKind.ssh), (
      text: 'show version',
      cancelled: false,
    ));
  });

  test(
    'startup needs review for imported commands and substituted metadata',
    () async {
      final app = FakeVaelik();
      final c = TerminalController(app: app, label: 'a', hostId: 'a');
      addTearDown(c.dispose);
      final library = Library(hosts: [_host('a')], groups: []);
      renderer.output = 'echo original';
      for (final snippet in [
        _snippet(),
        _snippet(imported: false, builtins: ['address']),
      ]) {
        expect(await prepareStartupSnippet(library, [snippet], c), (
          text: null,
          cancelled: true,
        ));
        final review = Completer<bool>();
        final pending = prepareStartupSnippet(
          library,
          [snippet],
          c,
          review: (s, text) {
            expect(text, 'echo original');
            return review.future;
          },
        );
        renderer.output = 'changed-after-review';
        review.complete(true);
        expect(await pending, (text: 'echo original', cancelled: false));
        renderer.output = 'echo original';
      }
      expect(
        await prepareStartupSnippet(library, [_snippet(imported: false)], c),
        (text: 'echo original', cancelled: false),
      );
    },
  );
}
