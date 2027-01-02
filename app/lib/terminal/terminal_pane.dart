// The interactive terminal: frames from the core painted once per refresh,
// and keyboard, input method, paste and mouse sent to it. Grown from the
// S1.5 bench (spikes/s1-terminal/render_harness/lib/shell/shell_page.dart).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/keys.dart';
import '../core/library.dart';
import '../core/platform.dart';
import '../core/settings.dart';
import '../core/vault_state.dart' show securityProvider, vaultVisible;
import '../core/visible_text.dart';
import '../l10n/l10n.dart';
import '../snippets/palette.dart' show showSnippetPalette;
import '../src/rust/api/session.dart';
import '../tabs/connection_motion.dart' show comebackWords, moshFallbackWords;
import '../ui/announce.dart' show announce;
import '../ui/themes.dart' show hostTerminal;
import '../ui/tokens.dart';
import '../window/shortcut_table.dart';
import 'controller.dart';
import 'highlight.dart';
import 'input/ghost.dart';
import 'input/ime.dart';
import 'input/keys.dart';
import 'input/pane_terminal.dart';
import 'input/pointer.dart';
import 'input/sender.dart';
import 'input/touch.dart';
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
    with TickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final FocusNode focusNode = FocusNode(debugLabel: 'terminal');
  final GlobalKey _gridKey = GlobalKey();

  TerminalController get _c => widget.controller;
  TerminalSession get _session => widget.controller.session;

  late final _pane = PaneTerminal(
    ref: ref,
    focus: focusNode,
    controller: widget.controller,
    rebuild: () => setState(() {}),
    wake: _wake,
    readOnly: widget.readOnly,
    mirrors: widget.mirrors,
    inSplit: widget.inSplit,
  );
  late final _scroll = HistoryScroll(_pane, this);
  late final KeySender _sender = KeySender(
    _pane,
    _scroll,
    _output,
    clearInput: () => _ime.clear(),
  );
  late final PaneIme _ime = PaneIme(_pane, _sender, _scroll, grid: _gridKey);
  late final _ghost = GhostText(_pane, _output, clearInput: _ime.clear);
  late final _keys = PaneKeys(
    _pane,
    _sender,
    _ime,
    _ghost,
    _scroll,
    paste: _paste,
  );
  late final _touch = TouchInput(
    _pane,
    _scroll,
    openInput: _ime.open,
    openMenu: _contextMenu,
  );
  late final _pointer = PointerInput(
    _pane,
    _scroll,
    _touch,
    openMenu: _contextMenu,
    paste: _paste,
  );

  /// Blinks the cursor; only there while it does ([_syncBlink]).
  Timer? _blink;
  bool _stillMotion = false;

  /// Another app in front, or this one out of sight.
  late final AppLifecycleListener _away;

  // What the tests type with: they have no engine.
  @visibleForTesting
  TextEditingValue? get currentTextEditingValue => _ime.currentTextEditingValue;
  @visibleForTesting
  void updateEditingValue(TextEditingValue value) =>
      _ime.updateEditingValue(value);
  @visibleForTesting
  void performAction(TextInputAction action) => _ime.performAction(action);

  @override
  void initState() {
    super.initState();
    focusNode.addListener(_onFocusChange);
    HardwareKeyboard.instance.addHandler(_pointer.onAnyKey);
    _away = AppLifecycleListener(
      onInactive: _pointer.keyLost,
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
    _keys.optionAsAlt = settings.optionAsAlt;
    _session.setOptionAsAlt(which: _optionAlt(settings.optionAsAlt));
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
        final r = _pane.renderer;
        r?.setCursorOn(!r.cursorOn);
      });
      return;
    }
    _blink?.cancel();
    _blink = null;
    if (!_c.isDisposed) _pane.renderer?.setCursorOn(true);
  }

  void _attachPane() {
    _c.wakePane = _wake;
    _c.visible = true;
    _c.focusTerminal = _focusSoon;
    _c.keyBar = widget.readOnly ? null : _keys;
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
    final colors = _pane.renderer?.palette;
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
    if (!identical(r, _pane.renderer) || !identical(r.palette, colors)) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _c.isDisposed || !identical(r, _c.currentRenderer)) {
          return;
        }
        r.setFocused(focusNode.hasFocus);
        _ime.updateLook();
        _wake();
      });
    }
    return _pane.renderer = r;
  }

  @override
  void didUpdateWidget(TerminalPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pane
      ..controller = widget.controller
      ..readOnly = widget.readOnly
      ..mirrors = widget.mirrors
      ..inSplit = widget.inSplit;
    if (widget.autofocus && !oldWidget.autofocus) _focusSoon();
    if (oldWidget.controller != widget.controller) {
      _detachPane(oldWidget.controller);
      _output.forget();
      _scroll.stop();
      _ghost.show(null);
      _ime.clear();
      _attachPane();
      _applyCursor(ref.read(settingsProvider));
      _pane.cols = _pane.rows = 0;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_pointer.onAnyKey);
    FocusManager.instance.removeListener(_focusUncovered);
    _away.dispose();
    _ticker.dispose();
    _scroll.dispose();
    _detachPane(_c);
    _output.forget();
    _blink?.cancel();
    _pointer.dispose();
    _ime.dispose();
    focusNode.dispose();
    _touch.dispose();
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
    final before = _pane.renderer?.cursor;
    if (!_c.poll()) {
      // An idle terminal asks for no frames until the core says otherwise.
      if (++_idleTicks >= 2) _ticker.stop();
      return;
    }
    _idleTicks = 0;
    _syncBlink();
    final after = _pane.renderer?.cursor;
    if (before?.row != after?.row || before?.col != after?.col) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _ime.updateRects());
    }
    _pointer.screenChanged();
    _ghost.suggest();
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
    final r = _pane.renderer;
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

  /// Coalesce a drag's reflows, but keep sending the latest size while
  /// the drag is in progress so interactive programs can keep up.
  Timer? _resize;

  void _layout(BoxConstraints c, TerminalRenderer r) {
    final m = r.metrics;
    final cols = math.max(10, (c.maxWidth / m.width).floor());
    // On a phone never more lines than fit: over its keyboard, the last
    // one, where one types, would be out of sight.
    final rows = math.max(touchFirst ? 2 : 4, (c.maxHeight / m.height).floor());
    if (cols == _pane.cols && rows == _pane.rows) return;
    final first = _pane.cols == 0;
    _pane.cols = cols;
    _pane.rows = rows;
    final controller = _c;
    bool ownsPane() =>
        mounted && !controller.isDisposed && controller.wakePane == _wake;
    void apply() {
      _resize = null;
      if (!ownsPane() || widget.readOnly) return;
      controller.session.resize(cols: _pane.cols, rows: _pane.rows);
      _ime.updateRects();
    }

    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!ownsPane()) return;
      controller.grid.value = (_pane.cols, _pane.rows);
      if (first) {
        apply();
      } else {
        _resize ??= Timer(const Duration(milliseconds: 80), apply);
      }
    });
  }

  // ------------------------------------------------------------------- menu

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
          value: own(_pane.copy),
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
    _ime.clear();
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
      here.controller.line.text(text, SessionScreen(here.session));
      return;
    }
    final ok = await confirmPaste(
      context,
      text,
      hides: hides,
      fontFamily: _pane.renderer?.metrics.fontFamily,
      destination: here.destination,
    );
    if (ok && here.paste(text, allowUnsafe: true)) {
      _output.typed();
      here.controller.line.text(text, SessionScreen(here.session));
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
      fontFamily: _pane.renderer?.metrics.fontFamily,
    );
    if (choice != null && mounted) {
      _output.typed();
      final targets = choice ? [here, ...also] : [here];
      for (final target in targets) {
        final sent = target.paste(text, allowUnsafe: true);
        if (sent) {
          target.controller.line.text(text, SessionScreen(target.session));
        }
      }
    }
    if (mounted) focusNode.requestFocus();
  }

  // ---------------------------------------------------------- input method

  void _onFocusChange() {
    final has = focusNode.hasFocus;
    if (!_c.isDisposed) _session.focus(gained: has);
    _pane.renderer?.setFocused(has);
    _syncBlink();
    if (!has) _ghost.show(null);
    if (has && !widget.readOnly) {
      _ime.open();
    } else {
      _ime.leave();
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
      _keys.optionAsAlt = which;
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
              onKeyEvent: _keys.onKey,
              child: MouseRegion(
                onEnter: _pointer.enter,
                onExit: _pointer.exit,
                cursor: _pointer.link != null
                    ? SystemMouseCursors.click
                    : _pane.programMouse
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.text,
                child: PixelSnap(
                  devicePixelRatio: r.devicePixelRatio,
                  child: Listener(
                    onPointerDown: _pointer.down,
                    onPointerMove: _pointer.move,
                    onPointerUp: _pointer.up,
                    onPointerCancel: _touch.cancel,
                    onPointerHover: _pointer.hover,
                    onPointerSignal: _pointer.signal,
                    onPointerPanZoomStart: _pointer.panStart,
                    onPointerPanZoomUpdate: _pointer.panMove,
                    onPointerPanZoomEnd: (_) => _scroll.letGo(),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Stack(
                        children: [
                          // A screen reader moves the history too: up goes
                          // on to what is below, as in any list.
                          Semantics(
                            container: true,
                            explicitChildNodes: true,
                            onScrollUp: () => _scroll.page(Hid.pageDown),
                            onScrollDown: () => _scroll.page(Hid.pageUp),
                            child: TerminalGrid(
                              key: _gridKey,
                              renderer: r,
                              cols: _pane.cols,
                              rows: _pane.rows,
                              cursorLabel: context.l10n.terminalCursorLine,
                            ),
                          ),
                          if (_pointer.link case final link?)
                            Positioned(
                              left: 0,
                              bottom: 0,
                              child: LinkTarget(link: link),
                            ),
                          if (_ime.composing.isNotEmpty && cursor != null)
                            Positioned(
                              left: cursor.col * m.width,
                              top: cursor.row * m.height,
                              child: _ComposingText(
                                text: _ime.composing,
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

OptionAlt _optionAlt(OptionAltChoice c) => switch (c) {
  OptionAltChoice.off => OptionAlt.off,
  OptionAltChoice.both => OptionAlt.both,
  OptionAltChoice.left => OptionAlt.left,
  OptionAltChoice.right => OptionAlt.right,
};
