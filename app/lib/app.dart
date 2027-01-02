import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/settings.dart';
import 'security/boundary.dart';
import 'security/lock_routes.dart';
import 'l10n/l10n.dart';
import 'ui/notices.dart';
import 'ui/themes.dart';
import 'ui/tokens.dart';
import 'ui/vigia.dart';

/// The light and dark themes as the settings make them. Made again only
/// when what they come from changes: a new theme rebuilds everything under
/// it, terminals included, and most settings (the sidebar, ⌘B) have nothing
/// to do with it.
final materialThemesProvider = Provider<MaterialThemes>(
  (ref) => _themes(ref, false),
);
final _vigiaThemesProvider = Provider<MaterialThemes>(
  (ref) => _themes(ref, true),
);

MaterialThemes _themes(Ref ref, bool vigia) {
  ref.watch(
    settingsProvider.select(
      (s) => (s.lightTheme, s.darkTheme, s.overrides, s.schemes),
    ),
  );
  return themesFor(ref.read(settingsProvider), vigia: vigia);
}

/// Also available when the core could not start and there is no provider.
MaterialThemes themesFor(Settings s, {required bool vigia}) {
  ThemeData forMode(Brightness mode) {
    final ow = resolveTheme(s, mode);
    return materialTheme(vigia ? vigiaTheme(ow, s) : ow, vigia: vigia);
  }

  return (
    light: forMode(Brightness.light),
    dark: forMode(Brightness.dark),
    contrastLight: materialTheme(
      contrastTheme(s, Brightness.light),
      vigia: vigia,
    ),
    contrastDark: materialTheme(
      contrastTheme(s, Brightness.dark),
      vigia: vigia,
    ),
  );
}

typedef MaterialThemes = ({
  ThemeData light,
  ThemeData dark,
  ThemeData contrastLight,
  ThemeData contrastDark,
});

/// The theme for when the system asks for more contrast, with the layers
/// the user gave it.
OwTheme contrastTheme(Settings s, Brightness brightness) => resolveTheme(
  s.copyWith(lightTheme: 'contraste', darkTheme: 'contraste'),
  brightness,
);

class VaelikApp extends ConsumerWidget {
  const VaelikApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only what is used here: any other setting would build the window again.
    final settings = ref.watch(
      settingsProvider.select(
        (s) => (
          theme: s.theme,
          language: s.language,
          textScale: s.textScale,
          motion: s.motion,
          systemContrast: s.systemContrast,
        ),
      ),
    );
    final themes = ref.watch(
      Vigia.of(context) ? _vigiaThemesProvider : materialThemesProvider,
    );
    return MaterialApp(
      title: 'Vaelik',
      scaffoldMessengerKey: appMessenger,
      navigatorKey: appNavigator,
      navigatorObservers: [ref.watch(lockRoutesProvider)],
      debugShowCheckedModeBanner: false,
      // The themes chosen for light and for dark, with their layers.
      theme: themes.light,
      darkTheme: themes.dark,
      // Null leaves the chosen ones.
      highContrastTheme: settings.systemContrast ? themes.contrastLight : null,
      highContrastDarkTheme: settings.systemContrast
          ? themes.contrastDark
          : null,
      builder: (context, child) => MediaQuery(
        data: interfaceMedia(
          MediaQuery.of(context),
          textScale: settings.textScale,
          motion: settings.motion,
        ),
        child: VaultBoundary(child: child!),
      ),
      themeMode: themeModeFor(settings.theme),
      themeAnimationDuration: Duration.zero,
      localizationsDelegates: interfaceLocalizations,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: localeFor(settings.language),
      localeListResolutionCallback: supportedLocale,
      home: const VaultHome(),
    );
  }
}

/// Match the opening and error screens to the same user preferences.
MediaQueryData interfaceMedia(
  MediaQueryData media, {
  required double textScale,
  required MotionChoice motion,
}) => media.copyWith(
  // Combine the user's and the system scale, up to twice the base size.
  textScaler: TextScaler.linear(
    math.min(media.textScaler.scale(1) * textScale, 2),
  ),
  disableAnimations: switch (motion) {
    MotionChoice.system => media.disableAnimations,
    MotionChoice.reduce => true,
    MotionChoice.full => false,
  },
);

ThemeMode themeModeFor(ThemeChoice choice) => switch (choice) {
  ThemeChoice.system => ThemeMode.system,
  ThemeChoice.dark => ThemeMode.dark,
  ThemeChoice.light => ThemeMode.light,
};

const interfaceLocalizations = [
  AppLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];

Locale? localeFor(Language language) => switch (language) {
  Language.system => null,
  Language.es => const Locale('es'),
  Language.en => const Locale('en'),
};

Locale supportedLocale(List<Locale>? locales, Iterable<Locale> supported) {
  for (final l in locales ?? const <Locale>[]) {
    for (final s in supported) {
      if (s.languageCode == l.languageCode) return s;
    }
  }
  return const Locale('en');
}
