import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'address_fake.dart';

void main() {
  setUpAll(initAddresses);

  test('jump addresses', () {
    String? show(String text) {
      final j = parseJumpAddress(text);
      return j == null ? null : '${j.user}|${j.address}|${j.port}';
    }

    expect(show('bastion'), 'null|bastion|null');
    expect(show('ops@bastion:2222'), 'ops|bastion|2222');
    expect(show('ops@[::1]:22'), 'ops|::1|22');
    expect(show('[fe80::1]'), 'null|fe80::1|null');
    expect(show('ops@[web.example.com]:2222'), 'ops|web.example.com|2222');
    expect(show('host:port'), isNull);
    expect(show('@host'), isNull);
    expect(show('a b'), isNull);
    expect(show('host:70000'), isNull);
    expect(show(''), isNull);
  });

  test('quick connect labels', () {
    expect(QuickTarget.parse('ops@[::1]:2222')!.label, 'ops@[::1]:2222');
    expect(QuickTarget.parse('web-1')!.label, 'web-1');
    expect(QuickTarget.parse('root@10.0.0.7')!.port, isNull);
  });

  test('an address that the app wrote may have a colon in its user', () {
    const gateway = 'admin:web@warpgate:2222';
    final stored = QuickTarget.parseStored(gateway)!;
    expect(
      (stored.user, stored.address, stored.port),
      ('admin:web', 'warpgate', 2222),
    );
    expect(stored.label, gateway);
    expect(QuickTarget.parse(gateway), isNull);
    expect(QuickTarget.problemOf(gateway), TargetProblem.password);

    expect(
      QuickTarget.parseStored('serial://COM3:115200')!.label,
      'serial://COM3:115200',
    );
    expect(QuickTarget.parseStored('warpgate:0'), isNull);
  });

  /// Telnet and serial ports are written so that recents, logs and
  /// workspaces open them again the same way.
  test('telnet:// and serial://, read back as written', () {
    final telnet = QuickTarget.parse('telnet://admin@10.0.9.2:2323')!;
    expect(telnet.protocol, ProtocolKind.telnet);
    expect(
      (telnet.user, telnet.address, telnet.port),
      ('admin', '10.0.9.2', 2323),
    );
    expect(telnet.label, 'telnet://admin@10.0.9.2:2323');
    expect(QuickTarget.parse('TELNET://sw-1')!.label, 'telnet://sw-1');
    expect(QuickTarget.parse('telnet://'), isNull);

    final plain = QuickTarget.parse('serial:///dev/cu.usbserial-1410')!;
    expect(plain.isSerial, isTrue);
    expect(plain.address, '/dev/cu.usbserial-1410');
    expect(plain.serial, defaultSerialLine);
    expect(plain.label, 'serial:///dev/cu.usbserial-1410');

    final fast = QuickTarget.parse('serial://COM3:115200')!;
    expect((fast.address, fast.serial!.baud), ('COM3', 115200));
    expect(fast.label, 'serial://COM3:115200');

    final odd = QuickTarget.parse('serial://COM4:9600,7E2,rtscts')!;
    expect(
      odd.serial,
      const SerialLineSpec(
        baud: 9600,
        dataBits: 7,
        parity: ParityKind.even,
        stopBits: 2,
        flow: FlowKind.hardware,
      ),
    );
    expect(odd.label, 'serial://COM4:9600,7E2,rtscts');
    for (final bad in [
      'serial://',
      'serial://COM3:0',
      'serial://COM3:9600,9X1',
    ]) {
      expect(QuickTarget.parse(bad), isNull, reason: bad);
    }
  });

  test('a jump is an SSH address', () {
    expect(parseJumpAddress('telnet://bastion'), isNull);
    expect(parseJumpAddress('serial://COM3'), isNull);
  });

  test('why an address is not one', () {
    expect(QuickTarget.problemOf('ops@web'), isNull);
    expect(QuickTarget.problemOf('serial://COM3'), isNull);
    expect(QuickTarget.problemOf(' '), TargetProblem.empty);
    expect(QuickTarget.problemOf('ops:secret@web'), TargetProblem.password);
    expect(QuickTarget.problemOf('web:0'), TargetProblem.port);
    expect(QuickTarget.problemOf('a b'), TargetProblem.invalid);
    expect(QuickTarget.problemOf('serial://COM3:0'), TargetProblem.invalid);
  });

  test('an address is complete when it cannot be the start of a name', () {
    for (final whole in [
      '10.0.0.5',
      'ops@10.0.0.5',
      '2001:db8::1',
      'fe80::1%en0',
      'web:22',
      'ssh://web',
      'telnet://sw-1',
      'serial://COM3',
    ]) {
      expect(QuickTarget.parse(whole)!.isComplete, isTrue, reason: whole);
    }
    for (final start in ['web', 'web.exam', 'ops@web', '10.0.0']) {
      expect(QuickTarget.parse(start)!.isComplete, isFalse, reason: start);
    }
  });

  test('a port is digits, from 1 to 65535', () {
    expect(parsePort(' 22 '), 22);
    expect(parsePort('65535'), 65535);
    for (final bad in ['', '0', '65536', '+22', '-22', '0x16', 'ssh']) {
      expect(parsePort(bad), isNull, reason: bad);
    }
  });

  test('an address is saved with its protocol and its line', () {
    HostSpec draft(String text) => draftFromTarget(QuickTarget.parse(text)!);

    final telnet = draft('telnet://admin@sw-1.lan');
    expect((telnet.label, telnet.address), ('sw-1.lan', 'sw-1.lan'));
    expect(telnet.settings.protocol, ProtocolKind.telnet);
    expect((telnet.settings.user, telnet.settings.port), ('admin', null));

    final serial = draft('serial:///dev/ttyUSB0:115200');
    expect(serial.address, '/dev/ttyUSB0');
    expect(serial.settings.protocol, ProtocolKind.serial);
    expect(serial.settings.serial!.baud, 115200);

    // Left to the group.
    final ssh = draft('ops@web:2222');
    expect(ssh.settings.protocol, isNull);
    expect((ssh.settings.user, ssh.settings.port), ('ops', 2222));
  });
}
