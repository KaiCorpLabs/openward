// A span's text split into its cells: once for each frame, for all that
// look at it by cells (the highlighter, the glyphs' atlas and the rows).

import 'package:flutter/widgets.dart' show StringCharacters, visibleForTesting;

import 'frame.dart';

/// A span and what each of its cells holds.
final class CellSpan {
  const CellSpan._(this.span, this.clusters, this.each);

  factory CellSpan(Span span) {
    splits++;
    // Most of what a terminal shows: nothing is made for each cell.
    final ascii = _asciiCells(span.text);
    if (ascii != null && ascii.length == span.width) {
      return CellSpan._(span, ascii, 1);
    }
    var clusters = _clusters(span.text);
    // Two cells may be one character of several (a flag, a skin tone); and
    // there are marks [_isCombining] does not know (Thai, Hebrew, Hindi).
    if (span.width == 2 && clusters.length == 2 ||
        clusters.length != 1 && clusters.length != span.width) {
      clusters = span.text.characters.toList();
    }
    if (clusters.length == 1) return CellSpan._(span, clusters, span.width);
    return CellSpan._(span, clusters.length == span.width ? clusters : null, 1);
  }

  /// Spans split so far: what the tests count.
  @visibleForTesting
  static int splits = 0;

  final Span span;

  /// One string for each cell, or a single one for all of them (a wide
  /// character). Null when the text cannot be told apart into its cells:
  /// it is drawn, and colored, as a whole.
  final List<String>? clusters;

  /// How many cells one of [clusters] takes.
  final int each;

  /// Whether a part of it can be another color.
  bool get divides => clusters != null && each == 1;

  /// All of it with the text in `fg`.
  CellSpan colored(int fg) =>
      CellSpan._(_with(span.col, span.width, fg, span.text), clusters, each);

  /// The cells from `start` to `end`, with the text in `fg`; only if it
  /// [divides].
  CellSpan part(int start, int end, int fg) {
    final cells = clusters!.sublist(start, end);
    return CellSpan._(
      _with(span.col + start, end - start, fg, cells.join()),
      cells,
      1,
    );
  }

  Span _with(int col, int width, int fg, String text) => Span(
    col: col,
    width: width,
    fg: fg,
    bg: span.bg,
    attrs: span.attrs,
    text: text,
  );

  static final _ascii = [
    for (var unit = 0; unit < 0x80; unit++) String.fromCharCode(unit),
  ];

  /// One string for each character; null if some is not ASCII.
  static List<String>? _asciiCells(String text) {
    final out = List<String>.filled(text.length, '');
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit >= 0x80) return null;
      out[i] = _ascii[unit];
    }
    return out;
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
}
