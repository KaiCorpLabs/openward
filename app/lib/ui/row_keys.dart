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

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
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
    child: widget.builder(context, _node),
  );
}
