// The keys pressed over the terminal, and those of the phone's bar.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/keys.dart';
import '../../core/settings.dart' show OptionAltChoice;
import '../../src/rust/api/session.dart';
import '../../window/shortcut_table.dart';
import '../controller.dart';
import '../key_bar.dart';
import '../key_route.dart';
import 'ghost.dart';
import 'ime.dart';
import 'pane_terminal.dart';
import 'sender.dart';
import 'touch.dart';

/// Where each key goes: the input method, the program, the history, the
/// clipboard or the window.
class PaneKeys implements KeyBarTarget {
  PaneKeys(
    this._pane,
    this._sender,
    this._ime,
    this._ghost,
    this._scroll, {
    required this.paste,
  });

  final PaneTerminal _pane;
  final KeySender _sender;
  final PaneIme _ime;
  final GhostText _ghost;
  final HistoryScroll _scroll;
  final Future<void> Function() paste;

  /// Which Option is Alt, as the setting says.
  OptionAltChoice optionAsAlt = OptionAltChoice.off;

  /// Keys whose press went to the encoder, so their release does too, and
  /// as which one: the keypad's are others without Num Lock.
  final Map<int, int> _encoderKeys = {};

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    // While composing, keys belong to the input method (candidate
    // selection, commit). macOS never even shows them to the framework.
    if (_ime.composing.isNotEmpty) return KeyEventResult.ignored;
    final hid = event.physicalKey.usbHidUsage;

    if (event is KeyUpEvent) {
      final sent = _encoderKeys.remove(hid);
      if (sent == null) return KeyEventResult.ignored;
      _sender.key(
        hidUsage: sent,
        kind: KeyKind.up,
        mods: hardwareMods(),
        text: '',
        unshifted: unshiftedCodepoint(event.logicalKey),
      );
      return KeyEventResult.handled;
    }

    final mods = hardwareMods();
    _pane.renderer?.setCursorOn(true);
    final char = event.character ?? '';
    final (:route, hid: key) = routeKey(
      hid: hid,
      character: char,
      mods: mods,
      optionAsAlt: optionAsAlt,
      reportAllKeys: _pane.controller.reportAllKeys,
      keypadApplication: _pane.controller.keypadApplication,
      altScreen: _pane.controller.altScreen,
      readOnly: _pane.readOnly,
    );
    // The movement key that one of the keypad's is without Num Lock: the
    // logical key still says the digit.
    final keypad = key == hid ? null : key;
    final rest = _ghost.rest;
    if (rest != null &&
        event is KeyDownEvent &&
        mods & (Mods.shift | Mods.ctrl | Mods.alt | Mods.superKey) == 0 &&
        (event.logicalKey == LogicalKeyboardKey.arrowRight ||
            event.logicalKey == LogicalKeyboardKey.end ||
            keypad == Hid.arrowRight ||
            keypad == Hid.end)) {
      _ghost.take(rest);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        !_pane.readOnly &&
        AppShortcut.paste.matches(
          keypad == Hid.insert ? LogicalKeyboardKey.insert : event.logicalKey,
          mods,
        )) {
      unawaited(paste());
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        AppShortcut.copy.matches(event.logicalKey, mods)) {
      _pane.copy();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        AppShortcut.selectAll.matches(event.logicalKey, mods)) {
      _pane.session.selectAll();
      return KeyEventResult.handled;
    }
    // Tabs, search and the like: the window's.
    if (isAppShortcut(event, mods, split: _pane.inSplit?.call() ?? false)) {
      return KeyEventResult.ignored;
    }
    if (route == KeyRoute.history) {
      _scroll.page(key);
      return KeyEventResult.handled;
    }
    if (_pane.readOnly) return KeyEventResult.ignored;
    // With no connection, not yet or no longer, no program takes Tab: it
    // moves to the actions over the terminal, which have no other way in. A
    // shell of this machine reads what is typed while it starts.
    if (hid == Hid.tab &&
        (_pane.programGone ||
            _pane.controller.phase == Phase.closed ||
            (_pane.controller.phase == Phase.connecting &&
                !_pane.controller.isLocal)) &&
        mods & (Mods.ctrl | Mods.alt | Mods.superKey) == 0 &&
        _pane.targets.length == 1) {
      return KeyEventResult.ignored;
    }

    // Text comes back from the input method.
    if (route == KeyRoute.text) return KeyEventResult.ignored;

    _sender.key(
      hidUsage: key,
      kind: event is KeyRepeatEvent ? KeyKind.repeat : KeyKind.down,
      mods: mods,
      text: char,
      unshifted: unshiftedCodepoint(event.logicalKey),
    );
    _encoderKeys[hid] = key;
    return KeyEventResult.handled;
  }

  @override
  void barKey(int hid, int mods) {
    if (_pane.readOnly) return;
    _pane.renderer?.setCursorOn(true);
    _sender.press(hid, mods: mods);
  }

  @override
  void barText(String text) {
    if (_pane.readOnly) return;
    _ime.clear();
    final typed = stickyMods.value != 0 ? _sender.withSticky(text) : text;
    if (typed.isEmpty) return;
    _scroll.stop();
    _sender.text(typed);
  }

  @override
  Future<void> barPaste() => paste();

  @override
  void barKeyboard({required bool show}) {
    if (show) {
      if (!_pane.focus.hasFocus) _pane.focus.requestFocus();
      _ime.open();
    } else {
      _ime.close();
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    }
  }
}
