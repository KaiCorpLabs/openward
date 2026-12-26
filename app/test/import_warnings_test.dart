import 'package:flutter_test/flutter_test.dart';
import 'package:openward/import/programs.dart';
import 'package:openward/l10n/app_localizations_en.dart';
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
      'El túnel Postgres no se ha traído: le falta el destino o el puerto, '
      'o no se ha podido leer entero.',
    );
  });

  /// Each program calls them its own way, and in English.
  test('a value that is not valid, by what it is and not by its name', () {
    final es = AppLocalizationsEs();
    final en = AppLocalizationsEn();
    ProgramWarning bad(String detail, [String? subject = 'web']) =>
        ProgramWarning(
          subject: subject,
          kind: ProgramWarningKind.badValue,
          detail: detail,
        );
    for (final (fields, said, inEnglish) in [
      (['port', 'PortNumber', '[SSH2] Port'], 'el puerto', 'the port'),
      (['speed'], 'la velocidad', 'the speed'),
      (
        ['parity', 'SerialParity', '[Serial] Parity'],
        'la paridad',
        'the parity',
      ),
      (
        ['SerialDataBits', '[Serial] Data Bits'],
        'el número de bits de datos',
        'the number of data bits',
      ),
      (
        ['SerialStopHalfbits', '[Serial] Stop Bits'],
        'el número de bits de parada',
        'the number of stop bits',
      ),
      (['SerialFlowControl'], 'el control de flujo', 'the flow control'),
      (['PortForwardings'], 'un reenvío de puertos', 'a port forwarding'),
    ]) {
      for (final field in fields) {
        expect(
          warningText(es, bad('$field=70000')),
          'web: no se ha traído $said, porque «70000» no es un valor válido.',
        );
        expect(
          warningText(en, bad('$field=70000')),
          'web: $inEnglish did not come along, because “70000” is not a '
          'valid value.',
        );
      }
    }
    // What is quoted may have an equals sign of its own.
    expect(
      warningText(es, bad('PortForwardings=L80=db:http')),
      contains('«L80=db:http»'),
    );
    expect(
      warningText(es, bad('SerialParity=')),
      'web: no se ha traído la paridad.',
    );
    expect(warningText(es, bad('hostname=')), es.checkNoAddress('web'));

    // About no item: it names itself.
    const long = 'Clientes de la zona norte, antes de…';
    final folder = bad('folder=$long', long);
    expect(folder.item, isNull);
    expect(warningText(es, folder), startsWith('La carpeta «$long» se ha'));
    expect(warningText(en, folder), startsWith('The folder “$long” was'));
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
