// The lab is opt-in and belongs to the local review bundle only.
// Neither the main entry point nor the distributed app starts a listener.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';

/// Its private pipe is tied to this application. Losing the parent also
/// closes the server and drops the disposable identity on the Rust side.
class VigiaLab {
  VigiaLab._(this._child);
  final Process _child;

  static Future<VigiaLab> start(
    Vaelik app, {
    required String root,
    required String executable,
  }) async {
    if (!RegExp(r'/Vaelik-Vigia-[0-9A-F-]{36}$').hasMatch(root) ||
        !root.startsWith('/') ||
        Directory.current.path !=
            Directory('$root/home').resolveSymbolicLinksSync() ||
        app.knownHostsFile() != '$root/home/.ssh/known_hosts') {
      throw StateError(
        'Este recorrido requiere el perfil temporal de revisión.',
      );
    }
    final child = await Process.start(
      executable,
      const ['--review'],
      workingDirectory: root,
      includeParentEnvironment: false,
      environment: {
        'HOME': '$root/home',
        'TMPDIR': '$root/tmp',
        'VAELIK_REVIEW_ROOT': root,
      },
    );
    final lab = VigiaLab._(child);
    try {
      unawaited(child.stderr.drain<void>());
      final data = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 8));
      final result = RegExp(
        r'^(\d{1,5}) (vigia-[A-Za-z0-9_-]+) (ssh-ed25519 [A-Za-z0-9+/=]+)$',
      ).firstMatch(data);
      if (result == null) {
        throw const FormatException('Laboratorio no disponible.');
      }
      final port = int.parse(result[1]!);
      if (port < 1024 || port > 65535) {
        throw const FormatException('Puerto local no válido.');
      }
      final keyFile = '$root/tmp/${result[2]}';
      if (FileSystemEntity.typeSync(keyFile, followLinks: false) !=
          FileSystemEntityType.file) {
        throw StateError('Falta la identidad de prueba.');
      }
      // Pin the public key received from the child over its own pipe,
      // in this empty profile only. Never learn a key from the network.
      await app.trustHostKey(host: '127.0.0.1', port: port, key: result[3]!);
      await _examples(app, port, keyFile);
      return lab;
    } catch (_) {
      await lab.stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    await _child.stdin.close();
    await _child.exitCode;
  }
}

Future<void> _examples(Vaelik app, int port, String keyFile) async {
  final ids = <String>[];
  final group = await app.createGroup(
    spec: const GroupSpec(name: 'Infraestructura'),
  );
  for (final (name, user, environment, short, color) in [
    ('Atlas', 'deploy', 'Producción', 'prod', 'red'),
    ('Norte', 'ana', 'Preproducción', 'pre', 'orange'),
    ('Lumen', 'dev', 'Desarrollo', 'dev', 'violet'),
    ('Brisa', 'ops', 'Pruebas', 'pruebas', 'blue'),
    ('Archivo', 'demo', 'Personal', 'casa', 'violet'),
  ]) {
    ids.add(
      await app.createHost(
        spec: HostSpec(
          label: name,
          address: '127.0.0.1',
          favorite: ids.length < 3,
          groupId: ids.length < 2 ? group : null,
          settings: SettingsSpec(
            user: user,
            port: port,
            identityFiles: [keyFile],
            environment: EnvironmentKind.mark,
            environmentName: environment,
            environmentShort: short,
            environmentColor: color,
            agent: AgentKind.off,
          ),
        ),
      ),
    );
  }
  await app.orderFavorites(ids: ids.take(3).toList());
  await app.createIdentity(
    spec: const IdentitySpec(
      label: 'Operaciones',
      user: 'ops',
      agent: AgentKind.off,
    ),
  );
  await app.createTunnel(
    spec: TunnelSpec(
      label: 'Métricas',
      hostId: ids.first,
      kind: TunnelKind.local,
      listenPort: 3000,
      destHost: 'grafana.example.com',
      destPort: 3000,
      autostart: false,
    ),
  );
  for (final (name, script) in [
    ('Estado del sistema', 'uptime'),
    ('Revisar servicio', 'cat status.json'),
    ('Espacio en disco', 'df -h'),
    ('Ver archivos', 'ls -la'),
  ]) {
    await app.createSnippet(
      spec: SnippetSpec(label: name, script: script, typeOnly: true),
    );
  }
  for (final (name, hosts) in [
    ('Desarrollo web', [ids[2], ids[3]]),
    ('Guardia de producción', [ids[0], ids[1]]),
  ]) {
    await app.createWorkspace(
      spec: WorkspaceSpec(
        name: name,
        active: 0,
        tabs: [
          for (final id in hosts)
            WorkspaceTabSpec(
              panes: [
                WorkspacePane(
                  target: WorkspaceTarget(hostId: id),
                  active: true,
                ),
              ],
            ),
        ],
      ),
    );
  }
}
