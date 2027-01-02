// What quitting the app, and closing a tab, does with what is open.
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/history/history.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/local_data.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'fakes.dart';
import 'measure.dart';
import 'phone.dart';
import 'sftp_fakes.dart';

/// Keeps which documents are written.
class _Counts extends FakeVaelik {
  final writes = <LocalDocument>[];
  @override
  void writeLocalDocument({required LocalDocument kind, required String json}) {
    writes.add(kind);
    super.writeLocalDocument(kind: kind, json: json);
  }
}

/// Keeps what the native window is told.
List<String> _told(WidgetTester tester) {
  final told = <String>[];
  const channel = MethodChannel('vaelik/security');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    told.add(call.method);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return told;
}

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  // Its client ends as the app quits, by a signal: a tab that closes for it
  // would end the session, and what runs there with it.
  for (final onExit in OnExit.values) {
    testWidgets(
      'quitting leaves a persistent local session, with the tabs '
      'closing $onExit',
      skip: !Device.persistentLocal,
      (tester) async {
        final core = FakeVaelik();
        final container = fakeContainer(core);
        container
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(persistentLocal: true, onExit: onExit));
        final tabs = container.read(tabsProvider.notifier)..openLocal();
        expect(core.calls.last, 'persistent local');
        core.lastEvents.add(event(SessionEventKind.started));
        await tester.pump();

        await tabs.leaveApp();
        expect(core.sessions.last.detached, isTrue);
        core.lastEvents.add(
          event(
            SessionEventKind.closed,
            closed: const ClosedView(signal: 'HUP'),
          ),
        );
        await tester.pump();
        tester.binding.scheduleFrame();
        await tester.pump();
        await tester.pump();
        expect(core.sessions.last.endedLocal, isFalse);
      },
    );
  }

  group('UI-164: quitting', () {
    late FakeVaelik core;
    late ProviderContainer ref;
    late TabsNotifier tabs;
    setUp(() {
      core = FakeVaelik()..hostList = [phoneHost('h', 'web-1')];
      ref = fakeContainer(core);
      tabs = ref.read(tabsProvider.notifier);
    });

    Future<void> send(FakeSession to, SessionEvent e) async {
      core.events[to]!.add(e);
      await pumpEventQueue();
    }

    test('ends what is recorded, and closes nothing', () async {
      tabs.openLocal();
      tabs.openHost(core.hostList.single);
      final [local, remote] = core.sessions;
      await send(local, event(SessionEventKind.started));
      await send(remote, sftpConnected);
      expect(
        ref.read(recentProvider).connections.single.ended,
        isNull,
        reason: 'it is open',
      );

      await tabs.leaveApp();
      for (final s in [local, remote]) {
        expect(s.detached, isTrue);
        expect(s.closed, isFalse, reason: 'it would end what goes on there');
        expect(s.endedLocal, isFalse);
      }
      final ended = ref.read(recentProvider).connections.single.ended;
      expect(ended, isNotNull);

      // What it still says while the app goes changes nothing.
      await send(
        remote,
        event(
          SessionEventKind.health,
          health: HealthView(stalled: false, silentMs: BigInt.zero, rttMs: 9),
        ),
      );
      expect(ref.read(recentProvider).connections.single.ended, ended);
    });

    test('is done once, however many times it is asked', () async {
      tabs.openLocal();
      final stuck = core.sessions.single..leaving = Completer();
      final first = tabs.leaveApp();
      expect(tabs.leaveApp(), same(first));
      expect(stuck.detached, isTrue);
      stuck.leaving!.complete();
      await first;
    });

    test('writes the recent connections once', () async {
      final core = _Counts()
        ..hostList = [phoneHost('h', 'web-1'), phoneHost('i', 'db-1')];
      final ref = fakeContainer(core);
      final tabs = ref.read(tabsProvider.notifier);
      core.hostList.forEach(tabs.openHost);
      for (final s in core.sessions) {
        core.events[s]!.add(sftpConnected);
      }
      await pumpEventQueue();
      core.writes.clear();
      await tabs.leaveApp();
      expect(core.writes, [LocalDocument.recent]);
      expect(ref.read(recentProvider).connections.map((e) => e.ended), [
        isNotNull,
        isNotNull,
      ]);
    });

    // RG-113: closing does not wait for the recording, and quitting does.
    testWidgets('waits for the recording of a tab just closed', (tester) async {
      tabs.openLocal();
      final closed = core.sessions.single;
      final writing = core.settling = Completer();
      tabs.close(0);
      expect(core.counts['settleLogs'], isNull);
      var gone = false;
      unawaited(tabs.leaveApp().then((_) => gone = true));
      // Before the frame that takes its pane: it may not come.
      expect(closed.closed || closed.endedLocal, isTrue);
      tester.binding.scheduleFrame();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.counts['settleLogs'], 1);
      expect(gone, isFalse);
      writing.complete();
      await tester.pump();
      expect(gone, isTrue);
    });

    testWidgets('does not wait for a disk that does not answer', (
      tester,
    ) async {
      tabs.openLocal();
      tabs.openLocal();
      core.sessions.first.leaving = Completer();
      var gone = false;
      unawaited(tabs.leaveApp().then((_) => gone = true));
      expect(core.sessions.last.detached, isTrue, reason: 'at the same time');
      await tester.pump(TabsNotifier.leavingLimit ~/ 2);
      expect(gone, isFalse);
      await tester.pump(TabsNotifier.leavingLimit ~/ 2);
      expect(gone, isTrue);
    });

    testWidgets('DT-114: waits for what was saved to be on disk, and not for '
        'ever', (tester) async {
      core.disk = Completer();
      var gone = false;
      unawaited(tabs.leaveApp().then((_) => gone = true));
      await tester.pump(TabsNotifier.leavingLimit ~/ 2);
      expect(gone, isFalse);
      expect(core.counts['flushLocalDocument'], LocalDocument.values.length);
      await tester.pump(TabsNotifier.leavingLimit ~/ 2);
      measured(
        'DT-114',
        'seconds until the app quits with a disk that does not answer',
        TabsNotifier.leavingLimit.inSeconds,
      );
      expect(gone, isTrue);
    });

    testWidgets('DT-114: quits as soon as what was saved is on disk, or cannot '
        'be', (tester) async {
      final disk = core.disk = Completer();
      core.diskFailure = StateError('full');
      var gone = false;
      unawaited(tabs.leaveApp().then((_) => gone = true));
      await tester.pump();
      expect(gone, isFalse);
      disk.complete();
      await tester.pump();
      expect(gone, isTrue);
    });

    testWidgets('a command that was just run is in the history', (
      tester,
    ) async {
      final core = PhoneCore()..hostList = [phoneHost('h', 'web-1')];
      final ref = phoneContainer(core);
      Device.debugMobile = false;
      await startPhone(tester, ref, size: const Size(1200, 800));
      ref.read(tabsProvider.notifier).openHost(core.hostList.single);
      final session = ref.read(tabsProvider).sessions.single;
      ref.read(historyProvider.notifier).add('make deploy', session);
      String? kept() => core.readLocalDocument(kind: LocalDocument.history);
      expect(kept(), isNull, reason: 'it waits for more of them');
      final answer = tester.binding.handleRequestAppExit();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(await answer, AppExitResponse.exit);
      expect(kept(), contains('make deploy'));
      expect(core.sessions.single.detached, isTrue);
      await endPhone(tester);
    });

    testWidgets('asked again meanwhile, it does not ask', (tester) async {
      final told = _told(tester);
      final core = PhoneCore()..hostList = [phoneHost('h', 'web-1')];
      final ref = phoneContainer(core);
      Device.debugMobile = false;
      await startPhone(tester, ref, size: const Size(1200, 800));
      ref.read(tabsProvider.notifier).openHost(core.hostList.single);
      core.lastEvents.add(sftpConnected);
      await tester.pump(const Duration(milliseconds: 100));
      final slow = core.sessions.single.leaving = Completer();
      final es = lookupAppLocalizations(const Locale('es'));
      final first = tester.binding.handleRequestAppExit();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(told, isNot(contains('leaving')), reason: 'not answered yet');
      await tester.tap(find.widgetWithText(FilledButton, es.quit));
      await tester.pump(const Duration(milliseconds: 300));
      expect(told, contains('leaving'), reason: 'before it is done');
      final second = tester.binding.handleRequestAppExit();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(es.quitTitle), findsNothing);
      slow.complete();
      await tester.pump();
      expect(await first, AppExitResponse.exit);
      expect(await second, AppExitResponse.exit);
      await endPhone(tester);
    });

    testWidgets('that is taken back leaves everything as it was', (
      tester,
    ) async {
      final told = _told(tester);
      final core = PhoneCore()..hostList = [phoneHost('h', 'web-1')];
      final ref = phoneContainer(core);
      Device.debugMobile = false;
      await startPhone(tester, ref, size: const Size(1200, 800));
      ref.read(tabsProvider.notifier).openHost(core.hostList.single);
      core.lastEvents.add(sftpConnected);
      await tester.pump(const Duration(milliseconds: 100));
      final answer = tester.binding.handleRequestAppExit();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final es = lookupAppLocalizations(const Locale('es'));
      await tester.tap(find.widgetWithText(OutlinedButton, es.cancel));
      await tester.pump(const Duration(milliseconds: 300));
      expect(await answer, AppExitResponse.cancel);
      expect(told, isNot(contains('leaving')));
      expect(core.sessions.single.detached, isFalse);
      expect(ref.read(recentProvider).connections.single.ended, isNull);
      ref.read(tabsProvider.notifier).close(0);
      await endPhone(tester);
    });
  });

  group('two sessions to the same host', () {
    late FakeVaelik core;
    late ProviderContainer ref;
    late TabsNotifier tabs;

    int? ended() => ref.read(recentProvider).connections.single.ended;

    /// After the frame that lets go of a closed tab, which no widget here
    /// asks for.
    Future<void> frame(WidgetTester tester) async {
      await tester.pump();
      tester.binding.scheduleFrame();
      await tester.pump();
      await tester.pump();
    }

    Future<void> open(WidgetTester tester) async {
      core = FakeVaelik()..hostList = [phoneHost('h', 'web-1')];
      ref = fakeContainer(core);
      tabs = ref.read(tabsProvider.notifier);
      for (var i = 0; i < 2; i++) {
        tabs.openHost(core.hostList.single);
        core.lastEvents.add(sftpConnected);
        await tester.pump();
      }
      expect(ended(), isNull);
    }

    testWidgets('closing one tab leaves the other open in the recent '
        'connections', (tester) async {
      await open(tester);
      tabs.close(0);
      await frame(tester);
      expect(ended(), isNull);
      tabs.close(0);
      await frame(tester);
      expect(ended(), isNotNull);
    });

    testWidgets('so does one that ends by itself', (tester) async {
      await open(tester);
      // With an error: its tab stays.
      final over = event(
        SessionEventKind.closed,
        closed: const ClosedView(exitCode: 1),
      );
      core.events[core.sessions.first]!.add(over);
      await frame(tester);
      expect(ref.read(tabsProvider).tabs, hasLength(2));
      expect(ended(), isNull);
      core.events[core.sessions.last]!.add(over);
      await frame(tester);
      expect(ended(), isNotNull);
    });
  });
}
