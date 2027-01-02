// What the settings keep of keyword highlighting: the rules. Painting with
// them is `terminal/highlight.dart`.

import 'package:flutter/foundation.dart';

import '../src/rust/api/highlight.dart' show RuleProblem, RuleProblemKind;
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
  bool get known => defaultHighlights.any(
    (r) =>
        r.id == id && r.pattern == pattern && r.caseSensitive == caseSensitive,
  );

  /// Why it cannot be used; null if it can.
  RuleProblem? get problem =>
      known ? null : problemOf(pattern, caseSensitive: caseSensitive);

  /// Why `pattern` cannot be a rule; null if it can: it does not read as a
  /// regular expression, or matches the empty text, which would color
  /// nothing.
  static RuleProblem? problemOf(String pattern, {bool caseSensitive = false}) =>
      pattern.trim().isEmpty
      ? const RuleProblem(kind: RuleProblemKind.empty, message: '')
      : ruleEngine.problem(pattern, caseSensitive: caseSensitive);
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
