// What a live connection says of itself: also that its server can use the
// user's keys (UI-108).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/connection.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/vault.dart' show ProtocolKind;
import 'package:openward/tabs/connection_panels.dart';
import 'package:openward/ui/themes.dart';

/// Connected, and nothing else.
class _Live extends Fake implements ConnectionController {
  _Live({required bool agentForward})
    : connected = ConnectedView(
        protocol: ProtocolKind.ssh,
        mosh: false,
        agentForward: agentForward,
        host: 'web-1.example.com',
        port: 22,
        kex: 'mlkem768x25519-sha256',
        postQuantum: true,
        cipher: 'chacha20-poly1305',
        hostKeyAlgorithm: 'ssh-ed25519',
        fingerprint: 'SHA256:abc',
        trust: TrustKind.known,
        ca: '',
        hops: 1,
        connectMs: 42,
      );

  @override
  final ConnectedView? connected;
  @override
  String get label => 'web-1';
  @override
  List<String> get route => const ['web-1'];
}

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  testWidgets('it tells when the agent goes with it, and only then', (
    tester,
  ) async {
    late BuildContext root;
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('es'),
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
    for (final forwards in [true, false]) {
      unawaited(showConnectionInfo(root, _Live(agentForward: forwards)));
      await tester.pumpAndSettle();
      expect(find.text(es.fingerprint), findsOneWidget);
      expect(
        find.text(es.agentForwardInfo),
        forwards ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text(es.close));
      await tester.pumpAndSettle();
    }
  });
}
