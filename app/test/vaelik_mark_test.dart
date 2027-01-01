import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/vaelik_mark.dart';

import 'brand.dart';

void main() {
  for (final (drawing, file) in [
    (MarkDrawing.normal, 'simbolo-oscuro'),
    (MarkDrawing.small, 'simbolo-oscuro-pequeno'),
  ]) {
    test("the ${drawing.name} drawing is the brand's, in the middle of its "
        'room', () {
      final paths = brandPaths(file);
      expect([drawing.v, drawing.prompt], [for (final (d, _) in paths) d]);
      final v = outlineOf(drawing.v);
      expect(drawing.box.width, drawing.box.height);
      expect((drawing.box.center - v.center).distance, lessThan(1));
      expect(
        drawing.box.deflate(49).expandToInclude(v),
        drawing.box.deflate(49),
      );
    });
  }

  VaelikMarkPainter painter(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.descendant(
                  of: find.byType(VaelikMark),
                  matching: find.byType(CustomPaint),
                ),
              )
              .painter!
          as VaelikMarkPainter;

  testWidgets("in Grafito it has the brand's colors", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        home: const Center(child: VaelikMark(size: 56)),
      ),
    );
    final colors = OwThemes.grafito.colors;
    expect(painter(tester).ink, colors.text);
    expect(painter(tester).accent, brandPaths('simbolo-oscuro').last.$2);
    expect(painter(tester).drawing, MarkDrawing.normal);
  });

  testWidgets("it takes the theme's colors and stays out of the way of "
      'screen readers beside the name', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.monitor),
        home: const Center(child: VaelikMark(size: 40)),
      ),
    );
    expect(painter(tester).ink, OwThemes.monitor.colors.text);
    expect(painter(tester).accent, OwThemes.monitor.colors.accent);
    expect(painter(tester).drawing, MarkDrawing.small);
    expect(tester.getSize(find.byType(VaelikMark)), const Size(40, 40));
    expect(find.bySemanticsLabel('Vaelik'), findsNothing);
  });

  testWidgets('alone, it says what it is', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.papel),
        home: const Center(
          child: VaelikMark(size: 48, semanticLabel: 'Vaelik'),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Vaelik'), findsOneWidget);
  });
}
