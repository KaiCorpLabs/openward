// Where each key goes, on each system's keyboard, whatever the one that
// runs the tests.
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/settings.dart' show OptionAltChoice;
import 'package:openward/terminal/key_route.dart';
import 'package:openward/terminal/keys.dart';

const _all = ['linux', 'windows', 'macos', 'ios', 'android'];
const _pc = ['linux', 'windows'];
const _apple = ['macos', 'ios'];

const _c = Hid.a + 2;
const _q = Hid.a + 16;

/// A keypad digit's key: 1 to 9, then 0 and the point.
int _pad(int i) => 0x00070058 + i;

void main() {
  /// What [hid] does on each of [systems]: the same on all of them.
  void goes(
    List<String> systems,
    int hid,
    KeyRoute route, {
    int? as,
    String character = '',
    int mods = 0,
    OptionAltChoice optionAsAlt = OptionAltChoice.off,
    bool reportAllKeys = false,
    bool keypadApplication = false,
    bool altScreen = false,
    bool readOnly = false,
  }) {
    for (final os in systems) {
      expect(
        routeKey(
          hid: hid,
          character: character,
          mods: mods,
          optionAsAlt: optionAsAlt,
          reportAllKeys: reportAllKeys,
          keypadApplication: keypadApplication,
          altScreen: altScreen,
          readOnly: readOnly,
          os: os,
        ),
        (route: route, hid: as ?? hid),
        reason: '$os ${hid.toRadixString(16)} "$character" $mods',
      );
    }
  }

  test('text is the input method\'s; keys without text, the program\'s', () {
    goes(_all, _c, KeyRoute.text, character: 'c');
    goes(_all, _c, KeyRoute.text, character: 'C', mods: Mods.shift);
    goes(_all, Hid.space, KeyRoute.text, character: ' ');
    // A dead key says nothing yet.
    goes(_all, 0x00070034, KeyRoute.text);
    for (final hid in [Hid.enter, Hid.tab, Hid.arrowUp, Hid.home, Hid.delete]) {
      goes(_all, hid, KeyRoute.program);
    }
    // Apple's keyboards give these a character of their own.
    goes(_apple, Hid.arrowUp, KeyRoute.program, character: '\uF700');
    // All of them, when the program asks for it.
    goes(_all, _c, KeyRoute.program, character: 'c', reportAllKeys: true);
  });

  test('Ctrl and Alt make a key of a letter; AltGr types', () {
    goes(_all, _c, KeyRoute.program, character: 'c', mods: Mods.ctrl);
    goes(
      [..._pc, 'android'],
      _c,
      KeyRoute.program,
      character: 'c',
      mods: Mods.alt,
    );
    // AltGr+Q on a German keyboard: Windows says Ctrl+Alt.
    const altGr = Mods.ctrl | Mods.alt | Mods.altRight;
    goes(['windows'], _q, KeyRoute.text, character: '@', mods: altGr);
    // One that types nothing there is a chord.
    goes(['windows'], _q, KeyRoute.program, mods: altGr);
    goes(['linux'], _q, KeyRoute.program, character: 'q', mods: altGr);
  });

  test('Option types, unless the settings make it Alt', () {
    const left = Mods.alt, right = Mods.alt | Mods.altRight;
    void option(OptionAltChoice which, int mods, KeyRoute route) =>
        goes(_apple, _q, route, character: 'œ', mods: mods, optionAsAlt: which);
    option(OptionAltChoice.off, left, KeyRoute.text);
    option(OptionAltChoice.off, right, KeyRoute.text);
    option(OptionAltChoice.both, left, KeyRoute.program);
    option(OptionAltChoice.both, right, KeyRoute.program);
    option(OptionAltChoice.left, left, KeyRoute.program);
    option(OptionAltChoice.left, right, KeyRoute.text);
    option(OptionAltChoice.right, left, KeyRoute.text);
    option(OptionAltChoice.right, right, KeyRoute.program);
  });

  test('the keypad types with Num Lock and moves without it', () {
    const moves = [
      Hid.end, // 1
      Hid.arrowDown,
      Hid.pageDown,
      Hid.arrowLeft,
      null, // 5 does nothing
      Hid.arrowRight,
      Hid.home,
      Hid.arrowUp,
      Hid.pageUp,
      Hid.insert, // 0
      Hid.delete, // the point
    ];
    const types = '1234567890.';
    for (final (i, move) in moves.indexed) {
      final hid = _pad(i + 1);
      goes(_all, hid, KeyRoute.text, character: types[i], mods: Mods.numLock);
      if (move == null) {
        goes(_all, hid, KeyRoute.text);
        continue;
      }
      goes([..._pc, 'android'], hid, KeyRoute.program, as: move);
      // Moving, even where the program asked for the keypad's own.
      goes(_pc, hid, KeyRoute.program, as: move, keypadApplication: true);
      // Shift takes Num Lock back for a moment: inside `vim`, the same
      // key with Shift.
      goes(
        _pc,
        hid,
        KeyRoute.program,
        as: move,
        mods: Mods.shift | Mods.numLock,
        altScreen: true,
      );
      // No Num Lock to be off.
      goes(_apple, hid, KeyRoute.text);
    }
    // The keypad's own sequences, with it.
    goes(
      _all,
      _pad(7),
      KeyRoute.program,
      character: '7',
      mods: Mods.numLock,
      keypadApplication: true,
    );
    // With Ctrl or Alt neither types: Num Lock says which it is, where the
    // system can be believed.
    for (final held in [Mods.ctrl, Mods.alt]) {
      goes(['linux'], _pad(1), KeyRoute.program, as: Hid.end, mods: held);
      goes(['linux'], _pad(1), KeyRoute.program, mods: held | Mods.numLock);
      for (final lock in [0, Mods.numLock]) {
        final mods = held | lock;
        goes(['windows', 'android'], _pad(1), KeyRoute.program, mods: mods);
      }
    }
    // The rest of the keypad is what it was.
    goes(_all, 0x00070058, KeyRoute.program); // Enter
    goes(_all, 0x00070057, KeyRoute.text, character: '+');
  });

  test('Shift and a page or an end move the history', () {
    const keys = [Hid.pageUp, Hid.pageDown, Hid.home, Hid.end];
    for (final hid in keys) {
      goes(_all, hid, KeyRoute.history, mods: Mods.shift);
      // Whatever the locks say.
      goes(
        _all,
        hid,
        KeyRoute.history,
        mods: Mods.shift | Mods.capsLock | Mods.numLock,
      );
      // A program with the whole screen has none to move.
      goes(_all, hid, KeyRoute.program, mods: Mods.shift, altScreen: true);
      // On their own, or with something else, they are the program's.
      goes(_all, hid, KeyRoute.program);
      goes(_all, hid, KeyRoute.program, mods: Mods.shift | Mods.ctrl);
      goes(_all, hid, KeyRoute.program, mods: Mods.shift | Mods.alt);
      // Nobody else wants them in a recording.
      goes(_all, hid, KeyRoute.history, readOnly: true);
      goes(_all, hid, KeyRoute.history, mods: Mods.shift, readOnly: true);
    }
    goes(_all, Hid.arrowUp, KeyRoute.program, mods: Mods.shift);
    // The keypad's too, without Num Lock.
    goes(_pc, _pad(9), KeyRoute.history, as: Hid.pageUp, mods: Mods.shift);
  });
}
