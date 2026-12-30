import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/local_documents.dart';
import 'package:openward/core/recent_errors.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/src/rust/api/security.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/api/sftp.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';

import 'fakes.dart';
import 'sftp_fakes.dart';

/// A core whose hosts keep their sessions in tmux.
class _Core extends FakeOpenWard {
  _Core() {
    hostList = [_host('web'), _host('db')];
  }

  /// The setting of its hosts.
  bool keeps = true;

  final files = SftpOpenWard();

  @override
  SftpBrowser sftp() => files.sftp();
  @override
  Stream<SessionEvent> connectSftp({
    required SftpBrowser browser,
    required String hostId,
  }) => files.connectSftp(browser: browser, hostId: hostId);

  @override
  HostDetail host({required String id}) {
    final settings = SettingsSpec(persistentSession: keeps);
    return HostDetail(
      id: id,
      rev: BigInt.one,
      spec: HostSpec(label: id, address: id, settings: settings),
      effective: settings,
      origins: const [],
    );
  }

  /// The document of the saved sessions, null for none.
  Object? get saved {
    final text = readLocalDocument(kind: LocalDocument.sshSessions);
    return text == null ? null : jsonDecode(text);
  }

  set saved(Object? data) => writeLocalDocument(
    kind: LocalDocument.sshSessions,
    json: jsonEncode(data),
  );

  /// The shell of the last session started is up, in the tmux session
  /// `name`.
  Future<void> comesUp(
    WidgetTester tester,
    String name, {
    PersistenceKind state = PersistenceKind.new_,
  }) async {
    lastEvents
      ..add(
        event(
          SessionEventKind.persistent,
          persistent: PersistentView(session: name, state: state),
        ),
      )
      ..add(event(SessionEventKind.connected, connected: _connected));
    await tester.pump();
    await tester.pump();
  }
}

HostView _host(String id) => HostView(
  id: id,
  label: id,
  address: '$id.example.com',
  tags: const [],
  user: 'ops',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

ConnectedView _up({required bool mosh}) => ConnectedView(
  protocol: ProtocolKind.ssh,
  mosh: mosh,
  host: 'web.example.com',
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

final _connected = _up(mosh: false);
final _overMosh = _up(mosh: true);

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  late _Core core;
  late ProviderContainer container;
  late TabsNotifier tabs;

  /// The app opened again, with what the last run left on disk.
  void launch() {
    container = fakeContainer(core);
    tabs = container.read(tabsProvider.notifier);
  }

  setUp(() {
    core = _Core();
    launch();
  });

  Iterable<String> ends() => core.calls.where((c) => c.startsWith('end '));

  Future<void> close(WidgetTester tester) async {
    tabs.close(0);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a session that ended with its tab is forgotten', (tester) async {
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    expect(core.saved, {'ow-1': 'web'});
    await close(tester);
    expect(core.saved, isNull);
    expect(ends(), isEmpty);
  });

  /// DT-114: whoever saves it does not wait for the disk.
  testWidgets('one that did not get to disk is told, and goes with the next', (
    tester,
  ) async {
    recentErrors.clear();
    addTearDown(recentErrors.clear);
    core.diskFailure = StateError('full');
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    expect(recentErrors.all.map((e) => e.kind).toSet(), {'StateError'});
    // It is as it was there.
    core
      ..eraseLocalDocument(kind: LocalDocument.sshSessions)
      ..diskFailure = null;
    tabs.openHost(core.hostList.last);
    await core.comesUp(tester, 'ow-2');
    expect(core.saved, {'ow-1': 'web', 'ow-2': 'db'});
    // Once there, it is not saved again.
    core.eraseLocalDocument(kind: LocalDocument.sshSessions);
    tabs.openHost(core.hostList.last);
    await core.comesUp(tester, 'ow-3');
    expect(core.saved, {'ow-3': 'db'});
  });

  testWidgets('one closed without a connection is ended over the next one to '
      'its host', (tester) async {
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    core.sessions.last.endsPersistent = false;
    tabs.close(0);
    // From the start: the app may quit before the server answers.
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });
    await tabs.finishTerminalClosures();
    await tester.pump();
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });

    // The next run does not open it, and keeps it.
    launch();
    tabs.restoreSshSessions();
    expect(container.read(tabsProvider).tabs, isEmpty);
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });
    // Another host's connection is not for it.
    tabs.openHost(core.hostList.last);
    await core.comesUp(tester, 'ow-2');
    expect(ends(), isEmpty);

    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-3');
    expect(ends(), ['end web ow-1']);
    expect(core.saved, {'ow-2': 'db', 'ow-3': 'web'});
  });

  testWidgets('one that the server does not end waits for the next '
      'connection', (tester) async {
    core
      ..endable = {}
      ..saved = {
        'ow-1': {'end': 'web'},
      };
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-2');
    expect(core.saved, {
      'ow-1': {'end': 'web'},
      'ow-2': 'web',
    });
    core.endable = null;
    await core.comesUp(tester, 'ow-2', state: PersistenceKind.resumed);
    expect(ends(), ['end web ow-1', 'end web ow-1']);
    expect(core.saved, {'ow-2': 'web'});
  });

  testWidgets('with another tab connected to the host, it does not wait', (
    tester,
  ) async {
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    core.sessions.last.endsPersistent = false;
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-2');
    await close(tester);
    expect(ends(), ['end web ow-1']);
    expect(core.saved, {'ow-2': 'web'});
  });

  testWidgets('a file browser that connects to the host is enough', (
    tester,
  ) async {
    core.saved = {
      'ow-1': {'end': 'web'},
      'ow-2': {'end': 'db'},
    };
    tabs.openSftp(hostId: 'web', label: 'web');
    await tester.pump();
    expect(ends(), isEmpty);
    core.files.sftpEvents.add(sftpConnected);
    await tester.pump();
    await tester.pump();
    expect(ends(), ['end web ow-1']);
    expect(core.saved, {
      'ow-2': {'end': 'db'},
    });
    await close(tester);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('one of a host that does not keep them, as when Mosh gives way '
      'to SSH, is ended too', (tester) async {
    core.keeps = false;
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    expect(core.saved, isNull);
    core.sessions.last.endsPersistent = false;
    core.lastEvents.add(sftpCut);
    await tester.pump();
    await tester.pump();
    await close(tester);
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });
  });

  /// ROW-3.
  testWidgets('one left behind when Mosh gets in after a cut is ended with '
      'its tab', (tester) async {
    core.keeps = false;
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    core.sessions.last.endsPersistent = false;
    core.lastEvents
      ..add(sftpCut)
      ..add(event(SessionEventKind.connected, connected: _overMosh));
    await tester.pump();
    await tester.pump();
    expect(core.saved, isNull);
    await close(tester);
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });
  });

  /// ROW-4.
  testWidgets('without knowing whether there is tmux, no session is kept nor '
      'ended', (tester) async {
    for (final state in [PersistenceKind.unknown, PersistenceKind.noTmux]) {
      tabs.openHost(core.hostList.first);
      await core.comesUp(tester, 'ow-1', state: state);
      expect(core.saved, isNull, reason: '$state');
      core.sessions.last.endsPersistent = false;
      await close(tester);
      expect(core.saved, isNull, reason: '$state');
    }
  });

  /// CX-116: what was killed is the client that showed it.
  testWidgets('one whose shell a signal ended is kept, with its tab', (
    tester,
  ) async {
    for (final onExit in [OnExit.clean, OnExit.always]) {
      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(onExit: onExit));
      tabs.openHost(core.hostList.first);
      await core.comesUp(tester, 'ow-1');
      core.lastEvents.add(
        event(
          SessionEventKind.closed,
          closed: const ClosedView(signal: 'KILL'),
        ),
      );
      await tester.pump();
      tester.binding.scheduleFrame();
      await tester.pump();
      await tester.pump();
      expect(container.read(tabsProvider).tabs, hasLength(1));
      expect(core.saved, {'ow-1': 'web'}, reason: '$onExit');
      await close(tester);
      expect(core.saved, isNull);
    }
  });

  testWidgets('nor is it lost by connecting again, which may not get in', (
    tester,
  ) async {
    // In tmux for want of Mosh: nothing of it is saved.
    core.keeps = false;
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    core.lastEvents.add(
      event(SessionEventKind.closed, closed: const ClosedView(signal: 'KILL')),
    );
    await tester.pump();
    await tester.pump();
    expect(core.saved, isNull);
    container.read(tabsProvider).sessions.single.start();
    await tester.pump();
    core.sessions.last.endsPersistent = false;
    tabs.close(0);
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });
    await tabs.finishTerminalClosures();
    await tester.pump();
  });

  testWidgets('with the setting turned off, one that may go on there is '
      'neither ended nor forgotten', (tester) async {
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    // After a cut the core does not go back to it: its tab closes.
    core.keeps = false;
    core.lastEvents.add(
      event(SessionEventKind.closed, closed: const ClosedView(exitCode: 0)),
    );
    await tester.pump();
    // It closes after a frame, which here no widget asks for.
    tester.binding.scheduleFrame();
    await tester.pump();
    await tester.pump();
    expect(container.read(tabsProvider).tabs, isEmpty);
    expect(core.saved, {'ow-1': 'web'});
    expect(ends(), isEmpty);

    launch();
    tabs.restoreSshSessions();
    expect(container.read(tabsProvider).tabs, isEmpty);
    expect(core.saved, {'ow-1': 'web'});
    core.keeps = true;
    launch();
    tabs.restoreSshSessions();
    expect(core.calls.last, 'resume web ow-1');
  });

  testWidgets('a tab opened again is a new session: the one left ends', (
    tester,
  ) async {
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    core.sessions.last.endsPersistent = false;
    await close(tester);
    tabs.reopen();
    expect(core.calls.last, 'connect web');
    await core.comesUp(tester, 'ow-2');
    expect(ends(), ['end web ow-1']);
    expect(core.saved, {'ow-2': 'web'});
  });

  testWidgets('one open in a tab is not ended', (tester) async {
    core.saved = {'ow-1': 'web'};
    tabs.restoreSshSessions();
    expect(core.calls, ['resume web ow-1']);
    // Another window closed it without a connection.
    core.saved = {
      'ow-1': {'end': 'web'},
    };
    await core.comesUp(tester, 'ow-1', state: PersistenceKind.resumed);
    expect(ends(), isEmpty);
  });

  testWidgets('one of a deleted host is dropped, and what this version does '
      'not know is passed over', (tester) async {
    core.saved = {
      'ow-1': {'end': 'gone'},
      'ow-2': {'end': 'web'},
      'ow-3': 7,
    };
    tabs.restoreSshSessions();
    expect(container.read(tabsProvider).tabs, isEmpty);
    expect(core.saved, {
      'ow-2': {'end': 'web'},
    });
  });

  testWidgets('closed with the vault locked, it is kept once it opens', (
    tester,
  ) async {
    core.security = securityView(VaultPhase.unlocked);
    launch();
    container.listen(localDocumentsProvider, (_, _) {});
    tabs.openHost(core.hostList.first);
    await core.comesUp(tester, 'ow-1');
    core.sessions.last.endsPersistent = false;

    core.security = securityView(VaultPhase.locked);
    core.securityEvents.add(core.security);
    await tester.pump();
    await close(tester);
    expect(core.saved, {'ow-1': 'web'}, reason: 'nothing is written locked');

    core.security = securityView(VaultPhase.unlocked);
    core.securityEvents.add(core.security);
    await tester.pump();
    tabs.restoreSshSessions();
    expect(container.read(tabsProvider).tabs, isEmpty);
    expect(core.saved, {
      'ow-1': {'end': 'web'},
    });
    // The providers that opening it refreshes.
    await tester.pump(const Duration(seconds: 1));
  });
}
