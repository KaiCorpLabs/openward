import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/palette.dart';
import 'package:vaelik/core/schemes.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/ui/environment.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';

/// The one that has the keys' symbols.
const _keysFont = 'JetBrains Mono';

/// WCAG 2 contrast ratio.
double _contrast(Color a, Color b) {
  double lum(Color c) {
    double ch(double v) =>
        v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) * 1.0;
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  final (x, y) = (lum(a), lum(b));
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// A color as the screen gets it, in 8 bits a channel: mixing two leaves
/// fractions.
Color _shown(Color c) => Color(c.toARGB32());

Color _over(Color c, Color bg) => _shown(Color.alphaBlend(c, bg));

/// The pairs of `pairs` that do not reach their ratio.
List<String> _low(Map<String, (Color, Color, double)> pairs) => [
  for (final MapEntry(key: name, value: (fg, bg, need)) in pairs.entries)
    if (_contrast(_shown(fg), _shown(bg)) < need)
      '$name ${_contrast(_shown(fg), _shown(bg)).toStringAsFixed(2)}',
];

/// What the interface paints on what, and the ratio it needs: 4.5 to be
/// read, 3 to be seen.
Map<String, (Color, Color, double)> _pairs(OwColors c) {
  final backgrounds = {
    'window': c.window,
    'surface': c.surface,
    'raised': c.raised,
    'sunken': c.sunken,
  };
  final rows = {'hover': c.hover, 'selected': c.selected};
  return {
    for (final MapEntry(key: on, value: bg) in {
      ...backgrounds,
      ...rows,
    }.entries) ...{
      'text/$on': (c.text, bg, 4.5),
      'muted/$on': (c.textMuted, bg, 4.5),
      'subtle/$on': (c.textSubtle, bg, 4.5),
      'accentText/$on': (c.accentText, bg, 4.5),
      'warn/$on': (c.warn, bg, 4.5),
      'info/$on': (c.info, bg, 4.5),
      // On a chosen row it is only a mark.
      'danger/$on': (c.danger, bg, on == 'selected' ? 3 : 4.5),
      // Dots, rings and the logo.
      'accent/$on': (c.accent, bg, 3),
    },
    // Where a field or a button is.
    for (final MapEntry(key: on, value: bg) in backgrounds.entries)
      'control/$on': (c.control, bg, 3),
    'onPrimary/primary': (c.onPrimary, c.primary, 4.5),
    'onAccent/accent': (c.onAccent, c.accent, 4.5),
    'accentText/accentSoft': (c.accentText, c.accentSoft, 4.5),
    'tagWarm/tagWarmSoft': (c.tagWarm, c.tagWarmSoft, 4.5),
    'danger/dangerSoft': (c.danger, c.dangerSoft, 4.5),
    'text/warnSoft': (c.text, c.warnSoft, 4.5),
    'muted/warnSoft': (c.textMuted, c.warnSoft, 4.5),
    'text/infoSoft': (c.text, c.infoSoft, 4.5),
    // As the app uses them: the snack bar and its action, the buttons
    // that delete or reach several panes.
    'onInverse/text': (c.onInverse, c.text, 4.5),
    'snack action': (
      c.onInverse,
      _over(c.onInverse.withValues(alpha: 0.14), c.text),
      4.5,
    ),
    'onDanger/danger': (c.onDanger, c.danger, 4.5),
    'onWarn/warn': (c.onWarn, c.warn, 4.5),
    // Off limits: faint, and still there.
    for (final MapEntry(key: on, value: bg) in backgrounds.entries) ...{
      'onDisabled/disabledFill on $on': (
        c.onDisabled,
        _over(c.disabledFill, bg),
        3,
      ),
      'onDisabled/$on': (c.onDisabled, bg, 3),
      'disabledFill/$on': (_over(c.disabledFill, bg), bg, 1.15),
    },
    for (final name in envColorNames) ...{
      'env $name/soft': (envColors(c, name).fg, envColors(c, name).soft, 4.5),
      'env $name/window': (envColors(c, name).fg, c.window, 4.5),
    },
  };
}

/// `c` made again from the colors that [OwColors.derive] asks for.
OwColors _derived(OwColors c) => OwColors.derive(
  brightness: c.brightness,
  window: c.window,
  surface: c.surface,
  raised: c.raised,
  sunken: c.sunken,
  text: c.text,
  textMuted: c.textMuted,
  textSubtle: c.textSubtle,
  primary: c.primary,
  onPrimary: c.onPrimary,
  accent: c.accent,
  info: c.info,
  warn: c.warn,
  danger: c.danger,
  tagWarm: c.tagWarm,
);

void main() {
  for (final theme in OwThemes.all.values) {
    test('${theme.id}: Vigía keeps contrast and terminal colors', () {
      final desktop = vigiaTheme(theme, const Settings());
      final c = desktop.colors;
      expect(
        _low({
          ..._pairs(c),
          'title on selected row': (c.text, c.accentSoft, 4.5),
          'details on selected row': (c.textMuted, c.accentSoft, 4.5),
        }),
        isEmpty,
      );
      expect(desktop.terminal, same(theme.terminal));
      expect(desktop.terminalDark, same(theme.terminalDark));
    });

    test('${theme.id}: everything stands out from every background it sits '
        'on', () {
      expect(_low(_pairs(theme.colors)), isEmpty);
    });

    test('${theme.id}: what a search finds still reads, and shows', () {
      for (final t in [theme.terminal, ?theme.terminalDark]) {
        Color under(Color fill, Color c) => _over(fill, c);
        final low = _low({
          'terminal': (t.foreground, t.background, 4.5),
          'match': (
            under(t.match, t.foreground),
            under(t.match, t.background),
            3,
          ),
          'the chosen match': (
            under(t.matchChosen, t.foreground),
            under(t.matchChosen, t.background),
            3,
          ),
          'its ring': (t.matchRing, t.background, 3),
        });
        expect(low, isEmpty);
      }
    });

    test('${theme.id}: a control off limits is not painted as one in use', () {
      final c = theme.colors;
      final m = materialTheme(theme);
      const on = {WidgetState.selected};
      const off = {WidgetState.selected, WidgetState.disabled};
      for (final (name, colors) in [
        ('switch', m.switchTheme.trackColor!),
        ('checkbox', m.checkboxTheme.fillColor!),
        ('radio', m.radioTheme.fillColor!),
      ]) {
        expect(colors.resolve(on), c.accent, reason: name);
        expect(colors.resolve(off), isNot(c.accent), reason: name);
      }
      expect(m.checkboxTheme.checkColor!.resolve(on), c.onAccent);
      expect(m.switchTheme.thumbColor!.resolve(on), c.onAccent);
      final filled = m.filledButtonTheme.style!;
      expect(filled.backgroundColor!.resolve(off), c.disabledFill);
      for (final style in [
        filled,
        m.outlinedButtonTheme.style!,
        m.textButtonTheme.style!,
        m.segmentedButtonTheme.style!,
      ]) {
        expect(style.foregroundColor!.resolve(off), c.onDisabled);
      }
    });

    test('${theme.id}: the chosen one of a group off limits is told from the '
        'others, in a dialog too', () {
      final c = theme.colors;
      final fill = materialTheme(theme)
          .segmentedButtonTheme
          .style!
          .backgroundColor!;
      const off = {WidgetState.disabled};
      for (final bg in [c.surface, c.raised]) {
        expect(
          _contrast(
            _over(fill.resolve({...off, WidgetState.selected})!, bg),
            _over(fill.resolve(off)!, bg),
          ),
          greaterThanOrEqualTo(1.15),
        );
      }
    });

    test('${theme.id}: the edge of a box off limits is fainter, and shows in '
        'a dialog', () {
      final c = theme.colors;
      final m = materialTheme(theme);
      const off = {WidgetState.disabled};
      BorderSide box(Set<WidgetState> states) =>
          (m.checkboxTheme.side! as WidgetStateBorderSide).resolve(states)!;
      expect(
        _contrast(box(off).color, box(const {}).color),
        greaterThanOrEqualTo(1.3),
      );
      for (final (name, edge) in [
        ('checkbox', box(off).color),
        ('switch', m.switchTheme.trackOutlineColor!.resolve(off)!),
        ('button', m.outlinedButtonTheme.style!.side!.resolve(off)!.color),
        ('group', m.segmentedButtonTheme.style!.side!.resolve(off)!.color),
      ]) {
        expect(
          _contrast(edge, c.raised),
          greaterThanOrEqualTo(1.3),
          reason: name,
        );
      }
    });
  }

  test('a theme made from a few colors stands out as the others do', () {
    for (final t in [OwThemes.grafito, OwThemes.papel]) {
      expect(_low(_pairs(_derived(t.colors))), isEmpty, reason: t.id);
    }
  });

  test('a theme made from a few colors keeps those given to it', () {
    final c = OwThemes.grafito.colors;
    const mine = Color(0xFF123456);
    final made = OwColors.derive(
      brightness: c.brightness,
      window: c.window,
      surface: c.surface,
      raised: c.raised,
      sunken: c.sunken,
      text: c.text,
      textMuted: c.textMuted,
      textSubtle: c.textSubtle,
      primary: c.primary,
      onPrimary: c.onPrimary,
      accent: c.accent,
      info: c.info,
      warn: c.warn,
      danger: c.danger,
      tagWarm: c.tagWarm,
      selected: mine,
    );
    expect(made.selected, mine);
    expect(made.window, c.window);
  });

  test('every variant of the gallery is a theme of its own', () {
    final variants = [
      for (final f in OwThemes.families) ...[?f.light, ?f.dark],
    ];
    expect(OwThemes.all.values, variants, reason: 'two with the same id');
    for (final f in OwThemes.families) {
      expect(f.light?.colors.dark, isNot(isTrue), reason: f.id);
      expect(f.dark?.colors.dark, isNot(isFalse), reason: f.id);
    }
    for (final t in OwThemes.all.values) {
      final family = OwThemes.familyOf(t);
      expect(family.variant(t.colors.brightness), same(t), reason: t.id);
    }
  });

  test('a theme of square corners has no round ones', () {
    for (final t in [OwThemes.fosforo, OwThemes.bunker]) {
      final s = t.shape;
      expect([s.round, s.row, s.tab, s.panel], [0, 0, 0, 0], reason: t.id);
      expect(materialTheme(t).scrollbarTheme.radius, Radius.zero, reason: t.id);
    }
    final soft = OwThemes.grafito.shape;
    expect(soft.row, greaterThan(soft.radius));
    expect(soft.panel, greaterThan(soft.radiusLarge));
  });

  test("what the theme's font lacks comes from one the app brings", () {
    final bunker = materialTheme(OwThemes.bunker);
    for (final style in [
      bunker.textTheme.bodyMedium,
      bunker.filledButtonTheme.style!.textStyle!.resolve({}),
      bunker.textButtonTheme.style!.textStyle!.resolve({}),
      bunker.tooltipTheme.textStyle,
      bunker.snackBarTheme.contentTextStyle,
    ]) {
      expect(style!.fontFamilyFallback?.first, 'JetBrains Mono');
    }
    // With the system's font, the first of the list would take its place.
    expect(
      materialTheme(OwThemes.nativoOscuro).filledButtonTheme.style!.textStyle!
          .resolve({})!
          .fontFamilyFallback,
      isNull,
    );
  });

  test('a font that is not installed leaves its place to the system', () {
    OwTheme withFont(String font) => resolveTheme(
      const Settings(darkTheme: 'grafito')
          .withOverrides('grafito', (o) => o.copyWith(uiFont: () => font)),
      Brightness.dark,
    );
    final m = materialTheme(withFont('Fira Snas'));
    for (final style in [
      m.textTheme.bodyMedium,
      m.filledButtonTheme.style!.textStyle!.resolve({}),
      m.tooltipTheme.textStyle,
    ]) {
      expect(style!.fontFamily, 'Fira Snas');
      expect(style.fontFamilyFallback ?? const [], isNot(contains(_keysFont)));
    }
    // Every font the app brings has where to look for what it lacks.
    final families = RegExp(r'^    - family: (.+)$', multiLine: true)
        .allMatches(File('pubspec.yaml').readAsStringSync())
        .map((m) => m[1]!.trim())
        .toList();
    expect(families, contains(_keysFont));
    for (final family in families) {
      expect(
        withFont(family).fonts.uiFallback,
        contains(_keysFont),
        reason: family,
      );
    }
  });

  test("names that Papel's font cannot write stay proportional", () {
    final papel = materialTheme(OwThemes.papel);
    for (final style in [
      papel.textTheme.bodyMedium,
      papel.filledButtonTheme.style!.textStyle!.resolve({}),
    ]) {
      expect(style!.fontFamilyFallback?.take(2), ['IBM Plex Sans', _keysFont]);
    }
    expect(OwThemes.papel.fonts.fallback.first, _keysFont);
  });

  test('a tooltip waits as long as the ones that say so themselves', () {
    expect(
      materialTheme(OwThemes.grafito).tooltipTheme.waitDuration,
      OwMotion.hint,
    );
  });

  test('the theme reaches widgets through the context', () {
    expect(OwThemes.grafito.colors.dark, isTrue);
    expect(OwThemes.papel.colors.dark, isFalse);
    expect(OwThemes.papel.shape.insetTerminal, isTrue);
    expect(
      OwThemes.grafito.lerp(OwThemes.papel, 0.7),
      same(OwThemes.papel),
      reason: 'themes switch at once',
    );
  });

  test('every token of a theme is its own (no copy-paste between themes)', () {
    OwColors g = OwThemes.grafito.colors, p = OwThemes.papel.colors;
    expect(g.window == p.window, isFalse);
    expect(g.text == p.text, isFalse);
  });

  test('a theme takes layers from others and keeps the rest', () {
    final s = const Settings(darkTheme: 'grafito').withOverrides(
      'grafito',
      (o) => o.copyWith(colors: () => 'fosforo', uiFont: () => ''),
    );
    final t = resolveTheme(s, Brightness.dark);
    expect(t.id, 'grafito');
    expect(t.colors, same(OwThemes.fosforo.colors));
    expect(t.shape, same(OwThemes.grafito.shape));
    expect(t.fonts.ui, isNull, reason: 'the system font');
    expect(t.fonts.terminal, 'JetBrains Mono');
    // The terminal goes with the colors.
    expect(t.terminal, same(ThemePalettes.fosforo));
  });

  test("Papel's terminal: light, always dark, or a scheme", () {
    final papel = resolveTheme(const Settings(), Brightness.light);
    expect(papel.id, 'papel');
    expect(papel.terminal.dark, isFalse);
    final dark = const Settings().withOverrides(
      'papel',
      (o) => o.copyWith(terminal: TerminalColors.dark),
    );
    expect(
      resolveTheme(dark, Brightness.light).terminal,
      same(ThemePalettes.papelOscuro),
    );
    final nord = const Settings().withOverrides(
      'papel',
      (o) => o.copyWith(terminal: TerminalColors.scheme, scheme: () => 'nord'),
    );
    expect(
      resolveTheme(nord, Brightness.light).terminal.background.toARGB32(),
      0xFF2E3440,
    );
  });

  test('a family picked for the wrong brightness falls back', () {
    final t = resolveTheme(
      const Settings(lightTheme: 'grafito'),
      Brightness.light,
    );
    expect(t.id, 'papel');
    expect(
      resolveTheme(const Settings(darkTheme: 'nativo'), Brightness.dark).id,
      'nativo-oscuro',
    );
  });

  test('minimum contrast lifts unreadable text and leaves the rest', () {
    const bg = Color(0xFF0A0D0B);
    const dim = Color(0xFF2A3A30);
    final lifted = TermPalette.ensureContrast(dim, bg, 3);
    expect(TermPalette.contrast(lifted, bg), greaterThanOrEqualTo(3));
    expect(TermPalette.contrast(lifted, bg), lessThan(3.3));
    const fine = Color(0xFFC9D6CE);
    expect(TermPalette.ensureContrast(fine, bg, 3), fine);
    // On white, towards black.
    final onWhite = TermPalette.ensureContrast(
      const Color(0xFFFFE14D),
      const Color(0xFFFFFFFF),
      4.5,
    );
    expect(TermPalette.luminance(onWhite), lessThan(0.3));
  });

  /// The font of `text` as drawn, in a window with [theme].
  Future<String? Function(String)> fontsIn(
    WidgetTester tester,
    OwTheme theme,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(theme),
        home: Scaffold(
          body: Column(
            children: [
              FilledButton(onPressed: () {}, child: const Text('filled')),
              OutlinedButton(onPressed: () {}, child: const Text('outlined')),
              TextButton(onPressed: () {}, child: const Text('text')),
              TextButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.terminal),
                label: const Text('icon'),
              ),
              const Tooltip(message: 'tip', child: Text('hover me')),
              const Text('body'),
              const TextField(
                decoration: InputDecoration(
                  labelText: 'label',
                  helperText: 'helper',
                ),
              ),
              const TextField(decoration: InputDecoration(hintText: 'hint')),
            ],
          ),
        ),
      ),
    );
    tester.state<TooltipState>(find.byType(Tooltip)).ensureTooltipVisible();
    ScaffoldMessenger.of(tester.element(find.byType(Column)))
        .showSnackBar(const SnackBar(content: Text('snack')));
    await tester.pump(const Duration(milliseconds: 500));
    return (text) => tester
        .widget<RichText>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        )
        .text
        .style
        ?.fontFamily;
  }

  const drawn = [
    'filled',
    'outlined',
    'text',
    'icon',
    'tip',
    'snack',
    'body',
    'label',
    'helper',
    'hint',
  ];

  testWidgets("buttons, tooltips and snack bars use the theme's font", (
    tester,
  ) async {
    final font = await fontsIn(tester, OwThemes.fosforo);
    expect(
      {for (final t in drawn) t: font(t)},
      {for (final t in drawn) t: 'JetBrains Mono'},
    );
  });

  testWidgets('…and the interface font chosen as a layer', (tester) async {
    final s = const Settings(
      darkTheme: 'grafito',
    ).withOverrides('grafito', (o) => o.copyWith(uiFont: () => 'Martian Mono'));
    final font = await fontsIn(tester, resolveTheme(s, Brightness.dark));
    expect(
      {for (final t in drawn) t: font(t)},
      {for (final t in drawn) t: 'Martian Mono'},
    );
  });

  test('the cross that closes a notice is seen on it', () {
    for (final t in OwThemes.all.values) {
      final notice = materialTheme(t).snackBarTheme;
      expect(
        _contrast(
          _shown(notice.closeIconColor!),
          _shown(notice.backgroundColor!),
        ),
        greaterThanOrEqualTo(3),
        reason: t.id,
      );
    }
  });

  test('known schemes have 16 colors and read at least 3:1', () {
    for (final s in knownSchemes) {
      expect(s.palette.ansi16, hasLength(16), reason: s.id);
      expect(
        TermPalette.contrast(s.palette.foreground, s.palette.background),
        greaterThanOrEqualTo(3),
        reason: s.id,
      );
    }
  });
}
