// What screen readers are told without the focus moving.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/l10n/app_localizations.dart';
import 'package:openward/src/rust/api/logs.dart' show LogStop;
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/tabs/messages.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/tunnels/tunnels.dart';
import 'package:openward/ui/announcer.dart';

import 'fakes.dart';
import 'phone.dart';
import 'sftp_fakes.dart' show sftpCut;
import 'tunnels_test.dart' show tunnel;

final _password = PromptView(
  id: BigInt.one,
  kind: PromptKind.password,
  label: 'web-1',
  host: '10.0.0.1',
  port: 22,
  user: 'deploy',
  algorithm: '',
  fingerprint: '',
  key: '',
  name: '',
  instructions: '',
  questions: const [],
  retry: false,
  knownTypes: const [],
  inDoubt: null,
);

void main() {
  setUpAll(initPhone);

  final es = lookupAppLocalizations(const Locale('es'));

  late PhoneCore core;
  late ProviderContainer ref;
  setUp(() {
    core = PhoneCore()..hostList = [phoneHost('h', 'web-1')];
    ref = phoneContainer(core);
  });

  Future<void> show(WidgetTester tester) =>
      startPhone(tester, ref, home: const Announcer(child: SizedBox()));

  /// Since the last time.
  List<String> said(WidgetTester tester) => [
    for (final a in tester.takeAnnouncements()) a.message,
  ];

  testWidgets('a key to touch, each time that it waits for it', (tester) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    Future<void> stage(StageKind kind) async {
      core.lastEvents.add(
        event(
          SessionEventKind.stage,
          stage: StageView(hop: 0, hops: 1, label: 'llave', stage: kind),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    said(tester);
    await stage(StageKind.connecting);
    await stage(StageKind.authenticating);
    expect(said(tester), isEmpty);
    await stage(StageKind.touchKey);
    expect(said(tester), [es.stageTouchKey('llave')]);
    await stage(StageKind.touchKey);
    expect(said(tester), isEmpty);
    // The next try.
    await stage(StageKind.connecting);
    await stage(StageKind.touchKey);
    expect(said(tester), [es.stageTouchKey('llave')]);
    await endPhone(tester);
  });

  testWidgets('what several sessions wait for, once', (tester) async {
    final tabs = ref.read(tabsProvider.notifier);
    tabs.openHost(core.hostList.first);
    tabs.openHost(core.hostList.first);
    await show(tester);
    Future<void> each(SessionEvent e) async {
      for (final events in core.events.values.toList()) {
        events.add(e);
        await tester.pump();
        await tester.pump();
      }
    }

    final sessions = ref.read(tabsProvider).sessions.toList();
    expect(sessions, hasLength(2));
    await each(event(SessionEventKind.together, together: 2));
    said(tester);
    await each(event(SessionEventKind.prompt, prompt: _password));
    expect(said(tester), [
      es.announcePromptTogether(sessions.first.displayTitle, 2),
    ]);
    // At once, one for each hop.
    for (final (hop, label) in ['llave', 'otra'].indexed) {
      for (final stage in [StageKind.connecting, StageKind.touchKey]) {
        final view = StageView(hop: hop, hops: 2, label: label, stage: stage);
        await each(event(SessionEventKind.stage, stage: view));
      }
    }
    expect(said(tester), [es.stageTouchKey('llave'), es.stageTouchKey('otra')]);
    await endPhone(tester);
  });

  testWidgets('what a server says before it lets anyone in', (tester) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    final name = ref.read(tabsProvider).sessions.single.displayTitle;
    Future<void> send(SessionEvent e) async {
      core.lastEvents.add(e);
      await tester.pump();
      await tester.pump();
    }

    final closed = event(
      SessionEventKind.banner,
      banner: const BannerView(
        label: 'web-1',
        text: 'Closed until Monday.\n\nAsk at support.example.',
      ),
    );
    final aloud = [
      es.serverSays('web-1'),
      'Closed until Monday.',
      'Ask at support.example.',
    ].join('\n');
    said(tester);
    await send(closed);
    expect(said(tester), [aloud]);
    await send(closed);
    expect(said(tester), isEmpty);
    // All of it is on the card.
    await send(longBanner);
    expect(said(tester).single.split('\n'), hasLength(7));

    // Coming back by itself, only if that fails.
    await send(event(SessionEventKind.connected));
    await send(sftpCut);
    said(tester);
    await send(closed);
    expect(said(tester), isEmpty);
    final failure = sftpCut.reconnecting!.reason;
    await send(
      event(SessionEventKind.closed, closed: ClosedView(failure: failure)),
    );
    expect(said(tester), [
      es.announceFailed(name, failureText(es, failure)),
      aloud,
    ]);
    await endPhone(tester);
  });

  testWidgets('a log that stops on its own, once', (tester) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    final name = ref.read(tabsProvider).sessions.single.displayTitle;
    Future<void> state({LogStop? stopped, bool omitted = false}) async {
      (core.sessions.last as PhoneSession).log = LogStateView(
        id: 'log',
        recording: true,
        paused: false,
        stopped: stopped,
        omitted: omitted,
      );
      core.lastEvents.add(event(SessionEventKind.log));
      await tester.pump();
      await tester.pump();
    }

    said(tester);
    await state();
    await state(omitted: true);
    expect(said(tester), isEmpty);
    await state(stopped: LogStop.full);
    expect(said(tester), [es.announceLogStopped(name, es.logStopFull)]);
    await state(stopped: LogStop.full);
    expect(said(tester), isEmpty);
    await endPhone(tester);
  });

  testWidgets('a cut tunnel, and that it waits for the person', (tester) async {
    core.tunnelList = [tunnel(TunnelKind.local, state: TunnelStateKind.open)];
    await show(tester);
    Future<void> turns(TunnelStateKind state) async {
      core.tunnelList = [tunnel(TunnelKind.local, state: state)];
      ref.read(tunnelBoardProvider).refresh();
      await tester.pump();
    }

    said(tester);
    await turns(TunnelStateKind.reconnecting);
    expect(said(tester), [es.announceTunnelLost('Postgres')]);
    await turns(TunnelStateKind.waiting);
    expect(said(tester), [es.announceTunnelWaiting('Postgres', 'db-primary')]);
    await turns(TunnelStateKind.reconnecting);
    expect(said(tester), isEmpty);
    await endPhone(tester);
  });
}
