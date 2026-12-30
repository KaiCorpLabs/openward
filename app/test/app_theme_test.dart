import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/app.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/security/boundary.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/welcome/whats_new.dart';

import 'lock_fakes.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  /// Folding the sidebar (⌘B) saves a setting; it must not make the themes
  /// again, which would rebuild the whole window, terminals included.
  test('the themes are made again only when a theme setting changes', () {
    final dir = Directory.systemTemp.createTempSync('app_theme');
    addTearDown(() => dir.deleteSync(recursive: true));
    final container = ProviderContainer(
      overrides: [
        settingsFileProvider.overrideWithValue(
          File('${dir.path}/settings.json'),
        ),
      ],
    );
    addTearDown(container.dispose);
    final first = container.read(materialThemesProvider);
    container
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(sidebar: SidebarMode.rail));
    expect(identical(container.read(materialThemesProvider), first), isTrue);
    container
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(darkTheme: 'fosforo'));
    expect(identical(container.read(materialThemesProvider), first), isFalse);
  });

  testWidgets('the settings the window is made with reach it at once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = await pumpApp(tester, LockCore(), seenNews: newsVersion);
    // What everything in the window is under.
    BuildContext inside() => tester.element(find.byType(VaultBoundary));
    Future<void> change(Settings Function(Settings) f) async {
      container.read(settingsProvider.notifier).update(f);
      await tester.pumpAndSettle();
    }

    for (final (choice, brightness) in [
      (ThemeChoice.light, Brightness.light),
      (ThemeChoice.dark, Brightness.dark),
    ]) {
      await change((s) => s.copyWith(theme: choice));
      expect(Theme.of(inside()).brightness, brightness);
    }
    for (final (choice, code) in [(Language.en, 'en'), (Language.es, 'es')]) {
      await change((s) => s.copyWith(language: choice));
      expect(Localizations.localeOf(inside()).languageCode, code);
    }
    for (final size in [0.8, 1.0]) {
      await change((s) => s.copyWith(textScale: size));
      expect(MediaQuery.textScalerOf(inside()).scale(10), 10 * size);
    }
    for (final (choice, still) in [
      (MotionChoice.reduce, true),
      (MotionChoice.full, false),
    ]) {
      await change((s) => s.copyWith(motion: choice));
      expect(MediaQuery.disableAnimationsOf(inside()), still);
    }
  });
}
