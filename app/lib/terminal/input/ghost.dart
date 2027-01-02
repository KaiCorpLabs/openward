// The rest of the command line, suggested after the cursor.

import 'package:flutter/foundation.dart';

import '../../core/settings.dart';
import '../../history/history.dart';
import '../../history/suggest.dart';
import '../../snippets/snippets.dart' show snippetsProvider;
import '../new_output.dart';
import '../send_target.dart';
import 'pane_terminal.dart';

class GhostText {
  GhostText(this._pane, this._output, {required this._clearInput});

  final PaneTerminal _pane;
  final OutputReader _output;
  final VoidCallback _clearInput;

  /// The rest of the command line shown dimmed, or null.
  String? get rest => _ghost;
  String? _ghost;

  /// Works out the suggestion for what the screen shows now: none in the
  /// alternate screen, where a secret is asked, with the history off,
  /// while broadcasting, or while the shell suggests on its own.
  void suggest() {
    final s = _pane.ref.read(settingsProvider);
    final line = _pane.controller.line;
    final typed = line.plainTyped;
    String? rest;
    if (s.autocomplete &&
        s.commandHistory &&
        !_pane.readOnly &&
        !_pane.controller.altScreen &&
        _pane.focus.hasFocus &&
        (_pane.mirrors?.call() ?? const []).isEmpty &&
        typed != null &&
        typed.isNotEmpty &&
        line.showsTyped(_pane.screen)) {
      final place = historyPlace(_pane.controller);
      rest = suggestFor(typed, [
        SuggestionSource(
          _pane.ref
              .read(historyProvider)
              .where(
                (e) => historyIsOwnHere(
                  e,
                  place,
                  historyBinding(_pane.controller),
                ),
              )
              .map((e) => e.command),
        ),
        SuggestionSource(
          _pane.ref
              .read(snippetsProvider)
              .where(
                (v) =>
                    !v.requiresReview &&
                    v.variables.asked.isEmpty &&
                    v.variables.builtins.isEmpty,
              )
              .map((v) => v.spec.script),
        ),
        const SuggestionSource(commonCommands, minTyped: 2),
      ]);
    }
    show(rest);
  }

  void show(String? rest) {
    final cursor = _pane.renderer?.cursor;
    if (rest == null || cursor == null) {
      _ghost = null;
      _pane.renderer?.setGhost(null);
      return;
    }
    _ghost = rest;
    _pane.renderer?.setGhost((row: cursor.row, col: cursor.col, text: rest));
  }

  /// → or End with a suggestion shown: it is typed.
  void take(String rest) {
    suggest();
    if (_ghost != rest || !TerminalSendTarget(_pane.controller).current) return;
    show(null);
    _clearInput();
    _output.typed();
    _pane.controller.line.text(rest, _pane.screen);
    _pane.session.text(text: rest);
  }
}
