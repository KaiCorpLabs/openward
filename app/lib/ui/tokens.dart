import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/palette.dart';
import '../core/platform.dart' show touchFirst;

/// The colors of the interface: one layer of a theme. Widgets take colors
/// from here (through [OwTheme]), never as literals.
@immutable
class OwColors {
  const OwColors({
    required this.brightness,
    required this.window,
    required this.surface,
    required this.raised,
    required this.sunken,
    required this.hover,
    required this.selected,
    required this.border,
    required this.outline,
    required this.control,
    required this.text,
    required this.textMuted,
    required this.textSubtle,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.accentText,
    required this.accentSoft,
    required this.info,
    required this.infoSoft,
    required this.infoLine,
    required this.warn,
    required this.warnSoft,
    required this.warnLine,
    required this.danger,
    required this.dangerSoft,
    required this.dangerLine,
    required this.tagWarm,
    required this.tagWarmSoft,
    required this.scrim,
  });

  /// A theme's colors from the few that make it what it is; the rest are
  /// mixed from them, and any can be given instead.
  factory OwColors.derive({
    required Brightness brightness,
    required Color window,
    required Color surface,
    required Color raised,
    required Color sunken,
    required Color text,
    required Color textMuted,
    required Color textSubtle,
    required Color primary,
    required Color onPrimary,
    required Color accent,
    required Color info,
    required Color warn,
    required Color danger,
    required Color tagWarm,
    Color? hover,
    Color? selected,
    Color? border,
    Color? outline,
    Color? control,
    Color? accentText,
    Color? accentSoft,
    Color? infoSoft,
    Color? infoLine,
    Color? warnSoft,
    Color? warnLine,
    Color? dangerSoft,
    Color? dangerLine,
    Color? tagWarmSoft,
    Color? scrim,
  }) {
    Color mix(Color c, double alpha, Color on) =>
        Color.alphaBlend(c.withValues(alpha: alpha), on);
    Color reads(Color c, List<Color> on, double ratio) =>
        on.fold(c, (c, bg) => TermPalette.ensureContrast(c, bg, ratio));
    final backgrounds = [window, surface, raised, sunken];
    final over = hover ?? mix(text, 0.04, raised);
    final chosen = selected ?? mix(text, 0.07, raised);
    final edge = outline ?? mix(text, 0.18, raised);
    final soft = accentSoft ?? mix(accent, 0.16, surface);
    return OwColors(
      brightness: brightness,
      window: window,
      surface: surface,
      raised: raised,
      sunken: sunken,
      hover: over,
      selected: chosen,
      border: border ?? mix(text, 0.10, window),
      outline: edge,
      control: control ?? reads(edge, backgrounds, 3.05),
      text: text,
      textMuted: textMuted,
      textSubtle: textSubtle,
      primary: primary,
      onPrimary: onPrimary,
      accent: accent,
      accentText:
          accentText ??
          reads(accent, [...backgrounds, over, chosen, soft], 4.55),
      accentSoft: soft,
      info: info,
      infoSoft: infoSoft ?? mix(info, 0.10, surface),
      infoLine: infoLine ?? mix(info, 0.35, surface),
      warn: warn,
      warnSoft: warnSoft ?? mix(warn, 0.10, surface),
      warnLine: warnLine ?? mix(warn, 0.35, surface),
      danger: danger,
      dangerSoft: dangerSoft ?? mix(danger, 0.10, surface),
      dangerLine: dangerLine ?? mix(danger, 0.35, surface),
      tagWarm: tagWarm,
      tagWarmSoft: tagWarmSoft ?? mix(tagWarm, 0.10, surface),
      scrim:
          scrim ??
          Color.fromRGBO(0, 0, 0, brightness == Brightness.dark ? 0.6 : 0.3),
    );
  }

  final Brightness brightness;

  /// The window's own chrome: the sidebar and the tab bar.
  final Color window;

  /// Behind pages and the terminal.
  final Color surface;

  /// Fields, cards and panels that sit on top.
  final Color raised;

  /// Below the surface: code boxes, table headers, the status bar.
  final Color sunken;
  final Color hover;

  /// The row or item that is chosen.
  final Color selected;

  /// Hairlines between areas.
  final Color border;

  /// The edge of what floats or is set apart: panels, menus, dialogs and
  /// cards. Soft, since their fill and their shadow tell them too.
  final Color outline;

  /// The border of what is pressed or typed in: fields, buttons, boxes to
  /// tick. It has to be seen (3:1 on [window], [surface], [raised] and
  /// [sunken]).
  final Color control;

  final Color text;

  /// Second-level text: addresses, descriptions.
  final Color textMuted;

  /// Captions and section labels; still readable (4.5:1 on [window]).
  final Color textSubtle;

  /// The main button of a screen.
  final Color primary;
  final Color onPrimary;

  /// What is alive or chosen: connected, focused, selected.
  final Color accent;

  /// Links and accent text on [surface] and [raised].
  final Color accentText;

  /// Behind accent text: tags, the selected item of a group.
  final Color accentSoft;

  final Color info;
  final Color infoSoft;
  final Color infoLine;
  final Color warn;
  final Color warnSoft;
  final Color warnLine;
  final Color danger;
  final Color dangerSoft;
  final Color dangerLine;

  /// A second color for tags, so neighbouring tags can differ.
  final Color tagWarm;
  final Color tagWarmSoft;

  /// Over the window behind a panel.
  final Color scrim;

  bool get dark => brightness == Brightness.dark;

  /// Text and marks on an [accent] fill: [onPrimary] where it reads, as it
  /// is chosen for [primary].
  Color get onAccent =>
      TermPalette.contrast(onPrimary, accent) >= 4.5 ? onPrimary : _on(accent);

  /// The fill of a control that is off limits. It lets what is behind
  /// through, so its shape shows in a dialog as well as on a page.
  Color get disabledFill => text.withValues(alpha: 0.12);

  /// Text and marks of a control that is off limits, on [disabledFill] or
  /// on what is behind it: faint, and still to be made out (3:1).
  Color get onDisabled => [surface, raised, window, sunken].fold(
    Color.alphaBlend(text.withValues(alpha: 0.38), surface),
    (c, bg) =>
        TermPalette.ensureContrast(c, Color.alphaBlend(disabledFill, bg), 3.05),
  );

  /// The edge of a button, a box or a switch that is off limits: [outline],
  /// or [border] in the themes whose outline is as strong as [control].
  Color get disabledLine =>
      TermPalette.contrast(outline, control) < 1.3 ? border : outline;

  /// Text on a [danger] fill: a button that deletes.
  Color get onDanger => _on(danger);

  /// Text on a [warn] fill: a button that reaches more than one place.
  Color get onWarn => _on(warn);

  /// Text on the snack bar, the tooltip and other inverted boxes, whose
  /// background is [text]: its action too, in bold.
  Color get onInverse => surface;

  /// The theme's own dark or light that reads on `fill` (4.5:1), or black
  /// or white when neither does.
  Color _on(Color fill) {
    for (final c in [surface, text]) {
      if (TermPalette.contrast(c, fill) >= 4.5) return c;
    }
    const black = Color(0xFF000000), white = Color(0xFFFFFFFF);
    return TermPalette.contrast(black, fill) >=
            TermPalette.contrast(white, fill)
        ? black
        : white;
  }
}

/// How tabs look.
enum TabStyle {
  /// Folder tabs joined to the content below (Grafito).
  folder,

  /// Rounded pills on the bar (Papel).
  pill,

  /// Square blocks; the active one filled with the accent (Fósforo).
  block,

  /// Plain segments, the active one lighter (Nativo).
  segment,
}

/// Corners and spacing: another layer.
@immutable
class OwShape {
  const OwShape({
    this.radiusSmall = 4,
    this.radius = 7,
    this.radiusLarge = 10,
    this.pills = false,
    this.insetTerminal = false,
    this.tabs = TabStyle.folder,
  });

  /// Tags and key caps.
  final double radiusSmall;

  /// Fields, buttons and rows.
  final double radius;

  /// Cards and panels.
  final double radiusLarge;

  /// Buttons and the search field fully rounded.
  final bool pills;

  /// The terminal as a card inside the window instead of edge to edge.
  final bool insetTerminal;

  final TabStyle tabs;

  /// For buttons.
  double get control => pills ? 999 : radius;

  /// The theme's corners are square.
  bool get square => radiusSmall == 0;

  /// Fully round (dots, pills, bars' ends), except where the theme's
  /// corners are square.
  double get round => square ? 0 : 999;

  /// A row of a list, a touch softer than what is in it.
  double get row => square ? radius : radius + 2;

  /// The corners of a tab.
  double get tab => square ? radius : radius + 1;

  /// A panel over the window.
  double get panel => square ? radiusLarge : radiusLarge + 2;
}

/// The platform's monospace font.
String get platformMono => Platform.isMacOS || Platform.isIOS
    ? 'Menlo'
    : Platform.isWindows
    ? 'Consolas'
    : Platform.isAndroid
    ? 'monospace'
    : 'DejaVu Sans Mono';

/// Type: another layer. Null families mean the platform's own.
@immutable
class OwFonts {
  const OwFonts({
    this.ui,
    this.display,
    this.label,
    this.monoFont,
    this.terminal,
    this.serifLabels = false,
  });

  /// The interface.
  final String? ui;

  /// Large titles; falls back to [ui].
  final String? display;

  /// Section labels; falls back to [ui].
  final String? label;

  /// For [mono]; null for the platform's.
  final String? monoFont;

  /// The terminal; null for the platform's monospace font.
  final String? terminal;

  /// Section labels in [display] italics instead of small capitals.
  final bool serifLabels;

  /// Addresses, fingerprints and commands outside the terminal.
  String get mono => monoFont ?? platformMono;

  /// Where to look for what a font lacks (↩, the arrows, ⌘⇧⌥): first in
  /// one that the app brings, so it looks the same on every system.
  List<String> get fallback => ['JetBrains Mono', platformMono];

  /// The same for text in [ui]. Only for a font that the app brings: one
  /// that is not installed would give its place to the first of the list,
  /// and the system's finds by itself what it lacks. A proportional font
  /// looks first in another one, for names in Greek or Cyrillic.
  List<String>? get uiFallback => switch (ui) {
    'Instrument Sans' || 'Instrument Serif' => ['IBM Plex Sans', ...fallback],
    'IBM Plex Sans' ||
    'IBM Plex Mono' ||
    'JetBrains Mono' ||
    'Martian Mono' ||
    'Share Tech Mono' ||
    'VT323' => fallback,
    _ => null,
  };

  OwFonts copyWith({String? Function()? ui, String? Function()? terminal}) =>
      OwFonts(
        ui: ui == null ? this.ui : ui(),
        display: ui == null ? display : null,
        label: ui == null ? label : null,
        monoFont: monoFont,
        terminal: terminal == null ? this.terminal : terminal(),
        serifLabels: ui == null && serifLabels,
      );
}

/// A whole theme: its layers and the terminal's colors. Reach it with
/// `context.ow`.
@immutable
class OwTheme extends ThemeExtension<OwTheme> {
  const OwTheme({
    required this.id,
    required this.colors,
    required this.terminal,
    this.terminalDark,
    this.shape = const OwShape(),
    this.fonts = const OwFonts(),
    this.minimumContrast = 3,
  });

  /// Stable name, as settings keep it.
  final String id;
  final OwColors colors;
  final OwShape shape;
  final OwFonts fonts;
  final TermPalette terminal;

  /// The terminal when it is set to stay dark, for a light theme.
  final TermPalette? terminalDark;

  /// What the terminal's minimum contrast option asks for with this theme.
  final double minimumContrast;

  @override
  OwTheme copyWith({
    OwColors? colors,
    OwShape? shape,
    OwFonts? fonts,
    TermPalette? terminal,
  }) => OwTheme(
    id: id,
    colors: colors ?? this.colors,
    shape: shape ?? this.shape,
    fonts: fonts ?? this.fonts,
    terminal: terminal ?? this.terminal,
    terminalDark: terminalDark,
    minimumContrast: minimumContrast,
  );

  /// Themes switch at once: nothing in between makes sense for a terminal.
  @override
  OwTheme lerp(OwTheme? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

extension OwContext on BuildContext {
  OwTheme get ow => Theme.of(this).extension<OwTheme>()!;
}

/// Space: padding and margins on a grid of 2 px, a step each; [hair] is
/// for optical nudges. Widgets take space from here, never as literals.
abstract final class OwSpace {
  static const double hair = 1;
  static const double s1 = 2;
  static const double s2 = 4;
  static const double s3 = 6;
  static const double s4 = 8;
  static const double s5 = 10;
  static const double s6 = 12;
  static const double s7 = 14;
  static const double s8 = 16;
  static const double s9 = 18;
  static const double s10 = 20;
  static const double s11 = 22;
  static const double s12 = 24;
  static const double s14 = 28;
  static const double s15 = 30;
  static const double s16 = 32;
  static const double s18 = 36;
  static const double s24 = 48;
}

/// Sizes of what is pressed. The desktop's are for a mouse.
abstract final class OwSize {
  /// The least a finger hits without looking, each way.
  static const double touch = 44;

  /// The height of a row, a button or a bar with buttons in it: `mouse`
  /// on a desktop and, on a phone or a tablet, enough for a finger.
  static double control(double mouse) =>
      touchFirst ? math.max(mouse, touch) : mouse;

  /// The height of a bar with Material's buttons in it, whose area is 48
  /// for a finger, and its border.
  static double bar(double mouse) =>
      touchFirst ? math.max(mouse, kMinInteractiveDimension + 1) : mouse;

  /// Whether a field is as low as its text. For a finger, Material makes
  /// it 48.
  static bool get dense => !touchFirst;

  /// How tight Material's controls are. Their area is 48 at the standard
  /// density and 40 at the compact one.
  static VisualDensity get density =>
      touchFirst ? VisualDensity.standard : VisualDensity.compact;

  /// The width of a dialog that asks one thing.
  static const double dialog = 420;
}

/// Sizes of icons.
abstract final class OwIcon {
  /// Inside a line of small text, a tag or a tab.
  static const double small = 14;

  /// Next to body text, in buttons and rows.
  static const double normal = 16;

  /// On its own, in a bar.
  static const double large = 18;
}

/// Weights over the regular one.
abstract final class OwWeight {
  /// What is pressed, and what stands out in a line.
  static const medium = FontWeight.w500;

  /// Titles, and the main button.
  static const strong = FontWeight.w600;

  /// Match Text when the OS requests bold text, including in measurements.
  static const accessibility = FontWeight.bold;
}

/// Text sizes by role, as the theme's text styles have them: a
/// `TextStyle` of its own takes its size from here.
abstract final class OwText {
  /// Notes, hints, captions, table cells (`bodySmall`, `labelMedium`).
  static const double small = 12;

  /// Body text and controls (`bodyMedium`, `labelLarge`).
  static const double body = 13;

  /// Text that is read at length (`bodyLarge`).
  static const double lead = 14;

  /// Titles of sections and dialogs (`titleMedium`).
  static const double title = 15;

  /// Section labels in serif italics, which look smaller than they are.
  static const double label = 16;

  /// What a whole surface says first: a drop target, an editor's title.
  static const double heading = 17;

  /// The title of a page (`titleLarge`).
  static const double page = 20;

  /// The largest title (`headlineSmall`).
  static const double display = 24;

  /// Section titles, page titles and the masthead of the desktop home.
  static const double section = 19;
  static const double wordmark = 30;
  static const double desktopPage = 34;
  static const double hero = 38;
}

/// Time: how long the interface takes to move, and to answer a pointer.
/// What a timer of the app's own waits for (debounces, polls) is not here.
abstract final class OwMotion {
  /// A bar that comes and goes (find).
  static const fast = Duration(milliseconds: 120);

  /// A panel sliding in.
  static const normal = Duration(milliseconds: 160);

  /// A notice fading in or out.
  static const slow = Duration(milliseconds: 250);

  /// A tooltip.
  static const hint = Duration(milliseconds: 600);

  /// A card that answers hovering (the latency, the rail's sections).
  static const hintSoon = Duration(milliseconds: 300);

  /// Hovering this long opens what peeks (the sidebar over the window).
  static const hoverIntent = Duration(milliseconds: 150);

  /// Leaving for this long closes it again.
  static const hoverLeave = Duration(milliseconds: 300);

  /// What appears only if it lasts (connecting), not as a flash.
  static const showAfter = Duration(milliseconds: 400);

  /// A slow pulse while something waits (connecting).
  static const pulse = Duration(milliseconds: 1400);

  /// The wolf opening its eyes and back while it waits.
  static const breath = Duration(milliseconds: 3200);

  /// A blink that draws the eye.
  static const blink = Duration(milliseconds: 1200);
}

/// Shadows, by how far above the window a surface floats.
abstract final class OwElevation {
  /// A card resting on the page, in the theme's own shade.
  static List<BoxShadow> card(OwColors c) => [
    BoxShadow(
      color: c.scrim.withValues(alpha: 0.08),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
  ];

  /// A bar or chip above the content (find, a dragged tab, a drop).
  static const raised = [
    BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 6)),
  ];

  /// A panel or card over the window (a connection's details, a question).
  static const overlay = [
    BoxShadow(color: Color(0x33000000), blurRadius: 32, offset: Offset(0, 12)),
  ];
}
