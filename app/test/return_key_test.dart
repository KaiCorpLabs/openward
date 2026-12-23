// The keyboard on the screen: its Return is one Enter for the program.
//
// The engine decides what a Return does by what the input asks for. On iOS
// (`FlutterTextInputPlugin.mm`, `shouldChangeTextInRange`) and on macOS
// (`insertNewline:`), a multiline input with the `newline` action hears the
// action and also gets the line break; with any other, only the action.
import 'package:flutter/material.dart';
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
      sent.add(hidUsage == Hid.enter ? '<Enter>' : '<$hidUsage>');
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

void main() {
  tearDown(() => Device.debugMobile = null);

  testWidgets('one Return is one Enter', (tester) async {
    Device.debugMobile = true;
    final core = _Core();
    final c = TerminalController(app: core, label: 'web-1');
    final session = c.session as _Session;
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
    final input = tester.testTextInput;
    expect(input.hasAnyClients, isTrue);

    /// The keyboard adds [text] to what the input holds.
    Future<void> type(String text) async {
      final now = input.editingState!['text'] as String;
      input.updateEditingValue(
        TextEditingValue(
          text: '$now$text',
          selection: TextSelection.collapsed(offset: now.length + text.length),
        ),
      );
      await tester.pump();
    }

    /// As the engine does (above).
    Future<void> pressReturn() async {
      final asked = input.setClientArgs!;
      final action = TextInputAction.values.firstWhere(
        (a) => '$a' == asked['inputAction'],
      );
      final kind = (asked['inputType'] as Map)['name'];
      await input.receiveAction(action);
      if (kind == 'TextInputType.multiline' &&
          action == TextInputAction.newline) {
        await type('\n');
      }
      await tester.pump();
    }

    await type('l');
    await type('s');
    await pressReturn();
    expect(session.sent, ['l', 's', '<Enter>']);

    // Two are two, and an answer in between keeps its place.
    await pressReturn();
    await type('n');
    await pressReturn();
    expect(session.sent.skip(3), ['<Enter>', 'n', '<Enter>']);

    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  });
}
