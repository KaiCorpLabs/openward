// What a terminal asks of the selected text (TM-115): a long history takes a
// while to go through, on the thread that draws, so only copying it may.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/terminal/controller.dart';
import 'package:openward/terminal/terminal_pane.dart';

import 'measure.dart';
import 'phone.dart';

/// Something is selected in it, until it is cleared.
class _Session extends PhoneSession {
  /// Times that the selected text was asked for.
  int texts = 0;
  bool selected = true;

  @override
  bool hasSelection() => selected;

  @override
  String? selectionText() {
    texts++;
    return selected ? 'the output' : null;
  }

  @override
  void clearSelection() => selected = false;
}

class _Core extends PhoneCore {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = _Session();
    sessions.add(s);
    return s;
  }
}

void main() {
  setUpAll(initPhone);

  const at = Offset(100, 100);

  Future<_Session> open(WidgetTester tester) async {
    final core = _Core();
    final c = TerminalController(app: core, label: 'web-1');
    await startPhone(
      tester,
      phoneContainer(core),
      home: Scaffold(body: TerminalPane(controller: c)),
    );
    return c.session as _Session;
  }

  Future<void> rightClick(WidgetTester tester) async {
    await tester.tapAt(
      at,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  PopupMenuItem<VoidCallback> item(WidgetTester tester, String text) =>
      tester.widget(
        find.ancestor(
          of: find.text(text),
          matching: find.byType(PopupMenuItem<VoidCallback>),
        ),
      );

  testWidgets('the menu knows of the selection, and copying takes its text', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final session = await open(tester);

    await rightClick(tester);
    expect(item(tester, 'Copiar').enabled, isTrue);
    expect(item(tester, 'Quitar la selección').enabled, isTrue);
    final toOpen = session.texts;
    measured(
      'TM-115',
      'times the selected text is made to open the menu',
      toOpen,
    );
    expect(toOpen, 0);

    await tester.tap(find.text('Copiar'));
    await tester.pumpAndSettle();
    expect(copied, ['the output']);
    expect(session.texts - toOpen, 1);

    session.selected = false;
    await rightClick(tester);
    expect(item(tester, 'Copiar').enabled, isFalse);
    expect(item(tester, 'Quitar la selección').enabled, isFalse);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await endPhone(tester);
  });

  testWidgets('a tap clears the selection, and the next opens the keyboard', (
    tester,
  ) async {
    final session = await open(tester);
    // It comes with the focus: away, to see what brings it.
    tester.testTextInput.hide();
    await tester.tapAt(at, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(session.selected, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    measured(
      'TM-115',
      'times the selected text is made to clear it with a tap',
      session.texts,
    );
    expect(session.texts, 0);

    await tester.tapAt(at, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await endPhone(tester);
  });
}
