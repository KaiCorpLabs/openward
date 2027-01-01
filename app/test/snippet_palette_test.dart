// The palette of snippets: the one chosen with the arrows is always in view.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/snippets/palette.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart' show OwTheme;

import 'phone.dart';

SnippetView _snippet(int i) => SnippetView(
  id: 's$i',
  rev: BigInt.one,
  spec: SnippetSpec(label: 'snippet $i', script: 'echo $i'),
  variables: const SnippetVariables(asked: [], builtins: []),
);

void main() {
  setUpAll(initPhone);
  setUp(() => Device.debugMobile = false);
  tearDown(() => Device.debugMobile = null);

  Finder row(int i) => find.byKey(ValueKey('palette.snippet $i'));

  Future<void> open(
    WidgetTester tester, {
    required Size size,
    OwTheme? theme,
    bool split = false,
  }) async {
    final core = PhoneCore()
      ..snippetList = [for (var i = 1; i <= 20; i++) _snippet(i)];
    final ref = phoneContainer(core);
    final tabs = ref.read(tabsProvider.notifier);
    if (split) {
      Pane pane() => Pane(TerminalController(app: core, label: 'zsh'));
      tabs.addTabs([
        SessionTab.withPanes(
          Panes.of(PaneSplit(Axis.horizontal, pane(), pane())),
        ),
      ]);
    } else {
      tabs.openLocal();
    }
    await startPhone(
      tester,
      ref,
      size: size,
      theme: theme,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSnippetPalette(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    int times = 1,
  ]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump();
    }
  }

  /// Chosen, and where it can be seen.
  void expectOn(int i) {
    expect(row(i).hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: row(i), matching: find.text('↩')),
      findsOneWidget,
    );
  }

  testWidgets('the arrows keep the chosen one in view, and go round', (
    tester,
  ) async {
    await open(tester, size: const Size(800, 600));
    expectOn(1);
    await press(tester, LogicalKeyboardKey.arrowDown, 12);
    expectOn(13);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expectOn(12);
    await press(tester, LogicalKeyboardKey.arrowDown, 9);
    expectOn(1);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expectOn(20);
    await tester.enterText(
      find.byKey(const ValueKey('snippets.query')),
      'snippet',
    );
    await tester.pump();
    expectOn(1);
    await endPhone(tester);
  });

  testWidgets('it says which of two panes alike it goes to', (tester) async {
    await open(tester, size: const Size(800, 600), split: true);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('snippets.query')),
    );
    final l = lookupAppLocalizations(const Locale('es'));
    expect(field.decoration!.suffixText, l.inWhere('zsh 1'));
    await endPhone(tester);
  });

  testWidgets('it has the corners and the edge of a panel', (tester) async {
    final theme = OwThemes.bunker;
    await open(tester, size: const Size(800, 600), theme: theme);
    final panel = tester.widget<Material>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('snippets.query')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      panel.shape,
      RoundedRectangleBorder(side: BorderSide(color: theme.colors.outline)),
    );
    await endPhone(tester);
  });

  testWidgets('it fits a low window', (tester) async {
    await open(tester, size: const Size(800, 300));
    expect(tester.takeException(), isNull);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expectOn(20);
    await endPhone(tester);
  });
}
