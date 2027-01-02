// What the objects that read a pane's input share: the terminal it shows
// now, which may be another one later, and what they ask of the pane.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keys.dart';
import '../../history/line_tracker.dart';
import '../../src/rust/api/session.dart';
import '../controller.dart';
import '../renderer.dart';

/// The terminal that a pane shows now. The pane keeps it up to date; the
/// rest of its input reads it each time, for it changes under them.
class PaneTerminal {
  PaneTerminal({
    required this.ref,
    required this.focus,
    required this.controller,
    required this.rebuild,
    required this.wake,
    this.readOnly = false,
    this.mirrors,
    this.inSplit,
  });

  final WidgetRef ref;
  final FocusNode focus;

  /// Builds the pane again: something that it draws changed.
  final VoidCallback rebuild;

  /// Asks for frames: there is something to draw.
  final VoidCallback wake;

  TerminalController controller;

  /// As the pane's own, of the same names.
  bool readOnly;
  List<TerminalController> Function()? mirrors;
  bool Function()? inSplit;

  TerminalRenderer? renderer;
  int cols = 0;
  int rows = 0;

  /// A selection drag is under way (the press did not go to the program).
  bool selecting = false;

  BuildContext get context => ref.context;
  bool get mounted => context.mounted;
  TerminalSession get session => controller.session;

  /// Nobody takes what is typed or clicked: a recording, or a connection
  /// that was lost and is not back.
  bool get programGone => readOnly || controller.phase == Phase.reconnecting;

  /// The program follows the mouse: never when it is not there. The mouse
  /// selects then.
  bool get programMouse => !programGone && controller.mouseTracking;

  /// The wheel moves the history here: it is not the program's.
  bool get wheelIsHistory =>
      programGone || !(controller.mouseTracking || controller.altScreen);

  /// This session and, while broadcasting, the others that receive.
  List<TerminalController> get targets => [
    controller,
    for (final c in mirrors?.call() ?? const <TerminalController>[])
      if (!c.isDisposed) c,
  ];

  /// The screen as the command line tracker reads it.
  LineScreen get screen => SessionScreen(session);

  /// Copies the selection; false if there is none.
  bool copy() {
    final text = session.selectionText();
    if (text == null || text.isEmpty) return false;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    return true;
  }

  /// Tells the program what the mouse does.
  void mouse(PointerAction action, PointerButton button, Offset at) {
    session.pointer(
      action: action,
      button: button,
      mods: hardwareMods(),
      x: at.dx,
      y: at.dy,
    );
  }
}

/// What the command line tracker reads from a session's screen.
class SessionScreen implements LineScreen {
  SessionScreen(this.session);

  final TerminalSession session;

  @override
  int? get cursorRow => session.cursorCell()?.row;

  @override
  ({String text, String after})? typedFrom(int row) {
    final t = session.typedSince(start: CellPos(row: row, col: 0));
    return t == null ? null : (text: t.text, after: t.after);
  }
}
