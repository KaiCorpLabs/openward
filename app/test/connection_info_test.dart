// What a live connection says of itself: also that its server can use the
// user's keys (UI-108), that the host's sessions share it (CX-108), who it is
// connected as and how fast it answers now (DS-148).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/l10n/formats.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/vault.dart' show ProtocolKind;
import 'package:vaelik/tabs/connection_motion.dart';
import 'package:vaelik/tabs/connection_panels.dart';
import 'package:vaelik/tabs/status_bar.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/ui/themes.dart';

import 'phone.dart';
import 'sftp_fakes.dart' show sftpConnected;

/// Connected, and nothing else.
class _Live extends Fake with ChangeNotifier implements ConnectionController {
  _Live({
    bool agentForward = false,
    bool shared = false,
    bool mosh = false,
    ProtocolKind protocol = ProtocolKind.ssh,
    String? user = 'deploy',
    String host = 'web-1.example.com',
    int port = 22,
    double connectMs = 42,
  }) : connected = ConnectedView(
         user: user,
         protocol: protocol,
         mosh: mosh,
         agentForward: agentForward,
         host: host,
         port: port,
         kex: 'mlkem768x25519-sha256',
         postQuantum: true,
         cipher: 'chacha20-poly1305',
         hostKeyAlgorithm: 'ssh-ed25519',
         fingerprint: 'SHA256:abc',
         trust: TrustKind.known,
         ca: '',
         hops: 1,
         connectMs: connectMs,
         shared: shared,
       );

  @override
  Phase phase = Phase.connected;
  @override
  DateTime? stalledSince;
  @override
  int? rttMs;

  /// A check answered.
  void answers(int ms) {
    rttMs = ms;
    stalledSince = null;
    notifyListeners();
  }

  /// None did in time, or the connection is another thing by now.
  void turns({DateTime? stalled, Phase to = Phase.connected}) {
    stalledSince = stalled;
    phase = to;
    notifyListeners();
  }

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
  setUpAll(initPhone);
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
              tmuxPill(context, PersistentView(session: 'vk-1', state: state)),
        ),
      );
      expect(find.text(text), findsOneWidget, reason: '$state');
      expect(find.byTooltip(tip), findsOneWidget, reason: '$state');
    }
  });

  testWidgets('the post-quantum pill says what that is', (tester) async {
    final core = PhoneCore();
    final ref = phoneContainer(core);
    final c = TerminalController(
      app: core,
      label: 'web-1',
      target: const QuickTarget(address: '10.0.0.1'),
    )..start();
    Device.debugMobile = false;
    await startPhone(
      tester,
      ref,
      size: const Size(1200, 800),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => StatusBar(controller: c),
        ),
      ),
    );
    core.lastEvents.add(sftpConnected);
    await tester.pump();
    await tester.pump();
    expect(
      find.descendant(
        of: find.byTooltip(es.postQuantumTip),
        matching: find.text(es.postQuantum),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('the line of a comeback has the hour as the system writes it', (
    tester,
  ) async {
    await GlobalMaterialLocalizations.delegate.load(const Locale('en'));
    final platform = tester.platformDispatcher
      ..localesTestValue = const [Locale('en', 'US')];
    debugFormatsPlatform = platform;
    addTearDown(() {
      debugFormatsPlatform = null;
      platform
        ..clearLocalesTestValue()
        ..clearAlwaysUse24HourTestValue();
    });
    final en = lookupAppLocalizations(const Locale('en'));
    for (final (hours24, hour) in [(false, '6:40'), (true, '18:40')]) {
      platform.alwaysUse24HourFormatTestValue = hours24;
      final said = comebackWords(
        en,
        DateTime(2026, 5, 7, 18, 40),
        const Duration(seconds: 5),
      );
      expect(said, contains(' $hour'));
      expect(said.contains('PM'), !hours24);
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

  group('DS-148: the details of a connection', () {
    Future<void> show(WidgetTester tester, _Live live) async {
      late BuildContext root;
      await tester.pumpWidget(
        _app((context) {
          root = context;
          return const SizedBox();
        }),
      );
      unawaited(showConnectionInfo(root, live));
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.tap(find.text(es.close));
      await tester.pumpAndSettle();
    }

    testWidgets('say what they are, whose and as whom', (tester) async {
      for (final (live, where) in [
        (_Live(), 'deploy@web-1.example.com'),
        (_Live(port: 2222), 'deploy@web-1.example.com:2222'),
        (_Live(host: '2001:db8::1'), 'deploy@[2001:db8::1]'),
        (_Live(host: '2001:db8::1', port: 2222), 'deploy@[2001:db8::1]:2222'),
        (
          _Live(protocol: ProtocolKind.telnet, user: null, port: 23),
          'web-1.example.com',
        ),
        (
          _Live(protocol: ProtocolKind.telnet, user: null, port: 2323),
          'web-1.example.com:2323',
        ),
      ]) {
        await show(tester, live);
        expect(find.text(es.connectionDetails), findsOneWidget);
        expect(find.text('web-1'), findsOneWidget, reason: 'the saved name');
        expect(find.text(where), findsOneWidget, reason: where);
        await close(tester);
      }
    });

    // A phone has no pointer to rest on the pill.
    testWidgets('say what post-quantum is', (tester) async {
      await show(tester, _Live());
      expect(find.text(es.postQuantumTip), findsOneWidget);
      await close(tester);
    });

    testWidgets('how fast it answers, as it goes', (tester) async {
      final live = _Live();
      await show(tester, live);
      expect(find.text(es.latency), findsNothing, reason: 'not known yet');
      live.answers(12);
      await tester.pump();
      expect(find.text(es.latency), findsOneWidget);
      expect(find.text(es.milliseconds(12)), findsOneWidget);
      live.answers(80);
      await tester.pump();
      expect(find.text(es.milliseconds(80)), findsOneWidget);
      expect(find.text(es.milliseconds(12)), findsNothing);
      // What it took before is not what it takes now.
      live.turns(stalled: DateTime.now());
      await tester.pump();
      expect(find.text(es.statusNotAnswering), findsOneWidget);
      expect(find.text(es.milliseconds(80)), findsNothing);
      live.turns(to: Phase.reconnecting);
      await tester.pump();
      expect(find.text(es.latency), findsNothing);
      // Its tab closed, under the dialog.
      live.dispose();
      await close(tester);
      expect(tester.takeException(), isNull);

      // Nobody asks Mosh's: what is known is of before.
      await show(tester, _Live(mosh: true)..rttMs = 12);
      expect(find.text(es.latency), findsNothing);
      await close(tester);
    });

    testWidgets('how long it took, only if it is this one', (tester) async {
      await show(tester, _Live());
      expect(find.text(es.tookToConnect), findsOneWidget);
      expect(find.text(es.milliseconds(42)), findsOneWidget);
      await close(tester);
      await show(tester, _Live(connectMs: 72400));
      expect(find.text(es.durationMinSec(1, 12)), findsOneWidget);
      await close(tester);
      await show(tester, _Live(shared: true));
      expect(find.text(es.tookToConnect), findsNothing);
      await close(tester);
    });

    testWidgets('fit a phone on its side', (tester) async {
      tester.view.physicalSize = const Size(640, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, _Live(agentForward: true)..rttMs = 12);
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  });
}
