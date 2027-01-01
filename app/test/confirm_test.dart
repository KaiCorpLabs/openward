import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/ui/confirm.dart';
import 'package:vaelik/ui/focus_ring.dart';
import 'package:vaelik/ui/page.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';

Widget _app(Widget Function(BuildContext) button) => MaterialApp(
  theme: materialTheme(OwThemes.grafito),
  locale: const Locale('es'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: Center(child: Builder(builder: button)),
  ),
);

/// Opens what `ask` shows, from a button.
Future<void> _open(WidgetTester tester, void Function(BuildContext) ask) async {
  await tester.pumpWidget(
    _app(
      (context) =>
          TextButton(onPressed: () => ask(context), child: const Text('ask')),
    ),
  );
  await tester.tap(find.text('ask'));
  await tester.pumpAndSettle();
}

/// The button that goes ahead.
FilledButton _action(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton));

void main() {
  /// Enter does what the focused button says: going ahead when nothing is
  /// lost, staying when something would be.
  testWidgets('a confirmation: Enter and Esc, by what it risks', (
    tester,
  ) async {
    bool? answer;
    await tester.pumpWidget(
      _app(
        (context) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () async => answer = await confirmAction(
                context,
                title: 'Abrir las tres',
                action: 'Abrir',
              ),
              child: const Text('safe'),
            ),
            TextButton(
              onPressed: () async => answer = await confirmDestructive(
                context,
                title: 'Borrar web',
                action: 'Borrar',
              ),
              child: const Text('danger'),
            ),
          ],
        ),
      ),
    );
    for (final (button, key, expected) in [
      ('safe', LogicalKeyboardKey.enter, true),
      ('safe', LogicalKeyboardKey.escape, false),
      ('danger', LogicalKeyboardKey.enter, false),
      ('danger', LogicalKeyboardKey.escape, false),
    ]) {
      answer = null;
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(answer, expected, reason: '$button, $key');
    }
  });

  testWidgets('the icon of a confirmation is beside its title, which stays at '
      'the start', (tester) async {
    final c = OwThemes.grafito.colors;
    for (final (danger, color) in [(false, c.warn), (true, c.danger)]) {
      await _open(
        tester,
        (context) => confirmAction(
          context,
          title: 'Abrir ejecuta un programa',
          body: 'Viene de otro equipo.',
          action: 'Abrir',
          icon: Icons.warning_amber,
          danger: danger,
        ),
      );
      final icon = find.byIcon(Icons.warning_amber);
      final title = find.text('Abrir ejecuta un programa');
      expect(tester.widget<Icon>(icon).color, color);
      expect(
        tester.getTopLeft(icon).dx,
        tester.getTopLeft(find.text('Viene de otro equipo.')).dx,
      );
      expect(
        tester.getTopLeft(title).dx,
        tester.getTopRight(icon).dx + OwSpace.s5,
      );
      expect(
        tester.getTopLeft(title).dy,
        lessThan(tester.getBottomLeft(icon).dy),
        reason: 'in the same line',
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('asking for a text: one that will not do is not taken', (
    tester,
  ) async {
    String? answer;
    await _open(
      tester,
      (context) async => answer = await askText(
        context,
        title: 'Cambiar nombre',
        action: 'Guardar',
        initial: 'web',
        label: 'Nombre',
        fieldKey: const ValueKey('field'),
        validate: (v) => v.isEmpty
            ? ''
            : v.contains('/')
            ? 'Sin barras'
            : null,
      ),
    );
    final field = find.byKey(const ValueKey('field'));
    expect(find.text('Nombre'), findsOneWidget);
    expect(_action(tester).enabled, isTrue);
    for (final (text, problem) in [
      ('a/b', findsOneWidget),
      // Nothing to say: it is plain to see.
      ('', findsNothing),
    ]) {
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
      expect(find.text('Sin barras'), problem, reason: '«$text»');
      expect(_action(tester).enabled, isFalse, reason: '«$text»');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget, reason: 'Enter with «$text»');
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isTrue,
        reason: 'to go on writing after «$text»',
      );
    }
    await tester.enterText(field, 'web 2');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(answer, 'web 2');
  });

  testWidgets('asking for a text: with no check, an empty one is an answer', (
    tester,
  ) async {
    String? answer;
    await _open(
      tester,
      (context) async => answer = await askText(
        context,
        title: 'Nota',
        action: 'Guardar',
        initial: 'algo',
      ),
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(answer, '');
  });

  testWidgets('asking for a text: what it says under the field is read whole', (
    tester,
  ) async {
    const help =
        'Solo para ti: no se envía al servidor ni sale de este equipo.';
    await _open(
      tester,
      (context) =>
          askText(context, title: 'Nota', action: 'Guardar', help: help),
    );
    expect(
      tester.getSize(find.text(help)).height,
      greaterThan(1.8 * OwText.small),
      reason: 'more than a line',
    );
  });

  /// A desktop selects everything in a field that gets the focus.
  testWidgets('asking for a text: what is selected at first', (tester) async {
    await _open(
      tester,
      (context) => askText(
        context,
        title: 'Cambiar nombre',
        action: 'Guardar',
        initial: 'nota.txt',
        selection: const TextSelection(baseOffset: 0, extentOffset: 4),
      ),
    );
    final text = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(text.selection.textInside(text.text), 'nota');
  }, variant: TargetPlatformVariant.desktop());

  /// With no border, it is told from the text around as any text button is.
  testWidgets('a small button with no border is underlined under the mouse', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        (context) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              style: compactButtonStyle(context, quiet: true),
              onPressed: () {},
              child: const Text('quiet'),
            ),
            OutlinedButton(
              style: compactButtonStyle(context),
              onPressed: () {},
              child: const Text('plain'),
            ),
          ],
        ),
      ),
    );
    TextStyle style(String text) => tester
        .widget<RichText>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        )
        .text
        .style!;
    expect(style('quiet').fontSize, OwText.small);
    expect(style('quiet').fontWeight, OwWeight.medium);
    expect(style('quiet').decoration, TextDecoration.none);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('quiet')));
    await tester.pumpAndSettle();
    expect(style('quiet').decoration, TextDecoration.underline);
    expect(style('quiet').fontSize, OwText.small);
    await mouse.moveTo(tester.getCenter(find.text('plain')));
    await tester.pumpAndSettle();
    expect(style('quiet').decoration, TextDecoration.none);
    expect(style('plain').decoration, isNot(TextDecoration.underline));
  });

  /// The ring shows where the keyboard is, and not after a click.
  testWidgets('the focus ring: with the keyboard only', (tester) async {
    KeyboardMode.watch();
    await tester.pumpWidget(
      _app(
        (context) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(onPressed: () {}, child: const Text('uno')),
            FilledButton(onPressed: () {}, child: const Text('dos')),
          ],
        ),
      ),
    );
    BorderSide? side(String text) {
      final material = tester.widget<Material>(
        find
            .ancestor(of: find.text(text), matching: find.byType(Material))
            .first,
      );
      return (material.shape as OutlinedBorder?)?.side;
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(side('uno')!.width, 2, reason: 'reached with Tab');
    expect(side('uno')!.strokeAlign, BorderSide.strokeAlignOutside);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(side('dos')!.width, 2);
    // Grafito's main button is in the accent: its ring is not.
    final c = OwThemes.grafito.colors;
    expect(side('dos')!.color, c.text);
    await tester.tap(find.text('dos'));
    await tester.pump();
    expect(side('dos')!.width, isNot(2), reason: 'a click');
  });
}
