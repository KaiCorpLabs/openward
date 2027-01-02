// The files of one side, a row each, under the headings of their columns.

import '../ui/vigia.dart';

import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../core/keys.dart';
import '../core/platform.dart';
import '../core/visible_text.dart';
import '../l10n/formats.dart' show timeFormat;
import '../l10n/l10n.dart';
import '../src/rust/api/sftp.dart';
import '../ui/move_draggable.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'file_pane_actions.dart';
import 'file_pane_path.dart';
import 'format.dart';
import 'sftp_controller.dart';

/// Rows of the listings, in logical pixels: more as the text grows.
const _aroundName =
    2 * (1.5 + OwSpace.s4 + OwSpace.s6) +
    OwIcon.normal +
    OwSpace.s4 +
    2 * OwSpace.hair;
int _nameLines(BuildContext context, double? width) {
  if (!Vigia.of(context) || width == null) return 1;
  final available = width - _aroundName;
  if (available < heightForText(context, 100)) return 3;
  if (available < heightForText(context, 160)) return 2;
  return 1;
}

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

/// The rows of one side: where they are, and what the mouse does on them.
class FilePaneRows {
  FilePaneRows(this._actions, this._list, {required this.menu, this.width});
  final double? Function()? width;

  // Keep keyboard scrolling, pointer menus and the sliver on the same grid.
  double rowHeight(BuildContext context) => heightForText(
    context,
    OwSize.control(switch (_nameLines(context, width?.call())) {
      3 => 64,
      2 => 46,
      _ => Vigia.of(context) ? 36 : 30,
    }),
  );

  final FilePaneActions _actions;

  /// It has the keyboard while that is among the files.
  final FocusNode _list;

  /// Opens the menu at a place of the window, of a file or of the folder.
  final Future<void> Function(Offset at, FileEntry? e) menu;
  final ScrollController scroll = ScrollController();

  /// Where the rows go, to open the menu on one of them.
  final GlobalKey area = GlobalKey();

  FilePane get _pane => _actions.pane;

  void dispose() => scroll.dispose();

  // A second press on the same row soon after opens it.
  String? _lastClick;
  DateTime _lastClickAt = DateTime(0);

  void ensureVisible() {
    final name = _pane.cursor;
    if (name == null || !scroll.hasClients) return;
    final i = _pane.indexOf(name);
    if (i < 0) return;
    final row = rowHeight(_actions.context);
    final top = i * row;
    final view = scroll.position.viewportDimension;
    if (top < scroll.offset) {
      scroll.jumpTo(top);
    } else if (top + row > scroll.offset + view) {
      scroll.jumpTo(top + row - view);
    }
  }

  /// The folder's menu, where its files begin.
  void folderMenu() {
    final area = this.area.currentContext?.findRenderObject();
    if (area is! RenderBox) return;
    unawaited(menu(area.localToGlobal(const Offset(OwSpace.s8, 0)), null));
  }

  /// The menu of the row with the cursor, under it; without one, that of
  /// the folder.
  void menuByKey() {
    ensureVisible();
    final area = this.area.currentContext?.findRenderObject();
    if (area is! RenderBox) return;
    final name = _pane.cursor;
    final i = name == null ? -1 : _pane.indexOf(name);
    final bottom = i < 0 || !scroll.hasClients
        ? 0.0
        : (i + 1) * rowHeight(_actions.context) - scroll.offset;
    unawaited(
      menu(
        area.localToGlobal(
          Offset(OwSpace.s8, bottom.clamp(0.0, area.size.height)),
        ),
        i < 0 ? null : _pane.visible[i],
      ),
    );
  }

  void pointerDown(FileEntry e, PointerDownEvent d) {
    _list.requestFocus();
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
      unawaited(_actions.activate(e));
      return;
    }
    _pane.press(
      e.name,
      toggle: isApple ? keys.isMetaPressed : keys.isControlPressed,
      range: keys.isShiftPressed,
    );
  }

  FileDrag _dragOf(List<FileEntry> entries) =>
      FileDrag(_actions.side, _pane.folder, entries);

  /// The drag of all that is selected, the same for each of its rows.
  FileDrag dragSelection() {
    final entries = _pane.selection;
    if (_selectionDrag case final drag?
        when identical(drag._entries, entries) && drag.dir == _pane.folder) {
      return drag;
    }
    return _selectionDrag = _dragOf(entries);
  }

  FileDrag? _selectionDrag;
}

/// The columns that there is room for, and how wide each is.
class FileColumns {
  const FileColumns._({
    required this.size,
    required this.modified,
    required this.mode,
    required this.showsSize,
    required this.showsModified,
    required this.showsMode,
  });

  /// Those of a side `width` wide, or of a whole phone with none.
  factory FileColumns.of(
    BuildContext context, {
    required bool remote,
    required double? width,
  }) {
    // AM or PM at the end, which a cut would take, makes the hour longer.
    final pattern = timeFormat(context.l10n).pattern ?? '';
    final size = heightForText(context, 76);
    final modified = heightForText(context, pattern.contains('a') ? 132 : 100);
    final mode = heightForText(context, 86);
    // Whether the name still has room to tell files apart with columns of
    // those widths after it.
    bool leavesName(List<double> columns) {
      // A phone has no width for every column: the name would have none.
      if (compactLayout(context)) return false;
      if (width == null) return true;
      // The pane's border and the margins of the list and of a row.
      const around = 2 * (1.5 + OwSpace.s4 + OwSpace.s6);
      final taken = columns.fold<double>(
        Vigia.of(context) ? _aroundName : around,
        (sum, w) => sum + OwSpace.s6 + w,
      );
      return width - taken >=
          heightForText(context, Vigia.of(context) ? 160 : 96);
    }

    return FileColumns._(
      size: size,
      modified: modified,
      mode: mode,
      showsSize: !Vigia.of(context) || leavesName([size]),
      showsModified: leavesName([size, modified]),
      showsMode: remote && leavesName([size, modified, mode]),
    );
  }

  /// The columns after the name: they grow with the text.
  final double size;
  final double modified;
  final double mode;

  /// In a small window or with large text the permissions go first, and then
  /// the date: the menu has both, to change the ones and to sort by the other.
  final bool showsSize;
  final bool showsModified;
  final bool showsMode;

  List<(String, SortBy?, double?)> _heads(AppLocalizations l) => [
    (l.colName, SortBy.name, null),
    if (showsSize) (l.colSize, SortBy.size, size),
    if (showsModified) (l.colModified, SortBy.modified, modified),
    if (showsMode) (l.colPermissions, null, mode),
  ];
}

/// The headings, which sort the files too.
class FileColumnHeads extends StatelessWidget {
  const FileColumnHeads(this.pane, this.columns, {super.key});

  final FilePane pane;
  final FileColumns columns;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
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
          for (final (name, by, width) in columns._heads(context.l10n))
            _cell(
              width,
              InkWell(
                onTap: by == null ? null : () => pane.sort(by),
                child: SizedBox(
                  height: heightForText(context, OwSize.control(paneControl)),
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
}

Widget _cell(double? width, Widget child) => width == null
    ? Expanded(child: child)
    : Padding(
        padding: const EdgeInsets.only(left: OwSpace.s6),
        child: SizedBox(width: width, child: child),
      );

/// What is listed of the folder on view, or why it is not.
class FileList extends StatelessWidget {
  const FileList(this.rows, this.path, {super.key, required this.columns});

  final FilePaneRows rows;
  final FilePanePath path;
  final FileColumns columns;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final pane = rows._pane;
    final error = pane.error;
    if (pane.path.isEmpty) {
      if (error != null) {
        return _message(
          context,
          fileErrorText(l, error),
          error: true,
          details: error,
          // With no folder on view there is nothing else to press.
          actions: [
            OutlinedButton(onPressed: pane.goHome, child: Text(l.retry)),
            if (!rows._actions.remote ||
                rows._actions.controller.connected != null)
              OutlinedButton(
                onPressed: path.start,
                child: Text(l.goToPathEllipsis),
              ),
          ],
        );
      }
      return pane.loading
          ? const Center(child: OwSpinner(large: true))
          : const SizedBox.shrink();
    }
    final shown = pane.visible;
    Widget list;
    if (shown.isEmpty) {
      list = _message(
        context,
        pane.filter.isNotEmpty ? l.noMatches(pane.filter) : l.emptyFolder,
      );
    } else {
      list = ListView.builder(
        controller: rows.scroll,
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s4),
        itemExtent: rows.rowHeight(context),
        itemCount: shown.length,
        itemBuilder: (context, i) => FileRow(rows, shown[i], columns: columns),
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
            onLongPress: touchFirst ? rows.folderMenu : null,
            child: GestureDetector(
              key: rows.area,
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              onSecondaryTapDown: (d) => rows.menu(d.globalPosition, null),
              // A touch screen's right click.
              onLongPressStart: touchFirst
                  ? ((d) => rows.menu(d.globalPosition, null))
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
    BuildContext context,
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
}

/// One file.
class FileRow extends StatelessWidget {
  const FileRow(this.rows, this.entry, {super.key, required this.columns});

  final FilePaneRows rows;
  final FileEntry entry;
  final FileColumns columns;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final pane = rows._pane;
    final side = rows._actions.side;
    final selected = pane.selected.contains(e.name);
    final cursor =
        pane.cursor == e.name && rows._actions.controller.active == side;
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
                    maxLines: _nameLines(context, rows.width?.call()),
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
          if (columns.showsSize)
            _cell(
              columns.size,
              Text(
                e.isDir ? '' : formatSize(l, e.size),
                textAlign: TextAlign.right,
                style: monoStyle(context, color: c.textMuted),
              ),
            ),
          if (columns.showsModified)
            _cell(
              columns.modified,
              Text(
                formatDate(l, e.modified),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ),
          if (columns.showsMode)
            _cell(
              columns.mode,
              Text(
                e.mode == null ? '' : formatMode(e.mode!),
                style: monoStyle(context, size: 12, color: c.textSubtle),
              ),
            ),
        ],
      ),
    );
    final drag = selected ? rows.dragSelection() : rows._dragOf([e]);
    return Semantics(
      key: ValueKey('${side.name}.row.${e.name}'),
      container: true,
      selected: selected,
      // A screen reader selects, as a click does, and the keys are for this
      // side from then on. On a phone a tap already opens a folder.
      onTap: touchFirst
          ? null
          : () {
              rows._list.requestFocus();
              pane.click(e.name);
            },
      child: Listener(
        onPointerDown: (d) => rows.pointerDown(e, d),
        onPointerUp: (_) => pane.release(e.name),
        onPointerCancel: (_) => pane.keepSelection(),
        child: GestureDetector(
          // With a mouse what it has for a screen reader is a press that
          // does nothing, which takes the texts from the row's own.
          excludeFromSemantics: !touchFirst,
          onSecondaryTapDown: (d) => rows.menu(d.globalPosition, e),
          // A touch screen's right click.
          onLongPressStart: touchFirst
              ? ((d) => rows.menu(d.globalPosition, e))
              : null,
          // A tap opens a folder, as a double click does here.
          onTap: touchFirst && (e.isDir || !pane.isFollowed(e.name))
              ? () => rows._actions.activate(e, copies: false)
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
            child: !Vigia.of(context)
                ? row
                : Tooltip(
                    message: [
                      visibleName(e.name),
                      if (e.linkTarget != null)
                        '→ ${visibleName(e.linkTarget!)}',
                      [
                        if (!e.isDir && !columns.showsSize)
                          formatSize(l, e.size),
                        if (!columns.showsModified) formatDate(l, e.modified),
                        if (rows._actions.remote &&
                            !columns.showsMode &&
                            e.mode != null)
                          formatMode(e.mode!),
                      ].where((part) => part.isNotEmpty).join(' · '),
                    ].where((part) => part.isNotEmpty).join('\n'),
                    excludeFromSemantics: true,
                    child: row,
                  ),
          ),
        ),
      ),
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
