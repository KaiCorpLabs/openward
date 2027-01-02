// A double click that does not hold back the first one.

import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout, kPressTimeout;

/// Tells the second click of a double one, in an `InkWell`:
///
/// ```dart
/// onTapDown: (_) => _clicks.down(host.id),
/// onTapCancel: _clicks.cancel,
/// onTap: () => _clicks.second(host.id) ? connect(host) : select(host),
/// ```
///
/// `InkWell.onDoubleTap` keeps every tap under it waiting for 300 ms, those
/// of the buttons inside a row too, and two quick clicks on one of them
/// are the row's: twice on a star would connect.
class DoubleClicks {
  /// From letting go of one to the next press. A press is told at once or,
  /// where it may still be a drag or a button's, [kPressTimeout] later.
  static final time = kDoubleTapTimeout + kPressTimeout;

  Object? _last;
  Timer? _timer;

  /// What is being pressed, and whether it was clicked just before.
  Object? _pressed;
  bool _again = false;

  /// The button went down on `what`. The time counts up to here: how long
  /// the second click is held does not matter.
  void down(Object what) {
    _pressed = what;
    _again = _last == what;
    _forget();
  }

  /// It was no click: a drag, or for a button in the row.
  void cancel() {
    _pressed = null;
    _again = false;
  }

  /// Whether this tap on `what` comes right after another on the same. One
  /// that nothing pressed is none: Space does a tap too, and held down many.
  bool second(Object what) {
    final click = _pressed == what;
    final again = click && _again;
    cancel();
    _forget();
    if (click && !again) {
      _last = what;
      _timer = Timer(time, _forget);
    }
    return again;
  }

  void _forget() {
    _timer?.cancel();
    _timer = null;
    _last = null;
  }

  /// A drag may win before the tap recognizer even sends down. Discard
  /// both the old click and any pending second click in that case.
  void reset() {
    cancel();
    _forget();
  }

  void dispose() => _forget();
}
