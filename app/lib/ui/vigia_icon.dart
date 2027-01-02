import 'package:flutter/material.dart';

import 'svg_path.dart';
import 'tokens.dart';

part 'vigia_glyphs.dart';

final _outlines = <Glyph, Path>{};

/// A stroke icon is decorative unless it is the only content of a button.
/// On macOS a tooltip alone is not an accessibility label.
class VigiaIcon extends StatelessWidget {
  const VigiaIcon(
    this.glyph, {
    super.key,
    this.size = OwIcon.large,
    this.color,
    this.stroke = 1.65,
    this.filled = false,
    this.semanticLabel,
  });

  final String? semanticLabel;
  final Glyph glyph;
  final double size;
  final Color? color;
  final double stroke;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final ink =
        color ?? IconTheme.of(context).color ?? context.ow.colors.textMuted;
    final icon = CustomPaint(
      size: Size.square(size),
      painter: _GlyphPainter(glyph, ink, stroke, filled, size),
    );
    return semanticLabel == null
        ? icon
        : Semantics(label: semanticLabel, child: icon);
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.ink, this.stroke, this.filled, this.extent);

  final Glyph glyph;
  final Color ink;
  final double extent;
  final double stroke;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _outlines.putIfAbsent(glyph, () {
      // Each source SVG element has its own current point. In particular
      // a relative move starts at (0, 0), not at the last element's end.
      final path = Path();
      for (final part in glyph.outline.split('|')) {
        path.addPath(parseSvgPath(part), Offset.zero);
      }
      return path;
    });
    canvas.save();
    // A prefix or suffix may reserve a wider hit area. Keep the artwork
    // square and centre it within those constraints.
    final side = size.shortestSide.clamp(0.0, extent);
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24);
    final p = Paint()
      ..color = ink
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = stroke;
    if (filled) canvas.drawPath(path, p);
    canvas.drawPath(path, p..style = PaintingStyle.stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.ink != ink ||
      oldDelegate.extent != extent ||
      oldDelegate.stroke != stroke ||
      oldDelegate.filled != filled;
}
