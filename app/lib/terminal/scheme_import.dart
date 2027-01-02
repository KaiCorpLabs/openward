// Terminal schemes from other terminals' files: iTerm2's `.itermcolors`
// (a property list) and Ghostty's theme files (`key = value` lines).

import 'dart:ui';

import '../core/palette.dart';
import '../core/schemes.dart';

/// The scheme in a file of either kind, or null if it is neither (or has
/// no background and foreground). It is called as the file, or [unnamed] if
/// that says nothing. One of [others] with the same name is what it was
/// before, and it takes its place.
TerminalScheme? parseScheme(
  String fileName,
  String content, {
  required String unnamed,
  Iterable<TerminalScheme> others = const [],
}) {
  final base = fileName.split(RegExp(r'[\\/]')).last;
  final dot = base.lastIndexOf('.');
  final stem = (dot > 0 ? base.substring(0, dot) : base).trim();
  final name = stem.isEmpty ? unnamed : stem;
  final palette = content.contains('<plist') || base.endsWith('.itermcolors')
      ? parseItermColors(content)
      : parseGhosttyTheme(content);
  if (palette == null) return null;
  return TerminalScheme(_idFor(name, others), name, palette);
}

/// What the hosts and themes that use it call a scheme: what the one of the
/// same name had, or else its name with only letters and digits, of any
/// alphabet. Another name that comes to the same gets a number: it would
/// take the place, and the hosts, of one that has nothing to do with it.
String _idFor(String name, Iterable<TerminalScheme> others) {
  final lower = name.toLowerCase();
  for (final s in others) {
    if (s.name.toLowerCase() == lower) return s.id;
  }
  final base =
      'custom:${lower.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')}';
  var id = base;
  for (var n = 2; others.any((s) => s.id == id); n++) {
    id = '$base-$n';
  }
  return id;
}

/// xterm's colors, for entries a file leaves out.
const _xterm = [
  '#000000', '#CD0000', '#00CD00', '#CDCD00', //
  '#0000EE', '#CD00CD', '#00CDCD', '#E5E5E5',
  '#7F7F7F', '#FF0000', '#00FF00', '#FFFF00',
  '#5C5CFF', '#FF00FF', '#00FFFF', '#FFFFFF',
];

/// An iTerm2 color preset. Components are taken as sRGB whatever color
/// space the file names: close enough for terminal colors.
TermPalette? parseItermColors(String xml) {
  Color? color(String key) {
    final block = RegExp(
      '<key>\\s*${RegExp.escape(key)}\\s*</key>\\s*<dict>(.*?)</dict>',
      dotAll: true,
    ).firstMatch(xml);
    if (block == null) return null;
    double? component(String name) {
      final m = RegExp(
        '<key>\\s*$name Component\\s*</key>\\s*<(?:real|integer)>\\s*([-0-9.eE+]+)\\s*</',
      ).firstMatch(block[1]!);
      return m == null ? null : double.tryParse(m[1]!);
    }

    final r = component('Red'), g = component('Green'), b = component('Blue');
    if (r == null || g == null || b == null) return null;
    int byte(double v) => (v.clamp(0, 1) * 255).round();
    return Color.fromARGB(255, byte(r), byte(g), byte(b));
  }

  final bg = color('Background Color');
  final fg = color('Foreground Color');
  if (bg == null || fg == null) return null;
  final cursor = color('Cursor Color');
  final selection = color('Selection Color');
  return TermPalette.hex(
    foreground: TermPalette.toHex(fg),
    background: TermPalette.toHex(bg),
    cursor: cursor == null ? null : TermPalette.toHex(cursor),
    selection: selection == null ? null : TermPalette.toHex(selection),
    ansi: [
      for (var i = 0; i < 16; i++)
        switch (color('Ansi $i Color')) {
          final c? => TermPalette.toHex(c),
          null => _xterm[i],
        },
    ],
  );
}

/// A Ghostty theme: `background`, `foreground`, `cursor-color`,
/// `selection-background` and `palette = N=#rrggbb` lines.
TermPalette? parseGhosttyTheme(String text) {
  final values = <String, String>{};
  final ansi = List<String>.of(_xterm);
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    if (key == 'palette') {
      final inner = value.indexOf('=');
      final index = int.tryParse(value.substring(0, inner < 0 ? 0 : inner));
      final color = inner < 0
          ? null
          : TermPalette.parseHex(value.substring(inner + 1));
      if (index != null && index >= 0 && index < 16 && color != null) {
        ansi[index] = TermPalette.toHex(color);
      }
    } else {
      values[key] = value;
    }
  }
  String? hex(String key) {
    final c = values[key] == null ? null : TermPalette.parseHex(values[key]!);
    return c == null ? null : TermPalette.toHex(c);
  }

  final bg = hex('background'), fg = hex('foreground');
  if (bg == null || fg == null) return null;
  return TermPalette.hex(
    foreground: fg,
    background: bg,
    cursor: hex('cursor-color'),
    selection: hex('selection-background'),
    ansi: ansi,
  );
}
