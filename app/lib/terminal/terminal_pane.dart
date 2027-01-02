// The interactive terminal: frames from the core painted once per refresh,
// and keyboard, input method, paste and mouse sent to it. Grown from the
// S1.5 bench (spikes/s1-terminal/render_harness/lib/shell/shell_page.dart).

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/keys.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../core/vault_state.dart' show securityProvider, vaultVisible;
import '../core/visible_text.dart';
import '../history/history.dart';
import '../history/line_tracker.dart';
import '../history/suggest.dart';
import '../l10n/l10n.dart';
import '../snippets/palette.dart' show showSnippetPalette;
import '../snippets/snippets.dart' show snippetsProvider;
import '../src/rust/api/session.dart';
import '../tabs/connection_motion.dart' show comebackWords, moshFallbackWords;
import '../ui/announce.dart' show announce;
import '../ui/themes.dart' show hostTerminal;
import '../ui/tokens.dart';
import '../window/shortcut_table.dart';
import 'controller.dart';
import 'fling.dart';
import 'highlight.dart';
import 'key_bar.dart';
import 'key_route.dart';
import 'links.dart';
import 'new_output.dart';
import 'paste.dart';
import 'pixel_snap.dart';
import 'renderer.dart';
import 'send_target.dart';

class TerminalPane extends ConsumerStatefulWidget {
  const TerminalPane({
    super.key,
    required this.controller,
    this.autofocus = true,
    this.mirrors,
    this.paneMenu,
    this.inSplit,
    this.readOnly = false,
  });

  final TerminalController controller;
  final bool autofocus;

  /// A recording played back: it is drawn, selected, searched and copied,
  /// never typed into, and keeps its own size.
  final bool readOnly;

  /// What the right-click menu adds for the pane it is in: splitting,
  /// closing, and that things can be dropped on it.
  final List<PopupMenuEntry<VoidCallback>> Function(BuildContext)? paneMenu;

  /// Other sessions that get what is typed here (broadcast), asked for at
  /// each key: panes join and leave while it is on.
  final List<TerminalController> Function()? mirrors;

  /// It shares its tab with other panes, asked for at each key: only then
  /// are the shortcuts to move between them the window's. Null, it is alone.
  final bool Function()? inSplit;

  @override
  ConsumerState<TerminalPane> createState() => TerminalPaneState();
}

class TerminalPaneState extends ConsumerState<TerminalPane>
    with TickerProviderStateMixin, TextInputClient
    implements KeyBarTarget {
  late final Ticker _ticker = createTicker(_onTick);
  final FocusNode focusNode = FocusNode(debugLabel: 'terminal');
  final GlobalKey _gridKey = GlobalKey();

  TerminalController get _c => widget.controller;
  TerminalSession get _session => widget.controller.session;

  /// Nobody takes what is typed or clicked: a recording, or a connection
  /// that was lost and is not back.
  bool get _programGone => widget.readOnly || _c.phase == Phase.reconnecting;

  /// The program follows the mouse: never when it is not there. The mouse
  /// selects then.
  bool get _programMouse => !_programGone && _c.mouseTracking;
  TerminalRenderer? _renderer;

  int _cols = 0;
  int _rows = 0;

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

  /// Keys whose press went to the encoder, so their release does too, and
  /// as which one: the keypad's are others without Num Lock.
  final Map<int, int> _encoderKeys = {};

  int _buttons = 0;
  double _scrollPixels = 0;

  /// A selection drag is under way (the press did not go to the program).
  bool _selecting = false;

  OptionAltChoice _optionAsAlt = OptionAltChoice.off;

  /// Blinks the cursor; only there while it does ([_syncBlink]).
  Timer? _blink;
  bool _stillMotion = false;

  /// Scrolls the history while a selection is dragged past an edge.
  Timer? _autoScroll;
  Offset _dragAt = Offset.zero;

  /// Where the mouse is while it is over the terminal: the link under it
  /// also comes and goes with the key, and with what the screen shows.
  Offset? _mouseAt;

  /// The key let go in another app (⌘ and Tab) is not told to this one:
  /// until something else is, the link does not count on it.
  late final AppLifecycleListener _away;
  bool _keyUnknown = false;

  /// The link under the pointer while ⌘ (Ctrl elsewhere) is held.
  LinkView? _link;
  String? get _linkUrl => _link?.url;

  @override
  void initState() {
    super.initState();
    focusNode.addListener(_onFocusChange);
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    _away = AppLifecycleListener(
      onInactive: () {
        _keyUnknown = true;
        if (mounted) _updateLink();
      },
      onHide: _syncBlink,
      onShow: _syncBlink,
    );
    _attachPane();
    // Its language for the line that marks a new shell after a cut.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = context.l10n;
      _c.comebackLine = (at, away) => comebackWords(l, at, away);
      _c.moshFallbackLine = (why) => moshFallbackWords(l, why);
    });
    final settings = ref.read(settingsProvider);
    _optionAsAlt = settings.optionAsAlt;
    _session.setOptionAsAlt(which: _optionAlt(_optionAsAlt));
    _applyCursor(settings);
    if (widget.autofocus) _focusSoon();
  }

  /// Blinks the cursor while the program (or the setting) asks for it, the
  /// keyboard is here (not with the vault locked), motion is not reduced and
  /// the app is in sight. Otherwise it stays on.
  void _syncBlink() {
    final hidden = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden || AppLifecycleState.paused => true,
      _ => false,
    };
    if (_c.cursorBlinks && focusNode.hasFocus && !_stillMotion && !hidden) {
      _blink ??= Timer.periodic(const Duration(milliseconds: 530), (_) {
        final r = _renderer;
        r?.setCursorOn(!r.cursorOn);
      });
      return;
    }
    _blink?.cancel();
    _blink = null;
    if (!_c.isDisposed) _renderer?.setCursorOn(true);
  }

  void _attachPane() {
    _c.wakePane = _wake;
    _c.visible = true;
    _c.focusTerminal = _focusSoon;
    _c.keyBar = widget.readOnly ? null : this;
    _sentSeen = _c.sentFromOutside;
    _wake();
  }

  void _detachPane(TerminalController controller) {
    _resize?.cancel();
    _resize = null;
    // A split or move can mount the replacement before disposing this pane.
    if (controller.wakePane != _wake) return;
    controller.wakePane = null;
    controller.visible = false;
    controller.focusTerminal = null;
    controller.keyBar = null;
  }

  void _applyCursor(Settings s) {
    _session.setCursor(
      style: switch (s.cursor) {
        CursorChoice.block => CursorStyle.block,
        CursorChoice.bar => CursorStyle.bar,
        CursorChoice.underline => CursorStyle.underline,
      },
      blink: s.cursorBlink,
    );
  }

  /// Takes the keyboard after this frame, even from another field (the
  /// search box a host was opened from). A question over the terminal has it
  /// instead, and a dialog in front keeps it until it closes: a connection
  /// may come back under one, whose Enter is not for the shell.
  void _focusSoon() {
    FocusManager.instance.removeListener(_focusUncovered);
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
          FocusManager.instance
            ..removeListener(_focusUncovered)
            ..addListener(_focusUncovered);
        } else if (_c.prompts.isNotEmpty && _c.focusPrompt != null) {
          _c.focusPrompt!();
        } else {
          focusNode.requestFocus();
        }
      })
      ..ensureVisualUpdate();
  }

  /// The keyboard moved while something was in front: maybe that closed. By
  /// then it may be for another pane.
  void _focusUncovered() {
    FocusManager.instance.removeListener(_focusUncovered);
    if (mounted && widget.autofocus) _focusSoon();
  }

  /// The renderer for the current pixel density, font, theme and the
  /// accessibility settings.
  TerminalRenderer _look() {
    final settings = ref.watch(settingsProvider);
    final ow = context.ow;
    _c.setHighlighter(
      highlighterFor(on: settings.highlight, rules: settings.highlightRules),
    );
    // A host with colors of its own (or its groups'), whatever the theme.
    final hostId = _c.hostId;
    final own = hostId == null
        ? ''
        : ref.watch(
            libraryProvider.select((l) => l.host(hostId)?.terminalScheme ?? ''),
          );
    _c.baseFontSize = settings.fontSize;
    final colors = _renderer?.palette;
    final r = _c.renderer(
      MediaQuery.devicePixelRatioOf(context),
      fontSize: _c.fontSize,
      palette: hostTerminal(own, settings) ?? ow.terminal,
      fontFamily: ow.fonts.terminal,
      lineHeight: settings.lineHeight,
      minimumContrast: settings.minimumContrast ? ow.minimumContrast : 1,
    );
    // Another font, theme or density: the whole screen to draw again, and
    // the phone's keyboard as dark as it.
    // Whether it has the keyboard, told after the frame: the renderer may
    // be another pane's still (a terminal moved), and telling it now would
    // rebuild that one mid-build.
    if (!identical(r, _renderer) || !identical(r.palette, colors)) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _c.isDisposed || !identical(r, _c.currentRenderer)) {
          return;
        }
        r.setFocused(focusNode.hasFocus);
        if (_input?.attached ?? false) {
          _input!.updateConfig(_inputConfiguration());
        }
        _wake();
      });
    }
    return _renderer = r;
  }

  @override
  void didUpdateWidget(TerminalPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.autofocus && !oldWidget.autofocus) _focusSoon();
    if (oldWidget.controller != widget.controller) {
      _detachPane(oldWidget.controller);
      _output.forget();
      _stopFling();
      _setGhost(null);
      _clearInput();
      _attachPane();
      _applyCursor(ref.read(settingsProvider));
      _cols = _rows = 0;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    FocusManager.instance.removeListener(_focusUncovered);
    _away.dispose();
    _ticker.dispose();
    _flingTicker?.dispose();
    _detachPane(_c);
    _output.forget();
    _blink?.cancel();
    _autoScroll?.cancel();
    _input?.close();
    _settling?.cancel();
    focusNode.dispose();
    _touchHold?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------- frames

  /// Frames in a row with nothing new.
  int _idleTicks = 0;

  /// It asks for frames: something changed and is being drawn.
  @visibleForTesting
  bool get polling => _ticker.isActive;

  /// It wakes up to blink the cursor.
  @visibleForTesting
  bool get blinking => _blink?.isActive ?? false;

  /// There is something to draw: frames until the core has nothing new.
  void _wake() {
    if (!mounted) return;
    _idleTicks = 0;
    if (!_ticker.isActive) _ticker.start();
  }

  void _onTick(Duration _) {
    final before = _renderer?.cursor;
    if (!_c.poll()) {
      // An idle terminal asks for no frames until the core says otherwise.
      if (++_idleTicks >= 2) _ticker.stop();
      return;
    }
    _idleTicks = 0;
    _syncBlink();
    final after = _renderer?.cursor;
    if (before?.row != after?.row || before?.col != after?.col) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _updateImeRects());
    }
    if (_linkModifier && !_selecting) _updateLink();
    _suggest();
    _hearOutput();
  }

  // ------------------------------------------------------------ new output

  late final OutputReader _output = OutputReader(_sayOutput);

  /// It has text of the session to compare with, or waits to say it.
  @visibleForTesting
  bool get followsOutput => _output.holds;

  /// The controller's [TerminalController.sentFromOutside], as last looked at.
  int _sentSeen = 0;

  /// Somebody hears what comes out. On Linux the system does not tell whether
  /// there is a screen reader: it is taken for granted. On Android each
  /// announcement cuts short what TalkBack is saying: there, row by row.
  bool get _outputHeard =>
      !widget.readOnly &&
      WidgetsBinding.instance.semanticsEnabled &&
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .supportsAnnounce &&
      ref.read(settingsProvider).announceOutput &&
      vaultVisible(ref.read(securityProvider));

  /// Follows the live screen: not the history, which one reads at one's own
  /// pace, nor a program that draws the whole of it.
  void _hearOutput() {
    final r = _renderer;
    final sent = _c.sentFromOutside != _sentSeen;
    _sentSeen = _c.sentFromOutside;
    if (r == null || !_outputHeard || _c.altScreen || r.displayOffset != 0) {
      _output.forget();
    } else {
      // A snippet or a command of the history is not news either.
      if (sent) _output.typed();
      _output.look(r);
    }
  }

  /// Only for the terminal with the keyboard, and never from under what
  /// covers it (whose tickers are off).
  void _sayOutput(List<String> rows) {
    if (!mounted ||
        _c.isDisposed ||
        !_outputHeard ||
        !focusNode.hasFocus ||
        _ticker.muted) {
      return;
    }
    announce(context, outputWords(context.l10n, rows));
  }

  // ------------------------------------------------------------ suggestions

  /// The rest of the command line shown dimmed, or null.
  String? _ghost;

  /// Works out the suggestion for what the screen shows now: none in the
  /// alternate screen, where a secret is asked, with the history off,
  /// while broadcasting, or while the shell suggests on its own.
  void _suggest() {
    final s = ref.read(settingsProvider);
    final line = _c.line;
    final typed = line.plainTyped;
    String? rest;
    if (s.autocomplete &&
        s.commandHistory &&
        !widget.readOnly &&
        !_c.altScreen &&
        focusNode.hasFocus &&
        (widget.mirrors?.call() ?? const []).isEmpty &&
        typed != null &&
        typed.isNotEmpty &&
        line.showsTyped(_screen)) {
      final place = historyPlace(_c);
      rest = suggestFor(typed, [
        SuggestionSource(
          ref
              .read(historyProvider)
              .where((e) => historyIsOwnHere(e, place, historyBinding(_c)))
              .map((e) => e.command),
        ),
        SuggestionSource(
          ref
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
    _setGhost(rest);
  }

  void _setGhost(String? rest) {
    final cursor = _renderer?.cursor;
    if (rest == null || cursor == null) {
      _ghost = null;
      _renderer?.setGhost(null);
      return;
    }
    _ghost = rest;
    _renderer?.setGhost((row: cursor.row, col: cursor.col, text: rest));
  }

  /// → or End with a suggestion shown: it is typed.
  void _takeGhost(String rest) {
    _suggest();
    if (_ghost != rest || !TerminalSendTarget(_c).current) return;
    _setGhost(null);
    _clearInput();
    _output.typed();
    _c.line.text(rest, _screen);
    _session.text(text: rest);
  }

  /// Coalesce a drag's reflows, but keep sending the latest size while
  /// the drag is in progress so interactive programs can keep up.
  Timer? _resize;

  void _layout(BoxConstraints c, TerminalRenderer r) {
    final m = r.metrics;
    final cols = math.max(10, (c.maxWidth / m.width).floor());
    // On a phone never more lines than fit: over its keyboard, the last
    // one, where one types, would be out of sight.
    final rows = math.max(touchFirst ? 2 : 4, (c.maxHeight / m.height).floor());
    if (cols == _cols && rows == _rows) return;
    final first = _cols == 0;
    _cols = cols;
    _rows = rows;
    final controller = _c;
    bool ownsPane() =>
        mounted && !controller.isDisposed && controller.wakePane == _wake;
    void apply() {
      _resize = null;
      if (!ownsPane() || widget.readOnly) return;
      controller.session.resize(cols: _cols, rows: _rows);
      _updateImeRects();
    }

    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!ownsPane()) return;
      controller.grid.value = (_cols, _rows);
      if (first) {
        apply();
      } else {
        _resize ??= Timer(const Duration(milliseconds: 80), apply);
      }
    });
  }

  // -------------------------------------------------------------- keyboard

  /// This session and, while broadcasting, the others that receive.
  List<TerminalController> get _targets => [
    _c,
    for (final c in widget.mirrors?.call() ?? const <TerminalController>[])
      if (!c.isDisposed) c,
  ];

  /// [typed] says that it is the input method that asks for the key.
  void _key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
    bool typed = false,
  }) {
    if (kind != KeyKind.up) {
      _stopFling();
      _output.typed();
    }
    if (!typed && kind != KeyKind.up) _clearInput();
    final here = _c;
    for (final c in _targets) {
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

  /// The screen as the command line tracker reads it.
  LineScreen get _screen => _SessionScreen(_session);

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
    final screen = _SessionScreen(target.session);
    final held = mods & (Mods.shift | Mods.ctrl | Mods.alt | Mods.superKey);
    if (hid != Hid.enter || held != 0) {
      line.key(hid, mods, text, screen);
      return;
    }
    final unlogged = line.unlogged;
    final command = line.enterCommand(screen, altScreen: target.altScreen);
    if (command == null) return;
    if (!unlogged) target.session.logCommand(command: command.text);
    if (record && ref.read(settingsProvider).commandHistory) {
      ref
          .read(historyProvider.notifier)
          .add(command.text, target, origin: command.origin);
    }
  }

  void _sendKey(
    int hid, {
    int mods = 0,
    String text = '',
    int unshifted = 0,
    bool typed = false,
  }) {
    for (final kind in [KeyKind.down, KeyKind.up]) {
      _key(
        hidUsage: hid,
        kind: kind,
        mods: mods,
        text: kind == KeyKind.down ? text : '',
        unshifted: unshifted,
        typed: typed,
      );
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // While composing, keys belong to the input method (candidate
    // selection, commit). macOS never even shows them to the framework.
    if (_composing.isNotEmpty) return KeyEventResult.ignored;
    final hid = event.physicalKey.usbHidUsage;

    if (event is KeyUpEvent) {
      final sent = _encoderKeys.remove(hid);
      if (sent == null) return KeyEventResult.ignored;
      _key(
        hidUsage: sent,
        kind: KeyKind.up,
        mods: hardwareMods(),
        text: '',
        unshifted: unshiftedCodepoint(event.logicalKey),
      );
      return KeyEventResult.handled;
    }

    final mods = hardwareMods();
    _renderer?.setCursorOn(true);
    final char = event.character ?? '';
    final (:route, hid: key) = routeKey(
      hid: hid,
      character: char,
      mods: mods,
      optionAsAlt: _optionAsAlt,
      reportAllKeys: _c.reportAllKeys,
      keypadApplication: _c.keypadApplication,
      altScreen: _c.altScreen,
      readOnly: widget.readOnly,
    );
    // The movement key that one of the keypad's is without Num Lock: the
    // logical key still says the digit.
    final keypad = key == hid ? null : key;
    final rest = _ghost;
    if (rest != null &&
        event is KeyDownEvent &&
        mods & (Mods.shift | Mods.ctrl | Mods.alt | Mods.superKey) == 0 &&
        (event.logicalKey == LogicalKeyboardKey.arrowRight ||
            event.logicalKey == LogicalKeyboardKey.end ||
            keypad == Hid.arrowRight ||
            keypad == Hid.end)) {
      _takeGhost(rest);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        !widget.readOnly &&
        AppShortcut.paste.matches(
          keypad == Hid.insert ? LogicalKeyboardKey.insert : event.logicalKey,
          mods,
        )) {
      unawaited(_paste());
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        AppShortcut.copy.matches(event.logicalKey, mods)) {
      _copy();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        AppShortcut.selectAll.matches(event.logicalKey, mods)) {
      _session.selectAll();
      return KeyEventResult.handled;
    }
    // Tabs, search and the like: the window's.
    if (isAppShortcut(event, mods, split: widget.inSplit?.call() ?? false)) {
      return KeyEventResult.ignored;
    }
    if (route == KeyRoute.history) {
      _moveHistory(key);
      return KeyEventResult.handled;
    }
    if (widget.readOnly) return KeyEventResult.ignored;
    // With no connection, not yet or no longer, no program takes Tab: it
    // moves to the actions over the terminal, which have no other way in. A
    // shell of this machine reads what is typed while it starts.
    if (hid == Hid.tab &&
        (_programGone ||
            _c.phase == Phase.closed ||
            (_c.phase == Phase.connecting && !_c.isLocal)) &&
        mods & (Mods.ctrl | Mods.alt | Mods.superKey) == 0 &&
        _targets.length == 1) {
      return KeyEventResult.ignored;
    }

    // Text comes back from the input method.
    if (route == KeyRoute.text) return KeyEventResult.ignored;

    _key(
      hidUsage: key,
      kind: event is KeyRepeatEvent ? KeyKind.repeat : KeyKind.down,
      mods: mods,
      text: char,
      unshifted: unshiftedCodepoint(event.logicalKey),
    );
    _encoderKeys[hid] = key;
    return KeyEventResult.handled;
  }

  /// A page of the history, or all of it, one way or the other. Only here,
  /// not in the panes that hear what is typed; the program is not told.
  void _moveHistory(int key) {
    _stopFling();
    _scrollPixels = 0;
    final shown = _renderer?.rows ?? 0;
    // A line stays, to see where it was.
    final page = math.max(1, (shown > 0 ? shown : _rows) - 1);
    const all = 1 << 30;
    _session.scrollHistory(
      lines: switch (key) {
        Hid.pageUp => page,
        Hid.pageDown => -page,
        Hid.home => all,
        _ => -all,
      },
    );
  }

  /// Copies the selection; false if there is none.
  bool _copy() {
    final text = _session.selectionText();
    if (text == null || text.isEmpty) return false;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    return true;
  }

  Future<void> _contextMenu(Offset at) async {
    final hasSelection = _session.hasSelection();
    final l = context.l10n;
    // Its shell may end, and the pane close, with the menu open. What the
    // pane adds looks for itself: it goes on if only what draws it changed.
    VoidCallback own(void Function() f) => () {
      if (mounted && !_c.isDisposed) f();
    };
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(
          enabled: hasSelection,
          value: own(_copy),
          height: OwSize.control(34),
          child: _MenuRow(l.copy, AppShortcut.copy.label(l)),
        ),
        if (!widget.readOnly)
          PopupMenuItem(
            value: own(_paste),
            height: OwSize.control(34),
            child: _MenuRow(l.paste, AppShortcut.paste.label(l)),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: own(_c.openFind),
          height: OwSize.control(34),
          child: _MenuRow(l.findEllipsis, AppShortcut.find.label(l)),
        ),
        if (!widget.readOnly) ...[
          PopupMenuItem(
            value: own(() => showSnippetPalette(context)),
            height: OwSize.control(34),
            child: _MenuRow(l.snippetsEllipsis, AppShortcut.snippets.label(l)),
          ),
          // What scrolled away, forgotten here and where tmux or GNU Screen
          // keep it; the program is not told. Mosh keeps none.
          PopupMenuItem(
            key: const ValueKey('terminal.clearScrollback'),
            enabled:
                _c.phase != Phase.connected || !(_c.connected?.mosh ?? false),
            value: own(_session.clearHistory),
            height: OwSize.control(34),
            child: _MenuRow(l.clearScrollback, ''),
          ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(
          value: own(_session.selectAll),
          height: OwSize.control(34),
          child: _MenuRow(l.selectAllText, AppShortcut.selectAll.label(l)),
        ),
        PopupMenuItem(
          enabled: hasSelection,
          value: own(_session.clearSelection),
          height: OwSize.control(34),
          child: _MenuRow(l.clearSelection, ''),
        ),
        ...?widget.paneMenu?.call(context),
      ],
    );
    action?.call();
    if (mounted) focusNode.requestFocus();
  }

  // ------------------------------------------------------------------ paste

  Future<void> _paste() async {
    _clearInput();
    final here = TerminalSendTarget(_c);
    final also = [
      for (final c in widget.mirrors?.call() ?? <TerminalController>[])
        TerminalSendTarget(c),
    ];
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    // Windows ends its lines so: a line break, which hides nothing.
    final text = data?.text?.replaceAll('\r\n', '\n');
    if (text == null || text.isEmpty || !mounted || !here.current) return;
    if (also.isNotEmpty) return _pasteBroadcast(text, here, also);
    final hides = hasHidden(text);
    if (!hides && here.paste(text, allowUnsafe: false)) {
      _output.typed();
      here.controller.line.text(text, _SessionScreen(here.session));
      return;
    }
    final ok = await confirmPaste(
      context,
      text,
      hides: hides,
      fontFamily: _renderer?.metrics.fontFamily,
      destination: here.destination,
    );
    if (ok && here.paste(text, allowUnsafe: true)) {
      _output.typed();
      here.controller.line.text(text, _SessionScreen(here.session));
    }
    if (mounted) focusNode.requestFocus();
  }

  /// Names, sessions and shell generations are frozen before any await.
  Future<void> _pasteBroadcast(
    String text,
    TerminalSendTarget here,
    List<TerminalSendTarget> also,
  ) async {
    final choice = await confirmBroadcastPaste(
      context,
      text,
      here: here.destination,
      names: [here, ...also].map((s) => s.destination).toList(),
      fontFamily: _renderer?.metrics.fontFamily,
    );
    if (choice != null && mounted) {
      _output.typed();
      final targets = choice ? [here, ...also] : [here];
      for (final target in targets) {
        final sent = target.paste(text, allowUnsafe: true);
        if (sent) {
          target.controller.line.text(text, _SessionScreen(target.session));
        }
      }
    }
    if (mounted) focusNode.requestFocus();
  }

  // ---------------------------------------------------------- input method

  void _onFocusChange() {
    final has = focusNode.hasFocus;
    if (!_c.isDisposed) _session.focus(gained: has);
    _renderer?.setFocused(has);
    _syncBlink();
    if (!has) _setGhost(null);
    if (has && !widget.readOnly) {
      _openInput();
    } else {
      _input?.close();
      _input = null;
      if (_composing.isNotEmpty) setState(() => _composing = '');
    }
  }

  void _openInput() {
    if (_input?.attached ?? false) {
      _clearInput();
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
    _updateImeRects();
  }

  TextInputConfiguration _inputConfiguration() => TextInputConfiguration(
    viewId: View.of(context).viewId,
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
      _renderer?.palette.background ?? context.ow.terminal.background,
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
      setState(() => _composing = composing.textInside(text));
      SchedulerBinding.instance.addPostFrameCallback((_) => _updateImeRects());
      return;
    }
    if (_composing.isNotEmpty) setState(() => _composing = '');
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
    if (left != null && mounted && !_c.isDisposed) _take(left);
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
    _stopFling();
    for (var i = common; i < held.length; i++) {
      _sendKey(Hid.backspace, typed: true);
    }
    var typed = String.fromCharCodes(now, common);
    // Ctrl or Alt held on the phone's key bar: the first character goes
    // with them, as a key.
    if (typed.isNotEmpty && stickyMods.value != 0) {
      typed = _withSticky(typed);
    }
    if (typed.isNotEmpty) {
      _output.typed();
      for (final c in _targets) {
        c.line.text(typed, _SessionScreen(c.session));
        c.session.text(text: typed);
      }
    }
    if (_clearing != null || !_midSyllable(text)) _clearInput();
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
  void _clearInput() {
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
        _sendKey(Hid.enter);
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
    if (hid != null) _sendKey(hid);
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
    if (_composing.isNotEmpty) setState(() => _composing = '');
  }

  /// Where the IME puts its candidate window: at the cursor.
  void _updateImeRects() {
    final input = _input;
    final r = _renderer;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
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

  // ------------------------------------------------------------- key bar

  @override
  void barKey(int hid, int mods) {
    if (widget.readOnly) return;
    _renderer?.setCursorOn(true);
    _sendKey(hid, mods: mods);
  }

  @override
  void barText(String text) {
    if (widget.readOnly) return;
    _clearInput();
    final typed = stickyMods.value != 0 ? _withSticky(text) : text;
    if (typed.isEmpty) return;
    _stopFling();
    _output.typed();
    for (final c in _targets) {
      c.line.text(typed, _SessionScreen(c.session));
      c.session.text(text: typed);
    }
  }

  @override
  Future<void> barPaste() => _paste();

  @override
  void barKeyboard({required bool show}) {
    if (show) {
      if (!focusNode.hasFocus) focusNode.requestFocus();
      _openInput();
    } else {
      _input?.close();
      _input = null;
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    }
  }

  /// Sends the first character of [typed] with the key bar's Ctrl or Alt
  /// and returns the rest ([applySticky]). When they can do nothing with it
  /// it is typed as it is, and they stay held.
  String _withSticky(String typed) {
    final out = applySticky(typed, stickyMods.value);
    if (out == null) return typed;
    stickyMods.take();
    for (final k in out.keys) {
      _sendKey(k.hid, mods: k.mods, text: k.text, unshifted: k.unshifted);
    }
    return out.text;
  }

  // ---------------------------------------------------------------- touch

  /// Fingers on the terminal, where each is now.
  final Map<int, Offset> _touches = {};
  Offset _touchStart = Offset.zero;
  DateTime _touchAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _touchMoved = false;

  /// A long press started a selection, which the finger now drags.
  bool _touchSelecting = false;
  Timer? _touchHold;

  /// The finger stopped the history, which was still moving: that is all
  /// it does if it lets go.
  bool _touchCaught = false;

  /// Two fingers apart this much at the last zoom step.
  double? _pinchFrom;

  void _touchDown(PointerDownEvent e) {
    final moving = _fling?.moving ?? false;
    _stopFling();
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 2) {
      _touchHold?.cancel();
      _speed = null;
      final [a, b] = _touches.values.toList();
      _pinchFrom = (a - b).distance;
      return;
    }
    if (_touches.length > 2) return;
    _touchStart = e.localPosition;
    _touchAt = DateTime.now();
    _measure(e, e.localPosition);
    _touchCaught = moving;
    _touchMoved = false;
    _touchSelecting = false;
    _touchHold?.cancel();
    // Held still: select from there (a long press, as text fields do).
    _touchHold = Timer(kLongPressTimeout, () {
      if (_touchMoved || _touches.length != 1) return;
      unawaited(HapticFeedback.selectionClick());
      _touchSelecting = true;
      _selecting = true;
      _session.selectPress(x: _touchStart.dx, y: _touchStart.dy);
      _session.selectDrag(
        x: _touchStart.dx,
        y: _touchStart.dy,
        rectangle: false,
      );
    });
  }

  void _touchMove(PointerMoveEvent e) {
    final before = _touches[e.pointer];
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 2 && _pinchFrom != null) {
      final [a, b] = _touches.values.toList();
      final now = (a - b).distance;
      final from = _pinchFrom!;
      // A step of the font size every so much apart, as ⌘+ and ⌘-.
      if (from > 0 && (now / from > 1.15 || now / from < 0.87)) {
        _c.zoomBy(now > from ? 1 : -1);
        _pinchFrom = now;
      }
      return;
    }
    if (before == null || _touches.length != 1) return;
    _follow(e, e.localPosition);
    if (_touchSelecting) {
      _session.selectDrag(
        x: e.localPosition.dx,
        y: e.localPosition.dy,
        rectangle: false,
      );
      return;
    }
    if (!_touchMoved && (e.localPosition - _touchStart).distance > kTouchSlop) {
      _touchMoved = true;
      _touchHold?.cancel();
    }
    // Dragging the content down reveals history (positive lines).
    if (_touchMoved) _scroll(e.localDelta.dy, e.localPosition);
  }

  void _touchUp(PointerUpEvent e) {
    _touches.remove(e.pointer);
    if (_touches.isNotEmpty) return;
    _touchHold?.cancel();
    if (_pinchFrom != null) {
      _pinchFrom = null;
      return;
    }
    if (_touchSelecting) {
      _touchSelecting = false;
      _selecting = false;
      _session.selectRelease(x: e.localPosition.dx, y: e.localPosition.dy);
      if (ref.read(settingsProvider).copyOnSelect) _copy();
      unawaited(_contextMenu(e.position));
      return;
    }
    if (_touchMoved) return _letGo();
    if (_touchCaught) return;
    if (DateTime.now().difference(_touchAt) > kLongPressTimeout) return;
    // A tap: a link says where it leads; a selection goes; otherwise the
    // keyboard.
    final link = _session.linkAt(x: e.localPosition.dx, y: e.localPosition.dy);
    if (link != null) {
      unawaited(showLinkSheet(context, link));
      return;
    }
    if (_session.hasSelection()) {
      _session.clearSelection();
      return;
    }
    if (_programMouse) {
      _pointer(PointerAction.down, PointerButton.left, e.localPosition);
      _pointer(PointerAction.up, PointerButton.left, e.localPosition);
    }
    focusNode.requestFocus();
    if (!widget.readOnly) _openInput();
  }

  void _touchCancel(PointerCancelEvent e) {
    _touches.remove(e.pointer);
    if (_touches.isNotEmpty) return;
    _touchHold?.cancel();
    _pinchFrom = null;
    _speed = null;
    if (_touchSelecting) {
      _touchSelecting = false;
      _selecting = false;
    }
  }

  // --------------------------------------------------------------- inertia

  /// The history goes on moving after a finger, or two on the trackpad, let
  /// go ([Fling]).
  Fling? _fling;
  Ticker? _flingTicker;

  /// How fast they go, as the lists of each system measure it.
  VelocityTracker? _speed;

  void _measure(PointerEvent e, Offset at) {
    _speed = ScrollConfiguration.of(context).velocityTrackerBuilder(context)(e)
      ..addPosition(e.timeStamp, at);
  }

  /// The engine makes a move of its own when the fingers leave from another
  /// point than the last one: it is no sign that they were moving.
  void _follow(PointerEvent e, Offset at) {
    if (!e.synthesized) _speed?.addPosition(e.timeStamp, at);
  }

  /// The wheel moves the history here: it is not the program's.
  bool get _wheelIsHistory =>
      _programGone || !(_c.mouseTracking || _c.altScreen);

  void _letGo() {
    final speed = flingSpeed(_speed?.getVelocityEstimate());
    _speed = null;
    // The gesture outlives a pane that closes or moves in the middle of it.
    if (!mounted || speed == 0 || !_wheelIsHistory) return;
    _fling = Fling(
      speed,
      // The one whose way of measuring it was used.
      platform: ScrollConfiguration.of(context).getPlatform(context),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    (_flingTicker ??= createTicker(_onFling))
      ..stop()
      ..start();
  }

  void _stopFling() {
    _fling = null;
    _flingTicker?.stop();
  }

  void _onFling(Duration elapsed) {
    final fling = _fling;
    final r = _renderer;
    if (fling == null ||
        r == null ||
        _c.isDisposed ||
        !_wheelIsHistory ||
        !fling.goesOn(r.displayOffset, elapsed)) {
      return _stopFling();
    }
    final lines = _linesIn(fling.advance(elapsed), r);
    if (lines != 0) {
      fling.asked();
      _session.scrollHistory(lines: lines);
      // Drawn in the next frame, without waiting for the core to say so.
      _wake();
    }
    if (fling.isDone(elapsed)) _stopFling();
  }

  // ------------------------------------------------------------------ mouse

  PointerButton _button(int bits) {
    if (bits & kPrimaryMouseButton != 0) return PointerButton.left;
    if (bits & kSecondaryMouseButton != 0) return PointerButton.right;
    if (bits & kMiddleMouseButton != 0) return PointerButton.middle;
    return PointerButton.none;
  }

  bool _isTouch(PointerEvent e) =>
      e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.stylus;

  void _pointer(PointerAction action, PointerButton button, Offset at) {
    _session.pointer(
      action: action,
      button: button,
      mods: hardwareMods(),
      x: at.dx,
      y: at.dy,
    );
  }

  /// Mouse input goes to the program when it asks for it, unless Shift is
  /// held: then, as everywhere else, it selects text.
  bool get _toProgram =>
      _programMouse && !HardwareKeyboard.instance.isShiftPressed;

  /// ⌘ on Apple platforms, Ctrl elsewhere: what makes links clickable.
  bool get _linkModifier => isApple
      ? HardwareKeyboard.instance.isMetaPressed
      : HardwareKeyboard.instance.isControlPressed;

  /// ⌘ or Ctrl pressed or let go with the mouse still.
  bool _onAnyKey(KeyEvent _) {
    _keyUnknown = false;
    if (_mouseAt != null && !_selecting) _updateLink();
    return false;
  }

  void _updateLink() {
    final at = _mouseAt;
    final link = at != null && _linkModifier && !_keyUnknown
        ? _session.linkAt(x: at.dx, y: at.dy)
        : null;
    _renderer?.setLink(
      link == null ? null : (row: link.row, start: link.start, end: link.end),
    );
    if (link?.url != _link?.url || link?.text != _link?.text) {
      setState(() => _link = link);
    }
  }

  void _onPointerDown(PointerDownEvent e) {
    _scrollPixels = 0;
    if (_isTouch(e)) return _touchDown(e);
    _stopFling();
    focusNode.requestFocus();
    final pressed = e.buttons & ~_buttons;
    _buttons = e.buttons;
    if (_keyUnknown) {
      _keyUnknown = false;
      _updateLink();
    }
    final link = _linkUrl;
    if (link != null && pressed & kPrimaryMouseButton != 0 && _linkModifier) {
      unawaited(openTerminalLink(context, link));
      return;
    }
    if (!_toProgram) {
      if (pressed & kSecondaryMouseButton != 0) {
        // Pasting with a right click (an option): with Ctrl, the menu.
        if (ref.read(settingsProvider).rightClickPaste &&
            !widget.readOnly &&
            !HardwareKeyboard.instance.isControlPressed) {
          unawaited(_paste());
        } else {
          unawaited(_contextMenu(e.position));
        }
      } else if (pressed & kPrimaryMouseButton != 0) {
        _selecting = true;
        _session.selectPress(x: e.localPosition.dx, y: e.localPosition.dy);
      }
      return;
    }
    _pointer(PointerAction.down, _button(pressed), e.localPosition);
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_isTouch(e)) return _touchMove(e);
    // A drag goes on past the edges, and may end there.
    if (_mouseAt != null) _mouseAt = e.localPosition;
    if (_selecting) {
      _session.selectDrag(
        x: e.localPosition.dx,
        y: e.localPosition.dy,
        // Option/Alt drags a block, as in other terminals.
        rectangle: HardwareKeyboard.instance.isAltPressed,
      );
      _dragAt = e.localPosition;
      final height = _rows * (_renderer?.metrics.height ?? 1);
      final outside = e.localPosition.dy < 0 || e.localPosition.dy > height;
      if (!outside) {
        _autoScroll?.cancel();
        _autoScroll = null;
      } else {
        _autoScroll ??= Timer.periodic(
          const Duration(milliseconds: 60),
          (_) => _autoScrollTick(),
        );
      }
      return;
    }
    _updateLink();
    if (_programMouse) {
      _pointer(PointerAction.move, PointerButton.none, e.localPosition);
    }
  }

  /// Past the top edge the history scrolls back, past the bottom forward;
  /// further out, faster. The selection follows to the edge row.
  void _autoScrollTick() {
    final r = _renderer;
    if (r == null || !_selecting) return;
    final ch = r.metrics.height;
    final height = _rows * ch;
    final y = _dragAt.dy;
    final over = y < 0 ? -y : y - height;
    if (over <= 0) return;
    final lines = (1 + over / ch).clamp(1, 6).floor();
    final edge = y < 0 ? 0.0 : height - 1;
    // The history only: not the wheel, which a program in the alternate
    // screen (less, man) takes as arrows, and would lose the selection.
    _session.scrollHistory(lines: y < 0 ? lines : -lines);
    _session.selectDrag(
      x: _dragAt.dx,
      y: edge,
      rectangle: HardwareKeyboard.instance.isAltPressed,
    );
  }

  void _onPointerUp(PointerUpEvent e) {
    if (_isTouch(e)) return _touchUp(e);
    final released = _buttons & ~e.buttons;
    _buttons = e.buttons;
    if (_selecting && released & kPrimaryMouseButton != 0) {
      _selecting = false;
      _autoScroll?.cancel();
      _autoScroll = null;
      _session.selectRelease(x: e.localPosition.dx, y: e.localPosition.dy);
      if (ref.read(settingsProvider).copyOnSelect) _copy();
      return;
    }
    if (!_programMouse || released == 0) return;
    _pointer(PointerAction.up, _button(released), e.localPosition);
  }

  void _onHover(PointerHoverEvent e) {
    _keyUnknown = false;
    _mouseAt = e.localPosition;
    _updateLink();
    if (_programMouse) {
      _pointer(PointerAction.move, PointerButton.none, e.localPosition);
    }
  }

  /// Also when it is the terminal that comes under a still mouse: a menu
  /// that closes, another tab.
  void _onMouseEnter(PointerEnterEvent e) {
    _mouseAt = e.localPosition;
    if (mounted && !_selecting) _updateLink();
  }

  void _onMouseExit(PointerExitEvent _) {
    _mouseAt = null;
    if (mounted) _updateLink();
  }

  void _onSignal(PointerSignalEvent e) {
    // Fingers back on the trackpad: what they had thrown stops.
    if (e is PointerScrollInertiaCancelEvent) return _stopFling();
    if (e is! PointerScrollEvent) return;
    _stopFling();
    // Wheel: positive dy scrolls towards the end.
    _scroll(-e.scrollDelta.dy, e.localPosition);
  }

  void _onPanZoomStart(PointerPanZoomStartEvent e) {
    _stopFling();
    _measure(e, Offset.zero);
  }

  void _onPanZoom(PointerPanZoomUpdateEvent e) {
    _follow(e, e.localPan);
    // Trackpad: fingers moving down reveal history, as with touch.
    _scroll(e.localPanDelta.dy, e.localPosition);
  }

  /// The whole lines in [pixels] more; the rest waits for the next ones.
  int _linesIn(double pixels, TerminalRenderer r) {
    final h = r.metrics.height;
    _scrollPixels += pixels;
    final lines = (_scrollPixels / h).truncate();
    _scrollPixels -= lines * h;
    return lines;
  }

  void _scroll(double pixels, Offset at) {
    final r = _renderer;
    if (r == null || !mounted) return;
    final lines = _linesIn(pixels, r);
    if (lines == 0) return;
    if (_programGone) {
      _session.scrollHistory(lines: lines);
    } else {
      _session.wheel(lines: lines, x: at.dx, y: at.dy, mods: hardwareMods());
    }
  }

  // ------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    // Its shell ended with the vault locked, and what would take the pane
    // away is paused until it opens.
    if (_c.isDisposed) {
      _output.forget();
      return const SizedBox.shrink();
    }
    ref.listen(settingsProvider.select((s) => s.optionAsAlt), (_, which) {
      _optionAsAlt = which;
      _session.setOptionAsAlt(which: _optionAlt(which));
    });
    ref.listen(
      settingsProvider.select((s) => (s.cursor, s.cursorBlink)),
      (_, _) => _applyCursor(ref.read(settingsProvider)),
    );
    _stillMotion = MediaQuery.disableAnimationsOf(context);
    final r = _look();
    _syncBlink();
    final m = r.metrics;
    final cursor = r.cursor;
    // Room around the text: on the left and on top (two thirds of it); the
    // grid fills the rest and leaves what does not make a whole cell.
    final pad = ref.watch(settingsProvider.select((s) => s.terminalPadding));
    return ColoredBox(
      color: r.palette.background,
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, (pad * 2 / 3).roundToDouble(), 0, 0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            _layout(constraints, r);
            return Focus(
              focusNode: focusNode,
              onKeyEvent: _onKey,
              child: MouseRegion(
                onEnter: _onMouseEnter,
                onExit: _onMouseExit,
                cursor: _linkUrl != null
                    ? SystemMouseCursors.click
                    : _programMouse
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.text,
                child: PixelSnap(
                  devicePixelRatio: r.devicePixelRatio,
                  child: Listener(
                    onPointerDown: _onPointerDown,
                    onPointerMove: _onPointerMove,
                    onPointerUp: _onPointerUp,
                    onPointerCancel: _touchCancel,
                    onPointerHover: _onHover,
                    onPointerSignal: _onSignal,
                    onPointerPanZoomStart: _onPanZoomStart,
                    onPointerPanZoomUpdate: _onPanZoom,
                    onPointerPanZoomEnd: (_) => _letGo(),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Stack(
                        children: [
                          // A screen reader moves the history too: up goes
                          // on to what is below, as in any list.
                          Semantics(
                            container: true,
                            explicitChildNodes: true,
                            onScrollUp: () => _moveHistory(Hid.pageDown),
                            onScrollDown: () => _moveHistory(Hid.pageUp),
                            child: TerminalGrid(
                              key: _gridKey,
                              renderer: r,
                              cols: _cols,
                              rows: _rows,
                              cursorLabel: context.l10n.terminalCursorLine,
                            ),
                          ),
                          if (_link case final link?)
                            Positioned(
                              left: 0,
                              bottom: 0,
                              child: LinkTarget(link: link),
                            ),
                          if (_composing.isNotEmpty && cursor != null)
                            Positioned(
                              left: cursor.col * m.width,
                              top: cursor.row * m.height,
                              child: _ComposingText(
                                text: _composing,
                                renderer: r,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// IME composition drawn in place, at the cursor, underlined.
class _ComposingText extends StatelessWidget {
  const _ComposingText({required this.text, required this.renderer});

  final String text;
  final TerminalRenderer renderer;

  @override
  Widget build(BuildContext context) {
    final m = renderer.metrics;
    final p = renderer.palette;
    return Container(
      color: p.background,
      height: m.height,
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        // As the grid it goes on, whatever size the app's text is.
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontFamily: m.fontFamily,
          fontFamilyFallback: m.fallback,
          fontSize: m.fontSize,
          letterSpacing: m.letterSpacing,
          height: 1,
          color: p.foreground,
          decoration: TextDecoration.underline,
          decorationColor: p.cursor,
          decorationThickness: 2,
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.text, this.shortcut);

  final String text;
  final String shortcut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(child: Text(text)),
        if (shortcut.isNotEmpty)
          Text(
            shortcut,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

/// What the command line tracker reads from a session's screen.
class _SessionScreen implements LineScreen {
  _SessionScreen(this.session);

  final TerminalSession session;

  @override
  int? get cursorRow => session.cursorCell()?.row;

  @override
  ({String text, String after})? typedFrom(int row) {
    final t = session.typedSince(start: CellPos(row: row, col: 0));
    return t == null ? null : (text: t.text, after: t.after);
  }
}

OptionAlt _optionAlt(OptionAltChoice c) => switch (c) {
  OptionAltChoice.off => OptionAlt.off,
  OptionAltChoice.both => OptionAlt.both,
  OptionAltChoice.left => OptionAlt.left,
  OptionAltChoice.right => OptionAlt.right,
};
