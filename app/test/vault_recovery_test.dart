import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/recovery.dart';
import 'package:vaelik/security/settings.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/vigia.dart';

import 'fakes.dart';

/// The system's save dialog, answered.
class _Save extends FileSelectorPlatform {
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => const FileSaveLocation('/synthetic/kit.pdf');
}

class RecoveryCore extends FakeVaelik {
  /// Whatever its length, the core finds it easy to guess.
  bool weak = false;
  @override
  Future<PasswordStrength> passwordStrength({required String password}) async {
    final strength = await super.passwordStrength(password: password);
    return !weak
        ? strength
        : PasswordStrength(
            length: strength.length,
            least: strength.least,
            score: 1,
            enough: false,
          );
  }

  static const kit =
      'VKRK1-0001-0002-0003-0004-0005-0006-0007-0008-0009-000A-000B-000C-000D-000E-000F-0010-12345678';
  int cancelled = 0;
  int confirmed = 0;
  int changes = 0;
  int prepared = 0;
  bool? usedKit;
  Completer<void>? waiting;

  /// What the core says to a change of password.
  VaultError? refusal;

  /// Sessions being recorded, which the core tells of before the kit.
  bool recording = false;

  /// A kit prepared, and the tries it has left: as the core
  /// (`VaultSession::complete_setup`), wrong groups leave it waiting and
  /// the fifth time it is gone.
  int _tries = 0;

  static VaultError said(VaultErrorKind kind) =>
      VaultError(kind: kind, message: 'the core on ${kind.name}');

  String _prepare() {
    prepared++;
    _tries = 5;
    return kit;
  }

  @override
  Future<String> prepareVault({required String password}) async {
    if (recording) throw said(VaultErrorKind.sessionsOpen);
    if (password == 'aaaaaaaaaaaaaaaa') throw said(VaultErrorKind.weakPassword);
    return _prepare();
  }

  @override
  Future<String> prepareRecoveryKit({required String password}) async {
    if (password != 'current public password') {
      throw said(VaultErrorKind.credential);
    }
    return _prepare();
  }

  @override
  Future<Uint8List> preparedRecoveryQr() async =>
      Uint8List.fromList([1, 0, 1, 0, 1, 0, 1, 0, 1]);
  @override
  Future<void> cancelVaultSetup() async {
    cancelled++;
    _tries = 0;
  }

  @override
  Future<void> completeVaultSetup({
    required String group3,
    required String group12,
  }) async {
    if (_tries == 0) throw said(VaultErrorKind.setupExpired);
    if (group3 != '0003' || group12 != '000C') {
      _tries--;
      throw said(
        _tries == 0 ? VaultErrorKind.setupExpired : VaultErrorKind.kitGroups,
      );
    }
    _tries = 0;
    confirmed++;
  }

  /// What the sheet was asked to be.
  (bool, String)? sheet;
  @override
  Future<void> exportPreparedRecovery({
    required String path,
    required bool spanish,
    required String date,
  }) async => sheet = (spanish, date);

  @override
  Future<void> changeVaultPassword({
    required String authorization,
    required bool useKit,
    required String password,
  }) async {
    changes++;
    usedKit = useKit;
    if (waiting != null) await waiting!.future;
    if (refusal case final e?) throw e;
  }
}

Widget harness(RecoveryCore core, Widget child) => ProviderScope(
  overrides: [vaelikProvider.overrideWithValue(core)],
  child: MaterialApp(
    theme: materialTheme(OwThemes.grafito),
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  ),
);

/// Types in a field and lets what follows from it happen: the strength is
/// asked a moment after the last letter.
Future<void> type(WidgetTester tester, String key, String text) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

/// The button that goes on; what it says, and whether it can be pressed.
final next = find.byKey(const ValueKey('vault.setup.next'));
bool can(WidgetTester tester) =>
    tester
        .widget<FilledButton>(
          find.descendant(of: next, matching: find.byType(FilledButton)),
        )
        .onPressed !=
    null;
Future<void> go(WidgetTester tester) async {
  await tester.tap(next);
  await tester.pumpAndSettle();
}

/// From the password to its groups, with the kit said to be saved.
Future<void> toGroups(WidgetTester tester) async {
  await go(tester);
  expect(find.text(RecoveryCore.kit), findsOneWidget);
  await tester.ensureVisible(find.byType(CheckboxListTile));
  await tester.tap(find.byType(CheckboxListTile));
  await tester.pumpAndSettle();
  await go(tester);
}

Future<void> end(WidgetTester tester, RecoveryCore core) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await core.securityEvents.close();
}

/// The setup in a dialog of its own, as the app opens it.
Widget opener({bool regenerate = false}) => Builder(
  builder: (context) => TextButton(
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => VaultSetup(regenerate: regenerate),
    ),
    child: const Text('open'),
  ),
);

void main() {
  testWidgets('wrong groups are said to be, and the same kit is confirmed '
      'again (SG-109)', (tester) async {
    final core = RecoveryCore();
    await tester.pumpWidget(harness(core, opener()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await type(tester, 'vault.newPassword', 'strong public password');
    await type(tester, 'vault.confirmPassword', 'strong public password');
    await toGroups(tester);
    expect(can(tester), isFalse, reason: 'nothing typed yet');
    await type(tester, 'vault.group3', '0003');
    await type(tester, 'vault.group12', 'OOOC');
    await go(tester);
    expect(
      find.textContaining('not groups 3 and 12 of this kit'),
      findsOneWidget,
    );
    // What was typed can be looked at, and the keyboard is there to mend it.
    final third = find.byKey(const ValueKey('vault.group3'));
    expect(tester.widget<TextField>(third).controller!.text, '0003');
    expect(tester.widget<TextField>(third).focusNode!.hasFocus, isTrue);
    await tester.tap(find.byTooltip('Show password').first);
    await tester.pump();
    expect(tester.widget<TextField>(third).obscureText, isFalse);
    await type(tester, 'vault.group12', '000C');
    await go(tester);
    expect(find.byType(VaultSetup), findsNothing);
    expect((core.prepared, core.confirmed), (1, 1));
    await end(tester, core);
  });

  testWidgets('a kit that is no longer good goes back to the password, and '
      'says what to do with its sheet (SG-109)', (tester) async {
    for (final regenerate in [false, true]) {
      final core = RecoveryCore();
      await tester.pumpWidget(harness(core, opener(regenerate: regenerate)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      Future<void> password() async {
        if (regenerate) {
          await type(tester, 'vault.authorization', 'current public password');
        } else {
          await type(tester, 'vault.newPassword', 'strong public password');
          await type(tester, 'vault.confirmPassword', 'strong public password');
        }
      }

      await password();
      await toGroups(tester);
      await type(tester, 'vault.group3', '0000');
      await type(tester, 'vault.group12', '0000');
      for (var i = 0; i < 5; i++) {
        await go(tester);
      }
      expect(find.textContaining('That kit is no longer good'), findsOneWidget);
      expect(
        find.textContaining('Your previous kit still works'),
        regenerate ? findsOneWidget : findsNothing,
      );
      expect(can(tester), isFalse, reason: 'the password is asked again');
      await password();
      await toGroups(tester);
      await type(tester, 'vault.group3', '0003');
      await type(tester, 'vault.group12', '000C');
      await go(tester);
      expect((core.prepared, core.confirmed), (2, 1));
      await end(tester, core);
    }
  });

  testWidgets('open sessions are told of before there is a kit, with the '
      'password still typed (SG-109)', (tester) async {
    final core = RecoveryCore()..recording = true;
    await tester.pumpWidget(harness(core, opener()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await type(tester, 'vault.newPassword', 'strong public password');
    await type(tester, 'vault.confirmPassword', 'strong public password');
    await go(tester);
    expect(find.textContaining('sessions are being recorded'), findsOneWidget);
    expect(find.text(RecoveryCore.kit), findsNothing);
    core.recording = false;
    await go(tester);
    expect(find.text(RecoveryCore.kit), findsOneWidget);
    await end(tester, core);
  });

  testWidgets('the password says what it lacks, and the button waits for it '
      '(DS-108)', (tester) async {
    final core = RecoveryCore();
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(harness(core, const VaultSetup()));
    await tester.pumpAndSettle();
    expect(find.text('minimum'), findsOneWidget);
    expect(can(tester), isFalse);
    await type(tester, 'vault.newPassword', 'short one');
    expect(
      find.textContaining('3 characters short of the minimum'),
      findsOneWidget,
    );
    expect(can(tester), isFalse);
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('Password strength'))
          .getSemanticsData()
          .value,
      contains('3 characters short'),
    );
    // Long, and still the first anyone would try: only the core tells.
    core.weak = true;
    await type(tester, 'vault.newPassword', 'aaaaaaaaaaaaaaaa');
    expect(find.textContaining('Easy to guess'), findsOneWidget);
    expect(can(tester), isFalse);
    core.weak = false;
    await type(tester, 'vault.newPassword', 'strong public password');
    expect(find.text('Very strong.'), findsOneWidget);
    expect(can(tester), isTrue);
    // Nothing typed is nothing measured.
    await type(tester, 'vault.newPassword', '');
    expect(can(tester), isFalse);
    semantics.dispose();
    await end(tester, core);
  });

  testWidgets('what the core refuses has its own words, and the core\'s in '
      '«Details» (DS-108)', (tester) async {
    final core = RecoveryCore()
      ..refusal = RecoveryCore.said(VaultErrorKind.kitMissing);
    await tester.pumpWidget(harness(core, const VaultPasswordChange()));
    await tester.pumpAndSettle();
    final change = find.widgetWithText(FilledButton, 'Change password');
    Future<void> again() async {
      await type(tester, 'vault.authorization', 'current public password');
      await type(tester, 'vault.newPassword', 'strong new public password');
      await type(tester, 'vault.confirmPassword', 'strong new public password');
      await tester.tap(change);
      await tester.pumpAndSettle();
    }

    await again();
    expect(find.textContaining('did not keep its kit'), findsOneWidget);
    await tester.ensureVisible(find.text('Details'));
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('the core on kitMissing'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Close'));
    await tester.pumpAndSettle();
    // Nothing to add to a password that is not the right one.
    core.refusal = RecoveryCore.said(VaultErrorKind.credential);
    await again();
    expect(find.text('That is not the right password.'), findsOneWidget);
    expect(find.text('Details'), findsNothing);
    await end(tester, core);
  });

  testWidgets('the sheet is in the language of the app and of today '
      '(DS-161)', (tester) async {
    final was = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _Save();
    addTearDown(() => FileSelectorPlatform.instance = was);
    final core = RecoveryCore();
    for (final language in ['es', 'en']) {
      await saveRecoveryPdf(core, lookupAppLocalizations(Locale(language)));
      final now = DateTime.now();
      String two(int n) => '$n'.padLeft(2, '0');
      expect(core.sheet, (
        language == 'es',
        '${now.year}-${two(now.month)}-${two(now.day)}',
      ));
    }
    await core.securityEvents.close();
  });

  testWidgets(
    'replacement requires password and saved-kit proof before activation',
    (tester) async {
      final core = RecoveryCore();
      await tester.pumpWidget(
        harness(core, const VaultSetup(regenerate: true)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Regenerate recovery kit'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RecoveryQr), findsNothing);
      expect(find.text('That is not the right password.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'current public password');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Regenerate recovery kit'),
      );
      await tester.pumpAndSettle();
      expect(find.text(RecoveryCore.kit), findsOneWidget);
      expect(find.byType(RecoveryQr), findsOneWidget);
      expect(core.confirmed, 0);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'I have saved it'),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'I have saved it'));
      await tester.pumpAndSettle();
      expect(find.text(RecoveryCore.kit), findsNothing);
      expect(find.byType(RecoveryQr), findsNothing);
      expect(core.confirmed, 0);
      await tester.enterText(find.byType(TextField).at(0), '0003');
      await tester.enterText(find.byType(TextField).at(1), '000C');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Activate new kit'));
      await tester.pumpAndSettle();
      expect(core.confirmed, 1);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'password mismatch stays local; rejection clears authorization; kit can authorize a retry',
    (tester) async {
      final core = RecoveryCore()
        ..refusal = RecoveryCore.said(VaultErrorKind.credential);
      await tester.pumpWidget(harness(core, const VaultPasswordChange()));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'current public password');
      await tester.enterText(fields.at(1), 'strong new public password');
      await tester.enterText(fields.at(2), 'different');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
      await tester.pumpAndSettle();
      expect(core.changes, 0);
      expect(find.text('Passwords do not match.'), findsOneWidget);
      await tester.enterText(fields.at(2), 'strong new public password');
      await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
      await tester.pumpAndSettle();
      expect(core.changes, 1);
      expect(tester.widget<TextField>(fields.at(0)).controller!.text, isEmpty);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.enterText(fields.at(0), RecoveryCore.kit);
      await tester.pump();
      core.refusal = null;
      await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
      await tester.pumpAndSettle();
      expect(core.changes, 2);
      expect(core.usedKit, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'late password change completion does not use disposed controllers',
    (tester) async {
      final core = RecoveryCore()..waiting = Completer<void>();
      await tester.pumpWidget(harness(core, const VaultPasswordChange()));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'current public password');
      await tester.enterText(fields.at(1), 'strong new public password');
      await tester.enterText(fields.at(2), 'strong new public password');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      core.waiting!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await core.securityEvents.close();
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('Vigía keeps kit steps and confirmation in reach at $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(760, 480);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final core = RecoveryCore();
      await tester.pumpWidget(Vigia(child: harness(core, opener())));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final progress = find.byKey(const ValueKey('vigia.security.progress'));
      final pos = tester.getTopRight(progress);
      final action = tester.getBottomRight(next);
      await type(tester, 'vault.newPassword', 'strong public password');
      await type(tester, 'vault.confirmPassword', 'strong public password');
      await go(tester);
      expect(find.text(RecoveryCore.kit), findsOneWidget);
      expect(tester.getTopRight(progress), pos);
      expect(tester.getBottomRight(next), action);
      expect(can(tester), isFalse);
      final saved = find.byType(CheckboxListTile);
      await tester.ensureVisible(saved);
      await tester.pumpAndSettle();
      await tester.tap(saved);
      await tester.pumpAndSettle();
      await go(tester);
      expect(find.text(RecoveryCore.kit), findsNothing);
      expect(tester.getTopRight(progress), pos);
      expect(tester.getBottomRight(next), action);
      await type(tester, 'vault.group3', '0003');
      await type(tester, 'vault.group12', '000C');
      await go(tester);
      expect((core.prepared, core.confirmed), (1, 1));
      await end(tester, core);
    });
  }
}
