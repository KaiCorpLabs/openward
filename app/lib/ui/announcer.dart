import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../logs/logs.dart' show logStopTitle;
import '../src/rust/api/logs.dart' show LogStop;
import '../src/rust/api/session.dart';
import '../src/rust/api/tunnels.dart';
import '../tabs/messages.dart';
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../tunnels/tunnels.dart';
import '../tunnels/tunnels_page.dart';

/// Says `message` to screen readers, leaving the focus where it is.
void announce(BuildContext context, String message) {
  if (message.isEmpty) return;
  unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      Directionality.of(context),
    ),
  );
}

/// Tells screen readers what changes away from the focus: a session that
/// connects, drops, stops answering, asks something, waits for a key to be
/// touched or is no longer recorded, what its server says before it lets
/// anyone in, and a tunnel that opens or fails.
/// The focus stays where it is.
class Announcer extends ConsumerStatefulWidget {
  const Announcer({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<Announcer> createState() => _AnnouncerState();
}

class _AnnouncerState extends ConsumerState<Announcer> {
  /// How each one was: its phase, its questions, what it waits for, why its
  /// log stopped, what its server had said and whether it did not answer.
  final Map<
    TerminalController,
    (Phase, int, StageView?, LogStop?, BannerView?, bool)
  >
  _sessions = {};

  /// When each host's login last asked for something: with several sessions
  /// waiting for it, they all show it, and it is one thing to answer.
  final Map<(Object, Object?), DateTime> _asked = {};
  final Map<String, TunnelStateKind> _tunnels = {};
  late final TunnelBoard _board = ref.read(tunnelBoardProvider);

  @override
  void initState() {
    super.initState();
    for (final t in _board.tunnels) {
      _tunnels[t.id] = t.state;
    }
    _board.addListener(_onTunnels);
  }

  @override
  void dispose() {
    _board.removeListener(_onTunnels);
    for (final c in _sessions.keys) {
      c.removeListener(_onSessions);
    }
    super.dispose();
  }

  void _say(String message) {
    if (mounted) announce(context, message);
  }

  /// Follows the sessions that are open now.
  void _track(Iterable<TerminalController> open) {
    final now = open.where((c) => !c.isDisposed).toSet();
    for (final gone in _sessions.keys.where((c) => !now.contains(c)).toList()) {
      gone.removeListener(_onSessions);
      _sessions.remove(gone);
    }
    for (final c in now) {
      if (_sessions.containsKey(c)) continue;
      _sessions[c] = (
        c.phase,
        c.prompts.length,
        c.stage,
        c.logStopped,
        c.banner,
        c.stalledSince != null,
      );
      c.addListener(_onSessions);
    }
  }

  void _onSessions() {
    final l = context.l10n;
    for (final MapEntry(
          key: c,
          value: (was, asked, before, unrecorded, heard, silent),
        )
        in _sessions.entries.toList()) {
      if (c.isDisposed) continue;
      final name = c.displayTitle;
      if (c.phase != was) {
        _say(switch (c.phase) {
          Phase.connected => l.announceConnected(name),
          Phase.reconnecting when c.awaitingUnlock => l.announceAwaitingUnlock(
            name,
          ),
          Phase.reconnecting => l.announceReconnecting(name),
          Phase.closed when c.closed?.failure != null => l.announceFailed(
            name,
            _why(l, c.closed!.failure!),
          ),
          Phase.closed => l.announceClosed(name),
          _ => '',
        });
      }
      // Once, however long it lasts. Cut or back after that, it is told
      // above.
      final stalled = c.stalledSince != null;
      if (stalled && !silent) {
        _say(l.notResponding(name));
      } else if (silent && !stalled && c.phase == was) {
        _say(l.announceAnswering(name));
      }
      // Coming back by itself, it is said only if that fails.
      final banner = c.phase == Phase.reconnecting ? heard : c.banner;
      if (banner != null && banner != heard && _isNews(c, banner)) {
        final said = banner.text.split('\n').where((l) => l.trim().isNotEmpty);
        _say([l.serverSays(banner.label), ...said.take(_saidLines)].join('\n'));
      }
      if (c.prompts.length > asked && _isNews(c)) {
        _say(
          c.together > 1
              ? l.announcePromptTogether(name, c.together)
              : l.announcePrompt(name),
        );
      }
      final stage = c.stage;
      if (stage != null &&
          takesTouch(stage) &&
          stage.stage != before?.stage &&
          _isNews(c, stage)) {
        _say(stageText(l, stage));
      }
      final stopped = c.logStopped;
      if (stopped != null && stopped != unrecorded) {
        _say(l.announceLogStopped(name, logStopTitle(l, stopped)));
      }
      _sessions[c] = (
        c.phase,
        c.prompts.length,
        stage,
        stopped,
        banner,
        stalled,
      );
    }
  }

  /// Why it could not connect. Of a key that changed, not its fingerprint:
  /// read out, it is a minute of letters. It is on the card.
  String _why(AppLocalizations l, FailureView f) =>
      f.kind == FailureKind.hostKeyChanged
      ? '${l.keyChangedTitle(f.label)}. ${l.keyChangedBody}'
      : failureText(l, f);

  /// So much of what a server says: all of it is on its card.
  static const _saidLines = 6;

  /// Whether what `c` asks for (an answer, or the touch of a key), or what its
  /// server says, has not been told of another session that waits for the same
  /// login. `which` tells them apart; none is an answer.
  bool _isNews(TerminalController c, [Object? which]) {
    final what = (c.hostId ?? c.target?.label ?? c, which);
    final now = DateTime.now();
    final last = _asked[what];
    _asked[what] = now;
    return c.together < 2 ||
        last == null ||
        now.difference(last) >= const Duration(seconds: 1);
  }

  void _onTunnels() {
    final l = context.l10n;
    for (final t in _board.tunnels) {
      final was = _tunnels[t.id];
      _tunnels[t.id] = t.state;
      if (was == null || was == t.state) continue;
      _say(switch (t.state) {
        TunnelStateKind.open => l.announceTunnelOpen(t.spec.label, t.port),
        TunnelStateKind.reconnecting when was == TunnelStateKind.open =>
          l.announceTunnelLost(t.spec.label),
        // This one waits for the person.
        TunnelStateKind.waiting => l.announceTunnelWaiting(
          t.spec.label,
          t.hostLabel,
        ),
        TunnelStateKind.failed when t.error?.kind == TunnelErrorKind.lost =>
          l.announceTunnelLost(t.spec.label),
        TunnelStateKind.failed => l.announceTunnelFailed(
          t.spec.label,
          tunnelErrorText(l, t),
        ),
        _ => '',
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    _track(ref.watch(tabsProvider).sessions);
    return widget.child;
  }
}
