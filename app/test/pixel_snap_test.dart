// The grid starts on a whole pixel of the screen, wherever its pane falls:
// its text looks the same in all of them.
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/terminal/frame.dart';
import 'package:openward/terminal/palette.dart';
import 'package:openward/terminal/pixel_snap.dart';
import 'package:openward/terminal/renderer.dart';

void main() {
  Widget at(Offset origin, Widget child) => Directionality(
    textDirection: TextDirection.ltr,
    child: Padding(
      padding: EdgeInsets.only(left: origin.dx, top: origin.dy),
      child: Align(alignment: Alignment.topLeft, child: child),
    ),
  );

  testWidgets('to the nearest pixel, and the pointer goes with it', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    const key = ValueKey('child');
    Offset? pressed;
    for (final dpr in [1.0, 1.25, 1.5, 2.0, 3.0]) {
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = const Size(400, 300) * dpr;
      for (final origin in const [
        Offset.zero,
        Offset(10.3, 7.7),
        Offset(0.4, 100.6),
        Offset(33.333, 12.5),
      ]) {
        await tester.pumpWidget(
          at(
            origin,
            PixelSnap(
              devicePixelRatio: dpr,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => pressed = e.localPosition,
                child: const SizedBox(key: key, width: 100, height: 50),
              ),
            ),
          ),
        );
        final shown = tester.getTopLeft(find.byKey(key));
        final why = '$origin at $dpr: $shown';
        final pixel = shown * dpr;
        expect(pixel.dx, closeTo(pixel.dx.roundToDouble(), 1e-6), reason: why);
        expect(pixel.dy, closeTo(pixel.dy.roundToDouble(), 1e-6), reason: why);
        expect(
          (shown - origin).dx.abs() * dpr,
          lessThanOrEqualTo(0.5 + 1e-6),
          reason: why,
        );
        expect(
          (shown - origin).dy.abs() * dpr,
          lessThanOrEqualTo(0.5 + 1e-6),
          reason: why,
        );
        await tester.tapAt(shown + const Offset(20, 10));
        expect(pressed!.dx, closeTo(20, 1e-6), reason: why);
        expect(pressed!.dy, closeTo(10, 1e-6), reason: why);
      }
    }
  });

  testWidgets('scaled, on its way somewhere, it is left where it is', (
    tester,
  ) async {
    const key = ValueKey('child');
    await tester.pumpWidget(
      at(
        const Offset(10.3, 7.7),
        Transform.scale(
          scale: 0.9,
          alignment: Alignment.topLeft,
          child: const PixelSnap(
            devicePixelRatio: 1,
            child: SizedBox(key: key, width: 100, height: 50),
          ),
        ),
      ),
    );
    expect(
      tester.getTopLeft(find.byKey(key)),
      offsetMoreOrLessEquals(const Offset(10.3, 7.7)),
    );
  });

  testWidgets('the same text, the same pixels, at any origin', (tester) async {
    addTearDown(tester.view.reset);
    const dpr = 1.5;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(400, 300) * dpr;
    final r = TerminalRenderer(
      metrics: CellMetrics.measure(devicePixelRatio: dpr),
      palette: TermPalette.grafito,
      devicePixelRatio: dpr,
    );
    addTearDown(r.dispose);
    r.apply(
      const TermFrame(
        full: true,
        cols: 12,
        rows: 2,
        cursor: TermCursor(
          row: 1,
          col: 3,
          shape: CursorShape.block,
          visible: true,
        ),
        displayOffset: 0,
        lines: [
          RowUpdate(0, [
            Span(col: 0, width: 5, fg: 0, bg: 0, attrs: 0, text: r'ana $'),
            Span(col: 6, width: 2, fg: 0, bg: 0, attrs: 0, text: '█▌'),
          ]),
        ],
      ),
    );

    Future<Uint8List> pixels(Offset origin, {required bool snap}) async {
      const boundary = ValueKey('boundary');
      final grid = TerminalGrid(renderer: r, cols: 12, rows: 2);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ColoredBox(
            color: const Color(0xFF000000),
            child: at(
              origin,
              snap ? PixelSnap(devicePixelRatio: dpr, child: grid) : grid,
            ),
          ),
        ),
      );
      final box = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundary),
      );
      return (await tester.runAsync(() async {
        final image = await box.toImage(pixelRatio: dpr);
        final data = await image.toByteData();
        image.dispose();
        return data!.buffer.asUint8List();
      }))!;
    }

    // 15.45 and 7.95 device pixels go to 15 and 8.
    const whole = Offset(10, 8 / dpr), between = Offset(10.3, 5.3);
    final sharp = await pixels(whole, snap: true);
    Future<bool> same(Offset origin, {required bool snap}) async =>
        listEquals(await pixels(origin, snap: snap), sharp);
    expect(await same(whole, snap: false), isTrue, reason: 'nothing to move');
    expect(await same(between, snap: true), isTrue);
    // Without it they do differ: this test would see it.
    expect(await same(between, snap: false), isFalse);
  });
}
