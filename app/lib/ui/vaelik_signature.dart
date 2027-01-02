import 'package:flutter/material.dart';

import 'svg_path.dart';
import 'tokens.dart';
import 'vaelik_mark.dart';

/// Horizontal lockup from assets/brand/vaelik/svg/vaelik-horizontal-oscuro.svg.
/// Scale the original outlines as a unit. The prompt uses the same theme
/// color as the standalone mark.
class VaelikSignature extends StatelessWidget {
  const VaelikSignature({super.key, this.width = 124});

  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return Semantics(
      label: 'Vaelik',
      image: true,
      child: SizedBox(
        width: MediaQuery.textScalerOf(context).scale(width),
        child: AspectRatio(
          aspectRatio: 3800 / 912,
          child: CustomPaint(painter: _Signature(c.text, c.accent)),
        ),
      ),
    );
  }
}

class _Signature extends CustomPainter {
  const _Signature(this.ink, this.accent);

  final Color ink;
  final Color accent;
  static final _v = parseSvgPath(MarkDrawing.normal.v);
  static final _prompt = parseSvgPath(MarkDrawing.normal.prompt);
  static final _name = Path()
    ..addPath(
      parseSvgPath(
        'M292.7 0.0L28.0 -720.0L164.0 -720.0L381.3 -92.0L358.7 -92.0L576.'
        '3 -720.0L705.3 -720.0L440.7 0.0Z',
      ),
      const Offset(-28, 0),
    )
    ..addPath(
      parseSvgPath(
        'M385.0 0.0Q379.7 -20.3 377.5 -44.3Q375.3 -68.3 375.3 -101.7L371.'
        '0 -101.7L371.0 -343.7Q371.0 -383.7 348.5 -404.5Q326.0 -425.3 279'
        '.7 -425.3Q235.0 -425.3 208.5 -408.8Q182.0 -392.3 176.0 -361.3L55'
        '.0 -361.3Q63.3 -432.0 123.0 -476.0Q182.7 -520.0 284.0 -520.0Q389'
        '.0 -520.0 443.0 -472.3Q497.0 -424.7 497.0 -333.3L497.0 -101.7Q49'
        '7.0 -77.7 500.3 -52.8Q503.7 -28.0 510.7 0.0ZM208.0 10.0Q131.0 10'
        '.0 85.5 -28.5Q40.0 -67.0 40.0 -132.0Q40.0 -201.7 91.0 -243.0Q142'
        '.0 -284.3 235.3 -298.0L394.0 -322.0L394.0 -242.0L256.0 -220.7Q21'
        '0.7 -213.7 188.3 -196.0Q166.0 -178.3 166.0 -146.3Q166.0 -116.7 1'
        '86.8 -101.3Q207.7 -86.0 245.0 -86.0Q298.7 -86.0 334.8 -113.2Q371'
        '.0 -140.3 371.0 -179.3L384.7 -102.3Q364.7 -47.3 319.2 -18.7Q273.'
        '7 10.0 208.0 10.0Z',
      ),
      const Offset(645, 0),
    )
    ..addPath(
      parseSvgPath(
        'M296.3 10.0Q215.3 10.0 154.7 -23.8Q94.0 -57.7 60.3 -117.7Q26.7 -'
        '177.7 26.7 -255.7Q26.7 -334.3 60.2 -393.8Q93.7 -453.3 154.0 -486'
        '.7Q214.3 -520.0 293.7 -520.0Q370.0 -520.0 426.2 -488.3Q482.3 -45'
        '6.7 513.2 -400.0Q544.0 -343.3 544.0 -266.7Q544.0 -252.7 543.2 -2'
        '40.7Q542.3 -228.7 540.3 -217.0L105.3 -217.0L105.3 -305.3L443.3 -'
        '305.3L417.3 -281.0Q417.3 -353.0 384.2 -389.2Q351.0 -425.3 292.3 '
        '-425.3Q227.7 -425.3 190.5 -381.2Q153.3 -337.0 153.3 -254.0Q153.3'
        ' -171.7 190.5 -128.2Q227.7 -84.7 297.0 -84.7Q337.3 -84.7 367.0 -'
        '99.8Q396.7 -115.0 411.0 -146.3L530.3 -146.3Q505.3 -73.7 445.5 -3'
        '1.8Q385.7 10.0 296.3 10.0Z',
      ),
      const Offset(1193, 0),
    )
    ..addPath(parseSvgPath('M1822 0V-770L1948 -697.4V0Z'), const Offset(0, 0))
    ..addPath(
      parseSvgPath('M2024 0V-510H2150V0ZM2024 -598V-724H2150V-598Z'),
      const Offset(0, 0),
    )
    ..addPath(parseSvgPath('M2226 0V-697.4L2352 -770V0Z'), const Offset(0, 0))
    ..addPath(
      parseSvgPath(
        'M395.7 0.0L164.0 -265.0L389.0 -510.0L541.0 -510.0L281.3 -242.0L2'
        '87.7 -289.0L551.0 0.0Z',
      ),
      const Offset(2159.3, 0),
    );

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ink;
    canvas
      ..save()
      ..scale(size.width / 3800)
      ..save()
      ..scale(1.24309)
      ..translate(-150, -150)
      ..drawPath(_v, paint)
      ..drawPath(_prompt, Paint()..color = accent)
      ..restore()
      ..translate(1090, 836)
      ..drawPath(_name, paint)
      ..restore();
  }

  @override
  bool shouldRepaint(_Signature old) => old.ink != ink || old.accent != accent;
}
