// The scroll that goes on after letting go: how far, and what ends it.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/terminal/fling.dart';

const _frame = Duration(milliseconds: 16);

VelocityEstimate _going(double dx, double dy) => VelocityEstimate(
  pixelsPerSecond: Offset(dx, dy),
  confidence: 1,
  duration: const Duration(milliseconds: 100),
  offset: Offset(dx / 10, dy / 10),
);

void main() {
  test('a throw is up or down, and fast enough', () {
    expect(flingSpeed(null), 0);
    expect(flingSpeed(_going(0, 0)), 0);
    expect(flingSpeed(_going(0, 30)), 0, reason: 'as good as stopped');
    expect(flingSpeed(_going(2500, 375)), 0, reason: 'sideways');
    expect(flingSpeed(_going(-2500, -375)), 0);
    expect(flingSpeed(_going(375, 2500)), 2500);
    expect(flingSpeed(_going(0, 900)), 900);
    expect(flingSpeed(_going(0, -900)), -900);
    expect(flingSpeed(_going(0, 90000)), kMaxFlingVelocity);
    expect(flingSpeed(_going(0, -90000)), -kMaxFlingVelocity);
  });

  for (final platform in TargetPlatform.values) {
    test('it slows down to a stop: ${platform.name}', () {
      double travel(double speed) {
        final fling = Fling(speed, platform: platform, devicePixelRatio: 2);
        var t = Duration.zero, total = 0.0;
        var last = double.infinity;
        while (!fling.isDone(t)) {
          t += _frame;
          expect(t, lessThan(const Duration(seconds: 10)));
          final step = fling.advance(t);
          expect(step.sign, anyOf(speed.sign, 0));
          expect(step.abs(), lessThan(last + 1e-6), reason: '$t');
          last = step.abs();
          total += step;
        }
        return total;
      }

      final slow = travel(600), fast = travel(4000);
      expect(slow, greaterThan(16), reason: 'more than a line');
      expect(fast, greaterThan(slow * 3));
      expect(travel(-600), closeTo(-slow, 1e-6));
    });
  }

  group('it ends', () {
    Fling fling(double speed) =>
        Fling(speed, platform: TargetPlatform.linux, devicePixelRatio: 1);
    const t = Duration.zero;

    test('on the live screen', () {
      final down = fling(-900);
      expect(down.goesOn(3, t), isTrue);
      expect(down.goesOn(1, t), isTrue);
      expect(down.goesOn(0, t), isFalse);
      expect(fling(-900).goesOn(0, t), isFalse, reason: 'it was there already');
    });

    test('on the oldest line, not for a frame that is late', () {
      final up = fling(900);
      expect(up.goesOn(0, t), isTrue);
      up.asked();
      expect(up.goesOn(0, t), isTrue);
      up.asked();
      expect(up.goesOn(2, t), isTrue);
      var asked = 0;
      while (up.goesOn(2, t)) {
        up.asked();
        expect(++asked, lessThan(20));
      }
      expect(asked, greaterThan(3));
      // Slow, it may be a while without asking for a whole line.
      final slow = fling(60);
      for (var i = 0; i < 100; i++) {
        expect(slow.goesOn(5, t), isTrue);
      }
    });

    test('to the eye before it does', () {
      final up = fling(900);
      expect(up.moving, isTrue);
      var at = Duration.zero;
      for (var line = 0; line < 100; line++) {
        up.goesOn(line, at += _frame);
        expect(up.moving, isTrue);
      }
      // The same line for a while: a tap is a tap.
      up.goesOn(99, at + const Duration(milliseconds: 100));
      expect(up.moving, isTrue);
      expect(up.goesOn(99, at + const Duration(milliseconds: 400)), isTrue);
      expect(up.moving, isFalse);
    });

    test('when someone goes back down', () {
      final up = fling(900);
      expect(up.goesOn(40, t), isTrue);
      up.asked();
      expect(up.goesOn(3, t), isFalse);
    });
  });
}
