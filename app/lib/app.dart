import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/errors.dart';
import 'core/settings.dart';
import 'security/boundary.dart';
import 'security/lock_routes.dart';
import 'l10n/l10n.dart';
import 'ui/themes.dart';
import 'ui/tokens.dart';

/// The light and dark themes as the settings make them. Made again only
/// when what they come from changes: a new theme rebuilds everything under
/// it, terminals included, and most settings (the sidebar, ⌘B) have nothing
/// to do with it.
final materialThemesProvider = Provider<MaterialThemes>((ref) {
  ref.watch(
    settingsProvider.select(
      (s) => (s.lightTheme, s.darkTheme, s.overrides, s.schemes),
    ),
  );
  final s = ref.read(settingsProvider);
  return (
    light: materialTheme(resolveTheme(s, Brightness.light)),
    dark: materialTheme(resolveTheme(s, Brightness.dark)),
    contrastLight: materialTheme(contrastTheme(s, Brightness.light)),
    contrastDark: materialTheme(contrastTheme(s, Brightness.dark)),
  );
});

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
    final themes = ref.watch(materialThemesProvider);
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
      // Text size and fewer animations on top of what the system says.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            // The system's and the app's together, up to twice: past that
            // the window holds too little to be of use.
            textScaler: TextScaler.linear(
              math.min(mq.textScaler.scale(1) * settings.textScale, 2),
            ),
            disableAnimations: switch (settings.motion) {
              MotionChoice.system => mq.disableAnimations,
              MotionChoice.reduce => true,
              MotionChoice.full => false,
            },
          ),
          child: VaultBoundary(child: child!),
        );
      },
      themeMode: switch (settings.theme) {
        ThemeChoice.system => ThemeMode.system,
        ThemeChoice.dark => ThemeMode.dark,
        ThemeChoice.light => ThemeMode.light,
      },
      themeAnimationDuration: Duration.zero,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: switch (settings.language) {
        Language.system => null,
        Language.es => const Locale('es'),
        Language.en => const Locale('en'),
      },
      // A system language other than these two gets English.
      localeListResolutionCallback: (locales, supported) {
        for (final l in locales ?? const <Locale>[]) {
          for (final s in supported) {
            if (s.languageCode == l.languageCode) return s;
          }
        }
        return const Locale('en');
      },
      home: const VaultHome(),
    );
  }
}
