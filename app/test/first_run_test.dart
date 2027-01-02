// The guide of the first run.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/welcome/first_run.dart';
import 'package:vaelik/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// With what there is in `~/.ssh/config` to bring: nothing, unless told.
class _Core extends LockCore {
  _Core([this.aliases = const []]);

  final List<String> aliases;
  final report = Completer<ImportReport>();
  final asked = <List<String>?>[];

  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async => [
    for (final a in aliases)
      ImportPreview(
        alias: a,
        address: '$a.example.com',
        jumps: const [],
        existing: false,
        tunnels: 0,
      ),
  ];

  @override
  Future<ImportReport> importSshConfig({
    String? file,
    List<String>? only,
  }) async {
    asked.add(only);
    final came = await report.future;
    tellChange();
    return came;
  }
}

ImportReport _report([List<ImportWarning> warnings = const []]) => ImportReport(
  groupId: 'ssh-config',
  created: 1,
  skipped: 0,
  tunnels: 0,
  agentForwards: 0,
  warnings: warnings,
);

void main() {
  setUpAll(initPhone);

  testWidgets('the number of the current step reads on its fill', (
    tester,
  ) async {
    // Here what goes on the main button does not read on the accent.
    final theme = OwThemes.papel;
    await startPhone(
      tester,
      phoneContainer(_Core()),
      home: const FirstRun(),
      theme: theme,
    );
    expect(
      tester.widget<Text>(find.text('1')).style!.color,
      theme.colors.onAccent,
    );
    expect(theme.colors.onAccent, isNot(theme.colors.onPrimary));
    await endPhone(tester);
  });

  testWidgets('the chosen look has a tick, and not only another color', (
    tester,
  ) async {
    await startPhone(
      tester,
      phoneContainer(_Core()),
      home: const FirstRun(),
      theme: OwThemes.papel,
    );
    final l = lookupAppLocalizations(const Locale('es'));
    Future<void> tap(Finder what) async {
      await tester.ensureVisible(what);
      await tester.pump();
      await tester.tap(what);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Finder tick(String look) => find.descendant(
      of: find.ancestor(of: find.text(look), matching: find.byType(InkWell)),
      matching: find.byIcon(Icons.check),
    );

    await tap(find.text(l.next));
    final name = find.text(l.themeLight);
    final before = tester.getSize(name);
    // With large text a word of it would not fit in less.
    final card = find.ancestor(of: name, matching: find.byType(InkWell));
    expect(
      before.width,
      tester.getSize(card).width - 2 * (OwSpace.s4 + 2),
      reason: 'the name has the whole card',
    );
    expect(tick(l.themeSystem), findsOneWidget);
    expect(tick(l.themeLight), findsNothing);
    expect(tick(l.themeDark), findsNothing);
    await tap(name);
    expect(tick(l.themeSystem), findsNothing);
    expect(tick(l.themeLight), findsOneWidget);
    expect(tick(l.themeDark), findsNothing);
    expect(tester.getSize(name), before, reason: 'the name stays as it was');
    await endPhone(tester);
  });

  group('the hosts of ~/.ssh/config', () {
    final l = lookupAppLocalizations(const Locale('es'));

    Future<_Core> open(WidgetTester tester) async {
      Device.debugMobile = false;
      final core = _Core(['web', 'db']);
      await startPhone(
        tester,
        phoneContainer(core),
        size: const Size(1280, 1200),
        home: const FirstRun(),
      );
      await tester.pumpAndSettle();
      return core;
    }

    testWidgets('only those picked come in, once', (tester) async {
      final core = await open(tester);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'db'));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, l.importN(1));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(core.asked, [
        ['web'],
      ]);
      expect(
        tester.widget<FilledButton>(button).onPressed,
        isNull,
        reason: 'it is on its way',
      );
      expect(find.text(l.appearanceStepTitle), findsNothing);
      core.report.complete(_report());
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(l.appearanceStepTitle), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('what did not come in is told before going on', (tester) async {
      final core = await open(tester);
      await tester.tap(find.text(l.importN(2)));
      core.report.complete(
        _report(const [
          ImportWarning(
            file: '/tmp/.ssh/config',
            line: 7,
            kind: ImportWarningKind.match,
            subject: '',
            detail: '',
          ),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.reportNotEverything), findsOneWidget);
      expect(find.text(l.appearanceStepTitle), findsNothing);
      await tester.tap(find.text(l.ok));
      await tester.pumpAndSettle();
      expect(find.text(l.appearanceStepTitle), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('an import that fails says so, and the guide goes on', (
      tester,
    ) async {
      final core = await open(tester);
      await tester.tap(find.text(l.importN(2)));
      core.report.completeError(
        const VaultError(kind: VaultErrorKind.invalid, message: 'no'),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.importFailed(l.errInvalid)), findsOneWidget);
      await tester.tap(find.text(l.next));
      await tester.pumpAndSettle();
      expect(find.text(l.readyTitle), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('«not now» brings none', (tester) async {
      final core = await open(tester);
      await tester.tap(find.text(l.notNow));
      await tester.pumpAndSettle();
      expect(core.asked, isEmpty);
      expect(find.text(l.appearanceStepTitle), findsOneWidget);
      await endPhone(tester);
    });
  });

  group('once it is done, it does not come back:', () {
    final l = lookupAppLocalizations(const Locale('es'));
    for (final (how, taps) in [
      ('skipped', [l.skipGuide]),
      ('to its end', [l.next, l.next, l.start]),
    ]) {
      testWidgets(how, (tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // The test font is twice as wide as a real one.
        tester.platformDispatcher.textScaleFactorTestValue = 0.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final core = _Core()
          ..hostList = []
          ..groupList = [];
        final container = await pumpApp(tester, core, welcomed: false);
        Map<String, Object?> saved() =>
            jsonDecode(container.read(settingsFileProvider).readAsStringSync())
                as Map<String, Object?>;
        for (final text in taps) {
          expect(find.byType(FirstRun), findsOneWidget);
          expect(saved()['welcomed'], isFalse);
          await tester.tap(find.text(text));
          await tester.pumpAndSettle();
        }
        expect(find.byType(FirstRun), findsNothing);
        expect(saved()['welcomed'], isTrue);
        // Nor is what is new told to who has just arrived.
        expect(saved()['seen_news'], newsVersion);
      });
    }
  });
}
