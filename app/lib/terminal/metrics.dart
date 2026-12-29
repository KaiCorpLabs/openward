import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

/// Monospace cell size for a font, measured once.
final class CellMetrics {
  CellMetrics._(
    this.fontFamily,
    this.fallback,
    this.fontSize,
    this.lineHeight,
    this.width,
    this.height,
    this.paragraphStyle,
    this.letterSpacing,
  );

  /// Cells are snapped to whole device pixels, as terminals do: glyphs and
  /// box drawing then land on the pixel grid instead of being resampled.
  factory CellMetrics.measure({
    double fontSize = 13,
    double lineHeight = 1.2,
    double devicePixelRatio = 1,
    String? family,
  }) {
    // The chosen font first, then the platform's as a fallback.
    final families = [
      ?family,
      ...(Platform.isMacOS || Platform.isIOS
          ? const ['Menlo', 'Courier New']
          : Platform.isWindows
          ? const ['Consolas', 'Courier New']
          : Platform.isAndroid
          ? const ['monospace', 'Roboto Mono', 'Droid Sans Mono']
          : const ['DejaVu Sans Mono', 'Liberation Mono', 'monospace']),
    ];
    final style = ui.ParagraphStyle(
      fontFamily: families.first,
      fontSize: fontSize,
      height: lineHeight,
      strutStyle: ui.StrutStyle(
        fontFamily: families.first,
        fontFamilyFallback: families.skip(1).toList(),
        fontSize: fontSize,
        height: lineHeight,
        forceStrutHeight: true,
      ),
    );
    final builder = ui.ParagraphBuilder(style)
      ..pushStyle(
        ui.TextStyle(
          fontFamily: families.first,
          fontFamilyFallback: families.skip(1).toList(),
          fontSize: fontSize,
        ),
      )
      ..addText('W' * 64);
    final p = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    final metrics = CellMetrics._(
      families.first,
      families.skip(1).toList(),
      fontSize,
      lineHeight,
      _snap(p.maxIntrinsicWidth / 64, devicePixelRatio),
      _snap(p.height, devicePixelRatio),
      style,
      // Paragraphs keep to the snapped grid: the font's own advance is a
      // fraction of a pixel off, which adds up along a line.
      _snap(p.maxIntrinsicWidth / 64, devicePixelRatio) -
          p.maxIntrinsicWidth / 64,
    );
    p.dispose();
    return metrics;
  }

  static double _snap(double logical, double dpr) =>
      math.max(1, (logical * dpr).round()) / dpr;

  final String fontFamily;
  final List<String> fallback;
  final double fontSize;
  final double lineHeight;
  final double width;
  final double height;
  final ui.ParagraphStyle paragraphStyle;

  /// What a text needs between its characters to keep to the cells.
  final double letterSpacing;

  /// A one-line paragraph in this font, laid out and ready to draw.
  ui.Paragraph paragraph(
    String text, {
    required ui.Color color,
    bool bold = false,
    bool italic = false,
  }) {
    final builder = ui.ParagraphBuilder(paragraphStyle)
      ..pushStyle(
        ui.TextStyle(
          color: color,
          fontFamily: fontFamily,
          fontFamilyFallback: fallback,
          fontSize: fontSize,
          letterSpacing: letterSpacing,
          fontWeight: bold ? ui.FontWeight.w700 : ui.FontWeight.w400,
          fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
        ),
      )
      ..addText(text);
    return builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  /// Draws `text` at `at`, smaller if it does not fit in `room`: those of a
  /// font that stands in for this one may be wider than a cell.
  void draw(
    ui.Canvas canvas,
    String text,
    ui.Offset at, {
    required ui.Color color,
    bool bold = false,
    bool italic = false,
    double room = double.infinity,
  }) {
    final p = paragraph(text, color: color, bold: bold, italic: italic);
    final width = p.maxIntrinsicWidth;
    // Half a pixel over is the font's rounding, not a wider glyph.
    if (width <= room + 0.5) {
      canvas.drawParagraph(p, at);
    } else {
      final fit = room / width;
      canvas
        ..save()
        ..translate(at.dx, at.dy + height * (1 - fit) / 2)
        ..scale(fit)
        ..drawParagraph(p, ui.Offset.zero)
        ..restore();
    }
    p.dispose();
  }
}
