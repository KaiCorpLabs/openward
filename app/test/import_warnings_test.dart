import 'package:flutter_test/flutter_test.dart';
import 'package:openward/import/programs.dart';
import 'package:openward/l10n/app_localizations_es.dart';
import 'package:openward/src/rust/api/programs.dart';

ProgramWarning _missing(MissingKind m, {String detail = ''}) => ProgramWarning(
  subject: 'web',
  kind: ProgramWarningKind.unsupported,
  detail: detail,
  missing: m,
);

void main() {
  /// Each thing that did not come has words of its own: none of them is
  /// the core's English.
  test('what did not come in, in words, by its kind', () {
    final l = AppLocalizationsEs();
    for (final m in MissingKind.values) {
      final text = warningText(l, _missing(m, detail: 'jumphost'));
      expect(text, startsWith('web: no se ha traído '), reason: '$m');
    }
    expect(
      warningText(l, _missing(MissingKind.proxy, detail: 'socks4a')),
      l.warnFeature('web', l.featureProxy('socks4a')),
    );
    expect(
      featureName(l, _missing(MissingKind.incompleteProxy)),
      l.featureIncompleteProxy,
    );
    expect(
      warningText(
        l,
        const ProgramWarning(kind: ProgramWarningKind.unreadable, detail: '3'),
      ),
      '3 elementos de los datos no se han podido leer.',
    );
  });

  test('a tunnel that leads nowhere, in words', () {
    final l = AppLocalizationsEs();
    expect(
      warningText(
        l,
        const ProgramWarning(
          subject: 'Postgres',
          kind: ProgramWarningKind.brokenTunnel,
          detail: '',
        ),
      ),
      'El túnel Postgres no tiene destino o puerto y no se ha traído.',
    );
  });

  /// AM-8: what was held back says what the file asked for.
  test('the agent and the open tunnel held back, in words', () {
    final l = AppLocalizationsEs();
    final agent = warningText(
      l,
      const ProgramWarning(
        subject: 'bastion',
        kind: ProgramWarningKind.agentForward,
        detail: '',
      ),
    );
    expect(agent, startsWith('bastion reenviaba el agente SSH'));
    final tunnel = warningText(
      l,
      const ProgramWarning(
        subject: 'SOCKS',
        kind: ProgramWarningKind.openTunnel,
        detail: '0.0.0.0',
      ),
    );
    expect(tunnel, startsWith('El túnel SOCKS escuchaba en 0.0.0.0'));
    expect(tunnel, contains(l.whoCanUse));
    final automatic = warningText(
      l,
      const ProgramWarning(
        subject: 'Base de datos',
        kind: ProgramWarningKind.tunnelAutostart,
        detail: '',
      ),
    );
    expect(automatic, l.warnTunnelAutostart('Base de datos'));
    expect(automatic, contains('Queda detenido hasta que lo inicies'));
  });

  test('a host in parts and a group inside itself, in words', () {
    final l = AppLocalizationsEs();
    String text(ProgramWarningKind kind) => warningText(
      l,
      ProgramWarning(item: 'id:1', subject: 'web', kind: kind, detail: ''),
    );
    expect(
      text(ProgramWarningKind.incomplete),
      startsWith('web: parte de sus datos no se ha podido leer'),
    );
    expect(
      text(ProgramWarningKind.groupCycle),
      'El grupo web estaba dentro de sí mismo: queda en el primer nivel.',
    );
  });
}
