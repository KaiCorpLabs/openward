// Where a key pressed over the terminal goes: a pure function, so that each
// system's keyboard can be tested on any of them.

import 'dart:io' show Platform;

import '../core/keys.dart';
import '../core/settings.dart' show OptionAltChoice;

enum KeyRoute {
  /// The input method, which brings back what it types as text: dead keys,
  /// compose sequences and IMEs work.
  text,

  /// The program, as a key: the encoder says it as the program asked.
  program,

  /// Nobody but this terminal: its history moves.
  history,
}

/// What the keypad's digits and point are without Num Lock.
const _keypadMoves = {
  0x00070059: Hid.end,
  0x0007005A: Hid.arrowDown,
  0x0007005B: Hid.pageDown,
  0x0007005C: Hid.arrowLeft,
  0x0007005E: Hid.arrowRight,
  0x0007005F: Hid.home,
  0x00070060: Hid.arrowUp,
  0x00070061: Hid.pageUp,
  0x00070062: Hid.insert,
  0x00070063: Hid.delete,
};

/// The movement key that a keypad key is when Num Lock is off (or Shift
/// takes it back for a moment), or null when it types.
///
/// By where the key is: the logical one is always the digit's, on Windows
/// and on Linux alike. What tells them apart is that it types nothing.
int? keypadMove(
  int hid, {
  required String character,
  required int mods,
  String? os,
}) {
  final system = os ?? Platform.operatingSystem;
  final move = _keypadMoves[hid];
  // An Apple keyboard has no Num Lock.
  if (move == null || system == 'macos' || system == 'ios') return null;
  if (character.isNotEmpty) return null;
  // Held with Ctrl, Alt or the system's key a digit types nothing either:
  // Num Lock says which it is, but only Linux tells it. Android does not,
  // and on Windows the engine tells its changes and not how it was when the
  // app opened, so that what it says may be the opposite.
  if (mods & (Mods.ctrl | Mods.alt | Mods.superKey) != 0) {
    if (system != 'linux' || mods & Mods.numLock != 0) return null;
  }
  return move;
}

/// Where [hid] goes, and as which key ([keypadMove]).
({KeyRoute route, int hid}) routeKey({
  required int hid,
  required String character,
  required int mods,

  /// Which Option is Alt on Apple's keyboards.
  OptionAltChoice optionAsAlt = OptionAltChoice.off,

  /// The program asked for every key as a sequence (kitty's protocol).
  bool reportAllKeys = false,

  /// The program asked for the keypad's own sequences (DECKPAM).
  bool keypadApplication = false,

  /// A program draws the whole screen: there is no history to move.
  bool altScreen = false,

  /// A recording: nobody takes the keys, so moving needs no Shift.
  bool readOnly = false,
  String? os,
}) {
  final system = os ?? Platform.operatingSystem;
  final printable = character.isNotEmpty && !isControlText(character);
  final move = keypadMove(
    hid,
    character: printable ? character : '',
    mods: mods,
    os: system,
  );
  final key = move ?? hid;

  final held = mods & (Mods.shift | Mods.ctrl | Mods.alt | Mods.superKey);
  if (_historyKeys.contains(key) &&
      !altScreen &&
      (held == Mods.shift || (readOnly && held == 0))) {
    return (route: KeyRoute.history, hid: key);
  }

  final altIsMeta =
      (system != 'macos' && system != 'ios') ||
      switch (optionAsAlt) {
        OptionAltChoice.off => false,
        OptionAltChoice.both => true,
        OptionAltChoice.left => mods & Mods.altRight == 0,
        OptionAltChoice.right => mods & Mods.altRight != 0,
      };
  final chord = mods & Mods.ctrl != 0 || (altIsMeta && mods & Mods.alt != 0);
  // AltGr on Windows is Ctrl+Alt and types characters (@ on many layouts).
  final altGr =
      system == 'windows' &&
      mods & Mods.ctrl != 0 &&
      mods & Mods.alt != 0 &&
      printable;
  final program =
      isFunctionalKey(key) ||
      (chord && !altGr) ||
      (reportAllKeys && printable) ||
      (keypadApplication && isKeypadKey(key));
  return (route: program ? KeyRoute.program : KeyRoute.text, hid: key);
}

/// The keys that move the history: a page, and its two ends.
const _historyKeys = {Hid.pageUp, Hid.pageDown, Hid.home, Hid.end};
