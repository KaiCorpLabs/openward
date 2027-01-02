// What is typed, on its way to the program.

import 'package:flutter/foundation.dart';

import '../../core/keys.dart';
import '../../core/settings.dart';
import '../../history/history.dart';
import '../../src/rust/api/session.dart';
import '../controller.dart';
import '../key_bar.dart';
import '../new_output.dart';
import 'pane_terminal.dart';
import 'touch.dart';

/// Sends keys and text to the session of the pane and, while broadcasting,
/// to the others that receive.
class KeySender {
  KeySender(
    this._pane,
    this._scroll,
    this._output, {
    required this._clearInput,
  });

  final PaneTerminal _pane;
  final HistoryScroll _scroll;
  final OutputReader _output;

  /// Takes what the input method holds away: a key ends it.
  final VoidCallback _clearInput;

  /// [typed] says that it is the input method that asks for the key.
  void key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
    bool typed = false,
  }) {
    if (kind != KeyKind.up) {
      _scroll.stop();
      _output.typed();
    }
    if (!typed && kind != KeyKind.up) _clearInput();
    final here = _pane.controller;
    for (final c in _pane.targets) {
      if (kind != KeyKind.up) {
        _track(c, hidUsage, mods, text, record: identical(c, here));
      }
      c.session.key(
        hidUsage: hidUsage,
        kind: kind,
        mods: mods,
        text: text,
        unshifted: unshifted,
      );
    }
  }

  /// Follows the command line, and at Enter marks what ran in the
  /// session's recording and, once for all the panes, keeps it in the
  /// history.
  void _track(
    TerminalController target,
    int hid,
    int mods,
    String text, {
    required bool record,
  }) {
    final line = target.line;
    final screen = SessionScreen(target.session);
    final held = mods & (Mods.shift | Mods.ctrl | Mods.alt | Mods.superKey);
    if (hid != Hid.enter || held != 0) {
      line.key(hid, mods, text, screen);
      return;
    }
    final unlogged = line.unlogged;
    final command = line.enterCommand(screen, altScreen: target.altScreen);
    if (command == null) return;
    if (!unlogged) target.session.logCommand(command: command.text);
    if (record && _pane.ref.read(settingsProvider).commandHistory) {
      _pane.ref
          .read(historyProvider.notifier)
          .add(command.text, target, origin: command.origin);
    }
  }

  void press(
    int hid, {
    int mods = 0,
    String text = '',
    int unshifted = 0,
    bool typed = false,
  }) {
    for (final kind in [KeyKind.down, KeyKind.up]) {
      key(
        hidUsage: hid,
        kind: kind,
        mods: mods,
        text: kind == KeyKind.down ? text : '',
        unshifted: unshifted,
        typed: typed,
      );
    }
  }

  /// Types [typed] as it is.
  void text(String typed) {
    _output.typed();
    for (final c in _pane.targets) {
      c.line.text(typed, SessionScreen(c.session));
      c.session.text(text: typed);
    }
  }

  /// Sends the first character of [typed] with the key bar's Ctrl or Alt
  /// and returns the rest ([applySticky]). When they can do nothing with it
  /// it is typed as it is, and they stay held.
  String withSticky(String typed) {
    final out = applySticky(typed, stickyMods.value);
    if (out == null) return typed;
    stickyMods.take();
    for (final k in out.keys) {
      press(k.hid, mods: k.mods, text: k.text, unshifted: k.unshifted);
    }
    return out.text;
  }
}
