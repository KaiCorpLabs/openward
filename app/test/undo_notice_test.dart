import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart' show showErrorNotice;
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/undo.dart';

void main() {
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final navigatorKey = GlobalKey<NavigatorState>();

  Future<void> start(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      scaffoldMessengerKey: messengerKey,
      navigatorKey: navigatorKey,
      theme: materialTheme(OwThemes.grafito),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: Text('inicio')),
    ),
  );

  void show(String text, [Future<void> Function()? undo]) =>
      showUndoNotice(messengerKey.currentState!, text, undo ?? () async {});

  testWidgets('it undoes, also when the page that did it is gone', (
    tester,
  ) async {
    await start(tester);
    var undone = 0;
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () {
              final messenger = ScaffoldMessenger.of(context);
              Navigator.pop(context);
              showUndoNotice(
                messenger,
                'Host «web» eliminado',
                () async => undone++,
              );
            },
            child: const Text('Eliminar'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar'));
    await tester.pumpAndSettle();
    expect(find.text('Eliminar'), findsNothing);
    await tester.tap(find.text('Deshacer'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Host «web» eliminado'), findsNothing);
  });

  testWidgets('it goes away by itself after ten seconds', (tester) async {
    await start(tester);
    show('Host «web» eliminado');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Deshacer'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Deshacer'), findsNothing);
  });

  testWidgets('with a screen reader there is time to reach the button', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(tester);
    show('Host «web» eliminado');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 50));
    expect(find.text('Deshacer'), findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('Deshacer'), findsNothing);
  });

  testWidgets('it takes the place of the notice that is up', (tester) async {
    await start(tester);
    show('Host «web» eliminado');
    await tester.pumpAndSettle();
    show('Host «db» eliminado');
    await tester.pumpAndSettle();
    expect(find.text('Host «web» eliminado'), findsNothing);
    expect(find.text('Host «db» eliminado'), findsOneWidget);
  });

  /// The notice of something that failed, which stays until it is closed.
  void fail(String text) =>
      showErrorNotice(messengerKey.currentState!, text, 'why');

  testWidgets('it does not wait behind the errors nobody closed', (
    tester,
  ) async {
    await start(tester);
    fail('error 1');
    fail('error 2');
    await tester.pumpAndSettle();
    expect(find.text('error 1'), findsOneWidget);
    show('Host «web» eliminado');
    await tester.pumpAndSettle();
    expect(find.text('Host «web» eliminado'), findsOneWidget);
    expect(find.text('Deshacer'), findsOneWidget);
    // Gone, none of them comes back.
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a lock takes away the one it makes useless, and not what '
      'waits behind', (tester) async {
    await start(tester);
    showUndoNotice(
      messengerKey.currentState!,
      'Host «web» eliminado',
      () async {},
      untilLock: true,
    );
    fail('error 1');
    await tester.pumpAndSettle();
    dropUndoUntilLock();
    await tester.pumpAndSettle();
    expect(find.text('Host «web» eliminado'), findsNothing);
    expect(find.text('error 1'), findsOneWidget);
    // It is not there any more: this one stays.
    dropUndoUntilLock();
    await tester.pumpAndSettle();
    expect(find.text('error 1'), findsOneWidget);
  });

  testWidgets('a lock leaves the notice that took its place', (tester) async {
    await start(tester);
    showUndoNotice(
      messengerKey.currentState!,
      'Host «web» eliminado',
      () async {},
      untilLock: true,
    );
    await tester.pumpAndSettle();
    show('«db» movido');
    await tester.pumpAndSettle();
    dropUndoUntilLock();
    await tester.pumpAndSettle();
    expect(find.text('«db» movido'), findsOneWidget);
  });

  testWidgets('an undo that fails says why', (tester) async {
    await start(tester);
    show(
      'Host «web» eliminado',
      () async => throw const VaultError(
        kind: VaultErrorKind.storage,
        message: 'storage: disk I/O error',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deshacer'));
    await tester.pumpAndSettle();
    expect(
      find.text('No se ha podido guardar: el disco no lo ha aceptado'),
      findsOneWidget,
    );
    expect(find.text('Detalles'), findsOneWidget);
  });

  testWidgets('where a live region is not told, the notice is announced', (
    tester,
  ) async {
    await start(tester);
    show('Host «web» eliminado');
    await tester.pumpAndSettle();
    expect(tester.takeAnnouncements().map((a) => a.message), [
      'Host «web» eliminado',
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
