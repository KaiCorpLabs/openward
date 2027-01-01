import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/double_click.dart';

void main() {
  late DoubleClicks clicks;
  setUp(() => clicks = DoubleClicks());
  tearDown(() => clicks.dispose());

  testWidgets('the second on the same is a double click, and the third '
      'begins another', (tester) async {
    expect(clicks.second('web'), isFalse);
    await tester.pump(kDoubleTapTimeout ~/ 2);
    expect(clicks.second('web'), isTrue);
    expect(clicks.second('web'), isFalse);
    expect(clicks.second('web'), isTrue);
  });

  testWidgets('one on each of two is none', (tester) async {
    expect(clicks.second('web'), isFalse);
    expect(clicks.second('db'), isFalse);
    expect(clicks.second('web'), isFalse);
    clicks.dispose();
  });

  testWidgets('nor are two far apart', (tester) async {
    expect(clicks.second('web'), isFalse);
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
    expect(clicks.second('web'), isFalse);
    // Its time counts from the last one.
    await tester.pump(kDoubleTapTimeout ~/ 2);
    expect(clicks.second('web'), isTrue);
  });

  testWidgets('disposed of, it leaves no timer', (tester) async {
    expect(clicks.second('web'), isFalse);
    clicks.dispose();
    // One left running would fail the test by itself.
  });
}
