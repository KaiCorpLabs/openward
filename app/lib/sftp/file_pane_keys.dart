// The keyboard in the two sides of an SFTP tab: the places it goes to, and
// what each key does among the files.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/keys.dart';
import '../core/visible_text.dart';
import '../l10n/l10n.dart';
import '../ui/announce.dart';
import '../ui/row_keys.dart';
import 'file_pane_actions.dart';
import 'file_pane_path.dart';
import 'file_pane_rows.dart';
import 'sftp_controller.dart';

/// The places of one side the keyboard goes to: the files, and what is
/// above and below them.
class PaneFocus {
  final FocusNode list = FocusNode(debugLabel: 'file pane');
  final FocusNode head = focusRegion('file pane head');

  /// Where the files go, for the buttons that show there instead of them, or
  /// above them.
  final FocusNode body = focusRegion('file pane body');
  final FocusNode foot = focusRegion('file pane foot');

  void dispose() {
    list.dispose();
    head.dispose();
    body.dispose();
    foot.dispose();
  }
}

/// A place that never has the keyboard itself: what is in it does.
FocusNode focusRegion(String name) =>
    FocusNode(debugLabel: name, canRequestFocus: false, skipTraversal: true);

/// Marks out a [focusRegion]; a screen reader has no use for it.
class FocusRegion extends StatelessWidget {
  const FocusRegion(this.node, {super.key, required this.child});

  final FocusNode node;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: node, includeSemantics: false, child: child);
}

/// Gives the keyboard to the first thing of `region` that takes it, as it is
/// read; false if there is none.
bool enterRegion(FocusNode region) {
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

/// What the keys do on one side, and when it has them.
class FilePaneKeys {
  FilePaneKeys(
    this._actions,
    this._path,
    this._rows, {
    required this._places,
    required this._filterFocus,
    required this._onCleared,
  });

  final FilePaneActions _actions;
  final FilePanePath _path;
  final FilePaneRows _rows;
  final PaneFocus _places;
  final FocusNode _filterFocus;

  /// The selection was emptied, of which the pane does not tell.
  final VoidCallback _onCleared;

  BuildContext get _context => _actions.context;
  SftpController get _c => _actions.controller;
  FilePane get _pane => _actions.pane;
  FocusNode get _focus => _places.list;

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
      return announce(_context, _context.l10n.noMatches(_pane.filter));
    }
    final name = _pane.cursor;
    // The cursor stays on a file that no longer shows.
    if (name == null || _pane.indexOf(name) < 0) return;
    final shown = visibleName(name);
    final count = _pane.selected.length;
    announce(
      _context,
      counting ? '$shown, ${_context.l10n.selectedCountOnly(count)}' : shown,
    );
  }

  /// The side was the one with the keyboard at the last build.
  bool _wasActive = false;

  /// Gives this side the keyboard when it becomes the active one, or when
  /// nothing has it. Never takes it from elsewhere: the pane is built again
  /// at each piece of news from the connection, and the user may be typing
  /// in a dialog over it or in a field beside it.
  void followActive() {
    final active = _c.active == _actions.side;
    final became = active && !_wasActive;
    _wasActive = active;
    if (!active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_context.mounted || _c.active != _actions.side || _focus.hasFocus) {
        return;
      }
      if (_path.typing) return;
      if (ModalRoute.of(_context)?.isCurrent == false) return;
      final at = FocusManager.instance.primaryFocus;
      if (became || at == null || at is FocusScopeNode) _focus.requestFocus();
    });
  }

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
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
      final PaneFocus(:head, :body, :foot) = _places;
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
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _rows.ensureVisible(),
        );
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
      if (cmdOnly) return _actions.copySelection;
      if (!alone || shift) return null;
      return one == null
          ? _actions.copySelection
          : () => _actions.activate(one);
    }
    if (opensMenu(event)) return _rows.menuByKey;
    if (k == LogicalKeyboardKey.tab) {
      if (!alone) return null;
      if (shift) return () => enterRegion(_places.head);
      return () => _c.focus(_actions.remote ? Side.local : Side.remote);
    }
    if (k == LogicalKeyboardKey.arrowUp) return _pane.up;
    if (k == LogicalKeyboardKey.delete ||
        k == LogicalKeyboardKey.backspace && cmd) {
      return () => _actions.delete(selection, dir);
    }
    if (k == LogicalKeyboardKey.backspace) return _pane.up;
    if (k == LogicalKeyboardKey.f2) {
      return () {
        if (one != null) unawaited(_actions.rename(one, dir));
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
        _onCleared();
      };
    }
    if (k == LogicalKeyboardKey.keyA && cmdOnly) return _pane.selectAll;
    if (k == LogicalKeyboardKey.keyF && cmdOnly) {
      return _filterFocus.requestFocus;
    }
    if (k == LogicalKeyboardKey.keyI && cmdOnly) {
      return () {
        if (one != null) unawaited(_actions.permissions(one, dir));
      };
    }
    if (k == LogicalKeyboardKey.keyN && cmdShift) {
      return () => _actions.newFolder(dir);
    }
    if (k == LogicalKeyboardKey.keyC &&
        (macShortcuts ? cmd && alt && !shift : cmdShift)) {
      return () => _actions.copyPaths(selection, dir);
    }
    if (macShortcuts
        ? k == LogicalKeyboardKey.keyG && cmdShift
        : k == LogicalKeyboardKey.keyL && cmdOnly) {
      return _path.start;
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
}
