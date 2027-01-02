// The parts of a terminal's input (`lib/terminal/input`) on their own, with
// no pane: what each one tells the program, the history and the input method,
// and what it leaves behind when it is let go.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/keys.dart';
import 'package:vaelik/core/palette.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/frame.dart' as frame;
import 'package:vaelik/terminal/input/ghost.dart';
import 'package:vaelik/terminal/input/ime.dart';
import 'package:vaelik/terminal/input/keys.dart';
import 'package:vaelik/terminal/input/pane_terminal.dart';
import 'package:vaelik/terminal/input/pointer.dart';
import 'package:vaelik/terminal/input/sender.dart';
import 'package:vaelik/terminal/input/touch.dart';
import 'package:vaelik/terminal/key_bar.dart';
import 'package:vaelik/terminal/new_output.dart';

import 'phone.dart';

/// Keeps what it is asked to do, in order.
class _Session extends PhoneSession {
  final did = <String>[];

  /// The row of the cursor, as the command line tracker reads it.
  String shown = r'$';

  @override
  CellPos? cursorCell() => CellPos(row: 0, col: shown.length);
  @override
  TypedLine? typedSince({required CellPos start}) =>
      TypedLine(text: shown, after: '');

  @override
  void scrollHistory({required int lines}) => did.add('history $lines');
  @override
  void wheel({
    required int lines,
    required double x,
    required double y,
    required int mods,
  }) => did.add('wheel $lines');
  @override
  void pointer({
    required PointerAction action,
    required PointerButton button,
    required int mods,
    required double x,
    required double y,
  }) => did.add('${action.name} ${button.name}');
  @override
  void selectPress({required double x, required double y}) => did.add('press');
  @override
  void selectDrag({
    required double x,
    required double y,
    required bool rectangle,
  }) => did.add('drag');
  @override
  void selectRelease({required double x, required double y}) =>
      did.add('release');
}

class _Core extends PhoneCore {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) => _Session();
}

/// The parts, put together as the pane does.
class _Input {
  _Input(this.tester, this.core, WidgetRef ref, this.focus, this._grid)
    : controller = TerminalController(app: core, label: 'web-1') {
    pane = PaneTerminal(
      ref: ref,
      focus: focus,
      controller: controller,
      rebuild: () => rebuilt++,
      wake: () {},
    )..rows = 10;
    pane.renderer =
        controller.renderer(1, fontSize: 14, palette: TermPalette.grafito)
          ..apply(
            frame.TermFrame(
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
            ),
          );
  }

  final WidgetTester tester;
  final _Core core;
  final GlobalKey _grid;
  final FocusNode focus;
  final TerminalController controller;
  late final PaneTerminal pane;

  /// What was asked of the pane.
  int rebuilt = 0;
  int cleared = 0;
  int opened = 0;
  int pasted = 0;
  final menus = <Offset>[];

  Future<void> _menu(Offset at) async => menus.add(at);
  Future<void> _paste() async => pasted++;

  late final output = OutputReader((_) {});
  late final scroll = HistoryScroll(pane, tester);
  late final sender = KeySender(
    pane,
    scroll,
    output,
    clearInput: () {
      cleared++;
      ime.clear();
    },
  );
  late final PaneIme ime = PaneIme(pane, sender, scroll, grid: _grid);
  late final ghost = GhostText(pane, output, clearInput: () => cleared++);
  late final keys = PaneKeys(pane, sender, ime, ghost, scroll, paste: _paste);
  late final touch = TouchInput(
    pane,
    scroll,
    openInput: () => opened++,
    openMenu: _menu,
  );
  late final pointer = PointerInput(
    pane,
    scroll,
    touch,
    openMenu: _menu,
    paste: _paste,
  );

  _Session get session => controller.session as _Session;
  List<String> get did => session.did;
  double get line => pane.renderer!.metrics.height;

  /// What the engine's text field was asked since the last time.
  List<String> asked() {
    final log = tester.testTextInput.log;
    final names = [
      for (final call in log) call.method.replaceFirst('TextInput.', ''),
    ];
    log.clear();
    return names;
  }

  void dispose() {
    scroll.dispose();
    output.forget();
    pointer.dispose();
    ime.dispose();
    touch.dispose();
  }
}

const _at = Offset(50, 50);
const _hold = Duration(milliseconds: 520);

PointerDownEvent _down(int finger, [Offset at = _at]) =>
    PointerDownEvent(pointer: finger, position: at);
PointerMoveEvent _move(int finger, Offset to, {Offset by = Offset.zero}) =>
    PointerMoveEvent(pointer: finger, position: to, delta: by);
PointerUpEvent _up(int finger, [Offset at = _at]) =>
    PointerUpEvent(pointer: finger, position: at);

KeyDownEvent _press(LogicalKeyboardKey key, PhysicalKeyboardKey where) =>
    KeyDownEvent(physicalKey: where, logicalKey: key, timeStamp: Duration.zero);

TextEditingValue _text(String text, {int? composingFrom}) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: text.length),
  composing: composingFrom == null
      ? TextRange.empty
      : TextRange(start: composingFrom, end: text.length),
);

void main() {
  setUpAll(initPhone);
  tearDown(() => Device.debugKeyboardRewrites = null);

  void inputTest(String name, Future<void> Function(_Input input) body) {
    testWidgets(name, (tester) async {
      final core = _Core();
      final grid = GlobalKey();
      final focus = FocusNode();
      late WidgetRef ref;
      // Only for its `ref`, the focus and the place of the cells.
      await startPhone(
        tester,
        phoneContainer(core),
        home: Scaffold(
          body: Consumer(
            builder: (_, r, _) {
              ref = r;
              return Focus(
                focusNode: focus,
                child: SizedBox(key: grid, width: 200, height: 100),
              );
            },
          ),
        ),
      );
      final input = _Input(tester, core, ref, focus, grid);
      await body(input);
      input.dispose();
      await tester.pumpWidget(const SizedBox());
      focus.dispose();
      input.controller.dispose();
      await tester.pump(const Duration(minutes: 2));
    });
  }

  group('the history', () {
    inputTest('moves by whole lines, and keeps the rest for the next', (
      i,
    ) async {
      i.scroll.scroll(i.line * 0.9, _at);
      expect(i.did, isEmpty);
      i.scroll.scroll(i.line * 0.9, _at);
      expect(i.did, ['wheel 1']);
      // Another gesture: not with what this one left.
      i.scroll
        ..startOver()
        ..scroll(i.line * 0.9, _at);
      expect(i.did, ['wheel 1']);
    });

    inputTest('is not the wheel of a program that is not there', (i) async {
      i.pane.readOnly = true;
      i.scroll.scroll(-i.line * 2.5, _at);
      expect(i.did, ['history -2']);
    });

    inputTest('moves by pages of what is shown, and to its ends', (i) async {
      for (final key in [Hid.pageUp, Hid.pageDown, Hid.home, Hid.end]) {
        i.scroll.page(key);
      }
      // Three rows are: one stays.
      const all = 1 << 30;
      expect(i.did, [
        'history 2',
        'history -2',
        'history $all',
        'history ${-all}',
      ]);
    });

    inputTest('goes on when it is thrown, until it is stopped', (i) async {
      void fling() {
        i.scroll.measure(_down(1), Offset.zero);
        for (var n = 1; n <= 8; n++) {
          i.scroll.follow(
            PointerMoveEvent(timeStamp: Duration(milliseconds: 16 * n)),
            Offset(0, 30.0 * n),
          );
        }
        i.scroll.letGo();
      }

      fling();
      expect(i.scroll.moving, isTrue);
      for (var n = 0; n < 4; n++) {
        await i.tester.pump(const Duration(milliseconds: 16));
      }
      expect(i.did, isNotEmpty);
      i.scroll.stop();
      expect(i.scroll.moving, isFalse);
      i.did.clear();
      await i.tester.pump(const Duration(seconds: 1));
      expect(i.did, isEmpty);

      // `vim` and `less` take the wheel: it would be keys for them.
      i.controller.altScreen = true;
      fling();
      expect(i.scroll.moving, isFalse);
    });
  });

  group('a finger', () {
    inputTest('held still selects, and then opens the menu', (i) async {
      i.touch.down(_down(1));
      await i.tester.pump(_hold);
      expect(i.did, ['press', 'drag']);
      expect(i.pane.selecting, isTrue);
      i.touch
        ..move(_move(1, const Offset(90, 50)))
        ..up(_up(1, const Offset(90, 50)));
      expect(i.did, ['press', 'drag', 'drag', 'release']);
      expect(i.pane.selecting, isFalse);
      expect(i.menus, [const Offset(90, 50)]);
      expect(i.opened, 0);
    });

    inputTest('taken away while it selects ends it, with no menu', (i) async {
      i.touch.down(_down(1));
      await i.tester.pump(_hold);
      i.touch.cancel(const PointerCancelEvent(pointer: 1, position: _at));
      expect(i.did, ['press', 'drag']);
      expect(i.pane.selecting, isFalse);
      expect(i.menus, isEmpty);
    });

    inputTest('taken away while it drags leaves no speed to throw with', (
      i,
    ) async {
      i.touch.down(_down(1));
      for (var n = 1; n <= 8; n++) {
        i.touch.move(
          PointerMoveEvent(
            pointer: 1,
            timeStamp: Duration(milliseconds: 16 * n),
            position: _at + Offset(0, 30.0 * n),
            delta: const Offset(0, 30),
          ),
        );
      }
      i.touch.cancel(const PointerCancelEvent(pointer: 1, position: _at));
      i.scroll.letGo();
      expect(i.scroll.moving, isFalse);
    });

    inputTest('that taps brings the keyboard, and clicks for a program that '
        'takes the mouse', (i) async {
      i.touch
        ..down(_down(1))
        ..up(_up(1));
      expect(i.did, isEmpty);
      expect(i.opened, 1);
      i.controller.mouseTracking = true;
      i.touch
        ..down(_down(2))
        ..up(_up(2));
      expect(i.did, ['down left', 'up left']);
      expect(i.opened, 2);
      // A recording takes neither.
      i.pane.readOnly = true;
      i.touch
        ..down(_down(3))
        ..up(_up(3));
      expect(i.did, ['down left', 'up left']);
      expect(i.opened, 2);
    });

    inputTest('with another changes the size, and nothing more', (i) async {
      i.touch
        ..down(_down(1))
        ..down(_down(2, const Offset(150, 50)))
        ..move(_move(2, const Offset(164, 50)));
      expect(i.controller.zoom, 0);
      i.touch.move(_move(2, const Offset(170, 50)));
      expect(i.controller.zoom, 1);
      await i.tester.pump(_hold);
      i.touch
        ..up(_up(1))
        ..up(_up(2));
      expect(i.did, isEmpty);
      expect(i.opened, 0);
    });

    inputTest('is not waited for once the terminal goes', (i) async {
      i.touch
        ..down(_down(1))
        ..dispose();
      await i.tester.pump(_hold);
      expect(i.did, isEmpty);
    });
  });

  group('a mouse', () {
    const step = Duration(milliseconds: 60);
    PointerDownEvent press(int buttons) => PointerDownEvent(
      kind: PointerDeviceKind.mouse,
      position: _at,
      buttons: buttons,
    );

    inputTest('dragged past an edge moves the history until it lets go', (
      i,
    ) async {
      i.pointer
        ..down(press(kPrimaryButton))
        ..move(
          const PointerMoveEvent(
            kind: PointerDeviceKind.mouse,
            position: Offset(50, -1),
            buttons: kPrimaryButton,
          ),
        );
      expect(i.did, ['press', 'drag']);
      await i.tester.pump(step * 2);
      expect(i.did.skip(2), ['history 1', 'drag', 'history 1', 'drag']);
      i.did.clear();
      i.pointer.up(
        const PointerUpEvent(
          kind: PointerDeviceKind.mouse,
          position: Offset(50, -1),
        ),
      );
      await i.tester.pump(step * 2);
      expect(i.did, ['release']);
      expect(i.pane.selecting, isFalse);
      // Its timer is gone, not only idle: another selection wakes nothing.
      i.pane.selecting = true;
      await i.tester.pump(step * 2);
      expect(i.did, ['release']);
      i.pane.selecting = false;
    });

    inputTest('dragged past an edge moves nothing once the terminal goes', (
      i,
    ) async {
      i.pointer
        ..down(press(kPrimaryButton))
        ..move(
          const PointerMoveEvent(
            kind: PointerDeviceKind.mouse,
            position: Offset(50, -1),
            buttons: kPrimaryButton,
          ),
        )
        ..dispose();
      i.did.clear();
      await i.tester.pump(step * 2);
      expect(i.did, isEmpty);
    });

    inputTest('finds a link with the key held, and draws it once', (i) async {
      final modifier = isApple
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      i.session.link = const LinkView(
        url: 'https://vaelik.test',
        text: 'vaelik.test',
        row: 0,
        start: 0,
        end: 10,
      );
      const over = PointerHoverEvent(position: _at);
      i.pointer.hover(over);
      expect(i.pointer.link, isNull);
      await i.tester.sendKeyDownEvent(modifier);
      i.pointer
        ..hover(over)
        ..hover(over);
      expect(i.pointer.link?.url, 'https://vaelik.test');
      expect(i.pane.renderer!.link, isNotNull);
      expect(i.rebuilt, 1);
      // Another app in front is the one that hears the key let go.
      i.pointer.keyLost();
      expect(i.pointer.link, isNull);
      expect(i.pane.renderer!.link, isNull);
      expect(i.rebuilt, 2);
      i.pointer.screenChanged();
      expect(i.pointer.link, isNull);
      await i.tester.sendKeyUpEvent(modifier);
    });

    inputTest('opens the menu with its right button, or pastes', (i) async {
      const up = PointerUpEvent(kind: PointerDeviceKind.mouse, position: _at);
      i.pointer
        ..down(press(kSecondaryButton))
        ..up(up);
      expect(i.menus, [_at]);
      expect(i.pasted, 0);
      i.pane.ref
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(rightClickPaste: true));
      i.pointer
        ..down(press(kSecondaryButton))
        ..up(up);
      expect(i.menus, [_at]);
      expect(i.pasted, 1);
      // The program's, if it wants it.
      i.controller.mouseTracking = true;
      i.pointer
        ..down(press(kSecondaryButton))
        ..up(up);
      expect(i.did, ['down right', 'up right']);
      expect(i.pasted, 1);
    });
  });

  group('the input method', () {
    inputTest('is opened in order, and closed with what it composed', (
      i,
    ) async {
      i.asked();
      i.ime.open();
      await i.tester.pump();
      expect(i.asked(), [
        'setClient',
        'setEditingState',
        'show',
        'setEditableSizeAndTransform',
        'setStyle',
        'setCaretRect',
        'setMarkedTextRect',
      ]);
      // Open already: only shown again.
      i.ime.open();
      expect(i.asked(), ['show']);

      i.ime.updateEditingValue(_text('  ni', composingFrom: 2));
      expect(i.ime.composing, 'ni');
      expect(i.rebuilt, 1);
      i.asked();
      i.ime.leave();
      await i.tester.pump();
      expect(i.ime.composing, '');
      expect(i.rebuilt, 2);
      expect(i.asked(), ['clearClient', 'hide']);
      expect(i.session.sent, isEmpty);
      // Nothing left to take away.
      i.ime.leave();
      await i.tester.pump();
      expect(i.rebuilt, 2);
      expect(i.asked(), isEmpty);
    });

    inputTest('types what changes, and is cleared after it', (i) async {
      i.ime.open();
      await i.tester.pump();
      i.asked();
      i.ime
        ..updateEditingValue(_text('  ls'))
        // On top of it: the clearing is still on its way.
        ..updateEditingValue(_text('  lsa'));
      expect(i.session.sent, ['ls', 'a']);
      expect(i.asked(), ['setEditingState']);
      await i.tester.pump();
      // It holds the other placeholder now, and one of it is deleted.
      expect(i.ime.currentTextEditingValue!.text, '\u00a0\u00a0');
      i.ime.updateEditingValue(_text('\u00a0'));
      expect(i.session.sent, ['ls', 'a', (Hid.backspace, 0)]);
    });

    inputTest('deletes nothing late, once the terminal goes', (i) async {
      Device.debugKeyboardRewrites = true;
      i.ime.open();
      await i.tester.pump();
      i.ime
        ..updateEditingValue(_text('  ㅎ'))
        // It waits for what the keyboard may write in its place.
        ..updateEditingValue(_text('  '))
        ..dispose();
      await i.tester.pump(const Duration(milliseconds: 1));
      expect(i.session.sent, ['ㅎ']);
    });
  });

  group('the keys', () {
    inputTest('go to every pane that hears them, and end what the input '
        'method holds', (i) async {
      final other = TerminalController(app: i.core, label: 'web-2');
      i.pane.mirrors = () => [other];
      i.sender.press(Hid.tab);
      expect(i.cleared, 1);
      // Asked for by the input method itself.
      i.sender.press(Hid.backspace, typed: true);
      expect(i.cleared, 1);
      i.sender.text('ls');
      const all = [(Hid.tab, 0), (Hid.backspace, 0), 'ls'];
      expect(i.session.sent, all);
      expect((other.session as _Session).sent, all);
      other.dispose();
    });

    inputTest('are of the input method while it composes', (i) async {
      final up = _press(
        LogicalKeyboardKey.arrowUp,
        PhysicalKeyboardKey.arrowUp,
      );
      i.ime.updateEditingValue(_text('  ni', composingFrom: 2));
      expect(i.keys.onKey(i.focus, up), KeyEventResult.ignored);
      expect(i.session.sent, isEmpty);
      i.ime.leave();
      const release = KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.arrowUp,
        logicalKey: LogicalKeyboardKey.arrowUp,
        timeStamp: Duration.zero,
      );
      // One that the program did not see pressed.
      expect(i.keys.onKey(i.focus, release), KeyEventResult.ignored);
      expect(i.keys.onKey(i.focus, up), KeyEventResult.handled);
      expect(i.keys.onKey(i.focus, release), KeyEventResult.handled);
      expect(i.session.sent, [(Hid.arrowUp, 0)]);
    });

    inputTest('of the bar take its Ctrl, and nothing in a recording', (
      i,
    ) async {
      stickyMods.tap(Mods.ctrl);
      i.keys.barText('cd');
      expect(stickyMods.value, 0);
      expect(i.session.sent, [(hidForChar('c'), Mods.ctrl), 'd']);
      i.pane.readOnly = true;
      i.keys
        ..barText('x')
        ..barKey(Hid.tab, 0);
      expect(i.session.sent, hasLength(2));
    });

    inputTest("of the bar bring the system's keyboard and take it away", (
      i,
    ) async {
      i.asked();
      i.keys.barKeyboard(show: true);
      await i.tester.pump();
      expect(i.asked().take(3), ['setClient', 'setEditingState', 'show']);
      i.keys.barKeyboard(show: false);
      expect(i.asked(), ['clearClient', 'hide']);
    });
  });

  group('a suggestion', () {
    /// `doc` typed at the prompt of a shell, with the keyboard here.
    Future<void> type(_Input i) async {
      i.focus.requestFocus();
      await i.tester.pump();
      i.controller
        ..phase = Phase.running
        ..line.text('doc', i.pane.screen);
      i.session.shown = r'$ doc';
      i.ghost.suggest();
      expect(i.ghost.rest, 'ker ps');
      expect(i.pane.renderer!.ghost, (row: 0, col: 0, text: 'ker ps'));
    }

    inputTest('is typed as it was shown, to the shell that it was for', (
      i,
    ) async {
      await type(i);
      // The one that was on view when the key went down.
      i.ghost.take('ker run');
      expect(i.session.sent, isEmpty);
      i.controller.phase = Phase.closed;
      i.ghost.take('ker ps');
      expect(i.session.sent, isEmpty);
      expect(i.cleared, 0);
      i.controller.phase = Phase.running;
      i.ghost.take('ker ps');
      expect(i.session.sent, ['ker ps']);
      expect(i.cleared, 1);
      expect(i.ghost.rest, isNull);
      expect(i.pane.renderer!.ghost, isNull);
    });

    inputTest('goes where there is no place for it', (i) async {
      await type(i);
      final other = TerminalController(app: i.core, label: 'web-2');
      for (final (why, set, undo) in [
        (
          'a program that draws the whole screen',
          () => i.controller.altScreen = true,
          () => i.controller.altScreen = false,
        ),
        (
          'broadcasting',
          () => i.pane.mirrors = () => [other],
          () => i.pane.mirrors = null,
        ),
        (
          'what the shell suggests itself',
          () => i.session.shown = r'$ docker',
          () => i.session.shown = r'$ doc',
        ),
      ]) {
        set();
        i.ghost.suggest();
        expect(i.ghost.rest, isNull, reason: why);
        expect(i.pane.renderer!.ghost, isNull, reason: why);
        undo();
        i.ghost.suggest();
        expect(i.ghost.rest, isNotNull, reason: 'after $why');
      }
      other.dispose();
    });
  });
}
