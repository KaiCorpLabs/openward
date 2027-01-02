// An SFTP tab: this machine on the left, the server on the right, the
// transfer queue below and the connection's state at the bottom.

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../core/platform.dart';
import '../core/visible_text.dart';
import '../hosts/status.dart' show hostStatusText, tabStatus;
import '../l10n/l10n.dart';
import '../src/rust/api/sftp.dart';
import '../tabs/connection_panels.dart';
import '../tabs/prompt_card.dart';
import '../tabs/session_navigation.dart'
    show desktopStatus, connectionStateLabel;
import '../tabs/status_bar.dart' show Delayed;
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import '../window/shortcuts.dart';
import 'file_pane_actions.dart';
import 'file_pane_keys.dart';
import 'file_pane_path.dart';
import 'file_pane_rows.dart';
import 'format.dart';
import 'queue_view.dart';
import 'sftp_controller.dart';
import 'status_bars.dart';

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
  final FocusNode _edits = focusRegion('remote edits');
  final FocusNode _queue = focusRegion('transfer queue');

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
      if (enterRegion(place)) break;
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
      if (!mounted || !enterRegion(_queue)) return;
      // Now: a pane that sees nobody with the keyboard takes it.
      FocusManager.instance.applyFocusChangesIfNeeded();
    });
  }

  FilePaneView _pane(Side side, {Key? key, double? width, double? height}) =>
      FilePaneView(
        key: key,
        controller: widget.controller,
        side: side,
        focus: _panes[side]!,
        width: width,
        height: height,
      );

  /// One beside the other, each told how wide it is.
  Widget _sides() => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - OwSpace.s4) / 2;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _pane(Side.local, width: width, height: box.maxHeight),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _pane(Side.remote, width: width, height: box.maxHeight),
          ),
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
          FocusRegion(_edits, child: EditsBar(edits: c.edits)),
          FocusRegion(
            _queue,
            child: QueueView(open: _queueOpen, onToggle: _toggleQueue),
          ),
          SftpStatusBar(controller: c),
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
    this.height,
  });

  final SftpController controller;
  final Side side;
  final PaneFocus focus;

  /// How wide it is beside the other; null on a phone, where it is alone and
  /// shows what fits there.
  final double? width;
  final double? height;

  @override
  ConsumerState<FilePaneView> createState() => _FilePaneViewState();
}

class _FilePaneViewState extends ConsumerState<FilePaneView> {
  final FocusNode _filterFocus = FocusNode(debugLabel: 'file filter');
  final TextEditingController _filter = TextEditingController();

  bool _dropping = false;

  late final FilePaneActions _actions;
  late final FilePanePath _path;
  late final FilePaneRows _rows;
  late final FilePaneKeys _keys;

  FocusNode get _focus => widget.focus.list;
  SftpController get _c => widget.controller;
  FilePane get _pane => _actions.pane;
  bool get _remote => _actions.remote;

  /// The other side's name, for "upload to" and "download".
  String get _otherName => _remote ? context.l10n.thisComputer : _c.label;

  @override
  void initState() {
    super.initState();
    _actions = FilePaneActions(ref, _c, widget.side)..addListener(_rebuild);
    _path = FilePanePath(_actions, _focus)..addListener(_rebuild);
    _rows = FilePaneRows(
      _actions,
      _focus,
      menu: _menu,
      width: () => widget.width,
    );
    _keys = FilePaneKeys(
      _actions,
      _path,
      _rows,
      places: widget.focus,
      filterFocus: _filterFocus,
      onCleared: _onPane,
    );
    // Back from another tab with a filter still on: it shows.
    _filter.text = _pane.filter;
    _pane.addListener(_onPane);
    _c.addListener(_rebuild);
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (_focus.hasFocus) _c.focus(widget.side);
  }

  void _onPane() {
    if (_filter.text != _pane.filter) _filter.text = _pane.filter;
    _rebuild();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pane.removeListener(_onPane);
    _c.removeListener(_rebuild);
    _focus.removeListener(_onFocus);
    _filterFocus.dispose();
    _filter.dispose();
    _path.dispose();
    _rows.dispose();
    _actions.dispose();
    super.dispose();
  }

  Future<void> _menu(Offset at, FileEntry? e) async {
    final l = context.l10n;
    if (e != null && !_pane.selected.contains(e.name)) _pane.click(e.name);
    final dir = _pane.folder, to = _actions.other.folder;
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
            _actions.canCopy
                ? () => _actions.copyEntries(selection, dir, to: to)
                : null,
          ),
          // Into the phone's own files, through the system's sheet.
          if (!_remote && !Device.userFiles && one != null && !one.isDir)
            item(l.mobileSaveTo, '', () => _actions.saveTo(one, dir)),
          if (_remote && one != null && !one.isDir && Device.runsPrograms) ...[
            item(
              l.openRemote,
              '',
              connected ? () => _actions.openHere(one, dir) : null,
            ),
            item(
              l.openRemoteWith,
              '',
              connected
                  ? () => _actions.openHere(one, dir, choose: true)
                  : null,
            ),
          ],
          item(
            l.copyPaths(selection.length),
            keys('⌘⌥C', '${l.ctrlShiftPrefix}C'),
            () => _actions.copyPaths(selection, dir),
          ),
          const PopupMenuDivider(),
          item(
            l.rename,
            keys('F2'),
            one == null ? null : () => _actions.rename(one, dir),
          ),
          item(
            l.permissionsEllipsis,
            keys('⌘I', 'Ctrl+I'),
            one == null || (!_remote && !isUnix)
                ? null
                : () => _actions.permissions(one, dir),
          ),
        ],
        // A phone's files come in through the system's picker.
        if (!_remote && !Device.userFiles)
          item(l.mobileImportFiles, '', () => _actions.importFilesInto(dir)),
        item(
          l.newFolder,
          keys('⌘⇧N', '${l.ctrlShiftPrefix}N'),
          dir.path.isEmpty ? null : () => _actions.newFolder(dir),
        ),
        // On a phone, the way to type one.
        item(
          l.goToPathEllipsis,
          keys('⌘⇧G', 'Ctrl+L'),
          _remote && !connected ? null : _path.start,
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
                : () => _actions.delete(selection, dir),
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
    _keys.followActive();
    final columns = FileColumns.of(
      context,
      remote: _remote,
      width: widget.width,
    );
    final card = _remote ? _connectionCard() : null;
    Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FocusRegion(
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
              if (!short && !_compactHeight) FileColumnHeads(pane, columns),
            ],
          ),
        ),
        if (_actions.working)
          const LinearProgressIndicator(
            key: ValueKey('sftp.working'),
            minHeight: 2,
          ),
        Expanded(
          child: FocusRegion(
            widget.focus.body,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final task in pane.tasks)
                  TaskStrip(task, key: ObjectKey(task)),
                Expanded(child: FileList(_rows, _path, columns: columns)),
              ],
            ),
          ),
        ),
        FocusRegion(widget.focus.foot, child: _footer()),
      ],
    );
    body = Stack(
      children: [
        Positioned.fill(child: body),
        if (_dropping) Positioned.fill(child: _dropOverlay()),
        if (card != null)
          Positioned.fill(
            child: Vigia.of(context) && card is ConnectingCard
                ? Delayed(
                    key: ObjectKey(_c),
                    delay: OwMotion.showAfter,
                    child: OverPane(child: card),
                  )
                : OverPane(child: card),
          ),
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
        if (paths.isEmpty) return _actions.sayUnnamed();
        if (unnamed > 0) _actions.say(l.namesNotText(unnamed));
        unawaited(_actions.copy(paths, from: from, dir: dir, to: pane.folder));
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
            _actions.copy(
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
          onKeyEvent: _keys.onKey,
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

  Widget _header() {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final pane = _pane;
    final side = widget.side.name;
    final width = widget.width;
    // With no room for it all, the path goes before the name of the side,
    // which the picture tells, and the buttons that the menu has too.
    if (Vigia.of(context)) return _desktopHeader();
    final tight =
        width != null &&
        width < (Device.mobile ? 300 : heightForText(context, 390));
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
          if (_path.typing)
            Expanded(child: PathField(_path))
          else ...[
            Expanded(child: PathBreadcrumb(_path)),
            paneIconButton(
              context,
              Icons.arrow_upward,
              withKeys(l.upOneLevel, keysFor('⌘↑', 'Ctrl+↑')),
              pane.path.isEmpty ? null : pane.up,
            ),
            if (!tight)
              paneIconButton(
                context,
                Icons.refresh,
                withKeys(l.reload, keysFor('⌘R', 'F5')),
                pane.path.isEmpty ? null : pane.refresh,
              ),
            paneIconButton(
              context,
              Icons.create_new_folder_outlined,
              withKeys(l.newFolder, keysFor('⌘⇧N', '${l.ctrlShiftPrefix}N')),
              pane.path.isEmpty ? null : () => _actions.newFolder(pane.folder),
              key: ValueKey('$side.newFolder'),
            ),
            if (!tight)
              paneIconButton(
                context,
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

  // At large text sizes or with a transfer queue open, trade the column
  // headings for an explicit folder menu. Leave space for the file rows.
  bool get _compactHeight =>
      Vigia.of(context) &&
      (widget.height ?? double.infinity) < heightForText(context, 275);

  /// Give the path an entire line, including while typing. The pane and
  /// its tools must never compete with the last segment for space.
  Widget _desktopHeader() {
    final c = context.ow.colors;
    final l = context.l10n;
    final pane = _pane;
    final label = _remote ? _c.label : l.thisComputer;
    final roomy =
        (widget.width ?? double.infinity) >= heightForText(context, 314);
    final ready = pane.path.isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.raised,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s6,
          OwSpace.s3,
          OwSpace.s4,
          OwSpace.s3,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                VigiaIcon(
                  _remote ? Glyph.server : Glyph.laptop,
                  color: c.accentText,
                ),
                const SizedBox(width: OwSpace.s4),
                Expanded(
                  child: Tooltip(
                    message: label,
                    excludeFromSemantics: true,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: OwText.lead,
                        fontWeight: OwWeight.strong,
                      ),
                    ),
                  ),
                ),
                if (_remote) ...[
                  Tooltip(
                    message: connectionStateLabel(l, _c),
                    child: StatusDot(desktopStatus(_c), size: OwSpace.s4),
                  ),
                  const SizedBox(width: OwSpace.s4),
                ],
                VigiaAction(
                  Glyph.arrowUp,
                  withKeys(l.upOneLevel, keysFor('⌘↑', 'Ctrl+↑')),
                  onPressed: ready ? pane.up : null,
                ),
                if (roomy || !_compactHeight)
                  VigiaAction(
                    Glyph.refreshCw,
                    withKeys(l.reload, keysFor('⌘R', 'F5')),
                    onPressed: ready ? pane.refresh : null,
                  ),
                if (roomy || !_compactHeight)
                  VigiaAction(
                    Glyph.folderPlus,
                    withKeys(
                      l.newFolder,
                      keysFor('⌘⇧N', '${l.ctrlShiftPrefix}N'),
                    ),
                    key: ValueKey('${widget.side.name}.newFolder'),
                    onPressed: ready
                        ? () => _actions.newFolder(pane.folder)
                        : null,
                  ),
                if (_compactHeight)
                  VigiaMenu<VoidCallback>(
                    key: ValueKey('${widget.side.name}.folderActions'),
                    icon: Glyph.ellipsis,
                    outlined: false,
                    size: OwSpace.s16,
                    tooltip: l.moreActions,
                    items: (context) => [
                      if (!roomy)
                        PopupMenuItem(
                          enabled: ready,
                          value: pane.refresh,
                          child: Text(l.reload),
                        ),
                      if (!roomy)
                        PopupMenuItem(
                          enabled: ready,
                          value: () => _actions.newFolder(pane.folder),
                          child: Text(l.newFolder),
                        ),
                      PopupMenuItem(
                        enabled: ready,
                        value: pane.toggleHidden,
                        child: Text(
                          pane.showHidden
                              ? l.hideHiddenFiles
                              : l.showHiddenFiles,
                        ),
                      ),
                      const PopupMenuDivider(),
                      for (final (name, by) in [
                        (l.sortByName, SortBy.name),
                        (l.sortBySize, SortBy.size),
                        (l.sortByModified, SortBy.modified),
                      ])
                        PopupMenuItem(
                          value: () => pane.sort(by),
                          child: Text(
                            by == pane.sortBy
                                ? '$name ${pane.ascending ? '↑' : '↓'}'
                                : name,
                          ),
                        ),
                    ],
                    onSelected: (action) => action(),
                  )
                else if (roomy)
                  VigiaAction(
                    pane.showHidden ? Glyph.eye : Glyph.eyeOff,
                    withKeys(
                      pane.showHidden ? l.hideHiddenFiles : l.showHiddenFiles,
                      keysFor('⌘⇧.', 'Ctrl+H'),
                    ),
                    onPressed: pane.toggleHidden,
                    selected: pane.showHidden,
                  ),
              ],
            ),
            SizedBox(
              height: _path.typing
                  ? math.max(38.0, heightForText(context, 23))
                  : math.max(28.0, heightForText(context, 18)),
              child: _path.typing ? PathField(_path) : PathBreadcrumb(_path),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterField() {
    final c = context.ow.colors;
    final l = context.l10n;
    final desktop = Vigia.of(context);
    final height = desktop
        ? math.max(OwSpace.s16, heightForText(context, 18) + OwSpace.s5)
        : heightForText(context, OwSize.control(30));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s4,
        OwSpace.s4,
        OwSpace.s4,
        OwSpace.s1,
      ),
      child: SizedBox(
        height: height,
        child: TextField(
          key: ValueKey('${widget.side.name}.filter'),
          controller: _filter,
          focusNode: _filterFocus,
          onChanged: _pane.setFilter,
          textAlignVertical: desktop ? TextAlignVertical.center : null,
          onSubmitted: (_) => _focus.requestFocus(),
          style: const TextStyle(fontSize: OwText.small),
          decoration: InputDecoration(
            isDense: OwSize.dense,
            constraints: desktop
                ? BoxConstraints.tightFor(height: height)
                : null,
            hintText: l.filterFolder,
            prefixIcon: desktop
                ? VigiaIcon(
                    Glyph.search,
                    size: OwIcon.normal,
                    color: c.textMuted,
                  )
                : Icon(Icons.search, size: 15, color: c.textSubtle),
            prefixIconConstraints: desktop
                ? BoxConstraints(minWidth: OwSpace.s16, minHeight: height)
                : const BoxConstraints(minWidth: 32),
            suffixIcon:
                touchFirst ||
                    (desktop &&
                        (widget.width ?? double.infinity) <
                            heightForText(context, 230))
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: OwSpace.s4),
                    child: Text(
                      keysFor('⌘F', 'Ctrl+F'),
                      style: monoStyle(context, size: 12, color: c.textSubtle),
                    ),
                  ),
            suffixIconConstraints: const BoxConstraints(minHeight: 0),
            contentPadding: desktop
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(vertical: OwSpace.s3),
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
    final transfer = _remote ? l.downloadArrow : l.uploadToArrow(_otherName);
    final compactCopy =
        !Device.mobile &&
        (widget.width ?? double.infinity) <
            heightForText(context, 320 + (_remote ? 0 : _c.label.length * 7.0));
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
                ? Lasting(
                    meanwhile: text(l.itemCount(shown)),
                    child: text(l.listingSoFar(shown)),
                  )
                : text(
                    pane.partial ? l.listingPartial(shown) : l.itemCount(shown),
                  ),
          ),
          if (pane.canStop)
            Lasting(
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
          if (compactCopy)
            VigiaAction(
              _remote ? Glyph.download : Glyph.upload,
              transfer,
              key: ValueKey('${widget.side.name}.copy'),
              onPressed: _actions.canCopy ? _actions.copySelection : null,
              outlined: true,
            )
          else
            OutlinedButton(
              key: ValueKey('${widget.side.name}.copy'),
              onPressed: _actions.canCopy ? _actions.copySelection : null,
              style: compactButtonStyle(
                context,
                foreground: c.accentText,
                background: _actions.canCopy ? c.accentSoft : null,
              ),
              child: Text(transfer),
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

/// Permissions exist on this machine too, except on Windows.
final bool isUnix = !Platform.isWindows;
