import 'dart:async';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../core/address.dart';
import '../core/connection.dart';
import '../core/palette.dart';
import '../core/settings.dart' show Settings;
import '../history/line_tracker.dart';
import '../src/rust/api/logs.dart' show LogStop;
import '../src/rust/api/session.dart';
import 'frame.dart';
import 'highlight.dart';
import 'key_bar.dart' show KeyBarTarget;
import 'renderer.dart';

export '../core/connection.dart' show ConnectionController, Phase, TmuxState;

typedef StartupCommand = ({String? text, bool cancelled});

/// One terminal tab: the Rust session, its renderer and what the session
/// reported. Lives as long as the tab, visible or not.
class TerminalController extends ConnectionController {
  TerminalController({
    required super.app,
    required super.label,
    super.hostId,
    super.target,
    this.scrollback = 0,
    this.keepLocal = false,
    this._resumeLocal,
    this.savedTmux,
    this.reuse = false,
  }) : session = app.terminal(cols: 80, rows: 24, scrollback: scrollback) {
    _wakes = session.watch().listen((_) => _onWake());
  }

  /// Over the connection to its host that is up already, if one is
  /// (snippets run on several hosts): no logging in again.
  final bool reuse;
  final int scrollback;
  final bool keepLocal;
  String? _resumeLocal;

  /// Existing session to reattach to, including after a failed attempt.
  String? savedTmux;

  /// The tmux session of an earlier shell, still on the server while the one
  /// on view is in none (Mosh got in after a cut) or there is none yet (a
  /// signal ended it): it ends with the tab.
  String? leftTmux;
  VoidCallback? onRemoteShellChanged;

  /// What to type in each new shell once it is up (the host's startup
  /// snippet), worked out then; null for nothing.
  FutureOr<StartupCommand?> Function()? startup;

  int _shellGeneration = 0;
  int get shellGeneration => _shellGeneration;

  /// Typed once in the next shell that comes up (a snippet run on several
  /// hosts), after [startup]; with Enter, or left on the line.
  /// Approved for the connection coming up: it goes with it if it fails.
  ({String text, bool enter})? sendWhenUp;

  /// What waited for the shell will not be sent.
  void dropQueued() {
    sendWhenUp = null;
    _notify();
  }

  /// Over Mosh, with its server still to answer: what is typed now may reach
  /// no shell, and the one over SSH if it does not would get it again.
  bool _moshPending = false;

  /// What is typed reaches the shell there is, and not a Mosh that may still
  /// fall back to SSH.
  bool get shellReady => !_moshPending;

  /// Set by who opened it: what waited in [sendWhenUp] did not reach the
  /// shell that came up, and no card of the connection tells of it.
  VoidCallback? onQueuedLost;

  /// How many times something other than the pane's keyboard sent text (a
  /// snippet, a command of the history, the one at the start).
  int sentFromOutside = 0;

  /// Sends `text` for something that is not the pane's keyboard; with Enter,
  /// or left on the line.
  void sendFromOutside(String text, {required bool enter}) {
    sentFromOutside++;
    if (enter) {
      session.text(text: '$text\n');
    } else {
      session.paste(text: text, allowUnsafe: true);
    }
  }

  /// The Mosh shell never came up: what waited for it goes with it, not to
  /// the shell of a later connection.
  void _dropMosh() {
    if (_moshPending) sendWhenUp = null;
    _moshPending = false;
  }

  /// A recording played back into `session` (its player's): drawn like
  /// any terminal, never connected nor typed into.
  TerminalController.playback({
    required super.app,
    required super.label,
    required this.session,
  }) : reuse = false,
       keepLocal = false,
       scrollback = 0 {
    _wakes = session.watch().listen((_) => _onWake());
  }

  /// Set by the user (rename); wins over [label] and the program's title.
  String? customTitle;

  final TerminalSession session;

  // From the last frame.
  String title = '';
  bool mouseTracking = false;
  bool bracketedPaste = false;
  bool reportAllKeys = false;

  /// DECKPAM (with mode 1035 off): the keypad goes to the encoder.
  bool keypadApplication = false;

  /// `0xRRGGBB` the program set for itself (OSC 10, 11, 12), over the
  /// theme's; null where it set nothing.
  ({int? foreground, int? background, int? cursor}) programColors = (
    foreground: null,
    background: null,
    cursor: null,
  );

  /// A full-screen program (an editor, a pager) is on view.
  bool altScreen = false;

  /// Keyword highlighting, from the settings (null when off).
  Highlighter? highlighter;

  /// Paints the screen again with `h`, when it is another.
  void setHighlighter(Highlighter? h) {
    if (identical(h, highlighter)) return;
    highlighter = h;
    if (!isDisposed) session.redraw();
  }

  /// What is being typed at the prompt, for the command history.
  final LineTracker line = LineTracker();

  /// The find bar is open, and what it shows.
  bool findOpen = false;
  String findText = '';
  int findTotal = 0;

  /// 1-based from the newest match; null before the first step.
  int? findSelected;

  /// The search is still going through the history.
  bool findSearching = false;

  /// Extra font size for this tab only (⌘+ and ⌘−).
  double zoom = 0;

  /// The session log of the connection going on, as last read; null
  /// when none is kept now.
  LogStateView? log;

  /// The last recording this tab kept: still there to open once its
  /// connection ended.
  String? logId;

  /// Why what comes out is not recorded any more, or never was, when it
  /// was to be; and what the system said. It stays once the connection
  /// ended, until the next one's log.
  LogStop? logStopped;
  String? logStopReason;

  /// Its recording has a gap: more came out than could be written.
  bool logOmitted = false;

  /// Has something to tell of its log.
  bool get hasLog => logId != null || logStopped != null;

  /// What comes out now is recorded, or will be after the pause.
  bool get logGoesOn => log != null && log!.recording && log!.stopped == null;

  /// When the recording was paused here.
  DateTime? logPausedAt;

  /// BELs so far, for the flash; and one rang while the tab was hidden.
  int bells = 0;
  bool bellUnseen = false;

  /// Something typed or pasted went nowhere, and nobody has said so yet
  /// (`InputLostNotice` does, when the pane is on view).
  bool inputLost = false;

  /// The program (or the default) wants a blinking cursor.
  bool cursorBlinks = false;

  /// Set by the visible pane: gives it the keyboard back (after the find
  /// bar, say).
  VoidCallback? focusTerminal;

  /// Set by the visible pane: there is something new to draw, so it asks
  /// for frames again (it stops while nothing changes).
  VoidCallback? wakePane;

  /// Set by the visible pane: what the phone's key bar types into.
  KeyBarTarget? keyBar;

  /// The core says when the screen changed after the last look.
  StreamSubscription<bool>? _wakes;

  /// Its size in columns and rows, as the visible pane lays it out.
  final grid = ValueNotifier<(int, int)>((80, 24));

  bool _shown = false;

  /// The card of the cut going on is folded, to read what is under it:
  /// through its retries, not at the next cut.
  bool get cutFolded => _cutFolded;
  bool _cutFolded = false;

  void foldCut(bool folded) {
    _cutFolded = folded;
    _notify();
  }

  TerminalRenderer? _renderer;

  /// The font family asked for the renderer: null is the platform's, which
  /// its metrics name by what it resolves to.
  String? _fontFamily;

  /// The theme's palette as the engine has it (programs ask for it).
  TermPalette? _theme;

  /// [_theme] with what the program set over it, and what it was made of.
  TermPalette? _painted;
  Object? _paintedOf;

  /// `theme`, with the program's own foreground, background and cursor.
  TermPalette _withProgram(TermPalette theme) {
    final p = programColors;
    if (p.foreground == null && p.background == null && p.cursor == null) {
      return theme;
    }
    final of = (theme, p);
    if (_paintedOf == of) return _painted!;
    Color color(int rgb) => Color(0xFF000000 | rgb);
    final bg = p.background == null ? theme.background : color(p.background!);
    _paintedOf = of;
    return _painted = TermPalette(
      dark: TermPalette.luminance(bg) < 0.4,
      foreground: p.foreground == null
          ? theme.foreground
          : color(p.foreground!),
      background: bg,
      cursor: p.cursor == null ? theme.cursor : color(p.cursor!),
      selection: theme.selection,
      ansi16: theme.ansi16,
    );
  }

  /// The renderer in use, if the tab has been shown.
  TerminalRenderer? get currentRenderer => _renderer;
  Timer? _background;

  /// What the tab shows.
  String get displayTitle {
    final custom = customTitle;
    if (custom != null && custom.isNotEmpty) return custom;
    return isLocal && title.isNotEmpty ? title : label;
  }

  @override
  void start() {
    // Tried again after it failed or was given up.
    if (phase == Phase.closed) sendWhenUp = null;
    _cutFolded = false;
    _shellGeneration++;
    _dropMosh();
    line.shellChanged();
    // What a signal ended may be only what showed the tmux session.
    final before = persistent;
    if (closed?.signal != null && before != null && before.inTmux) {
      leftTmux = before.session;
    }
    super.start();
  }

  @override
  void hurry() => session.retryNow();

  @override
  void cancel() {
    _shellGeneration++;
    _dropMosh();
    line.shellChanged();
    // Its end is not heard: the log ends with it.
    log = null;
    logPausedAt = null;
    super.cancel();
  }

  @override
  Stream<SessionEvent> open() {
    final hostId = this.hostId;
    final target = this.target;
    // Only startup restores a session. Restart after exit opens a fresh shell.
    final resume = _resumeLocal;
    _resumeLocal = null;
    final tmux = savedTmux;
    if (hostId != null && tmux != null) {
      return app.resumeSsh(session: session, hostId: hostId, tmux: tmux);
    }
    return hostId != null
        ? reuse
              ? app.connectReusing(session: session, hostId: hostId)
              : app.connect(session: session, hostId: hostId)
        : target == null
        ? keepLocal
              ? app.openPersistentLocal(
                  session: session,
                  resume: resume,
                  scrollback: scrollback,
                )
              : app.openLocal(session: session)
        : target.isSerial
        ? app.openSerial(
            session: session,
            path: target.address,
            line: target.serial ?? defaultSerialLine,
          )
        : app.connectAddress(
            session: session,
            address: target.address,
            user: target.user,
            port: target.port,
            protocol: target.protocol,
          );
  }

  @override
  void stop() => session.close();

  /// The words of the line that marks where a new shell starts after a
  /// cut, set by the pane (it knows the language): when, and after how
  /// long away.
  String Function(DateTime at, Duration away)? comebackLine;

  /// The comeback line of this try is written: a server that lets no more
  /// sessions in on a connection has the shell opened again over another.
  bool _cameBack = false;

  /// The words of the line that says why the session goes over SSH when
  /// Mosh was asked for, set by the pane.
  String Function(MoshFallbackView why)? moshFallbackLine;

  @override
  void onEvent(SessionEvent e) {
    if (e.kind == SessionEventKind.closed ||
        e.kind == SessionEventKind.reconnecting ||
        e.kind == SessionEventKind.started) {
      _shellGeneration++;
      final lost = _moshPending && sendWhenUp != null;
      _dropMosh();
      if (lost) onQueuedLost?.call();
      this.line.shellChanged();
    }
    if (e.kind == SessionEventKind.connected) _cutFolded = false;
    // One more try begins.
    if (e.kind == SessionEventKind.route) _cameBack = false;
    final down = phase == Phase.reconnecting;
    final since = stalledSince ?? reconnectingSince;
    final before = persistent;
    super.onEvent(e);
    final inTmux = persistent?.inTmux ?? false;
    if (inTmux) {
      leftTmux = null;
    } else if (before != null && before.inTmux) {
      leftTmux = before.session;
    }
    if (e.kind == SessionEventKind.connected ||
        e.kind == SessionEventKind.closed) {
      onRemoteShellChanged?.call();
    }
    // The core begins and ends the log as the events go by, before
    // they come here.
    readLog();
    if (e.moshFallback case final why?) {
      if (moshFallbackLine case final words?) {
        session.note(text: '\r\n\x1b[2m── ${words(why)} ──\x1b[0m\r\n');
      }
    }
    // About to open a new shell after a cut: the old one is gone. Not in
    // tmux, which draws the session as it was (or a new one) itself.
    final line = comebackLine;
    if (down &&
        !inTmux &&
        line != null &&
        !_cameBack &&
        e.kind == SessionEventKind.stage &&
        e.stage?.stage == StageKind.openingShell) {
      _cameBack = true;
      final now = DateTime.now();
      final text = line(
        now,
        since == null ? Duration.zero : now.difference(since),
      );
      session.note(text: '\r\n\x1b[2m── $text ──\x1b[0m\r\n');
    }
    if (isDisposed) return;
    if (e.kind == SessionEventKind.connected) {
      _shellGeneration++;
      this.line.shellChanged();
      _moshPending = connected?.mosh ?? false;
      if (!_moshPending) _shellUp();
    } else if (e.kind == SessionEventKind.moshUp && _moshPending) {
      _moshPending = false;
      _shellUp();
    }
  }

  /// A new shell: its startup snippet, unless tmux brings back the one from
  /// before as it was; then what was waiting for it.
  void _shellUp() {
    final resumed = persistent?.state == PersistenceKind.resumed;
    final queued = sendWhenUp;
    sendWhenUp = null;
    unawaited(_startShell(_shellGeneration, resumed, queued));
  }

  Future<void> _startShell(
    int generation,
    bool resumed,
    ({String text, bool enter})? queued,
  ) async {
    void lost() {
      if (queued != null && !isDisposed) onQueuedLost?.call();
    }

    StartupCommand? first;
    try {
      first = resumed ? null : await startup?.call();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      return lost();
    }
    // Neither goes without the other, nor to another shell.
    if (isDisposed ||
        generation != _shellGeneration ||
        phase == Phase.closed ||
        (first?.cancelled ?? false)) {
      return lost();
    }
    if (first?.text case final text?) sendFromOutside(text, enter: true);
    if (queued case final send?) {
      sendFromOutside(send.text, enter: send.enter);
    }
  }

  /// The renderer for this pixel density, font and contrast, made anew (and
  /// the screen asked for again) when any of them changes; `palette` is
  /// given to the one there is.
  TerminalRenderer renderer(
    double devicePixelRatio, {
    required double fontSize,
    required TermPalette palette,
    String? fontFamily,
    double lineHeight = 1.2,
    double minimumContrast = 1,
  }) {
    // The engine keeps the theme's; the screen is painted with what the
    // program set over it.
    if (!identical(_theme, palette)) {
      _theme = palette;
      session.setTheme(
        dark: palette.dark,
        foreground: TermPalette.rgb(palette.foreground),
        background: TermPalette.rgb(palette.background),
        cursor: TermPalette.rgb(palette.cursor),
        palette: [
          for (var i = 0; i < 256; i++)
            TermPalette.rgb(palette.resolve(0x02000000 | i, foreground: true)),
        ],
      );
    }
    palette = _withProgram(palette);
    final current = _renderer;
    if (current != null &&
        current.devicePixelRatio == devicePixelRatio &&
        current.metrics.fontSize == fontSize &&
        current.metrics.lineHeight == lineHeight &&
        _fontFamily == fontFamily &&
        current.minimumContrast == minimumContrast) {
      return current..setPalette(palette);
    }
    current?.dispose();
    _fontFamily = fontFamily;
    final metrics = CellMetrics.measure(
      fontSize: fontSize,
      lineHeight: lineHeight,
      devicePixelRatio: devicePixelRatio,
      family: fontFamily,
    );
    session.setCellPixels(width: metrics.width, height: metrics.height);
    session.redraw();
    return _renderer = TerminalRenderer(
      metrics: metrics,
      palette: palette,
      devicePixelRatio: devicePixelRatio,
      minimumContrast: minimumContrast,
    );
  }

  // ------------------------------------------------------------------- log

  /// Reads the state of its log: at each event, and when the vault opens,
  /// that hid it.
  void readLog() {
    if (isDisposed) return;
    final was = log;
    final state = session.logState();
    log = state;
    if (state != null) {
      logStopped = state.stopped;
      logStopReason = state.stopReason;
      logOmitted = state.omitted;
      if (state.recording) {
        logId = state.id;
      } else if (state.id == logId || state.stopped != null) {
        // Deleted while the session goes on, or there is none of this one.
        logId = null;
      }
    }
    // Locked, there is no state: the pause goes on.
    if (phase == Phase.closed || state != null && !state.paused) {
      logPausedAt = null;
    }
    if (state != was) _notify();
  }

  /// Stops keeping what comes out in the log, or starts again: the log
  /// keeps a gap as long as the pause.
  void pauseLog(bool paused) {
    if (session.pauseLog(paused: paused)) {
      logPausedAt = paused ? DateTime.now() : null;
      if (!paused) line.logResumed();
    }
    readLog();
    _notify();
  }

  // ------------------------------------------------------------------ find

  /// The find bar was asked for and has not taken the keyboard yet.
  bool findWantsFocus = false;

  void openFind() {
    findOpen = findWantsFocus = true;
    _notify();
  }

  /// Looks for `text` through the screen and the history.
  void find(String text) {
    findText = text;
    session.search(needle: text);
  }

  /// The next match towards older output, or newer.
  void findStep({bool older = true}) {
    if (findText.isEmpty) return;
    session.searchStep(older: older);
  }

  void closeFind() {
    findOpen = false;
    findText = '';
    findTotal = 0;
    findSelected = null;
    findSearching = false;
    session.endSearch();
    _renderer?.setSearch(const []);
    _notify();
    focusTerminal?.call();
  }

  // ------------------------------------------------------------------ zoom

  static const _minFontSize = 6.0;
  static const _maxFontSize = 48.0;

  /// The size the settings give, which [zoom] adds to; the pane tells it.
  double baseFontSize = const Settings().fontSize;

  /// The size the text is shown at.
  double get fontSize =>
      (baseFontSize + zoom).clamp(_minFontSize, _maxFontSize);

  /// From the size on view: at an end the zoom stops there too, and one step
  /// back is seen at once.
  void zoomBy(double step) {
    final size = (fontSize + step).clamp(_minFontSize, _maxFontSize);
    zoom = size - baseFontSize;
    _notify();
  }

  void resetZoom() {
    if (zoom == 0) return;
    zoom = 0;
    _notify();
  }

  void redact() {
    _renderer?.redact();
    title = '';
    findText = '';
    findTotal = 0;
    findSelected = null;
    line.redact();
    // Its card shows it: told, so that it goes from there too.
    if (sendWhenUp != null) dropQueued();
    dropPrompts();
  }

  /// Applies what changed since the last poll. Returns true if anything did.
  bool poll() {
    final renderer = _renderer;
    if (renderer == null || isDisposed) return false;
    final f = session.poll();
    if (f == null) return false;
    final frame = () {
      try {
        return decodeFrame(f.frame);
      } on Object {
        return null;
      }
    }();
    if (frame == null) {
      // A bug, never the server's doing. The core already sent this
      // damage: without a full frame its rows would stay as they were.
      session.redraw();
      return false;
    }
    renderer.highlighter = f.altScreen ? null : highlighter;
    renderer.apply(frame);
    // Rows left without the user's colors: the next frame goes on with them.
    if (renderer.highlighter?.unfinished ?? false) session.redraw();
    renderer.setSelection([
      for (final r in f.selection) (row: r.row, start: r.start, end: r.end),
    ]);
    final search = f.search;
    renderer.setSearch([
      for (final h in search?.hits ?? const <SearchHitView>[])
        (row: h.row, start: h.start, end: h.end, selected: h.selected),
    ]);
    var changed = false;
    if (search != null &&
        (search.total != findTotal ||
            search.selected != findSelected ||
            search.searching != findSearching)) {
      findTotal = search.total;
      findSelected = search.selected;
      findSearching = search.searching;
      changed = true;
    }
    if (f.bell) {
      bells++;
      if (!_shown) bellUnseen = true;
      changed = true;
    }
    if (f.inputLost) {
      _inputLost();
      changed = true;
    }
    altScreen = f.altScreen;
    if (f.cursorBlinks != cursorBlinks) {
      cursorBlinks = f.cursorBlinks;
      changed = true;
    }
    if (changed) _notify();
    if (f.title != title ||
        f.mouseTracking != mouseTracking ||
        f.bracketedPaste != bracketedPaste ||
        f.reportAllKeys != reportAllKeys ||
        f.keypadApplication != keypadApplication ||
        f.programForeground != programColors.foreground ||
        f.programBackground != programColors.background ||
        f.programCursor != programColors.cursor) {
      title = f.title;
      mouseTracking = f.mouseTracking;
      bracketedPaste = f.bracketedPaste;
      reportAllKeys = f.reportAllKeys;
      keypadApplication = f.keypadApplication;
      programColors = (
        foreground: f.programForeground,
        background: f.programBackground,
        cursor: f.programCursor,
      );
      _notify();
    }
    return true;
  }

  /// A visible tab is polled by its pane, every frame while something
  /// changes; a hidden one only reads its title and bell, at most a few
  /// times a second and only when something changed, and gets the whole
  /// screen when it shows again.
  set visible(bool visible) {
    _shown = visible;
    if (visible && bellUnseen) {
      bellUnseen = false;
      // Shown from a pane's build: tell the tab after it.
      SchedulerBinding.instance.addPostFrameCallback((_) => _notify());
    }
    _background?.cancel();
    _background = null;
    if (visible && !isDisposed) session.redraw();
  }

  /// Compresses the history once the terminal has been quiet a while.
  Timer? _quiet;

  void _onWake() {
    if (isDisposed) return;
    _quiet?.cancel();
    _quiet = Timer(const Duration(minutes: 1), () {
      if (isDisposed) return;
      // Only memory is at stake: nothing to tell anyone.
      unawaited(
        session.compressHistory().catchError(
          (Object e) => debugPrint('compress history: $e'),
        ),
      );
    });
    if (_shown) {
      wakePane?.call();
    } else {
      _background ??= Timer(const Duration(milliseconds: 250), _pollMeta);
    }
  }

  void _pollMeta() {
    _background = null;
    if (isDisposed || _shown) return;
    final m = session.pollMeta();
    var changed = false;
    if (m.title != title) {
      title = m.title;
      changed = true;
    }
    if (m.bell) {
      bells++;
      bellUnseen = true;
      changed = true;
    }
    if (m.inputLost) {
      _inputLost();
      changed = true;
    }
    if (changed) _notify();
  }

  void _inputLost() {
    inputLost = true;
    // The command line is no longer what was typed.
    line.untrackedInput();
  }

  void _notify() => notify();

  @override
  void dispose({bool leavingApp = false}) {
    unawaited(_wakes?.cancel());
    _quiet?.cancel();
    _background?.cancel();
    grid.dispose();
    if (leavingApp && savedTmux != null) {
      session.detachOnExit();
    } else {
      session.close();
    }
    session.dispose();
    _renderer?.dispose();
    super.dispose();
  }
}
