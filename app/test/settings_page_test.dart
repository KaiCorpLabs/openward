// The settings page over a core that is not there: what each control saves,
// and that what deletes asks first.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/settings/open.dart';
import 'package:vaelik/settings/setting_row.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/src/rust/api/local_data.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'lock_fakes.dart';
import 'phone.dart';

class _Core extends LockCore {
  bool deleteAllFails = false;

  /// What is on disk stays as it is, and whoever waits for it is told: with
  /// [refuses], when it is asked for.
  bool diskFails = false;
  bool refuses = false;
  static const _readOnly = VaultError(
    kind: VaultErrorKind.storage,
    message: 'read-only',
  );

  @override
  void writeLocalDocument({required LocalDocument kind, required String json}) {
    if (refuses) throw _readOnly;
    if (!diskFails) super.writeLocalDocument(kind: kind, json: json);
  }

  @override
  void eraseLocalDocument({required LocalDocument kind}) {
    if (refuses) throw _readOnly;
    if (!diskFails) super.eraseLocalDocument(kind: kind);
  }

  @override
  Future<void> flushLocalDocument({required LocalDocument kind}) async {
    if (diskFails) throw _readOnly;
  }

  /// All but those going on, as the core does.
  @override
  Future<int> deleteAllLogs() async {
    if (deleteAllFails) {
      throw const VaultError(
        kind: VaultErrorKind.storage,
        message: 'read-only',
      );
    }
    final before = logList.length;
    logList = [
      for (final e in logList)
        if (e.end == LogEnd.open) e,
    ];
    logEvents.add(null);
    return before - logList.length;
  }
}

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  Finder key(String name) => find.byKey(ValueKey(name));

  /// The page at `section`, all of it in view, on a computer.
  Future<ProviderContainer> open(
    WidgetTester tester,
    _Core core,
    SettingsSection section,
  ) async {
    Device.debugMobile = false;
    final container = phoneContainer(core);
    // With a Mac's shortcuts there is one setting less.
    container
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(shortcutProfile: ShortcutProfile.pc));
    await startPhone(
      tester,
      container,
      size: const Size(1280, 3000),
      home: const Scaffold(body: SettingsPage()),
    );
    await tester.tap(key('settings.section.${section.name}'));
    await tester.pumpAndSettle();
    return container;
  }

  Map<String, Object?> saved(ProviderContainer container) =>
      jsonDecode(container.read(settingsFileProvider).readAsStringSync())
          as Map<String, Object?>;

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  group('each switch saves its setting, and no other:', () {
    for (final (section, switches) in [
      (SettingsSection.general, {'settings.readOsRelease': 'read_os_release'}),
      (
        SettingsSection.terminal,
        {
          'settings.persistentLocal': 'persistent_local',
          'settings.autocomplete': 'autocomplete',
          'settings.announceOutput': 'announce_output',
          'settings.copyOnSelect': 'copy_on_select',
          'settings.rightClickPaste': 'right_click_paste',
          'settings.highlight': 'highlight',
          'settings.terminalKeysFirst': 'terminal_keys_first',
        },
      ),
      (
        SettingsSection.logs,
        {
          'settings.logEverywhere': 'session_log',
          'settings.commandHistory': 'command_history',
          'settings.recentConnections': 'recent_connections',
        },
      ),
    ]) {
      testWidgets(section.name, (tester) async {
        final container = await open(tester, _Core(), section);
        for (final MapEntry(key: name, value: field) in switches.entries) {
          // Not on Windows.
          if (name == 'settings.persistentLocal' && !Device.persistentLocal) {
            expect(key(name), findsNothing);
            continue;
          }
          final before = saved(container);
          final was = before[field]! as bool;
          expect(tester.widget<Switch>(key(name)).value, was, reason: name);
          await tap(tester, key(name));
          expect(saved(container), {...before, field: !was}, reason: name);
          expect(tester.widget<Switch>(key(name)).value, !was, reason: name);
        }
        await endPhone(tester);
      });
    }

    testWidgets('the flash of the bell, and when a tab closes', (tester) async {
      final container = await open(tester, _Core(), SettingsSection.terminal);
      final before = saved(container);
      expect(before['bell_flash'], isTrue);
      await tap(
        tester,
        find.descendant(
          of: find.widgetWithText(SettingRow, l.bellFlash),
          matching: find.byType(Switch),
        ),
      );
      await tap(
        tester,
        find.descendant(
          of: find.widgetWithText(SettingRow, l.onExit),
          matching: find.text(l.onExitNever),
        ),
      );
      expect(saved(container), {
        ...before,
        'bell_flash': false,
        'on_exit': 'never',
      });
      await endPhone(tester);
    });
  });

  testWidgets('what the sidebar does is chosen apart from what it does over '
      'a session', (tester) async {
    final container = await open(tester, _Core(), SettingsSection.general);
    final before = saved(container);
    Finder choice(String name, String text) =>
        find.descendant(of: key(name), matching: find.text(text));
    await tap(tester, choice('settings.sidebar', l.sidebarRail));
    expect(saved(container), {...before, 'sidebar': 'rail'});
    await tap(tester, choice('settings.sidebarOnSession', l.onSessionHide));
    expect(saved(container), {
      ...before,
      'sidebar': 'rail',
      'sidebar_on_session': 'hide',
    });
    await endPhone(tester);
  });

  testWidgets('recording the local terminals is kept by the core', (
    tester,
  ) async {
    final core = _Core();
    await open(tester, core, SettingsSection.logs);
    await tap(tester, key('settings.logLocal'));
    expect(core.limits.recordLocal, isTrue);
    expect(core.limits.keepDays, 30, reason: 'the limits stay');
    expect(tester.widget<Switch>(key('settings.logLocal')).value, isTrue);
    await endPhone(tester);
  });

  testWidgets('without a history there is nothing to complete from', (
    tester,
  ) async {
    await open(tester, _Core(), SettingsSection.logs);
    await tap(tester, key('settings.commandHistory'));
    await tap(tester, key('settings.section.terminal'));
    final complete = tester.widget<Switch>(key('settings.autocomplete'));
    expect(complete.value, isFalse);
    expect(complete.onChanged, isNull);
    expect(find.text(l.autocompleteNeedsHistory), findsOneWidget);
    await endPhone(tester);
  });

  group('deleting every log', () {
    String usage(WidgetTester tester) =>
        tester.widget<Text>(key('settings.logUsage')).data!;
    _Core three() => _Core()
      ..logList = [
        logEntry('a'),
        logEntry('b', saved: true),
        logEntry('live', end: LogEnd.open),
      ];

    testWidgets('asks, and then only what goes on is left', (tester) async {
      final core = three();
      await open(tester, core, SettingsSection.logs);
      expect(usage(tester), contains(l.logsCount(3)));
      await tap(tester, key('settings.logDeleteAll'));
      expect(find.text(l.logsDeleteAllTitle), findsOneWidget);
      await tap(tester, find.text(l.cancel));
      expect(core.logList, hasLength(3));
      expect(usage(tester), contains(l.logsCount(3)));

      await tap(tester, key('settings.logDeleteAll'));
      await tap(tester, key('settings.logDeleteAll.confirm'));
      // The core tells of it, and it is read a moment after.
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.logList.single.id, 'live');
      expect(usage(tester), contains(l.logsCount(1)));
      await endPhone(tester);
    });

    testWidgets('says so if it cannot', (tester) async {
      final core = three()..deleteAllFails = true;
      await open(tester, core, SettingsSection.logs);
      await tap(tester, key('settings.logDeleteAll'));
      await tap(tester, key('settings.logDeleteAll.confirm'));
      expect(find.text(l.deleteFailed(l.errStorage)), findsOneWidget);
      expect(usage(tester), contains(l.logsCount(3)));
      await endPhone(tester);
    });
  });

  testWidgets('the command history is forgotten on disk too, once it is sure', (
    tester,
  ) async {
    final core = _Core()
      ..writeLocalDocument(
        kind: LocalDocument.history,
        json: jsonEncode({
          'version': 1,
          'commands': [
            for (final command in ['uptime', 'df -h'])
              {
                'command': command,
                'where': 'host:web',
                'label': 'web-1',
                'at': 1,
              },
          ],
        }),
      );
    String? kept() => core.readLocalDocument(kind: LocalDocument.history);
    await open(tester, core, SettingsSection.logs);
    final clear = key('settings.clearHistory');
    Finder says(int n) =>
        find.descendant(of: clear, matching: find.text(l.clearHistory(n)));
    expect(says(2), findsOneWidget);
    await tap(tester, clear);
    expect(find.text(l.clearHistoryTitle), findsOneWidget);
    await tap(tester, find.text(l.cancel));
    expect(kept(), contains('uptime'));
    expect(says(2), findsOneWidget);

    await tap(tester, clear);
    await tap(tester, find.widgetWithText(FilledButton, l.clearAction));
    expect(kept(), isNull);
    expect(says(0), findsOneWidget);
    expect(tester.widget<TextButton>(clear).onPressed, isNull);
    await endPhone(tester);
  });

  testWidgets('so are the recent connections, and the rest of what is used '
      'stays', (tester) async {
    final core = _Core()
      ..writeLocalDocument(
        kind: LocalDocument.recent,
        json: jsonEncode({
          'version': 1,
          'connections': [
            {'where': 'host:web', 'label': 'web-1', 'at': 1},
          ],
          'actions': {'settings': 3},
        }),
      );
    Map<String, Object?> kept() =>
        jsonDecode(core.readLocalDocument(kind: LocalDocument.recent)!)
            as Map<String, Object?>;
    await open(tester, core, SettingsSection.logs);
    final clear = key('settings.clearRecent');
    await tap(tester, clear);
    expect(find.text(l.clearRecentTitle), findsOneWidget);
    await tap(tester, find.text(l.cancel));
    expect(kept()['connections'], hasLength(1));

    await tap(tester, clear);
    await tap(tester, find.widgetWithText(FilledButton, l.clearAction));
    expect(kept()['connections'], isEmpty);
    expect(kept()['actions'], {'settings': 3});
    expect(tester.widget<TextButton>(clear).onPressed, isNull);
    await endPhone(tester);
  });

  group('what is not forgotten on disk is said, and stays in the list:', () {
    for (final (kind, button, document) in [
      (
        LocalDocument.history,
        'settings.clearHistory',
        {
          'version': 1,
          'commands': [
            {'command': 'uptime', 'where': 'local', 'label': '', 'at': 1},
          ],
        },
      ),
      (
        LocalDocument.recent,
        'settings.clearRecent',
        {
          'version': 1,
          'connections': [
            {'where': 'host:web', 'label': 'web-1', 'at': 1},
          ],
        },
      ),
    ]) {
      for (final atOnce in [true, false]) {
        testWidgets('${kind.name}, told ${atOnce ? 'at once' : 'later'}', (
          tester,
        ) async {
          final core = _Core()
            ..writeLocalDocument(kind: kind, json: jsonEncode(document));
          await open(tester, core, SettingsSection.logs);
          core
            ..refuses = atOnce
            ..diskFails = !atOnce;
          await tap(tester, key(button));
          await tap(tester, find.widgetWithText(FilledButton, l.clearAction));
          expect(find.text(l.deleteFailed(l.errStorage)), findsOneWidget);
          expect(core.readLocalDocument(kind: kind), isNotNull);
          // It can be asked for again.
          expect(tester.widget<TextButton>(key(button)).onPressed, isNotNull);

          core
            ..refuses = false
            ..diskFails = false;
          await tap(tester, key(button));
          await tap(tester, find.widgetWithText(FilledButton, l.clearAction));
          expect(core.readLocalDocument(kind: kind), isNull);
          expect(tester.widget<TextButton>(key(button)).onPressed, isNull);
          await endPhone(tester);
        });
      }
    }
  });
}
