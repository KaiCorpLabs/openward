// A finger on the terminal: what it drags, throws, selects and taps, and two
// that change the size of the text. And the history that moves under it, or
// under the wheel, the trackpad and the keys.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/keys.dart';
import '../../core/settings.dart';
import '../../src/rust/api/session.dart';
import '../fling.dart';
import '../links.dart';
import '../renderer.dart';
import 'pane_terminal.dart';

/// Moves the history (or turns the program's wheel), and lets it go on when
/// it is thrown.
class HistoryScroll {
  HistoryScroll(this._pane, this._vsync);

  final PaneTerminal _pane;
  final TickerProvider _vsync;

  /// What does not make a whole line yet.
  double _pixels = 0;

  /// The history goes on moving after a finger, or two on the trackpad, let
  /// go ([Fling]).
  Fling? _fling;
  Ticker? _flingTicker;

  /// How fast they go, as the lists of each system measure it.
  VelocityTracker? _speed;

  void measure(PointerEvent e, Offset at) {
    final context = _pane.context;
    _speed = ScrollConfiguration.of(context).velocityTrackerBuilder(context)(e)
      ..addPosition(e.timeStamp, at);
  }

  /// The engine makes a move of its own when the fingers leave from another
  /// point than the last one: it is no sign that they were moving.
  void follow(PointerEvent e, Offset at) {
    if (!e.synthesized) _speed?.addPosition(e.timeStamp, at);
  }

  void letGo() {
    final speed = flingSpeed(_speed?.getVelocityEstimate());
    _speed = null;
    // The gesture outlives a pane that closes or moves in the middle of it.
    if (!_pane.mounted || speed == 0 || !_pane.wheelIsHistory) return;
    final context = _pane.context;
    _fling = Fling(
      speed,
      // The one whose way of measuring it was used.
      platform: ScrollConfiguration.of(context).getPlatform(context),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    (_flingTicker ??= _vsync.createTicker(_onFling))
      ..stop()
      ..start();
  }

  void stop() {
    _fling = null;
    _flingTicker?.stop();
  }

  void _onFling(Duration elapsed) {
    final fling = _fling;
    final r = _pane.renderer;
    if (fling == null ||
        r == null ||
        _pane.controller.isDisposed ||
        !_pane.wheelIsHistory ||
        !fling.goesOn(r.displayOffset, elapsed)) {
      return stop();
    }
    final lines = _linesIn(fling.advance(elapsed), r);
    if (lines != 0) {
      fling.asked();
      _pane.session.scrollHistory(lines: lines);
      // Drawn in the next frame, without waiting for the core to say so.
      _pane.wake();
    }
    if (fling.isDone(elapsed)) stop();
  }

  /// A page of the history, or all of it, one way or the other. Only here,
  /// not in the panes that hear what is typed; the program is not told.
  void page(int key) {
    stop();
    _pixels = 0;
    final shown = _pane.renderer?.rows ?? 0;
    // A line stays, to see where it was.
    final page = math.max(1, (shown > 0 ? shown : _pane.rows) - 1);
    const all = 1 << 30;
    _pane.session.scrollHistory(
      lines: switch (key) {
        Hid.pageUp => page,
        Hid.pageDown => -page,
        Hid.home => all,
        _ => -all,
      },
    );
  }

  /// The whole lines in [pixels] more; the rest waits for the next ones.
  int _linesIn(double pixels, TerminalRenderer r) {
    final h = r.metrics.height;
    _pixels += pixels;
    final lines = (_pixels / h).truncate();
    _pixels -= lines * h;
    return lines;
  }

  void scroll(double pixels, Offset at) {
    final r = _pane.renderer;
    if (r == null || !_pane.mounted) return;
    final lines = _linesIn(pixels, r);
    if (lines == 0) return;
    if (_pane.programGone) {
      _pane.session.scrollHistory(lines: lines);
    } else {
      _pane.session.wheel(
        lines: lines,
        x: at.dx,
        y: at.dy,
        mods: hardwareMods(),
      );
    }
  }

  /// It goes on by itself, and is seen to.
  bool get moving => _fling?.moving ?? false;

  /// Another gesture: what was left of a line is not its own.
  void startOver() => _pixels = 0;

  /// What was measured is not a throw.
  void forgetSpeed() => _speed = null;

  void dispose() => _flingTicker?.dispose();
}

/// The fingers on the terminal.
class TouchInput {
  TouchInput(
    this._pane,
    this._scroll, {
    required this.openInput,
    required this.openMenu,
  });

  final PaneTerminal _pane;
  final HistoryScroll _scroll;

  /// Brings the system's keyboard.
  final VoidCallback openInput;

  /// The pane's menu, there.
  final Future<void> Function(Offset at) openMenu;

  /// Fingers on the terminal, where each is now.
  final Map<int, Offset> _touches = {};
  Offset _touchStart = Offset.zero;
  DateTime _touchAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _touchMoved = false;

  /// A long press started a selection, which the finger now drags.
  bool _touchSelecting = false;
  Timer? _touchHold;

  /// The finger stopped the history, which was still moving: that is all
  /// it does if it lets go.
  bool _touchCaught = false;

  /// Two fingers apart this much at the last zoom step.
  double? _pinchFrom;

  void down(PointerDownEvent e) {
    final moving = _scroll.moving;
    _scroll.stop();
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 2) {
      _touchHold?.cancel();
      _scroll.forgetSpeed();
      final [a, b] = _touches.values.toList();
      _pinchFrom = (a - b).distance;
      return;
    }
    if (_touches.length > 2) return;
    _touchStart = e.localPosition;
    _touchAt = DateTime.now();
    _scroll.measure(e, e.localPosition);
    _touchCaught = moving;
    _touchMoved = false;
    _touchSelecting = false;
    _touchHold?.cancel();
    // Held still: select from there (a long press, as text fields do).
    _touchHold = Timer(kLongPressTimeout, () {
      if (_touchMoved || _touches.length != 1) return;
      unawaited(HapticFeedback.selectionClick());
      _touchSelecting = true;
      _pane.selecting = true;
      _pane.session.selectPress(x: _touchStart.dx, y: _touchStart.dy);
      _pane.session.selectDrag(
        x: _touchStart.dx,
        y: _touchStart.dy,
        rectangle: false,
      );
    });
  }

  void move(PointerMoveEvent e) {
    final before = _touches[e.pointer];
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 2 && _pinchFrom != null) {
      final [a, b] = _touches.values.toList();
      final now = (a - b).distance;
      final from = _pinchFrom!;
      // A step of the font size every so much apart, as ⌘+ and ⌘-.
      if (from > 0 && (now / from > 1.15 || now / from < 0.87)) {
        _pane.controller.zoomBy(now > from ? 1 : -1);
        _pinchFrom = now;
      }
      return;
    }
    if (before == null || _touches.length != 1) return;
    _scroll.follow(e, e.localPosition);
    if (_touchSelecting) {
      _pane.session.selectDrag(
        x: e.localPosition.dx,
        y: e.localPosition.dy,
        rectangle: false,
      );
      return;
    }
    if (!_touchMoved && (e.localPosition - _touchStart).distance > kTouchSlop) {
      _touchMoved = true;
      _touchHold?.cancel();
    }
    // Dragging the content down reveals history (positive lines).
    if (_touchMoved) _scroll.scroll(e.localDelta.dy, e.localPosition);
  }

  void up(PointerUpEvent e) {
    _touches.remove(e.pointer);
    if (_touches.isNotEmpty) return;
    _touchHold?.cancel();
    if (_pinchFrom != null) {
      _pinchFrom = null;
      return;
    }
    if (_touchSelecting) {
      _touchSelecting = false;
      _pane.selecting = false;
      _pane.session.selectRelease(x: e.localPosition.dx, y: e.localPosition.dy);
      if (_pane.ref.read(settingsProvider).copyOnSelect) _pane.copy();
      unawaited(openMenu(e.position));
      return;
    }
    if (_touchMoved) return _scroll.letGo();
    if (_touchCaught) return;
    if (DateTime.now().difference(_touchAt) > kLongPressTimeout) return;
    // A tap: a link says where it leads; a selection goes; otherwise the
    // keyboard.
    final link = _pane.session.linkAt(
      x: e.localPosition.dx,
      y: e.localPosition.dy,
    );
    if (link != null) {
      unawaited(showLinkSheet(_pane.context, link));
      return;
    }
    if (_pane.session.hasSelection()) {
      _pane.session.clearSelection();
      return;
    }
    if (_pane.programMouse) {
      _pane.mouse(PointerAction.down, PointerButton.left, e.localPosition);
      _pane.mouse(PointerAction.up, PointerButton.left, e.localPosition);
    }
    _pane.focus.requestFocus();
    if (!_pane.readOnly) openInput();
  }

  void cancel(PointerCancelEvent e) {
    _touches.remove(e.pointer);
    if (_touches.isNotEmpty) return;
    _touchHold?.cancel();
    _pinchFrom = null;
    _scroll.forgetSpeed();
    if (_touchSelecting) {
      _touchSelecting = false;
      _pane.selecting = false;
    }
  }

  void dispose() => _touchHold?.cancel();
}
