import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/ui/vigia_destination.dart';

import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets(
      'address keeps its identity at $scale and full accessible name',
      (tester) async {
        const long =
            'devops@amsterdam-02.servicios.operaciones.example.org:2222';
        const ipv6 = 'guardia@[2001:db8:abcd:0001:0123:4567:89ab:cdef]:65535';
        const hidden =
            'usu\u0301ario@amsterdam-02.servicios.\u202Ered.example.com:2222';
        const style = TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12);
        Future<void> present(String text, double width) async {
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(scale),
                  boldText: true,
                ),
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: VigiaDestination(text, style: style),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        final label = find.descendant(
          of: find.byType(VigiaDestination),
          matching: find.byType(Text),
        );
        for (final text in [long, ipv6, hidden]) {
          await present(text, 205);
          final shown = tester.widget<Text>(label);
          expect(shown.data, contains('…'));
          expect(shown.data, startsWith(text.substring(0, 2)));
          expect(shown.data, endsWith(text == ipv6 ? ']:65535' : ':2222'));
          final safe = text.replaceAll('\u202E', '⟨RLO⟩');
          expect(tester.getSemantics(label).label, safe);
          expect(find.byTooltip(safe), findsOneWidget);
          expect(shown.data, isNot(contains('\u202E')));
          expect(tester.getSize(label).width, lessThanOrEqualTo(205));
          expect(tester.takeException(), isNull);
        }
        await present('a@b.org:2222', 320);
        expect(find.text('a@b.org:2222'), findsOneWidget);
        await present(long, 1);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'keep an environment and a port when the inspector is closed at $scale',
      (tester) async {
        const address =
            'cluster-01.amsterdam.servicios.operaciones.example.org';
        final atlas = vigiaHosts().first;
        final data = VigiaCore()
          ..hostList = [
            HostView(
              id: atlas.id,
              label: atlas.label,
              address: address,
              tags: const [],
              user: atlas.user,
              port: 2222,
              protocol: atlas.protocol,
              favorite: 0,
              environment: atlas.environment,
              terminalScheme: '',
              startupSnippet: '',
            ),
          ];
        final ref = await vigiaDesktop(
          tester,
          data: data,
          size: const Size(760, 480),
          scale: scale,
        );
        await tester.tap(vigiaKey('vigia.nav.hosts'));
        await tester.pumpAndSettle();
        final row = vigiaKey('hosts.row.Atlas');
        final destination = find.descendant(
          of: row,
          matching: find.byType(VigiaDestination),
        );
        expect(destination, findsOneWidget);
        final text = tester.widget<Text>(
          find.descendant(of: destination, matching: find.byType(Text)),
        );
        expect(text.data, endsWith(':2222'));
        expect(text.data, contains('…'));
        expect(text.semanticsLabel, 'deploy@$address:2222');
        expect(
          find.descendant(of: row, matching: find.text('Producción')),
          findsOneWidget,
        );
        expect(
          tester.getBottomLeft(find.text('Producción').first).dy,
          lessThanOrEqualTo(480),
        );
        if (scale == 2.0) await captureVigia(tester, 'host-destino');
        await finishVigia(tester, ref);
      },
    );
  }
}
