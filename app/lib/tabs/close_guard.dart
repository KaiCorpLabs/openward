import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../l10n/l10n.dart';
import '../security/lock_routes.dart' show ClosesOnLock;
import '../security/state.dart';
import '../sftp/unsaved_edits.dart';
import '../terminal/controller.dart';
import '../ui/confirm.dart';
import '../ui/environment.dart' show shownEnv;
import 'tabs.dart';

/// Closing asks first only when it would cut off a session that is up on
/// a host of a marked environment (production, say), or lose changes to a
/// remote file opened here that never went up. The rest closes at once and
/// comes back with ⌘⇧T; a browser's transfers go on in the app.

ProviderContainer _app(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false);

/// Those of `sessions` that are up on a marked host, with its mark.
List<(TerminalController, String)> _marked(
  BuildContext context,
  Iterable<TerminalController> sessions,
) {
  final library = _app(context).read(libraryProvider);
  return [
    for (final c in sessions)
      if (c.phase == Phase.connected || c.phase == Phase.reconnecting)
        if (c.hostId case final id?)
          if (library.host(id)?.environment case final env?)
            (c, shownEnv(context.l10n, env).name),
  ];
}

Iterable<TerminalController> _sessionsOf(Iterable<OpenTab> tabs) =>
    tabs.whereType<SessionTab>().expand((t) => t.panes.controllers);

/// Whether the remote files opened here from `tabs` can go with them.
Future<bool> _settleEdits(Iterable<OpenTab> tabs, {bool quitting = false}) =>
    settleEdits([
      for (final t in tabs.whereType<SftpTab>()) t.controller.edits,
    ], quitting: quitting);

/// Whether to go ahead and close what holds `sessions`.
Future<bool> _confirm(
  BuildContext context,
  List<(TerminalController, String)> sessions,
) {
  if (sessions.isEmpty) return Future.value(true);
  final l = context.l10n;
  final [(first, env), ...] = sessions;
  return confirmAction(
    context,
    title: sessions.length == 1
        ? l.closeMarkedOne(first.label)
        : l.closeMarkedMany(sessions.length),
    body: sessions.length == 1
        ? l.closeMarkedOneBody(env)
        : l.closeMarkedManyBody(
            [for (final (c, env) in sessions) '${c.label} ($env)'].join(', '),
          ),
    action: l.closeAction,
    danger: true,
  );
}

/// Closes the tabs at `indices`, asking first if that cuts off a marked
/// session or loses changes to a remote file.
Future<void> closeTabs(BuildContext context, List<int> indices) async {
  final app = _app(context);
  final tabs = app.read(tabsProvider).tabs;
  final closing = [for (final i in indices) tabs[i]];
  if (!await _confirm(context, _marked(context, _sessionsOf(closing)))) {
    return;
  }
  if (!await _settleEdits(closing)) return;
  final notifier = app.read(tabsProvider.notifier);
  // By identity: the indices move as tabs go.
  for (final tab in closing) {
    final at = app.read(tabsProvider).tabs.indexOf(tab);
    if (at >= 0) notifier.close(at);
  }
}

/// Closes tab `index`, asking first if that cuts off a marked session.
Future<void> closeTab(BuildContext context, int index) =>
    closeTabs(context, [index]);

/// Closes every tab but `index`, asking first as [closeTabs] does.
Future<void> closeOtherTabs(BuildContext context, int index) {
  final count = _app(context).read(tabsProvider).tabs.length;
  return closeTabs(context, [
    for (var i = 0; i < count; i++)
      if (i != index) i,
  ]);
}

/// Closes one pane of `tab`, asking first if its session is a marked one.
Future<void> closePane(BuildContext context, SessionTab tab, Pane pane) async {
  final app = _app(context);
  final c = pane.controller;
  if (c != null && !await _confirm(context, _marked(context, [c]))) return;
  app.read(tabsProvider.notifier).closePane(tab, pane);
}

/// ⌘W: the active pane when the tab is split, else the tab.
Future<void> closeCurrent(BuildContext context) {
  final state = _app(context).read(tabsProvider);
  final tab = state.current;
  if (tab == null) return Future.value();
  if (tab is SessionTab && tab.panes.isSplit) {
    return closePane(context, tab, tab.panes.active);
  }
  return closeTab(context, state.active);
}

/// Quitting (⌘Q, or closing the window) asks first when it cuts off open
/// sessions, transfers under way or open tunnels, and then if it loses
/// changes to a remote file opened here. True to quit.
///
/// One question at a time, however many times it is asked for, and where
/// it is seen: over the lock screen while the vault is locked, where it
/// says how many and names nothing.
Future<bool> confirmQuit(BuildContext context) {
  final app = _app(context);
  return app.read(quitQuestionProvider).ask(() => _confirmQuit(app));
}

Future<bool> _confirmQuit(ProviderContainer app) async {
  final context = questionsContext;
  if (context == null || !context.mounted) return false;
  final l = context.l10n;
  final locked = !vaultVisible(app.read(securityProvider));
  final tabs = app.read(tabsProvider);
  final sessions = tabs.sessions
      .where(
        (c) =>
            !c.keepLocal &&
            c.savedTmux == null &&
            (c.phase == Phase.connected ||
                c.phase == Phase.running ||
                c.phase == Phase.reconnecting),
      )
      .length;
  // Paused transfers too: the queue does not outlive the app. Nor does what
  // a failed one knows: which file it left half written on the server.
  final work = app.read(openWardProvider).liveWork();
  final what = [
    if (sessions > 0) l.quitSessions(sessions),
    if (work.transfers > 0) l.quitTransfers(work.transfers),
    if (work.tunnels > 0) l.quitTunnels(work.tunnels),
  ];
  // Locked, they can be neither named nor uploaded: how many, in the same
  // question.
  final edits = locked
      ? [
          for (final t in tabs.tabs.whereType<SftpTab>())
            ...t.controller.edits.unsaved,
        ].length
      : 0;
  if ((what.isNotEmpty || edits > 0) &&
      !await confirmAction(
        context,
        title: l.quitTitle,
        // Locking takes it away: it is asked again over the lock.
        content: ClosesOnLock(
          child: SizedBox(
            width: 420,
            child: Text(
              [
                if (what.isNotEmpty) l.quitBody(what.join(', ')),
                if (edits > 0) l.quitLosesEdits(edits),
              ].join('\n\n'),
              style: const TextStyle(height: 1.45),
            ),
          ),
        ),
        action: l.quit,
        danger: true,
      )) {
    return false;
  }
  return locked || await _settleEdits(tabs.tabs, quitting: true);
}

/// The question of whether to quit, while it waits for its answer.
class QuitQuestion {
  Completer<bool>? _open;

  /// Asks `question`, or waits for the one already in front.
  Future<bool> ask(Future<bool> Function() question) {
    if (_open case final open?) return open.future;
    final answer = _open = Completer<bool>();
    unawaited(
      question().then(
        (quit) => _done(answer, quit),
        onError: (Object e, StackTrace s) {
          _done(answer, false);
          Error.throwWithStackTrace(e, s);
        },
      ),
    );
    return answer.future;
  }

  /// The vault locked or opened: what it was asked over is covered or gone,
  /// and with it the question. Not to quit, until asked again.
  void withdraw() {
    if (_open case final open?) _done(open, false);
  }

  void _done(Completer<bool> answer, bool quit) {
    if (answer.isCompleted) return;
    if (identical(_open, answer)) _open = null;
    answer.complete(quit);
  }
}

final quitQuestionProvider = Provider<QuitQuestion>((ref) => QuitQuestion());
