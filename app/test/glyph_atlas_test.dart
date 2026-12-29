import 'package:flutter_test/flutter_test.dart';
import 'package:openward/terminal/glyph_atlas.dart';
import 'package:openward/terminal/metrics.dart';

void main() {
  GlyphAtlas atlas() =>
      GlyphAtlas(metrics: CellMetrics.measure(), devicePixelRatio: 2);

  test('a glyph gets one slot, by text, style and width', () {
    final a = atlas();
    expect(a.ensure('a', 0, 1), isTrue);
    expect(a.ensure('a', 0, 1), isTrue);
    expect(a.glyphCount, 1);
    a.ensure('a', GlyphAtlas.bold, 1);
    a.ensure('a', 0, 2);
    expect(a.glyphCount, 3);
    expect(a.slot('a', 0, 1), isNot(a.slot('a', GlyphAtlas.bold, 1)));
    expect(a.slot('b', 0, 1), isNull);
    a.dispose();
  });

  test('slots never move while it grows, and it says when it is full', () {
    final a = atlas();
    a.ensure('first', 0, 1);
    final first = a.slot('first', 0, 1);
    expect(a.flush(), isTrue);
    expect(a.flush(), isFalse, reason: 'nothing new');
    final firstImage = a.image!;
    final startHeight = a.heightPx;

    var n = 0;
    while (a.ensure('g$n', 0, 1)) {
      n++;
      expect(n, lessThan(1 << 20), reason: 'it never filled');
    }
    expect(a.heightPx, greaterThan(startHeight));
    expect(a.heightPx, lessThanOrEqualTo(4096));
    expect(a.slot('first', 0, 1), first);
    // Full: what was there stays, the glyph that did not fit has no slot.
    expect(a.slot('g$n', 0, 1), isNull);
    expect(a.glyphCount, n + 1);
    expect(a.flush(), isTrue);
    expect(a.image, isNot(same(firstImage)));
    expect(a.image!.height, a.heightPx);
    a.dispose();
    expect(a.image, isNull);
  });

  // Thai or Hindi, from another font: wider than the cells they take.
  testWidgets('what does not fit in its cells is smaller, not cut', (
    tester,
  ) async {
    final a = atlas();
    a
      ..ensure('a', 0, 1)
      ..ensure('aa', 0, 1)
      ..flush();
    final image = a.image!;
    final data = await tester.runAsync(() => image.toByteData());

    /// How many of a glyph's rows and columns of pixels have something.
    (int, int) drawn(String text) {
      final slot = a.slot(text, 0, 1)!;
      final rows = <int>{}, columns = <int>{};
      for (var y = slot.top.toInt(); y < slot.bottom; y++) {
        for (var x = slot.left.toInt(); x < slot.right; x++) {
          if (data!.getUint8((y * image.width + x) * 4 + 3) > 127) {
            rows.add(y);
            columns.add(x);
          }
        }
      }
      return (rows.length, columns.length);
    }

    // Each letter of the tests' font is a square: two in a cell are as wide
    // as one, and half as high.
    final (height, width) = drawn('a');
    expect(height, greaterThan(10));
    expect(drawn('aa').$1, closeTo(height / 2, 1));
    expect(drawn('aa').$2, closeTo(width, 1));
    a.dispose();
  });
}
