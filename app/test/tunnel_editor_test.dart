// The tunnel editor over a core that is not there: which address each edit
// saves, and what the list says about who a tunnel lets in.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/tunnels/tunnel_editor.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

class _Core extends FakeOpenWard {
  _Core(this.saved);

  TunnelView saved;

  @override
  List<TunnelView> tunnels() => [saved];

  @override
  Stream<bool> watchTunnels() => const Stream.empty();

  @override
  int? freePortNear({required int port}) => port + 1;

  /// What the last save wrote.
  TunnelSpec? written;

  @override
  Future<BigInt> updateTunnel({
    required String id,
    required BigInt rev,
    required TunnelSpec spec,
  }) async {
    written = spec;
    return rev + BigInt.one;
  }
}

TunnelView _tunnel(String? listenAddress, TunnelScope scope) => TunnelView(
  id: 't',
  rev: BigInt.one,
  spec: TunnelSpec(
    label: 'Postgres',
    hostId: 'h',
    kind: TunnelKind.local,
    listenPort: 5433,
    listenAddress: listenAddress,
    destHost: 'db',
    destPort: 5432,
    autostart: false,
  ),
  scope: scope,
  hostLabel: 'bastion',
  imported: true,
  state: TunnelStateKind.closed,
  port: 0,
  connections: 0,
  onConnect: false,
);

const _host = HostView(
  id: 'h',
  label: 'bastion',
  address: 'bastion.example.com',
  tags: [],
  user: 'deploy',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

Widget _app(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // The test font is about twice as wide as a real one.
        builder: (context, body) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.5)),
          child: body!,
        ),
        home: Scaffold(body: child),
      ),
    );

/// Opens the editor of a tunnel that listens at `address`, which the core
/// reads as `scope`.
Future<_Core> _edit(
  WidgetTester tester,
  String? address,
  TunnelScope scope,
) async {
  tester.view.physicalSize = const Size(1000, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final core = _Core(_tunnel(address, scope))..hostList = [_host];
  await tester.pumpWidget(
    _app(
      fakeContainer(core),
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showTunnelEditor(context, ref, tunnel: core.saved),
          child: const Text('edit'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('edit'));
  await tester.pumpAndSettle();
  return core;
}

Future<void> _rename(WidgetTester tester) => tester.enterText(
  find.byKey(const ValueKey('tunnel.label')),
  'Postgres de pruebas',
);

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
  await tester.pumpAndSettle();
}

Set<TunnelScope> _selected(WidgetTester tester) => tester
    .widget<SegmentedButton<TunnelScope>>(
      find.byKey(const ValueKey('tunnel.scope')),
    )
    .selected;

Future<void> _pick(WidgetTester tester, String scope) async {
  await tester.tap(find.text(scope));
  await tester.pumpAndSettle();
}

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// SG-101: whatever address it came with, a new name saves the same one.
  for (final (address, scope) in [
    (null, TunnelScope.loopback),
    ('', TunnelScope.loopback),
    ('127.0.0.1', TunnelScope.loopback),
    ('localhost', TunnelScope.loopback),
    ('::1', TunnelScope.loopback),
    ('*', TunnelScope.network),
    ('0.0.0.0', TunnelScope.network),
    ('192.168.1.20', TunnelScope.address),
  ]) {
    testWidgets('a new name keeps listening at «$address»', (tester) async {
      final core = await _edit(tester, address, scope);
      expect(_selected(tester), {scope});
      // What it lets in is said for those that let someone in, only.
      expect(
        find.text(es.lanLocalNote),
        scope == TunnelScope.loopback ? findsNothing : findsOneWidget,
      );
      await _rename(tester);
      await _save(tester);
      expect(core.written!.label, 'Postgres de pruebas');
      expect(core.written!.listenAddress, address);
    });
  }

  testWidgets('opened to the network, it is because it was asked', (
    tester,
  ) async {
    final core = await _edit(tester, '127.0.0.1', TunnelScope.loopback);
    await _pick(tester, es.theLocalNetwork);
    expect(find.text(es.lanLocalNote), findsOneWidget);
    await _save(tester);
    expect(core.written!.listenAddress, '0.0.0.0');
  });

  testWidgets('back to this computer, one open to the network closes', (
    tester,
  ) async {
    final core = await _edit(tester, '0.0.0.0', TunnelScope.network);
    await _pick(tester, es.onlyThisComputer);
    await _save(tester);
    expect(core.written!.listenAddress, isNull);
  });

  testWidgets('trying another scope and coming back keeps the address', (
    tester,
  ) async {
    final core = await _edit(tester, '192.168.1.20', TunnelScope.address);
    // There, `localhost` would not answer.
    expect(find.text('192.168.1.20:5433'), findsOneWidget);
    await _pick(tester, es.theLocalNetwork);
    expect(find.text('localhost:5433'), findsOneWidget);
    await _pick(tester, '192.168.1.20');
    await _save(tester);
    expect(core.written!.listenAddress, '192.168.1.20');
  });
}
