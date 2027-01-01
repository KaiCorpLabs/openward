import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/startup_error.dart';
import 'package:vaelik/ui/tokens.dart';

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

  testWidgets('data that 0.4 encrypted says how to bring it', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('es')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      const StartupErrorApp(
        error: VaultError(
          kind: VaultErrorKind.beforeRename,
          message: 'encrypted before the change of name',
        ),
        dataDir: '/tmp/vaelik-data',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('exporta una copia en JSON'), findsOneWidget);
    expect(find.textContaining('/tmp/vaelik-data'), findsOneWidget);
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

  testWidgets('with high contrast on in the system, it has it too', (
    tester,
  ) async {
    final system = tester.platformDispatcher;
    addTearDown(system.clearAccessibilityFeaturesTestValue);
    addTearDown(system.clearPlatformBrightnessTestValue);
    for (final (brightness, contrast, theme) in [
      (Brightness.light, false, 'papel'),
      (Brightness.light, true, 'contraste-claro'),
      (Brightness.dark, true, 'contraste-oscuro'),
    ]) {
      system.platformBrightnessTestValue = brightness;
      system.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
        highContrast: contrast,
      );
      await tester.pumpWidget(
        const StartupErrorApp(error: 'damaged', dataDir: '/tmp/vaelik-data'),
      );
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(Scaffold)).ow.id, theme);
    }
  });
}
