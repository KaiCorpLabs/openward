// The window's shortcuts, once: what the window binds, what a terminal lets
// through to it, and how menus, tooltips and the sheet name them.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../terminal/keys.dart';

const _held = Mods.shift | Mods.ctrl | Mods.alt | Mods.superKey;

/// How much of its split's room, from 0 to 1, a pane gains or loses each
/// time it is made larger or smaller.
const double paneStep = 0.05;

/// A key and exactly the modifiers held with it. With Ctrl and Alt, the
/// left Alt: Windows says AltGr, which types, as Ctrl and the right one.
class Chord extends SingleActivator {
  const Chord(
    super.trigger, {
    super.control,
    super.shift,
    super.alt,
    super.meta,
    this.shown = true,
  });

  /// ⌘ and the key.
  const Chord.mac(super.trigger, {super.shift, super.alt, this.shown = true})
    : super(meta: true);

  /// Ctrl+Shift and the key: Ctrl alone is the terminal's.
  const Chord.pc(super.trigger, {super.alt, this.shown = true})
    : super(control: true, shift: true);

  /// Named to the user. The others do the same where a layout has the key
  /// in another place.
  final bool shown;

  int get _mods =>
      (shift ? Mods.shift : 0) |
      (control ? Mods.ctrl : 0) |
      (alt ? Mods.alt : 0) |
      (meta ? Mods.superKey : 0);

  /// [mods] as [hardwareMods] gives them.
  bool matches(LogicalKeyboardKey key, int mods) =>
      key == trigger &&
      mods & _held == _mods &&
      !(control && alt && mods & Mods.altRight != 0);

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      event is! KeyUpEvent && matches(event.logicalKey, hardwareMods());

  /// As a Mac's keyboard or a PC's names it. [key] in place of its own, for
  /// several keys with the same modifiers (`←↑↓→`).
  String label(AppLocalizations l, {required bool mac, String? key}) {
    final name = key ?? _names[trigger] ?? trigger.keyLabel;
    if (mac) {
      return '${meta ? '⌘' : ''}${control ? '⌃' : ''}'
          '${alt ? '⌥' : ''}${shift ? '⇧' : ''}$name';
    }
    final first = control && shift
        ? l.ctrlShiftPrefix
        : control
        ? 'Ctrl+'
        : shift
        ? l.shiftPrefix
        : '';
    return '$first${alt ? 'Alt+' : ''}$name';
  }

  static final _names = {
    LogicalKeyboardKey.enter: '↩',
    LogicalKeyboardKey.arrowLeft: '←',
    LogicalKeyboardKey.arrowRight: '→',
    LogicalKeyboardKey.arrowUp: '↑',
    LogicalKeyboardKey.arrowDown: '↓',
  };
}

/// Everything the window does with a key, and the keys of each profile. The
/// first chord is the one menus show.
enum AppShortcut {
  palette(
    mac: [
      Chord.mac(LogicalKeyboardKey.keyK),
      Chord.mac(LogicalKeyboardKey.keyP),
      Chord.mac(LogicalKeyboardKey.keyP, shift: true, shown: false),
    ],
    pc: [Chord.pc(LogicalKeyboardKey.keyK), Chord.pc(LogicalKeyboardKey.keyP)],
  ),
  openLocal(
    mac: [Chord.mac(LogicalKeyboardKey.keyT)],
    pc: [Chord.pc(LogicalKeyboardKey.keyT)],
  ),
  newHost(
    mac: [Chord.mac(LogicalKeyboardKey.keyN)],
    pc: [Chord.pc(LogicalKeyboardKey.keyN)],
  ),
  hosts(
    mac: [Chord.mac(LogicalKeyboardKey.keyH, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyH)],
  ),
  logs(
    mac: [Chord.mac(LogicalKeyboardKey.keyR, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyR)],
  ),
  closeTab(
    mac: [Chord.mac(LogicalKeyboardKey.keyW)],
    pc: [Chord.pc(LogicalKeyboardKey.keyW)],
  ),

  /// Ctrl+Shift+T opens a local shell, so Alt joins it.
  reopenTab(
    mac: [Chord.mac(LogicalKeyboardKey.keyT, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyT, alt: true)],
  ),
  toggleSidebar(
    mac: [Chord.mac(LogicalKeyboardKey.keyB)],
    pc: [Chord.pc(LogicalKeyboardKey.keyL)],
  ),
  settings(
    mac: [Chord.mac(LogicalKeyboardKey.comma)],
    pc: [Chord(LogicalKeyboardKey.comma, control: true)],
    yields: true,
  ),

  /// Several Linux desktops lock their own screen with Ctrl+Alt+L, which
  /// then never gets here.
  lockVault(
    mac: [Chord.mac(LogicalKeyboardKey.keyL)],
    pc: [
      Chord.pc(LogicalKeyboardKey.keyL, alt: true),
      Chord(LogicalKeyboardKey.keyL, control: true, alt: true),
    ],
    everywhere: true,
  ),

  /// On a Mac also ⌘ and whatever types the slash (⌘⇧7 on a Spanish one).
  shortcuts(
    mac: [Chord.mac(LogicalKeyboardKey.slash)],
    pc: [
      Chord.pc(LogicalKeyboardKey.slash),
      Chord.pc(LogicalKeyboardKey.question, shown: false),
    ],
  ),
  nextTab(
    mac: [
      Chord(LogicalKeyboardKey.tab, control: true),
      Chord.mac(LogicalKeyboardKey.bracketRight, shift: true),
    ],
    pc: [Chord(LogicalKeyboardKey.tab, control: true)],
    yields: true,
  ),
  previousTab(
    mac: [
      Chord(LogicalKeyboardKey.tab, control: true, shift: true),
      Chord.mac(LogicalKeyboardKey.bracketLeft, shift: true),
    ],
    pc: [Chord.pc(LogicalKeyboardKey.tab)],
    yields: true,
  ),

  /// The first eight, in order: [AppActivator.tab] binds each.
  goToTab(
    mac: [
      Chord.mac(LogicalKeyboardKey.digit1),
      Chord.mac(LogicalKeyboardKey.digit2),
      Chord.mac(LogicalKeyboardKey.digit3),
      Chord.mac(LogicalKeyboardKey.digit4),
      Chord.mac(LogicalKeyboardKey.digit5),
      Chord.mac(LogicalKeyboardKey.digit6),
      Chord.mac(LogicalKeyboardKey.digit7),
      Chord.mac(LogicalKeyboardKey.digit8),
    ],
    pc: [
      Chord(LogicalKeyboardKey.digit1, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit2, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit3, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit4, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit5, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit6, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit7, control: true, alt: true),
      Chord(LogicalKeyboardKey.digit8, control: true, alt: true),
    ],
    yields: true,
  ),
  lastTab(
    mac: [Chord.mac(LogicalKeyboardKey.digit9)],
    pc: [Chord(LogicalKeyboardKey.digit9, control: true, alt: true)],
    yields: true,
  ),
  splitRight(
    mac: [Chord.mac(LogicalKeyboardKey.keyD)],
    pc: [Chord.pc(LogicalKeyboardKey.keyD)],
  ),
  splitDown(
    mac: [Chord.mac(LogicalKeyboardKey.keyD, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyE)],
  ),
  maximizePane(
    mac: [Chord.mac(LogicalKeyboardKey.enter, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.enter)],
    split: true,
  ),
  equalizePanes(
    mac: [
      Chord.mac(LogicalKeyboardKey.equal, alt: true),
      Chord.mac(LogicalKeyboardKey.add, alt: true, shown: false),
    ],
    split: true,
  ),
  growPane(
    mac: [Chord.mac(LogicalKeyboardKey.arrowRight, alt: true, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.arrowRight, alt: true)],
    split: true,
  ),
  shrinkPane(
    mac: [Chord.mac(LogicalKeyboardKey.arrowLeft, alt: true, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.arrowLeft, alt: true)],
    split: true,
  ),
  focusLeft(
    mac: [Chord.mac(LogicalKeyboardKey.arrowLeft, alt: true)],
    pc: [Chord.pc(LogicalKeyboardKey.arrowLeft)],
    split: true,
  ),
  focusRight(
    mac: [Chord.mac(LogicalKeyboardKey.arrowRight, alt: true)],
    pc: [Chord.pc(LogicalKeyboardKey.arrowRight)],
    split: true,
  ),
  focusUp(
    mac: [Chord.mac(LogicalKeyboardKey.arrowUp, alt: true)],
    pc: [Chord.pc(LogicalKeyboardKey.arrowUp)],
    split: true,
  ),
  focusDown(
    mac: [Chord.mac(LogicalKeyboardKey.arrowDown, alt: true)],
    pc: [Chord.pc(LogicalKeyboardKey.arrowDown)],
    split: true,
  ),
  broadcast(
    mac: [Chord.mac(LogicalKeyboardKey.keyB, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyB)],
  ),
  find(
    mac: [Chord.mac(LogicalKeyboardKey.keyF)],
    pc: [Chord.pc(LogicalKeyboardKey.keyF)],
  ),
  findOlder(
    mac: [Chord.mac(LogicalKeyboardKey.keyG)],
    pc: [Chord.pc(LogicalKeyboardKey.keyG)],
  ),
  findNewer(mac: [Chord.mac(LogicalKeyboardKey.keyG, shift: true)]),
  snippets(
    mac: [Chord.mac(LogicalKeyboardKey.keyS, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyS)],
  ),
  openSftp(
    mac: [Chord.mac(LogicalKeyboardKey.keyO, shift: true)],
    pc: [Chord.pc(LogicalKeyboardKey.keyO)],
  ),

  /// On many layouts + has a key of its own, and = is Shift and another.
  textBigger(
    mac: [
      Chord.mac(LogicalKeyboardKey.equal),
      Chord.mac(LogicalKeyboardKey.add),
      Chord.mac(LogicalKeyboardKey.equal, shift: true, shown: false),
      Chord.mac(LogicalKeyboardKey.add, shift: true, shown: false),
      Chord.mac(LogicalKeyboardKey.numpadAdd, shown: false),
    ],
    pc: [
      Chord(LogicalKeyboardKey.equal, control: true),
      Chord(LogicalKeyboardKey.add, control: true),
      Chord.pc(LogicalKeyboardKey.equal, shown: false),
      Chord.pc(LogicalKeyboardKey.add, shown: false),
      Chord(LogicalKeyboardKey.numpadAdd, control: true, shown: false),
    ],
    yields: true,
  ),
  textSmaller(
    mac: [
      Chord.mac(LogicalKeyboardKey.minus),
      Chord.mac(LogicalKeyboardKey.numpadSubtract, shown: false),
    ],
    pc: [
      Chord(LogicalKeyboardKey.minus, control: true),
      Chord(LogicalKeyboardKey.numpadSubtract, control: true, shown: false),
    ],
    yields: true,
  ),
  textReset(
    mac: [Chord.mac(LogicalKeyboardKey.digit0)],
    pc: [Chord(LogicalKeyboardKey.digit0, control: true)],
    yields: true,
  ),

  // The terminal's own: the window does nothing with these three.
  copy(
    mac: [Chord.mac(LogicalKeyboardKey.keyC)],
    pc: [Chord.pc(LogicalKeyboardKey.keyC)],
  ),
  paste(
    mac: [Chord.mac(LogicalKeyboardKey.keyV)],
    pc: [
      Chord.pc(LogicalKeyboardKey.keyV),
      Chord(LogicalKeyboardKey.insert, shift: true, shown: false),
    ],
  ),
  selectAll(mac: [Chord.mac(LogicalKeyboardKey.keyA)]);

  const AppShortcut({
    required this.mac,
    this.pc = const [],
    this.yields = false,
    this.split = false,
    this.everywhere = false,
  });

  final List<Chord> mac;
  final List<Chord> pc;

  /// Goes to the program when it comes first ([terminalKeysFirst]).
  final bool yields;

  /// Only for a tab with several panes: with one, the keys are free.
  final bool split;

  /// The keys of both profiles work in either.
  final bool everywhere;

  /// Those of the profile in use ([macShortcuts]).
  List<Chord> get chords => macShortcuts ? mac : pc;

  /// What the system's menu shows and binds; null if it has no keys. Nor if
  /// they go to the program first: that menu takes them before any terminal.
  SingleActivator? get menu =>
      yields && terminalKeysFirst && !macShortcuts ? null : chords.firstOrNull;

  bool matches(LogicalKeyboardKey key, int mods) =>
      chords.any((c) => c.matches(key, mods)) ||
      everywhere && (macShortcuts ? pc : mac).any((c) => c.matches(key, mods));

  /// Every chord to name, for the sheet. `apple` for a profile other than
  /// the one in use.
  List<String> labels(AppLocalizations l, {bool? apple}) {
    final isMac = apple ?? macShortcuts;
    final all = [
      for (final c in isMac ? mac : pc)
        if (c.shown) c.label(l, mac: isMac),
    ];
    return this == goToTab ? ['${all.first} … ${all.last}'] : all;
  }

  /// The keys as a menu or a tooltip names them, or '' if it has none.
  String label(AppLocalizations l, {bool? apple}) =>
      labels(l, apple: apple).firstOrNull ?? '';

  /// What goes to the tab `number`, from 1 to 8.
  static String tabLabel(AppLocalizations l, int number) =>
      goToTab.chords[number - 1].label(l, mac: macShortcuts);
}

/// Binds a shortcut with the keys of the profile in use. One for each thing
/// to do: `CallbackShortcuts` runs every binding that takes the key.
class AppActivator extends ShortcutActivator {
  const AppActivator(this.shortcut, {this.when})
    : assert(shortcut != AppShortcut.goToTab, 'use AppActivator.tab'),
      number = null;

  /// Goes to the tab [number], from 1 to 8.
  const AppActivator.tab(int this.number, {this.when})
    : assert(number >= 1 && number <= 8),
      shortcut = AppShortcut.goToTab;

  final AppShortcut shortcut;
  final int? number;

  /// Asked at each press: while it says no, the key goes on to others.
  final bool Function()? when;

  /// They change with the profile.
  @override
  Iterable<LogicalKeyboardKey>? get triggers => null;

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) {
    if (event is KeyUpEvent) return false;
    final mods = hardwareMods();
    final key = event.logicalKey;
    final bool taken;
    if (number case final n?) {
      taken =
          event is KeyDownEvent && shortcut.chords[n - 1].matches(key, mods);
    } else {
      taken = shortcut.matches(key, mods) || _slash(event, mods);
    }
    return taken && when?.call() != false;
  }

  /// ⌘ and the slash wherever the layout has it, with Shift or without.
  bool _slash(KeyEvent event, int mods) =>
      shortcut == AppShortcut.shortcuts &&
      macShortcuts &&
      event.character == '/' &&
      mods & _held & ~Mods.shift == Mods.superKey;

  @override
  String debugDescribeKeys() => number == null
      ? shortcut.name
      : shortcut.chords[number! - 1].debugDescribeKeys();
}

/// Keys the window keeps for itself, never sent to the program: its
/// shortcuts, but for those that yield when the program comes first
/// ([terminalKeysFirst]) and, unless the tab is [split], those of the panes.
/// Also ⌘ and anything with a Mac's, and Ctrl+Shift and any letter with a
/// PC's, as other terminals do.
bool isAppShortcut(KeyEvent event, int mods, {bool split = true}) {
  final key = event.logicalKey;
  if (macShortcuts && mods & Mods.superKey != 0) return true;
  for (final s in AppShortcut.values) {
    if (s.split && !split) continue;
    // The setting is only for a PC's.
    if (s.yields && terminalKeysFirst && !macShortcuts) continue;
    if (s.matches(key, mods)) return true;
  }
  if (macShortcuts) return false;
  final letter =
      key.keyId >= LogicalKeyboardKey.keyA.keyId &&
      key.keyId <= LogicalKeyboardKey.keyZ.keyId;
  return letter && mods & _held == Mods.ctrl | Mods.shift;
}

/// The keyboard is in a text field with something in it, which has uses of
/// its own for some shortcuts (Ctrl+Shift+← selects a word). Empty, as a new
/// pane's, it has none; and a terminal is not one.
bool typingInField() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>()
        ?.controller
        .text
        .isNotEmpty ??
    false;
