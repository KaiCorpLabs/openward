// The brand's SVGs (assets/brand/vaelik), to compare with what the app
// draws.

import 'dart:io';
import 'dart:ui';

import 'package:vaelik/ui/svg_path.dart';

String brandSvg(String name) =>
    File('../assets/brand/vaelik/svg/$name.svg').readAsStringSync();

/// The filled paths of one, from back to front.
List<(String, Color)> brandPaths(String name) => [
  for (final m in RegExp(
    '<path d="([^"]+)" fill="#([0-9A-F]{6})"',
  ).allMatches(brandSvg(name)))
    (m[1]!, Color(0xFF000000 | int.parse(m[2]!, radix: 16))),
];

/// Where a path of straight lines is.
Rect outlineOf(String d) => parseSvgPath(d).getBounds();
