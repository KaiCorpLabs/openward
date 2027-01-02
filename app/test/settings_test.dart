import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/highlight_rules.dart';
import 'package:vaelik/core/schemes.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/l10n/l10n.dart' show Language;
import 'package:vaelik/ui/notices.dart' show appMessenger, tellSettingsNotSaved;
import 'package:vaelik/welcome/whats_new.dart';

void main() {
  test('settings go to JSON and back', () {
    const s = Settings(
      fontSize: 15,
      theme: ThemeChoice.light,
      language: Language.en,
      welcomed: true,
    );
    expect(Settings.fromJson(s.toJson()), s);
  });

  test('an old file (no language, no guide) gets the defaults', () {
    final s = Settings.fromJson({'font_size': 14, 'theme': 'dark'});
    expect(s.language, Language.system);
    expect(s.welcomed, isFalse);
    expect(s.fontSize, 14);
  });

  test('unknown values fall back one by one', () {
    final s = Settings.fromJson({'language': 'klingon', 'welcomed': 'yes'});
    expect(s.language, Language.system);
    expect(s.welcomed, isFalse);
  });

  test('themes, layers, imported schemes and accessibility come back', () {
    final s =
        const Settings(
              lightTheme: 'nativo',
              darkTheme: 'fosforo',
              textScale: 1.25,
              lineHeight: 1.35,
              minimumContrast: false,
              systemContrast: false,
              motion: MotionChoice.reduce,
              cursor: CursorChoice.bar,
              cursorBlink: true,
              bellFlash: false,
            )
            .copyWith(schemes: [knownSchemes.first])
            .withOverrides(
              'fosforo',
              (o) => o.copyWith(
                colors: () => 'grafito',
                terminalFont: () => 'Fira Code',
                terminal: TerminalColors.scheme,
                scheme: () => 'nord',
              ),
            );
    final back = Settings.fromJson(s.toJson());
    expect(back, s);
    expect(back.overrides['fosforo']!.terminalFont, 'Fira Code');
    expect(back.schemes.single.name, 'Solarized Dark');
    expect(back.systemContrast, isFalse);
    // A file from before it: the system is followed.
    expect(Settings.fromJson({'font_size': 13}).systemContrast, isTrue);
  });

  test('resetting a theme forgets its layers', () {
    final s = const Settings()
        .withOverrides('grafito', (o) => o.copyWith(shape: () => 'papel'))
        .withOverrides('grafito', (_) => const ThemeOverrides());
    expect(s.overrides, isEmpty);
  });

  test("a release's news is shown once, and not on a first run", () {
    expect(shouldShowNews(const Settings()), isFalse);
    const updated = Settings(welcomed: true);
    expect(shouldShowNews(updated), isTrue);
    final seen = updated.copyWith(seenNews: newsVersion);
    expect(shouldShowNews(seen), isFalse);
    expect(Settings.fromJson(seen.toJson()).seenNews, newsVersion);
    expect(updated.toJson().containsKey('seen_news'), isFalse);
  });

  test('the sidebar, the terminal margin and recent connections come back', () {
    const s = Settings(
      sidebar: SidebarMode.rail,
      sidebarOnSession: SidebarOnSession.hide,
      sidebarWidth: 320,
      libraryFolded: true,
      terminalPadding: 8,
      recentConnections: false,
    );
    expect(Settings.fromJson(s.toJson()), s);
    // An older file: the defaults (open, as it is, 272 px, 12 px).
    final old = Settings.fromJson({'font_size': 13});
    expect(old.sidebar, SidebarMode.open);
    expect(old.sidebarOnSession, SidebarOnSession.keep);
    expect(old.sidebarWidth, Settings.defaultSidebarWidth);
    expect(old.libraryFolded, isFalse);
    expect(old.terminalPadding, 12);
    expect(old.recentConnections, isTrue);
    // Out of range: the default.
    final wide = Settings.fromJson({
      'sidebar_width': 900,
      'terminal_padding': 40,
    });
    expect(wide.sidebarWidth, Settings.defaultSidebarWidth);
    expect(wide.terminalPadding, 12);
  });

  test('reading /etc/os-release everywhere is off unless chosen', () {
    expect(const Settings().readOsRelease, isFalse);
    const s = Settings(readOsRelease: true);
    expect(Settings.fromJson(s.toJson()), s);
    expect(Settings.fromJson({'font_size': 13}).readOsRelease, isFalse);
  });

  test('new output is read aloud unless turned off', () {
    expect(Settings.fromJson({'font_size': 13}).announceOutput, isTrue);
    final off = const Settings().copyWith(announceOutput: false);
    expect(Settings.fromJson(off.toJson()).announceOutput, isFalse);
    expect(off, isNot(const Settings()));
  });

  /// Option as Alt was a yes or no; now it says which.
  test('the Option keys as Alt: the old yes or no, and which', () {
    expect(
      Settings.fromJson({'option_as_alt': true}).optionAsAlt,
      OptionAltChoice.both,
    );
    expect(
      Settings.fromJson({'option_as_alt': false}).optionAsAlt,
      OptionAltChoice.off,
    );
    final left = const Settings(optionAsAlt: OptionAltChoice.left);
    expect(Settings.fromJson(left.toJson()).optionAsAlt, OptionAltChoice.left);
    expect(
      Settings.fromJson({'option_as_alt': 'odd'}).optionAsAlt,
      OptionAltChoice.off,
    );
  });

  test('the mouse, highlighting and shortcut choices come back', () {
    final rules = [
      ...defaultHighlights.map(
        (r) => r.id == 'ok' ? r.copyWith(enabled: false) : r,
      ),
      const HighlightRule(
        id: 'custom:1',
        name: 'Reintentos',
        pattern: r'\bretry\b',
        color: 11,
        caseSensitive: true,
      ),
    ];
    final s = const Settings().copyWith(
      copyOnSelect: true,
      rightClickPaste: true,
      highlight: false,
      highlightRules: rules,
      shortcutProfile: ShortcutProfile.pc,
      terminalKeysFirst: true,
    );
    final back = Settings.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, Object?>,
    );
    expect(back, s);
    expect(back.highlightRules, rules);
    expect(back.macShortcuts, isFalse);
    // The defaults: highlighting on with the app's rules, written as none.
    expect(const Settings().toJson().containsKey('highlight_rules'), isFalse);
    expect(Settings.fromJson(const {}).highlightRules, defaultHighlights);
    expect(Settings.fromJson(const {}).highlight, isTrue);
    // A broken rule is left out, not the rest.
    final odd = Settings.fromJson({
      'highlight_rules': [
        {'id': 'x', 'pattern': 'a', 'color': 99},
        defaultHighlights.first.toJson(),
      ],
    });
    expect(odd.highlightRules, [defaultHighlights.first]);
  });

  testWidgets('settings that cannot be saved say so once, until they are '
      'saved again', (tester) async {
    final dir = Directory.systemTemp.createTempSync('vaelik-test-');
    addTearDown(() => dir.deleteSync(recursive: true));
    // A file where their folder should be.
    final inTheWay = File('${dir.path}/data')..writeAsStringSync('');
    final file = File('${inTheWay.path}/settings.json');
    final container = ProviderContainer(
      overrides: [
        settingsFileProvider.overrideWithValue(file),
        tellNotSavedProvider.overrideWithValue(tellSettingsNotSaved),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: appMessenger,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    );
    final l = lookupAppLocalizations(const Locale('es'));
    final notice = find.text(l.settingsNotSaved);
    Future<void> change(Settings Function(Settings) to) async {
      container.read(settingsProvider.notifier).update(to);
      await tester.pumpAndSettle();
    }

    Future<void> dismiss() async {
      appMessenger.currentState!.hideCurrentSnackBar();
      await tester.pumpAndSettle();
    }

    await change((s) => s.copyWith(fontSize: 15));
    expect(notice, findsOneWidget);
    await change((s) => s.copyWith(copyOnSelect: true));
    await dismiss();
    expect(notice, findsNothing, reason: 'another one was waiting');
    final now = container.read(settingsProvider);
    expect((now.fontSize, now.copyOnSelect), (15, true));

    inTheWay.deleteSync();
    await change((s) => s.copyWith(welcomed: true));
    expect(notice, findsNothing);
    expect(readSettings(file), container.read(settingsProvider));
    expect(readSettings(file).fontSize, 15);

    file.parent.deleteSync(recursive: true);
    inTheWay.writeAsStringSync('');
    await change((s) => s.copyWith(fontSize: 16));
    expect(notice, findsOneWidget);
    await dismiss();
  });
}
