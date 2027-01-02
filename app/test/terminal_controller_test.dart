// The renderer of a terminal and its colors, those of the theme and those
// the program sets for itself.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/highlight_rules.dart';
import 'package:vaelik/core/palette.dart';
import 'package:vaelik/src/rust/api/session.dart' show TerminalSession;
import 'package:vaelik/src/rust/api/session.dart' as core show TermFrame;
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/frame.dart';
import 'package:vaelik/terminal/highlight.dart';
import 'package:vaelik/terminal/renderer.dart';

import 'measure.dart';
import 'phone.dart';
import 'rule_fakes.dart';

class _Session extends PhoneSession {
  /// Times that it was told the size of a cell, asked for the whole screen
  /// and told the theme.
  int cells = 0, screens = 0, themes = 0;

  @override
  void setCellPixels({required double width, required double height}) =>
      cells++;
  @override
  void redraw() => screens++;

  /// What it has for the next look.
  core.TermFrame? output;
  @override
  core.TermFrame? poll() => output;
  @override
  void setTheme({
    required bool dark,
    required int foreground,
    required int background,
    required int cursor,
    required List<int> palette,
  }) => themes++;
}

class _Core extends PhoneCore {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) => _Session();
}

const _frame = TermFrame(
  full: true,
  cols: 20,
  rows: 3,
  cursor: TermCursor(row: 1, col: 0, shape: CursorShape.block, visible: true),
  displayOffset: 0,
  lines: [
    RowUpdate(0, [
      Span(col: 0, width: 6, fg: 0, bg: 0, attrs: 0, text: 'uptime'),
    ]),
  ],
);

void main() {
  late TerminalController c;
  late _Session session;
  setUp(() {
    c = TerminalController(app: _Core(), label: 'web-1');
    session = c.session as _Session;
  });
  tearDown(() => c.dispose());

  TerminalRenderer look([TermPalette? theme]) =>
      c.renderer(1, fontSize: 14, palette: theme ?? TermPalette.grafito);

  test('TM-126: a program that changes the color of its cursor', () {
    var r = look()..apply(_frame);
    expect(r.atlasGlyphs, greaterThan(0));
    session.cells = session.screens = 0;
    const changes = 10;
    var others = 0, empty = 0;
    for (var i = 0; i < changes; i++) {
      c.programColors = (
        foreground: null,
        background: null,
        cursor: 0xFF00 + i,
      );
      final now = look();
      if (!identical(now, r)) others++;
      if (now.atlasGlyphs == 0) empty++;
      expect(now.palette.cursor.toARGB32(), 0xFF00FF00 + i);
      r = now..apply(_frame);
    }
    measured('TM-126', 'renderers made for $changes colors', others);
    measured('TM-126', 'atlases emptied for $changes colors', empty);
    measured('TM-126', 'whole screens for $changes colors', session.screens);
    measured('TM-126', 'cell sizes told for $changes colors', session.cells);
    expect([others, empty, session.screens, session.cells], [0, 0, 0, 0]);
    // It gives it back.
    c.programColors = (foreground: null, background: null, cursor: null);
    expect(look().palette, same(TermPalette.grafito));
  });

  test("TM-102: rows left without the user's colors are asked again", () {
    final engine = useDartRules();
    look();
    c.setHighlighter(
      Highlighter(const [
        HighlightRule(id: 'custom:a', pattern: 'a', color: 5),
      ]),
    );
    session.output = core.TermFrame(
      frame: File('test/fixtures/styled.bin').readAsBytesSync(),
      mouseTracking: false,
      bracketedPaste: false,
      reportAllKeys: false,
      keypadApplication: false,
      altScreen: false,
      title: '',
      selection: const [],
      bell: false,
      inputLost: false,
      cursorBlinks: false,
    );
    session.screens = 0;
    expect(c.poll(), isTrue);
    expect(session.screens, 0);
    engine.late.addAll(engine.calls.single);
    c.poll();
    expect(session.screens, 1);
    engine.late.clear();
    c.poll();
    expect(session.screens, 1);
  });

  test('another theme is told to the programs, and keeps the glyphs', () {
    final r = look()..apply(_frame);
    final glyphs = r.atlasGlyphs;
    expect(session.themes, 1);
    expect(look(TermPalette.papel), same(r));
    expect(r.palette, same(TermPalette.papel));
    expect(r.atlasGlyphs, glyphs);
    expect(session.themes, 2);
    // Another font is another renderer.
    final bigger = c.renderer(1, fontSize: 20, palette: TermPalette.papel);
    expect(bigger, isNot(same(r)));
    expect(bigger.atlasGlyphs, 0);
    expect(session.themes, 2);
  });
}
