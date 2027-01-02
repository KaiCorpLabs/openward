import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/core/palette.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/vigia_art.dart';

import 'measure.dart';
import 'vigia_fixtures.dart';

/// A short horizontal scan across the flat portion of the actual field, at
/// 2x. Check the most opaque part of the stroke against *both* its neighbors.
/// This catches overrides and composited fills missed by checking tokens.
Future<double> _edge(WidgetTester tester, Finder target) async {
  await tester.pumpAndSettle();
  final root = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(vigiaCanvas),
  );
  final layer = root.debugLayer! as OffsetLayer;
  final rect = tester.getRect(target);
  final strip = Rect.fromLTWH(rect.left - 4, rect.center.dy, 12, 2);
  final result = await tester.runAsync(() async {
    final image = await layer.toImage(strip, pixelRatio: 2);
    try {
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      Color at(int x) => Color.fromARGB(
        data.getUint8(x * 4 + 3),
        data.getUint8(x * 4),
        data.getUint8(x * 4 + 1),
        data.getUint8(x * 4 + 2),
      );
      final outer = at(0);
      final inner = at(image.width - 1);
      var best = 0.0;
      for (var x = 3; x < image.width - 4; x++) {
        final pixel = at(x);
        final lower = math.min(
          TermPalette.contrast(pixel, outer),
          TermPalette.contrast(pixel, inner),
        );
        best = math.max(best, lower);
      }
      return best;
    } finally {
      image.dispose();
    }
  });
  return result!;
}

// Measure the backdrop alone so the glyphs cannot contaminate the sample.
// The last digit of a port may be over a bright ridge or a compass tick.
Future<double> _backdrop(WidgetTester tester, Size size, double shadeTo) async {
  final portrait = shadeTo <= VigiaPanorama.column;
  final canvas = GlobalKey();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  await tester.pumpWidget(
    MaterialApp(
      home: RepaintBoundary(
        key: canvas,
        child: VigiaPanorama(portrait: portrait, shadeTo: shadeTo),
      ),
    ),
  );
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage(VigiaArt.fjord),
      canvas.currentContext!,
      onError: (e, stack) => fail('Backdrop unavailable: $e'),
    );
  });
  await tester.pumpAndSettle();
  final root = tester.renderObject<RenderRepaintBoundary>(find.byKey(canvas));
  final result = await tester.runAsync(() async {
    final image = await root.toImage();
    try {
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final end = (image.width * shadeTo).floor() - OwSpace.s4;
      var lowest = 21.0;
      for (var y = OwSpace.s8.toInt(); y < image.height - OwSpace.s8; y++) {
        for (var x = OwSpace.s10.toInt(); x < end; x++) {
          final i = (y * image.width + x) * 4;
          final pixel = Color.fromARGB(
            255,
            data.getUint8(i),
            data.getUint8(i + 1),
            data.getUint8(i + 2),
          );
          lowest = math.min(
            lowest,
            TermPalette.contrast(pixel, VigiaArt.cloud),
          );
        }
      }
      return lowest;
    } finally {
      image.dispose();
    }
  });
  return result!;
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });
  testWidgets('the endpoint stays legible across the mountain and compass', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final checks = <String, double>{};
    for (final (size, end) in const [
      (Size(480, 190), VigiaPanorama.column),
      (Size(526, 190), .50),
      (Size(750, 206), .53),
      (Size(978, 228), .30),
      (Size(978, 228), VigiaPanorama.column),
      (Size(1440, 264), VigiaPanorama.column),
      (Size(480, 280), 1.0),
      (Size(606, 246), 1.0),
      (Size(960, 228), 1.0),
    ]) {
      final label = 'cover ${size.width.toInt()} end=$end';
      final minimum = await _backdrop(tester, size, end);
      measured('UX-24', label, (minimum * 100).round() / 100);
      checks[label] = minimum;
    }
    expect(checks.entries.where((e) => e.value < 4.5), isEmpty);
  });

  for (final (family, light) in [
    ('grafito', false),
    ('papel', true),
    ('contraste', false),
    ('contraste', true),
  ]) {
    testWidgets('rendered field edges on $family light=$light', (tester) async {
      final ref = await vigiaDesktop(tester);
      ref
          .read(settingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              theme: light ? ThemeChoice.light : ThemeChoice.dark,
              lightTheme: light ? family : null,
              darkTheme: light ? null : family,
              motion: MotionChoice.reduce,
            ),
          );
      await tester.pumpAndSettle();
      final field = vigiaKey('quick.address');
      final box = vigiaKey('vigia.quick.frame');
      final values = <String, double>{};
      FocusManager.instance.primaryFocus?.unfocus();
      values['quick idle'] = await _edge(tester, box);
      await tester.tap(field);
      values['quick focus'] = await _edge(tester, box);
      await tester.enterText(field, 'example.com:65536');
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('quick.connect'));
      await tester.pumpAndSettle();
      expect(find.text(tester.element(field).l10n.portRange), findsOneWidget);
      values['quick error'] = await _edge(tester, box);
      final tabs = ref.read(tabsProvider.notifier);
      tabs.openPage(PageKind.hosts);
      await tester.pumpAndSettle();
      final hosts = vigiaKey('hosts.search');
      final look = tester.element(hosts).ow.id;
      await tester.tap(hosts);
      values['hosts focus'] = await _edge(tester, hosts);
      FocusManager.instance.primaryFocus?.unfocus();
      values['hosts idle'] = await _edge(tester, hosts);
      for (final e in values.entries) {
        measured('UX-24', '$look ${e.key}', (e.value * 100).round() / 100);
      }
      expect(
        values.entries.where((e) => e.value < 3),
        isEmpty,
        reason: 'The rendered outline must remain visible at rest, on focus and on error',
      );
      await finishVigia(tester, ref);
    });
  }
}
