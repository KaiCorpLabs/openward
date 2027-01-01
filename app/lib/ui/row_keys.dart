// The keys of a row: what it does with Enter or a letter, and its menu.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _shiftF10 = SingleActivator(LogicalKeyboardKey.f10, shift: true);

/// The keyboard's right click: the menu key, or Shift+F10 where there is
/// none. Also true while it is held down.
bool opensMenu(KeyEvent event) =>
    event is! KeyUpEvent &&
    (event.logicalKey == LogicalKeyboardKey.contextMenu ||
        _shiftF10.accepts(event, HardwareKeyboard.instance));

/// Around the rows of a list, whatever it shows instead of them included:
/// where the keyboard stays when the row that had it goes away. Without it,
/// Flutter gives it to the row that had it before, and the next key would be
/// for that one.
///
/// It takes no key itself, and the next arrow or Tab goes on from the place
/// of the row that went.
class RowsFocus extends StatefulWidget {
  const RowsFocus({super.key, required this.child});

  /// With a [RowKeys] in each row, however deep.
  final Widget child;

  @override
  State<RowsFocus> createState() => _RowsFocusState();
}

class _RowsFocusState extends State<RowsFocus> {
  final _rest = _RestNode();

  @override
  void dispose() {
    _rest.dispose();
    super.dispose();
  }

  /// Something in a row has just got the keyboard: here is where it goes
  /// next, whichever way the row leaves.
  void _before(FocusNode row) {
    final now = primaryFocus;
    if (now == null || now == _rest) return;
    // A focus that is lost falls back to what had it last. This one does not
    // leave the row: both are asked for before any of it is carried out.
    _rest.requestFocus();
    now.requestFocus();
    _rest.row = row.rect;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _rest,
    includeSemantics: false,
    onFocusChange: (_) {
      // An arrow goes back to where the opposite one came from, and that was
      // on the way to the row that is gone.
      if (!_rest.hasPrimaryFocus) return;
      FocusTraversalGroup.maybeOf(context)
          ?.invalidateScopeData(_rest.nearestScope!);
    },
    child: widget.child,
  );
}

class _RestNode extends FocusNode {
  _RestNode() : super(debugLabel: 'RowsFocus', skipTraversal: true);

  /// Where the last row with the keyboard was.
  Rect? row;

  /// For the arrows and Tab: over the middle of the row that takes the
  /// place, so that Down goes to it and not past it. At the top of the list
  /// if that place is out of view.
  @override
  Rect get rect {
    final list = super.rect;
    final row = this.row;
    // A row kept alive out of view has no place at all.
    return row != null && row.isFinite && list.overlaps(row)
        ? Rect.fromLTRB(row.left - 1, row.top, row.right, row.center.dy - 1)
        : Rect.fromLTWH(list.left, list.top, list.width, 1);
  }
}

/// A row with keys of its own, around what takes the keyboard in it:
///
/// ```dart
/// RowKeys(
///   bindings: {const SingleActivator(LogicalKeyboardKey.enter): connect},
///   onMenu: (at) => actions.menu(at, entries),
///   builder: (context, node) => InkWell(focusNode: node, …),
/// )
/// ```
///
/// A `CallbackShortcuts` in its place takes the keys of the buttons inside
/// the row too: Enter on its star would connect.
class RowKeys extends StatefulWidget {
  const RowKeys({
    super.key,
    this.bindings = const {},
    this.onMenu,
    this.focusNode,
    required this.builder,
  });

  /// What the row does, only while it has the focus itself and not one of
  /// its buttons, whose keys go on to them.
  final Map<ShortcutActivator, VoidCallback> bindings;

  /// Opens its menu at a point of the screen, the row's bottom left corner,
  /// when it is asked for with the keyboard ([opensMenu]) from anywhere in
  /// the row. The pointer's ways to it stay with the caller.
  final ValueChanged<Offset>? onMenu;

  /// The row's node, for a caller that sends the focus to it; it is the
  /// caller's to dispose of. Without one, the row has its own.
  final FocusNode? focusNode;

  /// The row. It must give `node` to the one widget that stands for it (its
  /// `InkWell.focusNode`); `node.requestFocus()` in its `onTap` leaves the
  /// keyboard on the row that was clicked.
  final Widget Function(BuildContext context, FocusNode node) builder;

  @override
  State<RowKeys> createState() => _RowKeysState();
}

class _RowKeysState extends State<RowKeys> {
  FocusNode? _own;

  FocusNode get _node =>
      widget.focusNode ?? (_own ??= FocusNode(debugLabel: 'RowKeys'));

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  _RowsFocusState? get _rows =>
      context.findAncestorStateOfType<_RowsFocusState>();

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    // What the key does may take the row away, and the list may have been
    // scrolled since it got the focus.
    _rows?._rest.row = _node.rect;
    final onMenu = widget.onMenu;
    if (onMenu != null && opensMenu(event)) {
      // Held down, it is still one menu.
      if (event is KeyDownEvent) {
        final box = context.findRenderObject()! as RenderBox;
        onMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
      }
      return KeyEventResult.handled;
    }
    if (!_node.hasPrimaryFocus) return KeyEventResult.ignored;
    for (final MapEntry(key: keys, value: run) in widget.bindings.entries) {
      if (keys.accepts(event, HardwareKeyboard.instance)) {
        run();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: _onKey,
    onFocusChange: (focused) {
      if (focused) _rows?._before(_node);
    },
    child: widget.builder(context, _node),
  );
}
