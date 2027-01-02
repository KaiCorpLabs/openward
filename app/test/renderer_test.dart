import 'dart:typed_data';
import 'dart:ui';
import 'dart:ui' as ui show Image;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/highlight_rules.dart';
import 'package:vaelik/core/palette.dart';
import 'package:vaelik/terminal/cells.dart';
import 'package:vaelik/terminal/frame.dart';
import 'package:vaelik/terminal/highlight.dart';
import 'package:vaelik/terminal/renderer.dart';

import 'measure.dart';
import 'rule_fakes.dart';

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
  CursorShape shape = CursorShape.block,
}) => TermFrame(
  full: full,
  cols: 20,
  rows: 3,
  cursor: TermCursor(row: row, col: col, shape: shape, visible: true),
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
    // Only the cursor changes.
    expect(r.rowsDrawn, 0);
  });

  test('TM-109: a frame of a full screen, split into cells', () {
    final r = renderer()..highlighter = Highlighter(defaultHighlights);
    addTearDown(r.dispose);
    const cols = 200, rows = 60;
    // Every row has a word in color, which makes two spans of its one.
    final text = 'ERROR'.padRight(cols, ' the quick brown fox');
    TermFrame screen() => TermFrame(
      full: true,
      cols: cols,
      rows: rows,
      cursor: const TermCursor(
        row: 0,
        col: 0,
        shape: CursorShape.block,
        visible: false,
      ),
      displayOffset: 0,
      lines: [
        for (var i = 0; i < rows; i++)
          RowUpdate(i, [_span(0, text.substring(0, cols))]),
      ],
    );
    // Its glyphs are in the atlas from the first one.
    r.apply(screen());
    CellSpan.splits = 0;
    final keys = r.atlasKeysMade;
    r.apply(screen());
    final splits = CellSpan.splits;
    final made = r.atlasKeysMade - keys;
    measured('TM-109', 'spans split for a frame of $rows', splits);
    measured('TM-109', 'keys made for its ${cols * rows} cells', made);
    // Each span once, and nothing made for a cell of plain text.
    expect(splits, rows);
    expect(made, 0);
  });

  /// The pixels of what [draw] draws.
  Future<Uint8List> pixels(
    WidgetTester tester,
    Future<ui.Image> Function() draw,
  ) async => (await tester.runAsync(() async {
    final image = await draw();
    final data = await image.toByteData();
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;

  /// All of [r] on one canvas.
  Future<Uint8List> painted(WidgetTester tester, TerminalRenderer r) =>
      pixels(tester, () {
        final size = Size(r.metrics.width * 20, r.metrics.height * 3);
        final recorder = PictureRecorder();
        r.paint(Canvas(recorder), size);
        return recorder.endRecording().toImage(
          size.width.ceil(),
          size.height.ceil(),
        );
      });

  testWidgets('the cursor in its own layer is the same, in every shape and '
      'over any character', (tester) async {
    final r = renderer();
    addTearDown(r.dispose);
    const boundary = ValueKey('boundary');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: boundary,
            child: TerminalGrid(renderer: r, cols: 20, rows: 3),
          ),
        ),
      ),
    );
    Future<Uint8List> shown() => pixels(
      tester,
      () => tester
          .renderObject<RenderRepaintBoundary>(find.byKey(boundary))
          .toImage(),
    );
    for (final shape in CursorShape.values) {
      // A letter, a wide character by each half, and nothing.
      for (final (row, col) in [(0, 0), (0, 2), (0, 3), (1, 5)]) {
        for (final focused in [true, false]) {
          final why = '$shape at $row, $col, focused: $focused';
          r
            ..apply(
              _frame(
                [
                  RowUpdate(0, [
                    _span(0, 'ab'),
                    _span(2, '漢', width: 2),
                    _span(4, 'c'),
                  ]),
                ],
                row: row,
                col: col,
                shape: shape,
              ),
            )
            ..setFocused(focused)
            ..setCursorOn(true);
          await tester.pump();
          final on = await shown();
          expect(listEquals(on, await painted(tester, r)), isTrue, reason: why);
          // The dark half of a blink, and back.
          r.setCursorOn(false);
          await tester.pump();
          final off = await shown();
          expect(
            listEquals(off, await painted(tester, r)),
            isTrue,
            reason: why,
          );
          expect(listEquals(on, off), isFalse, reason: why);
          r.setCursorOn(true);
          await tester.pump();
          expect(listEquals(on, await shown()), isTrue, reason: why);
        }
      }
    }
  });

  testWidgets('other colors keep the glyphs, and record again only the rows '
      'that have them', (tester) async {
    final engine = useDartRules();
    final p = TermPalette.grafito;
    TermPalette colors({Color? background, required Color cursor}) =>
        TermPalette(
          dark: p.dark,
          foreground: p.foreground,
          background: background ?? p.background,
          cursor: cursor,
          selection: p.selection,
          ansi16: p.ansi16,
        );
    TerminalRenderer drawn(TermPalette palette) =>
        TerminalRenderer(
            metrics: CellMetrics.measure(),
            palette: palette,
            devicePixelRatio: 1,
            minimumContrast: 4.5,
          )
          ..highlighter = Highlighter(const [
            HighlightRule(id: 'custom:1', pattern: 'error', color: 1),
          ])
          ..apply(
            _frame([
              RowUpdate(0, [_span(0, 'an error')]),
              RowUpdate(1, [
                const Span(
                  col: 0,
                  width: 4,
                  fg: 1 << 24 | 4,
                  bg: 0,
                  attrs: Attr.inverse,
                  text: 'blue',
                ),
              ]),
            ]),
          );
    final r = drawn(p);
    addTearDown(r.dispose);
    final glyphs = r.atlasGlyphs;
    expect(glyphs, greaterThan(0));

    r.rowsRecorded = 0;
    const red = Color(0xFFFF0000);
    r.setPalette(colors(cursor: red));
    expect(r.rowsRecorded, 0, reason: 'only the cursor has it');
    final light = colors(background: const Color(0xFFF0F0F0), cursor: red);
    r.setPalette(light);
    expect(r.rowsRecorded, 2, reason: 'the third has nothing');
    r.setPalette(light);
    expect(r.rowsRecorded, 2);
    expect(r.atlasGlyphs, glyphs);
    // Nothing is left of the ones before.
    final fresh = drawn(light);
    addTearDown(fresh.dispose);
    expect(engine.panes, hasLength(2), reason: 'the rules tell them apart');
    expect(
      listEquals(await painted(tester, r), await painted(tester, fresh)),
      isTrue,
    );

    // Gone with the vault's lock, no color brings it back.
    r
      ..redact()
      ..setPalette(p);
    expect(r.rowsRecorded, 2);
    expect(r.rowText(0), '');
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
    // One at once, and then five a second.
    expect(r.semanticsBuilt, inInclusiveRange(1, 6));
    semantics.dispose();
  });

  testWidgets('a screen reader has the last of the output, and does not wait '
      'for the keyboard nor for a lock', (tester) async {
    final semantics = tester.ensureSemantics();
    final r = renderer();
    addTearDown(r.dispose);
    await show(tester, r);
    Future<void> output(String text) async {
      r.apply(
        _frame([
          RowUpdate(0, [_span(0, text)]),
        ], row: 2),
      );
      await tester.pump();
    }

    await output('one');
    expect(find.semantics.byLabel('one'), findsOne);
    await output('two');
    await output('three');
    expect(find.semantics.byLabel('one'), findsOne);
    expect(find.semantics.byLabel('three'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.semantics.byLabel('one'), findsNothing);
    expect(find.semantics.byLabel('three'), findsOne);

    await output('four');
    expect(find.semantics.byLabel('four'), findsNothing);
    r.setFocused(false);
    await tester.pump();
    expect(find.semantics.byLabel('four'), findsOne);

    await output('five');
    r.redact();
    await tester.pump();
    expect(find.semantics.byLabel('four'), findsNothing);
    expect(find.semantics.byLabel('five'), findsNothing);

    // Quiet for a while, the next is heard at once.
    await tester.pump(const Duration(milliseconds: 200));
    await output('six');
    expect(find.semantics.byLabel('six'), findsOne);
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

  testWidgets('painted: what a search finds, with a line that shows on a '
      'light background', (tester) async {
    final p = TermPalette.papel;
    final r = TerminalRenderer(
      metrics: CellMetrics.measure(),
      palette: p,
      devicePixelRatio: 1,
    );
    addTearDown(r.dispose);
    r
      ..apply(_frame([RowUpdate(0, const [])], row: 2, col: 10))
      ..setSearch(const [
        (row: 0, start: 2, end: 4, selected: false),
        (row: 1, start: 2, end: 4, selected: true),
      ]);
    final cw = r.metrics.width;
    final ch = r.metrics.height;
    final size = Size(cw * 20, ch * 3);
    final (data, width) = (await tester.runAsync(() async {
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
    }))!;
    Color at(double x, double y) {
      final i = (y.floor() * width + x.floor()) * 4;
      return Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    }

    // In the middle of the three cells: the fill, and the last pixel.
    final x = 3.5 * cw;
    for (final (row, fill) in [(0, p.match), (1, p.matchChosen)]) {
      final inside = at(x, (row + 0.5) * ch);
      expect(
        TermPalette.contrast(inside, Color.alphaBlend(fill, p.background)),
        lessThan(1.02),
        reason: 'row $row',
      );
      expect(
        TermPalette.contrast(at(x, (row + 1) * ch - 1), p.background),
        greaterThanOrEqualTo(3),
        reason: 'row $row',
      );
    }
  });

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
