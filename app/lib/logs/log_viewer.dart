// A recording opened in a tab of its own, read only: its commands to jump
// to, the terminal as it was at any moment (found with ⌘F), a timeline to
// play it back, and saving it with a note, exporting it or connecting
// again. One recording at a time: opening another replaces it.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../core/address.dart';
import '../core/errors.dart';
import '../core/providers.dart';
import '../core/save_file.dart';
import '../core/settings.dart';
import '../home/start_page.dart' show durationText;
import '../l10n/l10n.dart';
import '../sftp/format.dart' show formatSize;
import '../src/rust/api/app.dart';
import '../src/rust/api/logs.dart';
import '../tabs/find_bar.dart';
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../terminal/keys.dart';
import '../terminal/renderer.dart';
import '../terminal/terminal_pane.dart';
import '../ui/confirm.dart';
import '../ui/environment.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'logs.dart';

/// A recording being watched, and where it is.
class LogViewer extends ChangeNotifier {
  LogViewer._(this.app, this.entry, this.player, this.terminal)
    : markers = player.markers(),
      duration = player.duration(),
      complete = player.complete(),
      fullScreen = player.fullScreen();

  static Future<LogViewer> open(
    OpenWard app,
    LogEntry entry, {
    required int scrollback,
  }) async {
    final player = await app.openLog(id: entry.id, scrollback: scrollback);
    final terminal = TerminalController.playback(
      app: app,
      label: entry.label,
      session: player.session(),
    );
    return LogViewer._(app, entry, player, terminal);
  }

  final OpenWard app;
  final LogPlayer player;
  final TerminalController terminal;
  final List<LogMarker> markers;
  final double duration;

  /// False when it stops short: OpenWard closed suddenly, it could not be
  /// written any more, or its session goes on.
  final bool complete;

  /// All of it went by in full screen, as in tmux: it left no text.
  final bool fullScreen;

  /// Its entry as last read (the note changes it).
  LogEntry entry;

  /// Where it is or, during a jump, where it goes.
  double position = 0;

  /// It plays, or will once it gets where it goes.
  bool playing = false;
  double speed = 1;

  /// The command chosen in the list, while the position stays on it.
  int? _chosen;

  /// Where to go next, once the player is done with the jump it is at.
  double? _target;

  /// The jump the player is at, and those it was told to make meanwhile.
  Future<void>? _seeking;

  Timer? _tick;
  bool _disposed = false;

  late final List<LogMarker> commands = [
    for (final m in markers)
      if (m.kind == LogMarkerKind.command) m,
  ];

  /// The command on screen: the one chosen, or the last before here.
  int? get currentCommand {
    if (_chosen case final i?) return i;
    int? at;
    for (var i = 0; i < commands.length; i++) {
      if (commands[i].at <= position) at = i;
    }
    return at;
  }

  /// The moment just before the next command: the screen with what this
  /// one answered. The last one's goes on to the end, its answer often the
  /// last thing recorded.
  double _endOf(int i) => i + 1 < commands.length
      ? math.max(commands[i].at, commands[i + 1].at - 1e-3)
      : duration;

  Future<void> seek(double at) => _go(at);

  Future<void> jumpTo(int command) async {
    if (command < 0 || command >= commands.length) return;
    await _go(_endOf(command), command);
  }

  /// One jump at a time, and of those asked for meanwhile only the last: a
  /// long recording takes its time for each.
  Future<void> _go(double at, [int? command]) {
    if (_disposed) return Future.value();
    position = _target = at.clamp(0.0, duration);
    _chosen = command;
    notifyListeners();
    return _seeking ??= Future.microtask(_follow);
  }

  Future<void> _follow() async {
    _tick?.cancel();
    try {
      if (playing) player.pause();
      while (!_disposed) {
        final at = _target;
        if (at == null) break;
        _target = null;
        await player.seek(at: at);
      }
    } catch (_) {
      // Let go of meanwhile, there is nobody to tell.
      if (_disposed) return;
      playing = false;
      notifyListeners();
      rethrow;
    } finally {
      _target = null;
      _seeking = null;
    }
    if (playing && !_disposed) _play();
  }

  void _play() {
    player.play(speed: speed);
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      // In this order: once it does not play, its position is the last one.
      playing = player.playing();
      position = player.position();
      _chosen = null;
      if (!playing) _tick?.cancel();
      notifyListeners();
    });
  }

  void togglePlay() {
    playing = !playing;
    if (playing) {
      _chosen = null;
      // From its end it starts again.
      if (position >= duration) position = 0;
    }
    // During a jump it is for when it gets there.
    if (_seeking == null) {
      if (playing) {
        _play();
      } else {
        player.pause();
        _tick?.cancel();
      }
    }
    notifyListeners();
  }

  static const speeds = [1.0, 2.0, 8.0];

  void nextSpeed() {
    speed = speeds[(speeds.indexOf(speed) + 1) % speeds.length];
    if (playing && _seeking == null) player.play(speed: speed);
    notifyListeners();
  }

  /// The stretches paused while recording, `(from, to)`.
  List<(double, double)> get pauses {
    final out = <(double, double)>[];
    double? from;
    for (final m in markers) {
      if (m.kind == LogMarkerKind.pause) from = m.at;
      if (m.kind == LogMarkerKind.resume && from != null) {
        out.add((from, m.at));
        from = null;
      }
    }
    if (from != null) out.add((from, duration));
    return out;
  }

  /// Its entry changed (a note).
  void changed(LogEntry fresh) {
    entry = fresh;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    // A jump it is at gives up.
    player.close();
    terminal.dispose();
    player.dispose();
    super.dispose();
  }
}

class LogViewerNotifier extends Notifier<LogViewer?> {
  /// The one shown, for letting it go: `state` cannot be read while the
  /// notifier is disposed.
  LogViewer? _shown;

  /// The recording that locking took away, and where it was. No place if
  /// it was still being read.
  (LogEntry, double?)? _away;

  /// The one being read, and where it is to be shown.
  (LogEntry, double?)? _reading;

  /// Goes up with each one asked for, and when it locks or its tab is
  /// closed: one read for a turn that is past is not shown.
  int _turn = 0;

  /// One is being read, and it takes a while: its tab says so.
  final opening = ValueNotifier(false);

  static bool _hasTab(TabsState? tabs) =>
      tabs?.tabs.any((t) => t is PageTab && t.page == PageKind.log) ?? false;

  @override
  LogViewer? build() {
    // Closing its tab lets it go.
    ref.listen(tabsProvider, (before, tabs) {
      if (_hasTab(tabs)) return;
      _away = null;
      if (_hasTab(before)) _stopReading();
      if (_shown != null) _replace(null);
    });
    ref.onDispose(() {
      _turn++;
      _shown?.dispose();
    });
    return null;
  }

  void _stopReading() {
    _turn++;
    _reading = null;
    opening.value = false;
  }

  /// Opens a recording in its tab, at `at` seconds, or at what was last
  /// seen in it. The last one asked for is the one shown.
  Future<void> open(LogEntry entry, {double? at}) async {
    final tabs = ref.read(tabsProvider.notifier);
    if (await _show(entry, at: at, tab: true)) tabs.openPage(PageKind.log);
  }

  /// The vault locked: nothing decrypted stays, player included.
  void lock() {
    // One whose tab is not there yet is not to come back by itself.
    final reading = _hasTab(ref.read(tabsProvider)) ? _reading : null;
    _stopReading();
    final v = _shown;
    if (reading != null) {
      _away = reading;
    } else if (v != null) {
      _away = (v.entry, v.position);
    }
    if (v == null) return;
    v.terminal.redact();
    _replace(null);
  }

  /// It is open again: the recording is back where it was, paused. One
  /// that is not there any more leaves its tab empty, which says so.
  void unlock() {
    final away = _away;
    _away = null;
    if (away case (final entry, final at)) {
      unawaited(
        _show(
          entry,
          at: at,
        ).then((_) {}, onError: (Object e) => debugPrint('log reopen: $e')),
      );
    }
  }

  /// Reads a recording and shows it. False if it is not to be shown any
  /// more: the vault locked meanwhile, or another one was asked for. A long
  /// one takes its time: from a moment on, its tab says so, opened for it if
  /// [tab].
  Future<bool> _show(LogEntry entry, {double? at, bool tab = false}) async {
    final app = ref.read(openWardProvider);
    final scrollback = ref.read(settingsProvider).scrollback;
    _stopReading();
    final turn = _turn;
    _reading = (entry, at);
    var opened = false;
    final slow = Timer(OwMotion.showAfter, () {
      if (turn != _turn) return;
      opening.value = true;
      if (!tab) return;
      opened = !_hasTab(ref.read(tabsProvider));
      ref.read(tabsProvider.notifier).openPage(PageKind.log);
    });
    LogViewer? viewer;
    try {
      final read = viewer = await LogViewer.open(
        app,
        // As it is now: a session going on has grown since the list was read.
        app.log(id: entry.id) ?? entry,
        scrollback: scrollback,
      );
      if (turn != _turn) return false;
      if (at == null && read.commands.isNotEmpty) {
        await read.jumpTo(read.commands.length - 1);
      } else {
        await read.seek(at ?? read.player.opensAt());
      }
      if (turn != _turn) return false;
      // It may have been deleted, or got a note, while it was read.
      final now = app.log(id: entry.id);
      if (now == null) return false;
      read.entry = now;
      _replace(read);
      viewer = null;
      return true;
    } finally {
      slow.cancel();
      viewer?.dispose();
      if (turn == _turn) {
        _stopReading();
        // There is nothing for the tab that was opened to say so.
        if (opened && _shown == null) _closeTab();
      }
    }
  }

  /// It was deleted: its tab goes, if it was the one shown.
  void gone(String id) {
    if (_shown?.entry.id == id) _closeTab();
  }

  void _closeTab() {
    final at = ref
        .read(tabsProvider)
        .tabs
        .indexWhere((t) => t is PageTab && t.page == PageKind.log);
    if (at >= 0) ref.read(tabsProvider.notifier).close(at);
  }

  /// The entry changed (a note): the viewer shows it.
  void refreshEntry(LogEntry entry) {
    final v = state;
    if (v == null || v.entry.id != entry.id) return;
    v.changed(entry);
  }

  void _replace(LogViewer? next) {
    final old = _shown;
    _shown = next;
    state = next;
    // After the frame: the pane that draws it lets go of it first.
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }
}

final logViewerProvider = NotifierProvider<LogViewerNotifier, LogViewer?>(
  LogViewerNotifier.new,
);

/// Opens a session's recording by its id (from its pane, a recent
/// connection), at its end.
Future<void> openLogById(BuildContext context, WidgetRef ref, String id) async {
  final e = ref.read(openWardProvider).log(id: id);
  if (e == null || !e.recorded) return;
  await runAction(context, () => ref.read(logViewerProvider.notifier).open(e));
}

/// Connects again to where a session went.
void connectAgain(WidgetRef ref, LogEntry e) {
  final tabs = ref.read(tabsProvider.notifier);
  switch (e.place) {
    case LogPlace.host:
      final host = ref
          .read(libraryProvider)
          .hosts
          .where((h) => h.id == e.hostId)
          .firstOrNull;
      if (host != null) {
        tabs.openHost(host);
      } else if (QuickTarget.parse(e.address) case final t?) {
        tabs.openAddress(t);
      }
    case LogPlace.address:
      if (QuickTarget.parse(e.address) case final t?) tabs.openAddress(t);
    case LogPlace.local:
      tabs.openLocal();
  }
}

/// Saves a session with a note, or changes its note.
Future<void> editNote(BuildContext context, WidgetRef ref, LogEntry e) async {
  final l = context.l10n;
  final app = ref.read(openWardProvider);
  final changed = _changed(ref, e.id);
  // Whoever asks may be gone by the answer, as in [deleteLog].
  final root = Navigator.of(context, rootNavigator: true).context;
  final note = await askText(
    context,
    title: e.saved ? l.logEditNote : l.logNoteTitle,
    action: l.save,
    initial: e.note,
    hint: l.logNoteHint,
    help: l.logNoteHelp,
  );
  if (note == null || !root.mounted) return;
  await runAction(root, () => app.saveLog(id: e.id, note: note));
  changed();
}

/// Asked for before the change and called after it, when the widget that
/// made it may be gone.
VoidCallback _changed(WidgetRef ref, String id) {
  final app = ref.read(openWardProvider);
  final logs = ref.read(logsProvider.notifier);
  final viewer = ref.read(logViewerProvider.notifier);
  return () {
    logs.refresh();
    if (app.log(id: id) case final fresh?) viewer.refreshEntry(fresh);
  };
}

/// Lets a session kept with a note expire as the rest do.
Future<void> unsaveLog(BuildContext context, WidgetRef ref, LogEntry e) async {
  final app = ref.read(openWardProvider);
  final changed = _changed(ref, e.id);
  await runAction(context, () => app.unsaveLog(id: e.id));
  changed();
}

/// Deletes what is kept of a session, once it is sure. One that goes on
/// stops being recorded.
Future<void> deleteLog(
  BuildContext context,
  WidgetRef ref,
  LogEntry shown,
) async {
  final l = context.l10n;
  final app = ref.read(openWardProvider);
  final logs = ref.read(logsProvider.notifier);
  // As it is now: its session may have ended since it was read.
  final e = app.log(id: shown.id);
  if (e == null) return logs.refresh();
  final viewer = ref.read(logViewerProvider.notifier);
  // Whoever asks may be gone by the answer: the vault may lock, and open
  // again, with the question on screen.
  final root = Navigator.of(context, rootNavigator: true).context;
  final open = e.end == LogEnd.open;
  final sure = await confirmDestructive(
    context,
    title: e.recorded ? l.logDeleteTitle : l.logDeleteEntryTitle,
    body: switch ((e.recorded, open)) {
      (true, false) => l.logDeleteBody,
      (true, true) => l.logDeleteOpenBody,
      (false, false) => l.logDeleteEntryBody,
      (false, true) => l.logDeleteOpenEntryBody,
    },
    action: e.recorded && open ? l.logStopAndDelete : l.delete,
    actionKey: const ValueKey('log.delete.confirm'),
  );
  if (!sure || !root.mounted) return;
  final done = await runAction(
    root,
    () => app.deleteLog(id: e.id),
    failed: (l, err) => l.deleteFailed(errorReason(l, err)),
  );
  logs.refresh();
  // Whoever deleted it, there is nothing left to watch.
  if (done && app.log(id: e.id) == null) viewer.gone(e.id);
}

/// Saves a recording as a file of its own or, with [command], only what that
/// one answered.
Future<void> exportLog(
  BuildContext context,
  WidgetRef ref,
  LogEntry e,
  LogFormat format, {
  int? command,
}) async {
  final l = context.l10n;
  final app = ref.read(openWardProvider);
  final messenger = ScaffoldMessenger.of(context);
  // With its session going on, or cut short, its entry does not say it.
  if (format == LogFormat.text && e.fullScreen == null && command == null) {
    var none = false;
    final read = await runAction(context, () async {
      final seen = await app.logPreview(id: e.id, lines: 1);
      none = seen.fullScreen || seen.lines.isEmpty;
    });
    if (!read) return;
    if (none) {
      messenger.showSnackBar(SnackBar(content: Text(l.logExportNoText)));
      return;
    }
  }
  final ext = format == LogFormat.cast ? 'cast' : 'txt';
  final to = await chooseSave(exportName(l, e, ext));
  if (to == null) return;
  if (!context.mounted) return to.cancel();
  final done = await runAction(
    context,
    () => command == null
        ? app.exportLog(id: e.id, path: to.path, format: format)
        : app.exportLogCommand(id: e.id, index: command, path: to.path),
  );
  if (!done) return to.cancel();
  if (await to.finish()) {
    messenger.showSnackBar(SnackBar(content: Text(l.logExported(to.shown))));
  }
}

/// A name for an exported file: the session's, less what no system lets a
/// file be called, and when it began.
String exportName(AppLocalizations l, LogEntry e, String ext) {
  final label = logLabel(l, e)
      .replaceAll(RegExp(r'[\x00-\x1f\x7f/\\:*?"<>|\s]+'), '-')
      // Hidden, or an option for who opens it from a shell.
      .replaceFirst(RegExp(r'^[.-]+'), '');
  final at = DateFormat('yyyy-MM-dd HHmm').format(started(e));
  return '${label.isEmpty ? l.logTab : label} $at.$ext';
}

class LogViewPage extends ConsumerWidget {
  const LogViewPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final viewer = ref.watch(logViewerProvider);
    return ValueListenableBuilder(
      valueListenable: ref.watch(logViewerProvider.notifier).opening,
      builder: (context, opening, _) => viewer == null || opening
          ? _nothing(context, opening)
          : _LogView(key: ObjectKey(viewer), viewer: viewer),
    );
  }

  /// There is nothing to watch, or not yet.
  Widget _nothing(BuildContext context, bool opening) {
    final l = context.l10n;
    final c = context.ow.colors;
    return ColoredBox(
      color: c.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (opening) ...[
              const CircularProgressIndicator(key: ValueKey('log.opening')),
              const SizedBox(height: OwSpace.s7),
            ],
            Text(
              opening ? l.logOpening : l.logViewerEmpty,
              style: TextStyle(color: c.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _LogView extends ConsumerWidget {
  const _LogView({super.key, required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ow.colors;
    final live = viewer.entry.end == LogEnd.open;
    final find = macShortcuts
        ? const SingleActivator(LogicalKeyboardKey.keyF, meta: true)
        : const SingleActivator(
            LogicalKeyboardKey.keyF,
            control: true,
            shift: true,
          );
    final step = {
      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
          viewer.jumpTo((viewer.currentCommand ?? 1) - 1),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
          viewer.jumpTo((viewer.currentCommand ?? -1) + 1),
    };
    return CallbackShortcuts(
      bindings: {find: viewer.terminal.openFind},
      child: ColoredBox(
        color: c.surface,
        child: ListenableBuilder(
          listenable: Listenable.merge([viewer, viewer.terminal]),
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Bar(viewer: viewer),
              if (viewer.entry.saved) _NoteStrip(viewer: viewer),
              if (viewer.entry.stopped case final stop?)
                _Strip(
                  '${logStopTitle(context.l10n, stop)}. '
                  '${logStopText(context.l10n, stop)}',
                  key: const ValueKey('log.stopped'),
                  warn: true,
                  why: viewer.entry.stopReason,
                )
              // Cut short: a session still going on, or a sudden exit.
              else if (!viewer.complete)
                _Strip(
                  live
                      ? context.l10n.logStillRecording
                      : context.l10n.logIncomplete,
                  warn: !live,
                ),
              if (viewer.fullScreen)
                _Strip(
                  context.l10n.logNoText,
                  key: const ValueKey('log.noText'),
                ),
              Divider(height: 1, color: c.border),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (viewer.markers.isNotEmpty) ...[
                      SizedBox(
                        width: 248,
                        child: CallbackShortcuts(
                          bindings: step,
                          child: _Commands(viewer: viewer),
                        ),
                      ),
                      VerticalDivider(width: 1, color: c.border),
                    ],
                    Expanded(
                      child: Stack(
                        children: [
                          // Not around the find bar, that types them, nor
                          // the buttons, that a space presses.
                          Positioned.fill(
                            child: CallbackShortcuts(
                              bindings: {
                                ...step,
                                const SingleActivator(LogicalKeyboardKey.space):
                                    viewer.togglePlay,
                              },
                              child: _PlaybackTerminal(
                                controller: viewer.terminal,
                              ),
                            ),
                          ),
                          if (viewer.terminal.findOpen)
                            Positioned(
                              top: 8,
                              right: 12,
                              child: FindBar(controller: viewer.terminal),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: c.border),
              _Timeline(viewer: viewer),
            ],
          ),
        ),
      ),
    );
  }
}

/// Something to know of the recording, under its title.
class _Strip extends StatelessWidget {
  const _Strip(this.text, {super.key, this.warn = false, this.why});

  final String text;
  final bool warn;

  /// What the system said, for «Detalles».
  final String? why;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final said = Text(
      text,
      style: TextStyle(
        fontSize: OwText.small,
        color: warn ? c.text : c.textMuted,
      ),
    );
    return Container(
      color: warn ? c.warnSoft : c.sunken,
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s8,
        vertical: OwSpace.s3,
      ),
      // With large text on a phone, it would leave no room for the
      // recording.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height / 4,
      ),
      child: SingleChildScrollView(
        child: switch (why) {
          final why? => Row(
            children: [
              Expanded(child: said),
              DetailsButton(why),
            ],
          ),
          null => said,
        },
      ),
    );
  }
}

class _Bar extends ConsumerWidget {
  const _Bar({required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s8,
        OwSpace.s5,
        OwSpace.s6,
        OwSpace.s5,
      ),
      // Narrow (a small window), the actions as icons: their names stay in
      // the tooltips.
      child: LayoutBuilder(
        builder: (context, box) => _row(context, ref, box.maxWidth < 640),
      ),
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, bool narrow) {
    final l = context.l10n;
    final c = context.ow.colors;
    final e = viewer.entry;
    final env = logEnv(e);
    final meta = [
      if (narrow) l.logReadOnly,
      '${whenText(l, e)} – ${timeRange(l, e).split(' – ').last}',
      lengthText(l, e),
      if (e.place != LogPlace.local) e.address,
      formatSize(l, e.bytes.toInt()),
    ].join(' · ');
    return Row(
      children: [
        SystemBadge(code: logSystem(e), env: env, size: 26),
        const SizedBox(width: OwSpace.s6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: NameWithMark(
                      name: Semantics(
                        header: true,
                        child: Text(
                          logLabel(l, e),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: OwText.title,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      mark: env == null ? null : EnvChip(env),
                    ),
                  ),
                  if (!narrow) ...[
                    const SizedBox(width: OwSpace.s4),
                    Pill(l.logReadOnly, tone: PillTone.warm),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(width: OwSpace.s4),
        _SaveButton(viewer: viewer, narrow: narrow),
        const SizedBox(width: OwSpace.s4),
        _ExportMenu(viewer: viewer, narrow: narrow),
        if (e.place != LogPlace.local) ...[
          const SizedBox(width: OwSpace.s4),
          if (narrow)
            IconButton(
              key: const ValueKey('log.connect'),
              tooltip: l.logsConnectAgain,
              onPressed: () => connectAgain(ref, e),
              icon: const Icon(Icons.refresh, size: 18),
            )
          else
            OutlinedButton.icon(
              key: const ValueKey('log.connect'),
              onPressed: () => connectAgain(ref, e),
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(l.logsConnectAgain),
            ),
        ],
        const SizedBox(width: OwSpace.s2),
        _MoreMenu(viewer: viewer),
      ],
    );
  }
}

/// Keeps the log for good. Once it is, this only says so: its note is
/// edited in the strip below, and the menu takes it back.
class _SaveButton extends ConsumerWidget {
  const _SaveButton({required this.viewer, required this.narrow});

  final LogViewer viewer;
  final bool narrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final e = viewer.entry;
    if (e.saved) {
      const key = ValueKey('log.saved');
      if (narrow) {
        return Padding(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
          child: Tooltip(
            message: l.logSaved,
            child: Icon(Icons.star, size: 18, color: c.warn),
          ),
        );
      }
      return Padding(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star, size: 16, color: c.warn),
            const SizedBox(width: OwSpace.s3),
            Text(l.logSaved, style: TextStyle(color: c.textMuted)),
          ],
        ),
      );
    }
    if (narrow) {
      return IconButton(
        key: const ValueKey('log.save'),
        tooltip: l.save,
        onPressed: () => editNote(context, ref, e),
        icon: const Icon(Icons.star_border, size: 18),
      );
    }
    return OutlinedButton.icon(
      key: const ValueKey('log.save'),
      onPressed: () => editNote(context, ref, e),
      icon: const Icon(Icons.star_border, size: 16),
      label: Text(l.save),
    );
  }
}

class _ExportMenu extends ConsumerWidget {
  const _ExportMenu({required this.viewer, required this.narrow});

  final LogViewer viewer;
  final bool narrow;

  /// Copies the text of the recording, or of one [command]. If it is too
  /// long, it offers to save it as a file.
  Future<void> _copy(
    BuildContext context,
    WidgetRef ref, {
    int? command,
  }) async {
    final l = context.l10n;
    final app = ref.read(openWardProvider);
    final e = viewer.entry;
    var long = false;
    final done = await runAction(context, () async {
      final text = command == null
          ? await app.logText(id: e.id)
          : await app.logCommandText(id: e.id, index: command);
      long = text == null;
      if (text != null) await Clipboard.setData(ClipboardData(text: text));
    });
    if (!done || !context.mounted) return;
    if (!long) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l.logCopied)));
      return;
    }
    final export = await confirmAction(
      context,
      title: l.logCopyLongTitle,
      body: command == null ? l.logCopyLongText : l.logCopyLongCommand,
      action: l.logExportTextNamed,
      actionKey: const ValueKey('log.copy.export'),
    );
    if (!export || !context.mounted) return;
    await exportLog(context, ref, e, LogFormat.text, command: command);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final command = viewer.currentCommand;
    final text = !viewer.fullScreen;
    PopupMenuItem<VoidCallback> item(
      String key,
      IconData icon,
      String title,
      String? help,
      VoidCallback? onTap,
    ) => PopupMenuItem(
      key: ValueKey(key),
      value: onTap,
      enabled: onTap != null,
      child: Row(
        children: [
          Icon(icon, size: 18, color: c.textMuted),
          const SizedBox(width: OwSpace.s5),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title),
                if (help != null)
                  Text(
                    help,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('log.export'),
      tooltip: l.exportEllipsis,
      onSelected: (f) => f(),
      itemBuilder: (context) => [
        item(
          'log.export.cast',
          Icons.smart_display_outlined,
          l.logExportCast,
          l.logExportCastHelp,
          () => exportLog(context, ref, viewer.entry, LogFormat.cast),
        ),
        item(
          'log.export.text',
          Icons.notes,
          l.logExportText,
          text ? l.logExportTextHelp : l.logExportNoText,
          text
              ? () => exportLog(context, ref, viewer.entry, LogFormat.text)
              : null,
        ),
        const PopupMenuDivider(),
        item(
          'log.copy.text',
          Icons.copy,
          l.logCopyText,
          text ? null : l.logExportNoText,
          text ? () => _copy(context, ref) : null,
        ),
        item(
          'log.copy.command',
          Icons.terminal,
          l.logCopyCommand,
          command == null ? null : '\$ ${viewer.commands[command].command}',
          command == null ? null : () => _copy(context, ref, command: command),
        ),
      ],
      icon: narrow ? const Icon(Icons.ios_share, size: 18) : null,
      // Only its look: the menu's button is the one a screen reader uses.
      child: narrow
          ? null
          : ExcludeSemantics(
              child: IgnorePointer(
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.ios_share, size: 16),
                  label: Text(l.exportEllipsis),
                ),
              ),
            ),
    );
  }
}

class _MoreMenu extends ConsumerWidget {
  const _MoreMenu({required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final e = viewer.entry;
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('log.more'),
      tooltip: l.logMoreActions,
      icon: const Icon(Icons.more_horiz, size: 20),
      onSelected: (f) => f(),
      itemBuilder: (context) => [
        if (e.saved)
          PopupMenuItem(
            key: const ValueKey('log.unsave'),
            value: () => unsaveLog(context, ref, e),
            child: Text(l.logUnsave),
          ),
        PopupMenuItem(
          key: const ValueKey('log.delete'),
          value: () => deleteLog(context, ref, e),
          child: Text(l.logDelete),
        ),
      ],
    );
  }
}

class _NoteStrip extends ConsumerWidget {
  const _NoteStrip({required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final e = viewer.entry;
    return Container(
      key: const ValueKey('log.note'),
      color: c.raised,
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s8,
        OwSpace.s3,
        OwSpace.s6,
        OwSpace.s3,
      ),
      child: Row(
        children: [
          Icon(Icons.sticky_note_2_outlined, size: 16, color: c.warn),
          const SizedBox(width: OwSpace.s5),
          Expanded(
            child: Text(
              e.note.isEmpty ? l.logNeverExpires : e.note,
              style: TextStyle(
                fontSize: OwText.body,
                color: e.note.isEmpty ? c.textMuted : c.text,
              ),
            ),
          ),
          if (e.note.isNotEmpty) ...[
            Text(
              l.logNeverExpires,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
            const SizedBox(width: OwSpace.s4),
          ],
          TextButton.icon(
            key: const ValueKey('log.note.edit'),
            onPressed: () => editNote(context, ref, e),
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: Text(l.logEditNote),
          ),
        ],
      ),
    );
  }
}

class _Commands extends StatelessWidget {
  const _Commands({required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final current = viewer.currentCommand;
    var command = -1;
    final rows = <Widget>[];
    for (final m in viewer.markers) {
      if (m.kind == LogMarkerKind.command) {
        final i = ++command;
        final on = i == current;
        rows.add(
          Semantics(
            selected: on,
            child: Material(
              color: on ? c.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(context.ow.shape.radius),
              child: InkWell(
                key: ValueKey('log.command.$i'),
                borderRadius: BorderRadius.circular(context.ow.shape.radius),
                onTap: () => viewer.jumpTo(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s5,
                    vertical: OwSpace.s3,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        clockText(m.at),
                        style: monoStyle(
                          context,
                          size: OwText.small,
                          color: on ? c.accentText : c.textMuted,
                        ),
                      ),
                      Text(
                        m.command,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle(
                          context,
                          size: OwText.small,
                          color: c.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        continue;
      }
      final (icon, text) = switch (m.kind) {
        LogMarkerKind.pause => (Icons.pause, l.logMarkPause),
        LogMarkerKind.lost => (Icons.link_off, l.logMarkLost),
        LogMarkerKind.back => (Icons.link, l.logMarkBack),
        LogMarkerKind.omitted => (Icons.more_horiz, l.logMarkOmitted),
        LogMarkerKind.full => (Icons.block, l.logMarkFull),
        _ => (null, null),
      };
      if (icon == null || text == null) continue;
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: OwSpace.s5,
            vertical: OwSpace.s2,
          ),
          child: Row(
            children: [
              Icon(icon, size: 14, color: c.warn),
              const SizedBox(width: OwSpace.s3),
              Expanded(
                child: Text(
                  '${clockText(m.at)} · $text',
                  style: TextStyle(fontSize: OwText.small, color: c.text),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ColoredBox(
      color: c.window,
      child: ListView(
        padding: const EdgeInsets.all(OwSpace.s4),
        children: [
          // In full screen there are none: only its cuts and its pauses.
          if (!viewer.fullScreen)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                OwSpace.s5,
                OwSpace.s1,
                OwSpace.s5,
                OwSpace.s3,
              ),
              child: SectionLabel(
                '${l.logCommands} · ${viewer.commands.length}',
              ),
            ),
          ...rows,
        ],
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final v = viewer;
    final paused = v.pauses.fold(0.0, (s, p) => s + (p.$2 - p.$1));
    return ColoredBox(
      color: c.window,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s7,
          vertical: OwSpace.s3,
        ),
        child: Row(
          children: [
            IconButton.filled(
              key: const ValueKey('log.play'),
              tooltip: v.playing ? l.logPausePlayback : l.logPlay,
              style: IconButton.styleFrom(
                backgroundColor: c.primary,
                foregroundColor: c.onPrimary,
              ),
              onPressed: v.togglePlay,
              icon: Icon(v.playing ? Icons.pause : Icons.play_arrow, size: 20),
            ),
            const SizedBox(width: OwSpace.s3),
            OutlinedButton(
              key: const ValueKey('log.speed'),
              onPressed: v.nextSpeed,
              child: Text(
                '${v.speed.toStringAsFixed(0)}×',
                semanticsLabel: l.logSpeed('${v.speed.toStringAsFixed(0)}×'),
              ),
            ),
            const SizedBox(width: OwSpace.s5),
            Text(
              clockText(v.position),
              style: monoStyle(context, size: OwText.body, color: c.text),
            ),
            const SizedBox(width: OwSpace.s5),
            Expanded(child: _Track(viewer: v)),
            const SizedBox(width: OwSpace.s5),
            Text(
              clockText(v.duration),
              style: monoStyle(context, size: OwText.body, color: c.textMuted),
            ),
            const SizedBox(width: OwSpace.s6),
            Text(
              [
                if (!v.fullScreen) l.logsCommands(v.commands.length),
                if (paused >= 1)
                  l.logPausedTotal(
                    durationText(l, Duration(seconds: paused.round())),
                  ),
              ].join(' · '),
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// The session from start to end: what was played, each command, the
/// stretches paused, and a handle to drag. The arrows move 10 s.
class _Track extends StatelessWidget {
  const _Track({required this.viewer});

  final LogViewer viewer;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final v = viewer;
    return LayoutBuilder(
      builder: (context, box) {
        void seekAt(double x) {
          if (v.duration <= 0) return;
          unawaited(v.seek((x / box.maxWidth).clamp(0.0, 1.0) * v.duration));
        }

        return Semantics(
          key: const ValueKey('log.timeline'),
          slider: true,
          label: l.logPosition,
          value: clockText(v.position),
          increasedValue: clockText(math.min(v.duration, v.position + 10)),
          decreasedValue: clockText(math.max(0, v.position - 10)),
          onIncrease: () => v.seek(v.position + 10),
          onDecrease: () => v.seek(v.position - 10),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => seekAt(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => seekAt(d.localPosition.dx),
            child: SizedBox(
              height: OwSize.control(28),
              child: CustomPaint(
                painter: _TrackPainter(
                  duration: v.duration,
                  position: v.position,
                  commands: [for (final m in v.commands) m.at],
                  pauses: v.pauses,
                  current: v.currentCommand,
                  track: c.control,
                  played: c.primary,
                  tick: c.textMuted,
                  pause: c.warn,
                  handle: c.text,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TrackPainter extends CustomPainter {
  _TrackPainter({
    required this.duration,
    required this.position,
    required this.commands,
    required this.pauses,
    required this.current,
    required this.track,
    required this.played,
    required this.tick,
    required this.pause,
    required this.handle,
  });

  final double duration;
  final double position;
  final List<double> commands;
  final List<(double, double)> pauses;
  final int? current;
  final Color track, played, tick, pause, handle;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    double x(double t) => duration <= 0 ? 0 : t / duration * size.width;
    final line = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      line..color = track,
    );
    canvas.drawLine(
      Offset(0, mid),
      Offset(x(position), mid),
      line..color = played,
    );
    for (final (from, to) in pauses) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            x(from),
            mid - 4,
            math.max(x(to), x(from) + 2),
            mid + 4,
          ),
          const Radius.circular(OwSpace.s1),
        ),
        Paint()..color = pause.withValues(alpha: 0.55),
      );
    }
    for (var i = 0; i < commands.length; i++) {
      final at = x(commands[i]);
      canvas.drawLine(
        Offset(at, mid - 6),
        Offset(at, mid + 6),
        Paint()
          ..strokeWidth = i == current ? 2 : 1.5
          ..color = i == current ? played : tick,
      );
    }
    canvas.drawCircle(Offset(x(position), mid), 6, Paint()..color = handle);
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.position != position ||
      old.current != current ||
      old.duration != duration ||
      old.commands.length != commands.length ||
      old.track != track ||
      old.played != played;
}

/// Keeps a read-only playback terminal at its recorded column width, scrolling
/// horizontally when the Commands sidebar leaves less room.
class _PlaybackTerminal extends ConsumerStatefulWidget {
  const _PlaybackTerminal({required this.controller});

  final TerminalController controller;

  @override
  ConsumerState<_PlaybackTerminal> createState() => _PlaybackTerminalState();
}

class _PlaybackTerminalState extends ConsumerState<_PlaybackTerminal> {
  final _hScroll = ScrollController();
  TerminalRenderer? _renderer;
  int _cols = 0;
  double _cellWidth = 0;
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scheduleSync);
    _scheduleSync();
  }

  @override
  void didUpdateWidget(_PlaybackTerminal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleSync);
      _detach();
      _cols = 0;
      _cellWidth = 0;
      widget.controller.addListener(_scheduleSync);
      _scheduleSync();
    }
  }

  void _detach() {
    final r = _renderer;
    if (r != null &&
        !widget.controller.isDisposed &&
        identical(r, widget.controller.currentRenderer)) {
      r.removeListener(_onRenderer);
    }
    _renderer = null;
  }

  void _scheduleSync() {
    if (_syncScheduled || !mounted) return;
    _syncScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (mounted) _syncRenderer();
    });
  }

  void _syncRenderer() {
    if (widget.controller.isDisposed) return;
    final r = widget.controller.currentRenderer;
    if (!identical(r, _renderer)) {
      _detach();
      _renderer = r;
      r?.addListener(_onRenderer);
    }
    if (r != null && (r.cols != _cols || r.metrics.width != _cellWidth)) {
      setState(() {
        _cols = r.cols;
        _cellWidth = r.metrics.width;
      });
    }
  }

  void _onRenderer() {
    final r = _renderer;
    if (!mounted || r == null) return;
    if (r.cols != _cols || r.metrics.width != _cellWidth) {
      _scheduleSync();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleSync);
    _detach();
    _hScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = ref.watch(settingsProvider.select((s) => s.terminalPadding));
    final contentWidth = _cols > 0 && _cellWidth > 0
        ? pad * 2 + _cols * _cellWidth
        : 0.0;
    return LayoutBuilder(
      builder: (context, box) {
        final width = math.max(box.maxWidth, contentWidth);
        final needsScroll = width > box.maxWidth + 0.5;
        return Scrollbar(
          controller: _hScroll,
          thumbVisibility: needsScroll,
          notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
          child: SingleChildScrollView(
            controller: _hScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              height: box.maxHeight,
              child: TerminalPane(
                key: const ValueKey('log.terminal'),
                controller: widget.controller,
                readOnly: true,
                // Back to it once the find bar closes.
                autofocus: !widget.controller.findOpen,
              ),
            ),
          ),
        );
      },
    );
  }
}
