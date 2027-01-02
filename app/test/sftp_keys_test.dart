// The keyboard in the SFTP panes: what a text field in them, or a dialog
// over them, keeps for itself.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/keys.dart' show isApple, macShortcuts;
import 'package:vaelik/l10n/formats.dart' show debugFormatsPlatform;
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/sftp/file_pane_rows.dart' show FileDrag;
import 'package:vaelik/sftp/sftp_controller.dart';
import 'package:vaelik/sftp/sftp_view.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/connection_panels.dart' show ReconnectBanner;
import 'package:vaelik/tabs/tabs.dart' show tabsProvider;
import 'package:vaelik/ui/move_draggable.dart';
import 'package:vaelik/ui/notices.dart' show appMessenger;

import 'fakes.dart';
import 'sftp_fakes.dart';

/// The system the test runs on, whose shortcuts the panes use too.
final _here = TargetPlatformVariant.only(
  isApple ? TargetPlatform.macOS : TargetPlatform.linux,
);

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  late SftpVaelik app;
  late ProviderContainer container;
  late SftpController c;

  /// `window` are shortcuts bound above the panes, as the window's are.
  Future<void> open(
    WidgetTester tester, {
    Widget? beside,
    Map<ShortcutActivator, VoidCallback> window = const {},
  }) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    app = SftpVaelik()
      ..server.write('/home/demo/there.txt', 'x')
      ..server.write('/home/demo/two.txt', 'x');
    container = fakeContainer(app);
    c = openSftpTab(container);
    final view = CallbackShortcuts(
      bindings: window,
      child: SftpView(controller: c),
    );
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

  /// As [connect], with what the server said of itself: from then on there
  /// is where to copy.
  Future<void> ready(WidgetTester tester) async {
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    expect(c.remote.path, '/home/demo');
  }

  /// Presses `key` with `held` down.
  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> held = const [],
  ]) async {
    for (final k in held) {
      await tester.sendKeyDownEvent(k);
    }
    await tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await tester.sendKeyUpEvent(k);
    }
    await tester.pumpAndSettle();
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

  /// What is copied to the clipboard from now on.
  List<String> clipboard(WidgetTester tester) {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return copied;
  }

  /// The keys held to copy a path, with C.
  final pathKeys = isApple
      ? [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.altLeft]
      : [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft];

  /// What a screen reader has been told since the last time.
  List<String> said(WidgetTester tester) => [
    for (final a in tester.takeAnnouncements()) a.message,
  ];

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
      // Empty already, Esc goes back to the files and leaves them chosen.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
      expect(c.local.selected, {'docs'});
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
            inDoubt: null,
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

  group('the line under the panes', () {
    testWidgets('says that the server does not answer', (tester) async {
      await open(tester);
      await ready(tester);
      SessionEvent health({required bool stalled}) => event(
        SessionEventKind.health,
        health: HealthView(
          stalled: stalled,
          silentMs: BigInt.from(stalled ? 5000 : 0),
        ),
      );
      app.sftpEvents.add(health(stalled: true));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Sin respuesta · '), findsOneWidget);
      app.sftpEvents.add(health(stalled: false));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sin respuesta · '), findsNothing);
    }, variant: _here);

    testWidgets('offers to review a key that changed once it had connected', (
      tester,
    ) async {
      await open(tester);
      await ready(tester);
      app.sftpEvents.add(keyChanged());
      await tester.pumpAndSettle();
      expect(find.textContaining('SHA256:'), findsNothing);
      await tester.tap(find.text('Revisar la clave…'));
      await tester.pumpAndSettle();
      expect(find.text('SHA256:received'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancelar'));
      await tester.pumpAndSettle();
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

  Finder row(Side side, String name) =>
      find.byKey(ValueKey('${side.name}.row.$name'));

  /// Whether the keyboard is in the place whose node goes by `label`.
  bool within(String label) {
    final at = FocusManager.instance.primaryFocus!;
    return [at, ...at.ancestors].any((n) => n.debugLabel == label);
  }

  bool onList() =>
      FocusManager.instance.primaryFocus?.debugLabel == 'file pane';

  /// A folder the server answers for, with another of the same name in it.
  void nested() => app.server
    ..write('/home/demo/logs/app.log', 'x')
    ..write('/home/demo/logs/logs/old.log', 'x');

  group('the folder changes with a question open', () {
    Future<void> selected(WidgetTester tester) async {
      await open(tester);
      nested();
      await ready(tester);
      c.focus(Side.remote);
      c.remote.click('logs');
      await tester.pumpAndSettle();
    }

    /// The listing of a folder asked for before comes now.
    Future<void> arrive(WidgetTester tester) async {
      await c.remote.open('/home/demo/logs');
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo/logs');
    }

    testWidgets('what is deleted is what was asked about', (tester) async {
      await selected(tester);
      await press(tester, LogicalKeyboardKey.delete);
      expect(find.text('¿Eliminar logs?'), findsOneWidget);
      await arrive(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
      await tester.pumpAndSettle();
      expect(app.server.removed, ['/home/demo/logs']);
      expect(c.remote.path, '/home/demo/logs', reason: 'nobody left it');
    });

    testWidgets('what is renamed too', (tester) async {
      await selected(tester);
      await press(tester, LogicalKeyboardKey.f2);
      await arrive(tester);
      await tester.enterText(find.byKey(const ValueKey('name.field')), 'old');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Renombrar'));
      await tester.pumpAndSettle();
      expect(app.server.renamed, [('/home/demo/logs', '/home/demo/old')]);
    });

    testWidgets('and what a menu opened before is for', (tester) async {
      await selected(tester);
      await tester.tap(row(Side.remote, 'logs'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await arrive(tester);
      await tester.tap(find.text('Eliminar…'));
      await tester.pumpAndSettle();
      expect(find.text('¿Eliminar logs?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
      await tester.pumpAndSettle();
      expect(app.server.removed, ['/home/demo/logs']);
    });

    testWidgets('a new folder goes where it was asked for', (tester) async {
      await selected(tester);
      await tester.tap(find.byKey(const ValueKey('remote.newFolder')));
      await tester.pumpAndSettle();
      await arrive(tester);
      await tester.enterText(find.byKey(const ValueKey('name.field')), 'new');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Crear'));
      await tester.pumpAndSettle();
      expect(app.server.isFolder('/home/demo/new'), isTrue);
      expect(app.server.isFolder('/home/demo/logs/new'), isFalse);
      expect(c.remote.selected, isEmpty, reason: 'it is not in this one');
    });

    testWidgets('and a copy that ends does not undo a way in', (tester) async {
      await selected(tester);
      final wait = app.server.slow['/home/demo/logs'] = Completer();
      final going = c.remote.open('/home/demo/logs');
      app.server.write('/home/demo/here.txt', 'x');
      await c.copy(
        Side.local,
        [c.local.pathOf('here.txt')],
        '/home/demo',
        server: 'web-1',
        ask: (_) async => null,
      );
      await tester.pump(const Duration(milliseconds: 100));
      wait.complete();
      await going;
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo/logs');
    });
  });

  testWidgets('a closed tab asks nothing more of its server', (tester) async {
    await open(tester);
    await ready(tester);
    final wait = app.server.slow['/home/demo/private'] = Completer();
    app.server.denied.add('/home/demo/private');
    final going = c.remote.open('/home/demo/private');
    // A copy into the folder on view ends: it is to be listed again.
    await c.remote.refreshAt('/home/demo');
    container.read(tabsProvider.notifier).closeConnection(c);
    await tester.pumpWidget(sftpApp(container, const Text('elsewhere')));
    expect(c.isDisposed, isTrue);
    wait.complete();
    expect(await going, Opened.failed);
    // And another one, or what was asked in a question.
    await c.remote.refreshAt('/home/demo');
  });

  testWidgets('a name that hides something is marked in the questions', (
    tester,
  ) async {
    const name = 'factura\u202Efdp.exe', shown = 'factura⟨RLO⟩fdp.exe';
    await open(tester);
    app.server.write('/home/demo/$name', 'x');
    await ready(tester);
    c.focus(Side.remote);
    c.remote.click(name);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.delete);
    expect(find.text('¿Eliminar $shown?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.f2);
    expect(find.text('Renombrar $shown'), findsOneWidget);
    final field = fieldOf(tester, find.byKey(const ValueKey('name.field')));
    expect(field.controller.text, name, reason: 'what is edited is the name');
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    await withCommand(tester, LogicalKeyboardKey.keyI);
    await tester.pumpAndSettle();
    expect(find.text('Permisos de $shown'), findsOneWidget);
  }, variant: _here);

  testWidgets('why a folder was not made stays until it is closed', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    await tester.tap(find.byKey(const ValueKey('remote.newFolder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('name.field')),
      'there.txt',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Crear'));
    await tester.pumpAndSettle();
    final notice = find.byType(SnackBar);
    expect(notice, findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    await tester.tap(
      find.descendant(of: notice, matching: find.byIcon(Icons.close)),
    );
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  }, variant: _here);

  testWidgets('the button under a side is as tall as it says for a mouse', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    final copy = find.byKey(const ValueKey('remote.copy'));
    expect(tester.getSize(copy).height, greaterThanOrEqualTo(28));
  }, variant: _here);

  testWidgets('a new name starts with the old one selected, without its '
      'extension', (tester) async {
    await open(tester);
    await ready(tester);
    c.focus(Side.remote);
    c.remote.click('two.txt');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.f2);
    final field = fieldOf(tester, find.byKey(const ValueKey('name.field')));
    expect(
      field.controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 3),
    );
  }, variant: _here);

  group('from the list', () {
    /// Copies what is selected, on this side.
    List<String> uploads(List<String> names) => [
      for (final name in names) 'upload ${c.local.pathOf(name)}',
    ];

    testWidgets('Enter copies all that is selected', (tester) async {
      await open(tester);
      await ready(tester);
      await withCommand(tester, LogicalKeyboardKey.keyA);
      await press(tester, LogicalKeyboardKey.enter);
      expect(app.calls, uploads(['docs', 'here.txt']));
      expect(c.local.path, '/home/me', reason: 'it opens none of them');
    }, variant: _here);

    testWidgets('held down, it copies once', (tester) async {
      await open(tester);
      await ready(tester);
      c.local.click('here.txt');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      for (var i = 0; i < 3; i++) {
        await tester.pumpAndSettle();
        final taken = await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        expect(taken, isTrue);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.calls, uploads(['here.txt']));
      // The arrows do go on.
      c.local.cursor = null;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      expect(c.local.cursor, 'docs');
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      expect(c.local.cursor, 'here.txt');
    });

    testWidgets('⌘↩ copies a folder', (tester) async {
      await open(tester);
      await ready(tester);
      c.local.click('docs');
      await withCommand(tester, LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.calls, uploads(['docs']));
      expect(c.local.path, '/home/me');
    }, variant: _here);

    testWidgets('with no connection Enter copies nothing', (tester) async {
      await open(tester);
      // Its folder is known, and what it is is not.
      await connect(tester);
      expect(c.connected, isNull);
      c.local.click('here.txt');
      await press(tester, LogicalKeyboardKey.enter);
      expect(app.calls, isEmpty);
    });

    testWidgets('the paths of what is selected are copied, a line each', (
      tester,
    ) async {
      final copied = clipboard(tester);
      await open(tester);
      await ready(tester);
      await press(tester, LogicalKeyboardKey.keyC, pathKeys);
      expect(copied, ['/home/me'], reason: 'with none, the folder\'s');
      copied.clear();
      await withCommand(tester, LogicalKeyboardKey.keyA);
      await press(tester, LogicalKeyboardKey.keyC, pathKeys);
      final all = [c.local.pathOf('docs'), c.local.pathOf('here.txt')];
      expect(copied, [all.join('\n')]);
      // The menu says the keys, and does the same.
      copied.clear();
      await tester.tap(row(Side.local, 'docs'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text(isApple ? '⌘⌥C' : 'Ctrl+Mayús+C'), findsOneWidget);
      await tester.tap(find.text('Copiar las 2 rutas'));
      await tester.pumpAndSettle();
      expect(copied, [all.join('\n')]);
    }, variant: _here);

    testWidgets('with no folder on view the clipboard is left as it is', (
      tester,
    ) async {
      final copied = clipboard(tester);
      await open(tester);
      app.server.denied.add('/home/demo');
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      expect(onList(), isTrue);
      expect(c.remote.path, isEmpty);
      await press(tester, LogicalKeyboardKey.keyC, pathKeys);
      expect(copied, isEmpty);
    }, variant: _here);

    testWidgets('and there is nowhere to make one', (tester) async {
      await open(tester);
      app.server.denied.add('/home/demo');
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      final keys = [
        isApple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ];
      final name = find.byKey(const ValueKey('name.field'));
      await press(tester, LogicalKeyboardKey.keyN, keys);
      expect(name, findsNothing);
      app.server.denied.clear();
      await c.remote.goHome();
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.keyN, keys);
      expect(name, findsOneWidget);
    }, variant: _here);

    testWidgets('hidden files come and go', (tester) async {
      await open(tester);
      app.server.write('/home/demo/.profile', 'x');
      await ready(tester);
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      Future<void> toggle() => isApple
          ? press(tester, LogicalKeyboardKey.period, [
              LogicalKeyboardKey.metaLeft,
              LogicalKeyboardKey.shiftLeft,
            ])
          : press(tester, LogicalKeyboardKey.keyH, [
              LogicalKeyboardKey.controlLeft,
            ]);
      expect(row(Side.remote, '.profile'), findsNothing);
      await toggle();
      expect(row(Side.remote, '.profile'), findsOneWidget);
      await toggle();
      expect(row(Side.remote, '.profile'), findsNothing);
    }, variant: _here);

    testWidgets('and a slash where others have the dot is not theirs', (
      tester,
    ) async {
      final was = macShortcuts;
      addTearDown(() => macShortcuts = was);
      macShortcuts = true;
      var help = 0;
      await open(
        tester,
        window: {const CharacterActivator('/', meta: true): () => help++},
      );
      await ready(tester);
      expect(onList(), isTrue);

      /// The key of the dot on a keyboard of the United States, with ⌘⇧.
      Future<void> press(LogicalKeyboardKey key, String character) async {
        const held = [
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.shiftLeft,
        ];
        for (final k in held) {
          await tester.sendKeyDownEvent(k, platform: 'macos');
        }
        await tester.sendKeyEvent(
          key,
          platform: 'macos',
          character: character,
          physicalKey: PhysicalKeyboardKey.period,
        );
        for (final k in held.reversed) {
          await tester.sendKeyUpEvent(k, platform: 'macos');
        }
        await tester.pumpAndSettle();
      }

      // A Spanish one: with Shift it writes a colon.
      await press(LogicalKeyboardKey.colon, ':');
      expect(c.local.showHidden, isTrue);
      expect(help, 0);
      // A French one: the key says one thing or the other.
      await press(LogicalKeyboardKey.slash, '/');
      await press(LogicalKeyboardKey.colon, '/');
      expect(c.local.showHidden, isTrue);
      expect(help, 2);
    });

    testWidgets('the menu opens on the row, and Enter picks', (tester) async {
      await open(tester);
      await ready(tester);
      for (final (key, held) in [
        (LogicalKeyboardKey.contextMenu, <LogicalKeyboardKey>[]),
        (LogicalKeyboardKey.f10, [LogicalKeyboardKey.shiftLeft]),
      ]) {
        app.calls.clear();
        c.local.selected.clear();
        c.local.cursor = 'here.txt';
        await press(tester, key, held);
        final first = find.text('Subir a web-1');
        expect(first, findsOneWidget, reason: key.debugName);
        expect(c.local.selected, {'here.txt'}, reason: 'as a right click');
        final at = tester.getRect(row(Side.local, 'here.txt'));
        final menu = tester.getRect(first);
        expect(menu.top, greaterThanOrEqualTo(at.bottom - 1));
        expect(menu.top, lessThan(at.bottom + 40));
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, LogicalKeyboardKey.enter);
        expect(first, findsNothing);
        expect(app.calls, uploads(['here.txt']), reason: key.debugName);
        expect(onList(), isTrue);
      }
    });

    testWidgets('the window\'s shortcuts get through', (tester) async {
      final heard = <String>[];
      const meta = LogicalKeyboardKey.metaLeft;
      const control = LogicalKeyboardKey.controlLeft;
      const shift = LogicalKeyboardKey.shiftLeft;
      const alt = LogicalKeyboardKey.altLeft;
      final cmd = isApple ? meta : control;
      final bound = {
        'lock': (LogicalKeyboardKey.keyL, [meta]),
        'lock, on a PC': (LogicalKeyboardKey.keyL, [control, alt]),
        'the next tab': (LogicalKeyboardKey.tab, [control]),
        'the tab before': (LogicalKeyboardKey.tab, [control, shift]),
        'maximize': (LogicalKeyboardKey.enter, [cmd, shift]),
        'the logs': (LogicalKeyboardKey.keyR, [cmd, shift]),
        if (!isApple) 'the sidebar': (LogicalKeyboardKey.keyL, [cmd, shift]),
        'the hosts': (LogicalKeyboardKey.keyH, [cmd, shift]),
      };
      await open(
        tester,
        window: {
          for (final MapEntry(key: name, value: (key, held)) in bound.entries)
            SingleActivator(
              key,
              meta: held.contains(meta),
              control: held.contains(control),
              shift: held.contains(shift),
              alt: held.contains(alt),
            ): () =>
                heard.add(name),
        },
      );
      await ready(tester);
      c.local.click('here.txt');
      await tester.pumpAndSettle();
      for (final (key, held) in bound.values) {
        expect(onList(), isTrue);
        await press(tester, key, held);
      }
      expect(heard, bound.keys);
      expect(app.calls, isEmpty);
    }, variant: _here);

    testWidgets('they go by the profile chosen, and so do their names', (
      tester,
    ) async {
      final was = macShortcuts;
      addTearDown(() => macShortcuts = was);
      await open(tester);
      await ready(tester);
      macShortcuts = !was;
      c.local.setFilter('');
      await tester.pumpAndSettle();
      expect(find.text(was ? 'Ctrl+F' : '⌘F'), findsWidgets);
      await press(tester, LogicalKeyboardKey.keyF, [
        was ? LogicalKeyboardKey.controlLeft : LogicalKeyboardKey.metaLeft,
      ]);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file filter');
    }, variant: _here);

    testWidgets('a row has its name, and what it is in is not pressed', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      await ready(tester);
      for (final (side, name) in [
        (Side.local, 'here.txt'),
        (Side.remote, 'there.txt'),
      ]) {
        final node = tester.getSemantics(row(side, name));
        expect(node.label, contains(name));
        for (var up = node.parent; up != null; up = up.parent) {
          expect(
            up.getSemanticsData().hasAction(SemanticsAction.tap),
            isFalse,
            reason: '$up',
          );
        }
      }
      semantics.dispose();
    });

    testWidgets('a row says whether it is selected', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      await ready(tester);
      final here = row(Side.local, 'here.txt');
      expect(tester.getSemantics(here), isSemantics(isSelected: false));
      c.local.click('here.txt');
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(here),
        isSemantics(isSelected: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('a screen reader chooses one as a click does', (tester) async {
      await open(tester);
      await ready(tester);
      c.local.click('here.txt');
      await tester.pumpAndSettle();
      expect(onList(), isTrue);
      expect(c.active, Side.local);

      Future<void> choose(Side side, String name) async {
        final node = tester.getSemantics(row(side, name));
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pumpAndSettle();
      }

      await choose(Side.remote, 'there.txt');
      expect(c.remote.selected, {'there.txt'});
      expect(c.active, Side.remote);
      expect(onList(), isTrue);
      // The keys are for it now.
      await press(tester, LogicalKeyboardKey.f2);
      expect(find.text('Renombrar there.txt'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      // From the header too.
      await press(tester, LogicalKeyboardKey.f6);
      expect(onList(), isFalse);
      await choose(Side.remote, 'two.txt');
      expect(onList(), isTrue);
      expect(c.remote.selected, {'two.txt'});
    });

    testWidgets('a screen reader says the row the arrows reach', (
      tester,
    ) async {
      await open(tester);
      app.server.write('/home/demo/zeta\u202Efdp.exe', 'x');
      await ready(tester);
      said(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(said(tester), ['docs']);
      const shift = [LogicalKeyboardKey.shiftLeft];
      await press(tester, LogicalKeyboardKey.arrowDown, shift);
      expect(said(tester), ['here.txt, 2 seleccionados']);
      await press(tester, LogicalKeyboardKey.arrowUp, shift);
      expect(said(tester), ['docs, 1 seleccionado']);
      // Held down, where it starts and where it stops.
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      expect(said(tester), isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      expect(said(tester), ['there.txt']);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      expect(said(tester), ['zeta⟨RLO⟩fdp.exe']);
    });

    testWidgets('or that there is none to reach', (tester) async {
      await open(tester);
      await ready(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(c.local.cursor, 'docs');
      final filter = find.byKey(const ValueKey('local.filter'));
      await tester.enterText(filter, 'zz');
      await tester.pumpAndSettle();
      expect(find.text('Nada coincide con «zz»'), findsOneWidget);
      said(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(said(tester), ['Nada coincide con «zz»']);
    });

    testWidgets('and with none, nothing is said', semanticsEnabled: false, (
      tester,
    ) async {
      await open(tester);
      await ready(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(c.local.cursor, 'docs');
      expect(said(tester), isEmpty);
    });
  });

  group('out of the list', () {
    final queue = find.text('Ver la cola');
    bool on(WidgetTester tester, Finder button) =>
        Focus.of(tester.element(button)).hasPrimaryFocus;

    testWidgets('F6 goes round header, footer and queue, and back', (
      tester,
    ) async {
      await open(tester);
      await ready(tester);
      c.local.click('here.txt');
      await press(tester, LogicalKeyboardKey.enter);
      expect(queue, findsOneWidget);
      expect(onList(), isTrue);
      final places = {
        'the header': () => within('file pane head'),
        'the footer': () => within('file pane foot'),
        'the queue': () => on(tester, queue),
        'the list': onList,
      };
      for (final MapEntry(key: place, value: there) in places.entries) {
        await press(tester, LogicalKeyboardKey.f6);
        expect(there(), isTrue, reason: place);
        expect(c.active, Side.local);
      }
      for (final MapEntry(key: place, value: there)
          in places.entries.toList().reversed.skip(1)) {
        await press(tester, LogicalKeyboardKey.f6, [
          LogicalKeyboardKey.shiftLeft,
        ]);
        expect(there(), isTrue, reason: '$place, going back');
      }
      // With nothing selected the footer has nowhere to go.
      await press(tester, LogicalKeyboardKey.escape);
      expect(onList(), isTrue);
      c.local.selected.clear();
      c.local.setFilter('');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.f6);
      await press(tester, LogicalKeyboardKey.f6);
      expect(on(tester, queue), isTrue);
    });

    testWidgets('Shift+Tab leaves the list, and Esc returns', (tester) async {
      await open(tester);
      await ready(tester);
      for (final side in Side.values) {
        c.focus(side);
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.tab, [
          LogicalKeyboardKey.shiftLeft,
        ]);
        expect(within('file pane head'), isTrue);
        expect(c.active, side);
        await press(tester, LogicalKeyboardKey.escape);
        expect(onList(), isTrue);
        expect(c.active, side);
      }
    });

    testWidgets('Esc and F6 leave a button among the files too', (
      tester,
    ) async {
      await open(tester);
      app.server.denied.add('/home/demo');
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      c.focus(Side.remote);
      await tester.pumpAndSettle();

      Future<void> leave(String button) async {
        final at = find.text(button);
        Future<void> reach() async {
          await press(tester, LogicalKeyboardKey.tab, [
            LogicalKeyboardKey.shiftLeft,
          ]);
          for (var i = 0; i < 20 && !on(tester, at); i++) {
            await press(tester, LogicalKeyboardKey.tab);
          }
          expect(on(tester, at), isTrue, reason: button);
        }

        await reach();
        await press(tester, LogicalKeyboardKey.escape);
        expect(onList(), isTrue, reason: 'Esc on $button');
        await reach();
        await press(tester, LogicalKeyboardKey.f6);
        expect(within('file pane head'), isTrue, reason: 'F6 on $button');
        await press(tester, LogicalKeyboardKey.escape);
        expect(onList(), isTrue);
        expect(c.active, Side.remote);
      }

      await leave('Reintentar');
      app.server.denied.clear();
      await c.remote.goHome();
      app.server.down = const FileError(
        kind: FileErrorKind.other,
        path: '/srv',
        message: 'EIO',
      );
      await c.remote.open('/srv');
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo');
      await leave('Detalles');
    });

    testWidgets('a column reached with Tab sorts with Enter', (tester) async {
      await open(tester);
      await ready(tester);
      final size = find.text('TAMAÑO').first;
      await press(tester, LogicalKeyboardKey.tab, [
        LogicalKeyboardKey.shiftLeft,
      ]);
      for (var i = 0; i < 20 && !on(tester, size); i++) {
        await press(tester, LogicalKeyboardKey.tab);
        expect(c.active, Side.local, reason: 'it stays on its side');
      }
      expect(on(tester, size), isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      expect(c.local.sortBy, SortBy.size);
      expect(app.calls, isEmpty);
    });

    testWidgets('in the filter, Tab goes on and the menu key is its own', (
      tester,
    ) async {
      await open(tester);
      await ready(tester);
      c.local.click('here.txt');
      await tester.tap(find.byKey(const ValueKey('local.filter')));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('Subir a web-1'), findsNothing);
      await press(tester, LogicalKeyboardKey.tab);
      expect(c.active, Side.local);
      expect(within('file filter'), isFalse);
      expect(within('file pane'), isTrue);
    });
  });

  group('a path typed', () {
    final field = find.byKey(const ValueKey('remote.path'));

    Future<void> ask(WidgetTester tester) async {
      isApple
          ? await press(tester, LogicalKeyboardKey.keyG, [
              LogicalKeyboardKey.metaLeft,
              LogicalKeyboardKey.shiftLeft,
            ])
          : await press(tester, LogicalKeyboardKey.keyL, [
              LogicalKeyboardKey.controlLeft,
            ]);
      expect(field, findsOneWidget);
      expect(fieldOf(tester, field).focusNode.hasPrimaryFocus, isTrue);
    }

    Future<void> go(WidgetTester tester, String path) async {
      await tester.enterText(field, path);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    Future<void> remote(WidgetTester tester) async {
      await open(tester);
      app.server
        ..write('/var/www/site/index.html', 'x')
        ..denied.add('/home');
    }

    testWidgets('goes there, past a folder that cannot be read', (
      tester,
    ) async {
      await remote(tester);
      await ready(tester);
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      await ask(tester);
      final text = fieldOf(tester, field).controller;
      expect(text.text, '/home/demo');
      expect(text.selection.textInside(text.text), '/home/demo');
      await go(tester, '/var/www/site');
      expect(c.remote.path, '/var/www/site');
      expect(field, findsNothing);
      expect(onList(), isTrue);
      await ask(tester);
      await go(tester, '~');
      expect(c.remote.path, '/home/demo');
    }, variant: _here);

    testWidgets('that is wrong stays, and says why', (tester) async {
      await remote(tester);
      await ready(tester);
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      await ask(tester);
      said(tester);
      await go(tester, '/nope');
      expect(c.remote.path, '/home/demo');
      expect(find.text('No existe: /nope'), findsOneWidget);
      expect(said(tester), ['No existe: /nope']);
      expect(field, findsOneWidget);
      expect(fieldOf(tester, field).controller.text, '/nope');
      expect(fieldOf(tester, field).focusNode.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.escape);
      expect(field, findsNothing);
      expect(onList(), isTrue);
      expect(c.active, Side.remote);
    }, variant: _here);

    testWidgets('and sent twice, waits for the last answer', (tester) async {
      await remote(tester);
      await ready(tester);
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      await ask(tester);
      final wait = app.server.slow['/nope'] = Completer();
      await go(tester, '/nope');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      wait.complete();
      await tester.pumpAndSettle();
      expect(find.text('No existe: /nope'), findsOneWidget);
      expect(field, findsOneWidget);
      expect(fieldOf(tester, field).controller.text, '/nope');
      expect(fieldOf(tester, field).focusNode.hasPrimaryFocus, isTrue);
    }, variant: _here);

    testWidgets('and says why, though copies end meanwhile', (tester) async {
      await remote(tester);
      await ready(tester);
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      await ask(tester);
      final wait = app.server.slow['/nope'] = Completer();
      await go(tester, '/nope');
      app.server.write('/home/demo/new.txt', 'x');
      await c.remote.refreshAt('/home/demo');
      said(tester);
      final again = app.server.slow['/home/demo'] = Completer();
      wait.complete();
      await tester.pumpAndSettle();
      // Another one, with the folder on its way to be listed for the first.
      unawaited(c.remote.refreshAt('/home/demo'));
      again.complete();
      await tester.pumpAndSettle();
      expect(row(Side.remote, 'new.txt'), findsOneWidget);
      expect(find.text('No existe: /nope'), findsOneWidget);
      expect(said(tester), ['No existe: /nope']);
      final text = fieldOf(tester, field).controller;
      expect(text.selection.textInside(text.text), '/nope');
      // It is no more than that way's: listed again, it goes.
      await c.remote.refresh();
      await tester.pumpAndSettle();
      expect(find.text('No existe: /nope'), findsNothing);
    }, variant: _here);

    testWidgets('stays when the connection, back, lists where it was', (
      tester,
    ) async {
      await remote(tester);
      await ready(tester);
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      await ask(tester);
      final wait = app.server.slow['/var/www/site'] = Completer();
      await go(tester, '/var/www/site');
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      wait.complete();
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo');
      expect(field, findsOneWidget);
      expect(fieldOf(tester, field).controller.text, '/var/www/site');
      // It is only to send it again.
      await go(tester, '/var/www/site');
      expect(c.remote.path, '/var/www/site');
      expect(field, findsNothing);
    }, variant: _here);

    testWidgets('keeps the keys that write', (tester) async {
      await remote(tester);
      await ready(tester);
      c.focus(Side.remote);
      c.remote.click('there.txt');
      await tester.pumpAndSettle();
      await ask(tester);
      final text = fieldOf(tester, field).controller;
      text.selection = TextSelection.collapsed(offset: text.text.length);
      await press(tester, LogicalKeyboardKey.backspace);
      expect(text.text, '/home/dem');
      expect(c.remote.path, '/home/demo', reason: 'it does not go up');
      await withCommand(tester, LogicalKeyboardKey.keyA);
      expect(text.selection.textInside(text.text), '/home/dem');
      await press(tester, LogicalKeyboardKey.delete);
      expect(text.text, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
      expect(app.calls, isEmpty);
    }, variant: _here);

    testWidgets('is the way out when the first folder does not open', (
      tester,
    ) async {
      await remote(tester);
      app.server.denied.add('/home/demo');
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      expect(c.remote.path, isEmpty);
      expect(find.text('Sin permiso: /home/demo'), findsOneWidget);
      await tester.tap(find.text('Ir a una ruta…'));
      await tester.pumpAndSettle();
      await go(tester, '/var/www/site');
      expect(c.remote.path, '/var/www/site');
    }, variant: _here);

    testWidgets('or it is tried again', (tester) async {
      await remote(tester);
      app.server.denied.add('/home/demo');
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('Sin permiso: /home/demo'), findsOneWidget);
      app.server.denied.clear();
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo');
    });

    testWidgets('is asked for with a click on the free space too', (
      tester,
    ) async {
      await remote(tester);
      await ready(tester);
      await tester.tap(find.byKey(const ValueKey('remote.path.free')));
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      // Left alone, it goes.
      await tester.tap(row(Side.local, 'here.txt'));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(c.active, Side.local);
    });
  });

  testWidgets('a path that does not fit says there is more', (tester) async {
    await open(tester);
    final deep = '/srv/${List.filled(8, 'a-long-folder').join('/')}';
    app.server.write('$deep/x.txt', 'x');
    await ready(tester);
    final cut = find.text('…');
    expect(cut, findsNothing);
    await c.remote.open(deep);
    await tester.pumpAndSettle();
    expect(cut, findsOneWidget);
    // The end shows.
    final last = tester.getRect(find.text('a-long-folder').last);
    expect(last.left, greaterThan(tester.getRect(cut).right));
    await c.remote.open('/srv');
    await tester.pumpAndSettle();
    expect(cut, findsNothing);
  });

  group('a file that is there already', () {
    /// Copies `here.txt` over the server's, written `theirs` against 100.
    Future<void> asked(WidgetTester tester, {required int theirs}) async {
      await open(tester);
      await ready(tester);
      app.server.conflictList = [
        ConflictView(
          source: c.local.pathOf('here.txt'),
          ours: fileEntry('here.txt', modified: 100),
          theirs: fileEntry('here.txt', modified: theirs),
        ),
      ];
      c.local.click('here.txt');
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('Ya existe en web-1'), findsOneWidget);
    }

    final go = find.byKey(const ValueKey('conflict.go'));
    Finder buttons(Type type) => find.descendant(
      of: find.byType(OverflowBar),
      matching: find.byType(type),
    );

    testWidgets('skipped, says it was not copied', (tester) async {
      await asked(tester, theirs: 200);
      expect(
        find.descendant(of: go, matching: find.text('Saltar, no copiarlo')),
        findsOneWidget,
      );
      expect(buttons(OutlinedButton), findsNothing);
      await tester.tap(go);
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty);
      expect(c.queue.jobs, isEmpty);
      expect(find.text('1 sin copiar: ya estaba en web-1.'), findsOneWidget);
    });

    testWidgets('chosen to be replaced, the button says so', (tester) async {
      await asked(tester, theirs: 200);
      await tester.tap(find.byKey(const ValueKey('conflict.here.txt')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reemplazar').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Reemplazar 1'), findsOneWidget);
      expect(find.text('No copiar este'), findsOneWidget);
      // Left out with it, it is told too.
      await tester.tap(find.text('No copiar este'));
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty);
      expect(find.text('1 sin copiar: ya estaba en web-1.'), findsOneWidget);
    });

    testWidgets('and with Esc nothing is copied nor told', (tester) async {
      await asked(tester, theirs: 50);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Ya existe en web-1'), findsNothing);
      expect(app.calls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a folder and a file do not take each other\'s place', (
      tester,
    ) async {
      await open(tester);
      await ready(tester);
      final folder = ConflictView(
        source: c.local.pathOf('docs'),
        ours: fileEntry('docs', kind: FileKind.dir, modified: 100),
        theirs: fileEntry('docs', modified: 50),
      );
      final file = ConflictView(
        source: c.local.pathOf('here.txt'),
        ours: fileEntry('here.txt', modified: 100),
        theirs: fileEntry('here.txt', modified: 200),
      );
      app.server.conflictList = [folder, file];
      c.local.selectAll();
      await press(tester, LogicalKeyboardKey.enter);

      List<ConflictChoice?> offered(String name) => [
        for (final item
            in tester
                .widget<DropdownButton<ConflictChoice>>(
                  find.descendant(
                    of: find.byKey(ValueKey('conflict.$name')),
                    matching: find.byType(DropdownButton<ConflictChoice>),
                  ),
                )
                .items!)
          item.value,
      ];
      expect(offered('docs'), [ConflictChoice.skip, ConflictChoice.keepBoth]);
      expect(offered('here.txt'), [
        ConflictChoice.replace,
        ConflictChoice.skip,
        ConflictChoice.keepBoth,
      ]);
      expect(
        find.text('una carpeta y un fichero no se reemplazan'),
        findsOneWidget,
      );

      // For all of them, it is left out of what it cannot do.
      Finder all(String choice) => find.widgetWithText(OutlinedButton, choice);
      for (final (choice, does) in [
        ('Mantener los dos', 'Copiar 2'),
        ('Solo si el mío es más nuevo', 'Saltar los 2'),
        ('Reemplazar', 'Reemplazar 1 y saltar 1'),
      ]) {
        await tester.tap(all(choice));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: go, matching: find.text(does)),
          findsOneWidget,
          reason: choice,
        );
      }
      await tester.tap(go);
      await tester.pumpAndSettle();
      expect(app.calls, ['upload ${file.source}']);
      expect(find.text('1 sin copiar: ya estaba en web-1.'), findsOneWidget);

      // With nothing else to ask about, nobody offers it.
      app.server.conflictList = [folder];
      c.local.click('docs');
      await press(tester, LogicalKeyboardKey.enter, [
        isApple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft,
      ]);
      expect(go, findsOneWidget);
      expect(all('Reemplazar'), findsNothing);
      expect(all('Solo si el mío es más nuevo'), findsNothing);
      expect(all('Mantener los dos'), findsOneWidget);
    }, variant: _here);

    testWidgets('a folder can go into the one a link here leads to', (
      tester,
    ) async {
      await open(tester);
      app.server.write('/home/demo/proj/app.log', 'x');
      await ready(tester);
      // Of a link in this computer the core does not say where it leads.
      app.server.conflictList = [
        ConflictView(
          source: '/home/demo/proj',
          ours: fileEntry('proj', kind: FileKind.dir, modified: 100),
          theirs: fileEntry('proj', kind: FileKind.link, size: 0, modified: 50),
        ),
      ];
      c.focus(Side.remote);
      c.remote.click('proj');
      await tester.pumpAndSettle();
      await withCommand(tester, LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final choices = tester.widget<DropdownButton<ConflictChoice>>(
        find.descendant(
          of: find.byKey(const ValueKey('conflict.proj')),
          matching: find.byType(DropdownButton<ConflictChoice>),
        ),
      );
      expect([for (final i in choices.items!) i.value], ConflictChoice.values);
      expect(choices.value, ConflictChoice.skip, reason: 'it may be a file');
      expect(find.textContaining('fichero no se'), findsNothing);
      expect(find.textContaining('enlace · '), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Reemplazar'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: go, matching: find.text('Reemplazar 1')),
        findsOneWidget,
      );
    }, variant: _here);

    testWidgets('on another server by the time it is answered, nothing is '
        'copied', (tester) async {
      await asked(tester, theirs: 50);
      app.moves();
      await tester.pumpAndSettle();
      await tester.tap(go);
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty);
      expect(
        find.text(
          'No se ha hecho nada: la conexión es ahora con otro servidor o '
          'con otro usuario.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('replaced, it goes without a word', (tester) async {
      await asked(tester, theirs: 50);
      expect(find.widgetWithText(FilledButton, 'Reemplazar 1'), findsOneWidget);
      expect(buttons(OutlinedButton), findsOneWidget);
      await tester.tap(go);
      await tester.pumpAndSettle();
      expect(app.calls, hasLength(1));
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('what is there is looked into with another tab in front', () {
    const elsewhere = Text('elsewhere');

    /// Copies `here.txt` over the server's, written `theirs` against 100,
    /// and leaves its tab before the server says so.
    Future<void> away(WidgetTester tester, {int theirs = 50}) async {
      await open(tester);
      await ready(tester);
      app.server
        ..looking = Completer()
        ..conflictList = [
          ConflictView(
            source: c.local.pathOf('here.txt'),
            ours: fileEntry('here.txt', modified: 100),
            theirs: fileEntry('here.txt', modified: theirs),
          ),
        ];
      c.local.click('here.txt');
      await press(tester, LogicalKeyboardKey.enter);
      await tester.pumpWidget(sftpApp(container, elsewhere));
    }

    Future<void> answer(WidgetTester tester) async {
      app.server.looking!.complete();
      await tester.pumpAndSettle();
    }

    final go = find.byKey(const ValueKey('conflict.go'));

    testWidgets('it is asked about all the same', (tester) async {
      await away(tester);
      await answer(tester);
      expect(find.text('Ya existe en web-1'), findsOneWidget);
      await tester.tap(go);
      await tester.pumpAndSettle();
      expect(app.calls, ['upload ${c.local.pathOf('here.txt')}']);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('and what is left out is told', (tester) async {
      await away(tester, theirs: 200);
      await answer(tester);
      await tester.tap(go);
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty);
      expect(find.text('1 sin copiar: ya estaba en web-1.'), findsOneWidget);
    });

    testWidgets('and so is that it could not look', (tester) async {
      await away(tester);
      app.server.looking!.completeError(
        const FileError(kind: FileErrorKind.lost, path: '', message: ''),
      );
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty);
      expect(find.text('Se perdió la conexión.'), findsOneWidget);
    });

    testWidgets('with nowhere to ask, it says nothing was copied', (
      tester,
    ) async {
      await away(tester);
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: appMessenger,
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: elsewhere),
        ),
      );
      await answer(tester);
      expect(app.calls, isEmpty);
      expect(
        find.text(
          'No se ha copiado nada: en web-1 ya hay algo con el mismo nombre.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('with the tab closed, nobody is asked', (tester) async {
      await away(tester);
      container.read(tabsProvider.notifier).closeConnection(c);
      await tester.pump();
      expect(c.isDisposed, isTrue);
      await answer(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(app.calls, isEmpty);
    });
  });

  group('what takes long', () {
    /// Time for it to say so.
    Future<void> wait(WidgetTester tester) =>
        tester.pump(const Duration(milliseconds: 300));
    Finder at(String key) => find.byKey(ValueKey(key));

    /// Copies what is selected. Not until it settles: from a moment on what
    /// says that it goes on never does.
    Future<void> copy(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }

    testWidgets('a copy being checked cannot be started again', (tester) async {
      await open(tester);
      await ready(tester);
      final looking = app.server.looking = Completer();
      c.local.selectAll();
      await tester.pumpAndSettle();
      await copy(tester);
      expect(c.checking, isTrue);
      expect(at('task.checking'), findsNothing, reason: 'it may be short');
      await wait(tester);
      expect(
        find.text('Comprobando si 2 elementos ya están en el destino…'),
        findsOneWidget,
      );
      // The key, the button, a drop, and those of the other side.
      await copy(tester);
      for (final side in Side.values) {
        c.pane(side).selectAll();
        await tester.pump();
        final button = tester.widget<OutlinedButton>(at('${side.name}.copy'));
        expect(button.onPressed, isNull, reason: side.name);
      }
      final drag = await tester.startGesture(
        tester.getCenter(row(Side.local, 'here.txt')),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(10, 0));
      await tester.pump();
      await drag.moveTo(tester.getCenter(row(Side.remote, 'two.txt')));
      await tester.pump();
      await drag.up();
      await tester.pump();
      looking.complete();
      await tester.pumpAndSettle();
      expect(c.checking, isFalse);
      expect(app.asked, hasLength(1), reason: 'one transfer for them all');
      expect(app.calls, [
        'upload ${c.local.pathOf('docs')}',
        'upload ${c.local.pathOf('here.txt')}',
      ]);
      // Nothing was there, and nobody was asked: the core is told so.
      expect([for (final s in app.asked.single) s.onConflict], [null, null]);
      expect(at('task.checking'), findsNothing);
      // And now another.
      c.local.click('here.txt');
      await press(tester, LogicalKeyboardKey.enter);
      expect(app.asked, hasLength(2));
    }, variant: _here);

    testWidgets('stopped while it is checked, nothing is copied', (
      tester,
    ) async {
      await open(tester);
      await ready(tester);
      final looking = app.server.looking = Completer();
      c.local.click('here.txt');
      await tester.pumpAndSettle();
      await copy(tester);
      await wait(tester);
      final work = app.server.works.last;
      await tester.tap(at('task.checking.cancel'));
      await tester.pump();
      expect(work.cancelled, isTrue);
      looking.complete();
      await tester.pumpAndSettle();
      expect(app.calls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(c.checking, isFalse);
    });

    testWidgets('what was answered goes with each', (tester) async {
      await open(tester);
      await ready(tester);
      app.server.conflictList = [
        ConflictView(
          source: c.local.pathOf('here.txt'),
          ours: fileEntry('here.txt', modified: 100),
          theirs: fileEntry('here.txt', modified: 50),
        ),
      ];
      c.local.selectAll();
      await press(tester, LogicalKeyboardKey.enter);
      expect(c.checking, isTrue, reason: 'until it is answered');
      await tester.tap(at('conflict.go'));
      await tester.pumpAndSettle();
      expect(
        {for (final s in app.asked.single) s.path: s.onConflict},
        {
          c.local.pathOf('docs'): null,
          c.local.pathOf('here.txt'): ConflictChoice.replace,
        },
      );
    });

    /// Deletes what is selected on the server, which takes its time.
    Future<FakeWork> delete(WidgetTester tester) async {
      await open(tester);
      await ready(tester);
      app.server.deleting = Completer();
      c.focus(Side.remote);
      c.remote.click('there.txt');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.delete);
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
      await wait(tester);
      await wait(tester);
      expect(find.text('Eliminando…'), findsOneWidget);
      return app.server.works.last
        ..done = 3
        ..found = 10;
    }

    testWidgets('deleting shows how far it is, and stops', (tester) async {
      final work = await delete(tester);
      await wait(tester);
      expect(find.text('Eliminando… 3 de 10 encontrados'), findsOneWidget);
      // The rest goes on meanwhile, but for another one.
      c.remote.click('two.txt');
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      work.done = 4;
      await tester.tap(at('task.deleting.cancel'));
      await tester.pump();
      expect(work.cancelled, isTrue);
      expect(at('task.deleting.cancel'), findsNothing);
      app.server.deleting!.complete();
      await tester.pumpAndSettle();
      expect(at('task.deleting'), findsNothing);
      expect(
        find.text('Cancelado: 4 elementos ya eliminados.'),
        findsOneWidget,
      );
    });

    testWidgets('changing permissions stops too, and does not say how many', (
      tester,
    ) async {
      await open(tester);
      app.server
        ..folders.add('/home/demo/site')
        ..modes['/home/demo/site'] = 0x1ed
        ..changing = Completer();
      await ready(tester);
      c.focus(Side.remote);
      c.remote.click('site');
      await tester.pumpAndSettle();
      await withCommand(tester, LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar'));
      await tester.pump();
      final work = app.server.works.last
        // Of them, some links it does not touch.
        ..done = 20
        ..found = 30;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(work.cancelled, isTrue);
      app.server.changing!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('20'), findsNothing);
      expect(
        find.text('Cancelado: puede que algunos permisos ya hayan cambiado.'),
        findsOneWidget,
      );
    }, variant: _here);

    testWidgets('and with its tab', (tester) async {
      final work = await delete(tester);
      container.read(tabsProvider.notifier).closeConnection(c);
      await tester.pumpWidget(sftpApp(container, const Text('elsewhere')));
      expect(work.cancelled, isTrue);
      app.server.deleting!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a big folder can be used, and stopped, while it comes', (
      tester,
    ) async {
      await open(tester);
      for (var i = 0; i < 5; i++) {
        app.server.write('/home/demo/big/file$i', 'x');
      }
      await ready(tester);
      app.server
        ..first['/home/demo/big'] = 2
        ..slow['/home/demo/big'] = Completer();
      final going = c.remote.open('/home/demo/big');
      await tester.pump();
      await tester.pump();
      expect(row(Side.remote, 'file1'), findsOneWidget);
      expect(find.text('2 elementos por ahora…'), findsNothing);
      await wait(tester);
      expect(find.text('2 elementos por ahora…'), findsOneWidget);
      await tester.tap(at('remote.stop'));
      await tester.pump();
      expect(await going, Opened.listed);
      await tester.pump();
      expect(app.server.works.last.cancelled, isTrue);
      expect(at('remote.stop'), findsNothing);
      expect(find.text('Listado a medias: 2 elementos'), findsOneWidget);
      app.server.slow.clear();
      await tester.tap(at('remote.reload'));
      await tester.pumpAndSettle();
      expect(row(Side.remote, 'file4'), findsOneWidget);
      expect(at('remote.reload'), findsNothing);
    });

    testWidgets('a path typed is there with the first of its files', (
      tester,
    ) async {
      await open(tester);
      app.server.write('/srv/a', 'x');
      app.server.write('/srv/b', 'x');
      await ready(tester);
      app.server
        ..first['/srv'] = 1
        ..slow['/srv'] = Completer();
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      await tester.tap(at('remote.path.free'));
      await tester.pumpAndSettle();
      await tester.enterText(at('remote.path'), '/srv');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump();
      expect(c.remote.coming, isTrue);
      expect(at('remote.path'), findsNothing);
      expect(onList(), isTrue);
      // The next one is not closed by what is left of that.
      await tester.tap(at('remote.path.free'));
      await tester.pump();
      app.server.slow['/srv']!.complete();
      await tester.pumpAndSettle();
      expect(c.remote.loading, isFalse);
      expect(at('remote.path'), findsOneWidget);
    }, variant: _here);

    testWidgets('a link not followed yet is asked about, not copied', (
      tester,
    ) async {
      await open(tester);
      app.server
        ..write('/srv/logs/app.log', 'x')
        ..write('/srv/file', 'x')
        ..links['/srv/current'] = '/srv/logs'
        ..links['/srv/note'] = '/srv/file';
      await ready(tester);
      app.server
        ..first['/srv'] = 10
        ..slow['/srv'] = Completer();
      unawaited(c.remote.open('/srv'));
      c.focus(Side.remote);
      await tester.pumpAndSettle();
      expect(c.remote.isFollowed('current'), isFalse);
      c.remote.click('note');
      await press(tester, LogicalKeyboardKey.enter);
      expect(app.calls, ['download /srv/note']);
      c.remote.click('current');
      await press(tester, LogicalKeyboardKey.enter);
      expect(c.remote.path, '/srv/current');
      expect(app.calls, hasLength(1));
    }, variant: _here);

    testWidgets('what has no text for a name is left where it is', (
      tester,
    ) async {
      const why =
          'El nombre no es texto válido: no se puede abrir, copiar, '
          'renombrar ni eliminar desde aquí.';
      await open(tester);
      app.server
        ..write('/home/demo/caf\u{FFFD}', 'x')
        ..garbled.add('/home/demo/caf\u{FFFD}');
      await ready(tester);
      c.focus(Side.remote);
      c.remote.click('caf\u{FFFD}');
      await tester.pumpAndSettle();
      expect(find.byTooltip(why), findsOneWidget);
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.f2,
        LogicalKeyboardKey.delete,
      ]) {
        await press(tester, key);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text(why), findsOneWidget, reason: key.keyLabel);
        appMessenger.currentState!.clearSnackBars();
        await tester.pumpAndSettle();
      }
      // With others, they go.
      c.remote.selectAll();
      await press(tester, LogicalKeyboardKey.enter);
      expect(app.calls, [
        'download /home/demo/there.txt',
        'download /home/demo/two.txt',
      ]);
      expect(
        find.text('Se deja 1 elemento: su nombre no es texto válido.'),
        findsOneWidget,
      );
      await press(tester, LogicalKeyboardKey.delete);
      expect(find.text('¿Eliminar 2 elementos?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
      await tester.pumpAndSettle();
      expect(app.server.removed, [
        '/home/demo/there.txt',
        '/home/demo/two.txt',
      ]);
    }, variant: _here);
  });

  testWidgets('what was asked about one server is not deleted on another', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    c.focus(Side.remote);
    c.remote.click('there.txt');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.delete);
    app.moves();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pumpAndSettle();
    expect(app.server.text('/home/demo/there.txt'), 'x');
    expect(
      find.text(
        'No se ha hecho nada: la conexión es ahora con otro servidor o con '
        'otro usuario.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('what was on view of one server is not deleted on another', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    c.focus(Side.remote);
    c.remote.click('there.txt');
    await tester.pumpAndSettle();
    // The new one takes its time to say what it has.
    final wait = app.server.slow['/home/demo'] = Completer();
    app.moves();
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump(const Duration(milliseconds: 400));
    final delete = find.widgetWithText(FilledButton, 'Eliminar');
    if (delete.evaluate().isNotEmpty) await tester.tap(delete);
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.server.text('/home/demo/there.txt'), 'x');
    expect(row(Side.remote, 'there.txt'), findsNothing);
    wait.complete();
    await tester.pumpAndSettle();
    expect(row(Side.remote, 'there.txt'), findsOneWidget);
    expect(c.remote.selected, isEmpty);
  });

  testWidgets('what one server has is not run from another', (tester) async {
    await open(tester);
    app.server.write('/home/demo/setup.jar', 'x');
    await ready(tester);
    c.focus(Side.remote);
    await tester.tap(row(Side.remote, 'setup.jar'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final run = find.byKey(const ValueKey('sftp.openRuns.run'));
    expect(run, findsOneWidget);
    app.moves();
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(app.calls, isEmpty);
    expect(c.edits.edits, isEmpty);
    expect(find.textContaining('con otro servidor'), findsOneWidget);
  }, skip: Platform.isWindows);

  testWidgets('what is asked while it connects again is done once it has', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    c.focus(Side.remote);
    c.remote.click('there.txt');
    await tester.pumpAndSettle();
    app.sftpEvents.add(sftpCut);
    await tester.pump();
    c.start();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump(const Duration(milliseconds: 400));
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pumpAndSettle();
    expect(app.server.text('/home/demo/there.txt'), isNull);
    expect(find.textContaining('No se ha hecho nada'), findsNothing);
  });

  testWidgets('trying now after a cut goes on with the same connection', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    final events = app.sftpEvents;
    Future<void> hear(SessionEvent e) async {
      events.add(e);
      await tester.pump();
      await tester.pump();
    }

    await hear(sftpCut);
    expect(find.byType(ReconnectBanner), findsOneWidget);
    await tester.tap(find.text('Reintentar ahora'));
    await tester.pump();
    expect(app.server.hurried, 1);
    expect(app.sftpEvents, same(events));
    expect(find.text('Reintentar ahora'), findsNothing);
    await hear(sftpConnected);
    await tester.pumpAndSettle();
    expect(find.byType(ReconnectBanner), findsNothing);
  });

  testWidgets('the banner of a cut has the details that it speaks of', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    final details = find.descendant(
      of: find.byType(ReconnectBanner),
      matching: find.text('Detalles'),
    );
    for (final (net, says) in [
      (NetKind.lost, false),
      (NetKind.other, true),
      (NetKind.knownHosts, true),
    ]) {
      app.sftpEvents.add(sftpCutBy(net));
      await tester.pump();
      await tester.pump();
      expect(details, says ? findsOneWidget : findsNothing, reason: '$net');
      expect(find.text('Reintentar ahora'), findsOneWidget);
    }
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
  });

  testWidgets('the queue hears of a cut, and of its end', (tester) async {
    TransferView copy(TransferState state, [TransferWait? waits]) =>
        TransferView(
          id: BigInt.one,
          direction: TransferDirection.upload,
          name: 'big.bin',
          source: '/tmp/big.bin',
          sources: 1,
          destDir: '/srv',
          host: 'web-1',
          isDir: false,
          files: 1,
          filesDone: 0,
          skipped: 0,
          uncopied: 0,
          uncopiedWhy: const [],
          incomplete: const [],
          notes: const [],
          total: 100,
          done: 40,
          rate: 0,
          state: state,
          waits: waits,
        );
    await open(tester);
    await connect(tester);
    app.transferList = [copy(TransferState.failed)];
    c.queue.poke();
    await tester.pump(const Duration(seconds: 1));
    expect(c.queue.underway, 0);
    // It is known to be gone a little after the copy says so.
    app.transferList = [copy(TransferState.failed, TransferWait.connection)];
    app.sftpEvents.add(sftpCut);
    await tester.pump();
    await tester.pump();
    expect((c.queue.underway, c.queue.moving), (1, 0));
    app.transferList = [copy(TransferState.running)];
    app.sftpEvents.add(event(SessionEventKind.connected));
    await tester.pump();
    await tester.pump();
    expect(c.queue.moving, 1);
    app.transferList = [copy(TransferState.done)];
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(c.queue.moving, 0);
  });

  testWidgets('the selected rows share one drag, with all of them', (
    tester,
  ) async {
    await open(tester);
    await ready(tester);
    c.local.selectAll();
    await tester.pumpAndSettle();
    final data = [
      for (final d in tester.widgetList<MoveDraggable<FileDrag>>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) =>
                w.key == const ValueKey('local.row.docs') ||
                w.key == const ValueKey('local.row.here.txt'),
          ),
          matching: find.byType(MoveDraggable<FileDrag>),
        ),
      ))
        d.data,
    ];
    expect(data, hasLength(2));
    expect(identical(data.first, data.last), isTrue);
    final drag = await tester.startGesture(
      tester.getCenter(row(Side.local, 'here.txt')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(10, 0));
    await tester.pump();
    await drag.moveTo(tester.getCenter(row(Side.remote, 'two.txt')));
    await tester.pump();
    expect(find.text('2 elementos'), findsWidgets);
    await drag.up();
    await tester.pumpAndSettle();
    expect(app.calls, [
      'upload ${c.local.pathOf('docs')}',
      'upload ${c.local.pathOf('here.txt')}',
    ]);
  });

  testWidgets('an answer does not wait for the error before it to be closed', (
    tester,
  ) async {
    await open(tester);
    const garbled = 'caf\u{FFFD}';
    app.server
      ..write('/home/demo/$garbled', 'x')
      ..garbled.add('/home/demo/$garbled');
    await ready(tester);
    c.focus(Side.remote);
    c.remote.click('two.txt');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.f2);
    await tester.enterText(
      find.byKey(const ValueKey('name.field')),
      'there.txt',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final l = lookupAppLocalizations(const Locale('es'));
    final failed = find.text(l.fileExists('/home/demo/there.txt'));
    expect(failed, findsOneWidget);
    c.remote.click(garbled);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.f2);
    expect(failed, findsNothing);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(l.nameNotText),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the column of the dates has room for AM and PM', (tester) async {
    final platform = tester.platformDispatcher
      ..localesTestValue = const [Locale('es', 'US')]
      ..alwaysUse24HourFormatTestValue = true;
    debugFormatsPlatform = platform;
    addTearDown(() {
      debugFormatsPlatform = null;
      platform
        ..clearLocalesTestValue()
        ..clearAlwaysUse24HourTestValue();
    });
    await open(tester);
    await ready(tester);
    double width() => tester
        .getSize(
          find
              .ancestor(
                of: find.text('MODIFICADO').first,
                matching: find.byType(InkWell),
              )
              .first,
        )
        .width;
    expect(width(), 100);
    platform.alwaysUse24HourFormatTestValue = false;
    c.local.click('here.txt');
    await tester.pumpAndSettle();
    // «yesterday 12:40 PM» in the widest of the themes' fonts.
    expect(width(), greaterThanOrEqualTo(130));
  });

  /// The window test's round against the real servers, on the three systems.
  testWidgets('copied, renamed and deleted without the mouse', (tester) async {
    await open(tester);
    await ready(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(c.local.selected, {'here.txt'});
    await press(tester, LogicalKeyboardKey.enter);
    expect(app.server.text('/home/demo/here.txt'), isNotNull);
    await press(tester, LogicalKeyboardKey.tab);
    c.remote.click('here.txt');
    await press(tester, LogicalKeyboardKey.f2);
    await tester.enterText(find.byKey(const ValueKey('name.field')), 'new.txt');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(app.server.files.keys, contains('/home/demo/new.txt'));
    expect(c.remote.selected, {'new.txt'});
    await press(tester, LogicalKeyboardKey.delete);
    // Cancel has the keyboard: Enter alone would keep it.
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.enter);
    expect(app.server.removed, ['/home/demo/new.txt']);
    expect(onList(), isTrue);
    await press(tester, LogicalKeyboardKey.f6);
    await press(tester, LogicalKeyboardKey.f6);
    await press(tester, LogicalKeyboardKey.enter);
    final clear = find.descendant(
      of: find.byKey(const ValueKey('queue.clear')),
      matching: find.byType(Text),
    );
    expect(clear, findsOneWidget);
    for (var i = 0; i < 8 && c.queue.jobs.isNotEmpty; i++) {
      Focus.of(tester.element(clear)).hasPrimaryFocus
          ? await press(tester, LogicalKeyboardKey.enter)
          : await press(tester, LogicalKeyboardKey.tab);
    }
    expect(c.queue.jobs, isEmpty);
  });
}
