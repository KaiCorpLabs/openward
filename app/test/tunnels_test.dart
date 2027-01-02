import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/tabs/prompt_card.dart';
import 'package:vaelik/tunnels/format.dart';
import 'package:vaelik/tunnels/tunnel_editor.dart';
import 'package:vaelik/tunnels/tunnels.dart';
import 'package:vaelik/tunnels/tunnels_page.dart';
import 'package:vaelik/ui/widgets.dart';

import 'fakes.dart';
import 'phone.dart';

/// Opens a tunnel over a connection that goes as the test says.
class _Opens extends PhoneCore {
  // Ends with the test.
  // ignore: close_sinks
  final login = StreamController<SessionEvent>();

  @override
  Stream<SessionEvent> openTunnel({required String id}) => login.stream;
}

TunnelView tunnel(
  TunnelKind kind, {
  String? listenAddress,
  TunnelScope scope = TunnelScope.loopback,
  TunnelStateKind state = TunnelStateKind.closed,
  int connections = 0,
  TunnelRefusalView? refused,
  bool outOfFiles = false,
  TunnelErrorView? error,
}) => TunnelView(
  id: '1',
  rev: BigInt.one,
  spec: TunnelSpec(
    label: 'Postgres',
    hostId: 'h',
    kind: kind,
    listenPort: kind == TunnelKind.remote ? 8080 : 5433,
    listenAddress: listenAddress,
    destHost: kind == TunnelKind.dynamic_ ? null : '10.0.4.21',
    destPort: kind == TunnelKind.dynamic_ ? null : 5432,
    autostart: false,
  ),
  scope: scope,
  hostLabel: 'db-primary',
  imported: false,
  state: state,
  port: 0,
  connections: connections,
  refused: refused,
  outOfFiles: outOfFiles,
  error: error,
  onConnect: false,
);

TunnelRefusalView refusal({
  TunnelRefusalKind kind = TunnelRefusalKind.unreachable,
  DateTime? at,
  int count = 1,
}) => TunnelRefusalView(
  kind: kind,
  destination: '10.0.4.21:5432',
  atMs: (at ?? DateTime.now()).millisecondsSinceEpoch,
  count: count,
);

TunnelErrorView error(
  TunnelErrorKind kind, {
  int port = 0,
  bool remote = false,
}) => TunnelErrorView(kind: kind, port: port, remote: remote, message: 'm');

/// The core with these tunnels, that says which were closed or opened.
class _Core extends PhoneCore {
  _Core({this.changes});

  /// When a tunnel changed, for a test that says it in its own time.
  final Stream<bool>? changes;
  final asked = <String>[];

  @override
  Stream<bool> watchTunnels() => changes ?? super.watchTunnels();

  @override
  void closeTunnel({required String id}) => asked.add('close $id');

  @override
  Stream<SessionEvent> openTunnel({required String id}) {
    asked.add('open $id');
    return Stream.value(
      event(SessionEventKind.closed, closed: const ClosedView()),
    );
  }
}

void main() {
  setUpAll(initPhone);
  setUpAll(() => initializeDateFormatting('es'));

  final es = lookupAppLocalizations(const Locale('es'));

  // CX-130: on a phone on its side, with its keyboard up.
  testWidgets('what the server says leaves room for the password it asks for', (
    tester,
  ) async {
    final core = _Opens();
    await startPhone(
      tester,
      phoneContainer(core),
      size: landscape,
      home: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () =>
              unawaited(openTunnel(context, ref, tunnel(TunnelKind.local))),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    core.login
      ..add(longBanner)
      ..add(event(SessionEventKind.prompt, prompt: passwordPrompt));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PromptCard), findsOneWidget);
    expect(tester.takeException(), isNull);
    final go = find.text(es.continueLabel);
    await tester.ensureVisible(go);
    await tester.pump();
    expect(go.hitTestable(), findsOneWidget);
    core.login.add(event(SessionEventKind.closed));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PromptCard), findsNothing);
    await endPhone(tester);
  });

  /// CX-104: coming back, a tunnel can be closed; waiting for its host, also
  /// opened, which is what asks.
  testWidgets('a tunnel that is coming back', (tester) async {
    final core = _Core()
      ..tunnelList = [
        tunnel(TunnelKind.local, state: TunnelStateKind.reconnecting),
      ];
    final ref = phoneContainer(core);
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: const Scaffold(body: TunnelsPage()),
    );
    final close = find.byKey(const ValueKey('tunnel.close.Postgres'));
    final open = find.byKey(const ValueKey('tunnel.open.Postgres'));
    expect(find.text(es.reconnectingEllipsis), findsOneWidget);
    expect(open, findsNothing);
    await tester.tap(close);
    expect(core.asked, ['close 1']);

    core.tunnelList = [
      tunnel(TunnelKind.local, state: TunnelStateKind.waiting),
    ];
    core.tunnelEvents.add(true);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text(es.tunnelWaitingBody('db-primary')), findsOneWidget);
    await tester.tap(close);
    await tester.tap(open);
    expect(core.asked, ['close 1', 'close 1', 'open 1']);
    await endPhone(tester);
  });

  /// CX-110: a host that does not answer, and asks nothing, is not waited
  /// for.
  testWidgets('a tunnel that is opening can be stopped', (tester) async {
    final core = _Core()
      ..tunnelList = [tunnel(TunnelKind.local, state: TunnelStateKind.opening)];
    final ref = phoneContainer(core);
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: const Scaffold(body: TunnelsPage()),
    );
    expect(find.text(es.tunnelOpening), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tunnel.close.Postgres')));
    expect(core.asked, ['close 1']);
    await endPhone(tester);
  });

  /// CX-113: nobody asks now and then, whoever's side it listens on.
  testWidgets('a remote tunnel shows its connections when the core says so', (
    tester,
  ) async {
    TunnelView open(int connections) => tunnel(
      TunnelKind.remote,
      state: TunnelStateKind.open,
      connections: connections,
    );
    final changes = StreamController<bool>();
    addTearDown(changes.close);
    final core = _Core(changes: changes.stream)..tunnelList = [open(0)];
    final ref = phoneContainer(core);
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: const Scaffold(body: TunnelsPage()),
    );
    expect(find.text(es.tunnelOpen), findsOneWidget);
    core.tunnelList = [open(2)];
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(es.tunnelOpen), findsOneWidget);
    changes.add(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(es.tunnelOpenWith(2)), findsOneWidget);
    await endPhone(tester);
  });

  /// With no room for more files its clients wait and nothing fails: only the
  /// tunnel can say why. Whatever its kind.
  testWidgets('an open tunnel says that there is no room for more', (
    tester,
  ) async {
    final core = _Core();
    final ref = phoneContainer(core);
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: const Scaffold(body: TunnelsPage()),
    );
    final said = find.widgetWithText(Callout, es.tunnelOutOfFiles);
    for (final kind in TunnelKind.values) {
      for (final out in [true, false]) {
        core.tunnelList = [
          tunnel(kind, state: TunnelStateKind.open, outOfFiles: out),
        ];
        core.tunnelEvents.add(true);
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.text(es.tunnelOpen), findsOneWidget);
        expect(said, out ? findsOneWidget : findsNothing);
      }
    }
    await endPhone(tester);
  });

  /// CX-119: open, and leading nowhere: it says so until something gets
  /// through. A SOCKS one, where some always fail, does not raise its voice.
  testWidgets('an open tunnel says what did not get through', (tester) async {
    TunnelView open(TunnelKind kind, TunnelRefusalView? refused) =>
        tunnel(kind, state: TunnelStateKind.open, refused: refused);
    final core = _Core()..tunnelList = [open(TunnelKind.local, null)];
    final ref = phoneContainer(core);
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: const Scaffold(body: TunnelsPage()),
    );
    final said = find.byKey(const ValueKey('tunnel.refused.Postgres'));
    final warning = find.ancestor(of: said, matching: find.byType(Callout));
    Future<void> now(TunnelKind kind, TunnelRefusalView? refused) async {
      core.tunnelList = [open(kind, refused)];
      core.tunnelEvents.add(true);
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(said, findsNothing);
    for (final kind in [TunnelKind.local, TunnelKind.remote]) {
      await now(kind, refusal());
      expect(warning, findsOneWidget);
      expect(find.text(es.tunnelOpen), findsOneWidget);
    }
    // One more of the same shows too.
    await now(TunnelKind.local, refusal(count: 2));
    expect(find.textContaining('Fallaron 2 conexiones'), findsOneWidget);
    await now(TunnelKind.dynamic_, refusal());
    expect(said, findsOneWidget);
    expect(warning, findsNothing);
    await now(TunnelKind.local, null);
    expect(said, findsNothing);
    await endPhone(tester);
  });

  test('why a connection did not get through', () {
    final now = DateTime(2026, 11, 20, 12);
    String text(TunnelKind kind, TunnelRefusalKind why, {int count = 1}) =>
        refusedText(
          es,
          tunnel(
            kind,
            state: TunnelStateKind.open,
            refused: refusal(
              kind: why,
              at: DateTime(2026, 11, 20, 10, 2),
              count: count,
            ),
          ),
          now: now,
        );
    expect(
      text(TunnelKind.local, TunnelRefusalKind.unreachable, count: 3),
      'db-primary no pudo conectar con 10.0.4.21:5432. '
      'Fallaron 3 conexiones; la última, hoy 10:02.',
    );
    expect(
      text(TunnelKind.dynamic_, TunnelRefusalKind.notAllowed),
      'db-primary no dejó conectar con 10.0.4.21:5432 '
      '(puede que no lo permita). Falló 1 conexión, hoy 10:02.',
    );
    expect(
      text(TunnelKind.local, TunnelRefusalKind.other),
      startsWith('db-primary no abrió la conexión con 10.0.4.21:5432.'),
    );
    // What it leads to is here: the host has nothing to do with it.
    expect(
      text(TunnelKind.remote, TunnelRefusalKind.unreachable),
      startsWith('Este equipo no pudo conectar con 10.0.4.21:5432.'),
    );
    expect(refusedText(es, tunnel(TunnelKind.local)), '');
  });

  test('what a tunnel forwards, in a line', () {
    expect(
      forwardText(tunnel(TunnelKind.local)),
      'localhost:5433 → 10.0.4.21:5432',
    );
    // SG-101: the address it was saved with, not «*» for any of them.
    for (final (address, scope, text) in [
      ('127.0.0.1', TunnelScope.loopback, '127.0.0.1'),
      ('localhost', TunnelScope.loopback, 'localhost'),
      ('::1', TunnelScope.loopback, '[::1]'),
      ('[::1]', TunnelScope.loopback, '[::1]'),
      ('', TunnelScope.loopback, 'localhost'),
      ('*', TunnelScope.network, '*'),
      ('0.0.0.0', TunnelScope.network, '*'),
      ('192.168.1.20', TunnelScope.address, '192.168.1.20'),
    ]) {
      expect(
        forwardText(
          tunnel(TunnelKind.local, listenAddress: address, scope: scope),
        ),
        '$text:5433 → 10.0.4.21:5432',
      );
    }
    expect(forwardText(tunnel(TunnelKind.dynamic_)), 'localhost:5433 (SOCKS5)');
    expect(
      forwardText(tunnel(TunnelKind.remote)),
      'db-primary:8080 → 10.0.4.21:5432',
    );
  });

  test('who can use it besides the machine that listens', () {
    String? who(TunnelKind kind, TunnelScope scope, [String? address]) =>
        openToText(es, tunnel(kind, scope: scope, listenAddress: address));
    expect(who(TunnelKind.local, TunnelScope.loopback, '127.0.0.1'), isNull);
    expect(
      who(TunnelKind.local, TunnelScope.network, '0.0.0.0'),
      'Toda la red local',
    );
    expect(
      who(TunnelKind.remote, TunnelScope.network, '*'),
      'La red del servidor',
    );
    expect(
      who(TunnelKind.remote, TunnelScope.address, '10.0.0.5'),
      'Para quien llegue a 10.0.0.5',
    );
  });

  test('how it stands, and why it failed', () {
    expect(stateText(es, tunnel(TunnelKind.local)), 'Detenido');
    expect(
      stateText(
        es,
        tunnel(TunnelKind.local, state: TunnelStateKind.open, connections: 2),
      ),
      'Abierto · 2 conexiones',
    );
    final busy = tunnel(
      TunnelKind.local,
      state: TunnelStateKind.failed,
      error: error(TunnelErrorKind.portInUse, port: 5433),
    );
    expect(stateText(es, busy), 'No se abrió');
    expect(
      tunnelErrorText(es, busy),
      'el puerto 5433 de este equipo está ocupado.',
    );
    final remote = tunnel(
      TunnelKind.remote,
      state: TunnelStateKind.failed,
      error: error(TunnelErrorKind.portInUse, port: 8080, remote: true),
    );
    expect(
      tunnelErrorText(es, remote),
      'db-primary no abrió el puerto 8080 (en uso o no permitido).',
    );
    final lost = tunnel(
      TunnelKind.local,
      state: TunnelStateKind.failed,
      error: error(TunnelErrorKind.lost),
    );
    expect(stateText(es, lost), 'Se cortó');
    // CX-104: one that comes back by itself says so, or what it waits for.
    expect(
      stateText(
        es,
        tunnel(TunnelKind.local, state: TunnelStateKind.reconnecting),
      ),
      'Reconectando…',
    );
    expect(
      stateText(es, tunnel(TunnelKind.local, state: TunnelStateKind.waiting)),
      'Esperando al host',
    );
    expect(
      es.tunnelDidNotOpen('pgAdmin', tunnelErrorText(es, busy)),
      'No se abrió «pgAdmin» al conectar: el puerto 5433 de este equipo está ocupado.',
    );
  });

  /// UI-161: nobody has it, and looking for who does leads nowhere.
  test('a port that the system does not let be used is not a busy one', () {
    TunnelView refused(int port) => tunnel(
      TunnelKind.local,
      state: TunnelStateKind.failed,
      error: error(TunnelErrorKind.portNotAllowed, port: port),
    );
    // Windows has no ports of the administrator's, but keeps some for itself.
    expect(
      tunnelErrorText(es, refused(443)),
      Platform.isWindows
          ? es.tunnelPortNotAllowed(443)
          : es.tunnelPortNeedsAdmin(443),
    );
    expect(tunnelErrorText(es, refused(50100)), es.tunnelPortNotAllowed(50100));
    expect(
      es.tunnelDidNotOpen('pgAdmin', tunnelErrorText(es, refused(50100))),
      'No se abrió «pgAdmin» al conectar: el sistema no deja usar el puerto '
      '50100: está reservado o lo tiene otro programa. Prueba con otro.',
    );
  });

  /// AM-5: open to the network, a dynamic tunnel lets anyone there into
  /// all the server reaches, and says so, not the note of one port.
  test('a tunnel open to the network says what it lets in', () {
    expect(
      lanNote(es, TunnelKind.dynamic_, 'bastion'),
      es.lanDynamicNote('bastion'),
    );
    expect(lanNote(es, TunnelKind.local, 'bastion'), es.lanLocalNote);
    expect(lanNote(es, TunnelKind.remote, 'bastion'), es.lanRemoteNote);
  });
}
