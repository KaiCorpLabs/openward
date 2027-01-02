// Draws the app's icons from the brand's SVGs (assets/brand/vaelik).
// From app/: fvm flutter test --no-pub tool/make_icons.dart
// Desktop (macOS, Windows, Linux) and phones (iOS AppIcon, Android launcher
// and notification). What goes where: ../../assets/brand/vaelik/README.md.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/svg_path.dart';

const _svg = '../assets/brand/vaelik/svg';
const _sizes = [16, 24, 32, 48, 64, 128, 256, 512, 1024];
const _macSizes = [16, 32, 64, 128, 256, 512, 1024];
const _icoSizes = [16, 24, 32, 48, 64, 128, 256];
// Besides linux/vaelik.png, which the package also carries as the 512 one.
const _linuxSizes = [48, 128, 256];

const _graphite = Color(0xFF12161B);
const _bone = Color(0xFFF3F0EA);

/// The paths of one SVG of the symbol, on its 1024-unit canvas.
class _Symbol {
  _Symbol(this.paths);

  factory _Symbol.read(String name) {
    final text = File('$_svg/$name.svg').readAsStringSync();
    final paths = [
      for (final m in RegExp(
        '<path d="([^"]+)" fill="#([0-9A-F]{6})"/>',
      ).allMatches(text))
        (parseSvgPath(m[1]!), Color(0xFF000000 | int.parse(m[2]!, radix: 16))),
    ];
    if (!text.contains('viewBox="0 0 1024 1024"') || paths.length != 2) {
      throw FormatException('Expected the V and its prompt', name);
    }
    return _Symbol(paths);
  }

  final List<(Path, Color)> paths;

  Rect get bounds =>
      paths[0].$1.getBounds().expandToInclude(paths[1].$1.getBounds());

  /// With `from` of its canvas on `to`; all in `color`, if given.
  void paint(Canvas c, Rect from, Rect to, {Color? color}) {
    c
      ..save()
      ..translate(to.left, to.top)
      ..scale(to.width / from.width)
      ..translate(-from.left, -from.top);
    for (final (path, own) in paths) {
      c.drawPath(path, Paint()..color = color ?? own);
    }
    c.restore();
  }
}

/// The symbol in the colors of a background, which has a drawing of its own
/// for little room: without it the prompt closes.
class _Artwork {
  _Artwork(String colors, this.background)
    : _normal = _Symbol.read('simbolo-$colors'),
      _small = _Symbol.read('simbolo-$colors-pequeno');

  final _Symbol _normal;
  final _Symbol _small;
  final Color background;

  static bool tight(int size) => size <= 48;

  _Symbol at(int size) => tight(size) ? _small : _normal;
}

const _canvas = Rect.fromLTWH(0, 0, 1024, 1024);

void _paint(Canvas c, _Artwork art, int size) {
  c.scale(size / 1024);
  // The macOS grid: 824 px body, 100 px inset. macOS does not mask it for
  // us.
  const body = Rect.fromLTWH(100, 100, 824, 824);
  final tile = RRect.fromRectAndRadius(body, const Radius.circular(185));
  if (size >= 64) {
    c.drawRRect(
      tile.shift(const Offset(0, 10)),
      Paint()
        ..color = const Color(0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );
  }
  c.drawRRect(tile, Paint()..color = art.background);
  // The symbol's canvas takes 92 % of the tile, as in the approved sheet; with
  // few pixels it takes some of the margin.
  final side = body.width * (_Artwork.tight(size) ? 1.06 : 0.92);
  art
      .at(size)
      .paint(
        c,
        _canvas,
        Rect.fromCenter(center: body.center, width: side, height: side),
      );
}

Future<Uint8List> _png(_Artwork art, int size) {
  final recorder = ui.PictureRecorder();
  _paint(Canvas(recorder), art, size);
  return _render(recorder, size);
}

/// An .ico whose entries are PNGs (Windows Vista and later).
Uint8List _ico(Map<int, Uint8List> pngs) {
  final header = BytesBuilder();
  final images = BytesBuilder();
  final data = ByteData(6)
    ..setUint16(0, 0, Endian.little)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, pngs.length, Endian.little);
  header.add(data.buffer.asUint8List());
  var offset = 6 + 16 * pngs.length;
  for (final MapEntry(key: size, value: png) in pngs.entries) {
    final entry = ByteData(16)
      ..setUint8(0, size == 256 ? 0 : size)
      ..setUint8(1, size == 256 ? 0 : size)
      ..setUint16(4, 1, Endian.little)
      ..setUint16(6, 32, Endian.little)
      ..setUint32(8, png.length, Endian.little)
      ..setUint32(12, offset, Endian.little);
    header.add(entry.buffer.asUint8List());
    images.add(png);
    offset += png.length;
  }
  return Uint8List.fromList([...header.takeBytes(), ...images.takeBytes()]);
}

Future<void> _write(String path, Uint8List bytes) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes);
}

Future<void> _icns(String appearance, Map<int, Uint8List> pngs) async {
  // This is a local inspection export. Xcode builds the app's AppIcon.icns
  // from AppIcon.appiconset; it does not consume this file.
  if (!Platform.isMacOS) return;
  final iconset = 'build/branding/vaelik-$appearance.iconset';
  for (final size in [16, 32, 128, 256, 512]) {
    await _write('$iconset/icon_${size}x$size.png', pngs[size]!);
    await _write('$iconset/icon_${size}x$size@2x.png', pngs[size * 2]!);
  }
  final result = await Process.run('iconutil', [
    '--convert',
    'icns',
    '--output',
    'build/branding/vaelik-$appearance.icns',
    iconset,
  ]);
  if (result.exitCode != 0) {
    throw StateError('iconutil failed: ${result.stderr}');
  }
}

/// iOS: full bleed (iOS rounds it), as each slot of AppIcon.appiconset asks,
/// and without an alpha channel, which the App Store does not take.
Future<Uint8List> _iosPng(_Artwork art, int size) async {
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder)
    ..scale(size / 1024)
    ..drawColor(art.background, BlendMode.srcOver);
  art.at(size).paint(c, _canvas, _canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  picture.dispose();
  final rgba = (await image.toByteData())!;
  image.dispose();
  return _rgbPng(rgba, size);
}

/// A square PNG of the red, green and blue of `rgba`.
Uint8List _rgbPng(ByteData rgba, int size) {
  final rows = BytesBuilder();
  for (var y = 0; y < size; y++) {
    rows.addByte(0); // The row as it is, without a filter.
    for (var x = 0; x < size; x++) {
      for (var i = 0; i < 3; i++) {
        rows.addByte(rgba.getUint8((y * size + x) * 4 + i));
      }
    }
  }
  final header = ByteData(13)
    ..setUint32(0, size)
    ..setUint32(4, size)
    ..setUint8(8, 8) // Bits for each color.
    ..setUint8(9, 2); // Red, green and blue.
  return Uint8List.fromList([
    ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    ..._chunk('IHDR', header.buffer.asUint8List()),
    ..._chunk('IDAT', ZLibCodec(level: 9).encode(rows.takeBytes())),
    ..._chunk('IEND', const []),
  ]);
}

List<int> _chunk(String type, List<int> data) {
  final body = [...ascii.encode(type), ...data];
  var crc = 0xFFFFFFFF;
  for (final byte in body) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc.isOdd ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  List<int> word(int v) => [
    for (final s in [24, 16, 8, 0]) v >> s & 0xFF,
  ];
  return [...word(data.length), ...body, ...word(crc ^ 0xFFFFFFFF)];
}

/// Android's adaptive icon: the symbol alone, on a 108 dp canvas whose
/// middle 66 dp the launcher always shows; the background is a color.
Future<Uint8List> _androidForeground(
  _Symbol symbol,
  int size, {
  Color? color,
}) async {
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder)..scale(size / 108);
  // The tips of its ears are the farthest from the middle, 455 of the 1024
  // units: on 64 dp, 28 of the 33 that are safe, with room in a circle.
  symbol.paint(c, _canvas, const Rect.fromLTWH(22, 22, 64, 64), color: color);
  return _render(recorder, size);
}

/// Android's notification icon: the symbol's silhouette, in white. The
/// status bar only looks at the alpha and paints its own color.
Future<Uint8List> _androidStatus(_Symbol symbol, int size) async {
  final box = symbol.bounds;
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder)..scale(size / 24);
  // 22 of the 24 dp, as Android asks.
  final fitted = applyBoxFit(BoxFit.contain, box.size, const Size(22, 22));
  symbol.paint(
    c,
    box,
    Alignment.center.inscribe(
      fitted.destination,
      const Rect.fromLTWH(1, 1, 22, 22),
    ),
    color: const Color(0xFFFFFFFF),
  );
  return _render(recorder, size);
}

Future<Uint8List> _render(ui.PictureRecorder recorder, int size) async {
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Android densities: the legacy 48 dp icon and the 108 dp adaptive layer.
const _androidDensities = {
  'mdpi': 1.0,
  'hdpi': 1.5,
  'xhdpi': 2.0,
  'xxhdpi': 3.0,
  'xxxhdpi': 4.0,
};

Future<void> _phones() async {
  final art = _Artwork('oscuro', _graphite);
  const ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
  final slots =
      (jsonDecode(await File('$ios/Contents.json').readAsString())
              as Map<String, dynamic>)['images']
          as List<dynamic>;
  for (final slot in slots.cast<Map<String, dynamic>>()) {
    final points = double.parse((slot['size'] as String).split('x').first);
    final scale = double.parse((slot['scale'] as String).replaceAll('x', ''));
    final size = (points * scale).round();
    await _write('$ios/${slot['filename']}', await _iosPng(art, size));
  }
  const res = 'android/app/src/main/res';
  for (final MapEntry(key: density, value: k) in _androidDensities.entries) {
    await _write(
      '$res/mipmap-$density/ic_launcher.png',
      await _png(art, (48 * k).round()),
    );
    await _write(
      '$res/mipmap-$density/ic_launcher_foreground.png',
      await _androidForeground(art._normal, (108 * k).round()),
    );
    // Android 13 tints it: only its shape counts.
    await _write(
      '$res/mipmap-$density/ic_launcher_monochrome.png',
      await _androidForeground(
        art._normal,
        (108 * k).round(),
        color: const Color(0xFF000000),
      ),
    );
    // 24 dp is little room on every screen.
    await _write(
      '$res/drawable-$density/ic_stat_vaelik.png',
      await _androidStatus(art._small, (24 * k).round()),
    );
  }
}

void main() {
  test("the desktop's icons", () async {
    for (final (appearance, art) in [
      ('dark', _Artwork('oscuro', _graphite)),
      ('light', _Artwork('claro', _bone)),
    ]) {
      final pngs = <int, Uint8List>{};
      for (final size in _sizes) {
        final png = await _png(art, size);
        pngs[size] = png;
        await _write('build/branding/$appearance/app_icon_$size.png', png);
      }
      final ico = _ico({for (final size in _icoSizes) size: pngs[size]!});
      await _write('build/branding/vaelik-$appearance.ico', ico);
      await _icns(appearance, pngs);
      // Graphite is the app's on every desktop platform. Light is only an
      // export: the icon does not change with the system's appearance.
      if (appearance == 'dark') {
        const mac = 'macos/Runner/Assets.xcassets/AppIcon.appiconset';
        for (final size in _macSizes) {
          await _write('$mac/app_icon_$size.png', pngs[size]!);
        }
        await _write('windows/runner/resources/app_icon.ico', ico);
        await _write('linux/vaelik.png', pngs[512]!);
        for (final size in _linuxSizes) {
          await _write(
            'linux/icons/hicolor/${size}x$size/apps/com.hesperialabs.vaelik.png',
            pngs[size]!,
          );
        }
      }
    }
  });

  test("the phones' icons", _phones);
}
