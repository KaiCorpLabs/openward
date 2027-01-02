import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/snippets/snippet_editor.dart';
import 'package:vaelik/snippets/snippets.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/ui/notices.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

class _Renderer extends Fake implements RustLibApi {
  @override
  SnippetVariables crateApiSnippetsSnippetVariables({required String script}) =>
      const SnippetVariables(asked: [], builtins: []);
}

/// A core that saves when the test says.
class _SlowVaelik extends FakeVaelik {
  final saving = Completer<String>();

  @override
  Future<String> createSnippet({required SnippetSpec spec}) async {
    final id = await saving.future;
    tellChange();
    return id;
  }
}

/// A core with one snippet, that deletes it and brings it back.
class _Deleting extends FakeVaelik {
  _Deleting() {
    snippetList = [saved];
  }

  static final saved = SnippetView(
    id: 's1',
    rev: BigInt.one,
    spec: const SnippetSpec(label: 'Espacio', script: 'df -h'),
    variables: const SnippetVariables(asked: [], builtins: []),
    requiresReview: true,
  );

  @override
  Future<void> delete({required String id}) async {
    calls.add('delete $id');
    snippetList = [];
    tellChange();
  }

  @override
  Future<void> undoDelete({required String id}) async {
    calls.add('undo delete $id');
    snippetList = [saved];
    tellChange();
  }
}

/// The auto-lock, or Esc, closes an editor while the core still saves: what
/// came of it is kept, and never turns into «something failed inside».
void main() {
  setUpAll(() => RustLib.initMock(api: _Renderer()));
  final l = AppLocalizationsEs();

  /// The editor open, for what is new or for `snippet`.
  Future<ProviderContainer> opened(
    WidgetTester tester,
    FakeVaelik app, {
    SnippetView? snippet,
  }) async {
    final container = ProviderContainer(
      overrides: [vaelikProvider.overrideWithValue(app)],
    );
    addTearDown(container.dispose);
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
                onPressed: () =>
                    showSnippetEditor(context, ref, snippet: snippet),
                child: const Text('Nuevo'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Nuevo'));
    await tester.pumpAndSettle();
    return container;
  }

  Future<(ProviderContainer, _SlowVaelik)> closedMidSave(
    WidgetTester tester,
  ) async {
    final app = _SlowVaelik();
    final container = await opened(tester, app);
    expect(container.read(snippetsProvider), isEmpty);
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

  HostView host(String id, {ProtocolKind protocol = ProtocolKind.ssh}) =>
      HostView(
        id: id,
        label: id,
        address: '$id.example.com',
        tags: const [],
        user: '',
        port: 22,
        protocol: protocol,
        terminalScheme: '',
        startupSnippet: 's1',
      );

  testWidgets('a snippet nobody runs on connecting goes at once, and the same '
      'one comes back', (tester) async {
    // Over Telnet it is never run.
    final app = _Deleting()
      ..hostList = [host('sw', protocol: ProtocolKind.telnet)];
    final container = await opened(tester, app, snippet: _Deleting.saved);
    await tester.tap(find.text(l.delete));
    await tester.pumpAndSettle();
    expect(app.calls, ['delete s1']);
    expect(find.byType(TextField), findsNothing);
    expect(container.read(snippetsProvider), isEmpty);
    expect(find.text(l.snippetDeleted('Espacio')), findsOneWidget);
    await tester.tap(find.text(l.undo));
    await tester.pumpAndSettle();
    expect(app.calls, ['delete s1', 'undo delete s1']);
    expect(container.read(snippetsProvider).single.requiresReview, isTrue);
  });

  testWidgets('one that hosts run on connecting asks first', (tester) async {
    final app = _Deleting()..hostList = [host('web'), host('db')];
    await opened(tester, app, snippet: _Deleting.saved);
    await tester.tap(find.text(l.delete));
    await tester.pumpAndSettle();
    expect(find.text(l.deleteSnippetInUse(2)), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l.cancel),
      ),
    );
    await tester.pumpAndSettle();
    expect(app.calls, isEmpty);
    expect(find.byType(TextField), findsWidgets);

    await tester.tap(find.text(l.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('snippet.delete.confirm')));
    await tester.pumpAndSettle();
    expect(app.calls, ['delete s1']);
    expect(find.text(l.undo), findsOneWidget);
    // Its time goes by.
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });
}
