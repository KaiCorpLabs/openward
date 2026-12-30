// Keyword highlighting: words and patterns (error, warning, ok, IP and MAC
// addresses, and the user's own) painted in a color of the terminal's
// palette. Only when painting: the program's output, the screen's text and
// the session log stay as they are.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../src/rust/api/highlight.dart';
import 'cells.dart';
import 'frame.dart';
import 'rule_engine.dart';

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

  /// A regular expression, as Dart reads it. The core, which runs the
  /// user's, does too but for a few odd ones (`highlight.rs`).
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

  /// One of the app's, as it comes: known to cost little. Not told by its
  /// id alone, which a settings file may give to any pattern.
  bool get _known => defaultHighlights.any(
    (r) =>
        r.id == id && r.pattern == pattern && r.caseSensitive == caseSensitive,
  );

  /// Why it cannot be used; null if it can.
  RuleProblem? get problem =>
      _known ? null : problemOf(pattern, caseSensitive: caseSensitive);

  /// Why `pattern` cannot be a rule; null if it can: it does not read as a
  /// regular expression, or matches the empty text, which would color
  /// nothing.
  static RuleProblem? problemOf(String pattern, {bool caseSensitive = false}) =>
      pattern.trim().isEmpty
      ? const RuleProblem(kind: RuleProblemKind.empty, message: '')
      : ruleEngine.problem(pattern, caseSensitive: caseSensitive);
}

/// The user's rules that cost too much: off until the app closes, or until
/// the user turns them off and on, or changes them. The settings keep them
/// as they were.
final stoppedRules = StoppedRules();

class StoppedRules extends ChangeNotifier {
  final _rules = <(String, String, bool)>{};

  /// Goes up with each change.
  int version = 0;

  static (String, String, bool) _key(HighlightRule r) =>
      (r.id, r.pattern, r.caseSensitive);

  bool contains(HighlightRule rule) => _rules.contains(_key(rule));

  void stop(HighlightRule rule) {
    if (_rules.add(_key(rule))) _changed();
  }

  /// The user wants to try it again.
  void retry(HighlightRule rule) {
    if (_rules.remove(_key(rule))) _changed();
  }

  void _changed() {
    version++;
    notifyListeners();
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

/// Applies rules to rows' spans: the stretches they match, where the
/// program left the default color, take the rule's.
class Highlighter {
  Highlighter(this._all) {
    _load();
  }

  final List<HighlightRule> _all;

  /// The rules in use, in order: the app's with their expression, the
  /// user's with their place in [_own].
  List<({int color, RegExp? re, int own})> _rules = const [];
  List<HighlightRule> _own = const [];
  FindOwn? _findOwn;

  bool get isEmpty => _rules.isEmpty;

  /// Whether the last frame had rows that the user's rules had no time for:
  /// the screen is to be drawn again. It ends, since a rule that is late in
  /// too many frames of a pane is given up.
  bool get unfinished => _unfinished;
  bool _unfinished = false;

  void _load() {
    final rules = <({int color, RegExp? re, int own})>[];
    final own = <HighlightRule>[];
    for (final r in _all) {
      if (!r.enabled) continue;
      if (r._known) {
        final re = RegExp(r.pattern, caseSensitive: r.caseSensitive);
        rules.add((color: r.color, re: re, own: -1));
      } else if (!stoppedRules.contains(r) && r.problem == null) {
        rules.add((color: r.color, re: null, own: own.length));
        own.add(r);
      }
    }
    _rules = rules;
    _own = own;
    _findOwn = own.isEmpty
        ? null
        : ruleEngine.load([
            for (final r in own)
              RulePattern(pattern: r.pattern, caseSensitive: r.caseSensitive),
          ]);
  }

  /// The palette color as spans carry it (tag 1, named).
  static int wire(int color) => 0x01000000 | color;

  /// One row: see [applyAll].
  List<Span> apply(List<Span> spans) {
    final row = [for (final s in spans) CellSpan(s)];
    final out = applyAll([row]).single;
    return identical(out, row) ? spans : [for (final c in out) c.span];
  }

  /// The rows of a frame with the matched stretches of their spans split off
  /// and colored; a row is the same list when nothing matches in it.
  ///
  /// The rules see a row as it is read: its gaps, and what is hidden, are
  /// spaces, and it ends with its last character. So `ERROR.*` runs to the
  /// end of the line, across the styles it goes through, and `failed$`
  /// finds its end. A cell takes the color of the first rule that matches
  /// it: a wider one colors what is left around it.
  ///
  /// `pane` tells the frames of one pane from those of another ([FindOwn]).
  List<List<CellSpan>> applyAll(List<List<CellSpan>> rows, {int pane = 0}) {
    _unfinished = false;
    if (_rules.isEmpty) return rows;
    // As they are now: one that costs too much leaves for the next frame.
    final rules = _rules;
    final read = [for (final spans in rows) _Row(spans)];
    final own = _matchOwn(pane, read);
    return [
      for (final (i, row) in read.indexed)
        row.colored([
          for (final rule in rules)
            (
              rule.color,
              switch (rule.re) {
                final re? => [
                  for (final m in re.allMatches(row.text)) (m.start, m.end),
                ],
                null => own[(i, rule.own)] ?? const [],
              },
            ),
        ]),
    ];
  }

  /// What the user's rules match, by row and rule: one call to the core for
  /// all the rows, and none without rules or text.
  Map<(int, int), List<(int, int)>> _matchOwn(int pane, List<_Row> rows) {
    final find = _findOwn;
    final at = [
      for (final (i, row) in rows.indexed)
        if (row.text.isNotEmpty) i,
    ];
    if (find == null || at.isEmpty) return const {};
    final matches = find(pane, [for (final i in at) rows[i].text]);
    if (matches.costly.isNotEmpty) {
      for (final i in matches.costly) {
        stoppedRules.stop(_own[i]);
      }
      _load();
    }
    final out = <(int, int), List<(int, int)>>{};
    final found = matches.found;
    for (var i = 0; i + 3 < found.length; i += 4) {
      if (found[i + 2] == found[i + 3]) {
        _unfinished = true;
        continue;
      }
      (out[(at[found[i]], found[i + 1])] ??= []).add((
        found[i + 2],
        found[i + 3],
      ));
    }
    return out;
  }
}

/// A row as the rules read it.
class _Row {
  _Row(this.spans) {
    final text = StringBuffer();
    var at = 0;
    void put(String s, int start, int end) {
      text.write(s);
      for (var i = 0; i < s.length; i++) {
        _from.add(start);
        _to.add(end);
      }
    }

    void blank(int until) {
      for (; at < until; at++) {
        put(' ', at, at + 1);
      }
    }

    for (final cells in spans) {
      final s = cells.span;
      blank(s.col);
      final end = s.col + s.width;
      if (s.attrs & Attr.hidden != 0) {
        blank(end);
        continue;
      }
      if (cells.divides) {
        for (final (i, cell) in cells.clusters!.indexed) {
          put(cell, s.col + i, s.col + i + 1);
        }
      } else {
        // Shaped as a whole (a wide character, some scripts' marks): its
        // units stand for no column of their own.
        _wholes.add((_from.length, _from.length + s.text.length, s.col, end));
        put(s.text, s.col, s.col);
      }
      at = end;
    }
    _width = at;
    this.text = text.toString().trimRight();
  }

  final List<CellSpan> spans;
  late final String text;

  /// The columns that each of its UTF-16 units covers.
  final _from = <int>[], _to = <int>[];

  /// What does not split into cells: its units and its columns.
  final _wholes = <(int, int, int, int)>[];
  late final int _width;

  /// Its spans with what each rule matches in the rule's color.
  List<CellSpan> colored(List<(int color, List<(int, int)> matches)> rules) {
    // The color of each column; -1 for those no rule matches.
    final colors = List<int>.filled(_width, -1);
    var any = false;
    void take(int start, int end, int color) {
      for (var col = start; col < end; col++) {
        if (colors[col] >= 0) continue;
        colors[col] = color;
        any = true;
      }
    }

    for (final (color, matches) in rules) {
      for (final (start, end) in matches) {
        for (var i = start; i < end; i++) {
          take(_from[i], _to[i], color);
        }
        // Colored only when the match takes all of it.
        for (final (first, last, from, to) in _wholes) {
          if (first < end &&
              start <= first &&
              end >= math.min(last, text.length)) {
            take(from, to, color);
          }
        }
      }
    }
    if (!any) return spans;
    return [for (final s in spans) ..._paint(s, colors)];
  }

  /// `cells` in stretches of one color.
  static Iterable<CellSpan> _paint(CellSpan cells, List<int> colors) sync* {
    final s = cells.span;
    // The program's own colors, inverse or hidden text: as they are.
    if (s.fg >>> 24 != 0 || s.attrs & (Attr.inverse | Attr.hidden) != 0) {
      yield cells;
      return;
    }
    if (!cells.divides) {
      // Not split: its columns were taken together.
      final color = colors[s.col];
      yield color < 0 ? cells : cells.colored(Highlighter.wire(color));
      return;
    }
    var start = 0;
    for (var i = 1; i <= s.width; i++) {
      final color = colors[s.col + start];
      if (i < s.width && colors[s.col + i] == color) continue;
      if (start == 0 && i == s.width && color < 0) {
        yield cells;
        return;
      }
      yield cells.part(start, i, color < 0 ? s.fg : Highlighter.wire(color));
      start = i;
    }
  }
}

Highlighter? _shared;
List<HighlightRule>? _sharedRules;
int? _sharedStopped;

/// The highlighter for these settings, the same one while they last; null
/// when highlighting is off.
Highlighter? highlighterFor({
  required bool on,
  required List<HighlightRule> rules,
}) {
  if (!on) return null;
  if (_shared == null ||
      _sharedStopped != stoppedRules.version ||
      !listEquals(_sharedRules, rules)) {
    _shared = Highlighter(rules);
    _sharedRules = rules;
    _sharedStopped = stoppedRules.version;
  }
  return _shared!.isEmpty ? null : _shared;
}
