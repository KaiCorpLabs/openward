import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _arb(String locale) =>
    jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync())
        as Map<String, Object?>;

/// `{name}` placeholders and the heads of `{name, plural, …}`, without the
/// sub-messages of a plural.
Set<String> _holes(String text) => {
  for (final m in RegExp(r'\{(\w+)(?:\}|, )').allMatches(text))
    if (!RegExp(r'(=\d+|zero|one|two|few|many|other)$')
        .hasMatch(text.substring(0, m.start)))
      m[1]!,
};

/// Where the app's own code has `pattern`, as `file: what it found`.
List<String> _found(RegExp pattern) => [
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File && file.path.endsWith('.dart'))
      if (file.path.replaceAll(r'\', '/') case final path
          when !path.startsWith('lib/l10n/') && !path.startsWith('lib/src/'))
        for (final m in pattern.allMatches(file.readAsStringSync()))
          '$path: ${m[0]}',
];

void main() {
  test('English has every Spanish text, with the same placeholders', () {
    final es = _arb('es');
    final en = _arb('en');
    final keys = es.keys.where((k) => !k.startsWith('@'));
    expect(en.keys.where((k) => !k.startsWith('@')).toSet(), keys.toSet());
    for (final k in keys) {
      expect(_holes(en[k]! as String), _holes(es[k]! as String), reason: k);
    }
  });

  // The import report shows it under «2 hosts completados», and under the
  // hosts that came incomplete: it cannot say that what is here stays as
  // it is.
  test('the import note says that what came incomplete is completed', () {
    final note = [_arb('es')['reimportNote'], _arb('en')['reimportNote']];
    expect(note.first, contains('se completa lo que llegó incompleto'));
    expect(note.last, contains('what came in incomplete is completed'));
  });

  test('Spanish has its own words for what has one', () {
    // A hole may be named as the English word is.
    final english = RegExp(
      'broadcast|banner|host chaining|cadenas de saltos',
      caseSensitive: false,
    );
    expect([
      for (final MapEntry(:key, :value) in _arb('es').entries)
        if (!key.startsWith('@'))
          if (english.hasMatch(
            (value! as String).replaceAll(RegExp(r'\{\w+\}'), ''),
          ))
            key,
    ], isEmpty);
  });

  // The start of a sentence is not its middle in lower case, in every
  // language.
  test('no text is put in lower or upper case to go inside another', () {
    expect(
      _found(
        RegExp(r'\b(?:l|l10n)\.\w+(?:\([^)]*\))?\s*\.to(?:Lower|Upper)Case\('),
      ),
      isEmpty,
    );
  });

  // But for the names of files, which are the same everywhere.
  test('dates and numbers are written with the region of the system', () {
    expect(
      _found(
        RegExp(
          r"\bDateFormat(?:\.\w+)?\(\s*(?!'yyyy-)"
          r'|\bNumberFormat\.\w+\(\s*(?:locale:\s*)?l\.localeName',
        ),
      ),
      isEmpty,
    );
    // An hour put together by hand.
    expect([
      for (final found in _found(RegExp(r'\.(?:hour|minute)\)?\}')))
        if (!found.startsWith('lib/core/save_file.dart')) found,
    ], isEmpty);
  });
}
