// What screen readers are told without the focus moving.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/sftp/dialogs.dart' show fileErrorText;
import 'package:vaelik/src/rust/api/logs.dart' show LogStop;
import 'package:vaelik/sftp/transfers.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/messages.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart' show Phase;
import 'package:vaelik/tunnels/tunnels.dart';
import 'package:vaelik/ui/announcer.dart';

import 'fakes.dart';
import 'phone.dart';
import 'sftp_fakes.dart'
    show LocalSideApi, SftpVaelik, openSftpTab, sftpConnected, sftpCut;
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

TransferView _copy(
  int id,
  TransferState state, {
  int uncopied = 0,
  TransferWait? waits,
}) => TransferView(
  id: BigInt.from(id),
  direction: TransferDirection.download,
  name: 'copia-$id.tar',
  source: '/srv/copia-$id.tar',
  sources: 1,
  destDir: '/home/me',
  host: 'web-1',
  isDir: false,
  files: 1,
  filesDone: 0,
  skipped: 0,
  uncopied: uncopied,
  uncopiedWhy: const [],
  incomplete: const [],
  notes: const [],
  total: 100,
  done: 10,
  rate: 1,
  state: state,
  waits: waits,
  error: state == TransferState.failed
      ? const FileError(
          kind: FileErrorKind.denied,
          path: '/srv',
          message: 'permission denied',
        )
      : null,
);

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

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

  testWidgets('a server that stops answering, once, and when it is back', (
    tester,
  ) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    final name = ref.read(tabsProvider).sessions.single.displayTitle;
    Future<void> send(SessionEvent e) async {
      core.lastEvents.add(e);
      await tester.pump();
      await tester.pump();
    }

    SessionEvent health({required bool stalled, int silent = 0}) => event(
      SessionEventKind.health,
      health: HealthView(stalled: stalled, silentMs: BigInt.from(silent)),
    );
    await send(sftpConnected);
    said(tester);
    await send(health(stalled: true, silent: 5000));
    expect(said(tester), [es.notResponding(name)]);
    for (var i = 6; i < 9; i++) {
      await send(health(stalled: true, silent: i * 1000));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(said(tester), isEmpty);
    await send(health(stalled: false));
    expect(said(tester), [es.announceAnswering(name)]);

    // Lost, only that is told.
    await send(health(stalled: true, silent: 5000));
    said(tester);
    await send(sftpCut);
    expect(said(tester), [es.announceReconnecting(name)]);
    ref.read(tabsProvider.notifier).close(0);
    await endPhone(tester);
  });

  testWidgets('a key that changed, without spelling its fingerprint', (
    tester,
  ) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    final name = ref.read(tabsProvider).sessions.single.displayTitle;
    said(tester);
    core.lastEvents.add(keyChanged());
    await tester.pump();
    await tester.pump();
    final aloud = said(tester).single;
    expect(aloud, contains(name));
    expect(aloud, contains(es.keyChangedTitle('web-1')));
    expect(aloud, isNot(contains('SHA256')));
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

  testWidgets('a file browser that connects, stops answering and is cut', (
    tester,
  ) async {
    final core = SftpVaelik();
    ref = phoneContainer(core);
    openSftpTab(ref);
    await show(tester);
    final name = es.sftpTabTitle('web-1');
    Future<void> send(SessionEvent e) async {
      core.sftpEvents.add(e);
      await tester.pump();
      await tester.pump();
    }

    said(tester);
    await send(sftpConnected);
    expect(said(tester), [es.announceConnected(name)]);
    await send(
      event(
        SessionEventKind.health,
        health: HealthView(stalled: true, silentMs: BigInt.from(5000)),
      ),
    );
    expect(said(tester), [es.notResponding(name)]);
    await send(sftpCut);
    expect(said(tester), [es.announceReconnecting(name)]);
    ref.read(tabsProvider.notifier).close(0);
    await endPhone(tester);
  });

  testWidgets('one cut that then finds the vault locked, once', (tester) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    final name = ref.read(tabsProvider).sessions.single.displayTitle;
    Future<void> send(SessionEvent e) async {
      core.lastEvents.add(e);
      await tester.pump();
      await tester.pump();
    }

    await send(sftpConnected);
    await send(sftpCut);
    said(tester);
    final waits = event(
      SessionEventKind.reconnecting,
      reconnecting: ReconnectingView(
        attempt: 0,
        delayMs: BigInt.zero,
        reason: sftpCut.reconnecting!.reason,
        awaitingUnlock: true,
      ),
    );
    await send(waits);
    expect(said(tester), [es.announceAwaitingUnlock(name)]);
    await send(waits);
    expect(said(tester), isEmpty);
    ref.read(tabsProvider.notifier).close(0);
    await endPhone(tester);
  });

  group('the copies', () {
    Future<void> are(WidgetTester tester, List<TransferView> jobs) async {
      core.transferList = jobs;
      ref.read(transferQueueProvider).poke();
      await tester.pump();
    }

    String failed(int id) => es.announceTransferFailed(
      'copia-$id.tar',
      fileErrorText(es, _copy(id, TransferState.failed).error!),
    );

    testWidgets('once, when none is left on its way', (tester) async {
      await show(tester);
      said(tester);
      await are(tester, [
        _copy(1, TransferState.running),
        _copy(2, TransferState.queued),
      ]);
      await are(tester, [
        _copy(1, TransferState.done),
        _copy(2, TransferState.running),
      ]);
      expect(said(tester), isEmpty);
      await are(tester, [
        _copy(1, TransferState.done),
        _copy(2, TransferState.done, uncopied: 3),
      ]);
      expect(said(tester), [
        '${es.announceTransfersDone(0)} · ${es.queueUncopied(3)}',
      ]);
      // One so small that it was over before it was heard of.
      await are(tester, [...core.transferList, _copy(3, TransferState.done)]);
      expect(said(tester), [es.announceTransfersDone(0)]);
      await endPhone(tester);
    });

    testWidgets('one that fails, at once, and then how many', (tester) async {
      await show(tester);
      said(tester);
      await are(tester, [
        _copy(1, TransferState.running),
        _copy(2, TransferState.running),
      ]);
      await are(tester, [
        _copy(1, TransferState.failed),
        _copy(2, TransferState.running),
      ]);
      expect(said(tester), [failed(1)]);
      await are(tester, [
        _copy(1, TransferState.failed),
        _copy(2, TransferState.done),
      ]);
      expect(said(tester), [es.announceTransfersDone(1)]);
      // Tried again on its own, its reason is enough.
      await are(tester, [
        _copy(1, TransferState.running),
        _copy(2, TransferState.done),
      ]);
      await are(tester, [
        _copy(1, TransferState.failed),
        _copy(2, TransferState.done),
      ]);
      expect(said(tester), [failed(1)]);
      await endPhone(tester);
    });

    testWidgets('nothing of one that whoever waits for it tells', (
      tester,
    ) async {
      final queue = ref.read(transferQueueProvider);
      await show(tester);
      said(tester);
      for (final end in [TransferState.done, TransferState.failed]) {
        queue.toldApart.add(BigInt.one);
        await are(tester, [_copy(1, TransferState.running)]);
        await are(tester, [_copy(1, end)]);
        queue.toldApart.remove(BigInt.one);
        // The next time that the queue is heard of.
        await are(tester, [_copy(1, end), _copy(2, TransferState.paused)]);
        expect(said(tester), isEmpty, reason: '$end');
      }
      // Tried again from the queue, nobody else waits for it.
      await are(tester, [_copy(1, TransferState.running)]);
      await are(tester, [_copy(1, TransferState.failed)]);
      expect(said(tester), [failed(1)]);
      await endPhone(tester);
    });

    testWidgets('nothing of those paused, cancelled, cut off for a while or '
        'over from before', (tester) async {
      core.transferList = [_copy(1, TransferState.done)];
      ref.read(transferQueueProvider).poke();
      await show(tester);
      said(tester);
      for (final state in [TransferState.paused, TransferState.cancelled]) {
        await are(tester, [
          _copy(1, TransferState.done),
          _copy(2, TransferState.running),
        ]);
        await are(tester, [_copy(1, TransferState.done), _copy(2, state)]);
      }
      await are(tester, [
        _copy(3, TransferState.failed, waits: TransferWait.connection),
      ]);
      expect(said(tester), isEmpty);
      await are(tester, [_copy(3, TransferState.done)]);
      expect(said(tester), [es.announceTransfersDone(0)]);
      await endPhone(tester);
    });
  });

  testWidgets('nothing with the vault locked: it would name what that hides', (
    tester,
  ) async {
    ref.read(tabsProvider.notifier).openHost(core.hostList.first);
    await show(tester);
    core.lastEvents.add(sftpConnected);
    await tester.pump();
    await tester.pump();
    expect(said(tester), isNotEmpty);
    await core.lockVault();
    await tester.pump();
    core.lastEvents.add(sftpCut);
    await tester.pump();
    await tester.pump();
    expect(ref.read(tabsProvider).sessions.single.phase, Phase.reconnecting);
    expect(said(tester), isEmpty);
    ref.read(tabsProvider.notifier).close(0);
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
