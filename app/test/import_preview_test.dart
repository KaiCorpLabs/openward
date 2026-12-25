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
import 'package:openward/ui/widgets.dart' show SectionLabel;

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

ProgramItem _host(String label, {String? parent, bool existing = false}) =>
    ProgramItem(
      id: 'h-$label',
      isGroup: false,
      label: label,
      address: 'root@$label.example.com',
      parent: parent,
      existing: existing,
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
  String? group,
  List<ProgramKey> keys = const [],
  List<ProgramKnownHost> knownHosts = const [],
]) => ProgramPreview(
  program: ProgramKind.termius,
  group: group,
  items: items,
  identities: 0,
  newIdentities: 0,
  newTunnels: 0,
  newSnippets: 0,
  newKnownHosts: 0,
  keys: keys,
  knownHosts: knownHosts,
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

  /// How far down it is, by a row that is on show.
  ScrollPosition scrolled(WidgetTester tester, String label) =>
      Scrollable.of(tester.element(box(label))).position;

  /// What has the keyboard, a row by its name and a button by its text; and
  /// if it is in the list, it is in view.
  String? focused(WidgetTester tester) {
    final at = primaryFocus!.context!;
    if (Scrollable.maybeOf(at, axis: Axis.vertical) case final list?) {
      final view = tester.getRect(find.byWidget(list.widget)).inflate(1);
      expect(view.expandToInclude(primaryFocus!.rect), view, reason: 'in view');
    }
    if (at.findAncestorWidgetOfExactType<Checkbox>() case final box?) {
      return box.semanticLabel;
    }
    final button =
        at.findAncestorWidgetOfExactType<OutlinedButton>() ??
        at.findAncestorWidgetOfExactType<FilledButton>();
    return button is ButtonStyleButton && button.child is Text
        ? (button.child! as Text).data
        : null;
  }

  /// Presses Tab `times` times, or Shift+Tab: what had the keyboard after
  /// each, of what [focused] gives a name to.
  Future<List<String>> tabs(
    WidgetTester tester,
    int times, {
    bool back = false,
  }) async {
    final seen = <String>[];
    for (var i = 0; i < times; i++) {
      if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      if (focused(tester) case final name?) seen.add(name);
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

  /// Those already here cannot be picked, and so do not take the keyboard:
  /// with enough of them, what comes next is not even built.
  testWidgets('Tab goes past what cannot be picked, both ways', (tester) async {
    List<ProgramItem> here(int first) => [
      for (var h = first; h < first + 40; h++) _host('old-$h', existing: true),
    ];
    await open(
      tester,
      _preview(
        [_host('web'), ...here(0), _host('db'), ...here(40)],
        const [],
        'Termius',
      ),
    );
    await tester.pumpAndSettle();
    expect(box('db'), findsNothing);
    final down = await tabs(tester, 5);
    expect(down, [es.selectAll, 'web', 'db', es.cancel]);
    expect(await tabs(tester, 3, back: true), ['db', 'web', es.selectAll]);
    // In view, and ready to be picked.
    expect(await tabs(tester, 2), ['web', 'db']);
    expect(tester.getRect(box('db')).bottom, lessThan(1000));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(frame(tester).saveLabel, es.importN(1));

    // Into the list from over it, with nothing to stop at from there on.
    final list = scrolled(tester, 'db');
    list.jumpTo(list.maxScrollExtent);
    await tester.pumpAndSettle();
    list.jumpTo(list.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(box('db'), findsNothing);
    Focus.of(tester.element(find.byIcon(Icons.close))).requestFocus();
    await tester.pumpAndSettle();
    expect(await tabs(tester, 1), ['db']);
  });

  /// The group's name is there however far the list is moved: over all the
  /// rows that are not built, and not next to the ones that are.
  testWidgets('going back, the name of the group is the last', (tester) async {
    Key? known() => primaryFocus!.context!
        .findAncestorWidgetOfExactType<CheckboxListTile>()
        ?.key;
    bool name() =>
        primaryFocus!.context!.findAncestorWidgetOfExactType<TextField>() !=
        null;
    await open(
      tester,
      _preview(
        [
          _host('web'),
          for (var h = 0; h < 40; h++) _host('old-$h', existing: true),
          _host('db'),
        ],
        const [],
        null,
        [
          for (var k = 0; k < 40; k++)
            ProgramKey(
              id: 'k-$k',
              label: 'key-$k',
              found: '~/.ssh/key-$k',
              saveAs: '~/.ssh/key-$k',
              usedBy: 1,
              encrypted: false,
            ),
        ],
        const [
          ProgramKnownHost(
            id: 'known',
            line: 'db.example.com ssh-ed25519',
            fingerprint: 'SHA256:known',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    // The close button and the group's name, first.
    expect(await tabs(tester, 5), [es.selectAll, 'web', 'db']);
    expect(await tabs(tester, 1), isEmpty);
    expect(known(), const ValueKey('import.known.known'));
    expect(await tabs(tester, 3, back: true), ['db', 'web', es.selectAll]);
    expect(await tabs(tester, 1, back: true), isEmpty);
    expect(name(), isTrue);
  });

  testWidgets('with many warnings open, Tab goes from them to the rows', (
    tester,
  ) async {
    await open(
      tester,
      _preview(
        [for (var h = 0; h < 80; h++) _host('web-$h')],
        [for (var h = 0; h < 80; h++) _mosh('h-web-$h', 'web-$h')],
      ),
    );
    await tester.pumpAndSettle();
    // The close button, the group's name, and then the button.
    expect(await tabs(tester, 3), isEmpty);
    expect(
      primaryFocus!.context!.findAncestorWidgetOfExactType<TextButton>()?.key,
      const ValueKey('import.changes.all'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('• ${es.warnMosh('web-10')}'), findsOneWidget);
    // The button is gone: the keyboard is on the first of the new lines.
    final line = find.descendant(
      of: find.byWidget(primaryFocus!.context!.widget),
      matching: find.byType(Text),
    );
    expect(
      tester.widget<Text>(line).textSpan?.toPlainText(),
      '• ${es.warnMosh('web-5')}',
    );
    expect(box(es.selectAll), findsNothing);
    expect(await tabs(tester, 2), [es.selectAll, 'web-0']);
    expect(await tabs(tester, 1, back: true), [es.selectAll]);
  });

  /// Its row is gone once it is far enough: the keyboard is not to go back
  /// to what had it before, that would take the view there.
  testWidgets('what has the keyboard goes out of view, and it stays', (
    tester,
  ) async {
    await open(tester, _preview(_inventory(5000)));
    await tester.pumpAndSettle();
    expect((await tabs(tester, 6)).last, 'web-0');
    final list = scrolled(tester, 'web-0');
    list.jumpTo(3000);
    await tester.pumpAndSettle();
    expect(list.pixels, 3000);
    final next = (await tabs(tester, 1)).single;
    expect(box(next), findsOneWidget);
    expect(list.pixels, closeTo(3000, 50));
  });

  /// Going back with them is going back to where they came from, and that
  /// is not always a row.
  testWidgets('the arrows go there and back, with their row gone', (
    tester,
  ) async {
    await open(tester, _preview(_inventory(5000)));
    await tester.pumpAndSettle();
    expect((await tabs(tester, 6)).last, 'web-0');
    final list = scrolled(tester, 'web-0')..jumpTo(3000);
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(focused(tester), startsWith('web-'), reason: '$key');
      // Three rows, and no more.
      expect(list.pixels, closeTo(3000, 200), reason: '$key');
    }
  });

  testWidgets('an arrow held down over what cannot be picked, and back', (
    tester,
  ) async {
    await open(
      tester,
      _preview([
        _host('web'),
        for (var h = 0; h < 120; h++) _host('old-$h', existing: true),
        _host('db'),
      ]),
    );
    await tester.pumpAndSettle();
    expect((await tabs(tester, 4)).last, 'web');
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pumpAndSettle();
    expect(focused(tester), 'db');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focused(tester), 'web');
  });

  for (final over in [true, false]) {
    testWidgets('into the list from ${over ? 'over' : 'under'} it, the row it '
        'goes to is in view', (tester) async {
      await open(
        tester,
        _preview(
          [for (var h = 0; h < 200; h++) _host('web-$h')],
          const [],
          'Termius',
        ),
      );
      await tester.pumpAndSettle();
      if (over) scrolled(tester, 'web-0').jumpTo(3000);
      Focus.of(tester.element(find.byIcon(Icons.close))).requestFocus();
      await tester.pumpAndSettle();
      // Under it are the buttons.
      if (!over) {
        expect(await tabs(tester, 2, back: true), [es.importN(200), es.cancel]);
      }
      expect(await tabs(tester, 1, back: !over), [startsWith('web-')]);
    });
  }

  /// Looking for the next row takes a frame for each page, and in between
  /// the user goes on.
  Future<void> look(WidgetTester tester) async {
    await open(
      tester,
      _preview([
        _host('web'),
        for (var h = 0; h < 1000; h++) _host('old-$h', existing: true),
        _host('db'),
      ]),
    );
    await tester.pumpAndSettle();
    expect((await tabs(tester, 4)).last, 'web');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }

  testWidgets('closed while it looks for the next row, nothing fails', (
    tester,
  ) async {
    await look(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EditorFrame), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what takes the keyboard while it looks for a row keeps it', (
    tester,
  ) async {
    await look(tester);
    final close = Focus.of(tester.element(find.byIcon(Icons.close)));
    close.requestFocus();
    await tester.pumpAndSettle();
    expect(close.hasPrimaryFocus, isTrue);
    expect(box('db'), findsNothing);
  });

  testWidgets('a click does not move what is under the pointer', (
    tester,
  ) async {
    await open(
      tester,
      _preview(
        [for (var h = 0; h < 60; h++) _host('web-$h')],
        [_mosh('h-web-3', 'web-3')],
      ),
    );
    await tester.pumpAndSettle();
    Finder count(int n) =>
        find.byWidgetPredicate((w) => w is SectionLabel && w.trailing == '$n');
    for (final down in [0.0, 60.0]) {
      final list = scrolled(tester, 'web-3')..jumpTo(down);
      await tester.pumpAndSettle();
      final next = tester.getTopLeft(box('web-4'));
      for (final n in [0, 1]) {
        await tester.tap(box('web-3'));
        await tester.pumpAndSettle();
        expect(count(n), findsOneWidget);
        expect(tester.getTopLeft(box('web-4')), next);
        expect(list.pixels, down);
      }
    }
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
    // Said to who hears it, and not by its color alone to who sees it.
    bool off(String text) {
      final said = tester.widget<Text>(line(text));
      final struck =
          (said.textSpan! as TextSpan).style?.decoration ==
          TextDecoration.lineThrough;
      expect(
        said.semanticsLabel,
        struck ? 'No afecta a lo marcado: $text' : isNull,
      );
      return struck;
    }

    expect(find.text(es.previewWarnings(1)), findsNWidgets(3));
    for (final who in ['web', 'db', 'prod', 'gone']) {
      expect(off(es.warnMosh(who)), isFalse, reason: who);
    }
    expect(off(es.warnShared(2)), isFalse);
    expect(find.byKey(const ValueKey('import.changes.all')), findsNothing);
    // Above what it is about.
    expect(
      tester.getTopLeft(line(es.warnShared(2))).dy,
      lessThan(tester.getTopLeft(box(es.selectAll)).dy),
    );

    // Without web nothing goes in its group.
    await tester.tap(box('web'));
    await tester.pumpAndSettle();
    expect(off(es.warnMosh('web')), isTrue);
    expect(off(es.warnMosh('prod')), isTrue);
    expect(off(es.warnMosh('db')), isFalse);
    // What is not here to be left out is said whatever is picked.
    await tester.tap(box(es.selectAll));
    await tester.pumpAndSettle();
    await tester.tap(box(es.selectAll));
    await tester.pumpAndSettle();
    expect(off(es.warnMosh('db')), isTrue);
    expect(off(es.warnMosh('gone')), isFalse);
    expect(off(es.warnShared(2)), isFalse);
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
