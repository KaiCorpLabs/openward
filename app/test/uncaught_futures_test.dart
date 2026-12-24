// Futures nobody waits for still have to say, or swallow, their failure:
// left alone they come out as «Internal error» with nothing to go by.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/providers.dart';
import 'package:openward/hosts/serial_dialog.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/security/settings.dart';
import 'package:openward/src/rust/api/app.dart';
import 'package:openward/src/rust/api/security.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

class _Failing extends FakeOpenWard {
  _Failing() {
    security = SecurityView(
      onboardingRequired: false,
      phase: VaultPhase.unlocked,
      autoLockSeconds: BigInt.from(900),
      nativeEnabled: false,
      recoveryAvailable: true,
    );
  }

  @override
  Future<List<SerialPortView>> serialPorts() async =>
      throw StateError('no permission over the ports');

  @override
  Future<void> lockVault() async => throw StateError('the lock failed');
}

Future<AppLocalizations> _show(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(900, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [openWardProvider.overrideWithValue(_Failing())],
      child: MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('es'),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.element(find.byType(Scaffold)).l10n;
}

void main() {
  testWidgets('no permission to list the ports: one can be typed', (
    tester,
  ) async {
    await _show(
      tester,
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showSerialOpen(context, ref),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('a lock that fails says so', (tester) async {
    final l = await _show(
      tester,
      const SingleChildScrollView(child: VaultSettings()),
    );
    await tester.tap(find.byKey(const ValueKey('settings.vaultLock')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l.keyFailed), findsOneWidget);
    expect(find.text(l.details), findsOneWidget);
  });
}
