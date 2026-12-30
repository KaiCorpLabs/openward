import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/terminal/frame.dart';
import 'package:openward/terminal/palette.dart';
import 'package:openward/terminal/renderer.dart';

import 'measure.dart';

Span _span(int col, String text, {int width = 0, int attrs = 0}) => Span(
  col: col,
  width: width == 0 ? text.length : width,
  fg: 0,
  bg: 0,
  attrs: attrs,
  text: text,
);

TermFrame _frame(
  List<RowUpdate> lines, {
  int row = 0,
  int col = 0,
  bool full = true,
}) => TermFrame(
  full: full,
  cols: 20,
  rows: 3,
  cursor: TermCursor(
    row: row,
    col: col,
    shape: CursorShape.block,
    visible: true,
  ),
  displayOffset: 0,
  lines: lines,
);

void main() {
  TerminalRenderer renderer() => TerminalRenderer(
    metrics: CellMetrics.measure(),
    palette: TermPalette.grafito,
    devicePixelRatio: 1,
  );

  /// [r] on the screen, at its size.
  Future<void> show(WidgetTester tester, TerminalRenderer r, {int rows = 3}) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: TerminalGrid(
              renderer: r,
              cols: 20,
              rows: rows,
              cursorLabel: 'Línea del cursor',
            ),
          ),
        ),
      );

  testWidgets('TM-124: the rows drawn again for a blink', (tester) async {
    final r = renderer();
    addTearDown(r.dispose);
    const rows = 24;
    r.apply(
      TermFrame(
        full: true,
        cols: 20,
        rows: rows,
        cursor: const TermCursor(
          row: 0,
          col: 0,
          shape: CursorShape.block,
          visible: true,
        ),
        displayOffset: 0,
        lines: [
          for (var i = 0; i < rows; i++) RowUpdate(i, [_span(0, 'line $i')]),
        ],
      ),
    );
    await show(tester, r, rows: rows);
    expect(r.rowsDrawn, rows);
    r.rowsDrawn = 0;
    const blinks = 10;
    for (var i = 0; i < blinks; i++) {
      r.setCursorOn(!r.cursorOn);
      await tester.pump();
    }
    measured('TM-124', 'rows drawn for $blinks blinks of $rows', r.rowsDrawn);
    // TM-124 will ask for none: only the cursor changes.
    expect(r.rowsDrawn, inInclusiveRange(1, blinks * rows));
  });

  testWidgets('TM-111: the screen made again for a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final r = renderer();
    addTearDown(r.dispose);
    await show(tester, r);
    r.semanticsBuilt = 0;
    const frames = 60;
    for (var i = 0; i < frames; i++) {
      r.apply(
        _frame([
          RowUpdate(0, [_span(0, 'line $i')]),
        ]),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    measured(
      'TM-111',
      'times in a second of output at $frames frames',
      r.semanticsBuilt,
    );
    // TM-111 will ask for a few.
    expect(r.semanticsBuilt, inInclusiveRange(1, 2 * frames));
    semantics.dispose();
  });

  test('each row keeps its text; only the rows a frame repaints change', () {
    final r = renderer();
    r.apply(
      _frame([
        RowUpdate(0, [_span(0, 'ana@web:~\$'), _span(11, 'ls')]),
        RowUpdate(1, [_span(0, 'notes.txt')]),
      ]),
    );
    expect(r.rowText(0), r'ana@web:~$ ls');
    expect(r.rowText(1), 'notes.txt');
    expect(r.rowText(2), '');
    final told = r.screen.value;
    // The same text again: nothing to tell a screen reader.
    r.apply(
      _frame([
        RowUpdate(1, [_span(0, 'notes.txt')]),
      ], full: false),
    );
    expect(r.screen.value, told);
    r.apply(
      _frame(
        [
          RowUpdate(2, [_span(0, 'done')]),
        ],
        full: false,
        row: 2,
      ),
    );
    expect(r.rowText(0), r'ana@web:~$ ls', reason: 'not repainted, kept');
    expect(r.rowText(2), 'done');
    expect(r.screen.value, greaterThan(told));
    r.dispose();
  });

  testWidgets('a screen reader reads the screen by rows, the cursor\'s as a '
      'text field', (tester) async {
    final r = renderer();
    addTearDown(r.dispose);
    r.apply(
      _frame([
        RowUpdate(0, [_span(0, 'uptime')]),
        RowUpdate(1, [_span(0, 'up 3 days')]),
      ], row: 2),
    );
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: TerminalGrid(
            renderer: r,
            cols: 20,
            rows: 3,
            cursorLabel: 'Línea del cursor',
          ),
        ),
      ),
    );
    expect(find.semantics.byLabel('uptime'), findsOne);
    expect(find.semantics.byLabel('up 3 days'), findsOne);
    final cursor = find.semantics.byLabel('Línea del cursor').evaluate().single;
    expect(cursor.flagsCollection.isTextField, isTrue);
    expect(cursor.value, '');
    // Typed on the cursor's row: its value follows.
    r.apply(
      _frame(
        [
          RowUpdate(2, [_span(0, r'$ whoami')]),
        ],
        full: false,
        row: 2,
        col: 8,
      ),
    );
    await tester.pump();
    expect(
      find.semantics.byLabel('Línea del cursor').evaluate().single.value,
      r'$ whoami',
    );
    semantics.dispose();
  });

  test('the block cursor takes a wide character whole', () {
    final r = renderer();
    r.apply(
      _frame([
        RowUpdate(0, [_span(0, 'a'), _span(1, '漢', width: 2)]),
      ], col: 1),
    );
    expect(r.cellAt(0, 1), (text: '漢', col: 1, cells: 2, room: 2, attrs: 0));
    expect(r.cellAt(0, 2)?.col, 1, reason: 'its second half too');
    expect(r.cellAt(0, 0)?.cells, 1);
    expect(r.cellAt(0, 5), isNull, reason: 'an empty cell');
    // Painting, focused (solid) or not (hollow).
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    r.paint(canvas, const Size(200, 60));
    r.setFocused(false);
    r.paint(canvas, const Size(200, 60));
    recorder.endRecording().dispose();
    expect(r.rowText(0), 'a漢');
    r.dispose();
  });

  test('emoji and symbols of other fonts are drawn alone, in their cells', () {
    final r = renderer();
    addTearDown(r.dispose);
    int drawn(List<Span> spans) {
      final before = r.paragraphFallbacks;
      r.apply(_frame([RowUpdate(0, spans)]));
      return r.paragraphFallbacks - before;
    }

    expect(drawn([_span(0, 'sin nada raro')]), 0);
    // Only the sign, not the text that goes with it.
    expect(drawn([_span(0, '⚠ disco')]), 1);
    expect(drawn([_span(0, '✓ a ✗ b')]), 2);
    // In color, whatever block of Unicode they are in.
    for (final emoji in ['⭐', '⏳', '⌛', '⬛', '⭕', '😀']) {
      expect(drawn([_span(0, emoji, width: 2)]), 1, reason: emoji);
    }
    // One character of several, in two cells: one drawing, and the cursor
    // takes it whole.
    for (final one in ['🇪🇸', '👍🏽', '👩‍💻']) {
      expect(drawn([_span(0, one, width: 2)]), 1, reason: one);
      expect(r.cellAt(0, 1), (text: one, col: 0, cells: 2, room: 3, attrs: 0));
    }
    // The cursor draws it as large as its row does: over the next cell too
    // while it is free.
    for (final (text, room) in [('⚠ a', 2), ('⚠a', 1), ('⚠', 2), ('a b', 1)]) {
      drawn([_span(0, text)]);
      expect(r.cellAt(0, 0)?.room, room, reason: text);
    }
    drawn([_span(19, '⚠')]);
    expect(r.cellAt(0, 19)?.room, 1, reason: 'the last column');
    drawn([_span(0, '⚠'), _span(1, 'a')]);
    expect(r.cellAt(0, 0)?.room, 1, reason: 'taken by another color');
    // Marks go with their letter, of any alphabet, and none with boxes.
    for (final text in ['ที่นี่', 'שָׁלוֹם', '┌─┐█', 'e\u0301a']) {
      final cells = text.characters.length;
      expect(drawn([_span(0, text, width: cells)]), 0, reason: text);
      expect(r.cellAt(0, cells - 1)?.text, text.characters.last);
    }
  });

  // At whole and fractional densities: the lines are on device pixels, so
  // nothing but a wave is in between two colors.
  for (final dpr in [1.0, 1.5, 2.0]) {
    testWidgets('each kind of underline is another, at $dpr', (tester) async {
      final p = TermPalette.grafito;
      final metrics = CellMetrics.measure(devicePixelRatio: dpr);
      final w = (metrics.width * dpr).round();
      final h = (metrics.height * dpr).round();
      final line = dpr.floor();

      /// Each row of pixels of four cells with [attrs] and no text: `#` for
      /// the text's color, `.` for the background's and `~` in between.
      Future<List<String>> lines(int attrs) async {
        final r = TerminalRenderer(
          metrics: metrics,
          palette: p,
          devicePixelRatio: dpr,
        );
        r.apply(
          _frame([
            RowUpdate(0, [_span(0, '  ', attrs: attrs)]),
            // Split, as a highlighted word does.
            RowUpdate(1, [
              _span(0, ' ', attrs: attrs),
              _span(1, ' ', attrs: attrs),
            ]),
          ], row: 2),
        );
        final data = await tester.runAsync(() async {
          final recorder = PictureRecorder();
          r.paint(
            Canvas(recorder)..scale(dpr),
            Size(metrics.width * 2, metrics.height * 2),
          );
          final image = await recorder.endRecording().toImage(w * 2, h * 2);
          final data = await image.toByteData();
          image.dispose();
          return data!;
        });
        r.dispose();
        String at(int x, int y) {
          final i = (y * w * 2 + x) * 4;
          final c = Color.fromARGB(
            255,
            data!.getUint8(i),
            data.getUint8(i + 1),
            data.getUint8(i + 2),
          );
          return c == p.foreground
              ? '#'
              : c == p.background
              ? '.'
              : '~';
        }

        final all = [
          for (var y = 0; y < h * 2; y++)
            [for (var x = 0; x < w * 2; x++) at(x, y)].join(),
        ];
        // The edges of a wave are the engine's affair, and another's in two
        // drawings: only how high it goes.
        List<Object> drawn(int from) => [
          for (final row in all.sublist(from, from + h))
            attrs == Attr.undercurl ? row.contains(RegExp('[#~]')) : row,
        ];
        expect(drawn(h), drawn(0), reason: 'split in two');
        return all.sublist(0, h);
      }

      final full = '#' * (w * 2);
      final none = '.' * (w * 2);
      List<int> where(List<String> rows, String what) => [
        for (final (y, row) in rows.indexed)
          if (row == what) y,
      ];
      List<int> range(int from, int count) => [
        for (var i = 0; i < count; i++) from + i,
      ];

      expect(where(await lines(0), none), range(0, h));

      final single = await lines(Attr.underline);
      expect(where(single, full), range(h - line * 2, line));
      expect(where(single, none).length, h - line);

      final double = await lines(Attr.doubleUnderline);
      expect(where(double, full), [
        ...range(h - line * 3, line),
        ...range(h - line, line),
      ]);
      expect(where(double, none).length, h - line * 2);

      for (final attr in [Attr.dottedUnderline, Attr.dashedUnderline]) {
        final rows = await lines(attr);
        final marked = rows.sublist(h - line * 2, h - line);
        for (final row in marked) {
          expect(row, matches(RegExp(r'^[#.]+$')), reason: 'not blurred');
          expect(row, startsWith('#' * line));
          expect(
            row.split('.').where((x) => x.isNotEmpty).length,
            greaterThan(1),
          );
        }
        expect(where(rows, none).length, h - line);
      }

      final wave = await lines(Attr.undercurl);
      final waved = [
        for (final (y, row) in wave.indexed)
          if (row != none) y,
      ];
      expect(waved.length, greaterThan(line));
      expect(waved.first, greaterThanOrEqualTo(h - line * 4 - 1));
      expect(where(wave, full), isEmpty);

      final struck = await lines(Attr.strikeout);
      expect(where(struck, full), range((h / 2).round(), line));
    });
  }

  testWidgets('painted: backgrounds, inverse, hidden text, glyphs and the '
      'cursor, in their cells', (tester) async {
    final r = renderer();
    final p = TermPalette.grafito;
    const red = 3 << 24 | 0xFF0000;
    const green = 3 << 24 | 0x00FF00;
    r.apply(
      TermFrame(
        full: true,
        cols: 20,
        rows: 3,
        cursor: const TermCursor(
          row: 2,
          col: 10,
          shape: CursorShape.block,
          visible: true,
        ),
        displayOffset: 0,
        lines: [
          RowUpdate(0, [
            const Span(col: 2, width: 3, fg: 0, bg: red, attrs: 0, text: '   '),
            const Span(col: 6, width: 1, fg: green, bg: 0, attrs: 0, text: '█'),
          ]),
          RowUpdate(1, [
            const Span(
              col: 0,
              width: 2,
              fg: 0,
              bg: 0,
              attrs: Attr.inverse,
              text: '  ',
            ),
            const Span(
              col: 4,
              width: 1,
              fg: green,
              bg: 0,
              attrs: Attr.hidden,
              text: '█',
            ),
          ]),
        ],
      ),
    );
    final cw = r.metrics.width;
    final ch = r.metrics.height;
    final size = Size(cw * 20, ch * 3);
    final pixels = await tester.runAsync(() async {
      final recorder = PictureRecorder();
      r.paint(Canvas(recorder), size);
      final image = await recorder.endRecording().toImage(
        size.width.ceil(),
        size.height.ceil(),
      );
      final data = await image.toByteData();
      final width = image.width;
      image.dispose();
      return (data!, width);
    });
    final (data, width) = pixels!;
    Color at(int row, int col) {
      final x = ((col + 0.5) * cw).floor();
      final y = ((row + 0.5) * ch).floor();
      final i = (y * width + x) * 4;
      return Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    }

    String hex(Color c) => c.toARGB32().toRadixString(16);
    expect(hex(at(0, 0)), hex(p.background));
    expect(hex(at(0, 3)), 'ffff0000', reason: 'the red background');
    expect(hex(at(0, 6)), 'ff00ff00', reason: 'the block, from the atlas');
    expect(hex(at(1, 1)), hex(p.foreground), reason: 'inverse');
    expect(hex(at(1, 4)), hex(p.background), reason: 'hidden: not drawn');
    expect(hex(at(2, 10)), hex(p.cursor), reason: 'the block cursor');
    expect(r.atlasGlyphs, greaterThan(0));
    r.dispose();
  });
}
