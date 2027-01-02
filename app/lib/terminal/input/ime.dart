// The system's input method: what it holds for the terminal, what of it is
// typed, and where its window goes.

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../core/keys.dart';
import '../../core/platform.dart';
import '../../ui/tokens.dart';
import '../key_bar.dart';
import 'pane_terminal.dart';
import 'sender.dart';
import 'touch.dart';

class PaneIme with TextInputClient {
  PaneIme(this._pane, this._sender, this._scroll, {required this._grid});

  final PaneTerminal _pane;
  final KeySender _sender;
  final HistoryScroll _scroll;

  /// Where the cells are, for its window.
  final GlobalKey _grid;

  // Input method state. The engine is asked to hold just a placeholder, so
  // that there is always something to delete: a shorter value means
  // Backspace, extra text is input (see [updateEditingValue]).
  //
  // It takes the engine a while to put the placeholder back, and the edits
  // made until then come on top of what was already sent. The two
  // placeholders take turns, so each edit says by its first character
  // whether it was made before or after.
  //
  // Korean stays there while it is being typed on iOS, whose keyboard makes
  // its syllables out of it (see [_midSyllable]).
  static const _placeholders = ['  ', '\u00a0\u00a0'];
  static TextEditingValue _idle(String placeholder) => TextEditingValue(
    text: placeholder,
    selection: TextSelection.collapsed(offset: placeholder.length),
  );
  TextInputConnection? _input;
  TextEditingValue _value = _idle(_placeholders.first);
  String _composing = '';

  /// What is being composed, which the pane draws at the cursor.
  String get composing => _composing;

  /// The engine's text that is already dealt with: the next edit is what
  /// changes from here.
  String _held = _placeholders.first;

  /// What the engine was asked to hold and is not known to hold yet.
  TextEditingValue? _clearing;

  /// What a deletion left, not dealt with yet: the keyboard may be about to
  /// write in its place (see [_settle]).
  String? _left;
  Timer? _settling;

  static final _hangul = RegExp(r'\p{Script=Hangul}$', unicode: true);

  void open() {
    if (_input?.attached ?? false) {
      clear();
      _input!.show();
      return;
    }
    _input = TextInput.attach(this, _inputConfiguration());
    _value = _idle(_placeholders.first);
    _held = _value.text;
    _left = null;
    _clearing = null;
    _input!
      ..setEditingState(_value)
      ..show();
    updateRects();
  }

  TextInputConfiguration _inputConfiguration() => TextInputConfiguration(
    viewId: View.of(_pane.context).viewId,
    // Android's keyboards compose whole words before handing them
    // over, which a shell needs at once (Tab, a single key for less):
    // as a visible password nothing composes, as Termux does. CJK
    // input methods then type Latin; docs/plan/movil.md.
    inputType: Platform.isAndroid
        ? TextInputType.visiblePassword
        : TextInputType.multiline,
    // Not `newline`: with it iOS and macOS say that Return was pressed
    // and insert the line break too, two Enters for the program. With
    // this one, [performAction] is all there is.
    inputAction: TextInputAction.done,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    // iOS: a light keyboard under a light terminal.
    keyboardAppearance: ThemeData.estimateBrightnessForColor(
      _pane.renderer?.palette.background ??
          _pane.context.ow.terminal.background,
    ),
  );

  @override
  TextEditingValue? get currentTextEditingValue => _value;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    _value = value;
    final text = value.text;
    final clearing = _clearing;
    if (clearing != null && text.startsWith(clearing.text[0])) {
      _cleared(clearing);
    }
    final composing = value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      _composing = composing.textInside(text);
      _pane.rebuild();
      SchedulerBinding.instance.addPostFrameCallback((_) => updateRects());
      return;
    }
    _dropComposing();
    if (_midSyllable(_held) && _held.startsWith(text)) {
      _left = text;
      _settling ??= Timer(Duration.zero, _settle);
      return;
    }
    _take(text);
  }

  /// The Korean keyboard makes several edits for a key, one right after the
  /// other: it deletes the last two characters, inserts the first of them
  /// again and then the new syllable. So a deletion waits for the rest of
  /// its turn: on its own it would delete more than the key does, even what
  /// the keyboard did not write.
  void _settle() {
    _settling?.cancel();
    _settling = null;
    final left = _left;
    if (left != null && _pane.mounted && !_pane.controller.isDisposed) {
      _take(left);
    }
  }

  /// Sends what changes from what the engine held to [text].
  void _take(String text) {
    _left = null;
    if (text == _held) return;
    // Common prefix with what it held: what is missing was deleted, what
    // follows was typed. By code points, as a shell deletes.
    final held = _held.runes.toList();
    final now = text.runes.toList();
    var common = 0;
    while (common < held.length &&
        common < now.length &&
        held[common] == now[common]) {
      common++;
    }
    _held = text;
    _scroll.stop();
    for (var i = common; i < held.length; i++) {
      _sender.press(Hid.backspace, typed: true);
    }
    var typed = String.fromCharCodes(now, common);
    // Ctrl or Alt held on the phone's key bar: the first character goes
    // with them, as a key.
    if (typed.isNotEmpty && stickyMods.value != 0) {
      typed = _sender.withSticky(typed);
    }
    if (typed.isNotEmpty) {
      _sender.text(typed);
    }
    if (_clearing != null || !_midSyllable(text)) clear();
  }

  /// The keyboard may still write over the end of [text]. The Korean one of
  /// iOS marks nothing as being composed: it looks for the last letter in
  /// the text field, and types the next one alone if it is not there.
  ///
  /// Anything else ends it, and so does whatever reaches the program by
  /// another way. Only Korean: with words in the field iOS also makes its
  /// text replacements (`omw` and a space), autocorrection off or not.
  static bool _midSyllable(String text) =>
      Device.keyboardRewrites && _hangul.hasMatch(text);

  /// Asks the engine to go back to a placeholder. One at a time: the one on
  /// its way takes with it whatever is typed before it gets there.
  void clear() {
    _settle();
    if (_clearing case final clearing?) {
      _value = clearing;
      return;
    }
    // Nothing to take away, or something the input method has not finished.
    if (_placeholders.contains(_held) || _composing.isNotEmpty) return;
    final next = _idle(_placeholders.lastWhere((p) => !_held.startsWith(p[0])));
    _value = next;
    if (!(_input?.attached ?? false)) {
      _held = next.text;
      return;
    }
    _clearing = next;
    unawaited(_putBack(next));
  }

  Future<void> _putBack(TextEditingValue next) async {
    try {
      // What `TextInputConnection.setEditingState` does, but it does not
      // say when it is done.
      await SystemChannels.textInput.invokeMethod<void>(
        'TextInput.setEditingState',
        next.toJSON(),
      );
      _cleared(next);
    } on PlatformException {
      // Not done: the next edit asks again.
      if (identical(_clearing, next)) _clearing = null;
    }
  }

  /// The engine holds the placeholder [clearing]: its answer says so, or an
  /// edit made on it, which can come before the answer.
  void _cleared(TextEditingValue clearing) {
    if (!identical(_clearing, clearing)) return;
    _settle();
    _held = clearing.text;
    _clearing = null;
  }

  @override
  void performAction(TextInputAction action) {
    switch (action) {
      case TextInputAction.newline:
      case TextInputAction.done:
      case TextInputAction.go:
      case TextInputAction.send:
      case TextInputAction.search:
        _sender.press(Hid.enter);
      default:
        break;
    }
  }

  /// macOS editing commands for keys the framework let through.
  @override
  void performSelector(String selectorName) {
    const keys = {
      'deleteBackward:': Hid.backspace,
      'insertNewline:': Hid.enter,
      'insertTab:': Hid.tab,
      'cancelOperation:': Hid.escape,
      'moveLeft:': Hid.arrowLeft,
      'moveRight:': Hid.arrowRight,
      'moveUp:': Hid.arrowUp,
      'moveDown:': Hid.arrowDown,
    };
    final hid = keys[selectorName];
    if (hid != null) _sender.press(hid);
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void connectionClosed() {
    _input = null;
    _dropComposing();
  }

  /// Where the IME puts its candidate window: at the cursor.
  void updateRects() {
    final input = _input;
    final r = _pane.renderer;
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (input == null ||
        !input.attached ||
        r == null ||
        box == null ||
        !box.hasSize) {
      return;
    }
    final m = r.metrics;
    final c = r.cursor;
    final caret = Rect.fromLTWH(
      (c?.col ?? 0) * m.width,
      (c?.row ?? 0) * m.height,
      m.width,
      m.height,
    );
    input
      ..setEditableSizeAndTransform(box.size, box.getTransformTo(null))
      ..updateStyle(
        TextInputStyle(
          fontFamily: m.fontFamily,
          fontSize: m.fontSize,
          fontWeight: FontWeight.normal,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
        ),
      )
      ..setCaretRect(caret)
      ..setComposingRect(
        Rect.fromLTWH(
          caret.left,
          caret.top,
          math.max(1, _composing.runes.length * 2) * m.width,
          m.height,
        ),
      );
  }

  /// Another font, theme or density: the keyboard as dark as it.
  void updateLook() {
    if (_input?.attached ?? false) {
      _input!.updateConfig(_inputConfiguration());
    }
  }

  void close() {
    _input?.close();
    _input = null;
  }

  /// The terminal has the keyboard no more: what was being composed goes.
  void leave() {
    close();
    _dropComposing();
  }

  void _dropComposing() {
    if (_composing.isEmpty) return;
    _composing = '';
    _pane.rebuild();
  }

  void dispose() {
    _input?.close();
    _settling?.cancel();
  }
}
