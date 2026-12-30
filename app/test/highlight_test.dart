import 'package:flutter_test/flutter_test.dart';
import 'package:openward/terminal/frame.dart';
import 'package:openward/terminal/highlight.dart';

import 'measure.dart';

/// A row of plain text in the default colors.
List<Span> row(String text, {int col = 0, int fg = 0}) => [
  Span(col: col, width: text.length, fg: fg, bg: 0, attrs: 0, text: text),
];

/// What each colored stretch says, with its color.
List<(String, int)> colored(List<Span> spans) => [
  for (final s in spans)
    if (s.fg != 0) (s.text, s.fg & 0xFF),
];

void main() {
  final h = Highlighter(defaultHighlights);

  test('words and addresses take their color; the rest stays', () {
    final out = h.apply(row('ERROR: connect to 10.0.9.14 failed, retry ok'));
    expect(colored(out), [
      ('ERROR', 1),
      ('10.0.9.14', 6),
      ('failed', 1),
      ('ok', 2),
    ]);
    // Every cell is still there, in its place.
    expect(
      out.map((s) => s.text).join(),
      'ERROR: connect to 10.0.9.14 failed, retry ok',
    );
    var at = 0;
    for (final s in out) {
      expect(s.col, at);
      at += s.width;
    }
  });

  test('addresses: IPv4 with its mask, IPv6, MAC; not times or versions', () {
    List<String> found(String text) =>
        colored(h.apply(row(text))).map((c) => c.$1).toList();
    expect(found('route 192.168.1.0/24 via fe80::1'), [
      '192.168.1.0/24',
      'fe80::1',
    ]);
    expect(found('2001:db8::8a2e:370:7334'), ['2001:db8::8a2e:370:7334']);
    expect(found('link/ether 52:54:00:12:34:56 brd'), ['52:54:00:12:34:56']);
    expect(found('Cisco 0011.2233.4455'), ['0011.2233.4455']);
    expect(found('at 12:30:45 version 1.2.3 port 999.1.1.1'), isEmpty);
  });

  test("the program's own colors win", () {
    // ls paints this red itself: left as it is.
    final out = h.apply(row('error.log', fg: 0x01000004));
    expect(out.single.fg, 0x01000004);
  });

  test('rules off, broken or empty color nothing', () {
    final off = Highlighter([
      defaultHighlights.first.copyWith(enabled: false),
      const HighlightRule(id: 'custom:a', pattern: '(', color: 3),
      const HighlightRule(id: 'custom:b', pattern: 'x*', color: 3),
    ]);
    expect(off.isEmpty, isTrue);
    final spans = row('error');
    expect(identical(off.apply(spans), spans), isTrue);
    expect(HighlightRule.valid(r'\bretry\b'), isTrue);
    expect(HighlightRule.valid('x*'), isFalse);
    expect(HighlightRule.valid('['), isFalse);
  });

  test('a gap between spans separates words', () {
    final spans = [
      const Span(col: 0, width: 3, fg: 0, bg: 0, attrs: 0, text: 'err'),
      const Span(col: 5, width: 2, fg: 0, bg: 0, attrs: 0, text: 'or'),
    ];
    expect(colored(h.apply(spans)), [('err', 1)]);
  });

  group('a rule sees the row as it is read', () {
    Highlighter of(String pattern, {int color = 5}) => Highlighter([
      HighlightRule(id: 'custom:a', pattern: pattern, color: color),
    ]);
    Span span(int col, String text, {int fg = 0, int bg = 0, int attrs = 0}) =>
        Span(
          col: col,
          width: text.length,
          fg: fg,
          bg: bg,
          attrs: attrs,
          text: text,
        );

    test('to the end of the line', () {
      expect(colored(of('ERROR.*').apply(row('at 3: ERROR no route'))), [
        ('ERROR no route', 5),
      ]);
      expect(colored(of(r'failed$').apply(row('failed: 2 failed'))), [
        ('failed', 5),
      ]);
      expect(colored(of(r'\S+$').apply(row('exit code 127'))), [('127', 5)]);
      expect(colored(of(r'^\S+').apply(row('nginx is up'))), [('nginx', 5)]);
      // What a program painted after the text is not part of it.
      final out = of(r'failed$').apply([span(0, 'failed'), span(6, '   ')]);
      expect(colored(out), [('failed', 5)]);
    });

    test('through its gaps and its styles', () {
      // `make` in bold, then plain, then a gap the terminal does not send.
      final spans = [
        span(0, 'make', attrs: Attr.bold),
        span(4, ': no'),
        span(12, 'rule'),
      ];
      final out = of('make.*').apply(spans);
      expect(colored(out), [('make', 5), (': no', 5), ('rule', 5)]);
      expect(
        [for (final s in out) (s.col, s.width)],
        [(0, 4), (4, 4), (12, 4)],
      );
      expect(out.first.attrs, Attr.bold);
      // A word whose letters changed style halfway is still one.
      expect(
        colored(
          of(r'\berror\b')
              .apply([span(0, 'err', attrs: Attr.bold), span(3, 'or')]),
        ),
        [('err', 5), ('or', 5)],
      );
    });

    test('with what the program colored left as it is', () {
      const own = 0x01000004;
      final out = of(
        'ERROR.*',
      ).apply([span(0, 'ERROR '), span(6, 'db', fg: own), span(8, ' is gone')]);
      expect(
        [for (final s in out) (s.text, s.fg)],
        [
          ('ERROR ', Highlighter.wire(5)),
          ('db', own),
          (' is gone', Highlighter.wire(5)),
        ],
      );
      // Hidden text (a password some programs write so) is not looked at.
      final hidden = [span(0, 'error', attrs: Attr.hidden), span(5, ' ok')];
      expect(colored(of('error').apply(hidden)), isEmpty);
      expect(identical(of('error').apply(hidden), hidden), isTrue);
    });

    test('and the first rule keeps its cells', () {
      final both = Highlighter([
        ...defaultHighlights,
        const HighlightRule(id: 'custom:a', pattern: 'ERROR.*', color: 5),
      ]);
      expect(colored(both.apply(row('ERROR: 10.0.0.1 is slow'))), [
        ('ERROR', 1),
        (': ', 5),
        ('10.0.0.1', 6),
        (' is slow', 5),
      ]);
    });

    test('and what does not split into cells goes whole or not at all', () {
      // Marks of a script that the app does not tell from letters: 18 cells
      // of 20 characters.
      const path = '/home/ชื่อ/error.log';
      const thai = Span(col: 0, width: 18, fg: 0, bg: 0, attrs: 0, text: path);
      final spans = [thai, span(18, ' error')];
      expect(colored(Highlighter(defaultHighlights).apply(spans)), [
        ('error', 1),
      ]);
      expect(colored(of('/home.*').apply(spans)), [(path, 5), (' error', 5)]);
      expect(colored(of(r'\S+log').apply(spans)), [(path, 5)]);
    });

    test('a wide character or an emoji at its end, whole', () {
      final spans = [
        span(0, 'ok '),
        const Span(col: 3, width: 2, fg: 0, bg: 0, attrs: 0, text: '日'),
        const Span(col: 5, width: 2, fg: 0, bg: 0, attrs: 0, text: '👍🏽'),
      ];
      final out = of('ok.*').apply(spans);
      expect(colored(out), [('ok ', 5), ('日', 5), ('👍🏽', 5)]);
      expect(out.last.col + out.last.width, 7);
    });
  });

  // Nothing counts the steps of a RegExp from outside: only this figure of
  // the finding is a time. Each letter more takes twice as long, so a row of
  // forty is the window frozen; these are over in a moment.
  test('TM-102: what a rule of the user\'s takes on a short row', () {
    final own = Highlighter(const [
      HighlightRule(id: 'custom:a', pattern: r'(a+)+$', color: 5),
    ]);
    final took = <int>[];
    for (final letters in [12, 16, 20]) {
      final spans = row('${'a' * letters}!');
      final watch = Stopwatch()..start();
      expect(colored(own.apply(spans)), isEmpty);
      took.add(watch.elapsedMicroseconds);
      measured('TM-102', 'µs for $letters letters', took.last);
    }
    expect(took.last, greaterThan(took.first));
  });

  test('wide characters keep their cells', () {
    final spans = [
      const Span(col: 0, width: 2, fg: 0, bg: 0, attrs: 0, text: '日'),
      const Span(col: 2, width: 6, fg: 0, bg: 0, attrs: 0, text: ' done '),
    ];
    final out = h.apply(spans);
    expect(colored(out), [('done', 2)]);
    expect(out.first.width, 2);
    expect(out.last.col + out.last.width, 8);
  });

  test('one highlighter while the rules stay the same', () {
    final a = highlighterFor(on: true, rules: defaultHighlights);
    final b = highlighterFor(on: true, rules: [...defaultHighlights]);
    expect(identical(a, b), isTrue);
    expect(highlighterFor(on: false, rules: defaultHighlights), isNull);
  });
}
