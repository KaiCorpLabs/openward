// What is going on that ends if the app does: what the system is asked to
// keep alive in the background (`SessionKeeper`), and what Back must not end.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/vault_state.dart';
import '../l10n/l10n.dart';
import '../sftp/transfers.dart';
import '../src/rust/api/tunnels.dart' show TunnelStateKind;
import '../terminal/controller.dart';
import '../tunnels/tunnels.dart';
import 'tabs.dart';

/// Work under way, not tabs: a session that ended keeps its tab but needs
/// nothing, and a copy goes on with its browser closed. Quitting asks about
/// more (`close_guard.dart`): what is paused is lost with the app, but does
/// not need it awake.
@immutable
class BackgroundWork {
  const BackgroundWork({
    this.sessions = 0,
    this.transfers = 0,
    this.tunnels = 0,
  });

  /// Terminals connecting, up or coming back.
  final int sessions;

  /// Copies running or waiting their turn.
  final int transfers;

  /// Tunnels open, opening or coming back. Not those that wait for their
  /// host: there is nothing they do meanwhile.
  final int tunnels;

  int get count => sessions + transfers + tunnels;
  bool get any => count > 0;

  /// "2 sesiones abiertas · 1 transferencia en curso".
  String text(AppLocalizations l) => [
    if (sessions > 0) l.quitSessions(sessions),
    if (transfers > 0) l.quitTransfers(transfers),
    if (tunnels > 0) l.quitTunnels(tunnels),
  ].join(' · ');

  @override
  bool operator ==(Object other) =>
      other is BackgroundWork &&
      other.sessions == sessions &&
      other.transfers == transfers &&
      other.tunnels == tunnels;

  @override
  int get hashCode => Object.hash(sessions, transfers, tunnels);
}

class BackgroundWorkNotifier extends Notifier<BackgroundWork> {
  /// The sessions listened to: each says when its phase changes.
  final Set<TerminalController> _heard = {};
  BackgroundWork _last = const BackgroundWork();

  @override
  BackgroundWork build() {
    final queue = ref.watch(transferQueueProvider);
    final board = ref.watch(tunnelBoardProvider);
    ref.listen(tabsProvider, (_, tabs) {
      _hear(tabs.sessions.toSet());
      _count();
    });
    ref.listen(securityProvider, (before, now) {
      // The queue stopped asking: locked, the core shows it nothing. The
      // tunnels are read again with the vault.
      if (vaultVisible(now) && before != null && !vaultVisible(before)) {
        queue.poke();
      }
      _count();
    });
    queue.addListener(_count);
    board.addListener(_count);
    ref.onDispose(() {
      queue.removeListener(_count);
      board.removeListener(_count);
      _hear(const {});
    });
    _hear(ref.read(tabsProvider).sessions.toSet());
    return _last = _now();
  }

  void _hear(Set<TerminalController> sessions) {
    for (final c in _heard.difference(sessions)) {
      c.removeListener(_count);
    }
    for (final c in sessions.difference(_heard)) {
      c.addListener(_count);
    }
    _heard
      ..clear()
      ..addAll(sessions);
  }

  void _count() {
    final now = _now();
    if (now != _last) state = _last = now;
  }

  BackgroundWork _now() {
    final sessions = _heard
        .where((c) => !c.isDisposed && c.phase != Phase.closed)
        .length;
    // Locked, the core answers that there are no copies or tunnels, though
    // they go on: the last known stays until it opens. Asked of the core:
    // its notice of the lock may come after the empty answer.
    if (!vaultVisible(ref.read(vaelikProvider).securityState())) {
      return BackgroundWork(
        sessions: sessions,
        transfers: _last.transfers,
        tunnels: _last.tunnels,
      );
    }
    return BackgroundWork(
      sessions: sessions,
      transfers: ref.read(transferQueueProvider).underway,
      tunnels: ref
          .read(tunnelBoardProvider)
          .tunnels
          .where(
            (t) =>
                t.state == TunnelStateKind.open ||
                t.state == TunnelStateKind.opening ||
                t.state == TunnelStateKind.reconnecting,
          )
          .length,
    );
  }
}

final backgroundWorkProvider =
    NotifierProvider<BackgroundWorkNotifier, BackgroundWork>(
      BackgroundWorkNotifier.new,
    );
