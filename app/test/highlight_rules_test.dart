// Ajustes › Terminal › Resaltado: what it says of a rule of the user's that
// cost too much or cannot be used, and that the rule stays as it was.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/highlight_rules.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/settings/highlight_rules.dart';
import 'package:vaelik/terminal/cells.dart';
import 'package:vaelik/terminal/frame.dart';
import 'package:vaelik/terminal/highlight.dart';

import 'phone.dart';
import 'rule_fakes.dart';

void main() {
  setUpAll(initPhone);

  late DartRules engine;
  late ProviderContainer ref;

  Finder notice(String id) => find.byKey(ValueKey('highlight.$id.notice'));
  Finder on(String id) => find.byKey(ValueKey('highlight.$id.on'));

  /// The list with [rules] after the app's.
  Future<void> show(WidgetTester tester, List<HighlightRule> rules) async {
    Device.debugMobile = false;
    engine = useDartRules();
    ref = phoneContainer(PhoneCore());
    ref
        .read(settingsProvider.notifier)
        .update(
          (s) => s.copyWith(highlightRules: [...defaultHighlights, ...rules]),
        );
    await startPhone(
      tester,
      ref,
      size: const Size(900, 1400),
      home: const Scaffold(
        body: SingleChildScrollView(child: HighlightRules()),
      ),
    );
  }

  /// A frame with output, as the terminal draws it.
  void output() {
    final s = ref.read(settingsProvider);
    highlighterFor(on: s.highlight, rules: s.highlightRules)!.applyAll([
      [
        CellSpan(
          const Span(col: 0, width: 4, fg: 0, bg: 0, attrs: 0, text: 'aaa!'),
        ),
      ],
    ]);
  }

  List<HighlightRule> saved() => ref.read(settingsProvider).highlightRules;

  testWidgets('a rule that cost too much says so, stays saved as it was, and '
      'is tried again off and on', (tester) async {
    const rule = HighlightRule(id: 'custom:off', pattern: 'a+!', color: 5);
    await show(tester, const [rule]);
    expect(notice(rule.id), findsNothing);

    engine.costly.add(rule.pattern);
    output();
    await tester.pump();
    expect(notice(rule.id), findsOneWidget);
    expect(find.textContaining('Apagada hasta que cierres'), findsOneWidget);
    expect(saved().last, rule);
    expect(tester.widget<Switch>(on(rule.id)).value, isTrue);
    output();
    expect(engine.calls, hasLength(1), reason: 'not run again');

    await tester.tap(on(rule.id));
    await tester.pumpAndSettle();
    expect(notice(rule.id), findsNothing);
    await tester.tap(on(rule.id));
    await tester.pumpAndSettle();
    expect(notice(rule.id), findsNothing);
    engine.costly.clear();
    output();
    expect(engine.calls, hasLength(2));
    await tester.pump();
    expect(notice(rule.id), findsNothing);
    await endPhone(tester);
  });

  testWidgets('and is tried again when it is changed', (tester) async {
    const rule = HighlightRule(id: 'custom:edit', pattern: 'a+!', color: 5);
    await show(tester, const [rule]);
    engine.costly.add(rule.pattern);
    output();
    await tester.pump();
    expect(notice(rule.id), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('highlight.${rule.id}')),
        matching: find.byIcon(Icons.edit_outlined),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('highlight.pattern')),
      'a!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('highlight.save')));
    await tester.pumpAndSettle();
    expect(saved().last, rule.copyWith(pattern: 'a!'));
    expect(notice(rule.id), findsNothing);
    output();
    expect(engine.calls, hasLength(2));
    await endPhone(tester);
  });

  testWidgets('one that cannot be used says why, and is kept', (tester) async {
    const rules = [
      HighlightRule(id: 'custom:bad', pattern: '(', color: 5),
      HighlightRule(id: 'custom:empty', pattern: 'x*', color: 5),
      HighlightRule(id: 'custom:big', pattern: 'x{99999}', color: 5),
      HighlightRule(id: 'custom:good', pattern: 'x', color: 5),
    ];
    await show(tester, const []);
    engine.tooBig.add('x{99999}');
    ref
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(highlightRules: rules));
    await tester.pump();
    String said(String id) => tester.widget<Text>(notice(id)).data!;
    expect(said('custom:bad'), contains('no sabe leer'));
    expect(said('custom:empty'), contains('no resaltaría nada'));
    expect(said('custom:big'), contains('demasiado grande'));
    expect(notice('custom:good'), findsNothing);
    expect(saved(), rules);
    await endPhone(tester);
  });
}
