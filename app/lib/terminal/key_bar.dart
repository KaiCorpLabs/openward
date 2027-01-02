import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/keys.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import 'controller.dart';

/// What the key bar types into: the pane showing the session in front
/// (`TerminalPaneState`), which sends as its own keyboard does, to the
/// panes broadcasting with it too.
abstract interface class KeyBarTarget {
  /// A key of the bar, with these [Mods] bits.
  void barKey(int hid, int mods);

  /// Text of the bar (`|`, `~`…), as if typed.
  void barText(String text);

  /// Pastes the clipboard, asking first when the terminal's rules say so.
  Future<void> barPaste();

  /// Shows or hides the system's keyboard.
  void barKeyboard({required bool show});
}

/// Ctrl and Alt of the bar: held for the next key, of the bar or of the
/// system's keyboard, then let go (one tap); or until tapped again (two).
class StickyMods extends ChangeNotifier {
  int _once = 0;
  int _locked = 0;

  int get value => _once | _locked;
  bool held(int mod) => value & mod != 0;
  bool locked(int mod) => _locked & mod != 0;

  /// One tap holds it for the next key; another, until tapped again; a
  /// third lets it go.
  void tap(int mod) {
    if (_locked & mod != 0) {
      _locked &= ~mod;
    } else if (_once & mod != 0) {
      _once &= ~mod;
      _locked |= mod;
    } else {
      _once |= mod;
    }
    notifyListeners();
  }

  /// What applies to this key; the one-tap ones are used up.
  int take() {
    final v = value;
    if (_once != 0) {
      _once = 0;
      notifyListeners();
    }
    return v;
  }
}

/// Shared by every pane: the bar is one, under the tab in front.
final stickyMods = StickyMods();

/// The keys a phone's keyboard lacks, over it (ARCHITECTURE §3.4): Esc,
/// Tab, Ctrl and Alt (sticky), the arrows, the symbols shells use most,
/// paging, paste and the keyboard itself. It scrolls sideways when the
/// screen is narrow, and its keys are as big as a finger needs.
class KeyBar extends StatelessWidget {
  const KeyBar({required this.controller, this.keyboard = false, super.key});

  final TerminalController controller;

  /// The system's keyboard is up: the last key closes it. Told from over
  /// the Scaffold, which keeps its height from what it holds.
  final bool keyboard;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    void key(int hid, int mods) => controller.keyBar?.barKey(hid, mods);
    void text(String s) => controller.keyBar?.barText(s);
    // A key of the keyboard: it takes Ctrl and Alt with it.
    _Key press(int hid, String semantics, {String? label, IconData? icon}) =>
        _Key(
          label: label,
          icon: icon,
          semantics: semantics,
          mods: stickyMods.take,
          onPress: (mods) => key(hid, mods),
          repeat: icon != null,
        );

    return Material(
      key: const ValueKey('keyBar'),
      color: c.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: SizedBox(
          // The keys, and a little air over and under them.
          height: OwSize.touch + 2 * OwSpace.s2,
          child: ListenableBuilder(
            listenable: stickyMods,
            builder: (context, _) => ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: OwSpace.s2),
              children: [
                press(Hid.escape, 'Escape', label: 'Esc'),
                press(Hid.tab, 'Tab', label: 'Tab'),
                _Key(
                  label: 'Ctrl',
                  semantics: l.keyBarCtrl,
                  held: stickyMods.held(Mods.ctrl),
                  locked: stickyMods.locked(Mods.ctrl),
                  onPress: (_) => stickyMods.tap(Mods.ctrl),
                ),
                _Key(
                  label: 'Alt',
                  semantics: l.keyBarAlt,
                  held: stickyMods.held(Mods.alt),
                  locked: stickyMods.locked(Mods.alt),
                  onPress: (_) => stickyMods.tap(Mods.alt),
                ),
                press(
                  Hid.arrowLeft,
                  l.keyBarLeft,
                  icon: Icons.keyboard_arrow_left,
                ),
                press(Hid.arrowUp, l.keyBarUp, icon: Icons.keyboard_arrow_up),
                press(
                  Hid.arrowDown,
                  l.keyBarDown,
                  icon: Icons.keyboard_arrow_down,
                ),
                press(
                  Hid.arrowRight,
                  l.keyBarRight,
                  icon: Icons.keyboard_arrow_right,
                ),
                for (final s in const ['|', '~', '/', '-', '_', r'$', '*', ':'])
                  _Key(label: s, semantics: s, onPress: (_) => text(s)),
                press(Hid.home, l.keyBarHome, label: l.keyBarHome),
                press(Hid.end, l.keyBarEnd, label: l.keyBarEnd),
                press(Hid.pageUp, l.keyBarPageUp, label: l.keyBarPageUp),
                press(Hid.pageDown, l.keyBarPageDown, label: l.keyBarPageDown),
                _Key(
                  icon: Icons.content_paste,
                  semantics: l.paste,
                  onPress: (_) => controller.keyBar?.barPaste(),
                ),
                _Key(
                  key: const ValueKey('keyBar.keyboard'),
                  icon: keyboard
                      ? Icons.keyboard_hide_outlined
                      : Icons.keyboard_outlined,
                  semantics: keyboard
                      ? l.keyBarHideKeyboard
                      : l.keyBarShowKeyboard,
                  onPress: (_) =>
                      controller.keyBar?.barKeyboard(show: !keyboard),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Key extends StatefulWidget {
  const _Key({
    required this.semantics,
    required this.onPress,
    this.mods,
    this.label,
    this.icon,
    this.held = false,
    this.locked = false,
    this.repeat = false,
    super.key,
  });

  final String? label;
  final IconData? icon;
  final String semantics;

  /// Pressed, with the [Mods] that [mods] gave it.
  final void Function(int mods) onPress;

  /// Ctrl and Alt for this press, asked for once: held down, the key goes
  /// on with the same.
  final int Function()? mods;
  final bool held;
  final bool locked;

  /// Held down, it goes on, as an arrow key does.
  final bool repeat;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  static const _repeatAfter = Duration(milliseconds: 350);
  static const _repeatEvery = Duration(milliseconds: 60);

  Timer? _repeating;

  void _press() {
    unawaited(HapticFeedback.selectionClick());
    final mods = widget.mods?.call() ?? 0;
    widget.onPress(mods);
    if (!widget.repeat) return;
    _repeating?.cancel();
    _repeating = Timer(_repeatAfter, () {
      _again(mods);
      _repeating = Timer.periodic(_repeatEvery, (_) => _again(mods));
    });
  }

  void _again(int mods) {
    // A call or the app switcher can take the finger without a word.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return _stop();
    widget.onPress(mods);
  }

  void _stop() {
    _repeating?.cancel();
    _repeating = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final on = widget.held;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s1,
        vertical: OwSpace.s2,
      ),
      child: Semantics(
        button: true,
        selected: on,
        label: widget.semantics,
        child: Material(
          color: on ? c.primary : c.raised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ow.shape.radius),
            side: on ? BorderSide.none : BorderSide(color: c.control),
          ),
          // An arrow goes as the finger lands, not as it leaves. Through
          // the tap's gesture and not the bare pointer: it waits a moment
          // while the finger may be scrolling the bar, and scrolling, or
          // the system taking the touch away, cancels it.
          child: InkWell(
            borderRadius: BorderRadius.circular(ow.shape.radius),
            onTap: widget.repeat ? _stop : _press,
            onTapDown: widget.repeat ? (_) => _press() : null,
            onTapCancel: widget.repeat ? _stop : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: OwSize.touch),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
                child: Center(
                  child: ExcludeSemantics(
                    child: widget.icon != null
                        ? Icon(
                            widget.icon,
                            size: 20,
                            color: on ? c.onPrimary : c.text,
                          )
                        : Text(
                            widget.label!,
                            style: TextStyle(
                              fontFamily: ow.fonts.mono,
                              fontSize: OwText.title,
                              fontWeight: widget.locked
                                  ? FontWeight.w700
                                  : OwWeight.medium,
                              decoration: widget.locked
                                  ? TextDecoration.underline
                                  : null,
                              color: on ? c.onPrimary : c.text,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
