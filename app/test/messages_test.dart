import 'package:flutter_test/flutter_test.dart';
import 'package:openward/l10n/app_localizations_es.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/tabs/messages.dart';

FailureView _failure(
  FailureKind kind, {
  NetKind? net,
  CertKind? cert,
  int seconds = 0,
  String reason = '',
  String expired = '',
  SecurityKeyKind? securityKey,
  UnreadKeyView? unreadKey,
  bool oldRsa = false,
}) => FailureView(
  kind: kind,
  message: 'db: $reason',
  label: 'db',
  host: '',
  port: 0,
  user: '',
  algorithm: '',
  fingerprint: '',
  key: '',
  methods: const [],
  reason: reason,
  previous: const [],
  cert: cert,
  net: net,
  seconds: seconds,
  expiredCertificate: expired,
  securityKey: securityKey,
  unreadKey: unreadKey,
  oldRsa: oldRsa,
);

FailureView _network(NetKind net, {int seconds = 0, String reason = ''}) =>
    _failure(FailureKind.network, net: net, seconds: seconds, reason: reason);

void main() {
  test('network failures in words, by kind: never by the English text', () {
    final l = AppLocalizationsEs();
    expect(
      networkReason(l, _network(NetKind.silent, seconds: 15)),
      'no responde (15 s sin respuesta).',
    );
    expect(networkReason(l, _network(NetKind.silent)), l.netTimeout);
    // The words do not matter: the kind does.
    expect(
      networkReason(l, _network(NetKind.refused, reason: 'whatever')),
      l.netRefused,
    );
    // On macOS, also what the Local Network permission being off looks like.
    expect(
      networkReason(l, _network(NetKind.unreachable)),
      startsWith('no se llega al host'),
    );
    expect(failureText(l, _network(NetKind.notFound)), 'db: ${l.netNotFound}');
    // A ProxyCommand that failed: what it wrote.
    expect(
      networkReason(
        l,
        _network(
          NetKind.proxyCommand,
          reason: 'cloudflared: command not found',
        ),
      ),
      'el ProxyCommand ha fallado: cloudflared: command not found',
    );
    // It is tried again like the network, but it is not the network.
    expect(
      networkReason(l, _network(NetKind.knownHosts, reason: 'os error 24')),
      l.netKnownHosts,
    );
    // One the core could not tell: in words too; its own under «Detalles».
    expect(
      networkReason(l, _network(NetKind.other, reason: 'odd thing')),
      l.netOther,
    );
  });

  test('a bad certificate says what is wrong with it, in words', () {
    final l = AppLocalizationsEs();
    final text = failureText(
      l,
      _failure(
        FailureKind.badCertificate,
        cert: CertKind.outOfDate,
        reason: 'expired or not yet valid',
      ),
    );
    expect(text, l.failureBadCertificate('db', l.certOutOfDate));
    expect(text, isNot(contains('expired')));
    expect(
      failureText(
        l,
        _failure(FailureKind.badCertificate, cert: CertKind.criticalOptions),
      ),
      'El certificado de db no es válido: pone condiciones que OpenWard no '
      'conoce.',
    );
  });

  test('a failure the core could not tell is said in words too', () {
    final l = AppLocalizationsEs();
    final f = _failure(FailureKind.other, reason: 'opening the shell: boom');
    expect(failureText(l, f), l.failureOther);
  });

  test('a serial port says what happened to it, by kind', () {
    final l = AppLocalizationsEs();
    String say(SerialKind kind) {
      final f = FailureView(
        kind: FailureKind.serial,
        message: 'COM3 went away',
        label: 'COM3',
        host: 'COM3',
        port: 0,
        user: '',
        algorithm: '',
        fingerprint: '',
        key: '',
        methods: const [],
        reason: '',
        previous: const [],
        serial: kind,
        seconds: 0,
        expiredCertificate: '',
      );
      return failureText(l, f);
    }

    expect(say(SerialKind.missing), l.failureSerialMissing('COM3'));
    expect(say(SerialKind.busy), l.failureSerialBusy('COM3'));
    expect(say(SerialKind.gone), l.failureSerialGone('COM3'));
    expect(say(SerialKind.settings), l.failureSerialSettings('COM3'));
    expect(say(SerialKind.denied), contains('COM3'));
    for (final k in SerialKind.values) {
      expect(say(k), isNot(contains('went away')), reason: '$k');
    }
  });

  test('a login that failed says first what likely made it fail', () {
    final l = AppLocalizationsEs();
    final plain = failureText(l, _failure(FailureKind.authFailed));
    final key = failureText(
      l,
      _failure(
        FailureKind.authFailed,
        securityKey: SecurityKeyKind.notThisKey,
        expired: '~/.ssh/id_ed25519-cert.pub',
      ),
    );
    // The security key before the certificate: it is what was tried.
    expect(key, contains(l.skNotThisKey));
    expect(key, isNot(equals(plain)));
    final cert = failureText(
      l,
      _failure(FailureKind.authFailed, expired: '~/.ssh/id_ed25519-cert.pub'),
    );
    expect(cert, contains('id_ed25519-cert.pub'));
    // A key that was not read: which, and with what it is protected.
    const des = UnreadKeyView(path: '~/.ssh/id_old', unsupported: 'DES-CBC');
    final unsupported = failureText(
      l,
      _failure(FailureKind.authFailed, unreadKey: des),
    );
    expect(unsupported, contains('~/.ssh/id_old'));
    expect(unsupported, contains('DES-CBC'));
    final unread = failureText(
      l,
      _failure(
        FailureKind.authFailed,
        unreadKey: const UnreadKeyView(path: '~/.ssh/id_old'),
      ),
    );
    expect(unread, contains('~/.ssh/id_old'));
    expect(unread, isNot(equals(unsupported)));
    // What was tried and ran out, before what was not tried.
    expect(
      failureText(
        l,
        _failure(
          FailureKind.authFailed,
          expired: '~/.ssh/id_ed25519-cert.pub',
          unreadKey: des,
        ),
      ),
      cert,
    );
    // An RSA key that did not do: where SHA-1 is allowed, by its name there.
    final oldRsa = failureText(
      l,
      _failure(FailureKind.authFailed, oldRsa: true),
    );
    expect(oldRsa, contains('SHA-1'));
    expect(oldRsa, contains('«${l.legacyHostKeys}»'));
    expect(oldRsa, contains('«${l.advanced}»'));
    expect(
      failureText(
        l,
        _failure(FailureKind.authFailed, unreadKey: des, oldRsa: true),
      ),
      unsupported,
    );
    // Every kind has its own words, none the core's English.
    final said = {
      for (final k in SecurityKeyKind.values) securityKeyReason(l, k),
    };
    expect(said, hasLength(SecurityKeyKind.values.length));
  });
}
