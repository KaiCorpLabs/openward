// Vaelik's mark: a V whose arms are a wolf's ears, and a prompt. The paths
// of assets/brand/vaelik/svg/simbolo-*.svg, on their 1024-unit canvas.

import 'package:flutter/material.dart';

import 'svg_path.dart';
import 'tokens.dart';

/// The mark in the theme's colors: the V as its text and the prompt as its
/// accent, which in Grafito is the brand's turquoise. Drawn from the vector
/// paths, so it is sharp at any size.
class VaelikMark extends StatelessWidget {
  const VaelikMark({super.key, this.size = 24, this.semanticLabel});

  /// The side of the square it is drawn in, clear space included.
  final double size;

  /// Only where the mark stands for the app on its own; beside the name it
  /// is decoration.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final mark = CustomPaint(
      size: Size.square(size),
      painter: VaelikMarkPainter(
        c.text,
        c.accent,
        size <= 48 ? MarkDrawing.small : MarkDrawing.normal,
      ),
    );
    return semanticLabel == null
        ? ExcludeSemantics(child: mark)
        : Semantics(label: semanticLabel, image: true, child: mark);
  }
}

/// The brand's two drawings of the mark.
enum MarkDrawing {
  normal(
    'M236 150L212 470L150 520L268 600L512 874L756 600L874 520L812 470'
        'L788 150L624 330L636 500L512 716L388 500L400 330Z',
    'M455.34 329.936L580.42 430L455.34 530.064L455.34 458.349L490.776 430'
        'L455.34 401.651Z',
    Rect.fromLTRB(100, 100, 924, 924),
  ),

  /// For up to 48 px: wider strokes and a bigger prompt.
  small(
    'M224 160L176 560L512 888L848 560L800 160L640 336L640 512L512 704'
        'L384 512L384 336Z',
    'M440 304L512 304L600 416L512 528L440 528L520 416Z',
    Rect.fromLTRB(98, 110, 926, 938),
  );

  const MarkDrawing(this.v, this.prompt, this.box);

  final String v;
  final String prompt;

  /// The silhouette in the middle, with some 50 units of clear space.
  final Rect box;
}

class VaelikMarkPainter extends CustomPainter {
  const VaelikMarkPainter(this.ink, this.accent, this.drawing);

  /// The V's color.
  final Color ink;

  /// The prompt's.
  final Color accent;
  final MarkDrawing drawing;

  static final _paths = {
    for (final d in MarkDrawing.values)
      d: (parseSvgPath(d.v), parseSvgPath(d.prompt)),
  };

  @override
  void paint(Canvas canvas, Size size) {
    final (v, prompt) = _paths[drawing]!;
    canvas
      ..scale(size.width / drawing.box.width)
      ..translate(-drawing.box.left, -drawing.box.top)
      ..drawPath(v, Paint()..color = ink)
      ..drawPath(prompt, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(VaelikMarkPainter old) =>
      old.ink != ink || old.accent != accent || old.drawing != drawing;
}
