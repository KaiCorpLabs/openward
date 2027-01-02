// What a paste really holds, before it is sent: control characters, the
// ones that turn text around (bidi) and the ones that show nothing, which a
// terminal would obey without showing them, made visible. And what a
// file's name hides: the same, which can dress `fdp.exe` as `exe.pdf`.

import 'package:flutter/painting.dart';

/// The names of the invisible characters that change what text says.
const _named = {
  0x00AD: 'SHY',
  0x034F: 'CGJ',
  0x061C: 'ALM',
  0x115F: 'HCF',
  0x1160: 'HJF',
  0x180E: 'MVS',
  0x200B: 'ZWSP',
  0x200C: 'ZWNJ',
  0x200D: 'ZWJ',
  0x200E: 'LRM',
  0x200F: 'RLM',
  0x202A: 'LRE',
  0x202B: 'RLE',
  0x202C: 'PDF',
  0x202D: 'LRO',
  0x202E: 'RLO',
  0x2028: 'LS',
  0x2029: 'PS',
  0x2060: 'WJ',
  0x2066: 'LRI',
  0x2067: 'RLI',
  0x2068: 'FSI',
  0x2069: 'PDI',
  0x3164: 'HF',
  0xFEFF: 'BOM',
  0xFFF9: 'IAA',
  0xFFFA: 'IAS',
  0xFFFB: 'IAT',
};

/// The rest that show nothing, without a name anyone knows: they go by their
/// number. Fillers, invisible operators, old format controls, those of
/// musical notation and shorthand, and the tags, which can spell a whole
/// hidden text. Not the variation selectors: they say how the character
/// before them looks (⚠️), and are in ordinary text.
const _unnamed = [
  (0x17B4, 0x17B5),
  (0x2061, 0x2065),
  (0x206A, 0x206F),
  (0xFFA0, 0xFFA0),
  (0xFFF0, 0xFFF8),
  (0x1BCA0, 0x1BCA3),
  (0x1D173, 0x1D17A),
  (0xE0000, 0xE00FF),
];

/// How `rune` shows when it would not: a control picture (␛) or its name
/// (⟨RLO⟩); null for what shows as itself. Line breaks and tabs are text
/// unless not [lines] (a name, all on one line).
String? visibleForm(int rune, {bool lines = true}) {
  if (lines && (rune == 0x0A || rune == 0x09)) return null;
  if (rune < 0x20) return String.fromCharCode(0x2400 + rune);
  if (rune == 0x7F) return '␡';
  if (rune < 0x80) return null;
  if (_named[rune] case final name?) return '⟨$name⟩';
  final hidden =
      rune < 0xA0 || _unnamed.any((r) => rune >= r.$1 && rune <= r.$2);
  return hidden
      ? '⟨U+${rune.toRadixString(16).toUpperCase().padLeft(4, '0')}⟩'
      : null;
}

/// `text` with what would not show marked in `mark`. `hidden` is told
/// whether there was any.
TextSpan visibleText(
  String text, {
  required TextStyle style,
  required TextStyle mark,
  void Function(bool hidden)? hidden,
  bool lines = true,
}) {
  final spans = <TextSpan>[];
  final plain = StringBuffer();
  var any = false;
  void flush() {
    if (plain.isEmpty) return;
    spans.add(TextSpan(text: plain.toString()));
    plain.clear();
  }

  for (final rune in text.runes) {
    final shown = visibleForm(rune, lines: lines);
    if (shown == null) {
      plain.writeCharCode(rune);
      continue;
    }
    any = true;
    flush();
    spans.add(TextSpan(text: shown, style: mark));
  }
  flush();
  hidden?.call(any);
  return TextSpan(style: style, children: spans);
}

/// Whether `text` holds anything [visibleText] would mark.
bool hasHidden(String text, {bool lines = true}) =>
    text.runes.any((r) => visibleForm(r, lines: lines) != null);

/// A name with what it hides written out, for a line of plain text (a
/// dialog's title): `factura⟨RLO⟩fdp.exe`.
String visibleName(String name) {
  final out = StringBuffer();
  for (final rune in name.runes) {
    final shown = visibleForm(rune, lines: false);
    shown == null ? out.writeCharCode(rune) : out.write(shown);
  }
  return out.toString();
}
