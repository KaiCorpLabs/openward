// Space, text sizes, weights, icons, corners, shadows and the interface's
// timing come from the tokens in `lib/ui`: a literal elsewhere is one more
// place a theme (square corners, say) does not reach, and one more size that
// drifts.
//
// What is still written by hand in many places is counted by file in
// design_tokens_baseline.json: no file may have more than it says, and one
// that has fewer lowers its number, so it only goes down. To write the lower
// numbers: UPDATE_TOKENS=1 flutter test test/design_tokens_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/tokens.dart';

final _edgeInsets = RegExp(r'EdgeInsets\.(all|symmetric|only|fromLTRB)\(');
final _atom = RegExp(r'(\(|,\s*|:\s*|\?\s*)(\d+(?:\.\d+)?)(?=\s*[,):])');
final _gap = RegExp(r'SizedBox\(\s*(?:width|height): (\d+(?:\.\d+)?),?\s*\)');

/// Every step of [OwSpace].
const _scale = [
  0.0,
  OwSpace.hair,
  OwSpace.s1,
  OwSpace.s2,
  OwSpace.s3,
  OwSpace.s4,
  OwSpace.s5,
  OwSpace.s6,
  OwSpace.s7,
  OwSpace.s8,
  OwSpace.s9,
  OwSpace.s10,
  OwSpace.s11,
  OwSpace.s12,
  OwSpace.s14,
  OwSpace.s15,
  OwSpace.s16,
  OwSpace.s18,
  OwSpace.s24,
];

/// Where a text breaks a rule.
typedef _Find = Iterable<int> Function(String text);

_Find _all(String pattern) {
  final rule = RegExp(pattern);
  return (text) => rule.allMatches(text).map((m) => m.start);
}

/// Nowhere but in the tokens and the themes.
final _rules = <String, _Find>{
  'a font size (OwText)': _all(r'fontSize: \d'),
  'a corner (OwShape)': _all(r'(BorderRadius|Radius)\.circular\(\d'),
  'a shadow (OwElevation)': _all(r'BoxShadow\('),
  'a duration of the interface (OwMotion)': _all(
    r'(waitDuration|transitionDuration|reverseDuration|duration):\s*'
    r'(const\s+)?Duration\(milliseconds:',
  ),
  'a space (OwSpace)': (text) => _edgeInsets
      .allMatches(text)
      .where(
        (m) => _atom
            .allMatches(_args(text, m.end - 1))
            .any((a) => double.parse(a.group(2)!) != 0),
      )
      .map((m) => m.start),
  'a gap that is no step of OwSpace': (text) => _gap
      .allMatches(text)
      .where((m) => !_scale.contains(double.parse(m.group(1)!)))
      .map((m) => m.start),
};

/// Nowhere but in `lib/ui`, which has the piece for it.
final _shared = <String, _Find>{
  'a pill in every theme (OwShape.round)': _all(r'StadiumBorder|radius: 999'),
  'a corner made from another (OwShape.row, tab, panel)': _all(
    r'shape\.radius(Small|Large)?\s*[-+]',
  ),
  'a low button of its own (compactButtonStyle)': _all(
    r'minimumSize:\s*(const\s+)?Size\(0, ',
  ),
  'a dialog with its title centered by an icon (OwDialogTitle)': (text) =>
      _calls(text, 'AlertDialog')
          .where((c) => RegExp(r'\bicon:').hasMatch(_own(c.args)))
          .map((c) => c.start),
  // One with a value is a measure, not a wait.
  'a wheel (OwSpinner, OwBusyButton)': (text) =>
      _calls(text, 'CircularProgressIndicator')
          .where((c) => !RegExp(r'\bvalue:').hasMatch(_own(c.args)))
          .map((c) => c.start),
};

/// Counted by file.
final _counted = <String, ({String token, _Find find})>{
  'icon': (
    token: 'OwIcon',
    find: (text) => _calls(text, 'Icon')
        .where((c) => RegExp(r'\bsize:\s*\d').hasMatch(c.args))
        .map((c) => c.start),
  ),
  'space': (
    token: 'OwSpace',
    find: (text) => _gap.allMatches(text).map((m) => m.start),
  ),
  'weight': (token: 'OwWeight', find: _all(r'FontWeight\.')),
};

/// The arguments of the call whose `(` is at `open`.
String _args(String text, int open) {
  var depth = 0;
  for (var i = open; i < text.length; i++) {
    if (text[i] == '(') depth++;
    if (text[i] == ')' && --depth == 0) return text.substring(open, i + 1);
  }
  return text.substring(open);
}

/// `args` without what is inside each of them.
String _own(String args) {
  final own = StringBuffer();
  var depth = 0;
  for (final ch in args.split('')) {
    if ('([{'.contains(ch)) depth++;
    if (depth <= 1) own.write(ch);
    if (')]}'.contains(ch)) depth--;
  }
  return own.toString();
}

Iterable<({int start, String args})> _calls(String text, String name) =>
    RegExp('\\b$name\\(')
        .allMatches(text)
        .map((m) => (start: m.start, args: _args(text, m.end - 1)));

int _line(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

/// By rule and by file.
typedef _Counts = Map<String, Map<String, int>>;

/// What is wrong with the lines found, for what the baseline allows.
List<String> _ratchet(
  Map<String, Map<String, List<int>>> found,
  _Counts baseline,
) => [
  for (final MapEntry(key: rule, value: (:token, find: _)) in _counted.entries)
    for (final path in {...?found[rule]?.keys, ...?baseline[rule]?.keys})
      if ((found[rule]?[path] ?? const <int>[], baseline[rule]?[path] ?? 0)
          case (final lines, final most) when lines.length != most)
        lines.length > most
            ? '$path: $rule written by hand in ${lines.length} places, '
                  '$most at most. Use $token (lines ${lines.join(', ')})'
            : '$path: $rule is down from $most to ${lines.length}. '
                  'Lower it in design_tokens_baseline.json (UPDATE_TOKENS=1)',
];

/// The baseline with the numbers that are lower now; none goes up.
_Counts _lowered(Map<String, Map<String, List<int>>> found, _Counts baseline) =>
    {
      for (final MapEntry(key: rule, value: files) in baseline.entries)
        rule: {
          for (final MapEntry(key: path, value: most) in files.entries)
            if (math.min(most, found[rule]?[path]?.length ?? 0) case final n
                when n > 0)
              path: n,
        },
    };

/// The app's own code, with its paths as the code writes them: Windows
/// lists `lib\ui`.
final List<(String, String)> _sources = [
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
    if (f.path.replaceAll(r'\', '/') case final path
        when path.endsWith('.dart') &&
            !path.startsWith('lib/src/') &&
            !path.startsWith('lib/l10n/app_localizations') &&
            path != 'lib/ui/tokens.dart' &&
            path != 'lib/ui/themes.dart')
      (path, f.readAsStringSync()),
];

void main() {
  test('no design literals outside the tokens and the themes', () {
    final found = [
      for (final (path, text) in _sources)
        for (final MapEntry(key: what, value: find) in {
          ..._rules,
          if (!path.startsWith('lib/ui/')) ..._shared,
        }.entries)
          for (final at in find(text)) '$path:${_line(text, at)}: $what',
    ];
    expect(found, isEmpty, reason: found.join('\n'));
  });

  test('what is still written by hand only goes down', () {
    final file = File('test/design_tokens_baseline.json');
    var baseline = <String, Map<String, int>>{
      for (final MapEntry(:key, :value) in (jsonDecode(
        file.readAsStringSync(),
      ) as Map<String, dynamic>).entries)
        key: (value as Map<String, dynamic>).cast<String, int>(),
    };
    final found = {
      for (final MapEntry(key: rule, :value) in _counted.entries)
        rule: {
          for (final (path, text) in _sources)
            if (value.find(text).toList() case final at when at.isNotEmpty)
              path: [for (final a in at) _line(text, a)],
        },
    };
    if (Platform.environment['UPDATE_TOKENS'] == '1') {
      baseline = _lowered(found, baseline);
      file.writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(baseline)}\n',
      );
    }
    final wrong = _ratchet(found, baseline);
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  group('the rules', () {
    int count(_Find find, String text) => find(text).length;

    test('a gap is a box with nothing in it', () {
      final gap = _counted['space']!.find;
      expect(count(gap, 'const SizedBox(height: 8),'), 1);
      expect(count(gap, 'SizedBox(\n  width: 8,\n)'), 1);
      expect(count(gap, 'SizedBox(width: 200, child: Text(a))'), 0);
      expect(count(gap, 'const SizedBox(height: OwSpace.s4)'), 0);
      final off = _rules['a gap that is no step of OwSpace']!;
      expect(count(off, 'SizedBox(height: 7)'), 1);
      expect(count(off, 'SizedBox(height: 8)'), 0);
    });

    test('a size is an icon\'s only inside one', () {
      final icon = _counted['icon']!.find;
      expect(count(icon, 'Icon(Icons.close, size: 15, color: c.text)'), 1);
      expect(count(icon, 'Icon(on ? pick(a) : b, size: 15)'), 1);
      expect(count(icon, 'Icon(Icons.close, size: OwIcon.small)'), 0);
      expect(count(icon, 'monoStyle(context, size: 12)'), 0);
      expect(count(icon, 'StatusDot(status, size: 7)'), 0);
    });

    test('a dialog is told by its own icon, not by one inside it', () {
      final dialog = _shared.entries
          .singleWhere((e) => e.key.startsWith('a dialog'))
          .value;
      expect(count(dialog, 'AlertDialog(icon: Icon(a), title: b)'), 1);
      expect(
        count(
          dialog,
          'AlertDialog(content: Row(children: [IconButton(icon: a)]))',
        ),
        0,
      );
    });

    test('a wheel with a value is not a wait', () {
      final wheel = _shared.entries
          .singleWhere((e) => e.key.startsWith('a wheel'))
          .value;
      expect(count(wheel, 'CircularProgressIndicator(strokeWidth: 2)'), 1);
      expect(count(wheel, 'CircularProgressIndicator(value: share)'), 0);
    });

    test('a count neither goes up nor stays behind', () {
      const baseline = {
        'space': {'lib/a.dart': 2},
      };
      Map<String, Map<String, List<int>>> found(String path, List<int> at) => {
        'space': {path: at},
      };
      expect(_ratchet(found('lib/a.dart', [3, 9]), baseline), isEmpty);
      expect(
        _ratchet(found('lib/a.dart', [3, 5, 9]), baseline).single,
        allOf(contains('OwSpace'), contains('3, 5, 9')),
      );
      expect(
        _ratchet(found('lib/a.dart', [3]), baseline).single,
        contains('from 2 to 1'),
      );
      // A new file starts at none, and one that is gone leaves its number.
      expect(_ratchet(found('lib/b.dart', [1]), baseline), hasLength(2));

      expect(_lowered(found('lib/a.dart', [3]), baseline), {
        'space': {'lib/a.dart': 1},
      });
      expect(_lowered(found('lib/a.dart', [3, 5, 9]), baseline), baseline);
      expect(_lowered(found('lib/b.dart', [1]), baseline), {
        'space': <String, int>{},
      });
    });
  });
}
