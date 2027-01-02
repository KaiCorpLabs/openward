import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/library.dart';
import '../core/local_documents.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../core/vault_state.dart' show vaultVisible;
import '../history/history.dart' show historyPlace;
import '../home/recent.dart';
import '../l10n/l10n.dart';
import '../sftp/sftp_controller.dart';
import '../sftp/transfers.dart';
import '../snippets/snippets.dart'
    show
        SnippetCommand,
        snippetsProvider,
        prepareStartupSnippet,
        reviewSnippetCommands,
        snippetDestination,
        tellNotSent,
        terminalNames;
import '../src/rust/api/vault.dart';
import '../terminal/controller.dart';
import '../core/visible_text.dart' show visibleName;
import '../ui/notices.dart' show appMessenger, appNavigator, reportUncaught;
import 'panes.dart';

export 'panes.dart' show DropSide, Pane, PaneNode, PaneSplit, Panes, paneNames;

/// What a tab holds: terminal sessions in panes, or one of the app's
/// pages. Pages open once; asking for one again brings its tab to the
/// front.
sealed class OpenTab {
  const OpenTab();
}

final class SessionTab extends OpenTab {
  SessionTab(TerminalController first) : panes = Panes(first);

  /// With panes taken from elsewhere: a pane dragged out, say.
  SessionTab.withPanes(this.panes);

  final Panes panes;

  /// The active pane's session; null while that pane asks what to open.
  TerminalController? get controller => panes.active.controller;
}

/// An SFTP browser for a host.
final class SftpTab extends OpenTab {
  SftpTab(this.controller);

  final SftpController controller;
}

enum PageKind {
  hosts,
  sessions,
  settings,
  tunnels,
  identities,
  keys,
  snippets,
  workspaces,
  knownHosts,

  /// Every session, and what was seen in those recorded.
  logs,

  /// One recording, read only.
  log,
}

final class PageTab extends OpenTab {
  const PageTab(this.page);

  final PageKind page;
}

/// The open tabs and which one is in front.
class TabsState {
  const TabsState(this.tabs, this.active);

  final List<OpenTab> tabs;

  /// Index into [tabs]; -1 for the start page, as when there are none.
  final int active;

  OpenTab? get current =>
      active >= 0 && active < tabs.length ? tabs[active] : null;

  /// The front tab's active session, if it is one.
  TerminalController? get currentSession => switch (current) {
    SessionTab(:final controller) => controller,
    _ => null,
  };

  /// Every open session, in every pane of every tab.
  Iterable<TerminalController> get sessions =>
      tabs.whereType<SessionTab>().expand((t) => t.panes.controllers);
}

/// A closed tab, to open again (⌘⇧T): where its sessions connected and
/// how its panes were laid out, or its page or browser. Only that: what
/// was on the screens is gone with them.
sealed class _Closed {}

final class _ClosedPage extends _Closed {
  _ClosedPage(this.page);

  final PageKind page;
}

final class _ClosedSftp extends _Closed {
  _ClosedSftp(this.label, this.hostId, this.target);

  final String label;
  final String? hostId;
  final QuickTarget? target;
}

/// A pane: its session's place, or none (it was asking what to open).
final class _ClosedPane extends _Closed {
  _ClosedPane(TerminalController? c, {required this.active})
    : label = c?.label,
      hostId = c?.hostId,
      target = c?.target;

  final String? label;
  final String? hostId;
  final QuickTarget? target;
  final bool active;
}

final class _ClosedSplit extends _Closed {
  _ClosedSplit(this.axis, this.first, this.second, this.ratio);

  final Axis axis;
  final _Closed first, second;
  final double ratio;
}

/// A tmux session kept on a saved host: of a tab to open again, or, with
/// `ending`, of one closed without a connection to end it over.
typedef _SavedSsh = ({String host, bool ending});

/// How many closed tabs can be opened again.
const _reopenable = 20;

class TabsNotifier extends Notifier<TabsState> {
  /// Every live controller, to dispose with the notifier (`state` cannot be
  /// read while disposing).
  final Set<ConnectionController> _live = {};

  /// Those that quitting let go of ([leaveApp]): on view until it is done.
  final List<TerminalController> _left = [];

  @override
  TabsState build() {
    ref.onDispose(() {
      for (final t in [..._live, ..._left]) {
        if (t is TerminalController) {
          t.dispose(leavingApp: true);
        } else {
          t.dispose();
        }
      }
      _live.clear();
    });
    return const TabsState([], -1);
  }

  /// Rebuilds what watches the tabs after a change inside one.
  void _refresh() => state = TabsState(state.tabs, state.active);

  /// Sessions of saved hosts go by the host's label as it is now: one
  /// renamed while connected shows its new name, in its tab and wherever
  /// else it is named.
  void relabel(Library library) {
    var changed = false;
    for (final c in _live) {
      final id = c.hostId;
      final now = id == null ? null : library.host(id)?.label;
      if (now != null && now != c.label) {
        c.label = now;
        c.notify();
        changed = true;
      }
    }
    if (changed) _refresh();
  }

  TerminalController _start(TerminalController c) {
    _live.add(c);
    if (c.hostId != null) c.onRemoteShellChanged = () => _trackTmux(c);
    c.addListener(() => _closeOnExit(c));
    c.addListener(() => _keepRecent(c));
    c.start();
    return c;
  }

  /// Sessions that are up now, as the recent list knows them.
  final Set<ConnectionController> _up = {};

  /// A session that comes up goes first in the recent connections; when
  /// the last one to its place closes, its entry says when.
  void _keepRecent(ConnectionController c) {
    if (_leaving != null) return;
    final up = c.phase == Phase.connected || c.phase == Phase.running;
    if (up && _up.add(c)) {
      ref.read(recentProvider.notifier).connected(c);
    } else if (c.phase == Phase.closed) {
      _wentDown(c);
    }
  }

  /// There is one entry for each place: while another session to it is up,
  /// it goes on.
  void _wentDown(ConnectionController c) {
    if (!_up.remove(c)) return;
    final where = historyPlace(c);
    if (_up.any((o) => historyPlace(o) == where)) return;
    ref.read(recentProvider.notifier).ended(c);
  }

  /// When a shell ends by itself, its pane (or tab) closes, as the user's
  /// setting says: when it ended well (`exit`, `logout`), or always. Never
  /// for a connection that failed, nor one the user gave up on.
  void _closeOnExit(TerminalController c) {
    final closed = c.closed;
    if (c.phase != Phase.closed || closed == null || c.cancelled) return;
    if (c.isDisposed || closed.failure != null || !_live.contains(c)) return;
    final close = switch (ref.read(settingsProvider).onExit) {
      // Network devices often say nothing of how it ended: that is well.
      OnExit.clean => closed.signal == null && (closed.exitCode ?? 0) == 0,
      // Closing the tab would end what goes on in tmux, when only what
      // showed it was killed.
      OnExit.always => closed.signal == null || _leaves(c) == null,
      OnExit.never => false,
    };
    // After the frame: the event that closed it is still being handled.
    if (close) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (_live.contains(c) && c.phase == Phase.closed) closeSession(c);
      });
    }
  }

  void _add(TerminalController c) {
    final tabs = [...state.tabs, SessionTab(_start(c))];
    state = TabsState(tabs, tabs.length - 1);
  }

  TerminalController _controller({
    required String label,
    String? hostId,
    QuickTarget? target,
    bool reuse = false,
    String? resumeLocal,
    String? savedTmux,
  }) {
    final c = TerminalController(
      app: ref.read(vaelikProvider),
      label: label,
      hostId: hostId,
      target: target,
      scrollback: ref.read(settingsProvider).scrollback,
      reuse: reuse,
      keepLocal:
          hostId == null &&
          target == null &&
          Device.persistentLocal &&
          (resumeLocal != null || ref.read(settingsProvider).persistentLocal),
      resumeLocal: resumeLocal,
      savedTmux: savedTmux,
    );
    // Worked out at each new shell: the host's setting may change.
    if (hostId != null) {
      c.startup = () => prepareStartupSnippet(
        ref.read(libraryProvider),
        ref.read(snippetsProvider),
        c,
        review: (snippet, text) async {
          await WidgetsBinding.instance.endOfFrame;
          final context = appNavigator.currentContext;
          if (context == null || !context.mounted || c.isDisposed) return false;
          return reviewSnippetCommands(
            context,
            label: snippet.spec.label,
            commands: [
              SnippetCommand(
                destination: snippetDestination(
                  c,
                  name: terminalNames(context, state)[c],
                ),
                text: text,
              ),
            ],
            startup: true,
          );
        },
      );
      c.onQueuedLost = () {
        final context = appMessenger.currentContext;
        if (context == null || !ref.mounted) return;
        final name = terminalNames(context, state)[c] ?? c.displayTitle;
        tellNotSent((l) => l.snippetQueuedNotSent(visibleName(name)));
      };
    }
    return c;
  }

  /// A new tab connected to a saved host.
  void openHost(HostView host) =>
      _add(_controller(label: host.label, hostId: host.id));

  /// A new tab connected to an address that is not saved, or to a serial
  /// port (called by its name, without its settings).
  void openAddress(QuickTarget target) => _add(
    _controller(
      label: target.isSerial ? target.address : target.label,
      target: target,
    ),
  );

  /// A local shell's name, in the interface's language.
  String get _localLabel =>
      stringsFor(ref.read(settingsProvider).language).localShell;

  /// A new tab with the user's shell on this machine.
  void openLocal() {
    // No shell of the phone (docs/plan/movil.md): what still asks for one
    // (a shortcut, a recorded local session) does nothing.
    if (!Device.localTerminal) return;
    _add(_controller(label: _localLabel));
  }

  // Only session names and saved host IDs go in this device's vault-protected
  // document. Keep pending changes if the vault locks while SSH is closing,
  // and until they are on disk. Null forgets one.
  final Map<String, _SavedSsh?> _tmuxChanges = {};
  bool _restoredSsh = false;

  // One to end is not a String, for the versions that only know those of
  // open tabs: they pass over it (spec/protected-local-v1.md).
  Map<String, _SavedSsh> _readTmux(LocalDocuments store) {
    final data = store.read(LocalDocument.sshSessions);
    if (data is! Map) return {};
    return {
      for (final MapEntry(:key, :value) in data.entries)
        if (key is String)
          if (value is String)
            key: (host: value, ending: false)
          else if (value case {'end': final String host})
            key: (host: host, ending: true),
    };
  }

  void _saveTmux(String name, _SavedSsh? saved) {
    _tmuxChanges[name] = saved;
    _flushTmux();
  }

  void _flushTmux() {
    if (_tmuxChanges.isEmpty) return;
    final store = ref.read(localDocumentsProvider);
    if (!store.visible) return;
    try {
      final saved = _readTmux(store);
      for (final MapEntry(:key, :value) in _tmuxChanges.entries) {
        if (value == null) {
          saved.remove(key);
        } else {
          saved[key] = value;
        }
      }
      if (saved.isEmpty) {
        store.erase(LocalDocument.sshSessions);
      } else {
        store.write(LocalDocument.sshSessions, {
          for (final MapEntry(:key, :value) in saved.entries)
            key: value.ending ? {'end': value.host} : value.host,
        });
      }
      unawaited(_tmuxWritten(store, {..._tmuxChanges}));
    } catch (e, stack) {
      reportUncaught(e, stack);
    }
  }

  /// Lets go of `changes` once they are on disk, but for what changed again
  /// meanwhile. If they do not get there, the next ones take them along.
  Future<void> _tmuxWritten(
    LocalDocuments store,
    Map<String, _SavedSsh?> changes,
  ) async {
    try {
      await store.written(LocalDocument.sshSessions);
      _tmuxChanges.removeWhere(
        (name, saved) => changes.containsKey(name) && changes[name] == saved,
      );
    } catch (e, stack) {
      reportUncaught(e, stack);
    }
  }

  /// Whether `hostId`'s sessions stay in tmux; null when that cannot be
  /// told because it, its group or its identity is damaged.
  bool? _persists(String hostId) {
    try {
      return ref
              .read(hostsRepositoryProvider)
              .host(hostId)
              .effective
              .persistentSession ==
          true;
    } on VaultError catch (e) {
      return e.kind == VaultErrorKind.damaged ? null : false;
    }
  }

  /// Whether `hostId` says that its sessions do not stay in tmux: not when
  /// what it says cannot be read.
  bool _turnedOff(String hostId) {
    try {
      return ref
              .read(hostsRepositoryProvider)
              .host(hostId)
              .effective
              .persistentSession !=
          true;
    } on VaultError {
      return false;
    }
  }

  /// Its shell ended by itself, and its tmux session with it. One that a
  /// signal ended may be only what showed the session.
  bool _ended(TerminalController c) {
    final closed = c.closed;
    return closed != null && closed.failure == null && closed.signal == null;
  }

  /// The tmux session that a tab leaves on its server, null for none or for
  /// one that ended.
  String? _leaves(TerminalController c) {
    if (c.savedTmux != null) return c.savedTmux;
    if (c.hostId == null) return null;
    final p = c.persistent;
    if (p == null || !p.inTmux) return c.leftTmux;
    return _ended(c) ? null : p.session;
  }

  void _trackTmux(TerminalController c) {
    if (!_live.contains(c)) return;
    if (c.phase == Phase.connected) unawaited(_endLeft(c.hostId!));
    final p = c.persistent;
    if (c.phase == Phase.connected &&
        c.savedTmux == null &&
        p != null &&
        p.inTmux &&
        c.connected?.mosh == false) {
      final app = ref.read(vaelikProvider);
      if (!vaultVisible(app.securityState()) ||
          ref.read(libraryProvider).host(c.hostId!) == null ||
          _persists(c.hostId!) != true) {
        return;
      }
      c.savedTmux = p.session;
      _saveTmux(p.session, (host: c.hostId!, ending: false));
    } else if (c.phase == Phase.closed && _ended(c) && c.savedTmux != null) {
      // A normal shell exit or a confirmed missing remote session. Network
      // and authentication failures keep the bookmark for the next attempt.
      // So does the setting turned off meanwhile: the server is not asked
      // then, and what runs there may go on.
      if (!_turnedOff(c.hostId!)) {
        _saveTmux(c.savedTmux!, null);
      }
      c.savedTmux = null;
    }
  }

  /// Closes for good a tab's tmux session. Kept as one to end until the
  /// server says that it did: there may be no connection to it now, and the
  /// app may quit meanwhile.
  Future<void> _endTmux(TerminalController c, String name) async {
    final host = c.hostId!;
    _saveTmux(name, (host: host, ending: true));
    final ended = await c.session.endPersistentSsh();
    if (!ref.mounted) return;
    if (ended) {
      _saveTmux(name, null);
    } else if (_live.any(
      (o) => o.hostId == host && o.phase == Phase.connected,
    )) {
      // Another tab's connection to the host is up already. Closing does not
      // wait for it: it is kept as one to end.
      unawaited(_endLeft(host));
    }
  }

  /// Ends the sessions that tabs closed without a connection left on
  /// `hostId`, which has one now. Those it does not end wait for the next.
  Future<void> _endLeft(String hostId) async {
    try {
      final store = ref.read(localDocumentsProvider);
      if (!store.visible) return;
      final open = {
        for (final c in _live.whereType<TerminalController>()) c.savedTmux,
      };
      final names = [
        for (final MapEntry(key: name, value: saved) in _readTmux(
          store,
        ).entries)
          if (saved.ending && saved.host == hostId && !open.contains(name))
            name,
      ];
      if (names.isEmpty) return;
      final ended = await ref
          .read(vaelikProvider)
          .endSshSessions(hostId: hostId, names: names);
      if (!ref.mounted || ended.isEmpty) return;
      for (final name in ended) {
        _tmuxChanges[name] = null;
      }
      _flushTmux();
    } on VaultError {
      // Locked meanwhile, or the host does not open: the next connection
      // tries again, and nobody is waiting for this one.
    } catch (e, stack) {
      reportUncaught(e, stack);
    }
  }

  void restoreSshSessions() {
    final app = ref.read(vaelikProvider);
    if (!vaultVisible(app.securityState()) || app.vaultOnboardingRequired()) {
      return;
    }
    _flushTmux();
    for (final c in _live.whereType<TerminalController>()) {
      if (c.hostId != null) _trackTmux(c);
    }
    if (_restoredSsh) return;
    final store = ref.read(localDocumentsProvider);
    if (!store.visible) return;
    try {
      final saved = _readTmux(store);
      final library = ref.read(libraryProvider);
      final restore = <(HostView, String)>[];
      final open = {for (final c in state.sessions) c.savedTmux};
      var damaged = false;
      for (final MapEntry(key: name, value: (host: hostId, :ending))
          in saved.entries) {
        if (open.contains(name)) continue;
        final persists = _persists(hostId);
        if (persists == null) {
          // Set aside is not deleted: it may open at another try.
          damaged = true;
          continue;
        }
        final host = library.host(hostId);
        // Its tab was closed: it waits for a connection to its host.
        if (ending && host != null) continue;
        if (host == null || host.protocol != ProtocolKind.ssh) {
          _tmuxChanges[name] = null;
          continue;
        }
        // It may go on there: it opens again if the setting comes back.
        if (!persists) continue;
        restore.add((host, name));
      }
      addTabs([
        for (final (host, name) in restore)
          SessionTab(
            _start(
              _controller(label: host.label, hostId: host.id, savedTmux: name),
            ),
          ),
      ], front: state.current);
      _restoredSsh = !damaged;
      _flushTmux();
    } catch (e, stack) {
      reportUncaught(e, stack);
    }
  }

  bool _restoredLocals = false;

  Future<void> restoreLocalSessions() async {
    if (!Device.persistentLocal || _restoredLocals) return;
    final app = ref.read(vaelikProvider);
    if (!vaultVisible(app.securityState()) || app.vaultOnboardingRequired()) {
      return;
    }
    _restoredLocals = true;
    try {
      final ids = await app.detachedLocalSessions();
      if (!ref.mounted) return;
      if (!vaultVisible(app.securityState())) {
        _restoredLocals = false;
        return;
      }
      final added = [
        for (final id in ids)
          SessionTab(_start(_controller(label: _localLabel, resumeLocal: id))),
      ];
      addTabs(added, front: state.current);
    } catch (e, stack) {
      _restoredLocals = false;
      if (ref.mounted && vaultVisible(app.securityState())) {
        reportUncaught(e, stack);
      }
    }
  }

  /// Brings a page to the front, opening it if it is not open.
  void openPage(PageKind page) {
    final at = state.tabs.indexWhere((t) => t is PageTab && t.page == page);
    if (at >= 0) return select(at);
    final tabs = [...state.tabs, PageTab(page)];
    state = TabsState(tabs, tabs.length - 1);
  }

  /// The start page in front, the tabs kept: the phone's «Inicio», which
  /// has no tab strip to go back to it from.
  void showStart() {
    if (state.active == -1) return;
    state = TabsState(state.tabs, -1);
  }

  void select(int index) {
    if (index < 0 || index >= state.tabs.length) return;
    state = TabsState(state.tabs, index);
  }

  /// The next (or previous) tab, wrapping around.
  void cycle(int step) {
    final n = state.tabs.length;
    if (n == 0) return;
    select((state.active + step) % n);
  }

  final Set<Future<void>> _closingTerminals = {};

  /// Until what was closed has ended, its tmux session on the server too.
  Future<void> finishTerminalClosures() => Future.wait(_closingTerminals);

  /// Closed too, and still there until the frame that takes their pane.
  final Set<TerminalController> _unmounting = {};

  /// Until the recordings of what was closed are whole.
  Future<void> _settleLogs() async {
    final app = ref.read(vaelikProvider);
    try {
      // That frame may not come any more.
      for (final c in _unmounting) {
        c.session.close();
      }
      await finishTerminalClosures();
      await app.settleLogs();
    } catch (e, stack) {
      reportUncaught(e, stack);
    }
  }

  Future<void>? _leaving;

  /// [leaveApp] was asked, and there is no way back.
  bool get leaving => _leaving != null;

  /// How long the app waits before it quits: for what is being recorded to
  /// end, for a server to end the tmux session of a tab that was just closed,
  /// and for the disk to have the history and the like. It quits all the same.
  static const leavingLimit = Duration(seconds: 4);

  /// Quitting leaves what is open. What is recorded ends as it should, the
  /// recent connections say until when, and what goes on without the app (in
  /// tmux, in GNU Screen) goes on: nothing is closed. Asked again meanwhile,
  /// it is the same one.
  Future<void> leaveApp() => _leaving ??= _leave();

  Future<void> _leave() async {
    ref.read(recentProvider.notifier).left(_up);
    _up.clear();
    final open = _live.whereType<TerminalController>().toList();
    // Without its client, a pane would close, and with it what goes on.
    _live.removeAll(open);
    _left.addAll(open);
    Future<void> leave(TerminalController c) async {
      try {
        await c.session.leave();
      } catch (e, stack) {
        reportUncaught(e, stack);
      }
    }

    await Future.wait([
      ..._closingTerminals,
      ...open.map(leave),
      _settleLogs(),
      _documentsWritten(),
    ]).timeout(leavingLimit, onTimeout: () => const []);
  }

  /// Until what is kept of this device is on disk, with what the terminals
  /// that are closing have to say.
  Future<void> _documentsWritten() async {
    final store = ref.read(localDocumentsProvider);
    await finishTerminalClosures();
    await Future.wait([
      for (final kind in LocalDocument.values)
        // Whoever wrote it is told, if it has to know.
        store.written(kind).catchError((Object _) {}),
    ]);
  }

  void _dispose(ConnectionController c) {
    Future<void>? ending;
    if (c is TerminalController) {
      if (_leaves(c) case final name?) {
        ending = _endTmux(c, name);
      } else if (c.keepLocal) {
        ending = c.session.endPersistentLocal();
      }
    }
    final ended = ending?.catchError((Object e, StackTrace stack) {
      reportUncaught(e, stack);
    });
    if (ended != null) {
      _closingTerminals.add(ended);
      unawaited(ended.whenComplete(() => _closingTerminals.remove(ended)));
    } else if (c is TerminalController) {
      _unmounting.add(c);
    }
    _live.remove(c);
    _wentDown(c);
    // After the frame that unmounts its pane, which may still poll it.
    SchedulerBinding.instance.addPostFrameCallback((_) async {
      if (ended != null) await ended;
      _unmounting.remove(c);
      c.dispose();
    });
  }

  /// Closed tabs, the last one last.
  final List<_Closed> _closed = [];

  void _remember(_Closed closed) {
    _closed.add(closed);
    if (_closed.length > _reopenable) _closed.removeAt(0);
  }

  _Closed _layout(PaneNode node, Pane active) => switch (node) {
    Pane(:final controller) => _ClosedPane(
      controller,
      active: identical(node, active),
    ),
    PaneSplit(:final axis, :final first, :final second, :final ratio) =>
      _ClosedSplit(
        axis,
        _layout(first, active),
        _layout(second, active),
        ratio,
      ),
  };

  /// Whether there is a closed tab to open again.
  bool get canReopen => _closed.isNotEmpty;

  /// Opens the last closed tab (or pane) again, with new connections to
  /// the same places, laid out as it was.
  void reopen() {
    if (_closed.isEmpty) return;
    switch (_closed.removeLast()) {
      case _ClosedPage(:final page):
        openPage(page);
      case _ClosedSftp(:final label, :final hostId, :final target):
        openSftp(hostId: hostId, target: target, label: label);
      case final layout:
        Pane? active;
        PaneNode build(_Closed n) => switch (n) {
          _ClosedPane(:final label, :final hostId, :final target) => () {
            final pane = Pane(
              label == null
                  ? null
                  : _start(
                      _controller(label: label, hostId: hostId, target: target),
                    ),
            );
            if (n.active) active = pane;
            return pane;
          }(),
          _ClosedSplit(
            :final axis,
            :final first,
            :final second,
            :final ratio,
          ) =>
            PaneSplit(axis, build(first), build(second), ratio),
          _ClosedPage() || _ClosedSftp() => throw StateError('not a pane'),
        };
        final root = build(layout);
        addTabs([SessionTab.withPanes(Panes.of(root, active: active))]);
    }
  }

  /// Closes a tab; the one after it (or before, at the end) comes to front.
  void close(int index) {
    if (index < 0 || index >= state.tabs.length) return;
    final tabs = [...state.tabs];
    final closed = tabs.removeAt(index);
    _remember(switch (closed) {
      SessionTab(:final panes) => _layout(panes.root, panes.active),
      SftpTab(:final controller) => _ClosedSftp(
        controller.label,
        controller.hostId,
        controller.target,
      ),
      PageTab(:final page) => _ClosedPage(page),
    });
    switch (closed) {
      case SessionTab(:final panes):
        panes.controllers.forEach(_dispose);
      case SftpTab(:final controller):
        _dispose(controller);
      case PageTab():
    }
    var active = state.active;
    if (index < active || active >= tabs.length) active--;
    // With the start page in front (a phone's list of tabs closes them from
    // there), it stays.
    state = TabsState(
      tabs,
      tabs.isEmpty || state.active < 0 ? -1 : active.clamp(0, tabs.length - 1),
    );
  }

  /// ⌘W: the active pane when the tab is split, else the tab.
  void closeCurrent() {
    final tab = state.current;
    if (tab is SessionTab && tab.panes.isSplit) {
      return closePane(tab, tab.panes.active);
    }
    close(state.active);
  }

  /// Whether `pane` is still there: its shell may end, and it close, while
  /// a menu or a question waits, or while it is dragged.
  bool _holds(SessionTab tab, Pane pane) =>
      state.tabs.contains(tab) && tab.panes.leaves.contains(pane);

  /// Closes one pane; with the last one, the tab goes. Nothing if it is
  /// closed already.
  void closePane(SessionTab tab, Pane pane) {
    if (!_holds(tab, pane)) return;
    if (!tab.panes.isSplit) return close(state.tabs.indexOf(tab));
    final c = pane.controller;
    tab.panes.remove(pane);
    // Opened again, it comes back in a tab of its own.
    if (c != null) _remember(_ClosedPane(c, active: true));
    if (c != null) _dispose(c);
    _refresh();
    focusActive(tab);
  }

  /// Closes the tab or pane of a terminal or a browser.
  void closeConnection(ConnectionController c) {
    if (c is TerminalController) return closeSession(c);
    final at = state.tabs.indexWhere(
      (t) => t is SftpTab && identical(t.controller, c),
    );
    if (at >= 0) close(at);
  }

  /// An SFTP tab for a saved host or an address; the one open for it, if
  /// there is one, comes to the front.
  void openSftp({String? hostId, QuickTarget? target, required String label}) {
    assert(hostId != null || target != null);
    final at = state.tabs.indexWhere(
      (t) =>
          t is SftpTab &&
          t.controller.hostId == hostId &&
          t.controller.target?.label == target?.label,
    );
    if (at >= 0) return select(at);
    final tabs = [
      ...state.tabs,
      SftpTab(startSftp(hostId: hostId, target: target, label: label)),
    ];
    state = TabsState(tabs, tabs.length - 1);
  }

  /// A browser started for a tab put together elsewhere (a workspace).
  SftpController startSftp({
    String? hostId,
    QuickTarget? target,
    required String label,
  }) {
    final c = SftpController(
      app: ref.read(vaelikProvider),
      label: label,
      hostId: hostId,
      target: target,
      queue: ref.read(transferQueueProvider),
    );
    _live.add(c);
    if (hostId != null) {
      var up = false;
      c.addListener(() {
        final was = up;
        up = c.phase == Phase.connected;
        if (up && !was && _live.contains(c)) unawaited(_endLeft(hostId));
      });
    }
    c.start();
    return c;
  }

  /// A session started for a pane put together elsewhere (a workspace): a
  /// saved host, an address, or (neither) a local shell.
  TerminalController startSession({
    HostView? host,
    QuickTarget? target,
    bool reuse = false,
  }) {
    assert(host != null || target != null || Device.localTerminal);
    return _start(
      host != null
          ? _controller(label: host.label, hostId: host.id, reuse: reuse)
          : target != null
          ? _controller(label: target.label, target: target)
          : _controller(label: _localLabel),
    );
  }

  /// Adds tabs put together elsewhere, after the open ones, with `front`
  /// in front.
  void addTabs(List<OpenTab> added, {OpenTab? front}) {
    if (added.isEmpty) return;
    final tabs = [...state.tabs, ...added];
    final shown = front ?? added.first;
    state = TabsState(tabs, tabs.indexOf(shown));
    if (shown is SessionTab) focusActive(shown);
  }

  /// The SFTP tab for the host of the front tab's session.
  void openSftpHere() {
    final c = state.currentSession;
    if (c == null || !c.overSsh) return;
    openSftp(hostId: c.hostId, target: c.target, label: c.label);
  }

  /// Closes the pane (or tab) a session is in.
  void closeSession(TerminalController c) {
    for (final tab in state.tabs.whereType<SessionTab>()) {
      for (final pane in tab.panes.leaves) {
        if (pane.controller == c) return closePane(tab, pane);
      }
    }
  }

  /// Splits the front tab's active pane: right of it ([Axis.horizontal])
  /// or below. The new pane asks what to open.
  void split(Axis axis) {
    final tab = state.current;
    if (tab is! SessionTab) return;
    tab.panes.split(axis);
    _refresh();
  }

  /// Opens a session in a pane that asked: a saved host, an address, or
  /// (neither) a local shell, where this device has one.
  void fillPane(
    SessionTab tab,
    Pane pane, {
    HostView? host,
    QuickTarget? target,
  }) {
    if (host == null && target == null && !Device.localTerminal) return;
    final c = startSession(host: host, target: target);
    tab.panes.fill(pane, c);
    _refresh();
    focusActive(tab);
  }

  /// The same host as the pane it was split from (or a local shell).
  void fillSame(SessionTab tab, Pane pane) {
    final from = pane.from;
    final host = from?.hostId == null
        ? null
        : ref.read(libraryProvider).host(from!.hostId!);
    fillPane(tab, pane, host: host, target: from?.target);
  }

  /// Moves the keyboard to the pane in `direction`.
  void focusPane(AxisDirection direction) {
    final tab = state.current;
    if (tab is! SessionTab) return;
    final next = tab.panes.neighbor(direction);
    if (next == null) return;
    tab.panes.focus(next);
    _refresh();
    focusActive(tab);
  }

  void focusPaneOf(SessionTab tab, Pane pane) {
    if (identical(tab.panes.active, pane)) return;
    tab.panes.focus(pane);
    _refresh();
  }

  /// Gives the keyboard back to the active pane, its terminal or what asks
  /// what to open, after the frame (a click on a pane's header or menu may
  /// have taken it).
  void focusActive(SessionTab tab) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final Pane(:controller, :focusPicker) = tab.panes.active;
      (controller == null ? focusPicker : controller.focusTerminal)?.call();
    });
  }

  void toggleMaximize() {
    final tab = state.current;
    if (tab is! SessionTab) return;
    tab.panes.toggleMaximize();
    // The menu bar says which of the two it does.
    _refresh();
  }

  /// ⌘⇧B: broadcast on or off in the front tab (it needs two panes).
  void toggleBroadcast() {
    final tab = state.current;
    if (tab is! SessionTab) return;
    tab.panes.setBroadcast(!tab.panes.broadcast);
    _refresh();
    focusActive(tab);
  }

  /// Moves a tab to the gap before `gap` (0 to the number of tabs), as
  /// dropping between tabs says.
  void moveToGap(int from, int gap) => move(from, gap > from ? gap - 1 : gap);

  /// A tab dropped on the `side` half of `at`: its panes join `target`,
  /// and it closes (its sessions go on, in their new place).
  void dropTab(OpenTab dragged, SessionTab target, Pane at, DropSide side) {
    if (dragged is! SessionTab || identical(dragged, target)) return;
    if (!state.tabs.contains(dragged) || !_holds(target, at)) return;
    final tabs = [...state.tabs]..remove(dragged);
    target.panes.insertBeside(
      at,
      dragged.panes.root,
      side,
      focus: dragged.panes.active,
    );
    state = TabsState(tabs, tabs.indexOf(target));
    focusActive(target);
  }

  /// A pane dragged by its header onto the `side` half of `at`, in its own
  /// tab or another. A tab left without panes closes.
  void dropPane(
    SessionTab from,
    Pane pane,
    SessionTab target,
    Pane at,
    DropSide side,
  ) {
    if (identical(pane, at)) return;
    if (!_holds(from, pane) || !_holds(target, at)) return;
    final tabs = [...state.tabs];
    if (identical(from, target)) {
      target.panes.move(pane, at, side);
    } else {
      // False for its only one: the tab goes with it.
      if (!from.panes.remove(pane)) tabs.remove(from);
      target.panes.insertBeside(at, pane, side, focus: pane);
    }
    state = TabsState(tabs, tabs.indexOf(target));
    focusActive(target);
  }

  /// A pane (or a tab of one pane) dropped on a half of itself: it moves
  /// to that half, and the other half is a new pane that asks what to open
  /// (the same host first). With one terminal, the way to split by
  /// dragging.
  void splitAround(SessionTab tab, Pane pane, DropSide side) {
    if (!_holds(tab, pane)) return;
    final fresh = Pane(null, pane.controller);
    final other = switch (side) {
      DropSide.left => DropSide.right,
      DropSide.right => DropSide.left,
      DropSide.top => DropSide.bottom,
      DropSide.bottom => DropSide.top,
    };
    tab.panes.insertBeside(pane, fresh, other, focus: fresh);
    state = TabsState(state.tabs, state.tabs.indexOf(tab));
  }

  /// A pane dragged onto the tab bar: a tab of its own, in that gap.
  void detachPane(SessionTab from, Pane pane, int gap) {
    if (!_holds(from, pane)) return;
    if (!from.panes.isSplit) return moveToGap(state.tabs.indexOf(from), gap);
    from.panes.remove(pane);
    final tab = SessionTab.withPanes(Panes.of(pane));
    final tabs = [...state.tabs]..insert(gap.clamp(0, state.tabs.length), tab);
    state = TabsState(tabs, tabs.indexOf(tab));
    focusActive(tab);
  }

  /// A pane in a tab of its own, right after its tab.
  void moveToNewTab(SessionTab from, Pane pane) {
    final at = state.tabs.indexOf(from);
    if (at >= 0) detachPane(from, pane, at + 1);
  }

  /// Swaps a pane with its neighbour in the split.
  void swapPane(SessionTab tab, Pane pane) {
    final other = tab.panes.swapPartner(pane);
    if (other == null) return;
    tab.panes.swap(pane, other);
    _refresh();
    focusActive(tab);
  }

  /// The pane asks again what to open; its session goes on in a tab of its
  /// own, right after this one, so nothing is closed by surprise.
  void openOtherHere(SessionTab tab, Pane pane) {
    final c = pane.controller;
    if (c == null || !_holds(tab, pane)) return;
    tab.panes.empty(pane);
    final moved = SessionTab.withPanes(Panes.of(Pane(c)));
    final tabs = [...state.tabs]..insert(state.tabs.indexOf(tab) + 1, moved);
    state = TabsState(tabs, tabs.indexOf(tab));
  }

  /// A tab already open, brought into a pane that asked what to open: its
  /// panes take that place, and it closes.
  void bringTab(OpenTab other, SessionTab target, Pane pane) {
    if (other is! SessionTab || identical(other, target)) return;
    if (!state.tabs.contains(other)) return;
    final tabs = [...state.tabs]..remove(other);
    target.panes.replace(pane, other.panes.root, focus: other.panes.active);
    state = TabsState(tabs, tabs.indexOf(target));
    focusActive(target);
  }

  /// A host, or a tab already open, beside the front tab's active pane (on
  /// its right).
  void splitWith({HostView? host, OpenTab? other}) {
    final target = state.current;
    if (target is! SessionTab) return;
    final at = target.panes.active;
    if (other != null) return dropTab(other, target, at, DropSide.right);
    if (host != null) dropHost(host, target, at, DropSide.right);
  }

  /// ⌘⌥=: the same room for every pane of the front tab.
  void equalize() {
    final tab = state.current;
    if (tab is! SessionTab || !tab.panes.isSplit) return;
    tab.panes.equalize();
  }

  /// Gives the front tab's active pane `by` more of its split's room, from
  /// 0 to 1, or less if negative.
  void growPane(double by) {
    final tab = state.current;
    if (tab is! SessionTab) return;
    tab.panes.grow(by);
  }

  /// A host dropped on the `side` half of `at`: connected in a new pane.
  void dropHost(HostView host, SessionTab target, Pane at, DropSide side) {
    if (!_holds(target, at)) return;
    final pane = Pane(_start(_controller(label: host.label, hostId: host.id)));
    target.panes.insertBeside(at, pane, side, focus: pane);
    state = TabsState(state.tabs, state.tabs.indexOf(target));
    focusActive(target);
  }

  /// A host dropped on the tab bar: a tab for it, in that gap.
  void openHostAt(HostView host, int gap) {
    openHost(host);
    moveToGap(state.tabs.length - 1, gap);
  }

  /// Another tab with the same host (or address, or a local shell) as the
  /// tab's active pane, right after it.
  void duplicate(int index) {
    if (index < 0 || index >= state.tabs.length) return;
    final tab = state.tabs[index];
    final c = tab is SessionTab
        ? tab.controller ?? tab.panes.controllers.firstOrNull
        : null;
    if (c == null) return;
    _add(_controller(label: c.label, hostId: c.hostId, target: c.target));
    moveToGap(state.tabs.length - 1, index + 1);
  }

  /// Each pane of a tab in a tab of its own, after it; the active one
  /// stays.
  void separate(int index) {
    if (index < 0 || index >= state.tabs.length) return;
    final tab = state.tabs[index];
    if (tab is! SessionTab || !tab.panes.isSplit) return;
    final keep = tab.panes.active;
    final others = tab.panes.leaves.where((p) => !identical(p, keep)).toList();
    for (final p in others) {
      tab.panes.remove(p);
    }
    final tabs = [...state.tabs]
      ..insertAll(index + 1, [
        for (final p in others) SessionTab.withPanes(Panes.of(p)),
      ]);
    state = TabsState(tabs, index);
  }

  /// Moves a tab to index `to` of the resulting list.
  void move(int from, int to) {
    if (from == to || from < 0 || from >= state.tabs.length) return;
    final tabs = [...state.tabs];
    final current = state.current;
    tabs.insert(to.clamp(0, tabs.length - 1), tabs.removeAt(from));
    state = TabsState(tabs, current == null ? -1 : tabs.indexOf(current));
  }

  /// Renames the tab's active session.
  void rename(int index, String title) {
    if (index < 0 || index >= state.tabs.length) return;
    final tab = state.tabs[index];
    final c = tab is SessionTab ? tab.controller : null;
    if (c != null) renameSession(c, title);
  }

  /// Renames a session, if it is still open: it may end, or another pane
  /// become the active one, while its new name is typed.
  void renameSession(TerminalController c, String title) {
    if (!state.sessions.contains(c)) return;
    c.customTitle = title.trim().isEmpty ? null : title.trim();
    c.notify();
    _refresh();
  }
}

final tabsProvider = NotifierProvider<TabsNotifier, TabsState>(
  TabsNotifier.new,
);
