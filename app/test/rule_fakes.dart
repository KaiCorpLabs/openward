// The user's highlighting rules without the core that runs them: on Dart's
// RegExp, with the patterns that a test says cost too much or do not read.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openward/src/rust/api/highlight.dart';
import 'package:openward/terminal/rule_engine.dart';

class DartRules implements RuleEngine {
  /// The rows of each call.
  final calls = <List<String>>[];
  final costly = <String>{};
  final tooBig = <String>{};

  /// Rows that there is no time for.
  final late = <String>{};

  @override
  RuleProblem? problem(String pattern, {required bool caseSensitive}) {
    if (tooBig.contains(pattern)) {
      return const RuleProblem(kind: RuleProblemKind.tooBig, message: '');
    }
    try {
      return RegExp(pattern).hasMatch('')
          ? const RuleProblem(kind: RuleProblemKind.empty, message: '')
          : null;
    } on FormatException catch (e) {
      return RuleProblem(kind: RuleProblemKind.unreadable, message: e.message);
    }
  }

  @override
  RuleMatches Function(List<String> rows) load(List<RulePattern> rules) =>
      (rows) {
        calls.add(rows);
        return RuleMatches(
          found: Uint32List.fromList([
            for (final (row, text) in rows.indexed)
              if (late.contains(text)) ...[row, 0, 0, 0],
            for (final (rule, r) in rules.indexed)
              if (!costly.contains(r.pattern))
                for (final (row, text) in rows.indexed)
                  if (!late.contains(text))
                    for (final m in RegExp(
                      r.pattern,
                      caseSensitive: r.caseSensitive,
                    ).allMatches(text)) ...[row, rule, m.start, m.end],
          ]),
          costly: Uint32List.fromList([
            for (final (rule, r) in rules.indexed)
              if (costly.contains(r.pattern)) rule,
          ]),
        );
      };
}

/// The user's rules on Dart's RegExp until the end of the test.
DartRules useDartRules() {
  final before = ruleEngine;
  addTearDown(() => ruleEngine = before);
  final rules = DartRules();
  ruleEngine = rules;
  return rules;
}
