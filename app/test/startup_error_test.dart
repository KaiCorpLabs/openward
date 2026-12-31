import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/startup_error.dart';

void main() {
  testWidgets('a vault that does not open says why, not an empty window', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('es')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      const StartupErrorApp(
        error: VaultError(
          kind: VaultErrorKind.newerFormat,
          message: 'the vault was written by a newer version (format 2)',
        ),
        dataDir: '/tmp/vaelik-data',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Vaelik no ha podido abrir sus datos'), findsOneWidget);
    // Why, in words; the core's text under «Detalles».
    expect(
      find.textContaining('una versión más nueva de Vaelik'),
      findsOneWidget,
    );
    expect(
      find.text('the vault was written by a newer version (format 2)'),
      findsOneWidget,
    );
    expect(find.textContaining('/tmp/vaelik-data'), findsOneWidget);
    expect(find.text('Mostrar la carpeta de datos'), findsOneWidget);
  });

  testWidgets('another Vaelik with the same data says so', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('es')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      const StartupErrorApp(
        error: VaultError(
          kind: VaultErrorKind.openElsewhere,
          message: 'the vault is open in another Vaelik',
        ),
        dataDir: '/tmp/vaelik-data',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Otro Vaelik tiene abiertos'), findsOneWidget);
  });
}
