import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations_en.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/window/shortcut_table.dart';
import 'package:vaelik/window/shortcuts.dart';

List<String> _keys(List<ShortcutGroup> groups) => [
  for (final g in groups)
    for (final r in g.rows) ...r.keys,
];

void main() {
  /// The sheet in each language and platform: the keys as that keyboard
  /// and that language name them.
  test('the shortcuts, named as each keyboard and language do', () {
    final es = AppLocalizationsEs(), en = AppLocalizationsEn();
    final mac = _keys(shortcutGroups(es, apple: true)).join(' ');
    expect(mac, isNot(contains('Ctrl')));
    expect(mac, isNot(contains('Mayús')));
    final esOther = _keys(shortcutGroups(es, apple: false)).join(' ');
    for (final apple in ['⌘', '⌥', '⌫', '⇧', 'Shift', 'Del ']) {
      expect(esOther, isNot(contains(apple)), reason: apple);
    }
    expect(esOther, contains('Ctrl+Mayús+'));
    expect(esOther, contains('Retroceso'));
    final enOther = _keys(shortcutGroups(en, apple: false)).join(' ');
    for (final word in ['Mayús', 'Supr', 'Retroceso', '⌘']) {
      expect(enOther, isNot(contains(word)), reason: word);
    }
  });

  test('every shortcut of the window is on the sheet', () {
    final es = AppLocalizationsEs();
    for (final mac in [true, false]) {
      final sheet = _keys(shortcutGroups(es, apple: mac));
      for (final shortcut in AppShortcut.values) {
        // On one line, the four.
        if (shortcut.name.startsWith('focus')) continue;
        expect(
          sheet,
          containsAll(shortcut.labels(es, apple: mac)),
          reason: '${shortcut.name}, mac: $mac',
        );
      }
    }
  });

  /// One model: no screen writes a shortcut of its own that skips it.
  test('no shortcut is written by hand outside the model', () {
    final banned = {
      "'Ctrl+Shift": 'use l.ctrlShiftPrefix',
      '⇧⌘': '⌘ first, as everywhere in the app',
      "'Supr'": 'use l.keyDelete',
      "'Del'": 'use l.keyDelete',
      '+⌫': 'use l.keyBackspace',
    };
    // A whole label: «⌘» alone is a key to hold.
    final byHand = RegExp(r"'(⌘[^'⌫]|Ctrl\+)");
    // The table itself, and keys that only work in one place.
    const own = [
      '/window/shortcut_table.dart',
      '/window/shortcuts.dart',
      '/sftp/',
      '/welcome/whats_new.dart',
    ];
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      // As the code writes paths: Windows lists `lib\l10n`.
      final path = f.path.replaceAll(r'\', '/');
      if (f is! File || !path.endsWith('.dart')) continue;
      if (path.contains('/l10n/') || path.contains('/src/rust/')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.trimLeft().startsWith('//')) continue;
        for (final MapEntry(key: bad, value: why) in banned.entries) {
          if (line.contains(bad)) found.add('$path:${i + 1}: $bad ($why)');
        }
        if (byHand.hasMatch(line) && !own.any(path.contains)) {
          found.add('$path:${i + 1}: ${line.trim()} (use AppShortcut)');
        }
      }
    }
    expect(found, isEmpty, reason: found.join('\n'));
  });
}
