import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/svg_path.dart';
import 'package:vaelik/ui/wolf.dart';

import 'brand.dart';

void main() {
  test("each pose is the brand's, shape by shape", () {
    // Strings without the line breaks of the code are the SVG's.
    expect(WolfPainter.shapes[WolfPose.calm], brandPaths('lobo-tranquilo'));
    expect(WolfPainter.shapes[WolfPose.locked], brandPaths('lobo-bloqueado'));
    final connecting = brandPaths('lobo-conectando');
    expect(connecting.last.$2, WolfPainter.prompt);
    expect(
      WolfPainter.shapes[WolfPose.connecting],
      connecting.sublist(0, connecting.length - 1),
    );
  });

  test("its prompt is the brand's, and opens into the same eyes", () {
    final moving = brandSvg('lobo-conectando-animado');
    String path(List<Offset> points) =>
        'M${points.map((p) => '${_number(p.dx)} ${_number(p.dy)}').join('L')}Z';
    for (final (closed, eye) in WolfPainter.halves) {
      expect(moving, contains('d="${path(closed)}"'));
      expect(moving, contains(';${path(eye)};'));
    }
    // Together, the halves are the whole prompt of the still one.
    final whole = parseSvgPath(brandPaths('lobo-conectando').last.$1);
    final halves = Path();
    for (final (closed, _) in WolfPainter.halves) {
      halves.addPolygon(closed, true);
    }
    expect(halves.getBounds(), whole.getBounds());
  });

  Future<Animation<double>> connecting(
    WidgetTester tester, {
    required bool still,
  }) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: Wolf(WolfPose.connecting, height: 102)),
        ),
      ),
    );
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(Wolf),
        matching: find.byType(CustomPaint),
      ),
    );
    return (paint.painter! as WolfPainter).open!;
  }

  testWidgets('connecting, the prompt opens into its eyes and back', (
    tester,
  ) async {
    final open = await connecting(tester, still: false);
    expect(open.value, 0);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(open.value, 1);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(open.value, 0);
    expect(
      tester.getSize(find.byType(Wolf)),
      within(distance: 0.1, from: const Size(100.4, 102)),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with reduced motion it stays a prompt', (tester) async {
    final open = await connecting(tester, still: true);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(open.value, 0);
    expect(tester.hasRunningAnimations, isFalse);
  });
}

/// As the SVG writes it: without a decimal point where there is nothing
/// after it.
String _number(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';
