// What a screen reader is told of a terminal's output: the rows that came
// out between two looks at the screen.
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/terminal/new_output.dart';

/// A screen of eight rows, the cursor in the last one of [rows].
({List<String> text, int cursor}) _screen(List<String> rows) => (
  text: [...rows, for (var i = rows.length; i < 8; i++) ''],
  cursor: rows.length - 1,
);

List<String> _new(List<String> was, List<String> is_, {bool typed = false}) {
  final before = _screen(was);
  final now = _screen(is_);
  return newOutput(
    before: before.text,
    beforeCursor: before.cursor,
    now: now.text,
    cursor: now.cursor,
    typed: typed,
  );
}

List<String> _lines(int from, int to) => [
  for (var i = from; i <= to; i++) 'line $i',
];

void main() {
  test('what comes after the command, without it nor the prompt', () {
    expect(_new([r'$'], [r'$ ls', 'a.txt', '', 'b.txt', r'$'], typed: true), [
      'a.txt',
      'b.txt',
    ]);
    expect(_new([r'$ ls'], [r'$ ls', 'a.txt', r'$'], typed: true), ['a.txt']);
    expect(
      _new(
        ['Password:'],
        ['Password:', 'Last login: today', r'$'],
        typed: true,
      ),
      ['Last login: today'],
    );
  });

  test('what the cursor left behind, if nobody typed it', () {
    expect(
      _new(['make', 'Building 10%'], ['make', 'Building 100%', 'Done', r'$']),
      ['Building 100%', 'Done'],
    );
    expect(_new([''], ['hello', '']), ['hello']);
  });

  test('a line typed or drawn again where the cursor is says nothing', () {
    expect(_new([r'$ l'], [r'$ ls -la']), isEmpty);
    expect(_new(['a', '10%'], ['a', '90%']), isEmpty);
    expect(_new(['a', 'b', r'$'], [r'$']), isEmpty, reason: 'cleared');
  });

  test('what scrolled, only the rows after the ones there were', () {
    expect(
      _new([..._lines(1, 7), r'$'], [..._lines(4, 10), r'$']),
      // Where the prompt was there is a line now.
      ['line 8', 'line 9', 'line 10'],
    );
    expect(
      _new(
        [..._lines(1, 7), r'$'],
        [..._lines(4, 7), r'$ ls', 'a', 'b', r'$'],
        typed: true,
      ),
      ['a', 'b'],
    );
  });

  test('more than a screen at once, all that is left of it', () {
    expect(
      _new([..._lines(1, 7), r'$'], [..._lines(50, 56), r'$']),
      _lines(50, 56),
    );
    expect(
      _new([..._lines(1, 7), r'$'], [..._lines(50, 56), r'$'], typed: true),
      _lines(50, 56),
      reason: 'the command is gone: none of them is its echo',
    );
  });

  test('equal lines are not taken for a screen that went by', () {
    expect(_new(['y', 'y', 'y', r'$'], ['y', 'y', 'y', 'y', r'$']), ['y']);
    expect(_new(['ok', r'$'], ['ok', r'$']), isEmpty);
  });

  test('several progress lines written again are not read each time', () {
    expect(
      _new(['pull', 'a 10%', 'b 20%', ''], ['pull', 'a 50%', 'b 60%', '']),
      isEmpty,
    );
    expect(
      _new(
        ['pull', 'a 10%', 'b 20%', ''],
        ['pull', 'a 100%', 'b 100%', 'Done', r'$'],
      ),
      ['Done'],
    );
  });

  test('a prompt that the shell draws smaller once it is sent hides none of '
      'what follows', () {
    expect(
      _new(
        ['before', '~/src main', '❯'],
        ['before', '❯ ls', 'a', 'b', 'c', '~/src main', '❯'],
        typed: true,
      ),
      // The prompt's first row, as any other.
      ['a', 'b', 'c', '~/src main'],
    );
  });

  test('ten rows at most, and how many there were before', () {
    final es = lookupAppLocalizations(const Locale('es'));
    expect(outputWords(es, _lines(1, 10)), _lines(1, 10).join('\n'));
    expect(
      outputWords(es, _lines(1, 11)),
      [es.announceOutputMore(1), ..._lines(2, 11)].join('\n'),
    );
    expect(
      outputWords(es, _lines(1, 40)),
      ['30 líneas más arriba', ..._lines(31, 40)].join('\n'),
    );
  });
}
