// The scroll that goes on after a finger, or two on a trackpad, let go. The
// app moves it: Flutter's engine leaves out the one that the system gives
// (macOS) or gives none (Windows, Linux), and a finger never had any.

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart' show ClampingScrollSimulation;

/// How fast the history was moving when it was let go, in logical pixels a
/// second (down, towards the older lines, is positive); 0 when that is not
/// a throw: it had stopped, or was moving sideways.
double flingSpeed(VelocityEstimate? estimate) {
  if (estimate == null) return 0;
  final speed = estimate.pixelsPerSecond.dy;
  if (speed.abs() < kMinFlingVelocity) return 0;
  return speed.clamp(-kMaxFlingVelocity, kMaxFlingVelocity);
}

/// How it slows down, as the lists of each system do.
Simulation _slowing(double speed, String os, double devicePixelRatio) =>
    switch (os) {
      'ios' || 'macos' => FrictionSimulation(
        // What `BouncingScrollPhysics` uses, and sooner on the desktop.
        0.135,
        0,
        speed,
        constantDeceleration: os == 'macos' ? 1400 : 0,
        tolerance: Tolerance(velocity: 1 / (0.050 * devicePixelRatio)),
      ),
      _ => ClampingScrollSimulation(position: 0, velocity: speed),
    };

/// A throw of the history, from when it is let go to when it stops.
class Fling {
  Fling(this.speed, {required String os, required double devicePixelRatio})
    : _simulation = _slowing(speed, os, devicePixelRatio);

  final double speed;
  final Simulation _simulation;
  double _at = 0;

  /// Lines above the live screen when it was last looked at.
  int? _offset;
  int _asked = 0;

  /// Pixels it moved since the last time, [elapsed] after it was let go.
  double advance(Duration elapsed) {
    final to = _simulation.x(_seconds(elapsed));
    final moved = to - _at;
    _at = to;
    return moved;
  }

  bool isDone(Duration elapsed) => _simulation.isDone(_seconds(elapsed));

  static double _seconds(Duration d) =>
      d.inMicroseconds / Duration.microsecondsPerSecond;

  /// It asked for some lines: the screen should say so soon.
  void asked() => _asked++;

  /// Whether there is anywhere left to go, with the screen [offset] lines
  /// above the live one; looked at before each step.
  bool goesOn(int offset) {
    final before = _offset;
    _offset = offset;
    // Towards the live screen: until it gets there.
    if (speed < 0) return offset > 0;
    if (before == null) return true;
    // Someone went back down: typing does.
    if (offset < before) return false;
    if (offset > before) _asked = 0;
    return _asked < _patience;
  }

  /// Times it asks for lines and gets none before it takes the one on
  /// screen for the oldest: a frame may come late.
  static const _patience = 8;
}
