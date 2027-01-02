// The brand's wolf, for three moments only: no hosts yet, connecting and the
// vault locked. Never beside a terminal in use nor with a security warning,
// and never in place of the mark. The paths and colors are those of
// assets/brand/vaelik/svg/lobo-*.svg, all of straight lines.

import 'package:flutter/material.dart';

import 'svg_path.dart';
import 'tokens.dart';
import 'vigia.dart';
import 'vigia_art.dart';

enum WolfPose { calm, connecting, locked }

/// It says nothing that the words under it do not: screen readers skip it.
class Wolf extends StatelessWidget {
  const Wolf(this.pose, {super.key, this.height = 132});

  final WolfPose pose;
  final double height;

  @override
  Widget build(BuildContext context) => Vigia.of(context)
      ? VigiaPortrait(
          pose: switch (pose) {
            WolfPose.calm => VigiaPose.watch,
            WolfPose.connecting => VigiaPose.connecting,
            WolfPose.locked => VigiaPose.asleep,
          },
          height: height,
        )
      : ExcludeSemantics(
          child: RepaintBoundary(
            child: pose == WolfPose.connecting
                ? _Connecting(_size)
                : CustomPaint(size: _size, painter: WolfPainter(pose)),
          ),
        );

  Size get _size =>
      Size(height * WolfPainter.box.width / WolfPainter.box.height, height);
}

/// Its prompt opens into its two eyes and back, slowly; it stays a prompt
/// when motion is reduced.
class _Connecting extends StatefulWidget {
  const _Connecting(this.size);

  final Size size;

  @override
  State<_Connecting> createState() => _ConnectingState();
}

class _ConnectingState extends State<_Connecting>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: OwMotion.breath,
  );

  static const _ease = Cubic(0.4, 0, 0.2, 1);
  late final Animation<double> _open = TweenSequence([
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 30),
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: _ease)),
      weight: 12,
    ),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 40),
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: _ease)),
      weight: 12,
    ),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 6),
  ]).animate(_t);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _t
        ..stop()
        ..value = 0;
    } else if (!_t.isAnimating) {
      _t.repeat();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: widget.size,
    painter: WolfPainter(WolfPose.connecting, open: _open),
  );
}

class WolfPainter extends CustomPainter {
  WolfPainter(this.pose, {this.open}) : super(repaint: open);

  final WolfPose pose;

  /// How far its prompt is open into its eyes, from 0 to 1.
  final Animation<double>? open;

  static const box = Rect.fromLTWH(10, 140, 1004, 1020);

  /// The prompt's turquoise, in every theme: what is behind it is the wolf's
  /// own forehead, always dark.
  static const prompt = Color(0xFF3CC8B0);

  /// What each pose is made of, from back to front.
  static const shapes = {
    WolfPose.calm: [
      ..._mantle,
      (
        'M176 214L212 470L150 520L268 600L512 874L512 716L388 500L400 330Z',
        Color(0xFFC9D2D4),
      ),
      (
        'M848 214L812 470L874 520L756 600L512 874L512 716L636 500L624 330Z',
        Color(0xFFA9B6BA),
      ),
      ..._forehead,
      ('M222 300L250 436L352 424L350 350Z', Color(0xFF5F6E78)),
      ('M802 300L774 436L672 424L674 350Z', Color(0xFF5F6E78)),
      ..._nose,
      ('M422 494L468 494L468 546L422 546Z', Color(0xFFF3F0EA)),
      ('M602 494L556 494L556 546L602 546Z', Color(0xFFF3F0EA)),
    ],
    WolfPose.connecting: [
      ..._mantle,
      (_furLeft, Color(0xFFC9D2D4)),
      (_furRight, Color(0xFFA9B6BA)),
      ..._forehead,
      (_earLeft, Color(0xFF5F6E78)),
      (_earRight, Color(0xFF5F6E78)),
      ..._nose,
    ],
    WolfPose.locked: [
      (_mantleLeft, Color(0xFF2A333D)),
      (_mantleRight, Color(0xFF1C232B)),
      (_furLeft, Color(0xFF7C8B94)),
      (_furRight, Color(0xFF66757E)),
      (_foreheadLeft, Color(0xFF2A333D)),
      (_foreheadRight, Color(0xFF1C232B)),
      (_earLeft, Color(0xFF46535C)),
      (_earRight, Color(0xFF46535C)),
      ..._nose,
      ('M416 516L478 516L478 534L416 534Z', Color(0xFF98A7B0)),
      ('M608 516L546 516L546 534L608 534Z', Color(0xFF98A7B0)),
    ],
  };

  static const _mantleLeft =
      'M300 560L232 640L116 838L196 826L60 1030L150 1014L116 1160L512 1160'
      'L512 860Z';
  static const _mantleRight =
      'M724 560L792 640L908 838L828 826L964 1030L874 1014L908 1160L512 1160'
      'L512 860Z';
  static const _mantle = [
    (_mantleLeft, Color(0xFF3C4753)),
    (_mantleRight, Color(0xFF2A333D)),
  ];
  static const _furLeft =
      'M236 150L212 470L150 520L268 600L512 874L512 716L388 500L400 330Z';
  static const _furRight =
      'M788 150L812 470L874 520L756 600L512 874L512 716L636 500L624 330Z';
  static const _foreheadLeft = 'M400 330L512 374L512 720L388 500Z';
  static const _foreheadRight = 'M624 330L512 374L512 720L636 500Z';
  static const _forehead = [
    (_foreheadLeft, Color(0xFF3C4753)),
    (_foreheadRight, Color(0xFF2F3943)),
  ];
  static const _earLeft = 'M268 262L256 430L352 420L358 340Z';
  static const _earRight = 'M756 262L768 430L672 420L666 340Z';
  static const _nose = [
    ('M468 782L512 782L512 838Z', Color(0xFF12161B)),
    ('M556 782L512 782L512 838Z', Color(0xFF12161B)),
  ];

  /// The prompt's halves, and the eye that each opens into.
  static const halves = [
    (
      [
        Offset(464.97, 389.088),
        Offset(571.11, 474),
        Offset(494.273, 474),
        Offset(464.97, 450.558),
      ],
      [Offset(422, 434), Offset(468, 471), Offset(468, 546), Offset(422, 546)],
    ),
    (
      [
        Offset(571.11, 474),
        Offset(494.273, 474),
        Offset(464.97, 497.442),
        Offset(464.97, 558.912),
      ],
      [Offset(602, 434), Offset(556, 471), Offset(556, 546), Offset(602, 546)],
    ),
  ];

  static final _paths = {
    for (final MapEntry(key: pose, value: shapes) in shapes.entries)
      pose: [for (final (d, color) in shapes) (parseSvgPath(d), color)],
  };

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / box.width)
      ..translate(-box.left, -box.top);
    final fill = Paint();
    // Each shape overlaps a little the ones beside it: no seam shows.
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    void draw(Path path, Color color) => canvas
      ..drawPath(path, fill..color = color)
      ..drawPath(path, edge..color = color);

    for (final (path, color) in _paths[pose]!) {
      draw(path, color);
    }
    if (pose != WolfPose.connecting) return;
    final t = open?.value ?? 0;
    for (final (closed, eye) in halves) {
      draw(
        Path()..addPolygon([
          for (var i = 0; i < closed.length; i++)
            Offset.lerp(closed[i], eye[i], t)!,
        ], true),
        prompt,
      );
    }
  }

  @override
  bool shouldRepaint(WolfPainter old) => old.pose != pose || old.open != open;
}
