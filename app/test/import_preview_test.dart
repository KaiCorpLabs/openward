// The preview of an import: with an inventory as big as they get, what it
// builds and what a click costs (UI-120), and what it says will not come as
// it was (UI-136).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/hosts/editors.dart' show EditorFrame;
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

ProgramWarning _mosh(String? item, [String? subject]) => ProgramWarning(
  item: item,
  subject: subject ?? item,
  kind: ProgramWarningKind.mosh,
  detail: '',
);

ProgramPreview _preview(
  List<ProgramItem> items, [
  List<ProgramWarning> warnings = const [],
]) => ProgramPreview(
  program: ProgramKind.termius,
  items: items,
  identities: 0,
  newIdentities: 0,
  newTunnels: 0,
  newSnippets: 0,
  newKnownHosts: 0,
  keys: const [],
  warnings: warnings,
  passwords: 0,
  passphrases: 0,
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// What was picked in the preview of `preview`, which opens over an empty
  /// window; not settled.
  Future<List<ProgramChoice>> open(
    WidgetTester tester,
    ProgramPreview preview, {
    Size size = const Size(1280, 1000),
  }) async {
    final choices = <ProgramChoice>[];
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext root;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('es'),
        // The test font is twice as wide as a real one.
        builder: size.width > 600
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(0.5)),
                child: child!,
              ),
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
    unawaited(
      showProgramPreview(root, preview, onImport: (c) async => choices.add(c)),
    );
    return choices;
  }

  Finder box(String label) =>
      find.byWidgetPredicate((w) => w is Checkbox && w.semanticLabel == label);
  bool? on(WidgetTester tester, String label) =>
      tester.widget<Checkbox>(box(label)).value;
  EditorFrame frame(WidgetTester tester) =>
      tester.widget<EditorFrame>(find.byType(EditorFrame));

  /// Presses Tab `times` times: what had the keyboard after each, a row by
  /// its name and a button by its text.
  Future<List<String>> tabs(WidgetTester tester, int times) async {
    final seen = <String>[];
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final at = primaryFocus!.context!;
      final button =
          at.findAncestorWidgetOfExactType<OutlinedButton>() ??
          at.findAncestorWidgetOfExactType<FilledButton>();
      if (at.findAncestorWidgetOfExactType<Checkbox>() case final box?) {
        seen.add(box.semanticLabel!);
      } else if (button case ButtonStyleButton(child: Text(:final data?))) {
        seen.add(data);
      }
    }
    return seen;
  }

  testWidgets('only the rows in view are built', (tester) async {
    await open(tester, _preview(_inventory(5000)));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList(find.byType(Checkbox, skipOffstage: false)).length,
      lessThan(100),
    );
  });

  testWidgets('what is out of view is picked and closed all the same', (
    tester,
  ) async {
    final choices = await open(tester, _preview(_inventory(5000)));
    await tester.pumpAndSettle();
    expect(frame(tester).saveLabel, es.importN(5000));
    await tester.tap(box('sede-0'));
    await tester.pumpAndSettle();
    expect(frame(tester).saveLabel, es.importN(4950));
    expect(on(tester, 'web-0'), isFalse);
    expect(on(tester, es.selectAll), isNull);
    // Closed, the next group follows it, with nothing of it left out.
    await tester.tap(find.byTooltip(es.collapse).first);
    await tester.pumpAndSettle();
    expect(box('web-0'), findsNothing);
    expect(on(tester, 'sede-1'), isTrue);
    expect(on(tester, 'web-1'), isTrue);
    expect(frame(tester).saveLabel, es.importN(4950));
    await tester.tap(box(es.selectAll));
    await tester.pumpAndSettle();
    expect(frame(tester).saveLabel, es.importN(5000));
    await tester.tap(box(es.selectAll));
    await tester.pumpAndSettle();
    expect(frame(tester).saveLabel, es.importN(0));
    expect(frame(tester).saveEnabled, isFalse);
    await tester.tap(box('sede-1'));
    await tester.pumpAndSettle();
    frame(tester).onSave();
    await tester.pumpAndSettle();
    expect(choices.single.hosts, [
      for (var h = 1; h < 5000; h += 100) 'h-web-$h',
    ]);
  });

  testWidgets('Tab goes down the rows, and on to the buttons', (tester) async {
    await open(tester, _preview(_inventory(5000)));
    await tester.pumpAndSettle();
    final down = await tabs(tester, 80);
    final rows = [
      es.selectAll,
      for (var g = 0; g < 2; g++) ...[
        'sede-$g',
        for (var h = g; h < 5000; h += 100) 'web-$h',
      ],
    ];
    expect(down.length, greaterThan(70));
    expect(down, rows.take(down.length));
    // The keyboard picks where it is.
    expect(on(tester, down.last), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(on(tester, down.last), isFalse);
    expect(frame(tester).saveLabel, es.importN(4999));
    await tester.tap(find.text(es.cancel));
    await tester.pumpAndSettle();

    await open(tester, _preview([_host('web'), _host('db')]));
    await tester.pumpAndSettle();
    final all = await tabs(tester, 7);
    expect(all.skip(all.indexOf(es.selectAll)).take(5), [
      es.selectAll,
      'web',
      'db',
      es.cancel,
      es.importN(2),
    ]);
  });

  testWidgets('it says what will not come as it was, of what is picked', (
    tester,
  ) async {
    await open(
      tester,
      _preview(
        [
          _group('prod'),
          _host('web', parent: 'g-prod'),
          _host('db'),
          _host('api'),
        ],
        [
          _mosh('h-web', 'web'),
          _mosh('h-db', 'db'),
          _mosh('g-prod', 'prod'),
          _mosh('h-gone', 'gone'),
          const ProgramWarning(kind: ProgramWarningKind.shared, detail: '2'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    Finder line(String text) => find.text('• $text');
    expect(find.text(es.previewWarnings(1)), findsNWidgets(3));
    for (final who in ['web', 'db', 'prod', 'gone']) {
      expect(line(es.warnMosh(who)), findsOneWidget, reason: who);
    }
    expect(line(es.warnShared(2)), findsOneWidget);
    expect(find.byKey(const ValueKey('import.changes.all')), findsNothing);
    // Above what it is about.
    expect(
      tester.getTopLeft(line(es.warnShared(2))).dy,
      lessThan(tester.getTopLeft(box(es.selectAll)).dy),
    );

    // Without web nothing goes in its group.
    await tester.tap(box('web'));
    await tester.pumpAndSettle();
    expect(line(es.warnMosh('web')), findsNothing);
    expect(line(es.warnMosh('prod')), findsNothing);
    expect(line(es.warnMosh('db')), findsOneWidget);
    // What is not here to be left out is said whatever is picked.
    await tester.tap(box(es.selectAll));
    await tester.pumpAndSettle();
    await tester.tap(box(es.selectAll));
    await tester.pumpAndSettle();
    expect(line(es.warnMosh('db')), findsNothing);
    expect(line(es.warnMosh('gone')), findsOneWidget);
    expect(line(es.warnShared(2)), findsOneWidget);
  });

  testWidgets('on a phone nothing of a row is cut', (tester) async {
    const phone = Size(360, 780);
    ProgramItem host(String label, List<String> tags) => ProgramItem(
      id: 'h-$label',
      isGroup: false,
      label: label,
      address: 'deploy@$label.example.com',
      parent: 'g-sede',
      existing: false,
      jumps: const ['bastion'],
      tunnels: 2,
      tags: tags,
    );
    final long = 'web-${'muy-' * 30}largo';
    await open(
      tester,
      _preview(
        [
          _group('sede'),
          host('web-produccion-01', const ['web', 'producción', 'madrid']),
          host(long, const []),
        ],
        [_mosh('h-web-produccion-01', 'web')],
      ),
      size: phone,
    );
    // One that did not fit would fail by itself.
    await tester.pumpAndSettle();
    for (final said in [
      es.previewWarnings(1),
      es.bringsTunnels(2),
      'madrid',
      long,
    ]) {
      for (final e in find.text(said).evaluate()) {
        final at = tester.getRect(find.byElementPredicate((x) => x == e));
        expect(at.left, greaterThanOrEqualTo(0), reason: said);
        expect(at.right, lessThanOrEqualTo(phone.width), reason: said);
      }
      expect(find.text(said), findsWidgets, reason: said);
    }
  });

  testWidgets('many warnings are a few, and all of them if asked', (
    tester,
  ) async {
    await open(
      tester,
      _preview(
        [for (var h = 0; h < 7; h++) _host('web-$h')],
        [for (var h = 0; h < 7; h++) _mosh('h-web-$h', 'web-$h')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('• ${es.warnMosh('web-4')}'), findsOneWidget);
    expect(find.text('• ${es.warnMosh('web-5')}'), findsNothing);
    await tester.tap(find.text(es.previewShowAll(7)));
    await tester.pumpAndSettle();
    expect(find.text('• ${es.warnMosh('web-6')}'), findsOneWidget);
    expect(find.text(es.previewShowAll(7)), findsNothing);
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
