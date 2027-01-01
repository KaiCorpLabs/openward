import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/double_click.dart';

void main() {
  late DoubleClicks clicks;
  setUp(() => clicks = DoubleClicks());
  tearDown(() => clicks.dispose());

  bool click(Object what) {
    clicks.down(what);
    return clicks.second(what);
  }

  testWidgets('the second on the same is a double click, and the third '
      'begins another', (tester) async {
    expect(click('web'), isFalse);
    await tester.pump(DoubleClicks.time ~/ 2);
    expect(click('web'), isTrue);
    expect(click('web'), isFalse);
    expect(click('web'), isTrue);
  });

  testWidgets('one on each of two is none', (tester) async {
    expect(click('web'), isFalse);
    expect(click('db'), isFalse);
    expect(click('web'), isFalse);
    clicks.dispose();
  });

  testWidgets('nor are two far apart', (tester) async {
    expect(click('web'), isFalse);
    await tester.pump(DoubleClicks.time + const Duration(milliseconds: 1));
    expect(click('web'), isFalse);
    // Its time counts from the last one.
    await tester.pump(DoubleClicks.time ~/ 2);
    expect(click('web'), isTrue);
  });

  testWidgets('how long the second is held does not count', (tester) async {
    expect(click('web'), isFalse);
    await tester.pump(DoubleClicks.time ~/ 2);
    clicks.down('web');
    await tester.pump(DoubleClicks.time * 2);
    expect(clicks.second('web'), isTrue);
  });

  testWidgets('a tap that nothing pressed is none: a key did it', (
    tester,
  ) async {
    expect(clicks.second('web'), isFalse);
    expect(clicks.second('web'), isFalse);
    // Nor does it count with a click before it, or after it.
    expect(click('web'), isFalse);
    expect(clicks.second('web'), isFalse);
    expect(click('web'), isFalse);
    clicks.dispose();
  });

  testWidgets('a press that ends in no click is none', (tester) async {
    expect(click('web'), isFalse);
    clicks.down('web');
    clicks.cancel();
    expect(clicks.second('web'), isFalse);
  });

  testWidgets('disposed of, it leaves no timer', (tester) async {
    expect(click('web'), isFalse);
    clicks.dispose();
    // One left running would fail the test by itself.
  });
}
