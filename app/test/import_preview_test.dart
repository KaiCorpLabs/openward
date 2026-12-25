// The preview of an import with an inventory as big as they get: what it
// builds, and what a click costs (UI-120).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/import/program_preview.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/programs.dart';
import 'package:openward/ui/themes.dart';

ProgramItem _group(String label, {String? parent}) => ProgramItem(
  id: 'g-$label',
  isGroup: true,
  label: label,
  address: '',
  parent: parent,
  existing: false,
  jumps: const [],
  tunnels: 0,
  tags: const [],
);

ProgramItem _host(String label, {String? parent}) => ProgramItem(
  id: 'h-$label',
  isGroup: false,
  label: label,
  address: 'root@$label.example.com',
  parent: parent,
  existing: false,
  jumps: const [],
  tunnels: 0,
  tags: const [],
);

/// `hosts` of them in a hundred groups, as the core gives them: the groups
/// first.
List<ProgramItem> _inventory(int hosts) => [
  for (var g = 0; g < 100; g++) _group('sede-$g'),
  for (var h = 0; h < hosts; h++) _host('web-$h', parent: 'g-sede-${h % 100}'),
];

ProgramPreview _preview(List<ProgramItem> items) => ProgramPreview(
  program: ProgramKind.termius,
  items: items,
  identities: 0,
  newIdentities: 0,
  newTunnels: 0,
  newSnippets: 0,
  newKnownHosts: 0,
  keys: const [],
  warnings: const [],
  passwords: 0,
  passphrases: 0,
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// The preview of `preview`, open over an empty window; not settled.
  Future<void> open(WidgetTester tester, ProgramPreview preview) async {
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
    unawaited(showProgramPreview(root, preview));
  }

  Finder box(String label) =>
      find.byWidgetPredicate((w) => w is Checkbox && w.semanticLabel == label);

  testWidgets('only the rows in view are built', (tester) async {
    await open(tester, _preview(_inventory(5000)));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList(find.byType(Checkbox, skipOffstage: false)).length,
      lessThan(100),
    );
  });

  /// Said, not required: how long it takes depends on who runs it.
  testWidgets('what a big inventory costs', (tester) async {
    for (final hosts in [2000, 5000]) {
      final said = <String>[];
      Future<void> time(String what, Future<void> Function() run) async {
        final watch = Stopwatch()..start();
        await run();
        said.add('$what ${watch.elapsedMilliseconds} ms');
      }

      await time('open', () async {
        await open(tester, _preview(_inventory(hosts)));
        await tester.pumpAndSettle();
      });
      Future<void> tap(String what, Finder target) async {
        final at = tester.getCenter(target);
        await time(what, () async {
          await tester.tapAt(at);
          await tester.pump();
        });
        await tester.pumpAndSettle();
      }

      await tap('a host off', box('web-0'));
      expect(tester.widget<Checkbox>(box('sede-0')).value, isNull);
      await tap('a host on', box('web-0'));
      expect(tester.widget<Checkbox>(box('sede-0')).value, isTrue);
      await tap('all off', box(es.selectAll));
      expect(tester.widget<Checkbox>(box('web-0')).value, isFalse);
      await tap('all on', box(es.selectAll));
      expect(tester.widget<Checkbox>(box('web-0')).value, isTrue);
      await tap('a group closed', find.byTooltip(es.collapse).first);
      expect(box('web-0'), findsNothing);
      debugPrint('$hosts hosts in 100 groups: ${said.join(', ')}');
      await tester.tap(find.text(es.cancel));
      await tester.pumpAndSettle();
    }
  });
}
