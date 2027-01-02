// What the terminal sends when the keyboard is faster than the clearing of
// the input: every key once, whatever the engine still holds.
//
// The terminal keeps nothing in the engine's text field: after each edit it
// asks for it to be cleared. The edit arrives at once, but the clearing
// waits its turn in the engine's main thread
// (`platform_message_handler_ios.mm`, `dispatch_async`), and so does the
// answer that says it is done. Two edits in the same turn (two thumbs at
// once, a hardware keyboard while the app is busy) come one on top of the
// other.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/keys.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/frame.dart' as frame;
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

/// A session that keeps what goes to the program, with no screen.
class _Session extends FakeSession {
  final sent = <String>[];

  @override
  bool key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
  }) {
    if (kind == KeyKind.down) {
      sent.add(hidUsage == Hid.backspace ? '<BS>' : '<$hidUsage>');
    }
    return true;
  }

  @override
  void text({required String text}) => sent.add(text);

  @override
  TermFrame? poll() => null;

  /// The rest (the size, the theme, the focus) is nothing to this test.
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Core extends FakeVaelik {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) => _Session();
}

/// The engine's side of the text field. What the terminal asks for waits
/// until [land], and its answer until [answer], as in the main thread.
class _Engine {
  _Engine(this._tester) {
    _messenger.setMockMethodCallHandler(SystemChannels.textInput, _call);
  }

  final WidgetTester _tester;
  TestDefaultBinaryMessenger get _messenger =>
      _tester.binding.defaultBinaryMessenger;

  int? _client;
  String text = '';

  /// Where the text being composed starts; it ends with the text.
  int? _composing;

  /// What the terminal asked for, in order.
  final calls = <String>[];

  final _asked = <(TextEditingValue, Completer<void>)>[];
  final _unanswered = <Completer<void>>[];

  Future<Object?> _call(MethodCall call) async {
    calls.add(call.method.replaceFirst('TextInput.', ''));
    switch (call.method) {
      case 'TextInput.setClient':
        _client = (call.arguments as List)[0] as int;
      case 'TextInput.setEditingState':
        final done = Completer<void>();
        final state = (call.arguments as Map).cast<String, dynamic>();
        _asked.add((TextEditingValue.fromJSON(state), done));
        await done.future;
    }
    return null;
  }

  /// The main thread gets to what the terminal asked for.
  void land() {
    for (final (value, done) in _asked) {
      text = value.text;
      _composing = null;
      _unanswered.add(done);
    }
    _asked.clear();
  }

  /// The terminal hears that it was done.
  Future<void> answer() async {
    for (final done in _unanswered) {
      done.complete();
    }
    _unanswered.clear();
    await _tester.pump();
  }

  /// Time enough for everything.
  Future<void> rest() async {
    await _tester.pump(const Duration(milliseconds: 1));
    while (_asked.isNotEmpty || _unanswered.isNotEmpty) {
      land();
      await answer();
    }
  }

  /// `insertText:`, which takes the place of what was being composed.
  Future<void> type(String typed) {
    text = text.substring(0, _composing ?? text.length) + typed;
    _composing = null;
    return _tell();
  }

  /// `setMarkedText:`.
  Future<void> compose(String marked) {
    final from = _composing ?? text.length;
    text = text.substring(0, from) + marked;
    _composing = from;
    return _tell();
  }

  /// A key of the Korean keyboard of iOS, as the simulator's does it, all in
  /// one turn. With [last] before the cursor, it selects it and the
  /// character before it, deletes both, inserts that character again and
  /// then [made]. Without it, it types the [key] alone. Nothing is marked as
  /// being composed.
  Future<void> rewrite(String last, String key, String made) async {
    if (!text.endsWith(last)) return type(key);
    final from = text.length - last.length - 1;
    final before = text[from];
    await _tell(from: from);
    text = text.substring(0, from);
    await _tell();
    await type(before);
    await type(made);
  }

  TerminalPaneState get pane => _tester.state(find.byType(TerminalPane));

  /// `deleteBackward`: with nothing before the cursor, nothing is said.
  Future<void> delete() async {
    if (text.isEmpty) return;
    text = String.fromCharCodes(text.runes.toList()..removeLast());
    await _tell();
  }

  /// `onConnectionClosed`: the system takes the keyboard away.
  Future<void> close() => _messenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(
      MethodCall('TextInputClient.onConnectionClosed', [_client]),
    ),
    (_) {},
  );

  /// `updateEditingState`: all of the text, not what changed, with what is
  /// selected [from] there to the end.
  Future<void> _tell({int? from}) => _messenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(
      MethodCall('TextInputClient.updateEditingState', [
        _client,
        TextEditingValue(
          text: text,
          selection: TextSelection(
            baseOffset: from ?? text.length,
            extentOffset: text.length,
          ),
          composing: _composing == null
              ? TextRange.empty
              : TextRange(start: _composing!, end: text.length),
        ).toJSON(),
      ]),
    ),
    (_) {},
  );
}

/// A screen with nothing but the cursor: what is composed goes there.
frame.TermFrame _withCursor() => frame.TermFrame(
  full: true,
  cols: 20,
  rows: 3,
  cursor: const frame.TermCursor(
    row: 0,
    col: 0,
    shape: frame.CursorShape.beam,
    visible: true,
  ),
  displayOffset: 0,
  lines: const [],
);

void main() {
  tearDown(() {
    Device.debugMobile = null;
    Device.debugKeyboardRewrites = null;
  });

  /// A terminal with the keyboard up, and [body] at the keyboard: where
  /// Korean is written over (iOS) and where it is not, or just where
  /// [rewrites] says.
  void keyboardTest(
    String name,
    Future<void> Function(_Engine engine, List<String> sent) body, {
    bool? rewrites,
  }) {
    final variant = ValueVariant({
      ?rewrites,
      if (rewrites == null) ...{true, false},
    });
    testWidgets(name, (tester) async {
      Device.debugMobile = true;
      Device.debugKeyboardRewrites = variant.currentValue;
      final core = _Core();
      final c = TerminalController(app: core, label: 'web-1');
      final engine = _Engine(tester);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fakeContainer(core),
          child: MaterialApp(
            theme: materialTheme(OwThemes.grafito),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: TerminalPane(controller: c, autofocus: true)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await engine.rest();

      await body(engine, (c.session as _Session).sent);

      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await tester.pump(const Duration(minutes: 2));
    }, variant: variant);
  }

  keyboardTest('one key at a time', (engine, sent) async {
    for (final key in 'hello  l'.split('')) {
      await engine.type(key);
      await engine.rest();
    }
    expect(sent, 'hello  l'.split(''));
  });

  keyboardTest('keys faster than the clearing go once', (engine, sent) async {
    for (final key in 'cat -A'.split('')) {
      await engine.type(key);
    }
    expect(sent, 'cat -A'.split(''));

    // And so do the next ones, after it and in another burst.
    await engine.rest();
    await engine.type('l');
    await engine.type('l');
    expect(sent.skip(6), ['l', 'l']);
  });

  keyboardTest('a key between the clearing and its answer', (
    engine,
    sent,
  ) async {
    for (final typed in ['tt', 't', 't', 'cat', 'c', '  ', ' ']) {
      await engine.type(typed);
      engine.land();
    }
    expect(sent, ['tt', 't', 't', 'cat', 'c', '  ', ' ']);
    await engine.answer();
    await engine.type('x');
    expect(sent.last, 'x');
  });

  keyboardTest('Backspace in a burst deletes once', (engine, sent) async {
    await engine.type('l');
    await engine.type('a');
    await engine.delete();
    await engine.type('s');
    expect(sent, ['l', 'a', '<BS>', 's']);

    // With nothing typed there is always something to delete.
    await engine.rest();
    sent.clear();
    for (var i = 0; i < 5; i++) {
      await engine.delete();
      await engine.delete();
      await engine.rest();
    }
    expect(sent, List.filled(10, '<BS>'));

    // An emoji is one character, as the program counts it.
    sent.clear();
    await engine.type('😀');
    await engine.delete();
    expect(sent, ['😀', '<BS>']);
  });

  keyboardTest('a character changed for another in one turn', (
    engine,
    sent,
  ) async {
    await engine.type('e');
    await engine.rest();
    await engine.delete();
    await engine.type('é');
    await engine.rest();
    await engine.delete();
    await engine.type('è');
    expect(sent, ['e', '<BS>', 'é', '<BS>', 'è']);
  });

  keyboardTest('a composition goes when it is done', (engine, sent) async {
    // With the clearing late and with it on time.
    for (final rest in [() async {}, engine.rest]) {
      sent.clear();
      await engine.type('a');
      await rest();
      await engine.compose('n');
      await engine.compose('ni');
      expect(sent, ['a']);
      await engine.type('你');
      // Linux says it again when the composition ends.
      await engine.type('');
      await rest();
      await engine.compose('´');
      await engine.type('á');
      await rest();
      expect(sent, ['a', '你', 'á']);
      await engine.rest();
    }
  });

  /// What the engine hears when the terminal takes the keyboard.
  const opening = [
    'setClient',
    'setEditingState',
    'show',
    'setEditableSizeAndTransform',
    'setStyle',
    'setCaretRect',
    'setMarkedTextRect',
  ];

  keyboardTest('a composition goes with the focus, and nobody typed it', (
    engine,
    sent,
  ) async {
    final pane = engine.pane;
    pane.widget.controller.currentRenderer!.apply(_withCursor());
    await engine.compose('ni');
    await engine.rest();
    expect(find.text('ni'), findsOneWidget);

    engine.calls.clear();
    pane.focusNode.unfocus();
    await engine.rest();
    expect(find.text('ni'), findsNothing);
    expect(engine.calls, ['clearClient', 'hide']);
    expect(sent, isEmpty);

    // Back: it starts again, with nothing of before.
    engine.calls.clear();
    pane.focusNode.requestFocus();
    await engine.rest();
    expect(engine.calls, opening);
    await engine.type('a');
    await engine.rest();
    await engine.delete();
    expect(sent, ['a', '<BS>']);
  });

  keyboardTest('and with the keyboard that the system takes away', (
    engine,
    sent,
  ) async {
    final controller = engine.pane.widget.controller;
    controller.currentRenderer!.apply(_withCursor());
    await engine.compose('ni');
    await engine.rest();
    expect(find.text('ni'), findsOneWidget);

    await engine.close();
    await engine.rest();
    expect(find.text('ni'), findsNothing);
    engine.calls.clear();
    controller.keyBar!.barKeyboard(show: true);
    await engine.rest();
    expect(engine.calls, opening);
    await engine.type('a');
    expect(sent, ['a']);
  });

  // The app's text is twice as big here, and the grid is not.
  testWidgets('a composition is as big as the cells it goes in', (
    tester,
  ) async {
    Device.debugMobile = true;
    final core = _Core();
    final c = TerminalController(app: core, label: 'web-1');
    final engine = _Engine(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fakeContainer(core),
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(body: TerminalPane(controller: c, autofocus: true)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await engine.rest();
    final r = c.currentRenderer!;
    r.apply(_withCursor());
    await engine.compose('ni');
    await tester.pump();
    expect(
      tester.getSize(find.text('ni')).width,
      moreOrLessEquals(r.metrics.width * 2, epsilon: 0.01),
    );
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  });

  keyboardTest('whole words, as from dictation', (engine, sent) async {
    await engine.type('c');
    await engine.rest();
    await engine.type('cat file');
    await engine.type(' other');
    expect(sent, ['c', 'cat file', ' other']);
  });

  keyboardTest('Korean syllables', (engine, sent) async {
    // With time between the keys and without.
    for (final rest in [engine.rest, () async {}]) {
      await engine.type('ㅎ');
      await rest();
      await engine.rewrite('ㅎ', 'ㅏ', '하');
      await rest();
      await engine.rewrite('하', 'ㄴ', '한');
      await rest();
      expect(sent, ['ㅎ', '<BS>', '하', '<BS>', '한']);

      // The last letter goes to the next syllable.
      sent.clear();
      await engine.rewrite('한', 'ㅏ', '하나');
      await rest();
      expect(sent, ['<BS>', '하나']);

      await engine.type(' ');
      await engine.rest();
      sent.clear();
    }
  }, rewrites: true);

  keyboardTest('a syllable is over at anything but Korean', (
    engine,
    sent,
  ) async {
    final idle = engine.text;
    bool cleared() =>
        engine.text.length == idle.length && engine.text.trim() == '';

    for (final end in [' ', '.', '1', 'a', '你', '😀', '\n']) {
      await engine.type('ㅎ');
      await engine.rest();
      expect(engine.text, endsWith('ㅎ'));
      await engine.type(end);
      await engine.rest();
      expect(cleared(), isTrue, reason: 'after "$end"');
    }

    // What goes to the program by other ways: the syllable is no longer
    // what is before the cursor.
    final pane = engine.pane;
    final bar = pane.widget.controller.keyBar!;
    for (final (what, act) in [
      ('a key of the bar', () => bar.barKey(Hid.tab, 0)),
      ('text of the bar', () => bar.barText('/')),
      ('Enter', () => pane.performAction(TextInputAction.newline)),
    ]) {
      await engine.type('ㅎ');
      await engine.rest();
      act();
      await engine.rest();
      expect(cleared(), isTrue, reason: 'after $what');
      sent.clear();
      await engine.rewrite('ㅎ', 'ㅏ', '하');
      await engine.rest();
      expect(sent, ['ㅏ'], reason: 'after $what');
      await engine.type(' ');
      await engine.rest();
    }
  }, rewrites: true);

  keyboardTest('Backspace takes Korean back, then goes on', (
    engine,
    sent,
  ) async {
    for (final key in 'ㅎㅎ'.split('')) {
      await engine.type(key);
      await engine.rest();
    }
    sent.clear();
    for (var i = 0; i < 6; i++) {
      await engine.delete();
      await engine.rest();
    }
    expect(sent, List.filled(6, '<BS>'));
  });

  // Where it does, iOS makes its text replacements with the word.
  keyboardTest('no other letter stays in the engine', (engine, sent) async {
    for (final key in ['a', 'é', 'я', 'あ', if (!Device.keyboardRewrites) 'ㅎ']) {
      await engine.type(key);
      await engine.rest();
      expect(engine.text.trim(), '', reason: 'after $key');
    }
  });
}
