// An SFTP tab: this machine on the left, the server on the right, the
// transfer queue below and the connection's state at the bottom.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' show openFiles;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../core/errors.dart';
import '../core/keys.dart';
import '../core/platform.dart';
import '../core/save_file.dart';
import '../core/settings.dart';
import '../core/visible_text.dart';
import '../hosts/sidebar.dart' show hostStatusText, tabStatus;
import '../l10n/formats.dart' show timeFormat;
import '../l10n/l10n.dart';
import '../src/rust/api/session.dart' show FailureKind;
import '../src/rust/api/sftp.dart';
import '../tabs/connection_motion.dart' show StalledText;
import '../tabs/connection_panels.dart';
import '../tabs/messages.dart';
import '../tabs/prompt_card.dart';
import '../ui/announce.dart';
import '../ui/confirm.dart';
import '../ui/move_draggable.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/shortcuts.dart';
import 'dialogs.dart';
import 'format.dart';
import 'import_files.dart';
import 'open_safety.dart';
import 'queue_view.dart';
import 'remote_edit.dart';
import 'sftp_controller.dart';
import 'unsaved_edits.dart' show editStatus;

/// Rows of the listings, in logical pixels: more as the text grows.
double _rowHeightIn(BuildContext context) =>
    heightForText(context, OwSize.control(30));

/// What is dragged from one side to the other.
class FileDrag {
  FileDrag(this.from, this.dir, this._entries);

  final Side from;

  /// Where they are.
  final Folder dir;
  final List<FileEntry> _entries;

  /// Worked out once, as the drag starts: every row on view has its own
  /// ready, and the selection may be thousands.
  late final List<String> paths = [
    for (final e in _entries)
      if (!e.garbled) dir.at(e.name),
  ];

  /// How many of what is dragged stay, as their names are not text.
  int get unnamed => _entries.length - paths.length;
}

/// The places of one side the keyboard goes to: the files, and what is
/// above and below them.
class PaneFocus {
  final FocusNode list = FocusNode(debugLabel: 'file pane');
  final FocusNode head = _region('file pane head');

  /// Where the files go, for the buttons that show there instead of them, or
  /// above them.
  final FocusNode body = _region('file pane body');
  final FocusNode foot = _region('file pane foot');

  void dispose() {
    list.dispose();
    head.dispose();
    body.dispose();
    foot.dispose();
  }
}

/// A place that never has the keyboard itself: what is in it does.
FocusNode _region(String name) =>
    FocusNode(debugLabel: name, canRequestFocus: false, skipTraversal: true);

/// Marks out a [_region]; a screen reader has no use for it.
class _Region extends StatelessWidget {
  const _Region(this.node, {required this.child});

  final FocusNode node;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: node, includeSemantics: false, child: child);
}

/// Gives the keyboard to the first thing of `region` that takes it, as it is
/// read; false if there is none.
bool _enterRegion(FocusNode region) {
  if (region.context == null) return false;
  final nodes = [for (final n in region.traversalDescendants) (n.rect, n)];
  if (nodes.isEmpty) return false;
  final top = nodes.reduce((a, b) => b.$1.top < a.$1.top ? b : a).$1;
  // In a row the lower ones start further down, and may come first.
  final row = nodes.where((n) => n.$1.top < top.bottom);
  final first = row.reduce((a, b) => b.$1.left < a.$1.left ? b : a).$2;
  FocusTraversalPolicy.defaultTraversalRequestFocusCallback(first);
  return true;
}

class SftpView extends StatefulWidget {
  const SftpView({super.key, required this.controller});

  final SftpController controller;

  @override
  State<SftpView> createState() => _SftpViewState();
}

class _SftpViewState extends State<SftpView> {
  bool _queueOpen = false;

  /// On a phone, the side shown: one at a time, the server's first.
  Side _shown = Side.remote;

  final Map<Side, PaneFocus> _panes = {
    for (final side in Side.values) side: PaneFocus(),
  };
  final FocusNode _edits = _region('remote edits');
  final FocusNode _queue = _region('transfer queue');

  @override
  void dispose() {
    for (final pane in _panes.values) {
      pane.dispose();
    }
    _edits.dispose();
    _queue.dispose();
    super.dispose();
  }

  /// F6, and with Shift the other way: from the files to what is above them,
  /// what is below, and the queue. From the files Tab does not lead there: it
  /// changes sides.
  KeyEventResult _onRegionKey(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.f6 ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final side = compactLayout(context) ? _shown : widget.controller.active;
    final PaneFocus(:list, :head, :body, :foot) = _panes[side]!;
    final places = [list, head, foot, _edits, _queue];
    final at = list.hasPrimaryFocus || body.hasFocus
        ? 0
        : places.indexWhere((n) => n != list && n.hasFocus);
    // The password's card, over them all, keeps the keyboard.
    if (at < 0) return KeyEventResult.ignored;
    final step = keys.isShiftPressed ? -1 : 1;
    for (var i = 1; i < places.length; i++) {
      final place = places[(at + step * i) % places.length];
      if (place == list) {
        list.requestFocus();
        break;
      }
      if (_enterRegion(place)) break;
    }
    return KeyEventResult.handled;
  }

  /// Opens or closes the list of the queue. The button that did it goes, and
  /// the keyboard, if it was there, goes on in what takes its place.
  void _toggleQueue() {
    final there = _queue.hasFocus;
    setState(() => _queueOpen = !_queueOpen);
    if (!there) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_enterRegion(_queue)) return;
      // Now: a pane that sees nobody with the keyboard takes it.
      FocusManager.instance.applyFocusChangesIfNeeded();
    });
  }

  FilePaneView _pane(Side side, {Key? key, double? width}) => FilePaneView(
    key: key,
    controller: widget.controller,
    side: side,
    focus: _panes[side]!,
    width: width,
  );

  /// One beside the other, each told how wide it is.
  Widget _sides() => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - OwSpace.s4) / 2;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _pane(Side.local, width: width)),
          const SizedBox(width: 8),
          Expanded(child: _pane(Side.remote, width: width)),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final ow = context.ow;
    final l = context.l10n;
    final compact = compactLayout(context);
    final view = ColoredBox(
      color: ow.colors.window,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                OwSpace.s4,
                OwSpace.s4,
                OwSpace.s4,
                0,
              ),
              child: SegmentedButton<Side>(
                key: const ValueKey('sftp.side'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: Side.local,
                    icon: const Icon(Icons.smartphone, size: 16),
                    label: Text(l.thisComputer),
                  ),
                  ButtonSegment(
                    value: Side.remote,
                    icon: const Icon(Icons.dns_outlined, size: 16),
                    label: Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {_shown},
                onSelectionChanged: (s) => setState(() => _shown = s.first),
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(OwSpace.s4),
              child: compact ? _pane(_shown, key: ValueKey(_shown)) : _sides(),
            ),
          ),
          _Region(_edits, child: _EditsBar(edits: c.edits)),
          _Region(
            _queue,
            child: QueueView(open: _queueOpen, onToggle: _toggleQueue),
          ),
          _SftpStatusBar(controller: c),
        ],
      ),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onRegionKey,
      child: view,
    );
  }
}

/// One side: where it is, the files there and what can be done with them.
class FilePaneView extends ConsumerStatefulWidget {
  const FilePaneView({
    super.key,
    required this.controller,
    required this.side,
    required this.focus,
    this.width,
  });

  final SftpController controller;
  final Side side;
  final PaneFocus focus;

  /// How wide it is beside the other; null on a phone, where it is alone and
  /// shows what fits there.
  final double? width;

  @override
  ConsumerState<FilePaneView> createState() => _FilePaneViewState();
}

class _FilePaneViewState extends ConsumerState<FilePaneView> {
  final FocusNode _filterFocus = FocusNode(debugLabel: 'file filter');
  final TextEditingController _filter = TextEditingController();
  final FocusNode _pathFocus = FocusNode(debugLabel: 'file path');
  final TextEditingController _path = TextEditingController();
  final ScrollController _scroll = ScrollController();

  /// Where the rows go, to open the menu on one of them.
  final GlobalKey _area = GlobalKey();

  /// The path is being typed, where the breadcrumb was.
  bool _typing = false;

  /// The breadcrumb has more to its left than fits.
  bool _crumbsCut = false;
  bool _dropping = false;

  /// Files being brought in or saved elsewhere, on a phone.
  int _working = 0;

  // A second press on the same row soon after opens it.
  String? _lastClick;
  DateTime _lastClickAt = DateTime(0);

  FocusNode get _focus => widget.focus.list;
  SftpController get _c => widget.controller;
  FilePane get _pane => _c.pane(widget.side);
  bool get _remote => widget.side == Side.remote;
  FilePane get _other => _c.pane(_remote ? Side.local : Side.remote);

  /// There is where to copy to: both ends, and a folder on view there.
  bool get _joined => _c.connected != null && _other.path.isNotEmpty;

  /// What is selected can be copied to the other side: the one rule, for
  /// the button, the menu and the keys.
  bool get _canCopy => _joined && !_c.checking && _pane.selection.isNotEmpty;

  /// The other side's name, for "upload to" and "download".
  String get _otherName => _remote ? context.l10n.thisComputer : _c.label;

  @override
  void initState() {
    super.initState();
    // Back from another tab with a filter still on: it shows.
    _filter.text = _pane.filter;
    _pane.addListener(_onPane);
    _c.addListener(_onController);
    _focus.addListener(_onFocus);
    _pathFocus.addListener(_onPathFocus);
  }

  void _onFocus() {
    if (_focus.hasFocus) _c.focus(widget.side);
  }

  void _onPane() {
    if (_filter.text != _pane.filter) _filter.text = _pane.filter;
    if (mounted) setState(() {});
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pane.removeListener(_onPane);
    _c.removeListener(_onController);
    _focus.removeListener(_onFocus);
    _filterFocus.dispose();
    _filter.dispose();
    _pathFocus.dispose();
    _path.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Where a notice goes. With the pane gone (another tab in front, or a
  /// phone's other side) the window has it; with the tab closed, nobody
  /// waits for it.
  ScaffoldMessengerState? get _notices {
    if (mounted) return ScaffoldMessenger.of(context);
    return _c.isDisposed ? null : appMessenger.currentState;
  }

  void _show(String text) {
    if (_notices case final notices?) showAnswerNotice(notices, text);
  }

  /// Runs a file operation; its error goes to a snackbar, in the words of
  /// `say` if it has any for it. True if it went well. Of what was stopped
  /// here nothing is said: whoever did it knows.
  Future<bool> _run(
    Future<void> Function() op, {
    String? Function(AppLocalizations l, FileError e)? say,
  }) async {
    try {
      await op();
      return true;
    } on FileError catch (e) {
      if (e.kind == FileErrorKind.cancelled) return false;
      if (_notices case final notices?) {
        final l = notices.context.l10n;
        _sayFailed(say?.call(l, e) ?? fileErrorText(l, e), e);
      }
      return false;
    }
  }

  /// Why nothing can be done with what has a name that is not text: it cannot
  /// be sent as it is, and what is shown in its place names something else.
  void _sayUnnamed() => _show(context.l10n.nameNotText);

  /// A failure in words, with the system's own if they say more.
  void _sayFailed(String text, Object e) {
    final notices = _notices;
    if (notices == null) return;
    hasDetails(e)
        ? showErrorNotice(notices, text, e)
        : showPlainErrorNotice(notices, text);
  }

  void _ensureVisible() {
    final name = _pane.cursor;
    if (name == null || !_scroll.hasClients) return;
    final i = _pane.indexOf(name);
    if (i < 0) return;
    final row = _rowHeightIn(context);
    final top = i * row;
    final view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + row > _scroll.offset + view) {
      _scroll.jumpTo(top + row - view);
    }
  }

  // ---------------------------------------------------------------- actions
  //
  // Each takes what it acts on, and the folder it is in, as they were when
  // it was asked for: with its question open the listing of another folder
  // may arrive, or the tab be on another server.

  /// Shows what an action did in `dir`, with `name` selected, if the pane
  /// is still there.
  Future<void> _refreshAt(Folder dir, {String? name}) =>
      _pane.refreshAt(dir.path, select: name);

  /// Whether `e`, in `dir`, opens like a folder; null if it cannot be told,
  /// and that is said. A link in a listing that has not ended is asked about
  /// here: taken for a file, the folder it leads to would be copied.
  Future<bool?> _isFolder(FileEntry e, Folder dir) async {
    if (e.isDir || _pane.isFollowed(e.name)) return e.isDir;
    FileEntry? there;
    final known = await _run(
      () async => there = await dir.fs.stat(dir.at(e.name)),
    );
    return known ? there?.isDir ?? false : null;
  }

  /// Copies `paths`, which are of the side `from` and in `dir` if they were
  /// on view, into the folder `to` of the other.
  Future<void> _copy(
    List<String> paths, {
    required Side from,
    Folder? dir,
    required Folder to,
  }) async {
    final l = context.l10n;
    final destDir = to.path;
    final server = to.server ?? dir?.server;
    if (destDir.isEmpty || paths.isEmpty || server == null) return;
    final where = from == Side.local ? _c.label : l.thisComputer;
    var left = 0;
    var unasked = false;
    final ok = await _run(
      () => _c.copy(
        from,
        paths,
        destDir,
        server: server,
        ask: (conflicts) async {
          // Looking may take a while: with the pane gone the window asks,
          // unless its tab was closed.
          final at = mounted
              ? context
              : _c.isDisposed
              ? null
              : appNavigator.currentContext;
          if (at == null || !at.mounted) {
            unasked = true;
            return null;
          }
          final answer = await askConflicts(
            at,
            conflicts: conflicts,
            total: paths.length,
            where: where,
            dest: destDir,
          );
          if (answer != null) {
            left = conflicts.where((v) => leavesOut(answer[v.source])).length;
          }
          return answer;
        },
      ),
    );
    // The queue only tells of what is copied.
    if (unasked) _show(l.conflictUnasked(where));
    if (ok && left > 0) _show(l.conflictSkipped(left, where));
  }

  /// Brings a remote file here and opens it with this computer's app for
  /// it, or one chosen; each save goes back up while this tab is open.
  Future<void> _openHere(FileEntry e, Folder dir, {bool choose = false}) async {
    if (e.garbled) return _sayUnnamed();
    final folder = await _isFolder(e, dir);
    final server = dir.server;
    if (folder == null || server == null || !mounted) return;
    if (folder) {
      if (_pane.folder == dir) await _pane.enter(e);
      return;
    }
    final l = context.l10n;
    Future<void> Function(String) opener = openWithSystem;
    if (choose) {
      if (Platform.isWindows) {
        opener = openWithChooser;
      } else {
        final program = await _askProgram(e.name);
        if (program == null || program.trim().isEmpty) return;
        opener = (path) => openWithProgram(path, program);
      }
    } else if (runsWhenOpened(e.name) case final type?) {
      // The system would run it, and the server wrote it.
      final run = await confirmAction(
        context,
        title: l.openRunsTitle(e.shownName),
        body: l.openRunsBody(type),
        action: l.openRunsAction,
        danger: true,
        icon: Icons.warning_amber_rounded,
        actionKey: const ValueKey('sftp.openRuns.run'),
      );
      if (!run || !mounted) return;
    }
    try {
      await _c.edits.open(dir.at(e.name), e, opener, server: server);
      if (mounted) announce(context, l.openRemoteFollowing(e.shownName));
    } on Object catch (error) {
      // Not only the server's: the program, or a disk with no room.
      final text = l.openRemoteFailed(e.shownName, errorReason(l, error));
      mounted ? _sayFailed(text, error) : showLateError(text, error);
    }
  }

  /// The program to open a file with, the last one used offered again.
  Future<String?> _askProgram(String name) async {
    final l = context.l10n;
    final last = ref.read(settingsProvider).openWith;
    final settings = ref.read(settingsProvider.notifier);
    final program = await askText(
      context,
      title: l.openWithTitle(visibleName(name)),
      action: l.openRemote,
      initial: last,
      label: l.openWithProgram,
      help: isApple ? l.openWithHelpMac : l.openWithHelp,
      fieldKey: const ValueKey('sftp.openWith.program'),
    );
    if (program != null && program.trim().isNotEmpty) {
      settings.update((s) => s.copyWith(openWith: program.trim()));
    }
    return program;
  }

  Future<void> _copySelection() async {
    if (!_canCopy) return;
    await _copyEntries(_pane.selection, _pane.folder, to: _other.folder);
  }

  Future<void> _copyEntries(
    List<FileEntry> entries,
    Folder dir, {
    required Folder to,
  }) async {
    final named = _named(entries);
    if (named.isEmpty) return;
    final paths = [for (final e in named) dir.at(e.name)];
    await _copy(paths, from: widget.side, dir: dir, to: to);
  }

  /// Those of `entries` something can be done with; the rest is said to stay.
  List<FileEntry> _named(List<FileEntry> entries) {
    final named = [
      for (final e in entries)
        if (!e.garbled) e,
    ];
    if (entries.length > named.length) {
      named.isEmpty
          ? _sayUnnamed()
          : _show(context.l10n.namesNotText(entries.length - named.length));
    }
    return named;
  }

  /// Enters a folder. A file is copied to the other side, if `copies`.
  Future<void> _activate(FileEntry e, {bool copies = true}) async {
    if (e.garbled) return _sayUnnamed();
    final dir = _pane.folder, to = _other.folder;
    final folder = await _isFolder(e, dir);
    if (folder == null || !mounted || _pane.folder != dir) return;
    if (folder) {
      await _pane.enter(e);
    } else if (copies && _joined) {
      await _copyEntries([e], dir, to: to);
    }
  }

  /// Copies files the user picks (Files, Drive, Downloads…) into this
  /// side's folder, to upload from there.
  Future<void> _importFiles(Folder dir) async {
    final picked = await openFiles();
    if (picked.isEmpty) return;
    var names = const <String>[];
    final ok = await _busy(
      () => _run(
        () async =>
            names = await importFiles(picked, dir: dir.path, fs: dir.fs),
      ),
    );
    // Its side may have gone from view; what it lists stays.
    await _refreshAt(dir, name: ok ? names.last : null);
  }

  /// Hands a file of this side to the system's "save to" sheet. Its copy
  /// may take a while: a dump, or a place in the cloud.
  Future<void> _saveTo(FileEntry e, Folder dir) => _busy(() async {
    try {
      if (await exportFile(dir.at(e.name)) && mounted) {
        _show(context.l10n.mobileSavedTo(e.shownName));
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      showErrorNotice(
        ScaffoldMessenger.of(context),
        context.l10n.mobileSaveFailed(e.shownName),
        error,
      );
    }
  });

  /// Shows a bar over the listing while `work` goes on.
  Future<T> _busy<T>(Future<T> Function() work) async {
    setState(() => _working++);
    try {
      return await work();
    } finally {
      if (mounted) setState(() => _working--);
    }
  }

  /// With no folder on view there is nowhere to make one.
  Future<void> _newFolder(Folder dir) async {
    if (dir.path.isEmpty) return;
    final l = context.l10n;
    final name = await askName(context, title: l.newFolder, action: l.create);
    if (name == null) return;
    final ok = await _run(() => dir.fs.mkdir(dir.at(name)));
    await _refreshAt(dir, name: ok ? name : null);
  }

  Future<void> _rename(FileEntry e, Folder dir) async {
    if (e.garbled) return _sayUnnamed();
    final l = context.l10n;
    final name = await askName(
      context,
      title: l.renameTitle(e.shownName),
      action: l.rename,
      initial: e.name,
    );
    if (name == null || name == e.name) return;
    final ok = await _run(() => dir.fs.rename(dir.at(e.name), dir.at(name)));
    await _refreshAt(dir, name: ok ? name : null);
  }

  Future<void> _permissions(FileEntry e, Folder dir) async {
    if (e.garbled) return _sayUnnamed();
    final l = context.l10n;
    final done = await showPermissions(
      context,
      entry: e,
      path: dir.at(e.name),
      fs: dir.fs,
    );
    if (done == null) return;
    if (done.stopped) {
      _show(l.permStopped);
    } else if (done.changed > 1) {
      _show(l.permApplied(done.changed));
    }
    await _refreshAt(dir);
  }

  /// One at a time on each side: how far it is shows over the list.
  Future<void> _delete(List<FileEntry> entries, Folder dir) async {
    if (entries.isEmpty || _pane.doing(FileTaskKind.deleting)) return;
    final l = context.l10n;
    final named = _named(entries);
    if (named.isEmpty) return;
    final ok = await confirmDelete(
      context,
      entries: named,
      host: _remote ? _c.label : null,
    );
    if (!ok || _pane.doing(FileTaskKind.deleting)) return;
    final task = FileTask(FileTaskKind.deleting, named.length);
    final paths = [for (final e in named) dir.at(e.name)];
    final gone = await _run(
      () => _pane.during(task, () => dir.fs.remove(paths, task: task)),
      // It is in a folder that was to go, and stays with it.
      say: (l, e) => e.kind == FileErrorKind.badName
          ? l.deleteNotText(visibleName(e.path))
          : null,
    );
    if (task.cancelled) {
      _show(l.deleteStopped(task.done));
    } else if (gone && task.told && mounted) {
      announce(context, l.deletingDone);
    }
    await _refreshAt(dir);
  }

  /// The path of each to the clipboard, a line each; with none, `dir`. With
  /// no folder on view there is none to copy: what was copied stays.
  void _copyPaths(List<FileEntry> entries, Folder dir) {
    if (dir.path.isEmpty) return;
    final paths = entries.isEmpty
        ? [dir.path]
        : [for (final e in entries) dir.at(e.name)];
    unawaited(Clipboard.setData(ClipboardData(text: paths.join('\n'))));
  }

  // ------------------------------------------------------------------- path

  /// Puts the path in a field, to type another: the way past a folder that
  /// cannot be listed, also when it is the first one.
  void _typePath() {
    if (_remote && _c.connected == null) return;
    _sent++;
    _path.text = _pane.path;
    _selectPath();
    setState(() => _typing = true);
    _pathFocus.requestFocus();
  }

  void _selectPath() => _path.selection = TextSelection(
    baseOffset: 0,
    extentOffset: _path.text.length,
  );

  /// The latest path sent: only its answer is for what is in the field.
  int _sent = 0;

  Future<void> _goToTyped(String typed) async {
    final dir = _pane.resolve(typed);
    if (dir.isEmpty) return _stopTyping();
    final sent = ++_sent;
    bool waits() => mounted && _typing && sent == _sent;
    final opened = await _pane.open(
      dir,
      // It is there, though the rest may take a while.
      onView: () {
        if (waits()) _stopTyping();
      },
    );
    if (!mounted || !waits()) return;
    switch (opened) {
      case Opened.listed:
        _stopTyping();
      // Sent again, stopped, or the connection came back: what is typed is
      // still to be answered, or to be sent once more.
      case Opened.superseded:
        break;
      // It stays, to be mended; the list says what is wrong with it, and a
      // screen reader, which is in the field, hears it.
      case Opened.failed:
        _selectPath();
        _pathFocus.requestFocus();
        if (_pane.error case final error?) {
          announce(context, fileErrorText(context.l10n, error));
        }
    }
  }

  void _stopTyping() {
    setState(() => _typing = false);
    _focus.requestFocus();
  }

  /// Left for something else, the field goes. A window that is no longer in
  /// front takes the focus from everything for a while: not then.
  void _onPathFocus() {
    if (!mounted || !_typing || _pathFocus.hasFocus) return;
    final at = FocusManager.instance;
    if (at.primaryFocus == null || at.primaryFocus == at.rootScope) return;
    setState(() => _typing = false);
  }

  // --------------------------------------------------------------- keyboard

  /// The modifier of the shortcuts: the profile's, as in the names shown.
  static bool get _cmdHeld {
    final keys = HardwareKeyboard.instance;
    return macShortcuts ? keys.isMetaPressed : keys.isControlPressed;
  }

  static bool _enters(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;

  /// Keys of the pane's that mean something else to a text field.
  static bool _writes(KeyEvent event) {
    final k = event.logicalKey;
    return _enters(k) ||
        opensMenu(event) ||
        k == LogicalKeyboardKey.tab ||
        k == LogicalKeyboardKey.backspace ||
        k == LogicalKeyboardKey.delete ||
        _cmdHeld &&
            (k == LogicalKeyboardKey.keyA || k == LogicalKeyboardKey.arrowUp);
  }

  /// How far the keys that move the cursor take it.
  static final _steps = {
    LogicalKeyboardKey.arrowDown: 1,
    LogicalKeyboardKey.arrowUp: -1,
    LogicalKeyboardKey.pageDown: 10,
    LogicalKeyboardKey.pageUp: -10,
  };

  /// What is left to say of the cursor, with an arrow held down, until it is
  /// let go: said row by row, a screen reader would end long after it.
  VoidCallback? _unsaid;

  /// Says the row with the cursor to a screen reader, and `counting` how many
  /// are selected: the focus is on the whole list, and does not move. If the
  /// filter leaves none, that.
  void _sayCursor({required bool counting}) {
    if (!WidgetsBinding.instance.semanticsEnabled) return;
    if (_pane.visible.isEmpty && _pane.filter.isNotEmpty) {
      return announce(context, context.l10n.noMatches(_pane.filter));
    }
    final name = _pane.cursor;
    // The cursor stays on a file that no longer shows.
    if (name == null || _pane.indexOf(name) < 0) return;
    final shown = visibleName(name);
    final count = _pane.selected.length;
    announce(
      context,
      counting ? '$shown, ${context.l10n.selectedCountOnly(count)}' : shown,
    );
  }

  /// The side was the one with the keyboard at the last build.
  bool _wasActive = false;

  /// Gives this side the keyboard when it becomes the active one, or when
  /// nothing has it. Never takes it from elsewhere: the pane is built again
  /// at each piece of news from the connection, and the user may be typing
  /// in a dialog over it or in a field beside it.
  void _followActive() {
    final active = _c.active == widget.side;
    final became = active && !_wasActive;
    _wasActive = active;
    if (!active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _c.active != widget.side || _focus.hasFocus) return;
      if (_typing) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      final at = FocusManager.instance.primaryFocus;
      if (became || at == null || at is FocusScopeNode) _focus.requestFocus();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final k = event.logicalKey;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      if (_steps.containsKey(k)) {
        _unsaid?.call();
        _unsaid = null;
      }
      return KeyEventResult.ignored;
    }
    // The keys come here on their way up from whatever in the pane has the
    // focus. A card's field or a button keeps its own; the filter keeps
    // those that write, and leaves the rest: the arrows move among the
    // files it leaves.
    final inFilter = _filterFocus.hasPrimaryFocus;
    if (inFilter ? _writes(event) : !_focus.hasPrimaryFocus) {
      // From a button, wherever in the pane, the way back.
      final PaneFocus(:head, :body, :foot) = widget.focus;
      final back =
          k == LogicalKeyboardKey.escape &&
          (head.hasFocus || body.hasFocus || foot.hasFocus);
      if (!back) return KeyEventResult.ignored;
      _focus.requestFocus();
      return KeyEventResult.handled;
    }
    if (k != LogicalKeyboardKey.arrowUp || !_cmdHeld) {
      if (_steps[k] case final step?) {
        final extend = HardwareKeyboard.instance.isShiftPressed;
        _pane.moveCursor(step, extend: extend);
        void say() => _sayCursor(counting: extend);
        if (event is KeyRepeatEvent) {
          _unsaid = say;
        } else {
          _unsaid = null;
          say();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => _ensureVisible());
        return KeyEventResult.handled;
      }
    }
    final action = _actionOf(event);
    if (action == null) return KeyEventResult.ignored;
    // Held down, only the cursor goes on: a copy is made once, and one
    // folder opened.
    if (event is KeyDownEvent) action();
    return KeyEventResult.handled;
  }

  /// What a key does to the files; null, nothing: it is the window's. Its
  /// shortcuts differ from these in a modifier (⌘⇧↩, ⌘⇧R, Ctrl+Tab), and
  /// AltGr, which writes, comes as Ctrl+Alt on some systems.
  VoidCallback? _actionOf(KeyEvent event) {
    final k = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    final shift = keys.isShiftPressed, alt = keys.isAltPressed;
    final cmd = _cmdHeld;
    final alone = !keys.isControlPressed && !keys.isMetaPressed && !alt;
    final cmdOnly = cmd && !shift && !alt;
    final cmdShift = cmd && shift && !alt;
    final dir = _pane.folder;
    final selection = _pane.selection;
    final one = selection.length == 1 ? selection.first : null;

    if (_enters(k)) {
      if (cmdOnly) return _copySelection;
      if (!alone || shift) return null;
      return one == null ? _copySelection : () => _activate(one);
    }
    if (opensMenu(event)) return _menuByKey;
    if (k == LogicalKeyboardKey.tab) {
      if (!alone) return null;
      if (shift) return () => _enterRegion(widget.focus.head);
      return () => _c.focus(_remote ? Side.local : Side.remote);
    }
    if (k == LogicalKeyboardKey.arrowUp) return _pane.up;
    if (k == LogicalKeyboardKey.delete ||
        k == LogicalKeyboardKey.backspace && cmd) {
      return () => _delete(selection, dir);
    }
    if (k == LogicalKeyboardKey.backspace) return _pane.up;
    if (k == LogicalKeyboardKey.f2) {
      return () {
        if (one != null) unawaited(_rename(one, dir));
      };
    }
    if (k == LogicalKeyboardKey.f5 || k == LogicalKeyboardKey.keyR && cmdOnly) {
      return _pane.refresh;
    }
    if (k == LogicalKeyboardKey.escape) {
      return () {
        if (_pane.filter.isNotEmpty) return _pane.setFilter('');
        if (!_focus.hasPrimaryFocus) return _focus.requestFocus();
        _pane.selected.clear();
        _onPane();
      };
    }
    if (k == LogicalKeyboardKey.keyA && cmdOnly) return _pane.selectAll;
    if (k == LogicalKeyboardKey.keyF && cmdOnly) {
      return _filterFocus.requestFocus;
    }
    if (k == LogicalKeyboardKey.keyI && cmdOnly) {
      return () {
        if (one != null) unawaited(_permissions(one, dir));
      };
    }
    if (k == LogicalKeyboardKey.keyN && cmdShift) return () => _newFolder(dir);
    if (k == LogicalKeyboardKey.keyC &&
        (macShortcuts ? cmd && alt && !shift : cmdShift)) {
      return () => _copyPaths(selection, dir);
    }
    if (macShortcuts
        ? k == LogicalKeyboardKey.keyG && cmdShift
        : k == LogicalKeyboardKey.keyL && cmdOnly) {
      return _typePath;
    }
    // With Shift some layouts say another sign for the key of the dot. If it
    // is the slash (a French one), the key asks for the shortcuts' sheet.
    final dot =
        k == LogicalKeyboardKey.period ||
        event.physicalKey == PhysicalKeyboardKey.period &&
            k != LogicalKeyboardKey.slash &&
            event.character != '/';
    if (macShortcuts
        ? dot && cmdShift
        : k == LogicalKeyboardKey.keyH && cmdOnly) {
      return _pane.toggleHidden;
    }
    return null;
  }

  /// The folder's menu, where its files begin.
  void _folderMenu() {
    final area = _area.currentContext?.findRenderObject();
    if (area is! RenderBox) return;
    unawaited(_menu(area.localToGlobal(const Offset(OwSpace.s8, 0)), null));
  }

  /// The menu of the row with the cursor, under it; without one, that of
  /// the folder.
  void _menuByKey() {
    _ensureVisible();
    final area = _area.currentContext?.findRenderObject();
    if (area is! RenderBox) return;
    final name = _pane.cursor;
    final i = name == null ? -1 : _pane.indexOf(name);
    final bottom = i < 0 || !_scroll.hasClients
        ? 0.0
        : (i + 1) * _rowHeightIn(context) - _scroll.offset;
    unawaited(
      _menu(
        area.localToGlobal(
          Offset(OwSpace.s8, bottom.clamp(0.0, area.size.height)),
        ),
        i < 0 ? null : _pane.visible[i],
      ),
    );
  }

  // ------------------------------------------------------------------ mouse

  void _pointerDown(FileEntry e, PointerDownEvent d) {
    _focus.requestFocus();
    if (d.buttons != kPrimaryButton) return;
    // On a phone a finger selects; a tap opens a folder (below), and a
    // second tap never sends a file by mistake: the menu does (a long
    // press). A desktop's touch screen keeps the double tap.
    if (touchFirst && d.kind == PointerDeviceKind.touch) {
      _pane.press(e.name, toggle: false, range: false);
      return;
    }
    final keys = HardwareKeyboard.instance;
    final now = DateTime.now();
    final again =
        _lastClick == e.name &&
        now.difference(_lastClickAt) < const Duration(milliseconds: 400);
    _lastClick = e.name;
    _lastClickAt = now;
    if (again) {
      _lastClick = null;
      unawaited(_activate(e));
      return;
    }
    _pane.press(
      e.name,
      toggle: isApple ? keys.isMetaPressed : keys.isControlPressed,
      range: keys.isShiftPressed,
    );
  }

  Future<void> _menu(Offset at, FileEntry? e) async {
    final l = context.l10n;
    if (e != null && !_pane.selected.contains(e.name)) _pane.click(e.name);
    final dir = _pane.folder, to = _other.folder;
    final selection = _pane.selection;
    final one = selection.length == 1 ? selection.first : null;
    final connected = _c.connected != null;
    // The column that orders the files, and which way.
    String order(SortBy by) => _pane.sortBy != by
        ? ''
        : _pane.ascending
        ? '↑'
        : '↓';
    // A phone has no keyboard to show the keys of.
    String keys(String mac, [String? pc]) =>
        touchFirst ? '' : keysFor(mac, pc ?? mac);
    PopupMenuItem<VoidCallback> item(
      String text,
      String mark,
      VoidCallback? action, {
      bool danger = false,
    }) => PopupMenuItem(
      value: action,
      enabled: action != null,
      height: OwSize.control(34),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: danger ? TextStyle(color: context.ow.colors.danger) : null,
            ),
          ),
          const SizedBox(width: 20),
          Text(mark, style: monoStyle(context, size: 12)),
        ],
      ),
    );
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        if (selection.isNotEmpty) ...[
          item(
            _remote
                ? l.downloadTo(visibleName(to.path))
                : l.uploadToHost(_c.label),
            keys('⌘↩', 'Ctrl+↩'),
            _canCopy ? () => _copyEntries(selection, dir, to: to) : null,
          ),
          // Into the phone's own files, through the system's sheet.
          if (!_remote && !Device.userFiles && one != null && !one.isDir)
            item(l.mobileSaveTo, '', () => _saveTo(one, dir)),
          if (_remote && one != null && !one.isDir && Device.runsPrograms) ...[
            item(
              l.openRemote,
              '',
              connected ? () => _openHere(one, dir) : null,
            ),
            item(
              l.openRemoteWith,
              '',
              connected ? () => _openHere(one, dir, choose: true) : null,
            ),
          ],
          item(
            l.copyPaths(selection.length),
            keys('⌘⌥C', '${l.ctrlShiftPrefix}C'),
            () => _copyPaths(selection, dir),
          ),
          const PopupMenuDivider(),
          item(
            l.rename,
            keys('F2'),
            one == null ? null : () => _rename(one, dir),
          ),
          item(
            l.permissionsEllipsis,
            keys('⌘I', 'Ctrl+I'),
            one == null || (!_remote && !isUnix)
                ? null
                : () => _permissions(one, dir),
          ),
        ],
        // A phone's files come in through the system's picker.
        if (!_remote && !Device.userFiles)
          item(l.mobileImportFiles, '', () => _importFiles(dir)),
        item(
          l.newFolder,
          keys('⌘⇧N', '${l.ctrlShiftPrefix}N'),
          dir.path.isEmpty ? null : () => _newFolder(dir),
        ),
        // On a phone, the way to type one.
        item(
          l.goToPathEllipsis,
          keys('⌘⇧G', 'Ctrl+L'),
          _remote && !connected ? null : _typePath,
        ),
        item(l.reload, keys('⌘R', 'F5'), _pane.refresh),
        item(
          _pane.showHidden ? l.hideHiddenFiles : l.showHiddenFiles,
          keys('⌘⇧.', 'Ctrl+H'),
          _pane.toggleHidden,
        ),
        // The headers do it too, where there is room for them.
        const PopupMenuDivider(),
        for (final (text, by) in [
          (l.sortByName, SortBy.name),
          (l.sortBySize, SortBy.size),
          (l.sortByModified, SortBy.modified),
        ])
          item(text, order(by), () => _pane.sort(by)),
        if (selection.isNotEmpty) ...[
          const PopupMenuDivider(),
          item(
            l.deleteEllipsis,
            keys('⌘⌫', l.keyDelete),
            _pane.doing(FileTaskKind.deleting)
                ? null
                : () => _delete(selection, dir),
            danger: true,
          ),
        ],
      ],
    );
    if (mounted) action?.call();
  }

  // ------------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final pane = _pane;
    final focused = _c.active == widget.side;
    final short = shortLayout(context);
    _followActive();
    final card = _remote ? _connectionCard() : null;
    Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Region(
          widget.focus.head,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(),
              if (!short) _filterField(),
              if (_remote &&
                  _c.phase == Phase.reconnecting &&
                  _c.prompts.isEmpty)
                ReconnectBanner(controller: _c),
              if (!short) _columns(),
            ],
          ),
        ),
        if (_working > 0)
          const LinearProgressIndicator(
            key: ValueKey('sftp.working'),
            minHeight: 2,
          ),
        Expanded(
          child: _Region(
            widget.focus.body,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final task in pane.tasks)
                  _TaskStrip(task, key: ObjectKey(task)),
                Expanded(child: _list()),
              ],
            ),
          ),
        ),
        _Region(widget.focus.foot, child: _footer()),
      ],
    );
    body = Stack(
      children: [
        Positioned.fill(child: body),
        if (_dropping) Positioned.fill(child: _dropOverlay()),
        if (card != null) Positioned.fill(child: OverPane(child: card)),
      ],
    );
    // Not while another copy is being looked into: it would be lost.
    final canDrop =
        _c.connected != null && pane.path.isNotEmpty && !_c.checking;
    // The builder runs later: it must not see `body` reassigned below.
    final content = body;
    body = DragTarget<FileDrag>(
      onWillAcceptWithDetails: (d) => d.data.from != widget.side && canDrop,
      onMove: (_) {
        if (!_dropping) setState(() => _dropping = true);
      },
      onLeave: (_) => setState(() => _dropping = false),
      onAcceptWithDetails: (d) {
        setState(() => _dropping = false);
        final FileDrag(:from, :dir, :paths, :unnamed) = d.data;
        if (paths.isEmpty) return _sayUnnamed();
        if (unnamed > 0) _show(l.namesNotText(unnamed));
        unawaited(_copy(paths, from: from, dir: dir, to: pane.folder));
      },
      builder: (context, _, _) => content,
    );
    if (_remote) {
      // Files from the Finder or the Explorer go up to the folder on view.
      body = DropTarget(
        enable: canDrop,
        onDragEntered: (_) => setState(() => _dropping = true),
        onDragExited: (_) => setState(() => _dropping = false),
        onDragDone: (d) {
          setState(() => _dropping = false);
          unawaited(
            _copy(
              [for (final f in d.files) f.path],
              from: Side.local,
              to: pane.folder,
            ),
          );
        },
        child: body,
      );
    }
    return Semantics(
      label: _remote ? _c.label : l.thisComputer,
      container: true,
      // Tab goes round one side, not from a row of it to the other's.
      child: FocusTraversalGroup(
        child: Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
              border: Border.all(
                color: focused ? c.accent.withValues(alpha: 0.6) : c.border,
                width: focused ? 1.5 : 1,
              ),
            ),
            child: body,
          ),
        ),
      ),
    );
  }

  Widget? _connectionCard() {
    final c = _c;
    final prompt = c.prompts.isEmpty ? null : c.prompts.first;
    if (prompt != null) {
      return PromptCard(key: ObjectKey(prompt), controller: c, prompt: prompt);
    }
    if (c.everConnected) return null;
    if (c.phase == Phase.connecting) return ConnectingCard(controller: c);
    if (c.phase == Phase.closed) return FailureCard(controller: c);
    return null;
  }

  Widget _iconButton(
    IconData icon,
    String tooltip,
    VoidCallback? onPressed, {
    Key? key,
    bool on = false,
  }) {
    final c = context.ow.colors;
    return IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 17,
      visualDensity: OwSize.density,
      color: on ? c.accentText : c.textMuted,
      icon: Icon(icon),
    );
  }

  Widget _header() {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final pane = _pane;
    final side = widget.side.name;
    final width = widget.width;
    // With no room for it all, the path goes before the name of the side,
    // which the picture tells, and the buttons that the menu has too.
    final tight = width != null && width < 300;
    return Container(
      height: OwSize.bar(42),
      padding: const EdgeInsets.only(left: OwSpace.s6, right: OwSpace.s2),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          // A phone says it above, in the choice of side.
          if (!compactLayout(context)) ...[
            Icon(
              _remote ? Icons.dns_outlined : Icons.laptop_mac,
              size: 16,
              color: c.textMuted,
            ),
            if (!tight) ...[
              const SizedBox(width: OwSpace.s4),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: (width ?? double.infinity) * 0.35,
                ),
                child: Text(
                  _remote ? _c.label : l.thisComputer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
          if (_remote) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: hostStatusText(l, tabStatus(_c)),
              child: StatusDot(tabStatus(_c), size: 7),
            ),
          ],
          const SizedBox(width: 10),
          // A phone has no width for the field and the buttons.
          if (_typing)
            Expanded(child: _pathField())
          else ...[
            Expanded(child: _breadcrumb()),
            _iconButton(
              Icons.arrow_upward,
              withKeys(l.upOneLevel, keysFor('⌘↑', 'Ctrl+↑')),
              pane.path.isEmpty ? null : pane.up,
            ),
            if (!tight)
              _iconButton(
                Icons.refresh,
                withKeys(l.reload, keysFor('⌘R', 'F5')),
                pane.path.isEmpty ? null : pane.refresh,
              ),
            _iconButton(
              Icons.create_new_folder_outlined,
              withKeys(l.newFolder, keysFor('⌘⇧N', '${l.ctrlShiftPrefix}N')),
              pane.path.isEmpty ? null : () => _newFolder(pane.folder),
              key: ValueKey('$side.newFolder'),
            ),
            if (!tight)
              _iconButton(
                pane.showHidden ? Icons.visibility : Icons.visibility_outlined,
                withKeys(
                  pane.showHidden ? l.hideHiddenFiles : l.showHiddenFiles,
                  keysFor('⌘⇧.', 'Ctrl+H'),
                ),
                pane.toggleHidden,
                on: pane.showHidden,
              ),
          ],
        ],
      ),
    );
  }

  /// The least that a part of the path, or a heading, takes to press it.
  static const _crumb = 28.0;

  /// The path in parts, each a way there. What does not fit is at the left,
  /// after a `…`: the end of the path is what tells folders apart.
  Widget _breadcrumb() {
    final c = context.ow.colors;
    final pane = _pane;
    final crumbs = pane.crumbs();
    final separator = monoStyle(context, color: c.textSubtle);
    final parts = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < crumbs.length; i++) ...[
          // The root brings its own.
          if (i > 0) Text(i == 1 ? ' ' : ' / ', style: separator),
          InkWell(
            borderRadius: BorderRadius.circular(context.ow.shape.radiusSmall),
            onTap: () => pane.open(crumbs[i].$2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: OwSpace.s1),
              // As big as the other small controls: «/» alone is a few
              // pixels. Against what follows it, to read as one path.
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: _crumb - 2 * OwSpace.s1,
                  minHeight: _crumb,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    visibleName(crumbs[i].$1),
                    style: monoStyle(
                      context,
                      color: i == crumbs.length - 1 ? c.text : c.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
    return SizedBox(
      height: double.infinity,
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          // Where there is no part of it, a click types the path, as in the
          // file managers. With a finger, the menu does.
          if (!touchFirst)
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.text,
                child: GestureDetector(
                  key: ValueKey('${widget.side.name}.path.free'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _typePath,
                ),
              ),
            ),
          Tooltip(
            message: visibleName(pane.path),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_crumbsCut) Text('…', style: separator),
                Flexible(
                  child: NotificationListener<Notification>(
                    onNotification: _onCrumbs,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: parts,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Keeps [_crumbsCut] as the breadcrumb changes, or is scrolled. The mark
  /// only takes room from it: what was cut stays so.
  bool _onCrumbs(Notification n) {
    final metrics = switch (n) {
      ScrollMetricsNotification(:final metrics) => metrics,
      ScrollUpdateNotification(:final metrics) => metrics,
      _ => null,
    };
    // It runs from the end, so what comes after is at the left.
    final cut = metrics != null && metrics.extentAfter > 0;
    if (metrics == null || cut == _crumbsCut) return false;
    void mark() {
      if (mounted) setState(() => _crumbsCut = cut);
    }

    final frame = SchedulerBinding.instance;
    frame.schedulerPhase == SchedulerPhase.persistentCallbacks
        ? frame.addPostFrameCallback((_) => mark())
        : mark();
    return false;
  }

  Widget _pathField() {
    final c = context.ow.colors;
    final l = context.l10n;
    return Row(
      children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _stopTyping,
            },
            child: MergeSemantics(
              child: Semantics(
                label: l.goToPath,
                child: TextField(
                  key: ValueKey('${widget.side.name}.path'),
                  controller: _path,
                  focusNode: _pathFocus,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  style: monoStyle(context, color: c.text),
                  // It keeps the keyboard until the folder answers.
                  onEditingComplete: () {},
                  onSubmitted: _goToTyped,
                  // As tall as its text asks, in the middle of the header.
                  decoration: InputDecoration(
                    isDense: OwSize.dense,
                    contentPadding: const EdgeInsets.all(OwSpace.s4),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Part of the field: a press on it is not one elsewhere.
        // The keyboard has Esc, and Tab leaves the field.
        ExcludeFocus(
          child: TextFieldTapRegion(
            child: _iconButton(
              Icons.close,
              withKeys(l.close, 'Esc'),
              _stopTyping,
              key: ValueKey('${widget.side.name}.path.close'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _filterField() {
    final c = context.ow.colors;
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s4,
        OwSpace.s4,
        OwSpace.s4,
        OwSpace.s1,
      ),
      child: SizedBox(
        height: heightForText(context, OwSize.control(30)),
        child: TextField(
          key: ValueKey('${widget.side.name}.filter'),
          controller: _filter,
          focusNode: _filterFocus,
          onChanged: _pane.setFilter,
          onSubmitted: (_) => _focus.requestFocus(),
          style: const TextStyle(fontSize: OwText.small),
          decoration: InputDecoration(
            isDense: OwSize.dense,
            hintText: l.filterFolder,
            prefixIcon: Icon(Icons.search, size: 15, color: c.textSubtle),
            prefixIconConstraints: const BoxConstraints(minWidth: 32),
            suffixIcon: touchFirst
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: OwSpace.s4),
                    child: Text(
                      keysFor('⌘F', 'Ctrl+F'),
                      style: monoStyle(context, size: 12, color: c.textSubtle),
                    ),
                  ),
            suffixIconConstraints: const BoxConstraints(minHeight: 0),
            contentPadding: const EdgeInsets.symmetric(vertical: OwSpace.s3),
          ),
        ),
      ),
    );
  }

  /// A phone has no width for every column: the name would have none.
  bool get _narrow => compactLayout(context);

  /// The columns after the name: they grow with the text.
  double get _sizeWidth => heightForText(context, 76);
  double get _modifiedWidth {
    // AM or PM at the end, which a cut would take, makes the hour longer.
    final pattern = timeFormat(context.l10n).pattern ?? '';
    return heightForText(context, pattern.contains('a') ? 132 : 100);
  }

  double get _modeWidth => heightForText(context, 86);

  /// Whether the name still has room to tell files apart with columns of
  /// those widths after it.
  bool _leavesName(List<double> columns) {
    if (_narrow) return false;
    final width = widget.width;
    if (width == null) return true;
    // The pane's border and the margins of the list and of a row.
    const around = 2 * (1.5 + OwSpace.s4 + OwSpace.s6);
    final taken = columns.fold(around, (sum, w) => sum + OwSpace.s6 + w);
    return width - taken >= heightForText(context, 96);
  }

  /// In a small window or with large text the permissions go first, and then
  /// the date: the menu has both, to change the ones and to sort by the other.
  bool get _showsModified => _leavesName([_sizeWidth, _modifiedWidth]);
  bool get _showsMode =>
      _remote && _leavesName([_sizeWidth, _modifiedWidth, _modeWidth]);

  List<(String, SortBy?, double?)> get _cols {
    final l = context.l10n;
    return [
      (l.colName, SortBy.name, null),
      (l.colSize, SortBy.size, _sizeWidth),
      if (_showsModified) (l.colModified, SortBy.modified, _modifiedWidth),
      if (_showsMode) (l.colPermissions, null, _modeWidth),
    ];
  }

  Widget _columns() {
    final c = context.ow.colors;
    final pane = _pane;
    final style = TextStyle(
      fontSize: OwText.small,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.5,
      color: c.textSubtle,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s10,
        OwSpace.s3,
        OwSpace.s10,
        OwSpace.s1,
      ),
      child: Row(
        children: [
          for (final (name, by, width) in _cols)
            _cell(
              width,
              InkWell(
                onTap: by == null ? null : () => pane.sort(by),
                child: SizedBox(
                  height: heightForText(context, OwSize.control(_crumb)),
                  child: Row(
                    mainAxisAlignment: width != null && by == SortBy.size
                        ? MainAxisAlignment.end
                        : MainAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          name.toUpperCase(),
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                      if (by != null && pane.sortBy == by)
                        Icon(
                          pane.ascending
                              ? Icons.arrow_drop_up
                              : Icons.arrow_drop_down,
                          size: 16,
                          color: c.textSubtle,
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _cell(double? width, Widget child) => width == null
      ? Expanded(child: child)
      : Padding(
          padding: const EdgeInsets.only(left: OwSpace.s6),
          child: SizedBox(width: width, child: child),
        );

  Widget _list() {
    final l = context.l10n;
    final pane = _pane;
    final error = pane.error;
    if (pane.path.isEmpty) {
      if (error != null) {
        return _message(
          fileErrorText(l, error),
          error: true,
          details: error,
          // With no folder on view there is nothing else to press.
          actions: [
            OutlinedButton(onPressed: pane.goHome, child: Text(l.retry)),
            if (!_remote || _c.connected != null)
              OutlinedButton(
                onPressed: _typePath,
                child: Text(l.goToPathEllipsis),
              ),
          ],
        );
      }
      return pane.loading
          ? const Center(child: OwSpinner(large: true))
          : const SizedBox.shrink();
    }
    final rows = pane.visible;
    Widget list;
    if (rows.isEmpty) {
      list = _message(
        pane.filter.isNotEmpty ? l.noMatches(pane.filter) : l.emptyFolder,
      );
    } else {
      list = ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s4),
        itemExtent: _rowHeightIn(context),
        itemCount: rows.length,
        itemBuilder: (context, i) => _row(rows[i]),
      );
    }
    return Column(
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              OwSpace.s4,
              OwSpace.s2,
              OwSpace.s4,
              OwSpace.s2,
            ),
            child: Callout(
              tone: Tone.danger,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fileErrorText(l, error),
                      style: const TextStyle(fontSize: OwText.small),
                    ),
                  ),
                  if (hasDetails(error)) DetailsButton(error),
                ],
              ),
            ),
          ),
        Expanded(
          // To a screen reader, a place to press only where that does
          // something: its keyboard has a key for the menu.
          child: Semantics(
            container: touchFirst,
            explicitChildNodes: touchFirst,
            label: touchFirst ? l.folderContents : null,
            onLongPress: touchFirst ? _folderMenu : null,
            child: GestureDetector(
              key: _area,
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              onSecondaryTapDown: (d) => _menu(d.globalPosition, null),
              // A touch screen's right click.
              onLongPressStart: touchFirst
                  ? ((d) => _menu(d.globalPosition, null))
                  : null,
              // What is coming is as good as what will come.
              child: Opacity(
                opacity: pane.loading && !pane.coming ? 0.6 : 1,
                child: list,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _message(
    String text, {
    bool error = false,
    FileError? details,
    List<Widget> actions = const [],
  }) {
    final c = context.ow.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(OwSpace.s12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: error ? c.danger : c.textMuted),
            ),
            if (details != null && hasDetails(details)) DetailsButton(details),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: OwSpace.s6),
              Wrap(
                spacing: OwSpace.s4,
                runSpacing: OwSpace.s4,
                alignment: WrapAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }

  FileDrag _dragOf(List<FileEntry> entries) =>
      FileDrag(widget.side, _pane.folder, entries);

  /// The drag of all that is selected, the same for each of its rows.
  FileDrag _dragSelection() {
    final entries = _pane.selection;
    if (_selectionDrag case final drag?
        when identical(drag._entries, entries) && drag.dir == _pane.folder) {
      return drag;
    }
    return _selectionDrag = _dragOf(entries);
  }

  FileDrag? _selectionDrag;

  Widget _row(FileEntry e) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final pane = _pane;
    final selected = pane.selected.contains(e.name);
    final cursor = pane.cursor == e.name && _c.active == widget.side;
    final icon = switch (e.kind) {
      FileKind.dir => Icons.folder,
      FileKind.link => Icons.link,
      FileKind.other => Icons.memory,
      FileKind.file => Icons.insert_drive_file_outlined,
    };
    final iconColor = e.isDir ? c.info : c.textMuted;
    final muted = TextStyle(fontSize: OwText.small, color: c.textMuted);
    final row = Container(
      decoration: BoxDecoration(
        color: selected ? c.selected : null,
        borderRadius: BorderRadius.circular(ow.shape.radius),
        border: cursor ? Border.all(color: c.accent) : null,
      ),
      padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
      child: Row(
        children: [
          _cell(
            null,
            Row(
              children: [
                Icon(icon, size: 16, color: iconColor),
                const SizedBox(width: OwSpace.s4),
                if (e.garbled) ...[
                  Tooltip(
                    message: l.nameNotText,
                    child: Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: c.warn,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  // What the name hides, shown: the server picks it, and
                  // a bidi mark can dress `fdp.exe` as `exe.pdf`.
                  child: Text.rich(
                    visibleText(
                      e.name,
                      style: TextStyle(color: e.hidden ? c.textMuted : c.text),
                      mark: TextStyle(
                        color: c.warn,
                        fontWeight: FontWeight.w700,
                      ),
                      lines: false,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (e.linkTarget != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '→ ${visibleName(e.linkTarget!)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(context, size: 12, color: c.info),
                    ),
                  ),
                ],
              ],
            ),
          ),
          _cell(
            _sizeWidth,
            Text(
              e.isDir ? '' : formatSize(l, e.size),
              textAlign: TextAlign.right,
              style: monoStyle(context, color: c.textMuted),
            ),
          ),
          if (_showsModified)
            _cell(
              _modifiedWidth,
              Text(
                formatDate(l, e.modified),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ),
          if (_showsMode)
            _cell(
              _modeWidth,
              Text(
                e.mode == null ? '' : formatMode(e.mode!),
                style: monoStyle(context, size: 12, color: c.textSubtle),
              ),
            ),
        ],
      ),
    );
    final drag = selected ? _dragSelection() : _dragOf([e]);
    return Semantics(
      key: ValueKey('${widget.side.name}.row.${e.name}'),
      container: true,
      selected: selected,
      // A screen reader selects, as a click does, and the keys are for this
      // side from then on. On a phone a tap already opens a folder.
      onTap: touchFirst
          ? null
          : () {
              _focus.requestFocus();
              pane.click(e.name);
            },
      child: Listener(
        onPointerDown: (d) => _pointerDown(e, d),
        onPointerUp: (_) => pane.release(e.name),
        onPointerCancel: (_) => pane.keepSelection(),
        child: GestureDetector(
          // With a mouse what it has for a screen reader is a press that
          // does nothing, which takes the texts from the row's own.
          excludeFromSemantics: !touchFirst,
          onSecondaryTapDown: (d) => _menu(d.globalPosition, e),
          // A touch screen's right click.
          onLongPressStart: touchFirst
              ? ((d) => _menu(d.globalPosition, e))
              : null,
          // A tap opens a folder, as a double click does here.
          onTap: touchFirst && (e.isDir || !pane.isFollowed(e.name))
              ? () => _activate(e, copies: false)
              : null,
          // Nothing else here wants the press: a plain Draggable would take
          // it at once and flash its badge on every click.
          child: MoveDraggable<FileDrag>(
            data: drag,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragStarted: () {
              drag.paths;
              pane.keepSelection();
            },
            feedback: _DragBadge(
              count: selected ? pane.selection.length : 1,
              name: e.shownName,
            ),
            child: row,
          ),
        ),
      ),
    );
  }

  Widget _footer() {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final pane = _pane;
    final n = pane.selection.length;
    final shown = pane.visible.length;
    Widget text(String count) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: count),
          if (n > 0) ...[
            const TextSpan(text: ' · '),
            TextSpan(
              text: pane.selection.every((e) => e.isDir)
                  ? l.selectedCountOnly(n)
                  : l.selectedCount(n, formatSize(l, pane.selectedBytes)),
              style: TextStyle(color: c.text),
            ),
          ],
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: OwText.small, color: c.textMuted),
    );
    final button = compactButtonStyle(context, quiet: true);
    return Container(
      height: OwSize.bar(42),
      padding: const EdgeInsets.only(left: OwSpace.s6, right: OwSpace.s4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: pane.coming
                ? _Lasting(
                    meanwhile: text(l.itemCount(shown)),
                    child: text(l.listingSoFar(shown)),
                  )
                : text(
                    pane.partial ? l.listingPartial(shown) : l.itemCount(shown),
                  ),
          ),
          if (pane.canStop)
            _Lasting(
              child: TextButton(
                key: ValueKey('${widget.side.name}.stop'),
                onPressed: pane.stop,
                style: button,
                child: Text(l.listingStop),
              ),
            )
          else if (pane.partial)
            TextButton(
              key: ValueKey('${widget.side.name}.reload'),
              onPressed: pane.refresh,
              style: button,
              child: Text(l.reload),
            ),
          const SizedBox(width: 6),
          OutlinedButton(
            key: ValueKey('${widget.side.name}.copy'),
            onPressed: _canCopy ? _copySelection : null,
            style: compactButtonStyle(
              context,
              foreground: c.accentText,
              background: _canCopy ? c.accentSoft : null,
            ),
            child: Text(
              _remote ? l.downloadArrow : l.uploadToArrow(_otherName),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dropOverlay() {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final path = visibleName(_pane.path);
    final where = _remote ? '${_c.label}:$path' : path;
    return IgnorePointer(
      child: Container(
        margin: const EdgeInsets.all(OwSpace.s2),
        decoration: BoxDecoration(
          color: c.accentSoft.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
          border: Border.all(color: c.accent, width: 2),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.file_upload_outlined, size: 36, color: c.accentText),
              const SizedBox(height: 10),
              Text(
                _remote ? l.dropToUpload : l.dropToDownload,
                style: const TextStyle(
                  fontSize: OwText.heading,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(where, style: monoStyle(context, color: c.accentText)),
              const SizedBox(height: 6),
              Text(
                l.dropAskFirst,
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows `child` once it has been here a moment: what ends soon does not
/// flash.
class _Lasting extends StatefulWidget {
  const _Lasting({
    required this.child,
    this.meanwhile = const SizedBox.shrink(),
    this.onShown,
  });

  final Widget child;
  final Widget meanwhile;
  final VoidCallback? onShown;

  @override
  State<_Lasting> createState() => _LastingState();
}

class _LastingState extends State<_Lasting> {
  bool _shown = false;
  late final Timer _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 250), () {
      setState(() => _shown = true);
      widget.onShown?.call();
    });
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? widget.child : widget.meanwhile;
}

/// What a task is called while it goes on, with how far it is.
String _taskText(AppLocalizations l, FileTask task) => switch (task.kind) {
  FileTaskKind.checking => l.checkingCopy(task.count),
  FileTaskKind.deleting when task.found == 0 => l.deletingPlain,
  FileTaskKind.deleting => l.deletingProgress(task.done, task.found),
  FileTaskKind.permissions => l.permProgress(task.done, task.found),
};

/// What is being asked of many files, over the list, and the way to stop it.
/// The bar does not say how much is left: each folder opened adds to it.
class _TaskStrip extends StatelessWidget {
  const _TaskStrip(this.task, {super.key});

  final FileTask task;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: task,
      builder: (context, _) => task.ended
          ? const SizedBox.shrink()
          : _Lasting(
              // Once: read each time it counts, there would be no end to it.
              onShown: () {
                task.told = true;
                announce(context, _taskText(l, task));
              },
              child: _strip(context),
            ),
    );
  }

  Widget _strip(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s2,
            OwSpace.s2,
            OwSpace.s2,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _taskText(l, task),
                  key: ValueKey('task.${task.kind.name}'),
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
              ),
              if (task.canCancel)
                TextButton(
                  key: ValueKey('task.${task.kind.name}.cancel'),
                  onPressed: task.cancel,
                  child: Text(l.cancel),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DragBadge extends StatelessWidget {
  const _DragBadge({required this.count, required this.name});

  final int count;
  final String name;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s5,
          vertical: OwSpace.s3,
        ),
        decoration: BoxDecoration(
          color: c.raised,
          border: Border.all(color: c.outline),
          borderRadius: BorderRadius.circular(ow.shape.radius),
          boxShadow: OwElevation.raised,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.insert_drive_file_outlined,
              size: 15,
              color: c.textMuted,
            ),
            const SizedBox(width: 8),
            Text(
              count == 1 ? name : l.itemCount(count),
              style: TextStyle(fontSize: OwText.small, color: c.text),
            ),
          ],
        ),
      ),
    );
  }
}

/// How the connection is doing. A phone on its side leaves its height for
/// the files, unless something is wrong that nothing else tells.
class _SftpStatusBar extends ConsumerWidget {
  const _SftpStatusBar({required this.controller});

  final SftpController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final ow = context.ow;
        final c = ow.colors;
        final l = context.l10n;
        final s = controller;
        final stalled = s.stalledSince != null && s.phase == Phase.connected;
        final k = s.phase == Phase.connected && !stalled ? s.connected : null;
        final pq = k?.postQuantum ?? false;
        final failure = s.phase == Phase.closed ? s.closed?.failure : null;
        final failed = failure != null;
        // One that had connected before has no card to say it.
        if (shortLayout(context) && !stalled && !(failed && s.everConnected)) {
          return const SizedBox.shrink();
        }
        final review = failure?.kind == FailureKind.hostKeyChanged;
        final hint = TextStyle(fontSize: OwText.small, color: c.textSubtle);
        return Container(
          // For a finger, its button's height and the border.
          height: heightForText(context, review ? OwSize.control(29) + 1 : 30),
          padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
          decoration: BoxDecoration(
            color: c.sunken,
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                Icon(
                  k != null
                      ? (pq ? Icons.verified_user_outlined : Icons.lock_outline)
                      : stalled
                      ? Icons.wifi_tethering_error
                      : failed
                      ? Icons.error_outline
                      : Icons.hourglass_empty,
                  size: 14,
                  color: k != null && pq
                      ? c.accent
                      : stalled
                      ? c.warn
                      : failed
                      ? c.danger
                      : c.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: stalled
                      ? StalledText(controller: s)
                      : Text(
                          k != null
                              ? [
                                  l.sftpConnected(s.label),
                                  ?viaText(l, s),
                                  k.cipher,
                                ].join(' · ')
                              : statusText(l, s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: failed ? c.danger : c.textMuted,
                          ),
                        ),
                ),
                if (review)
                  TextButton(
                    onPressed: () => showHostKeyChanged(context, ref, s),
                    child: Text(l.reviewKey),
                  )
                // Keys a phone does not have. The state goes first.
                else if (!compactLayout(context) &&
                    box.maxWidth >= heightForText(context, 760))
                  Text(keysFor(l.sftpKeysApple, l.sftpKeysOther), style: hint),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Permissions exist on this machine too, except on Windows.
final bool isUnix = !Platform.isWindows;

/// The remote files opened here, that go back up as they are saved.
class _EditsBar extends StatelessWidget {
  const _EditsBar({required this.edits});

  final RemoteEdits edits;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: edits,
    builder: (context, _) {
      if (edits.edits.isEmpty) return const SizedBox.shrink();
      final l = context.l10n;
      final c = context.ow.colors;
      return Container(
        key: const ValueKey('sftp.edits'),
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s5,
          vertical: OwSpace.s2,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Wrap(
          spacing: OwSpace.s5,
          runSpacing: OwSpace.s1,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.edit_note, size: 16, color: c.accentText),
            for (final e in edits.edits)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      editStatus(l, e),
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: e.failure != null
                            ? c.danger
                            : e.conflict
                            ? c.warn
                            : c.textMuted,
                      ),
                    ),
                  ),
                  if (!e.busy && (e.failure != null || e.conflict))
                    TextButton(
                      style: compactButtonStyle(context, quiet: true),
                      // A failure may hide a conflict: that asks again.
                      onPressed: () => edits.upload(e, over: e.failure == null),
                      child: Text(
                        e.failure != null ? l.retry : l.remoteChangedUpload,
                      ),
                    ),
                  if (e.failure case final why? when !e.busy && hasDetails(why))
                    DetailsButton(why),
                  IconButton(
                    tooltip: l.remoteEditStop,
                    iconSize: 14,
                    visualDensity: OwSize.density,
                    icon: const Icon(Icons.close),
                    onPressed: () => edits.stop(e),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}
