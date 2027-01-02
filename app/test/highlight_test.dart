import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/highlight_rules.dart';
import 'package:vaelik/terminal/cells.dart';
import 'package:vaelik/terminal/frame.dart';
import 'package:vaelik/terminal/highlight.dart';

import 'measure.dart';
import 'rule_fakes.dart';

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
  late DartRules engine;
  setUp(() => engine = useDartRules());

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
    expect(HighlightRule.problemOf(r'\bretry\b'), isNull);
    expect(HighlightRule.problemOf('x*'), isNotNull);
    expect(HighlightRule.problemOf('['), isNotNull);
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

    test('and a word beside marks of any script takes its color', () {
      // Thai: 18 cells of 20 characters.
      const path = '/home/ชื่อ/error.log';
      const thai = Span(col: 0, width: 18, fg: 0, bg: 0, attrs: 0, text: path);
      final spans = [thai, span(18, ' error')];
      final out = Highlighter(defaultHighlights).apply(spans);
      expect(colored(out), [('error', 1), ('error', 1)]);
      expect(
        [for (final s in out) (s.col, s.width)],
        [(0, 9), (9, 5), (14, 4), (18, 1), (19, 5)],
      );
      expect(colored(of('/home.*').apply(spans)), [(path, 5), (' error', 5)]);
      expect(colored(of(r'\S+log').apply(spans)), [(path, 5)]);
    });

    test('and what does not split into cells goes whole or not at all', () {
      // Hindi letters that join: a width that is neither that of its letters
      // nor that of its characters. Colored apart, they would be drawn apart.
      const path = '/क्ष/error';
      const hindi = Span(col: 0, width: 11, fg: 0, bg: 0, attrs: 0, text: path);
      expect(CellSpan(hindi).clusters, isNull);
      final spans = [hindi, span(11, ' error')];
      expect(colored(Highlighter(defaultHighlights).apply(spans)), [
        ('error', 1),
      ]);
      expect(colored(of('/.*').apply(spans)), [(path, 5), (' error', 5)]);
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

  group("the user's rules", () {
    const costly = HighlightRule(id: 'custom:a', pattern: r'(a+)+$', color: 5);
    const other = HighlightRule(id: 'custom:b', pattern: 'at', color: 6);
    List<List<CellSpan>> rows(List<String> texts) => [
      for (final t in texts) [for (final s in row(t)) CellSpan(s)],
    ];
    List<List<(String, int)>> colors(List<List<CellSpan>> rows) => [
      for (final r in rows) colored([for (final c in r) c.span]),
    ];

    test('TM-102: go to the core once for all the rows of a frame', () {
      final screen = rows([for (var i = 0; i < 60; i++) 'at $i: error']);
      Highlighter(const [...defaultHighlights, other]).applyAll(screen);
      measured('TM-102', 'calls for a frame of 60 rows', engine.calls.length);
      expect(engine.calls.single, hasLength(60));
      engine.calls.clear();
      // None without rules of theirs, or with nothing to read.
      h.applyAll(screen);
      Highlighter([other.copyWith(enabled: false)]).applyAll(screen);
      Highlighter(const [other]).applyAll(rows(['', '   ']));
      measured('TM-102', 'calls without rules of theirs', engine.calls.length);
      expect(engine.calls, isEmpty);
    });

    test('each row gets its own, past the empty ones', () {
      final out = Highlighter(const [other])
          .applyAll(rows(['at', '', 'no', 'look at it']));
      expect(engine.calls.single, ['at', 'no', 'look at it']);
      expect(colors(out), [
        [('at', 6)],
        isEmpty,
        isEmpty,
        [('at', 6)],
      ]);
    });

    test('one that costs too much is off from then on, and only that one', () {
      addTearDown(() => stoppedRules.retry(costly));
      engine.costly.add(costly.pattern);
      const rules = [costly, ...defaultHighlights, other];
      final own = highlighterFor(on: true, rules: rules)!;
      final screen = rows(['at aaaa', 'error at']);
      const left = [
        [('at', 6)],
        [('error', 1), ('at', 6)],
      ];
      expect(colors(own.applyAll(screen)), left);
      expect(stoppedRules.contains(costly), isTrue);
      expect(stoppedRules.contains(other), isFalse);
      // Not run again, here nor in the panes that come after.
      engine.costly.clear();
      expect(colors(own.applyAll(screen)), left);
      final next = highlighterFor(on: true, rules: rules)!;
      expect(colors(next.applyAll(screen)), left);
      // Once the user wants it back, it is.
      stoppedRules.retry(costly);
      final again = highlighterFor(on: true, rules: rules)!;
      expect(colors(again.applyAll(screen)).first, [('at', 6), ('aaaa', 5)]);
      // Another expression in its place never was off.
      stoppedRules.stop(costly);
      expect(stoppedRules.contains(costly.copyWith(pattern: 'b')), isFalse);
    });

    test('rows there was no time for are asked again until they are read', () {
      final own = Highlighter(const [...defaultHighlights, other]);
      final screen = rows(['at error', 'look at it']);
      engine.late.add('at error');
      // The app's own rules color it meanwhile.
      expect(colors(own.applyAll(screen)), [
        [('error', 1)],
        [('at', 6)],
      ]);
      expect(own.unfinished, isTrue);
      expect(stoppedRules.contains(other), isFalse);
      engine.late.clear();
      expect(colors(own.applyAll(screen)).first, [('at', 6), ('error', 1)]);
      expect(own.unfinished, isFalse);
    });

    test("one of the app's with another expression runs as theirs", () {
      // As a settings file from elsewhere may bring it.
      final odd = defaultHighlights.first.copyWith(pattern: r'(a+)+$');
      Highlighter([odd]).apply(row('aaa'));
      expect(engine.calls, hasLength(1));
    });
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
