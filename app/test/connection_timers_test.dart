import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/connection.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/tabs/connection_motion.dart';
import 'package:openward/ui/themes.dart';

/// A connection with no answer since `stalledSince`.
class _Stalled extends Fake implements ConnectionController {
  _Stalled(this.stalledSince);

  @override
  DateTime? stalledSince;
}

void main() {
  /// «Sin respuesta · N s» counts up while it lasts: its timer ticks, and
  /// what is around it is not built again for it.
  testWidgets('the seconds without an answer go on counting', (tester) async {
    final since = DateTime.now().subtract(const Duration(seconds: 3));
    final controller = _Stalled(since);
    var built = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              built++;
              return StalledText(controller: controller);
            },
          ),
        ),
      ),
    );
    String seconds() =>
        tester.widget<Text>(find.textContaining('Sin respuesta · ')).data!;
    final before = seconds();
    expect(before, matches(r'^Sin respuesta · \d+ s · comprobando…$'));
    built = 0;
    // Real time passes; the widget only shows it if its timer fires.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1100)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(seconds(), isNot(before));
    expect(built, 0);
    await tester.pumpWidget(const SizedBox());
  });
}
