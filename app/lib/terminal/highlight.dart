// Keyword highlighting: words and patterns (error, warning, ok, IP and MAC
// addresses, and the user's own) painted in a color of the terminal's
// palette. Only when painting: the program's output, the screen's text and
// the session log stay as they are.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'frame.dart';

/// A word or pattern and the palette color it is painted in.
@immutable
class HighlightRule {
  const HighlightRule({
    required this.id,
    required this.pattern,
    required this.color,
    this.name = '',
    this.enabled = true,
    this.caseSensitive = false,
  });

  /// `error`, `warning`, `ok`, `ip` and `mac` are the app's own (their
  /// names are the app's words); the user's start with `custom:`.
  final String id;

  /// The user's name for one of their own; empty for the app's.
  final String name;

  /// A regular expression, as Dart reads it.
  final String pattern;

  /// One of the 16 palette colors (1 red, 2 green, 3 yellow, 4 blue,
  /// 5 magenta, 6 cyan; 8 more for the bright ones): it follows the scheme.
  final int color;
  final bool enabled;
  final bool caseSensitive;

  bool get builtIn => !id.startsWith('custom:');

  HighlightRule copyWith({
    String? name,
    String? pattern,
    int? color,
    bool? enabled,
    bool? caseSensitive,
  }) => HighlightRule(
    id: id,
    name: name ?? this.name,
    pattern: pattern ?? this.pattern,
    color: color ?? this.color,
    enabled: enabled ?? this.enabled,
    caseSensitive: caseSensitive ?? this.caseSensitive,
  );

  Map<String, Object> toJson() => {
    'id': id,
    if (name.isNotEmpty) 'name': name,
    'pattern': pattern,
    'color': color,
    'enabled': enabled,
    if (caseSensitive) 'case_sensitive': true,
  };

  static HighlightRule? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], pattern = json['pattern'], color = json['color'];
    if (id is! String || pattern is! String || color is! int) return null;
    if (color < 0 || color > 15) return null;
    return HighlightRule(
      id: id,
      name: json['name'] is String ? json['name'] as String : '',
      pattern: pattern,
      color: color,
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      caseSensitive: json['case_sensitive'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HighlightRule &&
      other.id == id &&
      other.name == name &&
      other.pattern == pattern &&
      other.color == color &&
      other.enabled == enabled &&
      other.caseSensitive == caseSensitive;

  @override
  int get hashCode =>
      Object.hash(id, name, pattern, color, enabled, caseSensitive);

  /// Whether `pattern` reads as a regular expression that matches
  /// something: an empty match would color nothing and loop.
  static bool valid(String pattern) {
    if (pattern.trim().isEmpty) return false;
    try {
      return !RegExp(pattern).hasMatch('');
    } on FormatException {
      return false;
    }
  }
}

/// The app's rules, in the order they are tried: the first to match a
/// stretch of text colors it.
const defaultHighlights = [
  HighlightRule(
    id: 'error',
    pattern:
        r'\b(?:error|errors|err|failed|failure|fail|fatal|critical|denied|'
        r'refused|panic|exception|unreachable|down)\b',
    color: 1,
  ),
  HighlightRule(
    id: 'warning',
    pattern: r'\b(?:warning|warnings|warn|deprecated|timeout|timed out)\b',
    color: 3,
  ),
  HighlightRule(
    id: 'ok',
    pattern:
        r'\b(?:ok|success|successful|succeeded|passed|done|active|running|'
        r'up|enabled|connected)\b',
    color: 2,
  ),
  HighlightRule(
    id: 'ip',
    pattern:
        r'\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)'
        r'(?:/\d{1,2})?\b'
        r'|\b(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}\b'
        r'|\b(?:[0-9a-fA-F]{1,4}:){1,6}(?::[0-9a-fA-F]{1,4}){1,6}\b',
    color: 6,
    caseSensitive: true,
  ),
  HighlightRule(
    id: 'mac',
    pattern:
        r'\b[0-9a-fA-F]{2}(?:[:-][0-9a-fA-F]{2}){5}\b'
        r'|\b[0-9a-fA-F]{4}\.[0-9a-fA-F]{4}\.[0-9a-fA-F]{4}\b',
    color: 5,
    caseSensitive: true,
  ),
];

/// Applies rules to a row's spans: the stretches they match, where the
/// program left the default color, take the rule's.
class Highlighter {
  Highlighter(List<HighlightRule> rules)
    : _rules = [
        for (final r in rules)
          if (r.enabled && HighlightRule.valid(r.pattern))
            (RegExp(r.pattern, caseSensitive: r.caseSensitive), r.color),
      ];

  final List<(RegExp, int)> _rules;

  bool get isEmpty => _rules.isEmpty;

  /// The palette color as spans carry it (tag 1, named).
  static int wire(int color) => 0x01000000 | color;

  /// `spans` with the matched stretches split off and colored; the same
  /// list when nothing matches.
  ///
  /// The rules see the row as it is read: its gaps, and what is hidden, are
  /// spaces, and it ends with its last character. So `ERROR.*` runs to the
  /// end of the line, across the styles it goes through, and `failed$`
  /// finds its end. A cell takes the color of the first rule that matches
  /// it: a wider one colors what is left around it.
  List<Span> apply(List<Span> spans) {
    if (_rules.isEmpty || spans.isEmpty) return spans;
    // The row's text, and the columns that each of its UTF-16 units covers.
    final text = StringBuffer();
    final from = <int>[], to = <int>[];
    // What does not split into cells: its units and its columns.
    final wholes = <(int, int, int, int)>[];
    var at = 0;
    void put(String s, int start, int end) {
      text.write(s);
      for (var i = 0; i < s.length; i++) {
        from.add(start);
        to.add(end);
      }
    }

    void blank(int until) {
      for (; at < until; at++) {
        put(' ', at, at + 1);
      }
    }

    for (final s in spans) {
      blank(s.col);
      final end = s.col + s.width;
      if (s.attrs & Attr.hidden != 0) {
        blank(end);
        continue;
      }
      if (_cells(s) case final cells?) {
        for (final (cell, col) in cells) {
          put(cell, col, col + 1);
        }
      } else {
        // Shaped as a whole (a wide character, some scripts' marks): its
        // units stand for no column of their own.
        wholes.add((from.length, from.length + s.text.length, s.col, end));
        put(s.text, s.col, s.col);
      }
      at = end;
    }
    final row = text.toString().trimRight();
    if (row.isEmpty) return spans;
    // The color of each column; -1 for those no rule matches.
    final colors = List<int>.filled(at, -1);
    var any = false;
    void take(int start, int end, int color) {
      for (var col = start; col < end; col++) {
        if (colors[col] >= 0) continue;
        colors[col] = color;
        any = true;
      }
    }

    for (final (re, color) in _rules) {
      for (final m in re.allMatches(row)) {
        for (var i = m.start; i < m.end; i++) {
          take(from[i], to[i], color);
        }
        // Colored only when the match takes all of it.
        for (final (first, last, start, end) in wholes) {
          if (first < m.end &&
              m.start <= first &&
              m.end >= math.min(last, row.length)) {
            take(start, end, color);
          }
        }
      }
    }
    if (!any) return spans;
    return [for (final s in spans) ..._paint(s, colors)];
  }

  /// Spans split into their cells: what the tests count.
  @visibleForTesting
  static int splits = 0;

  /// Each cell's text and column, or null when the span does not split
  /// into one cluster per cell (a wide character, an emoji sequence).
  static List<(String, int)>? _cells(Span s) {
    splits++;
    final clusters = <String>[];
    final buf = StringBuffer();
    for (final rune in s.text.runes) {
      if (buf.isNotEmpty && !_combining(rune)) {
        clusters.add(buf.toString());
        buf.clear();
      }
      buf.writeCharCode(rune);
    }
    if (buf.isNotEmpty) clusters.add(buf.toString());
    if (clusters.length != s.width) return null;
    return [for (var i = 0; i < clusters.length; i++) (clusters[i], s.col + i)];
  }

  static bool _combining(int r) =>
      (r >= 0x0300 && r <= 0x036F) ||
      (r >= 0x1AB0 && r <= 0x1AFF) ||
      (r >= 0x1DC0 && r <= 0x1DFF) ||
      (r >= 0x20D0 && r <= 0x20FF) ||
      (r >= 0xFE00 && r <= 0xFE0F) ||
      r == 0x200D;

  /// `s` in stretches of one color.
  static Iterable<Span> _paint(Span s, List<int> colors) sync* {
    // The program's own colors, inverse or hidden text: as they are.
    if (s.fg >>> 24 != 0 || s.attrs & (Attr.inverse | Attr.hidden) != 0) {
      yield s;
      return;
    }
    final cells = _cells(s);
    if (cells == null) {
      // Not split: its columns were taken together.
      final color = colors[s.col];
      yield color < 0 ? s : _part(s, s.col, s.width, s.text, color);
      return;
    }
    var start = 0;
    for (var i = 1; i <= cells.length; i++) {
      final color = colors[cells[start].$2];
      if (i < cells.length && colors[cells[i].$2] == color) continue;
      if (start == 0 && i == cells.length && color < 0) {
        yield s;
        return;
      }
      final text = [for (final c in cells.getRange(start, i)) c.$1].join();
      yield _part(s, cells[start].$2, i - start, text, color);
      start = i;
    }
  }

  /// `width` cells of `s` from `col`, in `color`, or in the one they have.
  static Span _part(Span s, int col, int width, String text, int color) => Span(
    col: col,
    width: width,
    fg: color < 0 ? s.fg : wire(color),
    bg: s.bg,
    attrs: s.attrs,
    text: text,
  );
}

Highlighter? _shared;
List<HighlightRule>? _sharedRules;

/// The highlighter for these settings, the same one while they last; null
/// when highlighting is off.
Highlighter? highlighterFor({
  required bool on,
  required List<HighlightRule> rules,
}) {
  if (!on) return null;
  if (_shared == null || !listEquals(_sharedRules, rules)) {
    _shared = Highlighter(rules);
    _sharedRules = rules;
  }
  return _shared!.isEmpty ? null : _shared;
}
