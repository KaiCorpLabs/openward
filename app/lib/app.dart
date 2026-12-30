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

/// The light and dark themes as the settings make them. Made again only
/// when what they come from changes: a new theme rebuilds everything under
/// it, terminals included, and most settings (the sidebar, ⌘B) have nothing
/// to do with it.
final materialThemesProvider = Provider<({ThemeData light, ThemeData dark})>((
  ref,
) {
  ref.watch(
    settingsProvider.select(
      (s) => (s.lightTheme, s.darkTheme, s.overrides, s.schemes),
    ),
  );
  final s = ref.read(settingsProvider);
  return (
    light: materialTheme(resolveTheme(s, Brightness.light)),
    dark: materialTheme(resolveTheme(s, Brightness.dark)),
  );
});

class OpenWardApp extends ConsumerWidget {
  const OpenWardApp({super.key});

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
        ),
      ),
    );
    final themes = ref.watch(materialThemesProvider);
    return MaterialApp(
      title: 'OpenWard',
      scaffoldMessengerKey: appMessenger,
      navigatorKey: appNavigator,
      navigatorObservers: [ref.watch(lockRoutesProvider)],
      debugShowCheckedModeBanner: false,
      // The themes chosen for light and for dark, with their layers.
      theme: themes.light,
      darkTheme: themes.dark,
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
