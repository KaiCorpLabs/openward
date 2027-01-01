import 'dart:io' show InternetAddress;

import '../src/rust/api/address.dart';
import '../src/rust/api/vault.dart';
import 'match.dart';

export '../src/rust/api/address.dart' show TargetProblem;

/// 9600 8N1 without flow control: what most consoles use.
const defaultSerialLine = SerialLineSpec(
  baud: 9600,
  dataBits: 8,
  parity: ParityKind.none,
  stopBits: 1,
  flow: FlowKind.none,
);

/// `host`, with its port unless it is the `usual` one; an IPv6 address goes
/// in brackets, so that its port can be told from it.
String hostAndPort(String host, int port, {int usual = 22}) {
  final name = host.contains(':') ? '[$host]' : host;
  return port == usual ? name : '$name:$port';
}

/// An address typed by hand, to connect to without saving a host: by SSH
/// or Telnet, or a serial port of this computer.
class QuickTarget {
  const QuickTarget({
    required this.address,
    this.user,
    this.port,
    this.protocol = ProtocolKind.ssh,
    this.serial,
    this.scheme = false,
  });

  /// A serial port (`/dev/cu.usbserial-1410`, `COM3`) with its settings.
  const QuickTarget.serialPort(String path, SerialLineSpec line)
    : this(address: path, protocol: ProtocolKind.serial, serial: line);

  /// The host, or the serial port.
  final String address;
  final String? user;
  final int? port;
  final ProtocolKind protocol;

  /// With a serial port.
  final SerialLineSpec? serial;

  /// It was written with its protocol in front (`ssh://web`).
  final bool scheme;

  bool get isSerial => protocol == ProtocolKind.serial;

  /// It can only be an address, and not the start of a name: a whole IP
  /// address, or one with its port or its protocol.
  bool get isComplete =>
      scheme ||
      port != null ||
      protocol != ProtocolKind.ssh ||
      InternetAddress.tryParse(address.split('%').first) != null;

  /// As the user would write it: `ops@[::1]:2222`, `telnet://10.0.9.2`,
  /// `serial://COM3:115200`. [parse] reads it back.
  String get label {
    if (isSerial) return 'serial://$address${_line(serial)}';
    final host = address.contains(':') ? '[$address]' : address;
    final plain =
        '${user == null ? '' : '$user@'}$host'
        '${port == null ? '' : ':$port'}';
    return protocol == ProtocolKind.telnet ? 'telnet://$plain' : plain;
  }

  /// `:115200`, `:115200,7E1`, `:9600,8N1,rtscts`: only what differs
  /// from the defaults.
  static String _line(SerialLineSpec? l) {
    if (l == null || l == defaultSerialLine) return '';
    final frame = '${l.dataBits}${_parityLetter[l.parity]}${l.stopBits}';
    final flow = switch (l.flow) {
      FlowKind.none => '',
      FlowKind.software => ',xonxoff',
      FlowKind.hardware => ',rtscts',
    };
    return frame == '8N1' && flow.isEmpty
        ? ':${l.baud}'
        : ':${l.baud},$frame$flow';
  }

  static const _parityLetter = {
    ParityKind.none: 'N',
    ParityKind.odd: 'O',
    ParityKind.even: 'E',
  };

  /// `[ssh://|telnet://][user@]host[:port]`, with `[…]` around an IPv6
  /// address that has a port, read by the core; or
  /// `serial://port[:baud[,8N1[,flow]]]`. Null if it does not parse:
  /// [problemOf] says why.
  static QuickTarget? parse(String text) => _read(text, parseTarget);

  /// [parse], for an address that the app wrote before: a recent connection,
  /// a log, a workspace. A `:` in its user is part of the name, as some
  /// gateways want (`admin:web@warpgate`), and not a password typed by
  /// mistake.
  static QuickTarget? parseStored(String text) =>
      _read(text, parseStoredTarget);

  static QuickTarget? _read(
    String text,
    TargetView Function({required String text}) read,
  ) {
    final trimmed = text.trim();
    if (_isSerial(trimmed)) {
      return _serial(trimmed.substring('serial://'.length));
    }
    try {
      final t = read(text: trimmed);
      return QuickTarget(
        address: t.host,
        user: t.user,
        port: t.port,
        protocol: t.protocol,
        scheme: t.scheme,
      );
    } on TargetProblem {
      return null;
    }
  }

  /// Why [parse] gives nothing; null if it gives an address.
  static TargetProblem? problemOf(String text) {
    final trimmed = text.trim();
    if (_isSerial(trimmed)) {
      return parse(trimmed) == null ? TargetProblem.invalid : null;
    }
    try {
      parseTarget(text: trimmed);
      return null;
    } on TargetProblem catch (problem) {
      return problem;
    }
  }

  static bool _isSerial(String text) =>
      text.toLowerCase().startsWith('serial://');

  static QuickTarget? _serial(String text) {
    var path = text;
    var line = defaultSerialLine;
    final colon = text.lastIndexOf(':');
    if (colon > 0) {
      final parts = text.substring(colon + 1).split(',');
      final baud = int.tryParse(parts.first);
      // Not a speed: the colon is the port's own (`\\.\COM10:` is not
      // written so, but a path could have one).
      if (baud != null) {
        if (baud < 1) return null;
        path = text.substring(0, colon);
        line = SerialLineSpec(
          baud: baud,
          dataBits: line.dataBits,
          parity: line.parity,
          stopBits: line.stopBits,
          flow: line.flow,
        );
        if (parts.length > 1) {
          final f = RegExp(r'^([5-8])([NOE])([12])$')
              .firstMatch(parts[1].toUpperCase());
          if (f == null) return null;
          line = SerialLineSpec(
            baud: baud,
            dataBits: int.parse(f[1]!),
            parity: _parityLetter.entries
                .firstWhere((e) => e.value == f[2])
                .key,
            stopBits: int.parse(f[3]!),
            flow: line.flow,
          );
        }
        if (parts.length > 2) {
          final flow = switch (parts[2].toLowerCase()) {
            'xonxoff' => FlowKind.software,
            'rtscts' => FlowKind.hardware,
            _ => null,
          };
          if (flow == null || parts.length > 3) return null;
          line = SerialLineSpec(
            baud: line.baud,
            dataBits: line.dataBits,
            parity: line.parity,
            stopBits: line.stopBits,
            flow: flow,
          );
        }
      }
    }
    return path.isEmpty ? null : QuickTarget.serialPort(path, line);
  }
}

/// A jump through an address, from the same notation (SSH only).
JumpSpec? parseJumpAddress(String text) {
  final t = QuickTarget.parse(text);
  return t == null || t.protocol != ProtocolKind.ssh
      ? null
      : JumpSpec(address: t.address, user: t.user, port: t.port);
}

/// A port written in a field: digits only, from 1 to 65535.
int? parsePort(String text) {
  final trimmed = text.trim();
  if (!RegExp(r'^[0-9]{1,5}$').hasMatch(trimmed)) return null;
  final port = int.parse(trimmed);
  return port >= 1 && port <= 65535 ? port : null;
}

/// What to fill in to save an address as a host. SSH is left unsaid, so
/// that the group of the host can still choose.
HostSpec draftFromTarget(QuickTarget t) => HostSpec(
  label: t.address,
  address: t.address,
  settings: SettingsSpec(
    user: t.user,
    port: t.port,
    protocol: t.protocol == ProtocolKind.ssh ? null : t.protocol,
    serial: t.serial,
  ),
);

/// Whether what is typed goes before the saved hosts that match it:
/// `10.0.0.5` is an address, and not the start of 10.0.0.50. A host that is
/// called so, or is there, still goes first.
bool typedFirst(
  QuickTarget? typed,
  Iterable<HostView> found,
  HostMatcher matcher,
) => typed != null && typed.isComplete && !found.any(matcher.isExact);
