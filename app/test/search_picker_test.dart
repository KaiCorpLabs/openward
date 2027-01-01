import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/ui/search_picker.dart';
import 'package:vaelik/ui/themes.dart';

import 'phone.dart' show landscape, portrait, raiseKeyboard, smallTargets;

/// What the last picker answered; [_open] while it has not.
const _open = 'open';
Object? _answer;

final _tags = [
  for (var i = 0; i < 1200; i++)
    PickerItem(value: i, title: 'tag-$i', trailing: '1'),
];

Finder get _rows => find.byWidgetPredicate(
  (w) => switch (w.key) {
    ValueKey(:final String value) => value.startsWith('picker.row.'),
    _ => false,
  },
);

/// A window with a button that opens `picker`, pressed.
Future<void> _start(
  WidgetTester tester,
  Future<Object?> Function(BuildContext context) picker,
) async {
  _answer = _open;
  await tester.pumpWidget(
    MaterialApp(
      theme: materialTheme(OwThemes.grafito),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => _answer = await picker(context),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
}

Future<Object?> _one(BuildContext context, {Set<int> chosen = const {}}) =>
    pickOne(
      context,
      title: 'Elegir',
      hint: 'Buscar',
      nothing: 'Nada coincide.',
      items: _tags,
      chosen: chosen,
    );

Future<Object?> _several(BuildContext context, {Set<int> chosen = const {}}) =>
    pickSeveral(
      context,
      title: 'Filtrar por etiqueta',
      hint: 'Buscar una etiqueta',
      nothing: 'Nada coincide.',
      items: _tags,
      chosen: chosen,
    );

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

/// A phone's screen, with its text at `scale`.
void _phone(WidgetTester tester, Size size, {double scale = 1}) {
  Device.debugMobile = true;
  addTearDown(() => Device.debugMobile = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  testWidgets('only the rows in view are built', (tester) async {
    await _start(tester, _one);
    expect(find.text('tag-0'), findsOneWidget);
    expect(_rows.evaluate().length, lessThan(40));
  });

  testWidgets('typing filters, and Enter takes the first', (tester) async {
    await _start(tester, _one);
    await tester.enterText(find.byType(TextField), 'TAG-777');
    await tester.pumpAndSettle();
    expect(_rows, findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(_answer, (value: 777));
  });

  testWidgets('with no match it says so, and the keys do nothing', (
    tester,
  ) async {
    await _start(tester, _one);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('Nada coincide.'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(_answer, _open);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the arrows keep the highlight in view, and go round', (
    tester,
  ) async {
    await _start(tester, _one);
    for (var i = 0; i < 15; i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(find.text('tag-15').hitTestable(), findsOneWidget);
    for (var i = 0; i < 16; i++) {
      await _key(tester, LogicalKeyboardKey.arrowUp);
    }
    expect(find.text('tag-1199').hitTestable(), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(_answer, (value: 1199));
  });

  testWidgets('it opens on the one chosen', (tester) async {
    await _start(tester, (context) => _one(context, chosen: {600}));
    expect(find.text('tag-600').hitTestable(), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(_answer, (value: 601));
  });

  testWidgets('none is an answer, and Esc is not one', (tester) async {
    Future<Object?> group(BuildContext context) => pickOne<String?>(
      context,
      title: 'Grupo',
      hint: 'Buscar grupos',
      nothing: 'Nada coincide.',
      items: const [
        PickerItem(value: null, title: 'Sin grupo'),
        PickerItem(value: 'a', title: 'Producción'),
      ],
    );
    await _start(tester, group);
    await tester.tap(find.text('Sin grupo'));
    await tester.pumpAndSettle();
    expect(_answer, (value: null));
    await _start(tester, group);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(TextField), findsNothing);
    expect(_answer, isNull);
  });

  testWidgets('a caller finds its own rows', (tester) async {
    final asked = <String>[];
    await _start(
      tester,
      (context) => pickOne(
        context,
        title: 'Elegir',
        hint: 'Buscar',
        nothing: 'Nada coincide.',
        items: _tags,
        find: (q) {
          asked.add(q);
          return [_tags[5]];
        },
      ),
    );
    await tester.enterText(find.byType(TextField), ' Web ');
    await tester.pumpAndSettle();
    expect(asked, ['Web']);
    expect(find.text('tag-5'), findsOneWidget);
    expect(_rows, findsOneWidget);
  });

  testWidgets('several: a click or Enter ticks, and the button ends', (
    tester,
  ) async {
    await _start(tester, (context) => _several(context, chosen: {0, 5000}));
    await tester.tap(find.text('tag-2'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    // The click left the keyboard in the field, and the highlight there.
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.enter);
    await tester.tap(find.text('tag-0'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(_answer, _open);
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(_answer, {5000, 2, 3}, reason: 'what was not offered stays');
  });

  testWidgets('several: cancelled, nothing changes', (tester) async {
    final chosen = {1};
    await _start(tester, (context) => _several(context, chosen: chosen));
    await _key(tester, LogicalKeyboardKey.enter);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(_answer, isNull);
    expect(chosen, {1});
  });

  testWidgets('a screen reader hears the highlight and what is ticked', (
    tester,
  ) async {
    List<String> said() => [
      for (final a in tester.takeAnnouncements()) a.message,
    ];
    await _start(tester, _several);
    said();
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(said(), ['tag-1, 1']);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(said(), ['tag-1, 1, ${AppLocalizationsEs().selectedCountOnly(1)}']);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('picker.row.tag-1'))),
      isSemantics(label: 'tag-1\n1', isChecked: true, hasTapAction: true),
    );
    // Held down, only where it ends.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    expect(said(), ['tag-2, 1']);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(said(), ['tag-4, 1']);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(said(), ['Nada coincide.']);
  });

  testWidgets('on a phone: sizes for a finger, and its keyboard\'s Enter', (
    tester,
  ) async {
    _phone(tester, portrait);
    await _start(tester, _several);
    await raiseKeyboard(tester, 300);
    await tester.pumpAndSettle();
    expect(smallTargets(tester), isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(_answer, {0});
  });

  testWidgets('on a phone, its keyboard\'s Enter leaves ticked what was just '
      'tapped, and ticks what is typed next', (tester) async {
    _phone(tester, portrait);
    await _start(tester, _several);
    await tester.enterText(find.byType(TextField), 'tag-77');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('picker.row.tag-77')));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.enterText(find.byType(TextField), 'tag-88');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(_answer, {77, 88});
  });

  for (final (name, size, keyboard) in [
    ('upright', portrait, 300.0),
    ('on its side', landscape, 200.0),
  ]) {
    testWidgets('a phone $name, its keyboard up and text at 2x', (
      tester,
    ) async {
      _phone(tester, size, scale: 2);
      await _start(tester, _several);
      await tester.enterText(find.byType(TextField), 'tag-77');
      await raiseKeyboard(tester, keyboard);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // What was typed is still there when the title makes way.
      expect(find.text('tag-77'), findsWidgets);
      final row = find.byKey(const ValueKey('picker.row.tag-77'));
      expect(tester.getRect(row).top, lessThan(size.height - keyboard));
      await tester.tap(row);
      await tester.pumpAndSettle();
      final done = find.byKey(const ValueKey('picker.done'));
      expect(
        tester.getRect(done).bottom,
        lessThanOrEqualTo(size.height - keyboard),
      );
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(_answer, {77});
    });
  }
}
