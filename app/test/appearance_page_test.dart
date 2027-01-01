// Ajustes › Apariencia: the gallery, which says which of the two themes it
// chooses, and what the system's contrast does to it.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/settings/appearance_page.dart';

void main() {
  final l = lookupAppLocalizations(const Locale('es'));
  final lightSlot = find.byKey(const ValueKey('theme.slot.light'));
  final darkSlot = find.byKey(const ValueKey('theme.slot.dark'));
  final notice = find.byKey(const ValueKey('theme.notice'));
  final contrast = find.byKey(const ValueKey('a11y.systemContrast'));
  Finder card(String family) => find.byKey(ValueKey('family.$family'));

  /// The section in a window with the themes that the settings make, the
  /// system in light unless told.
  Future<ProviderContainer> pump(
    WidgetTester tester, [
    Settings settings = const Settings(),
    Brightness system = Brightness.light,
  ]) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = system;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final dir = Directory.systemTemp.createTempSync('appearance');
    addTearDown(() => dir.deleteSync(recursive: true));
    final container = ProviderContainer(
      overrides: [
        settingsFileProvider.overrideWithValue(
          File('${dir.path}/settings.json'),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(settingsProvider.notifier).update((_) => settings);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            final themes = ref.watch(materialThemesProvider);
            return MaterialApp(
              theme: themes.light,
              darkTheme: themes.dark,
              themeMode: switch (ref.watch(settingsProvider).theme) {
                ThemeChoice.system => ThemeMode.system,
                ThemeChoice.light => ThemeMode.light,
                ThemeChoice.dark => ThemeMode.dark,
              },
              themeAnimationDuration: Duration.zero,
              locale: const Locale('es'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: AppearanceSection()),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  bool chosen(WidgetTester tester, String family) => tester
      .widget<Semantics>(
        find.ancestor(of: card(family), matching: find.byType(Semantics)).first,
      )
      .properties
      .selected!;

  testWidgets('the gallery chooses the theme for light or for dark, and says '
      'when it is the one not on screen', (tester) async {
    final container = await pump(tester);
    Settings settings() => container.read(settingsProvider);

    // What is on screen first: the themes for light.
    expect(card('papel'), findsOneWidget);
    expect(card('nativo'), findsOneWidget);
    expect(card('monitor'), findsNothing);
    expect(chosen(tester, 'papel'), isTrue);
    expect(notice, findsNothing);

    await tap(tester, darkSlot);
    expect(card('papel'), findsNothing);
    expect(card('nativo'), findsOneWidget);
    expect(chosen(tester, 'grafito'), isTrue);
    expect(find.text(l.themeSlotHiddenDark), findsOneWidget);

    await tap(tester, card('monitor'));
    expect(settings().darkTheme, 'monitor');
    expect(settings().lightTheme, 'papel');
    expect(settings().theme, ThemeChoice.system);
    expect(chosen(tester, 'monitor'), isTrue);

    await tap(tester, lightSlot);
    expect(notice, findsNothing);
    await tap(tester, card('nativo'));
    expect(settings().lightTheme, 'nativo');
    expect(settings().darkTheme, 'monitor');
  });

  testWidgets('with a fixed mode, a theme for the other one changes the mode', (
    tester,
  ) async {
    final container = await pump(
      tester,
      const Settings(theme: ThemeChoice.dark),
    );
    expect(chosen(tester, 'grafito'), isTrue);
    await tap(tester, lightSlot);
    expect(container.read(settingsProvider).theme, ThemeChoice.dark);
    await tap(tester, card('nativo'));
    final s = container.read(settingsProvider);
    expect(s.theme, ThemeChoice.light);
    expect(s.lightTheme, 'nativo');
    expect(s.darkTheme, 'grafito');
    expect(card('papel'), findsOneWidget);
    expect(chosen(tester, 'nativo'), isTrue);
  });

  testWidgets('another mode brings the gallery back to what is on screen', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, darkSlot);
    expect(card('papel'), findsNothing);
    await tap(tester, find.text(l.themeLight));
    expect(card('papel'), findsOneWidget);
    expect(card('monitor'), findsNothing);
  });

  testWidgets('a theme for dark in the colors of a light one is still the one '
      'for dark', (tester) async {
    for (final mode in [ThemeChoice.system, ThemeChoice.dark]) {
      final container = await pump(
        tester,
        Settings(
          theme: mode,
          overrides: const {'grafito': ThemeOverrides(colors: 'papel')},
        ),
        Brightness.dark,
      );
      expect(
        Theme.of(tester.element(card('grafito'))).brightness,
        Brightness.light,
        reason: 'its colors',
      );
      expect(card('papel'), findsNothing);
      expect(chosen(tester, 'grafito'), isTrue);
      expect(notice, findsNothing);
      await tap(tester, darkSlot);
      expect(notice, findsNothing, reason: 'it is on screen');
      await tap(tester, card('monitor'));
      final s = container.read(settingsProvider);
      expect((s.theme, s.lightTheme, s.darkTheme), (mode, 'papel', 'monitor'));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the chosen card has a tick, and not only another color', (
    tester,
  ) async {
    await pump(tester);
    Finder tick(String family) =>
        find.descendant(of: card(family), matching: find.byIcon(Icons.check));
    expect(tick('papel'), findsOneWidget);
    expect(tick('nativo'), findsNothing);
    // Those for dark, which change nothing around when chosen.
    await tap(tester, darkSlot);
    final name = find.descendant(
      of: card('monitor'),
      matching: find.byType(Text),
    );
    final before = tester.getSize(name);
    expect(tick('grafito'), findsOneWidget);
    expect(tick('monitor'), findsNothing);
    await tap(tester, card('monitor'));
    expect(tick('grafito'), findsNothing);
    expect(tick('monitor'), findsOneWidget);
    expect(tester.getSize(name), before, reason: 'the name stays as it was');
  });

  testWidgets('a setting that names no family marks the card in use', (
    tester,
  ) async {
    await pump(tester, const Settings(lightTheme: 'contraste-claro'));
    expect(chosen(tester, 'papel'), isTrue);
    expect(chosen(tester, 'contraste'), isFalse);
  });

  testWidgets("while the system's contrast is in charge, the gallery says so", (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
    final container = await pump(tester);
    expect(find.text(l.themeSystemContrast), findsOneWidget);
    await tap(tester, contrast);
    expect(container.read(settingsProvider).systemContrast, isFalse);
    expect(notice, findsNothing);
  });

  testWidgets(
    'the switch is where the system can ask for contrast, and has a name',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);
      if (debugDefaultTargetPlatformOverride == TargetPlatform.macOS) {
        expect(contrast, findsNothing);
      } else {
        expect(
          tester.getSemantics(contrast).getSemanticsData().label,
          contains(l.systemContrast),
        );
        // Older versions of Android do not tell Flutter.
        final android =
            debugDefaultTargetPlatformOverride == TargetPlatform.android;
        expect(
          find.text(l.systemContrastHelpAndroid),
          android ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(l.systemContrastHelp),
          android ? findsNothing : findsOneWidget,
        );
      }
      semantics.dispose();
    },
    variant: TargetPlatformVariant.all(excluding: {TargetPlatform.fuchsia}),
  );
}
