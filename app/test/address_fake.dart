// Addresses read without the core, for the tests that run without it. The
// rules are the core's (vaelik-proto, target.rs): ffi_test goes through
// [addressesToRead] with both and expects the same.

// The bridge throws the enum itself.
// ignore_for_file: only_throw_errors

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/address.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';

/// A core that only reads addresses.
class AddressApi extends Fake with CoreAddresses implements RustLibApi {}

mixin CoreAddresses on Fake implements RustLibApi {
  @override
  TargetView crateApiAddressParseTarget({required String text}) =>
      readAddress(text);

  @override
  TargetView crateApiAddressParseStoredTarget({required String text}) =>
      readAddress(text, colonInUser: true);
}

/// For the tests that need nothing else of the core: in `setUpAll`.
void initAddresses() => RustLib.initMock(api: AddressApi());

/// One of each kind, good and bad.
const addressesToRead = [
  'bastion',
  ' nas ',
  'ops@bastion:2222',
  'a@b@host',
  '10.0.0.5',
  '::1',
  '2001:db8::1',
  '::1:22',
  '[::1]',
  'ops@[::1]:22',
  'fe80::1%en0',
  '[fe80::1%en0]:22',
  'ssh://web',
  'SSH://deploy@web:22/',
  'telnet://h',
  'Telnet://u@h:2323',
  '',
  '  ',
  'a b',
  '@host',
  'user@',
  '[foo]',
  '[10.0.0.5]:22',
  'ops@[web.example.com]:2222',
  '[]',
  '[]:22',
  '[-h]:22',
  '[web:22]',
  '[a/b]',
  '[::1',
  '[::1]22',
  '[::1]:',
  'host:22:33',
  'host:',
  'host:0',
  'host:65535',
  'host:65536',
  'host:port',
  'host:+22',
  'host:0x16',
  'user:secret@host',
  'user:@host',
  'user:secret@host:0',
  'user:secret@',
  'admin:web@warpgate:2222',
  'ssh://admin:web@[::1]:22',
  'admin:web@corp@warpgate',
  'ssh://',
  'ssh://web/home',
  'http://web',
  'web/',
  '-oProxyCommand=x',
  'ops@-h',
  'fe80::1%',
];

/// As `parse_target`, or as `parse_stored_target` with [colonInUser].
TargetView readAddress(String written, {bool colonInUser = false}) {
  var rest = written.trim();
  if (rest.isEmpty) throw TargetProblem.empty;
  final lower = rest.toLowerCase();
  final telnet = lower.startsWith('telnet://');
  final scheme = telnet || lower.startsWith('ssh://');
  if (scheme) {
    rest = rest.substring(rest.indexOf('://') + 3);
    if (rest.endsWith('/')) rest = rest.substring(0, rest.length - 1);
  }
  if (rest.contains('://') || rest.contains(RegExp(r'[\s\x00-\x1f\x7f]'))) {
    throw TargetProblem.invalid;
  }
  String? user;
  final at = rest.lastIndexOf('@');
  if (at >= 0) {
    user = rest.substring(0, at);
    rest = rest.substring(at + 1);
    if (user.isEmpty) throw TargetProblem.invalid;
    if (user.contains(':') && !colonInUser) throw TargetProblem.password;
  }
  final (host, port) = _splitPort(rest);
  return TargetView(
    protocol: telnet ? ProtocolKind.telnet : ProtocolKind.ssh,
    user: user,
    host: host,
    port: port == null ? null : _port(port),
    scheme: scheme,
  );
}

(String, String?) _splitPort(String place) {
  if (place.startsWith('[')) {
    final close = place.indexOf(']');
    if (close < 0) throw TargetProblem.invalid;
    final host = place.substring(1, close);
    if (!_isIpv6(host) && !_isName(host)) throw TargetProblem.invalid;
    final after = place.substring(close + 1);
    if (after.isNotEmpty && !after.startsWith(':')) throw TargetProblem.invalid;
    return (host, after.isEmpty ? null : after.substring(1));
  }
  if (_isIpv6(place)) return (place, null);
  final colon = place.lastIndexOf(':');
  final host = colon < 0 ? place : place.substring(0, colon);
  if (!_isName(host)) throw TargetProblem.invalid;
  return (host, colon < 0 ? null : place.substring(colon + 1));
}

bool _isIpv6(String text) {
  final zone = text.indexOf('%');
  final address = InternetAddress.tryParse(
    zone < 0 ? text : text.substring(0, zone),
  );
  return address?.type == InternetAddressType.IPv6 &&
      (zone < 0 || _isName(text.substring(zone + 1)));
}

bool _isName(String text) =>
    text.isNotEmpty &&
    !text.startsWith('-') &&
    !text.contains(RegExp(r'[:\[\]/]'));

int _port(String text) {
  final port = RegExp(r'^[0-9]+$').hasMatch(text) ? int.tryParse(text) : null;
  if (port == null || port < 1 || port > 65535) throw TargetProblem.port;
  return port;
}
