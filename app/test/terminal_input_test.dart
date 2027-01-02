// What reaches the program and what moves the history: the keys, the finger
// and the trackpad on a terminal, through the pane itself; when its cursor
// blinks, and what a screen reader hears of what comes out.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/settings/open.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/core/keys.dart';
import 'package:vaelik/terminal/send_target.dart';
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/window/shortcut_table.dart';

import 'measure.dart';
import 'phone.dart';

/// A screen with nothing on it, whose program wants its cursor to blink or
/// not.
TermFrame _blank({required bool blinks}) => TermFrame(
  frame: Uint8List.fromList([
    1, 1, // the format's version, a full frame
    20, 0, 3, 0, // columns and rows
    0, 0, 0, 0, 0, 1, // the cursor: a block at the start, seen
    0, 0, 0, 0, // not scrolled
    0, 0, // no rows
  ]),
  mouseTracking: false,
  bracketedPaste: false,
  reportAllKeys: false,
  keypadApplication: false,
  altScreen: false,
  title: '',
  selection: const [],
  bell: false,
  inputLost: false,
  cursorBlinks: blinks,
);

/// A screen of 40 by 12 with [rows], the cursor at the start of the last one.
TermFrame _showing(List<String> rows, {int offset = 0, bool alt = false}) {
  final out = BytesBuilder();
  void u16(int v) => out.add([v & 0xFF, v >> 8]);
  void u32(int v) {
    u16(v & 0xFFFF);
    u16(v >> 16);
  }

  out.add([1, 1]); // the format's version, a full frame
  u16(40);
  u16(12);
  u16(rows.length - 1);
  u16(0);
  out.add([0, 1]); // a block, seen
  u32(offset);
  u16(rows.length);
  for (final (i, row) in rows.indexed) {
    final text = utf8.encode(row);
    u16(i);
    u16(row.isEmpty ? 0 : 1); // pieces, each of one style
    if (row.isEmpty) continue;
    u16(0);
    u16(row.length);
    u32(0);
    u32(0);
    u16(0);
    u16(text.length);
    out.add(text);
  }
  return TermFrame(
    frame: out.takeBytes(),
    mouseTracking: false,
    bracketedPaste: false,
    reportAllKeys: false,
    keypadApplication: false,
    altScreen: alt,
    title: '',
    selection: const [],
    bell: false,
    inputLost: false,
    cursorBlinks: false,
  );
}

/// A session with [above] lines over the live screen, and nothing on it.
class _Session extends PhoneSession {
  _Session(this.above);

  int above;
  late TerminalController pane;

  /// Every key, with whether it was pressed, repeated or let go.
  final keys = <(KeyKind, int)>[];

  /// The lines it was asked to move, one time after another.
  final moves = <int>[];
  int offset = 0;

  /// Lines that went to the program as a wheel.
  final wheels = <int>[];
  final selecting = <String>[];

  /// Where each drag of the selection got to, and whether it is a block.
  final drags = <(Offset, bool)>[];

  /// What the next look finds.
  TermFrame? next;
  @override
  TermFrame? poll() {
    final frame = next;
    next = null;
    return frame;
  }

  /// What was pasted: as the core does, several lines only once accepted.
  final pastes = <String>[];

  @override
  bool paste({required String text, required bool allowUnsafe}) {
    if (!allowUnsafe && text.contains(RegExp('[\r\n]'))) return false;
    pastes.add(text);
    return true;
  }

  /// As the core does: past an end there is nothing, and the frame says
  /// where it is.
  void _goTo(int to) {
    offset = to.clamp(0, above);
    pane.currentRenderer?.displayOffset = offset;
  }

  @override
  void scrollHistory({required int lines}) {
    moves.add(lines);
    _goTo(offset + lines);
  }

  @override
  void wheel({
    required int lines,
    required double x,
    required double y,
    required int mods,
  }) {
    wheels.add(lines);
    // Nobody else wants it: the history.
    if (!pane.altScreen && !pane.mouseTracking) _goTo(offset + lines);
  }

  @override
  bool key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
  }) {
    keys.add((kind, hidUsage));
    _goTo(0);
    return super.key(
      hidUsage: hidUsage,
      kind: kind,
      mods: mods,
      text: text,
      unshifted: unshifted,
    );
  }

  @override
  void selectPress({required double x, required double y}) =>
      selecting.add('press');
  @override
  void selectDrag({
    required double x,
    required double y,
    required bool rectangle,
  }) {
    selecting.add('drag');
    drags.add((Offset(x, y), rectangle));
  }

  @override
  void selectRelease({required double x, required double y}) =>
      selecting.add('release');
}

class _Core extends PhoneCore {
  _Core(this.above);

  final int above;

  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) => _Session(above);
}

void main() {
  setUpAll(initPhone);

  Future<(TerminalController, _Session)> open(
    WidgetTester tester, {
    int above = 10000,
    bool readOnly = false,
    List<TerminalController> Function(_Core)? mirrors,
    bool Function()? inSplit,
    Map<ShortcutActivator, VoidCallback> around = const {},
    String? hostId,
    Widget? over,
  }) async {
    final core = _Core(above);
    TerminalController terminal() {
      final c = TerminalController(app: core, label: 'web-1', hostId: hostId);
      (c.session as _Session).pane = c;
      return c;
    }

    final c = terminal();
    final others = mirrors?.call(core);
    await startPhone(
      tester,
      phoneContainer(core),
      home: CallbackShortcuts(
        bindings: around,
        child: Scaffold(
          floatingActionButton: over,
          body: TerminalPane(
            controller: c,
            readOnly: readOnly,
            mirrors: others == null ? null : () => others,
            inSplit: inSplit,
          ),
        ),
      ),
    );
    return (c, c.session as _Session);
  }

  /// Rows of the grid, as the pane counts them.
  int rowsOf(TerminalController c) => c.grid.value.$2;

  Future<void> shifted(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }

  // As Windows puts it on its clipboard, in every program.
  for (final broadcast in [false, true]) {
    testWidgets('lines that end as in Windows hide nothing, and Enter pastes '
        'them, broadcast=$broadcast', (tester) async {
      late TerminalController other;
      final (c, session) = await open(
        tester,
        mirrors: !broadcast
            ? null
            : (core) {
                other = TerminalController(app: core, label: 'web-2')
                  ..phase = Phase.running;
                (other.session as _Session).pane = other;
                return [other];
              },
      );
      // Nothing is pasted where nothing runs.
      c.phase = Phase.running;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        return call.method == 'Clipboard.getData'
            ? {'text': 'echo one\r\necho two'}
            : null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final held = isApple
          ? [LogicalKeyboardKey.metaLeft]
          : [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft];
      for (final key in held) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      for (final key in held) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(session.pastes, isEmpty, reason: 'it asks first');
      expect(find.textContaining('␍', findRichText: true), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(session.pastes, ['echo one\necho two']);
      if (broadcast) {
        expect(
          (other.session as _Session).pastes,
          isEmpty,
          reason: 'only here',
        );
        other.dispose();
      }
      await endPhone(tester);
    });
  }

  group('the cursor blinks', () {
    Future<void> program(
      WidgetTester tester,
      TerminalController c, {
      required bool blinks,
    }) async {
      (c.session as _Session).next = _blank(blinks: blinks);
      c.wakePane!();
      await tester.pump();
      expect(c.cursorBlinks, blinks);
    }

    testWidgets('TM-124: only while it is asked to and it can be seen', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      final pane = tester.state<TerminalPaneState>(find.byType(TerminalPane));
      expect(pane.focusNode.hasFocus, isTrue);
      final awake = <String>[];
      void still(String when) {
        if (pane.blinking) awake.add(when);
      }

      await program(tester, c, blinks: false);
      still('not asked to');
      await program(tester, c, blinks: true);
      expect(pane.blinking, isTrue);

      pane.focusNode.unfocus();
      await tester.pump();
      expect(pane.focusNode.hasFocus, isFalse);
      still('the keyboard elsewhere');
      pane.focusNode.requestFocus();
      await tester.pump();
      expect(pane.blinking, isTrue);

      final system = tester.platformDispatcher;
      system.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(system.clearAccessibilityFeaturesTestValue);
      await tester.pump();
      still('reduced motion');
      system.clearAccessibilityFeaturesTestValue();
      await tester.pump();
      expect(pane.blinking, isTrue);

      final binding = tester.binding;
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      still('the app out of sight');
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(pane.blinking, isTrue);

      measured('TM-124', 'timers on in 4 cases with no blink', awake.length);
      expect(awake, isEmpty);
      await endPhone(tester);
    });

    testWidgets('and what stops it, or a key, leaves it on', (tester) async {
      final (c, _) = await open(tester);
      final pane = tester.state<TerminalPaneState>(find.byType(TerminalPane));
      final r = c.currentRenderer!;
      Future<void> dark() async {
        expect(pane.blinking, isTrue);
        for (var i = 0; i < 2 && r.cursorOn; i++) {
          await tester.pump(const Duration(milliseconds: 530));
        }
        expect(r.cursorOn, isFalse);
      }

      await program(tester, c, blinks: true);
      await dark();
      await tester.pump(const Duration(milliseconds: 530));
      expect(r.cursorOn, isTrue, reason: 'it does blink');
      await dark();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(r.cursorOn, isTrue);
      await dark();
      await program(tester, c, blinks: false);
      expect(r.cursorOn, isTrue);
      await program(tester, c, blinks: true);
      await dark();
      pane.focusNode.unfocus();
      await tester.pump();
      expect(r.cursorOn, isTrue);
      expect(c.currentRenderer, same(r));
      await endPhone(tester);
    });
  });

  group('a screen reader hears what comes out', () {
    const quiet = Duration(milliseconds: 500);

    Future<void> show(
      WidgetTester tester,
      TerminalController c,
      List<String> rows, {
      int offset = 0,
      bool alt = false,
    }) async {
      (c.session as _Session).next = _showing(rows, offset: offset, alt: alt);
      c.wakePane!();
      await tester.pump();
      expect(c.altScreen, alt);
    }

    /// Since the last time.
    List<String> said(WidgetTester tester) => [
      for (final a in tester.takeAnnouncements()) a.message,
    ];

    TerminalPaneState paneOf(WidgetTester tester) =>
        tester.state<TerminalPaneState>(find.byType(TerminalPane));

    testWidgets('once, all together, when it stops', (tester) async {
      final (c, _) = await open(tester);
      await show(tester, c, ['before', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), isEmpty, reason: 'it was there');

      await show(tester, c, ['before', r'$ ls', 'a.txt', '']);
      await tester.pump(const Duration(milliseconds: 200));
      await show(tester, c, ['before', r'$ ls', 'a.txt', 'b.txt', r'$ ']);
      await tester.pump(const Duration(milliseconds: 200));
      expect(said(tester), isEmpty, reason: 'it may go on');
      await tester.pump(quiet);
      expect(said(tester), ['\$ ls\na.txt\nb.txt']);
      await tester.pump(const Duration(seconds: 10));
      expect(said(tester), isEmpty);
      await endPhone(tester);
    });

    testWidgets('not over who types, nor the command typed', (tester) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await show(tester, c, [r'$ ls', 'a.txt', r'$ ']);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      }
      expect(said(tester), isEmpty);
      await tester.pump(quiet);
      expect(said(tester), ['a.txt']);
      await endPhone(tester);
    });

    testWidgets('nor the one that a snippet or the history sends', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      c.phase = Phase.running;
      await show(tester, c, [r'$ ']);
      c.sendFromOutside('mysql -psecret', enter: true);
      await show(tester, c, [r'$ mysql -psecret', 'Welcome', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), ['Welcome']);

      expect(TerminalSendTarget(c).execute('login secret'), isTrue);
      await show(tester, c, ['Welcome', r'$ login secret', 'Hello', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), ['Hello']);

      // Only that one: what comes by itself is news.
      await show(tester, c, ['Hello', r'$ [1] done', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), [r'$ [1] done']);
      await endPhone(tester);
    });

    testWidgets('now and then if it never stops', (tester) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      for (var i = 0; i < 20; i++) {
        await show(tester, c, [
          for (var row = 0; row < 11; row++) 'line ${i * 20 + row}',
          '',
        ]);
        await tester.pump(const Duration(milliseconds: 300));
      }
      final es = lookupAppLocalizations(const Locale('es'));
      final heard = said(tester);
      expect(heard, hasLength(1));
      expect(heard.single, startsWith('${es.announceOutputMore(1)}\nline '));
      expect(heard.single.split('\n'), hasLength(11));
      await endPhone(tester);
    });

    testWidgets('not in a full-screen program, nor what it leaves', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      await show(tester, c, ['one', 'two', ''], alt: true);
      expect(paneOf(tester).followsOutput, isFalse);
      await tester.pump(quiet);
      await show(tester, c, ['three', 'four', ''], alt: true);
      await tester.pump(quiet);
      await show(tester, c, [r'$ less', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await show(tester, c, [r'$ less', r'$ ls', 'a.txt', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), ['\$ ls\na.txt']);
      await endPhone(tester);
    });

    testWidgets('not while the history is looked at', (tester) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      await show(tester, c, ['old', 'older', ''], offset: 3);
      await tester.pump(quiet);
      await show(tester, c, ['old', 'older', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await endPhone(tester);
    });

    testWidgets('only from the terminal with the keyboard', (tester) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      paneOf(tester).focusNode.unfocus();
      await tester.pump();
      await show(tester, c, [r'$ ', 'job done', r'$ ']);
      await tester.pump(quiet);
      paneOf(tester).focusNode.requestFocus();
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await endPhone(tester);
    });

    testWidgets('nothing with the setting off, and nothing is kept', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      expect(paneOf(tester).followsOutput, isTrue);
      ProviderScope.containerOf(
            tester.element(find.byType(TerminalPane)),
            listen: false,
          )
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(announceOutput: false));
      await tester.pump();
      await show(tester, c, [r'$ ', 'job done', r'$ ']);
      expect(paneOf(tester).followsOutput, isFalse);
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await endPhone(tester);
    });

    testWidgets('the lock takes what was to be said and what was kept', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      await show(tester, c, [r'$ ', 'secret', r'$ ']);
      expect(paneOf(tester).followsOutput, isTrue);
      c.redact();
      expect(paneOf(tester).followsOutput, isFalse);
      await tester.pump(const Duration(seconds: 10));
      // Open again, it is not news.
      await show(tester, c, [r'$ ', 'secret', r'$ ']);
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await endPhone(tester);
    });

    testWidgets('with no screen reader it follows nothing', (tester) async {
      final (c, _) = await open(tester);
      await show(tester, c, [r'$ ']);
      await show(tester, c, [r'$ ', 'job done', r'$ ']);
      expect(paneOf(tester).followsOutput, isFalse);
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await endPhone(tester);
    }, semanticsEnabled: false);

    // As on Android: each one would cut short what TalkBack is saying.
    testWidgets('nothing where the system wants no announcements, and it is '
        'not offered', (tester) async {
      final system = tester.platformDispatcher;
      addTearDown(system.clearAccessibilityFeaturesTestValue);
      final (c, _) = await open(tester);
      system.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
      await show(tester, c, [r'$ ']);
      await show(tester, c, [r'$ ', 'job done', r'$ ']);
      expect(paneOf(tester).followsOutput, isFalse);
      await tester.pump(quiet);
      expect(said(tester), isEmpty);
      await endPhone(tester);

      final ref = phoneContainer(PhoneCore());
      ref.read(settingsSectionProvider.notifier).show(SettingsSection.terminal);
      system.clearAccessibilityFeaturesTestValue();
      await startPhone(
        tester,
        ref,
        size: tablet,
        home: const Scaffold(body: SettingsPage()),
      );
      final setting = find.byKey(const ValueKey('settings.announceOutput'));
      expect(setting, findsOneWidget);
      system.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
      await tester.pump();
      expect(setting, findsNothing);
      await endPhone(tester);
    });
  });

  group('keys', () {
    testWidgets('one without text goes to the program, and so does its '
        'release; text waits for the input method', (tester) async {
      final (_, session) = await open(tester);
      session.keys.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      expect(session.keys, [
        (KeyKind.down, Hid.arrowUp),
        (KeyKind.repeat, Hid.arrowUp),
        (KeyKind.up, Hid.arrowUp),
      ]);
      session.keys.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      expect(session.keys, isEmpty);
      // Ctrl goes too, for the programs that ask for every key.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      session.keys.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      expect(session.keys, [(KeyKind.down, Hid.a), (KeyKind.up, Hid.a)]);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await endPhone(tester);
    });

    /// The PC's shortcuts on any system; once the settings are read, which
    /// choose them.
    void likePc() {
      macShortcuts = false;
      addTearDown(() => macShortcuts = isApple);
    }

    for (final local in [false, true]) {
      testWidgets('Tab goes to what is over it while no program is there, '
          'local=$local', (tester) async {
        final (c, session) = await open(
          tester,
          hostId: local ? null : 'h1',
          over: TextButton(onPressed: () {}, child: const Text('retry')),
        );
        final focus = tester
            .state<TerminalPaneState>(find.byType(TerminalPane))
            .focusNode;
        final left = <Phase>{};
        for (final phase in Phase.values) {
          c.phase = phase;
          focus.requestFocus();
          await tester.pump();
          session.keys.clear();
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          if (!focus.hasFocus) left.add(phase);
          expect(
            session.keys.isEmpty,
            !focus.hasFocus,
            reason: 'to one or the other: $phase',
          );
        }
        expect(left, {
          // A shell of this machine reads it once it starts.
          if (!local) Phase.connecting,
          Phase.reconnecting,
          Phase.closed,
        });
        await endPhone(tester);
      });
    }

    testWidgets('a shortcut with Ctrl, Shift and Alt is for the window', (
      tester,
    ) async {
      var reopened = 0;
      final (_, session) = await open(
        tester,
        around: {const AppActivator(AppShortcut.reopenTab): () => reopened++},
      );
      likePc();
      const held = [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.altLeft,
      ];
      for (final key in held) {
        await tester.sendKeyDownEvent(key);
      }
      session.keys.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      expect(session.keys, isEmpty);
      expect(reopened, 1);
      for (final key in held) {
        await tester.sendKeyUpEvent(key);
      }
      await endPhone(tester);
    });

    testWidgets('the arrows that move between panes go to the program when '
        'there is only one', (tester) async {
      var moved = 0;
      var split = false;
      final (_, session) = await open(
        tester,
        inSplit: () => split,
        around: {
          AppActivator(AppShortcut.focusLeft, when: () => split): () => moved++,
        },
      );
      likePc();
      const held = [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ];
      for (final key in held) {
        await tester.sendKeyDownEvent(key);
      }
      session.keys.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(session.keys, [
        (KeyKind.down, Hid.arrowLeft),
        (KeyKind.up, Hid.arrowLeft),
      ]);
      expect(moved, 0);

      split = true;
      session.keys.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(session.keys, isEmpty);
      expect(moved, 1);
      for (final key in held) {
        await tester.sendKeyUpEvent(key);
      }
      await endPhone(tester);
    });

    testWidgets('the keypad moves without Num Lock, and its release is of '
        'the same key', (tester) async {
      final (_, session) = await open(tester);
      session.keys.clear();
      Future<void> press({String? character}) => tester.sendKeyEvent(
        LogicalKeyboardKey.numpad7,
        physicalKey: PhysicalKeyboardKey.numpad7,
        character: character,
      );
      await press();
      expect(session.keys, [(KeyKind.down, Hid.home), (KeyKind.up, Hid.home)]);
      session.keys.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.numLock);
      await press(character: '7');
      expect(session.keys, isEmpty, reason: 'text');
      await tester.sendKeyEvent(LogicalKeyboardKey.numLock);
      await endPhone(tester);
      // No Apple keyboard has it.
    }, skip: isApple);

    testWidgets('Shift with a page or an end moves the history, here only', (
      tester,
    ) async {
      late TerminalController other;
      final (c, session) = await open(
        tester,
        mirrors: (core) {
          other = TerminalController(app: core, label: 'web-2');
          (other.session as _Session).pane = other;
          return [other];
        },
      );
      session.keys.clear();
      final page = rowsOf(c) - 1;
      expect(page, greaterThan(3));
      await shifted(tester, LogicalKeyboardKey.pageUp);
      await shifted(tester, LogicalKeyboardKey.pageUp);
      expect(session.offset, page * 2);
      await shifted(tester, LogicalKeyboardKey.pageDown);
      expect(session.offset, page);
      await shifted(tester, LogicalKeyboardKey.home);
      expect(session.offset, session.above);
      await shifted(tester, LogicalKeyboardKey.end);
      expect(session.offset, 0);
      expect(session.keys, isEmpty, reason: 'the program hears nothing');
      expect((other.session as _Session).moves, isEmpty);

      // `vim` and `less` get theirs.
      c.altScreen = true;
      session.moves.clear();
      await shifted(tester, LogicalKeyboardKey.pageUp);
      expect(session.moves, isEmpty);
      expect(session.keys.first, (KeyKind.down, Hid.pageUp));
      await endPhone(tester);
    });

    testWidgets('a recording moves with or without Shift, and hears nothing', (
      tester,
    ) async {
      final (_, session) = await open(tester, readOnly: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      expect(session.offset, greaterThan(3));
      await shifted(tester, LogicalKeyboardKey.home);
      expect(session.offset, session.above);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      expect(session.offset, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(session.keys, isEmpty);
      await endPhone(tester);
    });

    testWidgets('a screen reader moves the history too', (tester) async {
      final semantics = tester.ensureSemantics();
      final (_, session) = await open(tester);
      tester.semantics.scrollDown();
      expect(session.offset, greaterThan(3), reason: 'back to the older');
      tester.semantics.scrollUp();
      expect(session.offset, 0);
      semantics.dispose();
      await endPhone(tester);
    });
  });

  group('a finger', () {
    const at = Offset(100, 300);

    // Each measures how fast it goes, and slows it down, in its own way.
    const slowing = TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    });

    /// Draws what is left of a throw.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 400; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    testWidgets('moves the lines it drags, and no more if it stops first', (
      tester,
    ) async {
      final (c, session) = await open(tester);
      final height = c.currentRenderer!.metrics.height;
      final finger = await tester.startGesture(at, pointer: 7);
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(
          Offset(0, height),
          timeStamp: Duration(milliseconds: 16 * i),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      final dragged = session.offset;
      expect(dragged, inInclusiveRange(8, 10));
      await tester.pump(const Duration(milliseconds: 300));
      // It leaves from a point next to the last one, which the engine tells
      // with a move of its own.
      const left = Duration(milliseconds: 460);
      await finger.updateWithCustomEvent(
        PointerMoveEvent(
          pointer: 7,
          timeStamp: left,
          position: at + Offset(0, height * 10 - 0.4),
          delta: const Offset(0, -0.4),
          synthesized: true,
        ),
      );
      await finger.up(timeStamp: left);
      await settle(tester);
      expect(session.offset, dragged);
      expect(session.moves, isEmpty);
      await endPhone(tester);
    }, variant: slowing);

    testWidgets(
      'throws the history, which slows down to a stop',
      variant: slowing,
      (tester) async {
        final (_, session) = await open(tester);
        await tester.flingFrom(at, const Offset(0, 200), 2000);
        final thrown = session.offset;
        expect(thrown, greaterThan(0));
        await settle(tester);
        final stopped = session.offset;
        expect(stopped, greaterThan(thrown + 10));
        await settle(tester);
        expect(session.offset, stopped);
        // And back, to the live screen at most.
        for (var i = 0; i < 20 && session.offset > 0; i++) {
          await tester.flingFrom(at, const Offset(0, -200), 4000);
          await settle(tester);
        }
        expect(session.offset, 0);
        session.moves.clear();
        await tester.flingFrom(at, const Offset(0, -200), 4000);
        await settle(tester);
        expect(session.moves, isEmpty, reason: 'there already');
        await endPhone(tester);
      },
    );

    testWidgets('stops it on touch, and that is not a tap', (tester) async {
      final (_, session) = await open(tester);
      // The keyboard is away: a tap would bring it.
      tester.testTextInput.hide();
      session.link = const LinkView(
        url: 'https://vaelik.test',
        text: 'vaelik.test',
        row: 0,
        start: 0,
        end: 10,
      );
      await tester.flingFrom(at, const Offset(0, 200), 3000);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      final moving = session.offset;
      await tester.tapAt(at);
      await settle(tester);
      expect(session.offset, moving);
      expect(find.byKey(const ValueKey('link.sheet')), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      // The next one is.
      await tester.tapAt(at);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('link.sheet')), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('typing takes it down and it stays there', (tester) async {
      final (_, session) = await open(tester);
      await tester.flingFrom(at, const Offset(0, 200), 3000);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(session.offset, greaterThan(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(session.offset, 0);
      await settle(tester);
      expect(session.offset, 0);
      await endPhone(tester);
    });

    testWidgets('ends on the oldest line', (tester) async {
      final (_, session) = await open(tester, above: 20);
      await tester.flingFrom(at, const Offset(0, 200), 6000);
      await settle(tester);
      expect(session.offset, 20);
      expect(session.moves.length, lessThan(30), reason: 'it stops asking');
      await endPhone(tester);
    });

    // An iPhone's is the longest in stopping.
    testWidgets(
      'taps as soon as nothing is seen to move',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        const frame = Duration(milliseconds: 16);
        Future<void> fling() =>
            tester.flingFrom(at, const Offset(0, 200), 2000);
        final (_, session) = await open(tester);
        // How far it goes, and for how many frames.
        await fling();
        var last = 0;
        for (var i = 1; i <= 400; i++) {
          final before = session.offset;
          await tester.pump(frame);
          if (session.offset != before) last = i;
        }
        // The same throw, with the oldest line a little before that: it goes on
        // for a while, asking for lines that are not there.
        session
          ..above = session.offset - 6
          .._goTo(0)
          ..link = const LinkView(
            url: 'https://vaelik.test',
            text: 'vaelik.test',
            row: 0,
            start: 0,
            end: 10,
          );
        await fling();
        var frames = 0;
        while (session.offset < session.above) {
          expect(++frames, lessThan(400));
          await tester.pump(frame);
        }
        for (var i = 0; i < 22; i++, frames++) {
          await tester.pump(frame);
        }
        expect(frames, lessThan(last), reason: 'it goes on');
        await tester.tapAt(at);
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const ValueKey('link.sheet')), findsOneWidget);
        await endPhone(tester);
      },
    );

    testWidgets('throws nothing at a program that takes the wheel', (
      tester,
    ) async {
      final (c, session) = await open(tester);
      for (final take in [
        () => c.altScreen = true,
        () {
          c.altScreen = false;
          c.mouseTracking = true;
        },
      ]) {
        take();
        session.wheels.clear();
        await tester.flingFrom(at, const Offset(0, 200), 3000);
        final dragged = session.wheels.length;
        expect(dragged, greaterThan(0));
        await settle(tester);
        expect(session.wheels.length, dragged);
        expect(session.moves, isEmpty);
      }
      await endPhone(tester);
    });

    testWidgets('held still, it selects; two change the text size', (
      tester,
    ) async {
      final (c, session) = await open(tester);
      final finger = await tester.startGesture(at);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
      await finger.moveBy(const Offset(60, 0));
      await finger.up();
      expect(session.selecting.first, 'press');
      expect(session.selecting.last, 'release');
      expect(session.selecting, contains('drag'));
      expect(session.wheels, isEmpty);
      // The menu, for copying it; gone with a tap outside.
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PopupMenuItem<VoidCallback>), findsWidgets);
      await tester.tapAt(const Offset(350, 790));
      await tester.pump(const Duration(seconds: 1));

      session.selecting.clear();
      final zoom = c.zoom;
      final a = await tester.startGesture(at, pointer: 21);
      final b = await tester.startGesture(
        at + const Offset(100, 0),
        pointer: 22,
      );
      await b.moveBy(const Offset(40, 0));
      expect(c.zoom, zoom + 1);
      await b.moveBy(const Offset(-60, 0));
      expect(c.zoom, zoom);
      await a.up();
      await b.up();
      await settle(tester);
      expect(session.wheels, isEmpty, reason: 'a pinch scrolls nothing');
      expect(session.moves, isEmpty);
      expect(session.selecting, isEmpty);
      await endPhone(tester);
    });

    testWidgets('that stays after a pinch moves the lines, and two are no '
        'tap nor a long press', (tester) async {
      final (c, session) = await open(tester);
      // The keyboard is away: a tap would bring it.
      tester.testTextInput.hide();
      final zoom = c.zoom;
      final a = await tester.startGesture(at, pointer: 31);
      await tester.pump(const Duration(milliseconds: 100));
      final b = await tester.startGesture(
        at + const Offset(100, 0),
        pointer: 32,
      );
      await tester.pump(kLongPressTimeout * 2);
      expect(session.selecting, isEmpty);

      // With a third one there is no zoom, until it goes.
      final third = await tester.startGesture(
        at + const Offset(0, 100),
        pointer: 33,
      );
      await b.moveBy(const Offset(60, 0));
      expect(c.zoom, zoom);
      await third.up();
      await b.moveBy(const Offset(1, 0));
      expect(c.zoom, zoom + 1);

      expect(session.wheels, isEmpty);
      await b.up();
      await a.moveBy(const Offset(0, 100));
      final dragged = session.offset;
      expect(dragged, greaterThan(0));
      await a.up();
      await settle(tester);
      expect(session.offset, dragged);

      final again = await tester.startGesture(at, pointer: 34);
      final other = await tester.startGesture(
        at + const Offset(100, 0),
        pointer: 35,
      );
      await again.up();
      await other.up();
      await settle(tester);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(session.selecting, isEmpty);
      await endPhone(tester);
    });

    testWidgets('taken away halfway does nothing more', (tester) async {
      final (_, session) = await open(tester);
      tester.testTextInput.hide();
      // Before it was a long press.
      var finger = await tester.startGesture(at, pointer: 41);
      await finger.cancel();
      await tester.pump(kLongPressTimeout * 2);
      expect(session.selecting, isEmpty);

      // While it selects: what it selected stays, with no menu.
      finger = await tester.startGesture(at, pointer: 42);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
      expect(session.selecting, ['press', 'drag']);
      await finger.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(session.selecting, ['press', 'drag']);
      expect(find.byType(PopupMenuItem<VoidCallback>), findsNothing);

      // While it drags the lines: it throws nothing.
      finger = await tester.startGesture(at, pointer: 43);
      for (var i = 1; i <= 8; i++) {
        await finger.moveBy(
          const Offset(0, 30),
          timeStamp: Duration(milliseconds: 16 * i),
        );
      }
      final dragged = session.offset;
      expect(dragged, greaterThan(0));
      await finger.cancel();
      await settle(tester);
      expect(session.offset, dragged);
      expect(session.moves, isEmpty);

      // Two of them: the next one is one again, and its tap a tap.
      final a = await tester.startGesture(at, pointer: 44);
      final b = await tester.startGesture(
        at + const Offset(100, 0),
        pointer: 45,
      );
      await a.cancel();
      await b.cancel();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tapAt(at);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await endPhone(tester);
    });

    testWidgets('at an end of the text sizes, one step back is one size', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      // As with the setting at its biggest and at its smallest.
      for (final (base, step, end) in [(40.0, 1.0, 48.0), (8.0, -1.0, 6.0)]) {
        c
          ..baseFontSize = base
          ..resetZoom();
        expect(c.fontSize, base);
        for (var i = 0; i < 30; i++) {
          c.zoomBy(step);
        }
        expect(c.fontSize, end);
        c.zoomBy(-step);
        expect(c.fontSize, end - step);
        c.resetZoom();
        expect(c.fontSize, base);
      }
      await endPhone(tester);
    });

    testWidgets('the scrollback cannot be cleared where there is none', (
      tester,
    ) async {
      final (c, _) = await open(tester);
      final clear = find.byKey(const ValueKey('terminal.clearScrollback'));
      for (final (phase, mosh, there) in [
        (Phase.connected, false, true),
        (Phase.connected, true, false),
        // What was before Mosh is back on the screen, and its history.
        (Phase.closed, true, true),
      ]) {
        c
          ..phase = phase
          ..connected = ConnectedView(
            protocol: ProtocolKind.ssh,
            mosh: mosh,
            host: 'web.example.com',
            port: 22,
            kex: 'mlkem768x25519-sha256',
            postQuantum: true,
            cipher: 'chacha20-poly1305',
            hostKeyAlgorithm: 'ssh-ed25519',
            fingerprint: 'SHA256:abc',
            trust: TrustKind.known,
            ca: '',
            hops: 1,
            connectMs: 42,
          );
        await tester.tapAt(
          at,
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<PopupMenuItem<VoidCallback>>(clear).enabled,
          there,
          reason: '$phase, Mosh: $mosh',
        );
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
      await endPhone(tester);
    });

    testWidgets('may let go of a terminal that is no longer there', (
      tester,
    ) async {
      final (_, session) = await open(tester);
      final fingers = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await fingers.panZoomStart(at);
      for (var i = 1; i <= 8; i++) {
        await fingers.panZoomUpdate(
          at,
          pan: Offset(0, 30.0 * i),
          timeStamp: Duration(milliseconds: 16 * i),
        );
      }
      expect(session.offset, greaterThan(0));
      final before = session.offset;
      await tester.pumpWidget(const SizedBox());
      await fingers.panZoomUpdate(
        at,
        pan: const Offset(0, 270),
        timeStamp: const Duration(milliseconds: 144),
      );
      await fingers.panZoomEnd(timeStamp: const Duration(milliseconds: 145));
      expect(tester.takeException(), isNull);
      expect(session.offset, before);
      await endPhone(tester);
    });

    testWidgets('two on a trackpad throw it too', (tester) async {
      final (_, session) = await open(tester);
      await tester.trackpadFlingFrom(at, const Offset(0, 200), 2000);
      final thrown = session.offset;
      expect(thrown, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(session.offset, greaterThan(thrown));
      // Back on it: macOS and Windows say so with this.
      final pointer = TestPointer(9, PointerDeviceKind.trackpad)..hover(at);
      await tester.sendEventToBinding(pointer.scrollInertiaCancel());
      final caught = session.offset;
      await settle(tester);
      expect(session.offset, caught);
      // A mouse's wheel is its own lines and no more.
      session.moves.clear();
      final mouse = TestPointer(10, PointerDeviceKind.mouse)..hover(at);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      final wheeled = session.offset;
      expect(wheeled, greaterThan(caught));
      await settle(tester);
      expect(session.offset, wheeled);
      expect(session.moves, isEmpty);
      await endPhone(tester);
    });
  });

  group('a mouse that selects past an edge', () {
    const at = Offset(100, 300);
    const step = Duration(milliseconds: 60);

    testWidgets('moves the history while it is out, faster the further', (
      tester,
    ) async {
      final (c, session) = await open(tester);
      // A pager: for it the wheel is arrows.
      c.altScreen = true;
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(at + const Offset(0, 10));
      await tester.pump(step * 3);
      expect(session.selecting, ['press', 'drag']);
      expect(session.moves, isEmpty);

      // Just over the top: in the margin of the text.
      await mouse.moveTo(const Offset(100, 5));
      expect(session.moves, isEmpty, reason: 'not at once');
      await tester.pump(step);
      expect(session.moves, [1]);
      final x = session.drags.last.$1.dx;
      expect(session.drags.last, (Offset(x, 0), false));
      await mouse.moveTo(const Offset(100, -800));
      await tester.pump(step * 3);
      expect(session.moves, [1, 6, 6, 6]);

      session.moves.clear();
      await mouse.moveTo(const Offset(100, 2000));
      await tester.pump(step);
      expect(session.moves, [-6]);
      final height = rowsOf(c) * c.currentRenderer!.metrics.height;
      expect(session.drags.last.$1.dy, moreOrLessEquals(height - 1));

      // Back in, it stops.
      session.moves.clear();
      await mouse.moveTo(at);
      await tester.pump(step * 3);
      expect(session.moves, isEmpty);

      // Alt selects a block, out there too.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await mouse.moveTo(const Offset(100, 5));
      await tester.pump(step);
      expect(session.moves, [1]);
      expect(session.drags.last, (Offset(x, 0), true));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);

      // Let go out there, it stops too.
      session.moves.clear();
      await mouse.up();
      expect(session.selecting.last, 'release');
      await tester.pump(step * 3);
      expect(session.moves, isEmpty);
      expect(session.selecting.last, 'release');
      expect(session.wheels, isEmpty);
      await endPhone(tester);
    });

    testWidgets('moves nothing once the terminal is gone', (tester) async {
      final (_, session) = await open(tester);
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(const Offset(100, -50));
      await tester.pump(step);
      expect(session.moves, isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      session.moves.clear();
      await tester.pump(step * 3);
      expect(session.moves, isEmpty);
      await endPhone(tester);
    });
  });
}
