import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/providers.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/security/backups.dart';
import 'package:openward/src/rust/api/backups.dart';
import 'package:openward/src/rust/api/quarantine.dart';
import 'package:openward/src/rust/api/security.dart';
import 'package:openward/src/rust/api/vault.dart';

import 'fakes.dart';

class Core extends FakeOpenWard {
  int exports = 0, restores = 0, previews = 0;
  bool empty = true;

  /// How many damaged records the copy goes without.
  int leftOut = 0;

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
    expect(format, BackupFormat.json);
    expect(acknowledgePlaintext, isTrue);
    if (password != 'current password') throw wrong;
    exports++;
    return leftOut;
  }

  @override
  Future<BackupPreview> previewVaultBackup({
    required String path,
    required String credential,
    required bool useKit,
  }) async {
    previews++;
    if (credential == 'wrong') throw wrong;
    if (credential == 'damaged copy') {
      throw const VaultError(
        kind: VaultErrorKind.storage,
        message: 'authentication failed',
      );
    }
    return BackupPreview(
      format: BackupFormat.encrypted,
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
  }
}

Widget harness(Core core, {BackupFormat? format}) => ProviderScope(
  overrides: [openWardProvider.overrideWithValue(core)],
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
            builder: (_) =>
                VaultBackupDialog(path: '/synthetic/backup', format: format),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  ),
);
void main() {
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
    await t.tap(check);
    await t.pumpAndSettle();
    expect(find.text('That is not the right password.'), findsNothing);
    expect(find.textContaining('file version and integrity'), findsOneWidget);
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
  testWidgets('backup controls are disabled for a legacy vault', (t) async {
    final core = Core();
    await t.pumpWidget(
      ProviderScope(
        overrides: [openWardProvider.overrideWithValue(core)],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: VaultBackups()),
        ),
      ),
    );
    expect(core.securityState().phase, VaultPhase.legacy);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(
      t
          .widgetList<OutlinedButton>(find.byType(OutlinedButton))
          .every((b) => b.onPressed == null),
      isTrue,
    );
    await t.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
}
