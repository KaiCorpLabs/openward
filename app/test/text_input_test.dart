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
import 'package:openward/core/platform.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/terminal/controller.dart';
import 'package:openward/terminal/keys.dart';
import 'package:openward/terminal/terminal_pane.dart';
import 'package:openward/ui/themes.dart';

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

class _Core extends FakeOpenWard {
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

  final _asked = <(TextEditingValue, Completer<void>)>[];
  final _unanswered = <Completer<void>>[];

  Future<Object?> _call(MethodCall call) async {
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

  /// `deleteBackward`: with nothing before the cursor, nothing is said.
  Future<void> delete() async {
    if (text.isEmpty) return;
    text = String.fromCharCodes(text.runes.toList()..removeLast());
    await _tell();
  }

  /// `updateEditingState`: all of the text, not what changed.
  Future<void> _tell() => _messenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(
      MethodCall('TextInputClient.updateEditingState', [
        _client,
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
          composing: _composing == null
              ? TextRange.empty
              : TextRange(start: _composing!, end: text.length),
        ).toJSON(),
      ]),
    ),
    (_) {},
  );
}

void main() {
  tearDown(() => Device.debugMobile = null);

  /// A terminal with the keyboard up, and [body] at the keyboard.
  void keyboardTest(
    String name,
    Future<void> Function(_Engine engine, List<String> sent) body,
  ) {
    testWidgets(name, (tester) async {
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
    });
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

  keyboardTest('whole words, as from dictation', (engine, sent) async {
    await engine.type('c');
    await engine.rest();
    await engine.type('cat file');
    await engine.type(' other');
    expect(sent, ['c', 'cat file', ' other']);
  });
}
