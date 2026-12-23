// The keyboard in the SFTP panes: what a text field in them, or a dialog
// over them, keeps for itself.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/sftp/sftp_controller.dart';
import 'package:openward/sftp/sftp_view.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/terminal/keys.dart' show isApple;

import 'fakes.dart';
import 'sftp_fakes.dart';

/// The system the test runs on, whose shortcuts the panes use too.
final _here = TargetPlatformVariant.only(
  isApple ? TargetPlatform.macOS : TargetPlatform.linux,
);

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  late SftpOpenWard app;
  late ProviderContainer container;
  late SftpController c;

  Future<void> open(WidgetTester tester, {Widget? beside}) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    app = SftpOpenWard()
      ..server.write('/home/demo/there.txt', 'x')
      ..server.write('/home/demo/two.txt', 'x');
    container = fakeContainer(app);
    c = openSftpTab(container);
    final view = SftpView(controller: c);
    await tester.pumpWidget(
      sftpApp(
        container,
        beside == null
            ? view
            : Column(
                children: [
                  beside,
                  Expanded(child: view),
                ],
              ),
      ),
    );
    // Connecting never settles: it moves.
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Connects, and shows the server's side.
  Future<void> connect(WidgetTester tester) async {
    app.sftpEvents.add(event(SessionEventKind.connected));
    await tester.pumpAndSettle();
    expect(c.remote.path, '/home/demo');
  }

  Future<void> withCommand(WidgetTester tester, LogicalKeyboardKey key) async {
    final mod = isApple
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(mod);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(mod);
    await tester.pump();
  }

  EditableText fieldOf(WidgetTester tester, Finder at) => tester.widget(
    find.descendant(of: at, matching: find.byType(EditableText)),
  );

  group('with the cursor in the filter', () {
    final filter = find.byKey(const ValueKey('local.filter'));

    Future<TextEditingController> typed(WidgetTester tester) async {
      await open(tester);
      await connect(tester);
      c.local.click('here.txt');
      await tester.tap(filter);
      await tester.enterText(filter, 'here');
      await tester.pump();
      return fieldOf(tester, filter).controller;
    }

    testWidgets('Backspace and Delete edit it', (tester) async {
      final text = await typed(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(c.local.path, '/home/me', reason: 'it does not go up');
      expect(text.text, 'her');
      text.selection = const TextSelection.collapsed(offset: 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(text.text, 'er');
    });

    testWidgets('Enter is its own: it copies nothing', (tester) async {
      await typed(tester);
      final taken = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty, reason: 'the selected file is not copied');
      expect(taken, isFalse, reason: 'the text field gets it');
      // As the platform tells the field.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
    });

    testWidgets('⌘A selects its text, not the files', (tester) async {
      final text = await typed(tester);
      c.local.setFilter('');
      await tester.pump();
      await tester.enterText(filter, 'e');
      c.local.selected.clear();
      await withCommand(tester, LogicalKeyboardKey.keyA);
      expect(c.local.selected.isEmpty, isTrue);
      expect(
        text.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
    }, variant: _here);

    testWidgets('the arrows still move among the files, and Esc clears it', (
      tester,
    ) async {
      final text = await typed(tester);
      await tester.enterText(filter, 'e');
      c.local.click('here.txt');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(c.local.cursor, 'here.txt');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(text.text, isEmpty);
      expect(c.local.visible, hasLength(2));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(c.local.cursor, 'docs');
    });
  });

  group('with the cursor in the password card', () {
    Future<TextEditingController> asked(WidgetTester tester) async {
      await open(tester);
      await connect(tester);
      c.remote.click('there.txt');
      app.sftpEvents.add(
        event(
          SessionEventKind.prompt,
          prompt: PromptView(
            id: BigInt.one,
            kind: PromptKind.password,
            label: 'web-1',
            host: '10.0.0.1',
            port: 22,
            user: 'demo',
            algorithm: '',
            fingerprint: '',
            key: '',
            inDoubt: false,
            name: '',
            instructions: '',
            questions: const [],
            retry: false,
            knownTypes: const [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.obscureText,
      );
      await tester.enterText(field, 'secret');
      await tester.pump();
      return fieldOf(tester, field).controller;
    }

    testWidgets('Backspace and ⌘A are its own, and Enter sends it', (
      tester,
    ) async {
      final text = await asked(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo', reason: 'it does not go up');
      expect(text.text, 'secre');
      await withCommand(tester, LogicalKeyboardKey.keyA);
      expect(c.remote.selected.length, 1);
      expect(
        text.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
      );
      final taken = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(taken, isFalse, reason: 'the text field gets it');
      expect(app.calls, isEmpty, reason: 'the selected file is not copied');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(app.calls, ['answer 1']);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
    }, variant: _here);
  });

  group('news from the connection', () {
    /// A keepalive answered: the controller tells everyone.
    Future<void> news(WidgetTester tester) async {
      app.sftpEvents.add(
        event(
          SessionEventKind.health,
          health: HealthView(stalled: false, silentMs: BigInt.zero, rttMs: 12),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('leave the keyboard in an open dialog', (tester) async {
      await open(tester);
      await connect(tester);
      c.local.click('here.txt');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      final name = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(name).focusNode.hasFocus, isTrue);
      await news(tester);
      expect(tester.widget<EditableText>(name).focusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(c.local.path, '/home/me', reason: 'nothing reaches the pane');
      // Closed, the keyboard is the pane's again.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
    });

    testWidgets('leave the keyboard in a field beside the panes', (
      tester,
    ) async {
      final search = FocusNode(debugLabel: 'host search');
      addTearDown(search.dispose);
      await open(tester, beside: TextField(focusNode: search));
      await connect(tester);
      search.requestFocus();
      await tester.pumpAndSettle();
      expect(search.hasFocus, isTrue);
      await news(tester);
      expect(search.hasFocus, isTrue);
    });
  });

  testWidgets('Tab takes the keyboard to the other side', (tester) async {
    await open(tester);
    await connect(tester);
    expect(c.active, Side.local);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(c.active, Side.remote);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(c.remote.cursor, 'there.txt');
    expect(c.local.cursor, isNull);
  });
}
