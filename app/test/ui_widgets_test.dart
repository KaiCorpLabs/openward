// The pieces that several pages share: what they look like and what they say.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/environment.dart';
import 'package:vaelik/ui/focus_ring.dart';
import 'package:vaelik/ui/page.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/widgets.dart';

Widget _app(Widget child, {OwTheme? theme, double textScale = 1}) =>
    MaterialApp(
      theme: materialTheme(theme ?? OwThemes.grafito),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: page!,
      ),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('a busy button cannot be pressed, and says what it is doing', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var pressed = 0;
    Widget button({required bool busy}) => _app(
      OwBusyButton(
        busy: busy,
        onPressed: () => pressed++,
        label: 'Crear clave',
        busyLabel: 'Creando la clave',
      ),
    );
    await tester.pumpWidget(button(busy: false));
    expect(find.byType(OwSpinner), findsNothing);
    await tester.tap(find.text('Crear clave'));
    expect(pressed, 1);

    await tester.pumpWidget(button(busy: true));
    expect(find.byType(OwSpinner), findsOneWidget);
    expect(find.text('Crear clave'), findsNothing);
    await tester.tap(find.byType(OwBusyButton));
    expect(pressed, 1);
    expect(
      tester.getSemantics(find.text('Creando la clave')),
      isSemantics(
        label: 'Creando la clave',
        isButton: true,
        isEnabled: false,
        isLiveRegion: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a busy button with large text stays within its place', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 200,
          child: OwBusyButton(
            busy: true,
            onPressed: () {},
            label: 'Guardar y conectar',
          ),
        ),
        textScale: 2,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(OwSpinner)),
      const Size.square(OwIcon.small),
    );
  });

  testWidgets('the small buttons: one height, and a border only where it is '
      'asked for', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (c) {
            context = c;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  style: compactButtonStyle(c),
                  onPressed: () {},
                  child: const Text('plain'),
                ),
                OutlinedButton(
                  style: compactButtonStyle(c, quiet: true),
                  onPressed: () {},
                  child: const Text('quiet'),
                ),
                FilledButton(
                  style: compactButtonStyle(c, filled: true),
                  onPressed: () {},
                  child: const Text('filled'),
                ),
                FilledButton(
                  style: compactButtonStyle(c, filled: true),
                  onPressed: null,
                  child: const Text('off'),
                ),
              ],
            );
          },
        ),
      ),
    );
    final c = context.ow.colors;
    Finder box(String text) => find
        .ancestor(of: find.text(text), matching: find.byType(Material))
        .first;
    Material material(String text) => tester.widget<Material>(box(text));
    BorderSide side(String text) =>
        (material(text).shape! as OutlinedBorder).side;

    for (final text in ['plain', 'quiet', 'filled', 'off']) {
      expect(tester.getSize(box(text)).height, 28, reason: text);
    }
    expect(side('plain').color, c.control);
    expect(side('quiet'), BorderSide.none);
    expect(side('filled'), BorderSide.none);
    expect(material('filled').color, c.primary);
    expect(material('off').color, c.disabledFill);
  });

  testWidgets('the filter of a bar fills it, with the border of a field', (
    tester,
  ) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    String? submitted;
    // Its buttons are pills, and its search with them.
    final theme = OwThemes.papel;
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 520,
          child: OwFilterField(
            controller: text,
            hint: 'Buscar',
            onChanged: (_) {},
            bar: true,
            fieldKey: const ValueKey('search'),
            focusNode: focus,
            onSubmitted: (v) => submitted = v,
          ),
        ),
        theme: theme,
      ),
    );
    final field = find.byKey(const ValueKey('search'));
    expect(tester.getSize(field).width, 520);
    final border =
        tester.widget<TextField>(field).decoration!.enabledBorder!
            as OutlineInputBorder;
    expect(border.borderSide.color, theme.colors.control);
    expect(border.borderRadius, BorderRadius.circular(theme.shape.control));
    focus.requestFocus();
    await tester.pump();
    await tester.enterText(field, 'web');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(submitted, 'web');
  });

  testWidgets('an empty state in a narrow place, with its two ways out', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 220,
          child: SingleChildScrollView(
            child: OwEmptyState(
              icon: Icons.dns_outlined,
              title: 'Sin hosts',
              body: 'Guarda aquí los equipos a los que te conectas.',
              compact: true,
              action: FilledButton(
                onPressed: () {},
                child: const Text('Nuevo host'),
              ),
            ),
          ),
        ),
        textScale: 2,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.widget<Icon>(find.byIcon(Icons.dns_outlined)).size, 30);
    expect(find.text('Nuevo host'), findsOneWidget);
  });

  testWidgets('keys and addresses look for what their font lacks in the '
      'one the app brings', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (c) {
            context = c;
            return const KeyCap('↩');
          },
        ),
        // Its font has no ↩.
        theme: OwThemes.bunker,
      ),
    );
    for (final (what, style) in [
      ('a key', tester.widget<Text>(find.text('↩')).style!),
      ('an address', monoStyle(context)),
      ('a small button', smallButtonText(context)),
    ]) {
      expect(style.fontFamilyFallback?.first, 'JetBrains Mono', reason: what);
    }
  });

  testWidgets('a small button in a font that is not installed is not drawn '
      'in the one for keys', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
        theme: OwThemes.grafito.copyWith(fonts: const OwFonts(ui: 'Fira Snas')),
      ),
    );
    expect(smallButtonText(context).fontFamily, 'Fira Snas');
    expect(smallButtonText(context).fontFamilyFallback, isNull);
    expect(monoStyle(context).fontFamilyFallback?.first, 'JetBrains Mono');
  });

  testWidgets('a theme of square corners has them in rows and badges too', (
    tester,
  ) async {
    KeyboardMode.active.value = true;
    addTearDown(() => KeyboardMode.active.value = false);
    await tester.pumpWidget(
      _app(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FocusOutline(
              child: Focus(
                autofocus: true,
                child: SizedBox(width: 100, height: 30),
              ),
            ),
            SystemBadge(
              env: EnvironmentView(
                name: 'Producción',
                short: 'prod',
                color: 'red',
              ),
            ),
          ],
        ),
        theme: OwThemes.bunker,
      ),
    );
    await tester.pumpAndSettle();
    for (final type in [FocusOutline, SystemBadge]) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(type),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.border, isNotNull, reason: '$type');
      expect(decoration.borderRadius, BorderRadius.zero, reason: '$type');
    }
  });
}
