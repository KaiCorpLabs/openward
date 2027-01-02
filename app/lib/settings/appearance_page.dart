import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/palette.dart';
import '../core/schemes.dart';
import '../core/settings.dart';
import '../l10n/formats.dart';
import '../l10n/l10n.dart';
import '../terminal/scheme_import.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart' show showAnswerNotice, showPlainErrorNotice;
import '../ui/page.dart';
import '../ui/themes.dart';
import '../ui/vigia.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';

/// Fonts offered for the interface; null keeps the theme's, '' is the
/// system's.
const _uiFonts = [
  'IBM Plex Sans',
  'Instrument Sans',
  'JetBrains Mono',
  'IBM Plex Mono',
  'Martian Mono',
  'Share Tech Mono',
];
const _terminalFonts = [
  'JetBrains Mono',
  'IBM Plex Mono',
  'Martian Mono',
  'Share Tech Mono',
  'VT323',
];

/// A contrast ratio as the language writes decimals: 4,5 or 4.5.
String _ratio(AppLocalizations l, double value) => formatDecimal(l, value, 1);

/// A theme's name as the gallery shows it: «Nativo (oscuro)».
String themeName(AppLocalizations l, OwTheme t) {
  final family = OwThemes.familyOf(t);
  if (family.light == null || family.dark == null) return family.name;
  return l.themeVariant(
    family.name,
    t.colors.dark ? l.variantDark : l.variantLight,
  );
}

/// Ajustes › Apariencia: which themes, their layers, and what helps to
/// read them.
class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final preview = _Preview(theme: context.ow);
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth >
            (Vigia.of(context)
                ? MediaQuery.textScalerOf(context).scale(900)
                : 900);
        final form = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel(l.theme),
            const SizedBox(height: 10),
            const _ThemeChoice(),
            const SizedBox(height: 28),
            const _Layers(),
            const SizedBox(height: 28),
            SectionLabel(l.accessibility),
            const SizedBox(height: 4),
            const _Accessibility(),
          ],
        );
        if (!box.hasBoundedHeight) {
          if (!wide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [preview, const SizedBox(height: 24), form],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: form),
              const SizedBox(width: 28),
              SizedBox(width: 320, child: preview),
            ],
          );
        }
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    0,
                    OwSpace.s10,
                    0,
                    OwSpace.s12,
                  ),
                  child: form,
                ),
              ),
              const SizedBox(width: 28),
              SizedBox(
                width: 320,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    0,
                    OwSpace.s10,
                    0,
                    OwSpace.s12,
                  ),
                  child: preview,
                ),
              ),
            ],
          );
        }
        final maxPreview = (box.maxHeight * 0.42).clamp(140.0, 340.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s10),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxPreview),
                child: SingleChildScrollView(child: preview),
              ),
            ),
            const SizedBox(height: OwSpace.s6),
            Divider(height: 1, color: context.ow.colors.border),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  0,
                  OwSpace.s8,
                  0,
                  OwSpace.s12,
                ),
                child: form,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Light, dark or the system's, and the gallery: the themes for light or
/// those for dark, as its selector says.
class _ThemeChoice extends ConsumerStatefulWidget {
  const _ThemeChoice();

  @override
  ConsumerState<_ThemeChoice> createState() => _ThemeChoiceState();
}

class _ThemeChoiceState extends ConsumerState<_ThemeChoice> {
  /// Which theme the gallery chooses; null for the one on screen.
  Brightness? _slot;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final l = context.l10n;
    // As MaterialApp chooses, and not by the colors on screen: a theme for
    // dark may wear those of a light one.
    final now = switch (s.theme) {
      ThemeChoice.light => Brightness.light,
      ThemeChoice.dark => Brightness.dark,
      ThemeChoice.system => MediaQuery.platformBrightnessOf(context),
    };
    final slot = _slot ?? now;
    final light = slot == Brightness.light;
    // With another mode the gallery goes back to what is on screen.
    ref.listen(
      settingsProvider.select((s) => s.theme),
      (_, _) => setState(() => _slot = null),
    );
    // By the theme in use: a setting may name a family that is not here (an
    // older one, or one written by hand).
    final chosen = resolveTheme(s, slot).id;

    // With a fixed mode only one of the two themes is ever seen: choosing
    // the other changes the mode too.
    void pick(ThemeFamily f) => notifier.update((s) {
      final next = light
          ? s.copyWith(lightTheme: f.id)
          : s.copyWith(darkTheme: f.id);
      return s.theme == ThemeChoice.system
          ? next
          : next.copyWith(theme: light ? ThemeChoice.light : ThemeChoice.dark);
    });

    // Why choosing a theme here would change nothing on screen.
    final notice = s.systemContrast && MediaQuery.highContrastOf(context)
        ? l.themeSystemContrast
        : slot == now || s.theme != ThemeChoice.system
        ? null
        : light
        ? l.themeSlotHiddenLight
        : l.themeSlotHiddenDark;

    // Large text makes them wider than a narrow window.
    Widget start(Widget selector) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: selector,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        start(
          SegmentedButton<ThemeChoice>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: ThemeChoice.system,
                label: Text(l.themeSystem),
              ),
              ButtonSegment(
                value: ThemeChoice.light,
                label: Text(l.themeLight),
              ),
              ButtonSegment(value: ThemeChoice.dark, label: Text(l.themeDark)),
            ],
            selected: {s.theme},
            onSelectionChanged: (v) =>
                notifier.update((s) => s.copyWith(theme: v.single)),
          ),
        ),
        const SizedBox(height: OwSpace.s8),
        start(
          SegmentedButton<Brightness>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: Brightness.light,
                label: Text(
                  l.themeForLight,
                  key: const ValueKey('theme.slot.light'),
                ),
              ),
              ButtonSegment(
                value: Brightness.dark,
                label: Text(
                  l.themeForDark,
                  key: const ValueKey('theme.slot.dark'),
                ),
              ),
            ],
            selected: {slot},
            onSelectionChanged: (v) => setState(() => _slot = v.single),
          ),
        ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(top: OwSpace.s3),
            child: Semantics(
              liveRegion: true,
              child: Text(
                notice,
                key: const ValueKey('theme.notice'),
                style: TextStyle(
                  fontSize: OwText.small,
                  color: context.ow.colors.textMuted,
                ),
              ),
            ),
          ),
        const SizedBox(height: OwSpace.s6),
        Wrap(
          spacing: OwSpace.s5,
          runSpacing: OwSpace.s5,
          children: [
            for (final f in OwThemes.families)
              if (f.variant(slot) case final theme?)
                _FamilyCard(
                  family: f,
                  theme: Vigia.of(context)
                      ? vigiaTheme(theme, const Settings())
                      : theme,
                  current: theme.id == chosen,
                  onTap: () => pick(f),
                ),
          ],
        ),
      ],
    );
  }
}

class _FamilyCard extends StatelessWidget {
  const _FamilyCard({
    required this.family,
    required this.theme,
    required this.current,
    required this.onTap,
  });

  final ThemeFamily family;

  /// Its theme for the brightness being chosen.
  final OwTheme theme;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    return Semantics(
      button: true,
      selected: current,
      label: family.name,
      child: InkWell(
        key: ValueKey('family.${family.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        child: Container(
          width: Vigia.of(context)
              ? MediaQuery.textScalerOf(context).scale(154).clamp(154.0, 255.0)
              : 134,
          padding: const EdgeInsets.all(OwSpace.s3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
            color: !Vigia.of(context)
                ? null
                : current
                ? c.accentSoft
                : c.raised,
            border: Border.all(
              color: current
                  ? c.accent
                  : (Vigia.of(context) ? c.outline : c.control),
              width: current || !Vigia.of(context) ? 2 : 1,
            ),
          ),
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 60,
                  child: OwCardPicture(
                    selected: current,
                    child: MiniWindow(theme: theme),
                  ),
                ),
                const SizedBox(height: OwSpace.s3),
                Text(
                  family.name,
                  style: const TextStyle(fontWeight: OwWeight.strong),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A theme's window in miniature: sidebar, terminal and three lines.
class MiniWindow extends StatelessWidget {
  const MiniWindow({super.key, required this.theme});

  final OwTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = theme.colors;
    final t = theme.terminal;
    Widget line(Color color, double width) => FractionallySizedBox(
      widthFactor: width,
      child: Container(height: 3, color: color),
    );
    final inset = theme.shape.insetTerminal;
    return ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(
          color: c.window,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(
            theme.shape.radius.clamp(0, 6).toDouble(),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(width: OwSpace.s12),
            Expanded(
              child: Container(
                margin: inset
                    ? const EdgeInsets.all(OwSpace.s2)
                    : EdgeInsets.zero,
                padding: const EdgeInsets.all(OwSpace.s3),
                decoration: BoxDecoration(
                  color: t.background,
                  borderRadius: BorderRadius.circular(
                    inset ? theme.shape.radiusSmall : 0,
                  ),
                  border: inset ? Border.all(color: c.border) : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line(t.ansi16[2], 0.6),
                    const SizedBox(height: 4),
                    line(t.foreground, 0.85),
                    const SizedBox(height: 4),
                    line(t.ansi16[4], 0.45),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The layers of the theme on screen: change one, keep the rest.
class _Layers extends ConsumerWidget {
  const _Layers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final base = OwThemes.all[ow.id]!;
    final o = s.overrides[ow.id] ?? const ThemeOverrides();
    final style = fieldTextStyle(context);
    void change(ThemeOverrides Function(ThemeOverrides) f) =>
        notifier.update((s) => s.withOverrides(ow.id, f));

    Widget field(String label, Widget control) => SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: c.textMuted)),
          const SizedBox(height: 4),
          control,
        ],
      ),
    );

    DropdownButton<String> themes(String? value, ValueChanged<String?> set) =>
        DropdownButton<String>(
          isExpanded: true,
          style: style,
          value: value ?? base.id,
          items: [
            for (final t in OwThemes.all.values)
              DropdownMenuItem(value: t.id, child: Text(themeName(l, t))),
          ],
          onChanged: (id) => set(id == base.id ? null : id),
        );

    DropdownButton<String> fonts(
      String? value,
      List<String> names,
      ValueChanged<String?> set,
    ) {
      const fromTheme = '\u0000theme';
      const other = '\u0000other';
      final custom = value != null && value.isNotEmpty && !names.contains(value)
          ? value
          : null;
      return DropdownButton<String>(
        isExpanded: true,
        style: style,
        value: value ?? fromTheme,
        items: [
          DropdownMenuItem(value: fromTheme, child: Text(l.fontFromTheme)),
          DropdownMenuItem(value: '', child: Text(l.fontSystem)),
          for (final n in [...names, ?custom])
            DropdownMenuItem(
              value: n,
              child: Text(n, style: style.copyWith(fontFamily: n)),
            ),
          DropdownMenuItem(value: other, child: Text(l.fontOther)),
        ],
        onChanged: (v) async {
          if (v == other) {
            final name = await _askFont(context);
            if (name != null) set(name);
          } else {
            set(v == fromTheme ? null : v);
          }
        },
      );
    }

    final schemes = [...knownSchemes, ...s.schemes];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: SectionLabel(l.customize(themeName(l, base)))),
            if (!o.isEmpty)
              TextButton(
                onPressed: () => notifier.update(
                  (s) => s.withOverrides(ow.id, (_) => const ThemeOverrides()),
                ),
                child: Text(l.resetTheme),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: OwSpace.s2, bottom: OwSpace.s6),
          child: Text(
            l.customizeHint,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
        ),
        Wrap(
          spacing: 14,
          runSpacing: 12,
          children: [
            field(
              l.uiColors,
              themes(
                o.colors,
                (id) => change((o) => o.copyWith(colors: () => id)),
              ),
            ),
            field(
              l.uiFont,
              fonts(
                o.uiFont,
                _uiFonts,
                (f) => change((o) => o.copyWith(uiFont: () => f)),
              ),
            ),
            field(
              l.shape,
              themes(
                o.shape,
                (id) => change((o) => o.copyWith(shape: () => id)),
              ),
            ),
            field(
              l.terminalFont,
              fonts(
                o.terminalFont,
                _terminalFonts,
                (f) => change((o) => o.copyWith(terminalFont: () => f)),
              ),
            ),
            field(
              l.fontSize,
              DropdownButton<double>(
                isExpanded: true,
                style: style,
                value: s.fontSize,
                items: [
                  for (final size in {...Settings.fontSizes, s.fontSize})
                    DropdownMenuItem(
                      value: size,
                      child: Text(l.pixels(size.round())),
                    ),
                ],
                onChanged: (v) =>
                    notifier.update((s) => s.copyWith(fontSize: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(l.terminalColors, style: TextStyle(color: c.textMuted)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<TerminalColors>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: TerminalColors.theme,
                  label: Text(l.terminalAsTheme),
                ),
                ButtonSegment(
                  value: TerminalColors.dark,
                  label: Text(l.terminalAlwaysDark),
                ),
                ButtonSegment(
                  value: TerminalColors.scheme,
                  label: Text(l.terminalScheme),
                ),
              ],
              selected: {o.terminal},
              onSelectionChanged: (v) => change(
                (o) => o.copyWith(
                  terminal: v.single,
                  scheme: v.single == TerminalColors.scheme && o.scheme == null
                      ? () => knownSchemes.first.id
                      : null,
                ),
              ),
            ),
            if (o.terminal == TerminalColors.scheme)
              SizedBox(
                width: 220,
                child: DropdownButton<String>(
                  key: const ValueKey('terminal.scheme'),
                  isExpanded: true,
                  style: style,
                  value: schemes.any((x) => x.id == o.scheme)
                      ? o.scheme
                      : schemes.first.id,
                  items: [
                    for (final x in schemes)
                      DropdownMenuItem(value: x.id, child: Text(x.name)),
                  ],
                  onChanged: (id) =>
                      change((o) => o.copyWith(scheme: () => id)),
                ),
              ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _import(context),
            icon: const Icon(Icons.file_open_outlined, size: 16),
            label: Text(l.importScheme),
          ),
        ),
        _ContrastWarning(theme: ow),
      ],
    );
  }

  /// An installed font, by name.
  Future<String?> _askFont(BuildContext context) async {
    final l = context.l10n;
    final name = await askText(
      context,
      title: l.fontOtherTitle,
      action: l.ok,
      hint: l.fontOtherHint,
    );
    final trimmed = name?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  /// A scheme from iTerm2 or Ghostty, kept and put on the theme on screen.
  Future<void> _import(BuildContext context) async {
    final l = context.l10n;
    final id = context.ow.id;
    final messenger = ScaffoldMessenger.of(context);
    // This page may be gone by the time a file is chosen.
    final container = ProviderScope.containerOf(context, listen: false);
    final file = await openFile();
    if (file == null) return;
    TerminalScheme? scheme;
    try {
      final f = File(file.path);
      if (await f.length() < 1 << 20) {
        scheme = parseScheme(
          file.name,
          await f.readAsString(),
          unnamed: l.importSchemeUnnamed,
          others: container.read(settingsProvider).schemes,
        );
      }
    } catch (_) {
      scheme = null;
    }
    if (scheme == null) {
      return showPlainErrorNotice(messenger, l.importSchemeFailed);
    }
    final imported = scheme;
    container
        .read(settingsProvider.notifier)
        .update(
          (s) => s
              .copyWith(
                schemes: [
                  for (final x in s.schemes)
                    if (x.id != imported.id) x,
                  imported,
                ],
              )
              .withOverrides(
                id,
                (o) => o.copyWith(
                  terminal: TerminalColors.scheme,
                  scheme: () => imported.id,
                ),
              ),
        );
    showAnswerNotice(messenger, l.importSchemeDone(imported.name));
  }
}

/// A warning when the chosen layers leave text below AA.
class _ContrastWarning extends StatelessWidget {
  const _ContrastWarning({required this.theme});

  final OwTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = theme.colors;
    final t = theme.terminal;
    final worst = [
      TermPalette.contrast(c.text, c.window),
      TermPalette.contrast(c.textMuted, c.window),
      TermPalette.contrast(c.textSubtle, c.surface),
      TermPalette.contrast(t.foreground, t.background),
    ].reduce((a, b) => a < b ? a : b);
    if (worst >= 4.5) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: OwSpace.s6),
      child: Callout(
        tone: Tone.warn,
        padding: const EdgeInsets.all(OwSpace.s6),
        child: Text(context.l10n.contrastWarning(_ratio(context.l10n, worst))),
      ),
    );
  }
}

class _Accessibility extends ConsumerWidget {
  const _Accessibility();

  /// Where Flutter passes on that the system asks for more contrast: not on
  /// macOS, and on Android from its version 14.
  static bool _reportsContrast(TargetPlatform platform) => switch (platform) {
    TargetPlatform.iOS ||
    TargetPlatform.android ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    TargetPlatform.macOS || TargetPlatform.fuchsia => false,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final l = context.l10n;
    final c = context.ow.colors;
    final style = fieldTextStyle(context);
    final percent = (s.textScale * 100).round();
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 520;
        Widget item(
          String label,
          Widget control, {
          String? help,
          bool stackWhenNarrow = false,
        }) {
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              if (help != null)
                Text(
                  help,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
            ],
          );
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: OwSpace.s4),
            child: narrow && stackWhenNarrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      info,
                      const SizedBox(height: OwSpace.s3),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: control,
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: info),
                      const SizedBox(width: 16),
                      control,
                    ],
                  ),
          );
        }

        // A switch is named by the label next to it.
        Widget toggle(
          String label,
          bool value,
          Settings Function(Settings s, bool on) change, {
          Key? key,
          String? help,
        }) => MergeSemantics(
          child: item(
            label,
            Switch(
              key: key,
              value: value,
              onChanged: (v) => notifier.update((s) => change(s, v)),
            ),
            help: help,
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            item(
              l.textSize,
              SizedBox(
                width: narrow ? box.maxWidth : 260,
                child: Row(
                  children: [
                    Expanded(
                      child: Slider(
                        key: const ValueKey('a11y.textScale'),
                        min: 0.85,
                        max: 1.5,
                        divisions: 13,
                        value: s.textScale.clamp(0.85, 1.5),
                        label: l.percent(percent),
                        onChanged: (v) => notifier.update(
                          (s) => s.copyWith(textScale: (v * 20).round() / 20),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      child: Text(
                        l.percent(percent),
                        textAlign: TextAlign.right,
                        style: monoStyle(context),
                      ),
                    ),
                  ],
                ),
              ),
              help: l.textSizeHelp,
              stackWhenNarrow: true,
            ),
            item(
              l.lineHeight,
              DropdownButton<double>(
                style: style,
                value: s.lineHeight,
                items: [
                  for (final h in {...Settings.lineHeights, s.lineHeight})
                    DropdownMenuItem(
                      value: h,
                      child: Text(formatDecimal(l, h, 2)),
                    ),
                ],
                onChanged: (v) =>
                    notifier.update((s) => s.copyWith(lineHeight: v)),
              ),
            ),
            if (_reportsContrast(Theme.of(context).platform))
              toggle(
                l.systemContrast,
                s.systemContrast,
                (s, on) => s.copyWith(systemContrast: on),
                key: const ValueKey('a11y.systemContrast'),
                // Flutter does not say which version this is.
                help: Theme.of(context).platform == TargetPlatform.android
                    ? l.systemContrastHelpAndroid
                    : l.systemContrastHelp,
              ),
            toggle(
              l.minimumContrast,
              s.minimumContrast,
              (s, on) => s.copyWith(minimumContrast: on),
              help: l.minimumContrastHelp,
            ),
            item(
              l.reduceMotion,
              DropdownButton<MotionChoice>(
                style: style,
                value: s.motion,
                items: [
                  DropdownMenuItem(
                    value: MotionChoice.system,
                    child: Text(l.asSystem),
                  ),
                  DropdownMenuItem(
                    value: MotionChoice.reduce,
                    child: Text(l.yes),
                  ),
                  DropdownMenuItem(value: MotionChoice.full, child: Text(l.no)),
                ],
                onChanged: (v) => notifier.update((s) => s.copyWith(motion: v)),
              ),
            ),
            item(
              l.cursor,
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<CursorChoice>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: CursorChoice.block,
                      label: Text(l.cursorBlock),
                    ),
                    ButtonSegment(
                      value: CursorChoice.bar,
                      label: Text(l.cursorBar),
                    ),
                    ButtonSegment(
                      value: CursorChoice.underline,
                      label: Text(l.cursorUnderline),
                    ),
                  ],
                  selected: {s.cursor},
                  onSelectionChanged: (v) =>
                      notifier.update((s) => s.copyWith(cursor: v.single)),
                ),
              ),
              help: l.cursorHelp,
              stackWhenNarrow: true,
            ),
            toggle(
              l.cursorBlink,
              s.cursorBlink,
              (s, on) => s.copyWith(cursorBlink: on),
            ),
          ],
        );
      },
    );
  }
}

/// A sample of the terminal as it will look, and how well its text reads.
class _Preview extends ConsumerWidget {
  const _Preview({required this.theme});

  final OwTheme theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final l = context.l10n;
    final c = theme.colors;
    final t = theme.terminal;
    final ratio = s.minimumContrast ? theme.minimumContrast : 1.0;
    Color fg(Color color) =>
        TermPalette.ensureContrast(color, t.background, ratio);
    final base = TextStyle(
      fontFamily: theme.fonts.terminal ?? platformMono,
      fontSize: s.fontSize,
      height: s.lineHeight,
      color: fg(t.foreground),
    );
    TextSpan span(String text, [int? ansi]) => TextSpan(
      text: text,
      style: ansi == null ? null : TextStyle(color: fg(t.ansi16[ansi])),
    );
    final prompt = [
      span('ana@laptop', 2),
      span(':'),
      span('~/app', 4),
      span('\$ '),
    ];
    final desktop = Vigia.of(context);
    final contrast = TermPalette.contrast(
      desktop ? fg(t.foreground) : t.foreground,
      t.background,
    );
    final passes = contrast >= 4.5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l.preview),
        const SizedBox(height: 10),
        // The palette as it is, its contrast said below.
        Container(
          key: const ValueKey('appearance.terminalSample'),
          padding: const EdgeInsets.all(OwSpace.s7),
          decoration: BoxDecoration(
            color: t.background,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(theme.shape.radiusLarge),
          ),
          child: Text.rich(
            TextSpan(
              style: base,
              children: [
                ...prompt,
                span('ls\n'),
                span('src  tests  ', 4),
                span('deploy.sh', 2),
                span('  README.md\n'),
                ...prompt,
                span('./deploy.sh\n'),
                span(l.sampleWarning, 3),
                span(' ${l.sampleWarningText}\n'),
                span(l.sampleError, 1),
                span(' ${l.sampleErrorText}\n'),
                span('# ${l.sampleComment}\n', 8),
                ...prompt,
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              passes ? Icons.check : Icons.warning_amber_rounded,
              size: 14,
              color: passes ? c.accent : c.warn,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                desktop
                    ? (passes ? l.vigiaContrastText : l.vigiaContrastLow)(
                        _ratio(l, contrast),
                      )
                    : (passes ? l.contrastPasses : l.contrastFails)(
                        _ratio(l, contrast),
                      ),
                key: const ValueKey('appearance.terminalContrast'),
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          l.previewLive,
          style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
        ),
      ],
    );
  }
}
