import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import 'tokens.dart';
import 'vigia_art.dart';
import 'vigia_controls.dart';
export 'environment.dart' show EnvironmentName;
export '../core/host_address.dart' show destinationOf;

/// Desktop library rows are made of one-line labels and known controls.
/// Expose their height to the sliver so dragging the scrollbar does not
/// instantiate every intervening host. Round each line up independently.
class HostTileMetrics {
  HostTileMetrics(BuildContext context)
    : scaler = MediaQuery.textScalerOf(context);

  final TextScaler scaler;
  static const lineHeight = 1.35;
  static const coverRatio = 3.25;
  static const inlineEnvironment = 495;
  static const smallPortrait = 408;

  double _line(double size) => (scaler.scale(size) * lineHeight).ceilToDouble();

  double get favorite {
    final title = _line(OwText.heading) + OwSpace.s1 + _line(OwText.small);
    return OwSpace.s8 * 3 + math.max(OwSpace.s24, title) + _line(OwText.body);
  }

  double get group =>
      OwSpace.s7 + OwSpace.s3 + math.max(OwSpace.s10, _line(OwText.lead));

  double row(double width, {required bool environment}) {
    final logical = width / scaler.scale(1);
    final portrait = logical < smallPortrait ? 40.0 : 46.0;
    final title = _line(OwText.title) + OwSpace.s2 + _line(OwText.small);
    final extra = environment && logical <= inlineEnvironment
        ? OwSpace.s2 + _line(OwText.small)
        : 0.0;
    return OwSpace.s7 * 2 + OwSpace.s1 + math.max(portrait, title + extra);
  }

  double card(double width) {
    final body =
        OwSpace.s6 +
        _line(OwText.heading) +
        OwSpace.s2 +
        _line(OwText.small) +
        OwSpace.s3 +
        OwSize.control(OwSpace.s16) +
        OwSpace.s4;
    return (width / coverRatio + body).ceilToDouble();
  }
}

/// Artwork is a device setting, independent of labels or imported aliases.
/// A local preference should not disclose the host or the UUID's timestamp.
String _artKey(String id) =>
    sha256.convert(utf8.encode('vaelik/art/1/$id')).toString();

Landscape defaultScene(HostView host) {
  final env = host.environment;
  return switch (env?.color) {
    'red' => Landscape.summit,
    'blue' => Landscape.beacon,
    'orange' || 'yellow' => Landscape.sunset,
    'green' => Landscape.island,
    'violet'
        when const {
          'personal',
          'pers',
          'priv',
        }.contains(env?.name.toLowerCase()) =>
      Landscape.island,
    'violet' || 'pink' => Landscape.observatory,
    'gray' => Landscape.ice,
    _ =>
      Landscape.values[host.id.codeUnits.fold<int>(
            0,
            (n, byte) => (31 * n + byte) % 65521,
          ) %
          Landscape.values.length],
  };
}

String landscapeName(AppLocalizations l, Landscape scene) => switch (scene) {
  Landscape.summit => l.vigiaLandscapeSummit,
  Landscape.beacon => l.vigiaLandscapeBeacon,
  Landscape.sunset => l.vigiaLandscapeSunset,
  Landscape.observatory => l.vigiaLandscapeObservatory,
  Landscape.island => l.vigiaLandscapeIsland,
  Landscape.ice => l.vigiaLandscapeIce,
};

String? _customScene(WidgetRef ref, String id) {
  final key = _artKey(id);
  return ref.watch(settingsProvider.select((s) => s.landscapes[key]));
}

class HostLandscape extends ConsumerWidget {
  const HostLandscape(this.host, {super.key});
  final HostView host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final override = _customScene(ref, host.id);
    final scene =
        Landscape.values.where((s) => s.name == override).firstOrNull ??
        defaultScene(host);
    return LandscapeImage(scene);
  }
}

class HostPortrait extends StatelessWidget {
  const HostPortrait(
    this.host, {
    super.key,
    this.size = 46,
    this.active = false,
  });
  final HostView host;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(
              size < 36 ? ow.shape.radius : ow.shape.row,
            ),
            child: HostLandscape(host),
          ),
          if (active)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                padding: const EdgeInsets.all(OwSpace.s1),
                decoration: BoxDecoration(
                  color: ow.colors.surface,
                  shape: BoxShape.circle,
                ),
                child: const VigiaDot(),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> chooseLandscape(BuildContext context, HostView host) =>
    showDialog<void>(context: context, builder: (_) => _LandscapeDialog(host));

class _LandscapeDialog extends ConsumerWidget {
  const _LandscapeDialog(this.host);
  final HostView host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final custom = _customScene(ref, host.id);
    void choose(Landscape? scene) {
      final key = _artKey(host.id);
      ref.read(settingsProvider.notifier).update((s) {
        final next = {...s.landscapes}..remove(key);
        if (scene != null) next[key] = scene.name;
        return s.copyWith(landscapes: next);
      });
      Navigator.of(context).pop();
    }

    return AlertDialog(
      title: Text(l.vigiaHostImage),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                host.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.textMuted),
              ),
              const SizedBox(height: OwSpace.s6),
              LayoutBuilder(
                builder: (context, box) {
                  final columns = box.maxWidth < 290
                      ? 1
                      : box.maxWidth < 420
                      ? 2
                      : 3;
                  return Wrap(
                    spacing: OwSpace.s5,
                    runSpacing: OwSpace.s5,
                    children: [
                      for (final scene in Landscape.values)
                        SizedBox(
                          width:
                              (box.maxWidth - (columns - 1) * OwSpace.s5) /
                              columns,
                          child: VigiaTile(
                            key: ValueKey('vigia.landscape.${scene.name}'),
                            onTap: () => choose(scene),
                            selected: custom == scene.name,
                            border: custom == scene.name ? c.accent : c.outline,
                            clip: true,
                            child: Column(
                              children: [
                                AspectRatio(
                                  aspectRatio: 1.8,
                                  child: LandscapeImage(scene),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(OwSpace.s4),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          landscapeName(l, scene),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (custom == scene.name)
                                        VigiaIcon(
                                          Glyph.check,
                                          color: c.accentText,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: OwSpace.s6),
              VigiaButton(
                l.vigiaAutoImage,
                icon: custom == null ? Glyph.check : Glyph.rotateCcw,
                tone: VigiaTone.quiet,
                onPressed: () => choose(null),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.cancel),
        ),
      ],
    );
  }
}
