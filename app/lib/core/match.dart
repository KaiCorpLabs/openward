// Finding things by what is typed: one way of matching, so a host found
// in one place is found the same in every other.

import 'dart:math' as math;

import '../src/rust/api/vault.dart' show HostView;
import 'providers.dart' show Library;
import 'systems.dart';

/// How well `text` matches `q` (lowercase): lower is better, null is no
/// match. The start, the start of a word, anywhere, then the letters in
/// order.
int? matchScore(String text, String q) {
  if (q.isEmpty) return 0;
  final t = text.toLowerCase();
  if (t.startsWith(q)) return 0;
  final at = t.indexOf(q);
  if (at > 0) {
    return _wordStart.hasMatch(t[at - 1]) ? 1 : 2;
  }
  if (q.length < 2) return null;
  var i = 0;
  for (var j = 0; j < t.length; j++) {
    if (t.codeUnitAt(j) == q.codeUnitAt(i) && ++i == q.length) return 3;
  }
  return null;
}

/// How strong a [matchScore] is, to order things of different kinds among
/// them: 0 for the start of the text or of a word, 1 for anywhere in it, 2
/// for its letters scattered.
int matchTier(int score) => switch (score) {
  <= 1 => 0,
  2 => 1,
  _ => 2,
};

final _wordStart = RegExp(r'[\s/._@:-]');

/// Hosts by what is typed, the same in the sidebar, the hosts page, ⌘K,
/// the start page, a pane that asks and a key's installation: every word
/// must be in the host's label, address, user, tags, system or the names of
/// its groups, and where they are ranks the host.
class HostMatcher {
  HostMatcher(String query, this.library)
    : _whole = query.trim().toLowerCase(),
      words = query
          .trim()
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();

  final String _whole;
  final List<String> words;
  final Library library;

  /// Nothing typed: every host matches.
  bool get isEmpty => words.isEmpty;

  bool matches(HostView h) => score(h) != null;

  /// What was typed is the host's whole label or address, not a part of it.
  bool isExact(HostView h) =>
      _whole.isNotEmpty &&
      (h.label.toLowerCase() == _whole || h.address.toLowerCase() == _whole);

  /// Null if a word is nowhere in the host; lower is better: -1 when it is
  /// the one typed ([isExact]), then each word in the label (its start, a
  /// word, anywhere, its letters in order), then in the address, then
  /// elsewhere.
  int? score(HostView h) {
    if (isExact(h)) return -1;
    var total = 0;
    for (final w in words) {
      final s = _word(h, w);
      if (s == null) return null;
      total += s;
    }
    return total;
  }

  /// How strong the match is, as [matchTier] says it of a text: that of its
  /// weakest word. Null if there is none.
  int? tier(HostView h) {
    var worst = 0;
    for (final w in words) {
      final t = _wordTier(h, w);
      if (t == null) return null;
      if (t > worst) worst = t;
    }
    return worst;
  }

  int? _word(HostView h, String w) {
    final label = matchScore(h.label, w);
    final address = _inAddress(h, w);
    if (label != null && (address == null || label <= address + 1)) {
      return label;
    }
    if (address != null) return address + 1;
    return _elsewhere(h, w) ? 4 : null;
  }

  int? _wordTier(HostView h, String w) {
    final tiers = [?matchScore(h.label, w), ?_inAddress(h, w)].map(matchTier);
    final best = tiers.isEmpty ? null : tiers.reduce(math.min);
    // Whole in a tag is more than its letters scattered in the label.
    if ((best == null || best > 1) && _elsewhere(h, w)) return 1;
    return best;
  }

  /// In the address, but not its letters scattered: «db» is not in
  /// 10.0.0.1's digits.
  static int? _inAddress(HostView h, String w) {
    final s = matchScore(h.address, w);
    return s != null && s < 3 ? s : null;
  }

  bool _elsewhere(HostView h, String w) =>
      _isSystem(h, w) ||
      [
        h.user,
        ...h.tags,
        ..._groups(h.groupId),
      ].any((t) => t.toLowerCase().contains(w));

  /// The host's system, by its code or in what it is called.
  static bool _isSystem(HostView h, String w) {
    final system = h.system;
    if (system == null || !systemKnown(system.code)) return false;
    final name = system.name.isEmpty
        ? systemBrand(system.code) ?? ''
        : system.name;
    return system.code == w || name.toLowerCase().contains(w);
  }

  /// The names of the host's group and the groups above it.
  Iterable<String> _groups(String? id) sync* {
    final seen = <String>{};
    while (id != null && seen.add(id)) {
      final g = library.group(id);
      if (g == null) return;
      yield g.name;
      id = g.parentId;
    }
  }

  /// `hosts` that match, the best first (then by label).
  List<HostView> filter(Iterable<HostView> hosts) {
    final scored = [
      for (final h in hosts)
        if (score(h) case final s?) (h, s),
    ];
    scored.sort((a, b) {
      final s = a.$2 - b.$2;
      return s != 0
          ? s
          : a.$1.label.toLowerCase().compareTo(b.$1.label.toLowerCase());
    });
    return [for (final (h, _) in scored) h];
  }
}
