// How a host and a tab are doing: their mark and its words.

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../ui/widgets.dart';

/// A host's mark: how its open tabs are doing, if it has any.
class HostStatusDot extends StatelessWidget {
  const HostStatusDot(this.sessions, {super.key});

  final List<TerminalController> sessions;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(sessions),
      builder: (context, _) {
        final l = context.l10n;
        final status = hostStatus(sessions);
        return Tooltip(
          message: hostStatusText(l, status),
          child: StatusDot(status),
        );
      },
    );
  }
}

/// Those of `sessions` that are with `h`.
List<TerminalController> sessionsOf(
  HostView h,
  Iterable<TerminalController> sessions,
) => [
  for (final s in sessions)
    if (s.hostId == h.id) s,
];

/// The best of a host's sessions. One that is open but gets no answer goes
/// before one that is still connecting: it may go on, and says more of how
/// the host is doing.
Status hostStatus(Iterable<ConnectionController> sessions) {
  const best = [
    Status.connected,
    Status.warning,
    Status.connecting,
    Status.failed,
  ];
  final all = sessions.map(tabStatus).toSet();
  return best.where(all.contains).firstOrNull ?? Status.idle;
}

/// A host's mark, in words.
String hostStatusText(AppLocalizations l, Status status) => switch (status) {
  Status.connected => l.statusConnected,
  Status.warning => l.statusNotAnswering,
  Status.connecting => l.statusConnecting,
  Status.failed => l.statusFailed,
  Status.idle => l.statusIdle,
};

/// What a tab has connected: its panes' sessions, or its browser's.
Iterable<ConnectionController> tabConnections(OpenTab tab) => switch (tab) {
  SessionTab(:final panes) => panes.controllers,
  SftpTab(:final controller) => [controller],
  PageTab() => const [],
};

/// One connection's mark.
Status tabStatus(ConnectionController c) => switch (c.phase) {
  Phase.connecting || Phase.reconnecting => Status.connecting,
  Phase.connected ||
  Phase.running => c.stalledSince != null ? Status.warning : Status.connected,
  Phase.closed =>
    c.closed?.failure != null || c.error != null ? Status.failed : Status.idle,
};
