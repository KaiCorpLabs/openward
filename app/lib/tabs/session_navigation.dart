import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../core/address.dart' show hostAndPort;
import '../src/rust/api/session.dart' show FailureKind;
import '../ui/widgets.dart' show Status;
import '../src/rust/api/vault.dart' show HostView, ProtocolKind;
import '../ui/vigia_host.dart';
import '../hosts/status.dart' show hostStatusText, tabStatus;
import '../l10n/l10n.dart';
import 'tabs.dart';

/// Destination identity is the live controller, never a tab index or title.
/// A pane can move or disappear while an action is on screen.
typedef OpenDestination = ({
  OpenTab tab,
  Pane? pane,
  ConnectionController connection,
});

Iterable<OpenDestination> openDestinations(TabsState state) sync* {
  for (final tab in state.tabs) {
    switch (tab) {
      case SessionTab(:final panes):
        for (final pane in panes.leaves) {
          final c = pane.controller;
          if (c != null) yield (tab: tab, pane: pane, connection: c);
        }
      case SftpTab(:final controller):
        yield (tab: tab, pane: null, connection: controller);
      case PageTab():
        break;
    }
  }
}

/// Only watched at desktop window level. The most recently viewed
/// terminal survives visits to a library page or a trip to Start.
class _LastDestination extends Notifier<ConnectionController?> {
  @override
  ConnectionController? build() {
    ref.listen(tabsProvider, (_, next) {
      state =
          _front(next) ??
          (openDestinations(next).any((d) => identical(d.connection, state))
              ? state
              : null);
    });
    return _front(ref.read(tabsProvider));
  }

  ConnectionController? _front(TabsState tabs) => switch (tabs.current) {
    SessionTab(:final controller) => controller,
    SftpTab(:final controller) => controller,
    _ => null,
  };
}

final lastDestinationProvider =
    NotifierProvider<_LastDestination, ConnectionController?>(
      _LastDestination.new,
    );

void resumeDestination(WidgetRef ref, ConnectionController connection) {
  final state = ref.read(tabsProvider);
  final target = openDestinations(state)
      .where((d) => identical(d.connection, connection))
      .firstOrNull;
  if (target == null) return;
  final tabs = ref.read(tabsProvider.notifier);
  final tab = target.tab;
  tabs.select(state.tabs.indexOf(tab));
  if (tab is SessionTab && target.pane != null) {
    tabs.focusPaneOf(tab, target.pane!);
    tabs.focusActive(tab);
  }
}

bool connectionCancelled(ConnectionController c) =>
    c.phase == Phase.closed &&
    (c.cancelled ||
        c.closed?.failure?.kind == FailureKind.cancelled ||
        c.closed?.failure?.kind == FailureKind.hostKeyRejected);

/// Declining an unknown key or stopping the attempt is a user decision.
Status desktopStatus(ConnectionController c) =>
    connectionCancelled(c) ? Status.idle : tabStatus(c);

String connectionStateLabel(AppLocalizations l, ConnectionController c) {
  if (connectionCancelled(c)) return l.vigiaCancelled;
  if (c.phase == Phase.closed && c.closed?.failure == null && c.error == null) {
    return l.vigiaClosed;
  }
  if (c.phase == Phase.reconnecting) return l.vigiaReconnecting;
  return hostStatusText(l, tabStatus(c));
}

/// A shell can outlive edits to its saved host. Prefer the actual endpoint
/// and authenticated user reported by the session.
String liveDestination(
  AppLocalizations l,
  ConnectionController c,
  HostView? host,
) {
  if (c.isLocal) return l.vigiaLocalHost;
  final actual = c.connected;
  if (actual != null && actual.host.isNotEmpty) {
    if (actual.protocol == ProtocolKind.serial) return actual.host;
    final who = actual.user;
    final scheme = actual.protocol == ProtocolKind.telnet ? 'telnet://' : '';
    final name = who == null || who.isEmpty ? '' : '$who@';
    return '$scheme$name${hostAndPort(actual.host, actual.port, usual: -1)}';
  }
  if (host != null) return destinationOf(host);
  return c.target?.label ?? l.deletedHost;
}
