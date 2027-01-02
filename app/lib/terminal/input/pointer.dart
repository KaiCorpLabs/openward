// The mouse and the trackpad on the terminal: what the program hears of
// them, the selection, the links and the wheel. It is also where a pane's
// pointers come in: a finger goes on to [TouchInput].

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/keys.dart';
import '../../core/settings.dart';
import '../../src/rust/api/session.dart';
import '../links.dart';
import 'pane_terminal.dart';
import 'touch.dart';

class PointerInput {
  PointerInput(
    this._pane,
    this._scroll,
    this._touch, {
    required this.openMenu,
    required this.paste,
  });

  final PaneTerminal _pane;
  final HistoryScroll _scroll;
  final TouchInput _touch;

  /// The pane's menu, there.
  final Future<void> Function(Offset at) openMenu;
  final Future<void> Function() paste;

  int _buttons = 0;

  /// Scrolls the history while a selection is dragged past an edge.
  Timer? _autoScroll;
  Offset _dragAt = Offset.zero;

  /// Where the mouse is while it is over the terminal: the link under it
  /// also comes and goes with the key, and with what the screen shows.
  Offset? _mouseAt;

  /// The key let go in another app (⌘ and Tab) is not told to this one:
  /// until something else is, the link does not count on it.
  bool _keyUnknown = false;

  /// The link under the pointer while ⌘ (Ctrl elsewhere) is held.
  LinkView? _link;
  LinkView? get link => _link;
  String? get _linkUrl => _link?.url;

  /// Another app came in front.
  void keyLost() {
    _keyUnknown = true;
    if (_pane.mounted) _updateLink();
  }

  /// What is under a still mouse may be another thing.
  void screenChanged() {
    if (_linkModifier && !_pane.selecting) _updateLink();
  }

  PointerButton _button(int bits) {
    if (bits & kPrimaryMouseButton != 0) return PointerButton.left;
    if (bits & kSecondaryMouseButton != 0) return PointerButton.right;
    if (bits & kMiddleMouseButton != 0) return PointerButton.middle;
    return PointerButton.none;
  }

  bool _isTouch(PointerEvent e) =>
      e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.stylus;

  /// Mouse input goes to the program when it asks for it, unless Shift is
  /// held: then, as everywhere else, it selects text.
  bool get _toProgram =>
      _pane.programMouse && !HardwareKeyboard.instance.isShiftPressed;

  /// ⌘ on Apple platforms, Ctrl elsewhere: what makes links clickable.
  bool get _linkModifier => isApple
      ? HardwareKeyboard.instance.isMetaPressed
      : HardwareKeyboard.instance.isControlPressed;

  /// ⌘ or Ctrl pressed or let go with the mouse still.
  bool onAnyKey(KeyEvent _) {
    _keyUnknown = false;
    if (_mouseAt != null && !_pane.selecting) _updateLink();
    return false;
  }

  void _updateLink() {
    final at = _mouseAt;
    final link = at != null && _linkModifier && !_keyUnknown
        ? _pane.session.linkAt(x: at.dx, y: at.dy)
        : null;
    _pane.renderer?.setLink(
      link == null ? null : (row: link.row, start: link.start, end: link.end),
    );
    if (link?.url != _link?.url || link?.text != _link?.text) {
      _link = link;
      _pane.rebuild();
    }
  }

  void down(PointerDownEvent e) {
    _scroll.startOver();
    if (_isTouch(e)) return _touch.down(e);
    _scroll.stop();
    _pane.focus.requestFocus();
    final pressed = e.buttons & ~_buttons;
    _buttons = e.buttons;
    if (_keyUnknown) {
      _keyUnknown = false;
      _updateLink();
    }
    final link = _linkUrl;
    if (link != null && pressed & kPrimaryMouseButton != 0 && _linkModifier) {
      unawaited(openTerminalLink(_pane.context, link));
      return;
    }
    if (!_toProgram) {
      if (pressed & kSecondaryMouseButton != 0) {
        // Pasting with a right click (an option): with Ctrl, the menu.
        if (_pane.ref.read(settingsProvider).rightClickPaste &&
            !_pane.readOnly &&
            !HardwareKeyboard.instance.isControlPressed) {
          unawaited(paste());
        } else {
          unawaited(openMenu(e.position));
        }
      } else if (pressed & kPrimaryMouseButton != 0) {
        _pane.selecting = true;
        _pane.session.selectPress(x: e.localPosition.dx, y: e.localPosition.dy);
      }
      return;
    }
    _pane.mouse(PointerAction.down, _button(pressed), e.localPosition);
  }

  void move(PointerMoveEvent e) {
    if (_isTouch(e)) return _touch.move(e);
    // A drag goes on past the edges, and may end there.
    if (_mouseAt != null) _mouseAt = e.localPosition;
    if (_pane.selecting) {
      _pane.session.selectDrag(
        x: e.localPosition.dx,
        y: e.localPosition.dy,
        // Option/Alt drags a block, as in other terminals.
        rectangle: HardwareKeyboard.instance.isAltPressed,
      );
      _dragAt = e.localPosition;
      final height = _pane.rows * (_pane.renderer?.metrics.height ?? 1);
      final outside = e.localPosition.dy < 0 || e.localPosition.dy > height;
      if (!outside) {
        _autoScroll?.cancel();
        _autoScroll = null;
      } else {
        _autoScroll ??= Timer.periodic(
          const Duration(milliseconds: 60),
          (_) => _autoScrollTick(),
        );
      }
      return;
    }
    _updateLink();
    if (_pane.programMouse) {
      _pane.mouse(PointerAction.move, PointerButton.none, e.localPosition);
    }
  }

  /// Past the top edge the history scrolls back, past the bottom forward;
  /// further out, faster. The selection follows to the edge row.
  void _autoScrollTick() {
    final r = _pane.renderer;
    if (r == null || !_pane.selecting) return;
    final ch = r.metrics.height;
    final height = _pane.rows * ch;
    final y = _dragAt.dy;
    final over = y < 0 ? -y : y - height;
    if (over <= 0) return;
    final lines = (1 + over / ch).clamp(1, 6).floor();
    final edge = y < 0 ? 0.0 : height - 1;
    // The history only: not the wheel, which a program in the alternate
    // screen (less, man) takes as arrows, and would lose the selection.
    _pane.session.scrollHistory(lines: y < 0 ? lines : -lines);
    _pane.session.selectDrag(
      x: _dragAt.dx,
      y: edge,
      rectangle: HardwareKeyboard.instance.isAltPressed,
    );
  }

  void up(PointerUpEvent e) {
    if (_isTouch(e)) return _touch.up(e);
    final released = _buttons & ~e.buttons;
    _buttons = e.buttons;
    if (_pane.selecting && released & kPrimaryMouseButton != 0) {
      _pane.selecting = false;
      _autoScroll?.cancel();
      _autoScroll = null;
      _pane.session.selectRelease(x: e.localPosition.dx, y: e.localPosition.dy);
      if (_pane.ref.read(settingsProvider).copyOnSelect) _pane.copy();
      return;
    }
    if (!_pane.programMouse || released == 0) return;
    _pane.mouse(PointerAction.up, _button(released), e.localPosition);
  }

  void hover(PointerHoverEvent e) {
    _keyUnknown = false;
    _mouseAt = e.localPosition;
    _updateLink();
    if (_pane.programMouse) {
      _pane.mouse(PointerAction.move, PointerButton.none, e.localPosition);
    }
  }

  /// Also when it is the terminal that comes under a still mouse: a menu
  /// that closes, another tab.
  void enter(PointerEnterEvent e) {
    _mouseAt = e.localPosition;
    if (_pane.mounted && !_pane.selecting) _updateLink();
  }

  void exit(PointerExitEvent _) {
    _mouseAt = null;
    if (_pane.mounted) _updateLink();
  }

  void signal(PointerSignalEvent e) {
    // Fingers back on the trackpad: what they had thrown stops.
    if (e is PointerScrollInertiaCancelEvent) return _scroll.stop();
    if (e is! PointerScrollEvent) return;
    _scroll.stop();
    // Wheel: positive dy scrolls towards the end.
    _scroll.scroll(-e.scrollDelta.dy, e.localPosition);
  }

  void panStart(PointerPanZoomStartEvent e) {
    _scroll.stop();
    _scroll.measure(e, Offset.zero);
  }

  void panMove(PointerPanZoomUpdateEvent e) {
    _scroll.follow(e, e.localPan);
    // Trackpad: fingers moving down reveal history, as with touch.
    _scroll.scroll(e.localPanDelta.dy, e.localPosition);
  }

  void dispose() => _autoScroll?.cancel();
}
