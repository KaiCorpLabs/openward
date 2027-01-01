import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/widgets.dart';

import 'host_address_test.dart' show EditedHost, openEditor;
import 'phone.dart' show endPhone, initPhone;

/// An editor in its panel: one field, saved or not.
class _Editor extends StatefulWidget {
  const _Editor();

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  final _name = TextEditingController(text: 'web');

  /// The port is set here, in a field of its own; ↺ inherits it again.
  bool _port = true;

  @override
  Widget build(BuildContext context) => EditorFrame(
    title: 'Host',
    subtitle: null,
    error: null,
    onSave: () => Navigator.pop(context, true),
    snapshot: () => '${_name.text} $_port',
    children: [
      TextField(key: const ValueKey('name'), controller: _name),
      if (_port) const TextField(key: ValueKey('port')),
      TextButton(
        key: const ValueKey('reset'),
        onPressed: () => setState(() => _port = false),
        child: const Text('↺'),
      ),
    ],
  );
}

void main() {
  setUpAll(initPhone);

  Future<Future<bool>> open(WidgetTester tester) async {
    late BuildContext root;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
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
    final closed = showSidePanel(root, (_) => const _Editor());
    await tester.pumpAndSettle();
    return closed;
  }

  testWidgets('an editor without changes closes at once', (tester) async {
    final closed = await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar los cambios?'), findsNothing);
    expect(await closed, isFalse);
  });

  /// The focused field goes (the setting inherits again): the focus
  /// comes back to the panel, and Esc still reaches it.
  testWidgets('a field that goes with the focus leaves Esc working', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('port')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('reset')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('port')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar los cambios?'), findsOneWidget);
  });

  testWidgets('with changes, Esc, Cancel and a click outside ask first', (
    tester,
  ) async {
    final closed = await open(tester);
    await tester.enterText(find.byKey(const ValueKey('name')), 'db');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar los cambios?'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancelar').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('name')), findsOneWidget);

    // A click on the scrim, left of the panel.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar los cambios?'), findsOneWidget);
    await tester.tap(find.text('Descartar'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('name')), findsNothing);
    expect(await closed, isFalse);
  });

  testWidgets('opened from a menu, with no field focused, Esc still asks', (
    tester,
  ) async {
    late BuildContext root;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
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
    final action = showMenu<VoidCallback>(
      context: root,
      position: const RelativeRect.fromLTRB(10, 10, 10, 10),
      items: [
        PopupMenuItem(
          value: () => showSidePanel(root, (_) => const _Editor()),
          child: const Text('Editar…'),
        ),
      ],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar…'));
    await tester.pumpAndSettle();
    (await action)?.call();
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('name')), 'db');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar los cambios?'), findsOneWidget);
  });

  group('the buttons', () {
    /// The editor's frame, `width` wide. What was pressed goes to the list.
    Future<List<String>> pump(
      WidgetTester tester, {
      required bool connectIsMain,
      double width = 560,
      double text = 0.5,
      bool connects = true,
      bool deletes = true,
      bool working = false,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.reset);
      final pressed = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // The test font is twice as wide as a real one.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: EditorFrame(
              title: 'Host',
              subtitle: null,
              error: null,
              onSave: () => pressed.add('save'),
              onSaveAndConnect: connects ? () => pressed.add('connect') : null,
              connectIsMain: connectIsMain,
              onDelete: deletes ? () => pressed.add('delete') : null,
              working: working,
              children: const [TextField(key: ValueKey('name'))],
            ),
          ),
        ),
      );
      await tester.pump();
      return pressed;
    }

    double x(WidgetTester tester, String text) =>
        tester.getCenter(find.text(text)).dx;

    testWidgets('of something new, connecting is the main one', (tester) async {
      final pressed = await pump(tester, connectIsMain: true, deletes: false);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Guardar y conectar'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Guardar'), findsOneWidget);
      expect(x(tester, 'Cancelar'), greaterThan(200));
      expect(x(tester, 'Guardar'), greaterThan(x(tester, 'Cancelar')));
      expect(
        x(tester, 'Guardar y conectar'),
        greaterThan(x(tester, 'Guardar')),
      );
      await tester.tap(find.text('Guardar y conectar'));
      await tester.tap(find.text('Guardar'));
      expect(pressed, ['connect', 'save']);
    });

    testWidgets('of what there was, saving is the main one', (tester) async {
      final pressed = await pump(tester, connectIsMain: false);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Guardar'), findsOneWidget);
      // «Eliminar» alone on the left, away from the rest.
      expect(x(tester, 'Eliminar'), lessThan(140));
      expect(x(tester, 'Cancelar'), greaterThan(200));
      expect(
        x(tester, 'Guardar y conectar'),
        greaterThan(x(tester, 'Cancelar')),
      );
      expect(
        x(tester, 'Guardar'),
        greaterThan(x(tester, 'Guardar y conectar')),
      );
      await tester.tap(find.text('Eliminar'));
      expect(pressed, ['delete']);
    });

    testWidgets('with one way to save, it is the main one', (tester) async {
      await pump(tester, connectIsMain: true, connects: false);
      expect(find.widgetWithText(FilledButton, 'Guardar'), findsOneWidget);
    });

    testWidgets('the keyboard only saves, whatever the main one is', (
      tester,
    ) async {
      final pressed = await pump(tester, connectIsMain: true);
      await tester.tap(find.byKey(const ValueKey('name')));
      await tester.pump();
      for (final held in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await tester.sendKeyDownEvent(held);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(held);
      }
      expect(pressed, ['save', 'save']);
    });

    testWidgets('while it saves, the main one says so and the rest wait', (
      tester,
    ) async {
      final pressed = await pump(tester, connectIsMain: false, working: true);
      final busy = find.byType(OwBusyButton);
      expect(
        find.descendant(of: busy, matching: find.text('Guardar')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: busy, matching: find.byType(OwSpinner)),
        findsOneWidget,
      );
      await tester.tap(busy);
      await tester.tap(find.text('Guardar y conectar'));
      expect(pressed, isEmpty);
    });

    for (final (connectIsMain, working) in [
      (true, false),
      (false, false),
      (false, true),
    ]) {
      testWidgets('fit in a narrow window with large text'
          '${connectIsMain ? ', connecting first' : ''}'
          '${working ? ', while it saves' : ''}', (tester) async {
        final pressed = await pump(
          tester,
          connectIsMain: connectIsMain,
          working: working,
          width: 312,
          text: 2,
        );
        expect(tester.takeException(), isNull);
        for (final text in ['Eliminar', 'Cancelar', 'Guardar']) {
          final at = tester.getRect(find.text(text));
          expect(at.left, greaterThanOrEqualTo(0), reason: text);
          expect(at.right, lessThanOrEqualTo(312), reason: text);
        }
        await tester.tap(find.text('Guardar'));
        expect(pressed, working ? isEmpty : ['save']);
      });
    }

    testWidgets('a new host is saved to connect; one there was, only saved', (
      tester,
    ) async {
      final core = EditedHost();
      await openEditor(tester, core, id: null);
      expect(
        find.widgetWithText(FilledButton, 'Guardar y conectar'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Guardar'), findsNothing);
      await endPhone(tester);

      await openEditor(
        tester,
        EditedHost(settings: const SettingsSpec(user: 'root')),
      );
      expect(find.widgetWithText(FilledButton, 'Guardar'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Guardar y conectar'),
        findsOneWidget,
      );
      await endPhone(tester);
    });
  });
}
