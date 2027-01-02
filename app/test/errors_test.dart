import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/credentials.dart';
import 'package:vaelik/src/rust/api/credentials.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/terminal/links.dart';
import 'package:vaelik/ui/notices.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/undo.dart';

import 'fakes.dart';

/// A vault whose saved password does not let itself be deleted.
class _Stuck extends FakeVaelik {
  _Stuck() {
    security = SecurityView(
      onboardingRequired: false,
      phase: VaultPhase.unlocked,
      autoLockSeconds: BigInt.from(900),
      nativeEnabled: false,
      recoveryAvailable: false,
    );
  }

  @override
  Future<List<SavedCredential>> savedCredentials() async => const [
    SavedCredential(
      id: 'one',
      label: 'demo@web-1',
      kind: CredentialKind.password,
    ),
  ];

  @override
  Future<void> forgetCredential({required String id}) async =>
      throw const VaultError(
        kind: VaultErrorKind.storage,
        message: 'storage: disk I/O error',
      );
}

void main() {
  Widget app(Widget child) => MaterialApp(
    navigatorKey: appNavigator,
    theme: materialTheme(OwThemes.grafito),
    locale: const Locale('es'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );

  group('the notice of an error', () {
    final l = AppLocalizationsEs();
    Future<ScaffoldMessengerState> start(WidgetTester tester) async {
      await tester.pumpWidget(app(const Text('inicio')));
      return ScaffoldMessenger.of(tester.element(find.text('inicio')));
    }

    Future<void> close(WidgetTester tester) async {
      final said = MaterialLocalizations.of(
        tester.element(find.byType(SnackBar)),
      );
      await tester.tap(find.byTooltip(said.closeButtonTooltip));
      await tester.pumpAndSettle();
    }

    testWidgets('stays until it is closed, and has what closes it', (
      tester,
    ) async {
      final messenger = await start(tester);
      for (final show in [
        () => showErrorNotice(messenger, 'no va', 'why'),
        () => showPlainErrorNotice(messenger, 'no va'),
      ]) {
        show();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.text('no va'), findsOneWidget);
        await close(tester);
        expect(find.text('no va'), findsNothing);
      }
    });

    testWidgets('the same again adds none, and another takes its place', (
      tester,
    ) async {
      final messenger = await start(tester);
      for (var i = 0; i < 3; i++) {
        showErrorNotice(messenger, 'ya existe', 'why');
        await tester.pumpAndSettle();
      }
      showErrorNotice(messenger, 'permiso denegado', 'why');
      await tester.pumpAndSettle();
      expect(find.text('ya existe'), findsNothing);
      expect(find.text('permiso denegado'), findsOneWidget);
      // Gone, the first can be said again.
      showPlainErrorNotice(messenger, 'ya existe');
      await tester.pumpAndSettle();
      expect(find.text('ya existe'), findsOneWidget);
      await close(tester);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('its key says which are the same, and it may have a way out', (
      tester,
    ) async {
      final messenger = await start(tester);
      var out = 0;
      for (final text in ['faltan 2', 'faltan 3']) {
        showPlainErrorNotice(
          messenger,
          text,
          key: 'faltan',
          action: SnackBarAction(label: 'Salir', onPressed: () => out++),
        );
        await tester.pumpAndSettle();
        expect(find.text('faltan 2'), findsOneWidget);
      }
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(out, 1);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('does not hold back the answer to what came after', (
      tester,
    ) async {
      final messenger = await start(tester);
      showErrorNotice(messenger, 'no va', 'why');
      await tester.pumpAndSettle();
      showAnswerNotice(messenger, 'copiado');
      await tester.pumpAndSettle();
      expect(find.text('no va'), findsNothing);
      expect(find.text('copiado'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('nothing takes away what can still be undone', (tester) async {
      final messenger = await start(tester);
      showUndoNotice(messenger, 'hecho', () async {});
      await tester.pumpAndSettle();
      // The error waits, and what comes next finds it waiting.
      for (final show in [
        () => showErrorNotice(messenger, 'no va', 'why'),
        () => showAnswerNotice(messenger, 'copiado'),
      ]) {
        show();
        await tester.pumpAndSettle();
        expect(find.text('hecho'), findsOneWidget);
      }
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('no va'), findsOneWidget);
      await close(tester);
      expect(find.text('copiado'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('one that an undo took away can be said again', (tester) async {
      final messenger = await start(tester);
      showErrorNotice(messenger, 'uno', 'why');
      showErrorNotice(messenger, 'dos', 'why');
      await tester.pumpAndSettle();
      showUndoNotice(messenger, 'hecho', () async {});
      await tester.pumpAndSettle();
      expect(find.text('hecho'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      for (final text in ['dos', 'uno']) {
        showErrorNotice(messenger, text, 'why');
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget);
        await close(tester);
      }
    });

    testWidgets('a link that is not opened says so until it is closed', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => openTerminalLink(context, 'gopher://old.test'),
              child: const Text('enlace'),
            ),
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('enlace'));
        await tester.pumpAndSettle();
      }
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text(l.linkNotOpened('gopher')), findsOneWidget);
      await close(tester);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a saved password that is not deleted says why', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaelikProvider.overrideWithValue(_Stuck())],
          child: app(const StoredCredentials()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('credential.delete.confirm')));
      await tester.pumpAndSettle();
      expect(find.text(l.deleteFailed(l.errStorage)), findsOneWidget);
      await tester.tap(find.text(l.details));
      await tester.pumpAndSettle();
      expect(find.text('storage: disk I/O error'), findsOneWidget);
    });
  });

  /// Every kind the core sends has words, and none of them is English.
  test('a vault error in words, by its kind and not its text', () {
    final l = AppLocalizationsEs();
    for (final kind in VaultErrorKind.values) {
      final e = VaultError(kind: kind, message: 'item 1 changed since …');
      final reason = errorReason(l, e);
      expect(reason, isNot(contains('changed since')), reason: '$kind');
      expect(reason, isNotEmpty);
      expect(errorDetails(e), 'item 1 changed since …');
    }
    const conflict = VaultError(
      kind: VaultErrorKind.conflict,
      message: 'item x changed since revision 1 (now 2)',
    );
    expect(saveErrorText(l, conflict), l.changedMeanwhile);
    const storage = VaultError(
      kind: VaultErrorKind.storage,
      message: 'storage: disk I/O error',
    );
    expect(saveErrorText(l, storage), l.saveFailed(l.errStorage));
    // Anything else: inside Vaelik, with the details.
    expect(errorReason(l, StateError('boom')), l.errInternal);
  });

  /// A change that fails says so, in words, with the core's own under
  /// «Detalles»; the caller hears it failed.
  testWidgets('runAction says what failed', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await runAction(
                context,
                () async => throw const VaultError(
                  kind: VaultErrorKind.storage,
                  message: 'storage: disk I/O error',
                ),
              ),
              child: const Text('Guardar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(
      find.text('No se ha podido guardar: el disco no lo ha aceptado'),
      findsOneWidget,
    );
    await tester.tap(find.text('Detalles'));
    await tester.pumpAndSettle();
    expect(find.text('storage: disk I/O error'), findsOneWidget);
  });

  /// «Detalles» next to a connection that failed: the core's words.
  testWidgets('the details of a failure are the core\'s words', (tester) async {
    const f = FailureView(
      kind: FailureKind.other,
      message: 'opening the shell: no pty',
      label: '',
      host: '',
      port: 0,
      user: '',
      algorithm: '',
      fingerprint: '',
      key: '',
      methods: [],
      reason: 'opening the shell: no pty',
      previous: [],
      seconds: 0,
      expiredCertificate: '',
    );
    expect(errorDetails(f), 'opening the shell: no pty');
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: DetailsButton(f)),
      ),
    );
    await tester.tap(find.text('Detalles'));
    await tester.pumpAndSettle();
    expect(find.text('opening the shell: no pty'), findsOneWidget);
  });
}
