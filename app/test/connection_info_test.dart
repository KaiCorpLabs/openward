// What a live connection says of itself: also that its server can use the
// user's keys (UI-108), and that the host's sessions share it (CX-108).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/connection.dart';
import 'package:openward/l10n/l10n.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/vault.dart' show ProtocolKind;
import 'package:openward/tabs/connection_motion.dart';
import 'package:openward/tabs/connection_panels.dart';
import 'package:openward/ui/themes.dart';

/// Connected, and nothing else.
class _Live extends Fake implements ConnectionController {
  _Live({required bool agentForward, required bool shared})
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
        shared: shared,
      );

  @override
  final ConnectedView? connected;
  @override
  String get label => 'web-1';
  @override
  List<String> get route => const ['web-1'];
}

Widget _app(WidgetBuilder builder) => MaterialApp(
  theme: materialTheme(OwThemes.grafito),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('es'),
  home: Scaffold(body: Builder(builder: builder)),
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  /// ROW-4: only a server that says that it has none is told to get it.
  testWidgets('the tmux pill says what is known of it', (tester) async {
    for (final (state, text, tip) in [
      (PersistenceKind.new_, 'tmux', es.tmuxTip),
      (PersistenceKind.resumed, 'tmux', es.tmuxTip),
      (PersistenceKind.noTmux, es.tmuxMissing, es.tmuxMissingTip),
      (PersistenceKind.unknown, es.tmuxMissing, es.tmuxUnknownTip),
    ]) {
      await tester.pumpWidget(
        _app(
          (context) =>
              tmuxPill(context, PersistentView(session: 'ow-1', state: state)),
        ),
      );
      expect(find.text(text), findsOneWidget, reason: '$state');
      expect(find.byTooltip(tip), findsOneWidget, reason: '$state');
    }
  });

  testWidgets('it tells when the agent goes with it, or it is shared', (
    tester,
  ) async {
    late BuildContext root;
    await tester.pumpWidget(
      _app((context) {
        root = context;
        return const SizedBox();
      }),
    );
    for (final forwards in [true, false]) {
      final live = _Live(agentForward: forwards, shared: !forwards);
      unawaited(showConnectionInfo(root, live));
      await tester.pumpAndSettle();
      expect(find.text(es.fingerprint), findsOneWidget);
      expect(
        find.text(es.agentForwardInfo),
        forwards ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(es.sharedConnectionInfo),
        forwards ? findsNothing : findsOneWidget,
      );
      await tester.tap(find.text(es.close));
      await tester.pumpAndSettle();
    }
  });
}
