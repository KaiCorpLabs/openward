// Where the user's highlighting rules are read and run: the core, which
// gives up one that costs too much. A Dart RegExp has no such limit, and one
// like `(a+)+$` stops the window: only the app's own rules run on it.

import '../src/rust/api/highlight.dart';

abstract interface class RuleEngine {
  /// Why a rule with this pattern cannot be used; null if it can.
  RuleProblem? problem(String pattern, {required bool caseSensitive});

  /// Gets the rules ready to run over all the rows of a frame at once. A
  /// match of no width is a row that there was no time for: to be asked
  /// again, with the ones already read costing nothing.
  FindOwn load(List<RulePattern> rules);
}

/// Each pane goes by a number of its own: a rule is given up when it is late
/// too often in one of them.
typedef FindOwn = RuleMatches Function(int pane, List<String> rows);

/// The one in use. Tests without the core put another.
RuleEngine ruleEngine = CoreRules();

class CoreRules implements RuleEngine {
  /// The settings and the editor ask in every build.
  final _problems = <(String, bool), RuleProblem?>{};
  static const _maxProblems = 64;

  @override
  RuleProblem? problem(String pattern, {required bool caseSensitive}) {
    final key = (pattern, caseSensitive);
    if (_problems.containsKey(key)) return _problems[key];
    if (_problems.length >= _maxProblems) _problems.clear();
    return _problems[key] = ruleProblem(
      pattern: pattern,
      caseSensitive: caseSensitive,
    );
  }

  @override
  FindOwn load(List<RulePattern> rules) {
    final set = RuleSet(rules: rules);
    return (pane, rows) => set.find(pane: pane, rows: rows);
  }
}
