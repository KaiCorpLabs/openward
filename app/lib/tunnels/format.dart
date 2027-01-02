// A tunnel in words: where it goes and why it failed.

import 'dart:io' show Platform;

import '../l10n/l10n.dart';
import '../src/rust/api/tunnels.dart';
import '../tabs/messages.dart';
import 'tunnels.dart';

/// `localhost:5433 → 10.0.4.21:5432`, `localhost:1080 (SOCKS5)`,
/// `web-2:8080 → localhost:5173`.
String forwardText(TunnelView t) {
  final s = t.spec;
  final here = '${listenText(t)}:${s.listenPort}';
  final dest = '${s.destHost}:${s.destPort}';
  return switch (s.kind) {
    TunnelKind.local => '$here → $dest',
    TunnelKind.dynamic_ => '$here (SOCKS5)',
    TunnelKind.remote => '${t.hostLabel}:${s.listenPort} → $dest',
  };
}

/// Whether a port that the system does not let be used is one of those that
/// only an administrator may. Windows has none: it keeps some for itself.
bool needsAdmin(int port) => port < 1024 && !Platform.isWindows;

/// Why it failed, in words.
String tunnelErrorText(AppLocalizations l, TunnelView t) {
  final e = t.error;
  if (e == null) return '';
  return switch (e.kind) {
    TunnelErrorKind.portInUse =>
      e.remote
          ? l.tunnelRemotePortBusy(e.port, t.hostLabel)
          : l.tunnelPortBusy(e.port),
    TunnelErrorKind.portNotAllowed =>
      needsAdmin(e.port)
          ? l.tunnelPortNeedsAdmin(e.port)
          : l.tunnelPortNotAllowed(e.port),
    TunnelErrorKind.badAddress => l.tunnelBadAddress,
    TunnelErrorKind.connection =>
      e.failure == null ? l.failureOther : failureText(l, e.failure!),
    TunnelErrorKind.lost => l.tunnelLostBody(t.hostLabel),
    TunnelErrorKind.other => l.failureOther,
  };
}
