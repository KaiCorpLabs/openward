// What a terminal's program writes, read aloud by a screen reader once it
// stops: an announcement, the only thing that macOS, Windows and Linux all
// say without moving the focus (Linux's shell knows nothing of live regions).

import 'dart:async';
import 'dart:math' as math;

import '../l10n/l10n.dart';
import 'renderer.dart';

/// The rows that came out between two looks at a screen of the same size,
/// without the blank ones. The cursor's row is never one of them: a screen
/// reader has it as a text field, and it is what is being typed, a prompt or
/// a progress line drawn again and again.
///
/// [typed]: something was typed in between, so the row where the cursor was
/// is the echo of it and not news.
List<String> newOutput({
  required List<String> before,
  required int beforeCursor,
  required List<String> now,
  required int cursor,
  bool typed = false,
}) {
  // How many rows went up: the fewest that leave the ones over the cursor
  // where they are now.
  bool wentUp(int up) {
    for (var i = up; i < beforeCursor; i++) {
      if (before[i] != now[i - up]) return false;
    }
    return true;
  }

  var up = 0;
  while (up < beforeCursor && !wentUp(up)) {
    up++;
  }
  var from = beforeCursor - up;
  // Whether [from] is the very row where the cursor was.
  var same = true;
  if (up > 0 && up == beforeCursor) {
    // Nothing is where it would be: more than a screen came out, or rows over
    // the cursor were written again.
    same = false;
    if (before.first.isNotEmpty && before.first == now.first) {
      if (typed) {
        // The shell drew its prompt another way once the command was sent.
        while (before[from] == now[from] && from < beforeCursor) {
          from++;
        }
      } else {
        // Several progress lines at once: only what comes after them.
        from = beforeCursor;
        same = true;
      }
    }
  }
  final line = before[beforeCursor];
  if (typed &&
      line.isNotEmpty &&
      from < cursor &&
      (same || now[from].startsWith(line))) {
    from++;
  }
  return [
    for (var i = from; i < cursor; i++)
      if (now[i].trim().isNotEmpty) now[i],
  ];
}

/// So many rows are said; of the ones before them, how many.
const _saidRows = 10;

/// One message for all of it: a second one may cut the first short.
String outputWords(AppLocalizations l, List<String> rows) {
  final more = math.max(0, rows.length - _saidRows);
  return [
    if (more > 0) l.announceOutputMore(more),
    ...rows.skip(more),
  ].join('\n');
}

/// Follows a terminal's screen and tells what came out when it goes quiet.
/// It keeps the rows as they were the last time, and lets go of them as soon
/// as the renderer does (the vault's lock) or it is told to [forget].
class OutputReader {
  OutputReader(this._say);

  final void Function(List<String> rows) _say;

  /// Nothing new, and no key, for this long.
  static const _calm = Duration(milliseconds: 400);

  /// What never goes quiet is told of this often: time to hear about half of
  /// it, and not so much that it piles up.
  static const _longest = Duration(seconds: 5);

  TerminalRenderer? _renderer;
  ({List<String> text, int cursor, int cols})? _before;

  /// The renderer's [TerminalRenderer.screen], as last looked at.
  int? _seen;
  bool _typed = false;
  Timer? _quiet;
  Timer? _limit;

  /// It has text of the session, or waits to tell it.
  bool get holds => _before != null || _quiet != null || _limit != null;

  /// The screen may have changed.
  void look(TerminalRenderer r) {
    if (!identical(r, _renderer)) {
      forget();
      _renderer = r..screen.addListener(_onScreen);
    }
    if (r.rows == 0 || _seen == r.screen.value) return;
    _seen = r.screen.value;
    final before = _before;
    // What there is at first, or after another size moved every row, is not
    // news.
    if (before == null ||
        before.cols != r.cols ||
        before.text.length != r.rows) {
      _stop();
      _before = _take(r);
      return;
    }
    _wait();
    _limit ??= Timer(_longest, _tell);
  }

  /// A key or text went to the program: nothing is said over who types.
  void typed() {
    _typed = true;
    if (_quiet == null) return;
    _wait();
    _limit?.cancel();
    _limit = Timer(_longest, _tell);
  }

  /// Lets go of the screen; the next one is not news.
  void forget() {
    _stop();
    _before = null;
    _seen = null;
    _renderer?.screen.removeListener(_onScreen);
    _renderer = null;
  }

  /// The vault's lock took the rows away.
  void _onScreen() {
    if (_renderer?.rows == 0) forget();
  }

  void _wait() {
    _quiet?.cancel();
    _quiet = Timer(_calm, _tell);
  }

  void _stop() {
    _quiet?.cancel();
    _limit?.cancel();
    _quiet = _limit = null;
  }

  void _tell() {
    _stop();
    final r = _renderer;
    final before = _before;
    if (r == null || before == null) return;
    final now = _before = _take(r);
    final rows = newOutput(
      before: before.text,
      beforeCursor: before.cursor,
      now: now.text,
      cursor: now.cursor,
      typed: _typed,
    );
    _typed = false;
    if (rows.isNotEmpty) _say(rows);
  }

  static ({List<String> text, int cursor, int cols}) _take(
    TerminalRenderer r,
  ) => (
    text: [for (var i = 0; i < r.rows; i++) r.rowText(i)],
    cursor: (r.cursor?.row ?? 0).clamp(0, r.rows - 1),
    cols: r.cols,
  );
}
