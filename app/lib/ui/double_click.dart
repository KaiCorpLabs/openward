// A double click that does not hold back the first one.

import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;

/// Tells the second tap of a double click, from `onTap`:
///
/// ```dart
/// onTap: () => _clicks.second(host.id) ? connect(host) : select(host),
/// ```
///
/// `InkWell.onDoubleTap` keeps every tap under it waiting for 300 ms, those
/// of the buttons inside a row too, and two quick clicks on one of them
/// are the row's: twice on a star would connect.
class DoubleClicks {
  Object? _last;
  Timer? _timer;

  /// Whether this tap on `what` comes right after another on the same.
  bool second(Object what) {
    final again = _last == what;
    _forget();
    if (!again) {
      _last = what;
      _timer = Timer(kDoubleTapTimeout, _forget);
    }
    return again;
  }

  void _forget() {
    _timer?.cancel();
    _timer = null;
    _last = null;
  }

  void dispose() => _forget();
}
