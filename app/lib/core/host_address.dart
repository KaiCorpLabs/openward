import '../src/rust/api/vault.dart';
import 'address.dart' show hostAndPort;

extension SerialLineChange on SerialLineSpec {
  SerialLineSpec copyWith({
    int? baud,
    int? dataBits,
    ParityKind? parity,
    int? stopBits,
    FlowKind? flow,
  }) => SerialLineSpec(
    baud: baud ?? this.baud,
    dataBits: dataBits ?? this.dataBits,
    parity: parity ?? this.parity,
    stopBits: stopBits ?? this.stopBits,
    flow: flow ?? this.flow,
  );

  /// `8N1`, `7E2`.
  String get frame =>
      '$dataBits${switch (parity) {
        ParityKind.none => 'N',
        ParityKind.odd => 'O',
        ParityKind.even => 'E',
      }}$stopBits';
}

/// How a host is reached, written out: `user@address` with the port when
/// it is not 22, `telnet://address` with it when not 23, or a serial
/// port with its speed and format.
String hostAddress(HostView h) => switch (h.protocol) {
  ProtocolKind.ssh =>
    '${h.user.isEmpty ? '' : '${h.user}@'}${h.address}'
        '${h.port == 22 ? '' : ':${h.port}'}',
  ProtocolKind.telnet =>
    'telnet://${h.address}${h.port == 23 ? '' : ':${h.port}'}',
  ProtocolKind.serial =>
    '${h.address} · ${h.serial?.baud ?? 9600} ${h.serial?.frame ?? '8N1'}',
};

/// What only SSH gives: files, tunnels, keys copied over, the server's
/// system told.
bool overSsh(HostView h) => h.protocol == ProtocolKind.ssh;

/// Include even the default port at decision points. An IPv6 address
/// needs brackets for the port to be unambiguous.
String destinationOf(HostView host) {
  if (!overSsh(host)) return hostAddress(host);
  final who = host.user.isEmpty ? '' : '${host.user}@';
  return '$who${hostAndPort(host.address, host.port, usual: -1)}';
}
