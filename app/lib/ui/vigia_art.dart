import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'svg_path.dart';
import 'tokens.dart';

part 'vigia_facets.dart';

/// The drawings belong to the illustration, not the user's theme. The
/// surface under any controls on top has a separate, predictable palette.
enum VigiaPose { watch, connecting, asleep }

enum Landscape {
  summit(Rect.fromLTWH(5, 4, 758, 331)),
  beacon(Rect.fromLTWH(773, 4, 758, 331)),
  sunset(Rect.fromLTWH(5, 345, 758, 330)),
  observatory(Rect.fromLTWH(773, 345, 758, 330)),
  island(Rect.fromLTWH(5, 686, 758, 332)),
  ice(Rect.fromLTWH(773, 686, 758, 332));

  const Landscape(this.bounds);
  final Rect bounds;
}

class _Facet {
  _Facet(String d, List<Color> colors) : path = parseSvgPath(d) {
    if (colors.length == 1) {
      paint.color = colors.first;
    } else {
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: colors,
      ).createShader(path.getBounds());
    }
  }
  final Path path;
  final Paint paint = Paint();
}

class _Portrait extends CustomPainter {
  const _Portrait(this.pose);
  final VigiaPose pose;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 500, size.height / 666);
    for (final index in _portraits[pose.index]) {
      final facet = _facets[index.abs() - 1];
      if (index < 0) {
        canvas.save();
        canvas.translate(500, 0);
        canvas.scale(-1, 1);
      }
      canvas.drawPath(facet.path, facet.paint);
      if (index < 0) canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Portrait oldDelegate) => oldDelegate.pose != pose;
}

/// A brief welcome and a blink on hover. There is no ticker left running
/// while the app is idle. Locked and reduced-motion portraits remain still.
class VigiaPortrait extends StatefulWidget {
  const VigiaPortrait({
    super.key,
    this.pose = VigiaPose.watch,
    required this.height,
    this.compass = false,
    this.waiting = false,
    this.blinkOnMount = true,
  });
  final VigiaPose pose;
  final double height;
  final bool compass;
  final bool blinkOnMount;

  /// Only used during an actual, pending one-hop connection.
  final bool waiting;

  @override
  State<VigiaPortrait> createState() => _VigiaPortraitState();
}

class _VigiaPortraitState extends State<VigiaPortrait>
    with SingleTickerProviderStateMixin {
  late final _blink = AnimationController(
    vsync: this,
    duration: OwMotion.normal,
  );
  bool _animate = false;
  bool _settled = false;
  Timer? _waiting;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    _refreshBlink();
  }

  @override
  void didUpdateWidget(VigiaPortrait oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.waiting != widget.waiting || oldWidget.pose != widget.pose) {
      _refreshBlink();
    }
  }

  void _refreshBlink() {
    final canBlink = _animate && widget.pose == VigiaPose.watch;
    // Sleep between blinks. An idle socket must not drive a display ticker.
    if (!canBlink || !widget.waiting) {
      _waiting?.cancel();
      _waiting = null;
      _blink.stop();
      _blink.value = 1;
      if (canBlink && !_settled && widget.blinkOnMount) {
        _blink.forward(from: 0);
      }
    } else {
      _waiting ??= Timer.periodic(
        OwMotion.breath,
        (_) => _blink.forward(from: 0),
      );
    }
    _settled = true;
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = widget.height;
    final portrait = Size(height * 500 / 666, height);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          width: widget.compass ? height * 1.82 : portrait.width,
          height: widget.compass ? height * 1.82 : height,
          child: CustomPaint(
            painter: widget.compass ? const _Compass() : null,
            child: Center(
              child: MouseRegion(
                opaque: false,
                onEnter: (_) {
                  if (_animate &&
                      !widget.waiting &&
                      widget.pose == VigiaPose.watch &&
                      !_blink.isAnimating) {
                    _blink.forward(from: 0);
                  }
                },
                child: AnimatedBuilder(
                  animation: _blink,
                  builder: (context, _) {
                    var pose = widget.pose;
                    if (_animate &&
                        _blink.isAnimating &&
                        pose == VigiaPose.watch) {
                      if (_blink.value > .22 && _blink.value < .66) {
                        pose = VigiaPose.asleep;
                      } else if (_blink.value < .94) {
                        pose = VigiaPose.connecting;
                      }
                    }
                    return CustomPaint(
                      size: portrait,
                      painter: _Portrait(pose),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Compass extends CustomPainter {
  const _Compass();

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 200;
    final pen = Paint()
      ..color = const Color(0x45CAFCF1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .75;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(unit, unit);
    for (var i = 0; i < 96; i++) {
      final cardinal = i % 24 == 0;
      final major = i % 8 == 0;
      pen.color = cardinal ? const Color(0xBA9EE4DA) : const Color(0x50B2CBD5);
      if (cardinal) {
        canvas.drawPath(
          Path()
            ..moveTo(0, -100)
            ..lineTo(1.4, -95)
            ..lineTo(0, -90)
            ..lineTo(-1.4, -95)
            ..close(),
          pen..style = PaintingStyle.fill,
        );
        pen.style = PaintingStyle.stroke;
      } else {
        canvas.drawLine(
          Offset(0, major ? -92 : -94),
          const Offset(0, -96),
          pen,
        );
      }
      canvas.rotate(math.pi / 48);
    }
    canvas.drawCircle(Offset.zero, 95, pen..color = const Color(0x1CC5F6FC));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Compass oldDelegate) => false;
}

abstract final class VigiaArt {
  static const fjord = 'assets/vigia/fjord.webp';
  static const aurora = 'assets/vigia/aurora.webp';
  static const atlas = 'assets/vigia/places.webp';

  // Ink over the permanently dark illustration, including in paper themes.
  static const night = Color(0xFF081423);
  static const snow = Color(0xFFF3F7FA);
  static const cloud = Color(0xFFC2D1DE);
  static const mint = Color(0xFF65E4C8);
  static const pine = Color(0xFF09231F);
}

/// Crop from a single cached image. The source rectangles exclude the
/// gutters of the original atlas, including at fractional device scales.
class LandscapeImage extends StatelessWidget {
  const LandscapeImage(this.scene, {super.key});
  final Landscape scene;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, box) {
        final rect = scene.bounds;
        final scale = math.max(
          box.maxWidth / rect.width,
          box.maxHeight / rect.height,
        );
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            ColoredBox(color: context.ow.colors.sunken),
            Positioned(
              left: box.maxWidth / 2 - rect.center.dx * scale,
              top: box.maxHeight / 2 - rect.center.dy * scale,
              width: 1536 * scale,
              height: 1024 * scale,
              child: Image.asset(
                VigiaArt.atlas,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// The wide panorama and its legibility scrim are separate from the
/// controls. The portrait gives way to the text on a narrow window.
class VigiaPanorama extends StatelessWidget {
  const VigiaPanorama({
    super.key,
    this.portrait = true,
    this.pose = VigiaPose.watch,
    this.shadeTo = column,
  });
  static const column = .61;
  final bool portrait;
  final VigiaPose pose;
  final double shadeTo;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final height = box.maxHeight;
        final w = math.max(width, height * 2.05);
        final h = math.max(height, width * .23);
        final compass = math.min(height * .95, width * .35);
        final end = shadeTo.clamp(.30, portrait ? column : 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: VigiaArt.night),
            Positioned(
              width: w,
              height: h,
              left: (width - w) * .68,
              top: (height - h) * .28,
              child: Image.asset(VigiaArt.fjord, fit: BoxFit.fill),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    VigiaArt.night.withValues(alpha: .95),
                    VigiaArt.night.withValues(alpha: .77),
                    VigiaArt.night.withValues(alpha: .71),
                    if (end < 1) VigiaArt.night.withValues(alpha: .06),
                  ],
                  stops: [0, .26, end, if (end < 1) math.min(1, end + .28)],
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00041523), Color(0xA0041220)],
                  stops: [.5, 1],
                ),
              ),
            ),
            if (portrait)
              Positioned(
                left: math.max(width * column, width * .74 - compass / 2),
                top: height * .48 - compass / 2,
                child: VigiaPortrait(
                  height: compass / 1.82,
                  pose: pose,
                  compass: true,
                ),
              ),
          ],
        );
      },
    ),
  );
}

class VigiaFoothills extends StatelessWidget {
  const VigiaFoothills({super.key});

  @override
  Widget build(BuildContext context) {
    final base = context.ow.colors.window;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              VigiaArt.fjord,
              alignment: Alignment.bottomRight,
              fit: BoxFit.cover,
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .36, .78, 1],
                  colors: [
                    base,
                    base.withValues(alpha: .95),
                    base.withValues(alpha: .62),
                    base.withValues(alpha: .79),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
