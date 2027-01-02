// Where one side is: the path in parts, each a way there, or in a field to
// type another.

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../core/visible_text.dart';
import '../l10n/l10n.dart';
import '../ui/announce.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/shortcuts.dart';
import 'file_pane_actions.dart';
import 'sftp_controller.dart';

/// The path of one side, as it is shown and typed. It tells its listeners
/// when [typing] or [cut] changes.
class FilePanePath extends ChangeNotifier {
  FilePanePath(this._actions, this._list) {
    focus.addListener(_onFocus);
  }

  final FilePaneActions _actions;

  /// Where the keyboard goes once the path is typed.
  final FocusNode _list;
  final FocusNode focus = FocusNode(debugLabel: 'file path');
  final TextEditingController text = TextEditingController();

  BuildContext get _context => _actions.context;
  FilePane get _pane => _actions.pane;

  @override
  void dispose() {
    focus.dispose();
    text.dispose();
    super.dispose();
  }

  void _type({required bool typing}) {
    this.typing = typing;
    notifyListeners();
  }

  void _mark({required bool cut}) {
    this.cut = cut;
    notifyListeners();
  }

  /// The path is being typed, where the breadcrumb was.
  bool typing = false;

  /// The breadcrumb has more to its left than fits.
  bool cut = false;

  /// Puts the path in a field, to type another: the way past a folder that
  /// cannot be listed, also when it is the first one.
  void start() {
    if (_actions.remote && _actions.controller.connected == null) return;
    _sent++;
    text.text = _pane.path;
    _selectPath();
    _type(typing: true);
    focus.requestFocus();
  }

  void _selectPath() => text.selection = TextSelection(
    baseOffset: 0,
    extentOffset: text.text.length,
  );

  /// The latest path sent: only its answer is for what is in the field.
  int _sent = 0;

  Future<void> goTo(String typed) async {
    final dir = _pane.resolve(typed);
    if (dir.isEmpty) return stop();
    final sent = ++_sent;
    bool waits() => _context.mounted && typing && sent == _sent;
    final opened = await _pane.open(
      dir,
      // It is there, though the rest may take a while.
      onView: () {
        if (waits()) stop();
      },
    );
    if (!_context.mounted || !waits()) return;
    switch (opened) {
      case Opened.listed:
        stop();
      // Sent again, stopped, or the connection came back: what is typed is
      // still to be answered, or to be sent once more.
      case Opened.superseded:
        break;
      // It stays, to be mended; the list says what is wrong with it, and a
      // screen reader, which is in the field, hears it.
      case Opened.failed:
        _selectPath();
        focus.requestFocus();
        if (_pane.error case final error?) {
          announce(_context, fileErrorText(_context.l10n, error));
        }
    }
  }

  void stop() {
    _type(typing: false);
    _list.requestFocus();
  }

  /// Left for something else, the field goes. A window that is no longer in
  /// front takes the focus from everything for a while: not then.
  void _onFocus() {
    if (!_context.mounted || !typing || focus.hasFocus) return;
    final at = FocusManager.instance;
    if (at.primaryFocus == null || at.primaryFocus == at.rootScope) return;
    _type(typing: false);
  }

  /// Keeps [cut] as the breadcrumb changes, or is scrolled. The mark
  /// only takes room from it: what was cut stays so.
  bool onCrumbs(Notification n) {
    final metrics = switch (n) {
      ScrollMetricsNotification(:final metrics) => metrics,
      ScrollUpdateNotification(:final metrics) => metrics,
      _ => null,
    };
    // It runs from the end, so what comes after is at the left.
    final cut = metrics != null && metrics.extentAfter > 0;
    if (metrics == null || cut == this.cut) return false;
    void mark() {
      if (_context.mounted) _mark(cut: cut);
    }

    final frame = SchedulerBinding.instance;
    frame.schedulerPhase == SchedulerPhase.persistentCallbacks
        ? frame.addPostFrameCallback((_) => mark())
        : mark();
    return false;
  }
}

/// The least that a part of the path, or a heading, takes to press it.
const paneControl = 28.0;

/// A button of the header.
Widget paneIconButton(
  BuildContext context,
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

/// The path in parts, each a way there. What does not fit is at the left,
/// after a `…`: the end of the path is what tells folders apart.
class PathBreadcrumb extends StatelessWidget {
  const PathBreadcrumb(this.path, {super.key});

  final FilePanePath path;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final pane = path._pane;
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
                  minWidth: paneControl - 2 * OwSpace.s1,
                  minHeight: paneControl,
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
                  key: ValueKey('${pane.side.name}.path.free'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: path.start,
                ),
              ),
            ),
          Tooltip(
            message: visibleName(pane.path),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (path.cut) Text('…', style: separator),
                Flexible(
                  child: NotificationListener<Notification>(
                    onNotification: path.onCrumbs,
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
}

/// The field where the breadcrumb was.
class PathField extends StatelessWidget {
  const PathField(this.path, {super.key});

  final FilePanePath path;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final side = path._pane.side.name;
    return Row(
      children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): path.stop,
            },
            child: MergeSemantics(
              child: Semantics(
                label: l.goToPath,
                child: TextField(
                  key: ValueKey('$side.path'),
                  controller: path.text,
                  focusNode: path.focus,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  style: monoStyle(context, color: c.text),
                  // It keeps the keyboard until the folder answers.
                  onEditingComplete: () {},
                  onSubmitted: path.goTo,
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
            child: paneIconButton(
              context,
              Icons.close,
              withKeys(l.close, 'Esc'),
              path.stop,
              key: ValueKey('$side.path.close'),
            ),
          ),
        ),
      ],
    );
  }
}
