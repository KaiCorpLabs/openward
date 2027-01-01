// The guide of the first run.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/welcome/first_run.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// With no `~/.ssh/config` to bring.
class _Core extends LockCore {
  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async =>
      const [];
}

void main() {
  setUpAll(initPhone);

  testWidgets('the number of the current step reads on its fill', (
    tester,
  ) async {
    // Here what goes on the main button does not read on the accent.
    final theme = OwThemes.papel;
    await startPhone(
      tester,
      phoneContainer(_Core()),
      home: const FirstRun(),
      theme: theme,
    );
    expect(
      tester.widget<Text>(find.text('1')).style!.color,
      theme.colors.onAccent,
    );
    expect(theme.colors.onAccent, isNot(theme.colors.onPrimary));
    await endPhone(tester);
  });

  testWidgets('the chosen look has a tick, and not only another color', (
    tester,
  ) async {
    await startPhone(
      tester,
      phoneContainer(_Core()),
      home: const FirstRun(),
      theme: OwThemes.papel,
    );
    final l = lookupAppLocalizations(const Locale('es'));
    Future<void> tap(Finder what) async {
      await tester.ensureVisible(what);
      await tester.pump();
      await tester.tap(what);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Finder tick(String look) => find.descendant(
      of: find.ancestor(of: find.text(look), matching: find.byType(InkWell)),
      matching: find.byIcon(Icons.check),
    );

    await tap(find.text(l.next));
    final name = find.text(l.themeLight);
    final before = tester.getSize(name);
    // With large text a word of it would not fit in less.
    final card = find.ancestor(of: name, matching: find.byType(InkWell));
    expect(
      before.width,
      tester.getSize(card).width - 2 * (OwSpace.s4 + 2),
      reason: 'the name has the whole card',
    );
    expect(tick(l.themeSystem), findsOneWidget);
    expect(tick(l.themeLight), findsNothing);
    expect(tick(l.themeDark), findsNothing);
    await tap(name);
    expect(tick(l.themeSystem), findsNothing);
    expect(tick(l.themeLight), findsOneWidget);
    expect(tick(l.themeDark), findsNothing);
    expect(tester.getSize(name), before, reason: 'the name stays as it was');
    await endPhone(tester);
  });
}
