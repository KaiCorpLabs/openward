// Input that went nowhere (the program does not read, and too much waits
// for it already): the pane says so, once, and the history does not take
// the line for what was typed.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/tabs/find_bar.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

void main() {
  testWidgets('input that is lost is said, once', (tester) async {
    final c = TerminalController(app: FakeVaelik(), label: 'local');
    final session = c.session as FakeSession;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) => InputLostNotice(controller: c),
          ),
        ),
      ),
    );
    Future<void> look({required bool lost}) async {
      session.meta = TermMeta(title: '', bell: false, inputLost: lost);
      session.wake();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    final notice = find.textContaining('No se ha enviado');
    await look(lost: false);
    expect(notice, findsNothing);

    await look(lost: true);
    expect(notice, findsOneWidget);
    expect(c.inputLost, isFalse, reason: 'said');

    // More keys while it is there: not one notice after another.
    await look(lost: true);
    await look(lost: true);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget, reason: 'it stays until it is closed');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);

    await look(lost: true);
    expect(notice, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
