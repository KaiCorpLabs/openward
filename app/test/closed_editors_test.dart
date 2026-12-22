import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/errors.dart';
import 'package:openward/core/providers.dart';
import 'package:openward/l10n/app_localizations_es.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/snippets/snippet_editor.dart';
import 'package:openward/snippets/snippets.dart';
import 'package:openward/src/rust/api/snippets.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/ui/themes.dart';

import 'fakes.dart';

class _Renderer extends Fake implements RustLibApi {
  @override
  SnippetVariables crateApiSnippetsSnippetVariables({required String script}) =>
      const SnippetVariables(asked: [], builtins: []);
}

/// A core that saves when the test says.
class _SlowOpenWard extends FakeOpenWard {
  final saving = Completer<String>();

  @override
  Future<String> createSnippet({required SnippetSpec spec}) => saving.future;
}

/// The auto-lock, or Esc, closes an editor while the core still saves: what
/// came of it is kept, and never turns into «something failed inside».
void main() {
  setUpAll(() => RustLib.initMock(api: _Renderer()));
  final l = AppLocalizationsEs();

  Future<(ProviderContainer, _SlowOpenWard)> closedMidSave(
    WidgetTester tester,
  ) async {
    final app = _SlowOpenWard();
    final container = ProviderContainer(
      overrides: [openWardProvider.overrideWithValue(app)],
    );
    addTearDown(container.dispose);
    expect(container.read(snippetsProvider), isEmpty);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: appMessenger,
          navigatorKey: appNavigator,
          theme: materialTheme(OwThemes.grafito),
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showSnippetEditor(context, ref),
                child: const Text('Nuevo'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Nuevo'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Espacio');
    await tester.enterText(fields.at(1), 'df -h');
    await tester.tap(find.widgetWithText(FilledButton, l.save));
    await tester.pump();
    // What the vault's lock does to every route.
    appNavigator.currentState!.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    return (container, app);
  }

  testWidgets('saved after its editor closed: the list has it', (tester) async {
    final (container, app) = await closedMidSave(tester);
    app.snippetList = [
      SnippetView(
        id: 's1',
        rev: BigInt.one,
        spec: const SnippetSpec(
          label: 'Espacio',
          script: 'df -h',
          typeOnly: false,
        ),
        variables: const SnippetVariables(asked: [], builtins: []),
        requiresReview: false,
      ),
    ];
    app.saving.complete('s1');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(container.read(snippetsProvider), hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('failed after its editor closed: the window says why', (
    tester,
  ) async {
    final (_, app) = await closedMidSave(tester);
    const locked = VaultError(kind: VaultErrorKind.locked, message: 'locked');
    app.saving.completeError(locked);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(saveErrorText(l, locked)), findsOneWidget);
    expect(find.text(l.details), findsOneWidget);
  });
}
