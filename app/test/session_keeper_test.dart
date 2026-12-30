// What the system hears of what is going on (`openward/sessions`): Android
// keeps it alive with a service, iOS asks for time. In every layout, and
// through a turn of the phone. It counts work, not tabs (MV-106), and Back
// does not end it (MV-107).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/connection.dart' show Phase;
import 'package:openward/core/platform.dart';
import 'package:openward/sftp/transfers.dart';
import 'package:openward/src/rust/api/security.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/sftp.dart';
import 'package:openward/src/rust/api/tunnels.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/tunnels/tunnels.dart';

import 'fakes.dart';
import 'phone.dart';

void main() {
  setUpAll(initPhone);

  late List<Object?> told;
  late String text;
  late int sentBehind;
  late PhoneCore core;
  late ProviderContainer ref;

  setUp(() {
    told = [];
    text = '';
    sentBehind = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('openward/sessions'), (
          call,
        ) async {
          if (call.method == 'background') {
            sentBehind++;
          } else {
            expectSync(call.method, 'count');
            final args = call.arguments as Map;
            told.add(args['count']);
            text = args['text'] as String;
          }
          return null;
        });
    ref = phoneContainer(core = PhoneCore());
  });

  tearDown(() {
    Device.debugMobile = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('openward/sessions'),
          null,
        );
  });

  /// A session more, with the start page in front of it.
  void open() {
    ref.read(tabsProvider.notifier)
      ..openHost(phoneHost('h1', 'web-1'))
      ..showStart();
  }

  void close() {
    ref.read(tabsProvider.notifier)
      ..close(0)
      ..showStart();
  }

  for (final (name, size) in [
    ('a phone', portrait),
    ('a phone on its side', landscape),
    ('a tablet', tablet),
  ]) {
    testWidgets('$name tells how many sessions are open', (tester) async {
      Device.debugMobile = true;
      await startPhone(tester, ref, size: size);
      // The first count too, and also none: a service left by a process
      // that is gone stops here.
      expect(told, [0]);
      open();
      await tester.pump();
      open();
      await tester.pump();
      expect(told, [0, 1, 2]);
      close();
      await tester.pump();
      expect(told, [0, 1, 2, 1]);
      await endPhone(tester);
    });
  }

  testWidgets('sessions closed on its side are told, and a turn tells none '
      'again', (tester) async {
    Device.debugMobile = true;
    await startPhone(tester, ref);
    open();
    await tester.pump();
    expect(told, [0, 1]);
    await turnPhone(tester, landscape);
    expect(told, [0, 1]);
    close();
    await tester.pump();
    expect(told, [0, 1, 0]);
    await turnPhone(tester, portrait);
    expect(told, [0, 1, 0]);
    await endPhone(tester);
  });

  testWidgets('a computer tells nobody', (tester) async {
    Device.debugMobile = false;
    await startPhone(tester, ref, size: tablet);
    open();
    await tester.pump();
    expect(told, isEmpty);
    await endPhone(tester);
  });

  group('it counts what goes on, not tabs', () {
    TransferView job(TransferState state) => TransferView(
      id: BigInt.one,
      direction: TransferDirection.upload,
      name: 'copia.tar.gz',
      source: '/data/copia.tar.gz',
      sources: 1,
      destDir: '/srv',
      host: 'web-1',
      isDir: false,
      files: 1,
      filesDone: 0,
      skipped: 0,
      uncopied: 0,
      uncopiedWhy: const [],
      incomplete: const [],
      notes: const [],
      total: 100,
      done: 10,
      rate: 1,
      state: state,
    );

    testWidgets('a session that ends leaves nothing to keep', (tester) async {
      await startPhone(tester, ref);
      open();
      await tester.pump();
      expect(told, [0, 1]);
      final c = ref.read(tabsProvider).sessions.single;
      core.lastEvents.add(
        event(SessionEventKind.closed, closed: const ClosedView(exitCode: 1)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(c.phase, Phase.closed);
      expect(ref.read(tabsProvider).tabs, hasLength(1), reason: 'still open');
      expect(told, [0, 1, 0]);
      await endPhone(tester);
    });

    testWidgets('a copy with no session, until it is done', (tester) async {
      await startPhone(tester, ref);
      core.transferList = [job(TransferState.running)];
      ref.read(transferQueueProvider).poke();
      await tester.pump();
      expect(told, [0, 1]);
      expect(text, '1 transferencia en curso');
      core.transferList = [job(TransferState.done)];
      await tester.pump(const Duration(milliseconds: 300));
      expect(told, [0, 1, 0]);
      await endPhone(tester);
    });

    testWidgets('a copy goes on with the vault locked', (tester) async {
      await startPhone(tester, ref);
      core.transferList = [job(TransferState.running)];
      ref.read(transferQueueProvider).poke();
      await tester.pump();
      // Locked, the core tells nothing of the queue.
      final jobs = core.transferList;
      await core.lockVault();
      core.transferList = [];
      await tester.pump(const Duration(milliseconds: 300));
      expect(told, [0, 1]);
      // Opened again, the truth: asked for, as the queue had stopped.
      core
        ..transferList = [jobs.single]
        ..security = _unlocked(core.security);
      core.securityEvents.add(core.security);
      await tester.pump(const Duration(milliseconds: 50));
      expect(told, [0, 1]);
      core.transferList = [job(TransferState.done)];
      await tester.pump(const Duration(milliseconds: 300));
      expect(told, [0, 1, 0]);
      await endPhone(tester);
    });

    testWidgets('an open tunnel', (tester) async {
      core.tunnelList = [_tunnel(TunnelStateKind.open)];
      await startPhone(tester, ref);
      expect(told, [1]);
      expect(text, '1 túnel abierto');
      // Cut, it needs the app awake to come back; not to wait for its host.
      core.tunnelList = [_tunnel(TunnelStateKind.reconnecting)];
      ref.read(tunnelBoardProvider).refresh();
      await tester.pump();
      expect(told, [1]);
      core.tunnelList = [_tunnel(TunnelStateKind.waiting)];
      ref.read(tunnelBoardProvider).refresh();
      await tester.pump();
      expect(told, [1, 0]);
      await endPhone(tester);
    });
  });

  group('Back on the window', () {
    late int popped;
    setUp(() {
      popped = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemNavigator.pop') popped++;
            return null;
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    testWidgets('with a session, the app goes behind and it stays', (
      tester,
    ) async {
      await startPhone(tester, ref);
      open();
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(sentBehind, 1);
      expect(popped, 0);
      expect(ref.read(tabsProvider).tabs, hasLength(1));
      await endPhone(tester);
    });

    testWidgets('it closes the drawer first', (tester) async {
      await startPhone(tester, ref);
      open();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('mobile.menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile.drawer')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile.drawer')), findsNothing);
      expect(sentBehind, 0);
      await endPhone(tester);
    });

    testWidgets('with nothing going on, the app closes as any other', (
      tester,
    ) async {
      await startPhone(tester, ref);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(sentBehind, 0);
      expect(popped, 1);
      await endPhone(tester);
    });
  });
}

SecurityView _unlocked(SecurityView v) => SecurityView(
  onboardingRequired: false,
  phase: VaultPhase.unlocked,
  autoLockSeconds: v.autoLockSeconds,
  nativeEnabled: v.nativeEnabled,
  recoveryAvailable: v.recoveryAvailable,
);

TunnelView _tunnel(TunnelStateKind state) => TunnelView(
  id: '1',
  rev: BigInt.one,
  spec: const TunnelSpec(
    label: 'Postgres',
    hostId: 'h',
    kind: TunnelKind.local,
    listenPort: 5433,
    listenAddress: '127.0.0.1',
    destHost: '10.0.4.21',
    destPort: 5432,
    autostart: false,
  ),
  scope: TunnelScope.loopback,
  hostLabel: 'db-primary',
  imported: false,
  state: state,
  port: 5433,
  connections: 0,
  outOfFiles: false,
  onConnect: false,
);
