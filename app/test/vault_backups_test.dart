import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/save_file.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/backups.dart';
import 'package:vaelik/src/rust/api/backups.dart';
import 'package:vaelik/src/rust/api/quarantine.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

class Core extends FakeVaelik {
  int exports = 0, restores = 0, previews = 0;
  bool empty = true;

  /// How many damaged records the copy goes without.
  int leftOut = 0;

  /// What the file to restore says it is, and what was written.
  BackupFormat found = BackupFormat.encrypted;
  VaultError? unread;
  BackupFormat? exported;

  /// The name is there already.
  bool taken = false;
  bool? usedKit;

  /// What the core says to a password that is not the right one.
  static const wrong = VaultError(
    kind: VaultErrorKind.credential,
    message: 'the password or recovery kit is wrong',
  );
  @override
  Future<int> exportVaultBackup({
    required String path,
    required BackupFormat format,
    required String password,
    required bool acknowledgePlaintext,
  }) async {
    exports++;
    exported = format;
    if (format != BackupFormat.json) {
      if (taken) {
        throw const VaultError(
          kind: VaultErrorKind.exists,
          message: 'File exists (os error 17)',
        );
      }
      expect(password, isEmpty);
      return leftOut;
    }
    expect(acknowledgePlaintext, isTrue);
    if (password != 'current password') {
      exports--;
      throw wrong;
    }
    return leftOut;
  }

  @override
  Future<BackupFormat> vaultBackupFormat({required String path}) async {
    if (unread case final e?) throw e;
    return found;
  }

  @override
  Future<BackupPreview> previewVaultBackup({
    required String path,
    required String credential,
    required bool useKit,
  }) async {
    previews++;
    usedKit = useKit;
    if (credential == 'wrong') throw wrong;
    if (credential == 'damaged copy') {
      throw const VaultError(
        kind: VaultErrorKind.notABackup,
        message: 'the file is not a backup: authentication failed',
      );
    }
    return BackupPreview(
      format: found,
      items: 3,
      secrets: 1,
      unreadable: 0,
      digest: 'checked-file',
      destinationEmpty: empty,
    );
  }

  @override
  Future<void> restoreVaultBackup({
    required String path,
    required String credential,
    required bool useKit,
    required String expectedDigest,
    required bool confirmed,
  }) async {
    expect(expectedDigest, 'checked-file');
    expect(confirmed, isTrue);
    restores++;
    tellChange();
  }
}

Widget harness(
  Core core, {
  BackupFormat? format,
  Future<bool> Function()? keep,
}) => ProviderScope(
  overrides: [vaelikProvider.overrideWithValue(core)],
  child: MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => VaultBackupDialog(
              path: '/synthetic/backup',
              format: format,
              keep: keep,
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  ),
);

/// The section of the settings.
Widget page(Core core) => ProviderScope(
  overrides: [vaelikProvider.overrideWithValue(core)],
  child: MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: materialTheme(OwThemes.grafito),
    home: const Scaffold(body: SingleChildScrollView(child: VaultBackups())),
  ),
);
void main() {
  testWidgets('a copy that 0.4 encrypted says what to bring instead', (
    t,
  ) async {
    final core = Core()
      ..unread = const VaultError(
        kind: VaultErrorKind.beforeRename,
        message: 'encrypted before the change of name',
      );
    await t.pumpWidget(harness(core));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.textContaining('export that vault as JSON'), findsOneWidget);
    expect(core.previews, 0);
    expect(core.restores, 0);
  });
  testWidgets('a copy without the damaged records says how many it lacks', (
    t,
  ) async {
    final core = Core()
      ..leftOut = 2
      ..damaged = [
        for (final id in ['a', 'b'])
          QuarantineView(
            key: 'row:$id',
            kind: QuarantineKind.record,
            damage: DamageKind.unauthenticated,
            name: id,
          ),
        const QuarantineView(
          key: 'document:history',
          kind: QuarantineKind.history,
          damage: DamageKind.malformed,
          name: 'history.json',
        ),
      ];
    await t.pumpWidget(harness(core, format: BackupFormat.json));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    // Before: the history is not a record, and is in no copy.
    expect(
      find.text('2 records are damaged: they will not be in the backup.'),
      findsOneWidget,
    );
    await t.ensureVisible(find.byKey(const ValueKey('backup.confirm')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('backup.confirm')));
    await t.enterText(find.byKey(const ValueKey('backup.credential')), 'wrong');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('backup.submit')));
    await t.pumpAndSettle();
    expect(find.text('That is not the right password.'), findsOneWidget);
    await t.enterText(
      find.byKey(const ValueKey('backup.credential')),
      'current password',
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('backup.submit')));
    await t.pumpAndSettle();
    // After: what the core left out.
    expect(core.exports, 1);
    expect(
      find.textContaining('Backup saved without 2 damaged records'),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('a wrong password for a copy is not a damaged copy', (t) async {
    final core = Core();
    await t.pumpWidget(harness(core));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('backup.credential'));
    final check = find.byKey(const ValueKey('backup.preview'));
    await t.enterText(field, 'wrong');
    await t.ensureVisible(check);
    await t.tap(check);
    await t.pumpAndSettle();
    expect(find.text('That is not the right password.'), findsOneWidget);
    await t.enterText(field, 'damaged copy');
    await t.ensureVisible(check);
    await t.pumpAndSettle();
    await t.tap(check);
    await t.pumpAndSettle();
    expect(find.text('That is not the right password.'), findsNothing);
    expect(
      find.textContaining('not a Vaelik backup, or it is damaged'),
      findsOneWidget,
    );
    expect(find.text('Details'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets(
    'plaintext export requires the warning acknowledgement and current password',
    (t) async {
      final core = Core();
      await t.pumpWidget(harness(core, format: BackupFormat.json));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      final submit = find.byKey(const ValueKey('backup.submit'));
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      expect(find.textContaining('Anyone who can read it'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('backup.confirm')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('backup.confirm')));
      await t.pump();
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      await t.enterText(
        find.byKey(const ValueKey('backup.credential')),
        'current password',
      );
      await t.pump();
      await t.tap(submit);
      await t.pumpAndSettle();
      expect(core.exports, 1);
      expect(core.restores, 0);
      await t.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'restore needs a checked file, empty destination and a separate confirmation',
    (t) async {
      final core = Core()..empty = false;
      await t.pumpWidget(harness(core));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      final submit = find.byKey(const ValueKey('backup.submit'));
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      await t.ensureVisible(find.byKey(const ValueKey('backup.preview')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('backup.preview')));
      await t.pumpAndSettle();
      expect(core.restores, 0);
      expect(find.textContaining('This vault is not empty'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('backup.confirm')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('backup.confirm')));
      await t.pump();
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      core.empty = true;
      await t.ensureVisible(find.byKey(const ValueKey('backup.preview')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('backup.preview')));
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const ValueKey('backup.credential')),
        'changed credential',
      );
      await t.pump();
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      await t.ensureVisible(find.byKey(const ValueKey('backup.preview')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('backup.preview')));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      await t.ensureVisible(find.byKey(const ValueKey('backup.confirm')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('backup.confirm')));
      await t.pump();
      await t.tap(submit);
      await t.pumpAndSettle();
      expect(core.restores, 1);
      expect(core.previews, 3);
      await t.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets('a copy says how strong it is, and can open with the kit alone', (
    t,
  ) async {
    final core = Core();
    await t.pumpWidget(harness(core, format: BackupFormat.encrypted));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(
      find.textContaining('only as strong as your master password'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const ValueKey('backup.kitOnly')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('backup.submit')));
    await t.pumpAndSettle();
    expect(core.exported, BackupFormat.kitOnly);
    expect(
      find.textContaining('Only the recovery kit opens it'),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('a name that is taken says so', (t) async {
    final core = Core()..taken = true;
    await t.pumpWidget(harness(core, format: BackupFormat.encrypted));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('backup.submit')));
    await t.pumpAndSettle();
    expect(
      find.textContaining('already a file with that name'),
      findsOneWidget,
    );
    expect(core.exported, BackupFormat.encrypted);
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('a copy whose sheet was closed is not called saved', (t) async {
    final core = Core();
    await t.pumpWidget(
      harness(core, format: BackupFormat.encrypted, keep: () async => false),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('backup.submit')));
    await t.pumpAndSettle();
    expect(find.text('The backup was not saved.'), findsOneWidget);
    expect(find.textContaining('Backup saved'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('each copy asks only for what opens it', (t) async {
    for (final format in BackupFormat.values) {
      final core = Core()..found = format;
      await t.pumpWidget(harness(core));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('backup.withKit')),
        format == BackupFormat.encrypted ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey('backup.credential')),
        format == BackupFormat.json ? findsNothing : findsOneWidget,
      );
      final check = find.byKey(const ValueKey('backup.preview'));
      await t.ensureVisible(check);
      await t.tap(check);
      await t.pumpAndSettle();
      expect(core.usedKit, format == BackupFormat.kitOnly);
      await t.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    }
  });
  testWidgets('a vault with data offers a new one instead of restoring', (
    t,
  ) async {
    final core = Core()
      ..takesARestore = false
      ..security = SecurityView(
        onboardingRequired: false,
        phase: VaultPhase.unlocked,
        autoLockSeconds: BigInt.from(900),
        nativeEnabled: false,
        recoveryAvailable: true,
      );
    await t.pumpWidget(page(core));
    final restore = find.byKey(const ValueKey('backup.restore'));
    expect(t.widget<OutlinedButton>(restore).onPressed, isNull);
    await t.tap(find.byKey(const ValueKey('startOver.open')));
    await t.pumpAndSettle();
    // Not before there is a copy.
    final go = find.byKey(const ValueKey('startOver.go'));
    expect(
      t
          .widget<FilledButton>(
            find.descendant(of: go, matching: find.byType(FilledButton)),
          )
          .onPressed,
      isNull,
    );
    await t.ensureVisible(find.byKey(const ValueKey('startOver.ready')));
    await t.tap(find.byKey(const ValueKey('startOver.ready')));
    await t.pump();
    await t.tap(go);
    await t.pumpAndSettle();
    expect(core.nextIsNew, isTrue);
    await t.tap(find.byKey(const ValueKey('startOver.cancel')));
    await t.pumpAndSettle();
    expect(core.nextIsNew, isFalse);
    expect(find.byKey(const ValueKey('startOver.open')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('a vault set aside is deleted only after asking', (t) async {
    final core = Core()
      ..security = SecurityView(
        onboardingRequired: false,
        phase: VaultPhase.unlocked,
        autoLockSeconds: BigInt.from(900),
        nativeEnabled: false,
        recoveryAvailable: true,
      )
      ..previous = [
        PreviousVaultView(
          name: 'previous-1798000000',
          path: '/data/previous-1798000000',
          at: PlatformInt64Util.from(1798000000),
        ),
      ];
    await t.pumpWidget(page(core));
    expect(
      t
          .widget<OutlinedButton>(find.byKey(const ValueKey('backup.restore')))
          .onPressed,
      isNotNull,
    );
    await t.tap(find.text('Delete…'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(core.previous, hasLength(1));
    await t.tap(find.text('Delete…'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('previousVault.delete')));
    await t.pumpAndSettle();
    expect(core.previous, isEmpty);
    expect(find.textContaining('Previous vault'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  test('a copy has a name of its own', () {
    expect(
      datedName('vaelik', 'vaelik', now: DateTime(2026, 3, 9, 7, 5)),
      'vaelik-2026-03-09-0705.vaelik',
    );
  });
  testWidgets('backup controls are disabled for a legacy vault', (t) async {
    final core = Core();
    await t.pumpWidget(page(core));
    expect(core.securityState().phase, VaultPhase.legacy);
    final buttons = t.widgetList<OutlinedButton>(find.byType(OutlinedButton));
    expect(buttons, hasLength(3));
    expect(buttons.every((b) => b.onPressed == null), isTrue);
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
}
