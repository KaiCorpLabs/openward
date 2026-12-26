// Importing again: a host that is already here can bring what the program
// has now and did not have, or could not be read, the first time (DT-107,
// DT-111).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/hosts/editors.dart' show EditorFrame;
import 'package:openward/import/program_preview.dart';
import 'package:openward/import/program_report.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/programs.dart';
import 'package:openward/ui/themes.dart';

ProgramItem _host(
  String label, {
  bool existing = false,
  int tunnels = 0,
  bool incomplete = false,
  bool completes = false,
  List<String> jumps = const [],
}) => ProgramItem(
  id: 'id-$label',
  isGroup: false,
  label: label,
  address: '$label.example.com',
  existing: existing,
  jumps: jumps,
  jumpIds: [for (final j in jumps) 'id-$j'],
  tunnels: tunnels,
  tags: const [],
  incomplete: incomplete,
  completes: completes,
);

ProgramPreview _preview(
  List<ProgramItem> items, [
  List<ProgramKey> keys = const [],
]) => ProgramPreview(
  program: ProgramKind.termius,
  group: 'Termius',
  items: items,
  identities: 1,
  newIdentities: 1,
  newTunnels: items.fold(0, (sum, i) => sum + i.tunnels),
  newSnippets: 0,
  newKnownHosts: 0,
  keys: keys,
  warnings: const [],
  passwords: 0,
  passphrases: 0,
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// Opens something over an empty window.
  Future<void> show(
    WidgetTester tester,
    void Function(BuildContext) open,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext root;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('es'),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              root = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    open(root);
    await tester.pumpAndSettle();
  }

  /// The preview of these, and what was picked in it.
  Future<List<ProgramChoice>> preview(
    WidgetTester tester,
    List<ProgramItem> items,
  ) async {
    final choices = <ProgramChoice>[];
    await show(
      tester,
      (context) => unawaited(
        showProgramPreview(
          context,
          _preview(items),
          onImport: (c) async => choices.add(c),
        ),
      ),
    );
    return choices;
  }

  Finder row(String label) =>
      find.byWidgetPredicate((w) => w is Checkbox && w.semanticLabel == label);
  Checkbox box(WidgetTester tester, String label) =>
      tester.widget<Checkbox>(row(label));
  EditorFrame frame(WidgetTester tester) =>
      tester.widget<EditorFrame>(find.byType(EditorFrame));

  testWidgets('a host that is here comes for its new tunnel', (tester) async {
    final choices = await preview(tester, [
      _host('bastion', existing: true, tunnels: 1),
      _host('db', existing: true),
    ]);
    expect(box(tester, 'bastion').value, isTrue);
    expect(box(tester, 'db').value, isFalse);
    expect(box(tester, 'db').onChanged, isNull, reason: 'it has nothing new');
    expect(find.text(es.alreadyImported), findsNWidgets(2));
    expect(find.text(es.previewTunnels(1)), findsOneWidget);
    // No host comes in, so the button promises none.
    expect(frame(tester).saveLabel, es.importN(0));
    expect(frame(tester).saveEnabled, isTrue);
    frame(tester).onSave();
    await tester.pumpAndSettle();
    expect(choices.single.hosts, ['id-bastion']);
  });

  testWidgets('without it, what jumps through it still comes', (tester) async {
    final choices = await preview(tester, [
      _host('bastion', existing: true, tunnels: 1),
      _host('web', jumps: ['bastion']),
    ]);
    expect(frame(tester).saveLabel, es.importN(1));
    await tester.tap(row('bastion'));
    await tester.pumpAndSettle();
    expect(box(tester, 'bastion').value, isFalse);
    expect(box(tester, 'web').value, isTrue);
    expect(find.text(es.previewTunnels(1)), findsNothing);
    // Nor does the new one bring back what was left out.
    await tester.tap(row('web'));
    await tester.pumpAndSettle();
    expect(box(tester, 'web').value, isFalse);
    await tester.tap(row('web'));
    await tester.pumpAndSettle();
    expect(box(tester, 'web').value, isTrue);
    expect(box(tester, 'bastion').value, isFalse);
    frame(tester).onSave();
    await tester.pumpAndSettle();
    expect(choices.single.hosts, ['id-web']);
  });

  testWidgets('with nothing new there is nothing to import', (tester) async {
    await preview(tester, [_host('db', existing: true)]);
    expect(frame(tester).saveEnabled, isFalse);
  });

  testWidgets('one that came incomplete says so, and can be completed', (
    tester,
  ) async {
    final choices = await preview(tester, [
      _host('web', existing: true, completes: true),
      _host('api', incomplete: true),
    ]);
    expect(find.text(es.previewCompletes), findsOneWidget);
    expect(find.text(es.previewIncomplete), findsOneWidget);
    expect(box(tester, 'web').value, isTrue);
    frame(tester).onSave();
    await tester.pumpAndSettle();
    expect(choices.single.hosts, ['id-web', 'id-api']);
  });

  /// It goes to what is here, used it and was left without it: not to
  /// whatever is here, nor over what the user has set since.
  test('whom a key reaches is said of that key', () {
    expect(
      es.previewKeyReaches,
      'Si algo de lo que ya trajiste la usaba y se quedó sin ella, también '
      'la usará, salvo que le hayas puesto otra clave o una identidad, a él '
      'o a su grupo.',
    );
    expect(
      lookupAppLocalizations(const Locale('en')).previewKeyReaches,
      'Anything you brought before that used it and was left without it will '
      'use it too, unless you have set another key or an identity for it or '
      'its group.',
    );
  });

  /// It goes to what is here and was left without it, which is not in the
  /// list of what comes.
  testWidgets('a key says that it reaches what was brought before', (
    tester,
  ) async {
    const key = ProgramKey(
      id: 'k1',
      label: 'deploy',
      saveAs: '~/.ssh/termius-deploy',
      usedBy: 1,
      encrypted: true,
    );
    Future<ProgramChoice?> open(ProgramItem host, {required bool again}) async {
      ProgramChoice? choice;
      await show(
        tester,
        (context) => unawaited(
          showProgramPreview(
            context,
            _preview([host], const [key]),
            onImport: (c) async => choice = c,
          ),
        ),
      );
      expect(
        find.text(es.previewKeyReaches),
        again ? findsOneWidget : findsNothing,
      );
      expect(frame(tester).saveEnabled, !again);
      await tester.tap(find.text(es.previewSaveKey('~/.ssh/termius-deploy')));
      await tester.pumpAndSettle();
      expect(frame(tester).saveEnabled, isTrue, reason: 'the key alone counts');
      frame(tester).onSave();
      await tester.pumpAndSettle();
      return choice;
    }

    final alone = await open(_host('web', existing: true), again: true);
    expect(alone?.hosts, isEmpty);
    expect(alone?.saveKeys, ['k1']);
    await open(_host('new'), again: false);
  });

  /// The report of an import that brought no hosts.
  Future<void> report(
    WidgetTester tester, {
    int completed = 0,
    int tunnels = 0,
  }) => show(
    tester,
    (context) => unawaited(
      showProgramReport(
        context,
        _preview(const []),
        ProgramReport(
          hosts: 0,
          completed: completed,
          groups: 0,
          identities: 0,
          tunnels: tunnels,
          snippets: 0,
          knownHosts: 0,
          skipped: 3,
          savedKeys: const [],
          exposedKeys: const [],
          withoutKey: const [],
          warnings: const [],
        ),
        'Termius',
      ),
    ),
  );

  testWidgets('the report says how many were completed', (tester) async {
    await report(tester, completed: 2);
    expect(find.text(es.madeCompleted(2)), findsOneWidget);
    expect(find.text(es.reportTitleNoHosts('Termius')), findsOneWidget);
  });

  testWidgets('without hosts, "nothing new" only if nothing came', (
    tester,
  ) async {
    await report(tester, tunnels: 1);
    expect(find.text(es.madeTunnels(1)), findsOneWidget);
    expect(find.text(es.reportTitleNoHosts('Termius')), findsOneWidget);
    expect(find.text(es.reportTitle(0, 'Termius')), findsNothing);
    await tester.tap(find.text(es.ok));
    await tester.pumpAndSettle();

    await report(tester);
    expect(find.text(es.reportTitle(0, 'Termius')), findsOneWidget);
    expect(find.text(es.madeSkipped(3)), findsOneWidget);
  });
}
