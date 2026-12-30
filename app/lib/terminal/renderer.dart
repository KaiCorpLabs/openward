import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'frame.dart';
import 'glyph_atlas.dart';
import 'highlight.dart';
import 'metrics.dart';
import 'palette.dart';

export 'metrics.dart' show CellMetrics;

/// Turns damage frames into one cached [ui.Picture] per visible row, so a
/// frame only re-records the rows that changed. Glyphs come from an atlas
/// and each row is one `drawRawAtlas`; paragraphs only for emoji and text
/// the atlas cannot place (spike S1.4, docs/spikes/S1-terminal-resultados.md),
/// each in its own cell.
class TerminalRenderer extends ChangeNotifier {
  TerminalRenderer({
    required this.metrics,
    required this._palette,
    required this.devicePixelRatio,
    this.minimumContrast = 1,
  }) : _atlas = GlyphAtlas(
         metrics: metrics,
         devicePixelRatio: devicePixelRatio,
       );

  final CellMetrics metrics;
  final double devicePixelRatio;

  TermPalette get palette => _palette;
  TermPalette _palette;

  /// Paints with other colors from now on. The glyphs are white and stay
  /// (`GlyphAtlas`); the rows are recorded again, from the spans they have,
  /// only if one of their colors is another: not for the cursor's.
  void setPalette(TermPalette value) {
    final old = _palette;
    if (identical(value, old)) return;
    _palette = value;
    if (value.foreground != old.foreground ||
        value.background != old.background ||
        !listEquals(value.ansi16, old.ansi16)) {
      _contrasted.clear();
      for (final (i, spans) in _spans.indexed) {
        if (spans == null) continue;
        _rows[i]?.dispose();
        _rows[i] = _record(spans);
      }
    }
    notifyListeners();
  }

  /// Text is made to reach this contrast on its background; 1 is off.
  final double minimumContrast;
  final Map<(int, int), Color> _contrasted = {};
  static const _maxContrasted = 4096;
  final GlyphAtlas? _atlas;

  int cols = 0;
  int rows = 0;
  int displayOffset = 0;
  TermCursor? cursor;

  /// Selected columns per visible row (both inclusive), painted over the
  /// text.
  List<({int row, int start, int end})> selection = const [];

  /// The find bar's matches on screen; the selected one stands out.
  List<({int row, int start, int end, bool selected})> search = const [];

  /// The link under the pointer, underlined while it can be opened.
  ({int row, int start, int end})? link;

  /// Words and addresses in color, as rows are painted; none in the
  /// alternate screen, where programs draw their own.
  Highlighter? highlighter;

  /// A suggestion for the rest of the command line, dimmed from the
  /// cursor on (it does not wrap).
  ({int row, int col, String text})? ghost;

  void setGhost(({int row, int col, String text})? value) {
    if (value == ghost) return;
    ghost = value;
    notifyListeners();
  }

  /// Off during the dark half of a blink. Told apart from the rest: only
  /// the cursor is painted again, not the rows under it.
  final cursorLit = ValueNotifier<bool>(true);
  bool get cursorOn => cursorLit.value;

  /// Whether the terminal has the keyboard: without it, a block cursor is
  /// hollow.
  bool focused = true;
  List<ui.Picture?> _rows = [];

  /// Each visible row's spans and its text, for the cursor and for screen
  /// readers: only the rows a frame repaints are made again.
  List<List<Span>?> _spans = [];
  List<String> _text = [];

  /// Goes up when a row's text changes.
  int textVersion = 0;

  /// Told when what a screen reader hears changes: a row's text, the
  /// cursor's row, the keyboard coming or going. Not with every repaint.
  final screen = ValueNotifier<int>(0);
  (int, int?, bool) _heard = (0, null, true);

  void _tellScreen() {
    final now = (
      textVersion,
      displayOffset == 0 && (cursor?.visible ?? false) ? cursor?.row : null,
      focused,
    );
    if (now == _heard) return;
    _heard = now;
    screen.value++;
  }

  final Paint _paint = Paint();
  final Paint _atlasPaint = Paint()..filterQuality = FilterQuality.low;

  /// Paragraphs drawn instead of glyphs of the atlas (emoji, odd clusters).
  int paragraphFallbacks = 0;
  int get atlasGlyphs => _atlas?.glyphCount ?? 0;

  /// Rows recorded and rows put on the screen, and times that they were all
  /// made again for a screen reader: what the tests count.
  @visibleForTesting
  int rowsRecorded = 0;
  @visibleForTesting
  int rowsDrawn = 0;
  @visibleForTesting
  int semanticsBuilt = 0;

  /// Spans split into their cells, and strings made to look their glyphs up.
  @visibleForTesting
  static int splits = 0;
  @visibleForTesting
  int get atlasKeysMade => _atlas?.keysMade ?? 0;
  int get atlasHeightPx => _atlas?.heightPx ?? 0;

  // Reused buffers for drawRawAtlas.
  final _transforms = <double>[];
  final _rects = <double>[];
  final _colors = <int>[];

  void setSelection(List<({int row, int start, int end})> rows) {
    if (rows.isEmpty && selection.isEmpty) return;
    selection = rows;
    notifyListeners();
  }

  void setSearch(List<({int row, int start, int end, bool selected})> hits) {
    if (hits.isEmpty && search.isEmpty) return;
    search = hits;
    notifyListeners();
  }

  void setLink(({int row, int start, int end})? value) {
    if (value == link) return;
    link = value;
    notifyListeners();
  }

  void setCursorOn(bool on) => cursorLit.value = on;

  void setFocused(bool value) {
    if (value == focused) return;
    focused = value;
    notifyListeners();
    _tellScreen();
  }

  /// A visible row's text, as a screen reader says it.
  String rowText(int row) => row < _text.length ? _text[row] : '';

  /// `fg`, or the nearest color that reads on `bg` (minimum contrast).
  /// Programs that paint in 24-bit color (lolcat, image previews) bring
  /// new pairs all the time: past a few thousand the cache starts over.
  Color _readable(Color fg, Color bg) {
    if (minimumContrast <= 1) return fg;
    if (_contrasted.length >= _maxContrasted) _contrasted.clear();
    return _contrasted.putIfAbsent((
      fg.toARGB32(),
      bg.toARGB32(),
    ), () => TermPalette.ensureContrast(fg, bg, minimumContrast));
  }

  /// Applies a frame and returns how long recording took, in microseconds.
  int apply(TermFrame frame) {
    final sw = Stopwatch()..start();
    if (frame.cols != cols || frame.rows != rows) {
      _disposeRows();
      cols = frame.cols;
      rows = frame.rows;
      _rows = List<ui.Picture?>.filled(rows, null);
      _spans = List<List<Span>?>.filled(rows, null);
      _text = List<String>.filled(rows, '');
      textVersion++;
    } else if (frame.full) {
      _disposeRows();
      _spans.fillRange(0, _spans.length, null);
      _text.fillRange(0, _text.length, '');
      textVersion++;
    }
    final atlas = _atlas;
    if (atlas != null) {
      // Reserve every glyph first so the atlas is rasterized once per frame.
      for (final line in frame.lines) {
        for (final s in line.spans) {
          if (s.attrs & Attr.hidden != 0) continue;
          final cells = _cells(s);
          if (cells == null) continue;
          final style = _atlasStyle(s);
          for (final text in cells.clusters) {
            if (_mayHaveColor(text)) continue;
            atlas.ensure(text, style, cells.each);
          }
        }
      }
      atlas.flush();
    }
    final hl = highlighter;
    for (final line in frame.lines) {
      if (line.index >= rows) continue;
      final spans = hl == null ? line.spans : hl.apply(line.spans);
      _rows[line.index]?.dispose();
      _rows[line.index] = spans.isEmpty ? null : _record(spans);
      _spans[line.index] = spans.isEmpty ? null : spans;
      final text = _lineText(line.spans);
      if (text != _text[line.index]) {
        _text[line.index] = text;
        textVersion++;
      }
    }
    cursor = frame.cursor;
    displayOffset = frame.displayOffset;
    notifyListeners();
    _tellScreen();
    return sw.elapsedMicroseconds;
  }

  ui.Picture _record(List<Span> spans) {
    rowsRecorded++;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final cw = metrics.width;
    final ch = metrics.height;
    final atlas = _atlas;
    final image = atlas?.image;
    _transforms.clear();
    _rects.clear();
    _colors.clear();
    final scale = 1 / devicePixelRatio;
    for (var at = 0; at < spans.length; at++) {
      final s = spans[at];
      var fg = palette.resolve(s.fg, foreground: true);
      var bg = palette.resolve(s.bg, foreground: false);
      if (s.attrs & Attr.inverse != 0) {
        final t = fg;
        fg = bg;
        bg = t;
      }
      if (bg != palette.background) {
        canvas.drawRect(
          Rect.fromLTWH(s.col * cw, 0, s.width * cw, ch),
          _paint..color = bg,
        );
      }
      if (s.attrs & Attr.hidden != 0) continue;
      fg = _readable(fg, bg);
      if (s.attrs & Attr.dim != 0) fg = fg.withValues(alpha: 0.6);

      final cells = _cells(s);
      if (cells == null) {
        // Its text does not say what goes in each cell: all of it, from the
        // first one.
        _drawAlone(canvas, s.text, s.attrs, fg, Offset(s.col * cw, 0));
      } else {
        final style = _atlasStyle(s);
        final argb = fg.toARGB32();
        var x = s.col * cw;
        for (var i = 0; i < cells.clusters.length; i++) {
          final text = cells.clusters[i];
          final slot = image == null || _mayHaveColor(text)
              ? null
              : atlas!.slot(text, style, cells.each);
          if (slot == null) {
            // On its own, so that a glyph of another font, wider than its
            // cell, moves nothing after it.
            final free = _nextIsFree(spans, at, cells.clusters, i);
            _drawAlone(
              canvas,
              text,
              s.attrs,
              fg,
              Offset(x, 0),
              room: (cells.each + (free ? 1 : 0)) * cw,
            );
          } else {
            _transforms.addAll([scale, 0, x, 0]);
            _rects.addAll([slot.left, slot.top, slot.right, slot.bottom]);
            _colors.add(argb);
          }
          x += cells.each * cw;
        }
      }
      _drawLines(canvas, s, fg);
    }
    if (_transforms.isNotEmpty) {
      canvas.drawRawAtlas(
        image!,
        Float32List.fromList(_transforms),
        Float32List.fromList(_rects),
        Int32List.fromList(_colors),
        BlendMode.modulate,
        null,
        _atlasPaint,
      );
    }
    return recorder.endRecording();
  }

  void _drawAlone(
    Canvas canvas,
    String text,
    int attrs,
    Color fg,
    Offset at, {
    double room = double.infinity,
  }) {
    paragraphFallbacks++;
    metrics.draw(
      canvas,
      text,
      at,
      color: fg,
      bold: attrs & Attr.bold != 0,
      italic: attrs & Attr.italic != 0,
      room: room,
    );
  }

  /// Whether nothing is after the character `i` of the span `at`: one drawn
  /// on its own may lean over there.
  bool _nextIsFree(List<Span> spans, int at, List<String> clusters, int i) {
    if (i + 1 < clusters.length) return clusters[i + 1] == ' ';
    final end = spans[at].col + spans[at].width;
    return end < cols && (at + 1 == spans.length || spans[at + 1].col > end);
  }

  /// The lines under and through a span's text, as thick as whole device
  /// pixels allow and on them, so they are never blurred.
  void _drawLines(Canvas canvas, Span s, Color fg) {
    if (s.attrs & (Attr.anyUnderline | Attr.strikeout) == 0) return;
    final dpr = devicePixelRatio;
    final line = math.max(1, dpr.floor()) / dpr;
    final left = s.col * cw;
    final right = left + s.width * cw;
    final bottom = metrics.height;
    final paint = _paint..color = fg;
    void across(double top) =>
        canvas.drawRect(Rect.fromLTRB(left, top, right, top + line), paint);

    if (s.attrs & Attr.strikeout != 0) {
      across((bottom / 2 * dpr).round() / dpr);
    }
    if (s.attrs & Attr.doubleUnderline != 0) {
      across(bottom - line * 3);
      across(bottom - line);
    } else if (s.attrs & Attr.undercurl != 0) {
      // A wave per cell, which goes on in the next one.
      final middle = bottom - line * 2.5;
      final wave = Path()..moveTo(left, middle);
      for (var x = left; x < right - cw / 2; x += cw) {
        wave
          ..quadraticBezierTo(x + cw / 4, middle - line * 2, x + cw / 2, middle)
          ..quadraticBezierTo(
            x + cw * 3 / 4,
            middle + line * 2,
            x + cw,
            middle,
          );
      }
      canvas.drawPath(
        wave,
        Paint()
          ..color = fg
          ..style = PaintingStyle.stroke
          ..strokeWidth = line,
      );
    } else if (s.attrs & (Attr.dottedUnderline | Attr.dashedUnderline) != 0) {
      // Dots from the row's start, dashes from each cell's: whatever the
      // text is split into, they keep their step.
      final dots = s.attrs & Attr.dottedUnderline != 0;
      final step = dots ? line * 3 : cw;
      final mark = dots ? line : (cw / 2 * dpr).round() / dpr;
      final marks = Path();
      for (var i = (left / step - 0.001).ceil(); i * step < right - 0.01; i++) {
        marks.addRect(
          Rect.fromLTWH(
            i * step,
            bottom - line * 2,
            math.min(mark, right - i * step),
            line,
          ),
        );
      }
      canvas.drawPath(marks, paint);
    } else if (s.attrs & Attr.underline != 0) {
      across(bottom - line * 2);
    }
  }

  double get cw => metrics.width;

  static int _atlasStyle(Span s) =>
      (s.attrs & Attr.bold != 0 ? GlyphAtlas.bold : 0) |
      (s.attrs & Attr.italic != 0 ? GlyphAtlas.italic : 0);

  /// What each of a span's cells holds, and how many of them one takes: one
  /// each, or all of them for a wide character. Null when its text cannot
  /// be told apart into them.
  static ({List<String> clusters, int each})? _cells(Span s) {
    splits++;
    var clusters = _clusters(s.text);
    // Two cells may be one character of several (a flag, a skin tone); and
    // there are marks [_isCombining] does not know (Thai, Hebrew, Hindi).
    if (s.width == 2 && clusters.length == 2 ||
        clusters.length != 1 && clusters.length != s.width) {
      clusters = s.text.characters.toList();
    }
    if (clusters.length == 1) return (clusters: clusters, each: s.width);
    return clusters.length == s.width ? (clusters: clusters, each: 1) : null;
  }

  /// Splits text into one string per cell: a base character plus any
  /// combining marks, joiners or variation selectors that follow it.
  static List<String> _clusters(String text) {
    final out = <String>[];
    final buf = StringBuffer();
    for (final rune in text.runes) {
      if (buf.isNotEmpty && !_isCombining(rune)) {
        out.add(buf.toString());
        buf.clear();
      }
      buf.writeCharCode(rune);
    }
    if (buf.isNotEmpty) out.add(buf.toString());
    return out;
  }

  static bool _isCombining(int r) =>
      (r >= 0x0300 && r <= 0x036F) ||
      (r >= 0x1AB0 && r <= 0x1AFF) ||
      (r >= 0x1DC0 && r <= 0x1DFF) ||
      (r >= 0x20D0 && r <= 0x20FF) ||
      (r >= 0xFE00 && r <= 0xFE0F) ||
      (r >= 0xFE20 && r <= 0xFE2F) ||
      r == 0x200D;

  /// Emoji below U+2600 and between U+27C0 and U+1F000, both those that are
  /// in color by themselves (⌚ ⏳ ⭐) and those some font may bring in color
  /// (▶ ⬅ ℹ).
  static const _emoji = {
    0x203C, 0x2049, 0x2122, 0x2139, 0x2194, 0x2195, 0x2196, 0x2197, 0x2198, //
    0x2199, 0x21A9, 0x21AA, 0x231A, 0x231B, 0x2328, 0x23CF, 0x23E9, 0x23EA,
    0x23EB, 0x23EC, 0x23ED, 0x23EE, 0x23EF, 0x23F0, 0x23F1, 0x23F2, 0x23F3,
    0x23F8, 0x23F9, 0x23FA, 0x24C2, 0x25AA, 0x25AB, 0x25B6, 0x25C0, 0x25FB,
    0x25FC, 0x25FD, 0x25FE, 0x2934, 0x2935, 0x2B05, 0x2B06, 0x2B07, 0x2B1B,
    0x2B1C, 0x2B50, 0x2B55, 0x3030, 0x303D, 0x3297, 0x3299,
  };

  /// Whether some glyph of `text` may be in color (emoji): those cannot be
  /// tinted from a white atlas.
  static bool _mayHaveColor(String text) {
    for (final r in text.runes) {
      if (r < 0x200D) continue;
      if (r >= 0x1F000 ||
          (r >= 0x2600 && r <= 0x27BF) ||
          r == 0xFE0F ||
          r == 0x200D ||
          // Boxes and blocks, whole screens of them, are none.
          ((r < 0x2500 || r > 0x259F) && _emoji.contains(r))) {
        return true;
      }
    }
    return false;
  }

  /// All of it on one canvas; on the screen each part is a layer of its own
  /// ([TerminalGrid]).
  void paint(Canvas canvas, Size size) {
    paintScreen(canvas, size);
    paintCursor(canvas);
  }

  /// Everything but the cursor.
  void paintScreen(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, _paint..color = palette.background);
    final ch = metrics.height;
    for (var i = 0; i < _rows.length; i++) {
      final picture = _rows[i];
      if (picture == null) continue;
      rowsDrawn++;
      canvas
        ..save()
        ..translate(0, i * ch)
        ..drawPicture(picture)
        ..restore();
    }
    if (search.isNotEmpty) {
      // Amber, readable over light and dark backgrounds alike.
      final other = Paint()..color = const Color(0x59FFC94D);
      final chosen = Paint()..color = const Color(0x99FF9F1A);
      final ring = Paint()
        ..color = const Color(0xFFFF9F1A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      for (final h in search) {
        final rect = Rect.fromLTWH(
          h.start * cw,
          h.row * ch,
          (h.end - h.start + 1) * cw,
          ch,
        );
        canvas.drawRect(rect, h.selected ? chosen : other);
        if (h.selected) canvas.drawRect(rect.deflate(0.75), ring);
      }
    }
    final l = link;
    if (l != null) {
      canvas.drawRect(
        Rect.fromLTWH(
          l.start * cw,
          (l.row + 1) * ch - 1.5,
          (l.end - l.start + 1) * cw,
          1.5,
        ),
        Paint()..color = palette.cursor,
      );
    }
    if (selection.isNotEmpty) {
      final paint = Paint()..color = palette.selection;
      for (final r in selection) {
        canvas.drawRect(
          Rect.fromLTWH(
            r.start * cw,
            r.row * ch,
            (r.end - r.start + 1) * cw,
            ch,
          ),
          paint,
        );
      }
    }
    final g = ghost;
    if (g != null && displayOffset == 0 && g.col < cols) {
      final room = cols - g.col;
      final runes = g.text.runes.toList();
      final text = String.fromCharCodes(
        runes.length > room ? runes.sublist(0, room) : runes,
      );
      final p = metrics.paragraph(
        text,
        color: palette.foreground.withValues(alpha: 0.42),
      );
      canvas.drawParagraph(p, Offset(g.col * cw, g.row * ch));
      p.dispose();
    }
  }

  /// The cursor, over everything else.
  void paintCursor(Canvas canvas) {
    final ch = metrics.height;
    final c = cursor;
    if (c != null && c.visible && cursorOn && displayOffset == 0) {
      // A wide character takes the cursor whole.
      final cell = cellAt(c.row, c.col);
      final rect = Rect.fromLTWH(
        (cell?.col ?? c.col) * cw,
        c.row * ch,
        (cell?.cells ?? 1) * cw,
        ch,
      );
      final paint = _paint..color = palette.cursor;
      switch (c.shape) {
        // Solid with its character in the background's color, as in any
        // terminal; hollow while another place has the keyboard.
        case CursorShape.block when focused:
          canvas.drawRect(rect, paint);
          if (cell != null) {
            metrics.draw(
              canvas,
              cell.text,
              rect.topLeft,
              color: palette.background,
              bold: cell.attrs & Attr.bold != 0,
              italic: cell.attrs & Attr.italic != 0,
              room: cell.room * cw,
            );
          }
        case CursorShape.block || CursorShape.hollowBlock:
          canvas.drawRect(
            rect.deflate(0.5),
            Paint()
              ..color = palette.cursor
              ..style = PaintingStyle.stroke,
          );
        case CursorShape.underline:
          canvas.drawRect(
            Rect.fromLTWH(rect.left, rect.bottom - 2, cw, 2),
            paint,
          );
        case CursorShape.beam:
          canvas.drawRect(Rect.fromLTWH(rect.left, rect.top, 2, ch), paint);
      }
    }
  }

  /// The current screen as a PNG, at [pixelRatio] times its logical size.
  Future<Uint8List?> snapshotPng({double pixelRatio = 2}) async {
    final size = Size(
      math.max(1, cols) * metrics.width,
      math.max(1, rows) * metrics.height,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (size.width * pixelRatio).ceil(),
      (size.height * pixelRatio).ceil(),
    );
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  /// The character under (`row`, `col`): where its cell starts, how many
  /// it takes and how it is drawn; null on an empty cell.
  @visibleForTesting
  /// `room` is how many cells its row lets it be drawn over.
  ({String text, int col, int cells, int room, int attrs})? cellAt(
    int row,
    int col,
  ) {
    if (row >= _spans.length) return null;
    final spans = _spans[row] ?? const <Span>[];
    for (final (at, s) in spans.indexed) {
      if (col < s.col || col >= s.col + s.width) continue;
      if (s.attrs & Attr.hidden != 0) return null;
      final cells = _cells(s);
      if (cells == null) return null;
      final i = (col - s.col) ~/ cells.each;
      final text = cells.clusters[i];
      if (text.trim().isEmpty) return null;
      final leans =
          _atlas?.slot(text, _atlasStyle(s), cells.each) == null &&
          _nextIsFree(spans, at, cells.clusters, i);
      return (
        text: text,
        col: s.col + i * cells.each,
        cells: cells.each,
        room: cells.each + (leans ? 1 : 0),
        attrs: s.attrs,
      );
    }
    return null;
  }

  /// A row's text with its gaps as spaces, without those at the end.
  static String _lineText(List<Span> spans) {
    final out = StringBuffer();
    var at = 0;
    for (final s in spans) {
      if (s.attrs & Attr.hidden != 0) continue;
      if (s.col > at) out.write(' ' * (s.col - at));
      out.write(s.text);
      at = s.col + s.width;
    }
    return out.toString().trimRight();
  }

  void _disposeRows() {
    for (var i = 0; i < _rows.length; i++) {
      _rows[i]?.dispose();
      _rows[i] = null;
    }
  }

  /// Drop all cached text, accessibility spans and recorded pictures on lock.
  void redact() {
    _disposeRows();
    _spans = [];
    _text = [];
    _rows = [];
    selection = const [];
    search = const [];
    link = null;
    ghost = null;
    cursor = null;
    cols = 0;
    rows = 0;
    textVersion++;
    _tellScreen();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposeRows();
    _atlas?.dispose();
    screen.dispose();
    cursorLit.dispose();
    super.dispose();
  }
}

/// Paints a [TerminalRenderer] at its natural size: pointer positions map
/// to cells 1:1.
class TerminalGrid extends StatefulWidget {
  const TerminalGrid({
    super.key,
    required this.renderer,
    required this.cols,
    required this.rows,
    this.cursorLabel = '',
  });

  final TerminalRenderer renderer;
  final int cols;
  final int rows;

  /// What a screen reader calls the cursor's row, a text field whose value
  /// is that line.
  final String cursorLabel;

  @override
  State<TerminalGrid> createState() => _TerminalGridState();
}

class _TerminalGridState extends State<TerminalGrid> {
  /// Between two times that a screen reader is told: each makes every row
  /// again for it, and output changes them in every frame.
  static const _every = Duration(milliseconds: 200);

  /// Running since the last time; what changes meanwhile waits for its end.
  Timer? _wait;
  bool _changed = false;

  /// The renderer's [TerminalRenderer.screen] and whether it had the
  /// keyboard, as last told.
  late int _heard;
  late bool _focused;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(TerminalGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.renderer == widget.renderer) return;
    oldWidget.renderer.screen.removeListener(_onScreen);
    _follow();
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.renderer.screen.removeListener(_onScreen);
    super.dispose();
  }

  void _follow() {
    _wait?.cancel();
    _wait = null;
    _hear();
    widget.renderer.screen.addListener(_onScreen);
  }

  void _hear() {
    _changed = false;
    _heard = widget.renderer.screen.value;
    _focused = widget.renderer.focused;
  }

  void _onScreen() {
    final r = widget.renderer;
    // The keyboard coming or going does not wait, nor does the screen going
    // away with the vault's lock.
    if (_wait != null && r.focused == _focused && r.rows > 0) {
      _changed = true;
      return;
    }
    _tell();
  }

  void _tell() {
    setState(_hear);
    _wait?.cancel();
    _wait = Timer(_every, () {
      _wait = null;
      if (_changed) _tell();
    });
  }

  @override
  Widget build(BuildContext context) {
    final renderer = widget.renderer;
    final m = renderer.metrics;
    return SizedBox(
      width: math.max(1, widget.cols) * m.width,
      height: math.max(1, widget.rows) * m.height,
      child: RepaintBoundary(
        // A new painter when what is heard changes, for its semantics; the
        // picture itself repaints with the renderer.
        child: CustomPaint(
          painter: _TerminalPainter(renderer, widget.cursorLabel, _heard),
          isComplex: true,
          willChange: true,
          // On its own, so that a blink does not repaint the rows.
          child: RepaintBoundary(
            child: CustomPaint(painter: _CursorPainter(renderer)),
          ),
        ),
      ),
    );
  }
}

class _CursorPainter extends CustomPainter {
  _CursorPainter(this.renderer)
    : super(repaint: Listenable.merge([renderer, renderer.cursorLit]));

  final TerminalRenderer renderer;

  @override
  void paint(Canvas canvas, Size size) => renderer.paintCursor(canvas);

  @override
  bool shouldRepaint(_CursorPainter oldDelegate) =>
      oldDelegate.renderer != renderer;

  /// The pointer is for the grid.
  @override
  bool hitTest(Offset position) => false;
}

class _TerminalPainter extends CustomPainter {
  _TerminalPainter(this.renderer, this.cursorLabel, this._heard)
    : super(repaint: renderer);

  final TerminalRenderer renderer;
  final String cursorLabel;

  /// The renderer's [TerminalRenderer.screen] as last told.
  final int _heard;

  @override
  void paint(Canvas canvas, Size size) => renderer.paintScreen(canvas, size);

  @override
  bool shouldRepaint(_TerminalPainter oldDelegate) =>
      oldDelegate.renderer != renderer;

  /// The screen for a screen reader, a node per row that has text (ADR-002,
  /// condition 4); the cursor's row also as a text field, so it is read
  /// as it is typed.
  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final r = renderer;
    r.semanticsBuilt++;
    final ch = r.metrics.height;
    final cursor = r.displayOffset == 0 && (r.cursor?.visible ?? false)
        ? r.cursor!.row
        : -1;
    return [
      for (var i = 0; i < r.rows; i++)
        if (i == cursor || r.rowText(i).isNotEmpty)
          CustomPainterSemantics(
            key: ValueKey(i),
            rect: Rect.fromLTWH(0, i * ch, size.width, ch),
            properties: i == cursor
                ? SemanticsProperties(
                    textField: true,
                    label: cursorLabel,
                    value: r.rowText(i),
                    focused: r.focused,
                    textDirection: TextDirection.ltr,
                  )
                : SemanticsProperties(
                    label: r.rowText(i),
                    textDirection: TextDirection.ltr,
                  ),
          ),
    ];
  };

  @override
  bool shouldRebuildSemantics(_TerminalPainter oldDelegate) =>
      oldDelegate.renderer != renderer ||
      oldDelegate._heard != _heard ||
      oldDelegate.cursorLabel != cursorLabel;
}
