// After an `await` a widget may be gone (the vault locked itself, Esc), and
// then `setState` and a `WidgetRef` throw. The analyzer only knows of
// `BuildContext` (use_build_context_synchronously); this reads the source
// for the other two.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Comments and strings blanked, with every offset where it was.
String _code(String source) => source.replaceAllMapped(
  RegExp(
    r"//[^\n]*|/\*[\s\S]*?\*/|r?'''[\s\S]*?'''|r'[^'\n]*'"
    r"|'(?:\\.|[^'\\\n])*'"
    r'|"(?:\\.|[^"\\\n])*"',
  ),
  (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '),
);

/// Where the brackets open at `from` close, or, with none open, where the
/// expression that starts there ends.
int _end(String code, int from) {
  var depth = 0;
  for (var i = from; i < code.length; i++) {
    final c = code[i];
    if (c == ';' && depth == 0) return i;
    if ('([{'.contains(c)) depth++;
    if (')]}'.contains(c) && --depth <= 0) {
      if (depth < 0 || c == '}') return i;
    }
  }
  return code.length;
}

final _uses = RegExp(
  r'\bsetState\('
  r'|(?<![\w.])ref\s*\.\s*(?:read|watch|invalidate|refresh|listen)\b'
  r'|(?<=[(, ])ref(?=[,)])',
);

/// The lines of `source` that call `setState` or use a `ref` after an
/// `await`, with no look at `mounted` in between.
List<int> unguarded(String source) {
  final code = _code(source);
  final lines = <int>{};
  for (final f in RegExp(r'\basync\s*\{').allMatches(code)) {
    // A container outlives the widgets.
    final before = code.substring(f.start < 400 ? 0 : f.start - 400, f.start);
    final params = before.substring(
      before.lastIndexOf(RegExp(r'[;}](?!\))')) + 1,
    );
    if (params.contains('ProviderContainer ref')) continue;

    final body = code.substring(f.end - 1, _end(code, f.end - 1));
    // What an `if (!mounted) {…}` awaits, it awaits on its way out.
    final gone = [
      for (final m in RegExp(r'if \(!(?:\w+\.)?mounted\) \{').allMatches(body))
        (m.start, _end(body, m.end - 1)),
    ];
    final awaits = [
      for (final m in RegExp(r'\bawait\b').allMatches(body))
        if (!gone.any((g) => g.$1 < m.start && m.start < g.$2))
          (m.start, _end(body, m.end)),
    ];
    for (final use in _uses.allMatches(body)) {
      // Not the await whose own expression holds the use: it runs first.
      final last = awaits.where((a) => a.$2 <= use.start).lastOrNull;
      if (last == null) continue;
      var between = body.substring(last.$1, use.start);
      // A `catch` also comes from the await itself, without what followed.
      final handler = RegExp(r'\b(?:catch\s*\([^)]*\)|on\s+\w+|finally)\s*\{')
          .allMatches(between)
          .lastOrNull;
      if (handler != null) between = between.substring(handler.end);
      if (between.contains('mounted')) continue;
      lines.add(
        '\n'.allMatches(code.substring(0, f.end + use.start)).length + 1,
      );
    }
  }
  return lines.toList()..sort();
}

void main() {
  test('it sees what it looks for', () {
    expect(
      unguarded('''
Future<void> save() async {
  setState(() => busy = true);
  try {
    await app.save();
    ref.read(library.notifier).refresh();
    if (mounted) Navigator.pop(context);
  } catch (e) {
    setState(() => error = e);
  }
}
'''),
      [5, 8],
    );
    expect(
      unguarded('''
Future<void> save() async {
  final library = ref.read(libraryProvider.notifier);
  await ref.read(app).save(ref);
  library.refresh();
  if (!mounted) {
    await app.cancel();
    return;
  }
  setState(() => busy = false);
}

Future<void> run(ProviderContainer ref, {bool? again}) async {
  await ask(context);
  ref.read(tabs);
}
'''),
      isEmpty,
    );
  });

  test('nothing uses setState or ref after an await without mounted', () {
    final found = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.contains(RegExp(r'src[/\\]rust')))
          for (final line in unguarded(f.readAsStringSync())) '${f.path}:$line',
    ];
    expect(
      found,
      isEmpty,
      reason:
          'Check `mounted` first, or take what the ref gives before the '
          'await (see showLateError for what fails once the widget is gone).',
    );
  });
}
