import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/l10n/app_localizations.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/tunnels/tunnel_editor.dart';
import 'package:openward/tunnels/tunnels_page.dart';

TunnelView tunnel(
  TunnelKind kind, {
  String? listenAddress,
  TunnelScope scope = TunnelScope.loopback,
  TunnelStateKind state = TunnelStateKind.closed,
  int connections = 0,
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
  error: error,
  onConnect: false,
);

TunnelErrorView error(
  TunnelErrorKind kind, {
  int port = 0,
  bool remote = false,
}) => TunnelErrorView(kind: kind, port: port, remote: remote, message: 'm');

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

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
    expect(
      es.tunnelDidNotOpen('pgAdmin', tunnelErrorText(es, busy)),
      'No se abrió «pgAdmin» al conectar: el puerto 5433 de este equipo está ocupado.',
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
