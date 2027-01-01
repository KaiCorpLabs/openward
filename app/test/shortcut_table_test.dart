// The table of the window's shortcuts: that no two fight for a key, which
// ones a terminal lets through, and how they are named.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations_en.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/terminal/keys.dart';
import 'package:vaelik/window/shortcut_table.dart';

KeyDownEvent _down(LogicalKeyboardKey key) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: key,
  timeStamp: Duration.zero,
);

int _mods(SingleActivator keys) =>
    (keys.shift ? Mods.shift : 0) |
    (keys.control ? Mods.ctrl : 0) |
    (keys.alt ? Mods.alt : 0) |
    (keys.meta ? Mods.superKey : 0);

const _ctrlShift = Mods.ctrl | Mods.shift;
const _altGr = Mods.alt | Mods.altRight;

void main() {
  tearDown(() {
    macShortcuts = isApple;
    terminalKeysFirst = false;
  });

  for (final mac in [true, false]) {
    final whose = mac ? "a Mac's" : "a PC's";

    test('$whose: each key does one thing, and the terminal lets it '
        'through', () {
      macShortcuts = mac;
      for (final shortcut in AppShortcut.values) {
        for (final chord in shortcut.chords) {
          final mods = _mods(chord);
          final why = '${shortcut.name}: ${chord.debugDescribeKeys()}';
          expect(
            AppShortcut.values.where((s) => s.matches(chord.trigger, mods)),
            [shortcut],
            reason: why,
          );
          expect(
            isAppShortcut(_down(chord.trigger), mods),
            isTrue,
            reason: why,
          );
        }
      }
    });
  }

  test("what the window keeps for itself: with a Mac's, all with ⌘", () {
    macShortcuts = true;
    final t = _down(LogicalKeyboardKey.keyT);
    expect(isAppShortcut(t, Mods.superKey), isTrue);
    expect(isAppShortcut(_down(LogicalKeyboardKey.f5), Mods.superKey), isTrue);
    expect(isAppShortcut(t, _ctrlShift), isFalse);
    expect(isAppShortcut(t, Mods.ctrl), isFalse);
    // The setting for the program is a PC's.
    terminalKeysFirst = true;
    expect(isAppShortcut(_down(LogicalKeyboardKey.tab), Mods.ctrl), isTrue);
  });

  test("with a PC's, its shortcuts and Ctrl+Shift with any letter", () {
    macShortcuts = false;
    final t = _down(LogicalKeyboardKey.keyT);
    expect(isAppShortcut(t, _ctrlShift), isTrue);
    expect(isAppShortcut(_down(LogicalKeyboardKey.keyZ), _ctrlShift), isTrue);
    expect(isAppShortcut(t, _ctrlShift | Mods.alt), isTrue);
    // AltGr types.
    expect(isAppShortcut(t, _ctrlShift | _altGr), isFalse);
    expect(isAppShortcut(t, Mods.ctrl), isFalse);
    expect(isAppShortcut(t, Mods.superKey), isFalse);
    final left = _down(LogicalKeyboardKey.arrowLeft);
    expect(isAppShortcut(left, Mods.ctrl), isFalse);
    // The lock keys change nothing.
    expect(isAppShortcut(t, _ctrlShift | Mods.capsLock), isTrue);
  });

  test('the keys of the panes are free with only one', () {
    macShortcuts = false;
    for (final (key, mods) in [
      (LogicalKeyboardKey.arrowLeft, _ctrlShift),
      (LogicalKeyboardKey.arrowDown, _ctrlShift),
      (LogicalKeyboardKey.enter, _ctrlShift),
      (LogicalKeyboardKey.arrowRight, _ctrlShift | Mods.alt),
    ]) {
      expect(isAppShortcut(_down(key), mods), isTrue);
      expect(isAppShortcut(_down(key), mods, split: false), isFalse);
    }
  });

  test('the program first takes those with Ctrl alone', () {
    macShortcuts = false;
    const ctrlAlone = [
      (LogicalKeyboardKey.tab, Mods.ctrl),
      (LogicalKeyboardKey.comma, Mods.ctrl),
      (LogicalKeyboardKey.equal, Mods.ctrl),
      (LogicalKeyboardKey.add, Mods.ctrl),
      (LogicalKeyboardKey.digit3, Mods.ctrl | Mods.alt),
      (LogicalKeyboardKey.digit9, Mods.ctrl | Mods.alt),
    ];
    for (final first in [false, true]) {
      terminalKeysFirst = first;
      for (final (key, mods) in ctrlAlone) {
        expect(isAppShortcut(_down(key), mods), !first, reason: key.debugName);
      }
      for (final (key, mods) in [
        (LogicalKeyboardKey.keyT, _ctrlShift),
        (LogicalKeyboardKey.keyT, _ctrlShift | Mods.alt),
        (LogicalKeyboardKey.arrowLeft, _ctrlShift),
        (LogicalKeyboardKey.keyL, Mods.ctrl | Mods.alt),
      ]) {
        expect(isAppShortcut(_down(key), mods), isTrue, reason: key.debugName);
      }
    }
  });

  test('the text grows with + wherever the keyboard has it', () {
    for (final mac in [true, false]) {
      macShortcuts = mac;
      final mod = mac ? Mods.superKey : Mods.ctrl;
      for (final (key, mods) in [
        (LogicalKeyboardKey.equal, mod),
        (LogicalKeyboardKey.equal, mod | Mods.shift),
        (LogicalKeyboardKey.add, mod),
        (LogicalKeyboardKey.add, mod | Mods.shift),
        (LogicalKeyboardKey.numpadAdd, mod),
      ]) {
        final why = '${key.debugName}, mac: $mac';
        expect(AppShortcut.textBigger.matches(key, mods), isTrue, reason: why);
        expect(isAppShortcut(_down(key), mods), isTrue, reason: why);
      }
    }
  });

  test('the vault locks with the keys of either, never with AltGr', () {
    const lock = AppShortcut.lockVault;
    const l = LogicalKeyboardKey.keyL;
    for (final mac in [true, false]) {
      macShortcuts = mac;
      for (final mods in [
        Mods.superKey,
        Mods.ctrl | Mods.alt,
        _ctrlShift | Mods.alt,
      ]) {
        expect(lock.matches(l, mods), isTrue, reason: '$mods, mac: $mac');
        expect(isAppShortcut(_down(l), mods), isTrue);
      }
      for (final mods in [Mods.ctrl | _altGr, _ctrlShift | _altGr]) {
        expect(lock.matches(l, mods), isFalse, reason: '$mods, mac: $mac');
        expect(isAppShortcut(_down(l), mods), isFalse);
      }
    }
  });

  test('named as each keyboard and language do', () {
    final es = AppLocalizationsEs(), en = AppLocalizationsEn();
    for (final (shortcut, mac, pc) in [
      (AppShortcut.palette, ['⌘K', '⌘P'], ['Ctrl+Mayús+K', 'Ctrl+Mayús+P']),
      (AppShortcut.reopenTab, ['⌘⇧T'], ['Ctrl+Mayús+Alt+T']),
      (AppShortcut.settings, ['⌘,'], ['Ctrl+,']),
      (AppShortcut.lockVault, ['⌘L'], ['Ctrl+Mayús+Alt+L', 'Ctrl+Alt+L']),
      (AppShortcut.previousTab, ['⌃⇧Tab', '⌘⇧['], ['Ctrl+Mayús+Tab']),
      (AppShortcut.goToTab, ['⌘1 … ⌘8'], ['Ctrl+Alt+1 … Ctrl+Alt+8']),
      (AppShortcut.maximizePane, ['⌘⇧↩'], ['Ctrl+Mayús+↩']),
      (AppShortcut.equalizePanes, ['⌘⌥='], <String>[]),
      (AppShortcut.growPane, ['⌘⌥⇧→'], ['Ctrl+Mayús+Alt+→']),
      (AppShortcut.textBigger, ['⌘=', '⌘+'], ['Ctrl+=', 'Ctrl++']),
      (AppShortcut.paste, ['⌘V'], ['Ctrl+Mayús+V']),
    ]) {
      expect(shortcut.labels(es, apple: true), mac);
      expect(shortcut.labels(es, apple: false), pc);
    }
    expect(AppShortcut.find.label(en, apple: false), 'Ctrl+Shift+F');
    expect(AppShortcut.selectAll.label(en, apple: false), '');
    macShortcuts = false;
    expect(AppShortcut.tabLabel(es, 3), 'Ctrl+Alt+3');
    expect(AppShortcut.equalizePanes.menu, isNull);
    macShortcuts = true;
    expect(AppShortcut.tabLabel(es, 3), '⌘3');
    expect(AppShortcut.openLocal.menu, same(AppShortcut.openLocal.mac.first));
  });

  /// The keys down in order, and up again.
  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyDownEvent(key);
    }
    for (final key in keys.reversed) {
      await tester.sendKeyUpEvent(key);
    }
  }

  const ctrl = LogicalKeyboardKey.controlLeft;
  const shift = LogicalKeyboardKey.shiftLeft;
  const alt = LogicalKeyboardKey.altLeft;

  testWidgets('a key runs its shortcut once, with the left Alt only', (
    tester,
  ) async {
    macShortcuts = false;
    final heard = <String>[];
    var split = false;
    await tester.pumpWidget(
      CallbackShortcuts(
        bindings: {
          const AppActivator(AppShortcut.lockVault): () => heard.add('lock'),
          const AppActivator(AppShortcut.lastTab): () => heard.add('last'),
          AppActivator(AppShortcut.focusLeft, when: () => split): () =>
              heard.add('left'),
          for (var i = 1; i <= 8; i++)
            AppActivator.tab(i): () => heard.add('tab $i'),
        },
        child: const Focus(autofocus: true, child: SizedBox()),
      ),
    );
    await tester.pump();

    await press(tester, [ctrl, alt, LogicalKeyboardKey.keyL]);
    await press(tester, [ctrl, shift, alt, LogicalKeyboardKey.keyL]);
    expect(heard, ['lock', 'lock']);
    heard.clear();
    const altGr = LogicalKeyboardKey.altRight;
    await press(tester, [ctrl, altGr, LogicalKeyboardKey.keyL]);
    await press(tester, [ctrl, altGr, LogicalKeyboardKey.digit3]);
    expect(heard, isEmpty);

    await press(tester, [ctrl, alt, LogicalKeyboardKey.digit3]);
    await press(tester, [ctrl, alt, LogicalKeyboardKey.digit9]);
    expect(heard, ['tab 3', 'last']);
    heard.clear();

    await press(tester, [ctrl, shift, LogicalKeyboardKey.arrowLeft]);
    expect(heard, isEmpty);
    split = true;
    await press(tester, [ctrl, shift, LogicalKeyboardKey.arrowLeft]);
    expect(heard, ['left']);

    // The same binding, with the other keys.
    heard.clear();
    macShortcuts = true;
    await press(tester, [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.digit3,
    ]);
    expect(heard, ['tab 3']);
  });

  testWidgets('a text field is being typed in once it has text, and a button '
      'never is', (tester) async {
    final button = FocusNode();
    addTearDown(button.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const TextField(autofocus: true),
              TextButton(
                focusNode: button,
                onPressed: () {},
                child: const Text('go'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(typingInField(), isFalse);
    await tester.enterText(find.byType(TextField), 'web');
    expect(typingInField(), isTrue);
    button.requestFocus();
    await tester.pump();
    expect(typingInField(), isFalse);
  });
}
