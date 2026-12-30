import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/terminal/paste.dart';
import 'package:openward/ui/themes.dart';

import 'measure.dart';

Widget _app(Widget Function(BuildContext) button) => MaterialApp(
  theme: materialTheme(OwThemes.grafito),
  locale: const Locale('es'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: Center(child: Builder(builder: button)),
  ),
);

/// Opens the question for [text] and says what is answered.
Future<void> _ask(
  WidgetTester tester,
  String text, {
  required bool broadcast,
  void Function(bool?)? answered,
}) async {
  await tester.pumpWidget(
    _app(
      (context) => TextButton(
        onPressed: () async {
          final answer = broadcast
              ? await confirmBroadcastPaste(
                  context,
                  text,
                  here: 'local',
                  names: ['local', 'server'],
                )
              : await confirmPaste(context, text);
          answered?.call(answer);
        },
        child: const Text('open'),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// The paragraphs of the preview, seen or not.
Iterable<String> _laidOut(WidgetTester tester) => tester
    .widgetList<RichText>(
      find.descendant(
        of: find.byType(PastePreview, skipOffstage: false),
        matching: find.byType(RichText, skipOffstage: false),
        skipOffstage: false,
      ),
    )
    .map((r) => r.text.toPlainText());

int _characters(WidgetTester tester) =>
    _laidOut(tester).fold(0, (n, text) => n + text.length);

void main() {
  for (final broadcast in [false, true]) {
    testWidgets('TM-125: how much of a long paste is laid out, '
        'broadcast=$broadcast', (tester) async {
      final text = [for (var i = 0; i < 10000; i++) 'interface vlan $i']
          .join('\n');
      await _ask(tester, text, broadcast: broadcast);
      final laidOut = _characters(tester);
      measured(
        'TM-125',
        'characters laid out of ${text.length}, broadcast=$broadcast',
        laidOut,
      );
      // What is seen, however long it is.
      expect(laidOut, inInclusiveRange(1, 6000));
    });

    for (final (what, text) in [
      ('lines', 'interface vlan 1\n' * 10000),
      ('line', 'a' * 200000),
    ]) {
      testWidgets('all of a long $what can be reviewed, '
          'broadcast=$broadcast', (tester) async {
        bool? answer = true;
        await _ask(
          tester,
          '${text}TAIL\u001b[201~\u202e',
          broadcast: broadcast,
          answered: (a) => answer = a,
        );
        expect(_characters(tester), lessThanOrEqualTo(6000));
        bool tail() =>
            _laidOut(tester).any((t) => t.endsWith('TAIL␛[201~⟨RLO⟩'));
        expect(tail(), isFalse);
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(AlertDialog),
                    matching: find.byType(Scrollable),
                  )
                  .last,
            )
            .position;
        // How far it goes is worked out on the way: a jump may fall short of
        // the end, or go past it.
        bool there() => position.pixels == position.maxScrollExtent;
        for (var i = 0; i < 20 && !there(); i++) {
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
        }
        expect(there(), isTrue);
        expect(tail(), isTrue);
        expect(
          find.text(lookupAppLocalizations(const Locale('es')).pasteHasHidden),
          findsOneWidget,
        );
        // It hides something: Enter cancels.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(answer, broadcast ? isNull : isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('a long paste is asked about as wide as a short one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(4000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Wider than what is said over it.
    final line = 'x' * 180;
    await _ask(tester, '$line\necho', broadcast: false);
    final dialog = find.byType(AlertDialog);
    final short = tester.getSize(
      find.descendant(of: dialog, matching: find.byType(SingleChildScrollView)),
    );
    expect(short.width, inExclusiveRange(1000, 3900));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await _ask(tester, '${'echo\n' * 5000}$line', broadcast: false);
    final long = tester.getSize(
      find.descendant(of: dialog, matching: find.byType(CustomScrollView)),
    );
    expect(long.width, moreOrLessEquals(short.width, epsilon: 2));
    expect(long.height, 360);
  });

  test('a long text is cut at its lines, and a long line between two '
      'characters', () {
    expect(pasteBlocks('echo one\necho two'), isNull);
    final lines = [
      for (var i = 0; i < 5000; i++) i % 7 == 0 ? '' : 'interface vlan $i',
    ].join('\n');
    final blocks = pasteBlocks('$lines\n\n')!;
    expect(blocks.join('\n'), '$lines\n\n');
    expect(blocks.every((b) => b.length <= 2000), isTrue);
    // Letters with marks, emoji of several, and one with no end.
    for (final one in ['e\u0301', '👩‍💻', '🇪🇸', '👍🏽', 'a']) {
      final line = one * (20001 ~/ one.length);
      final pieces = pasteBlocks(line)!;
      expect(pieces.join(), line, reason: one);
      expect(pieces.length, greaterThan(9));
      for (final piece in pieces) {
        expect(piece.length % one.length, 0, reason: one);
      }
    }
    final endless = 'a${'\u{1D167}' * 10000}';
    final pieces = pasteBlocks(endless)!;
    expect(pieces.join(), endless);
    for (final piece in pieces) {
      expect(piece.codeUnitAt(0) & 0xFC00, isNot(0xDC00));
    }
  });

  for (final broadcast in [false, true]) {
    testWidgets('complete paste review, broadcast=$broadcast', (tester) async {
      // The former 400/600 UTF-16 cut also split this emoji in half.
      final prefix = List.filled(broadcast ? 599 : 399, 'a').join();
      final text =
          '$prefix😀\n${List.filled(80, 'echo reviewed line').join('\n')}\nTAIL\u001b[201~\u202e';
      bool? answer;
      var completed = false;
      await tester.pumpWidget(
        _app(
          (context) => TextButton(
            onPressed: () async {
              answer = broadcast
                  ? await confirmBroadcastPaste(
                      context,
                      text,
                      here: 'local',
                      names: ['local', 'server'],
                    )
                  : await confirmPaste(context, text);
              completed = true;
            },
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.widget<PastePreview>(find.byType(PastePreview)).text, text);
      final rich = tester.widget<RichText>(
        find.descendant(
          of: find.byType(PastePreview),
          matching: find.byType(RichText),
        ),
      );
      final visible = rich.text.toPlainText();
      expect(visible, contains('😀'));
      expect(visible, contains('TAIL␛[201~⟨RLO⟩'));
      expect(visible, isNot(contains(String.fromCharCode(0xfffd))));
      final scroll = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .reduce(
            (a, b) =>
                a.position.maxScrollExtent > b.position.maxScrollExtent ? a : b,
          );
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(scroll.position.pixels, scroll.position.maxScrollExtent);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(answer, broadcast ? isNull : isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  // Whoever pastes to run it presses Enter without reading: not over what
  // they could not see when they copied it.
  for (final (text, pastes) in [
    ('echo one\necho two', true),
    ('echo one\u00adtwo', false),
    ('echo one\necho \u{e0041}two', false),
  ]) {
    testWidgets('Enter ${pastes ? 'pastes' : 'does not paste'} '
        '${text.runes.toList()}', (tester) async {
      bool? answer;
      await tester.pumpWidget(
        _app(
          (context) => TextButton(
            onPressed: () async => answer = await confirmPaste(context, text),
            child: const Text('open'),
          ),
        ),
      );
      final paste = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(paste).style?.backgroundColor?.resolve({}),
        pastes ? isNull : OwThemes.grafito.colors.warn,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(answer, pastes);
      // On purpose, always.
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(paste);
      await tester.pumpAndSettle();
      expect(answer, isTrue);
    });
  }

  testWidgets('broadcast keeps cancel, only here and all choices', (
    tester,
  ) async {
    bool? answer;
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () async => answer = await confirmBroadcastPaste(
            context,
            'echo one\necho two',
            here: 'local',
            names: ['local', 'server'],
          ),
          child: const Text('open'),
        ),
      ),
    );
    for (final all in [false, true]) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (all) {
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(FilledButton),
          ),
        );
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      await tester.pumpAndSettle();
      expect(answer, all);
    }
  });

  testWidgets('broadcast: Enter pastes nowhere what hides characters', (
    tester,
  ) async {
    bool? answer = true;
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () async => answer = await confirmBroadcastPaste(
            context,
            'echo one\u00adtwo',
            here: 'local',
            names: ['local', 'server'],
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(answer, isNull);
  });
}
