import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../hosts/sidebar.dart' show tabConnections;
import '../l10n/l10n.dart';
import '../logs/logs.dart' show logStopTitle;
import '../security/state.dart';
import '../sftp/dialogs.dart' show fileErrorText;
import '../sftp/queue_view.dart' show jobName;
import '../sftp/transfers.dart';
import '../src/rust/api/logs.dart' show LogStop;
import '../src/rust/api/session.dart';
import '../src/rust/api/sftp.dart';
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

/// Tells screen readers what changes away from the focus: a session or a
/// file browser that connects, drops, stops answering, asks something, waits
/// for a key to be touched or is no longer recorded, what its server says
/// before it lets anyone in, a tunnel that opens or fails, and how the copies
/// ended.
/// The focus stays where it is. With the vault locked it says nothing: it
/// would name what the lock hides. That it locked, the lock itself says.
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
    ConnectionController,
    (Phase, int, StageView?, LogStop?, BannerView?, bool)
  >
  _sessions = {};

  /// When each host's login last asked for something: with several sessions
  /// waiting for it, they all show it, and it is one thing to answer.
  final Map<(Object, Object?), DateTime> _asked = {};
  final Map<String, TunnelStateKind> _tunnels = {};
  late final TunnelBoard _board = ref.read(tunnelBoardProvider);
  late final TransferQueue _queue = ref.read(transferQueueProvider);

  /// The copies known, and whether each was on its way.
  Map<BigInt, bool> _copies = {};

  /// Those that are the save of a file opened from a server, which goes up by
  /// itself: how it went is told apart (`sayUploadFailed`).
  final Set<BigInt> _saves = {};

  /// Those on their way since the last time that none was, and those of them
  /// told to have failed.
  final Set<BigInt> _round = {};
  final Set<BigInt> _toldFailed = {};

  @override
  void initState() {
    super.initState();
    for (final t in _board.tunnels) {
      _tunnels[t.id] = t.state;
    }
    _board.addListener(_onTunnels);
    for (final j in _queue.jobs) {
      _copies[j.id] = j.underway;
      if (_isSave(j)) {
        _saves.add(j.id);
      } else if (j.underway) {
        _round.add(j.id);
      }
    }
    _queue.addListener(_onCopies);
  }

  @override
  void dispose() {
    _board.removeListener(_onTunnels);
    _queue.removeListener(_onCopies);
    for (final c in _sessions.keys) {
      c.removeListener(_onSessions);
    }
    super.dispose();
  }

  void _say(String message) {
    if (!mounted || !vaultVisible(ref.read(securityProvider))) return;
    announce(context, message);
  }

  /// Why its log stopped; a file browser has none.
  static LogStop? _unrecorded(ConnectionController c) =>
      c is TerminalController ? c.logStopped : null;

  /// Follows the connections that are open now.
  void _track(Iterable<ConnectionController> open) {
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
        _unrecorded(c),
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
      final name = c is TerminalController
          ? c.displayTitle
          : l.sftpTabTitle(c.label);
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
      final stopped = _unrecorded(c);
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
  bool _isNews(ConnectionController c, [Object? which]) {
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

  /// Of several copies, one that fails is told at once, and the rest when
  /// none is on its way any more: a folder is many, and each would cut the
  /// one before.
  void _onCopies() {
    for (final j in _queue.jobs) {
      // Asked once: its tab may close later, and the copy stays listed.
      if (!_copies.containsKey(j.id) && _isSave(j)) _saves.add(j.id);
    }
    final jobs = _queue.jobs.where((j) => !_saves.contains(j.id)).toList();
    for (final j in jobs) {
      // A small one may be done by the first time it is heard of.
      if (j.underway || !_copies.containsKey(j.id) || _copies[j.id]!) {
        _round.add(j.id);
      }
      if (j.underway) _toldFailed.remove(j.id);
    }
    _copies = {for (final j in _queue.jobs) j.id: j.underway};
    _saves.retainAll(_copies.keys.toSet());
    if (_round.isEmpty) return;
    final round = jobs.where((j) => _round.contains(j.id)).toList();
    final failed = [
      for (final j in round)
        if (j.state == TransferState.failed && !j.reconnecting) j,
    ];
    final news = failed.where((j) => !_toldFailed.contains(j.id)).toList();
    final l = context.l10n;
    String? why;
    if (news case [final j]) {
      final e = j.error;
      why = l.announceTransferFailed(
        jobName(l, j),
        e == null ? l.jobFailed : fileErrorText(l, e),
      );
    }
    if (round.any((j) => j.underway)) {
      // Cut off together, they fail together.
      if (news.isNotEmpty) _say(why ?? l.queueFailed(news.length));
      _toldFailed.addAll(news.map((j) => j.id));
      return;
    }
    _round.clear();
    _toldFailed.clear();
    final done = round.where((j) => j.state == TransferState.done).toList();
    if (done.isEmpty && failed.isEmpty) return;
    // The only one: why it failed says it all.
    if (why != null && round.length == 1) return _say(why);
    final uncopied = done.fold(0, (n, j) => n + j.uncopied);
    final paused = round.where((j) => j.state == TransferState.paused).length;
    final ended = [
      l.announceTransfersDone(failed.length),
      if (uncopied > 0) l.queueUncopied(uncopied),
      if (paused > 0) l.queuePaused(paused),
    ].join(' · ');
    _say([?why, ended].join('\n'));
  }

  bool _isSave(TransferView j) =>
      j.direction == TransferDirection.upload &&
      ref
          .read(tabsProvider)
          .tabs
          .whereType<SftpTab>()
          .any((t) => t.controller.edits.edits.any((e) => e.local == j.source));

  @override
  Widget build(BuildContext context) {
    _track(ref.watch(tabsProvider).tabs.expand(tabConnections));
    return widget.child;
  }
}
