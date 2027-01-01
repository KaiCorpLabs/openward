// What a finger presses on a phone measures 44×44 at least (DS-126) and has
// a name for a screen reader, on the screens used every day, with something
// in them.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/sftp/transfers.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/known_hosts.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/programs.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/welcome/first_run.dart';

import 'a11y.dart';
import 'fakes.dart' show event;
import 'phone.dart';
import 'sftp_fakes.dart';

/// Both a phone's files and what the window asks at the start.
class _Api extends LocalSideApi {
  @override
  String crateApiAppCoreVersion() => '0.1.0-test';
}

/// A little of everything.
class _Core extends PhoneCore {
  _Core() {
    hostList = [phoneHost('h1', 'web-1'), phoneHost('h2', 'db-primary')];
    groupList = [const GroupView(id: 'g', name: 'Producción')];
    snippetList = [
      SnippetView(
        id: 's',
        rev: BigInt.one,
        spec: const SnippetSpec(label: 'uptime', script: 'uptime'),
        variables: const SnippetVariables(asked: [], builtins: []),
      ),
    ];
    workspaceList = [
      WorkspaceView(
        id: 'w',
        rev: BigInt.one,
        spec: const WorkspaceSpec(name: 'Guardia', tabs: [], active: 0),
        sessions: 2,
      ),
    ];
    tunnelList = [
      for (final state in [
        TunnelStateKind.open,
        TunnelStateKind.closed,
        TunnelStateKind.waiting,
      ])
        TunnelView(
          id: state.name,
          rev: BigInt.one,
          spec: TunnelSpec(
            label: 'Postgres ${state.name}',
            hostId: 'h2',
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
        ),
    ];
    transferList = [
      for (final (i, state) in [
        TransferState.running,
        TransferState.failed,
        TransferState.paused,
      ].indexed)
        TransferView(
          id: BigInt.from(i),
          direction: TransferDirection.upload,
          name: 'copia-$i.tar.gz',
          source: '/files/copia-$i.tar.gz',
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
          total: 4000,
          done: 1200,
          rate: 250,
          state: state,
        ),
    ];
  }

  final files = SftpVaelik();

  /// A phone has neither other programs nor an `ssh_config`.
  @override
  Future<List<FoundProgram>> installedPrograms() async => const [];
  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async =>
      const [];

  @override
  SftpBrowser sftp() => files.sftp();
  @override
  Stream<SessionEvent> connectSftp({
    required SftpBrowser browser,
    required String hostId,
  }) => files.connectSftp(browser: browser, hostId: hostId);

  @override
  Future<List<SshKey>> keys() async => const [
    SshKey(
      path: '/files/.ssh/id_ed25519',
      name: 'id_ed25519',
      algorithm: 'ssh-ed25519',
      fingerprint: 'SHA256:abcdefgh',
      encrypted: true,
      securityKey: false,
      hasPublic: true,
      certificate: false,
      damaged: false,
      usedBy: [],
    ),
  ];

  @override
  Future<List<IdentityView>> identities() async => [
    IdentityView(
      id: 'i',
      rev: BigInt.one,
      spec: const IdentitySpec(label: 'Trabajo', user: 'deploy'),
      keys: const [],
      groups: const [],
      hosts: const ['web-1'],
      chooserIds: const ['h1'],
      hostCount: 1,
    ),
  ];

  @override
  String knownHostsFile() => '/files/.ssh/known_hosts';
  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async =>
      const [
        KnownHostRow(
          source: KnownSourceKind.vaelik,
          id: 'k',
          line: 0,
          text: '',
          hosts: '10.0.0.1',
          algorithm: 'ssh-ed25519',
          fingerprint: 'SHA256:abcdefgh',
          saved: ['web-1'],
        ),
      ];

  @override
  LogsConfig logsConfig() =>
      LogsConfig(recordLocal: false, keepDays: 30, maxBytes: BigInt.from(1e9));
  @override
  LogsUsage logsUsage() =>
      LogsUsage(bytes: BigInt.from(2000), entries: 2, recorded: 1, saved: 0);
  @override
  List<LogEntry> logs() => [
    for (final recorded in [true, false])
      LogEntry(
        id: 'log-$recorded',
        place: LogPlace.host,
        hostId: 'h1',
        label: 'web-1',
        address: 'deploy@10.0.0.1',
        startedMs: 1700000000000,
        endedMs: 1700000100000,
        end: LogEnd.closed,
        tmux: false,
        recorded: recorded,
        bytes: BigInt.from(2000),
        commands: 3,
        saved: false,
        note: '',
      ),
  ];
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));

  late _Core core;
  late ProviderContainer ref;
  setUp(() {
    core = _Core();
    ref = phoneContainer(core);
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(paths, (_) async => '/home/me');
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
  });

  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> sftp(WidgetTester tester) async {
    core.files.server.write('/home/demo/notas.txt', 'x');
    openSftpTab(ref);
    await settle(tester);
    core.files.sftpEvents.add(sftpConnected);
    await settle(tester);
  }

  /// It shows with nothing saved yet.
  Future<void> guide(WidgetTester tester) async {
    core
      ..hostList = []
      ..groupList = [];
    ref
      ..invalidate(libraryProvider)
      ..read(settingsProvider.notifier)
          .update((s) => s.copyWith(welcomed: false));
    await settle(tester);
    expect(find.byType(FirstRun), findsOneWidget);
  }

  Future<void> next(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Siguiente'));
    await tester.pump();
    await tester.tap(find.text('Siguiente'));
    await settle(tester);
  }

  /// Each screen, and how to get there from the start page.
  final screens = <String, Future<void> Function(WidgetTester)>{
    'the start page': (_) async {},
    'the first run': guide,
    'the first run, its second step': (tester) async {
      await guide(tester);
      await next(tester);
    },
    'the first run, its last step': (tester) async {
      await guide(tester);
      await next(tester);
      await next(tester);
    },
    'the drawer': (tester) async {
      ref.read(tabsProvider.notifier)
        ..openHost(phoneHost('h1', 'web-1'))
        ..showStart();
      await settle(tester);
      await tester.tap(key('mobile.menu'));
    },
    'a session': (tester) async {
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
    },
    // Up, with all its status bar may say.
    'a session connected': (tester) async {
      ref.read(tabsProvider.notifier).openHost(phoneHost('h2', 'db-primary'));
      await settle(tester);
      (core.sessions.last as PhoneSession).log = const LogStateView(
        id: 'log',
        recording: true,
        paused: false,
        omitted: false,
      );
      core.lastEvents.add(sftpConnected);
      for (final ms in [20, 1234]) {
        core.lastEvents.add(
          event(
            SessionEventKind.health,
            health: HealthView(
              stalled: false,
              silentMs: BigInt.zero,
              rttMs: ms,
            ),
          ),
        );
      }
      await settle(tester);
      expect(key('status.latency'), findsOneWidget);
      expect(key('status.tunnels'), findsOneWidget);
      expect(key('status.sftp'), findsOneWidget);
    },
    'a session that failed': (tester) async {
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
      await settle(tester);
      core.lastEvents.add(
        event(
          SessionEventKind.closed,
          closed: const ClosedView(
            failure: FailureView(
              kind: FailureKind.network,
              message: 'no answer for 20 s',
              label: 'web-1',
              host: 'web-1.example.com',
              port: 22,
              user: 'deploy',
              algorithm: '',
              fingerprint: '',
              key: '',
              methods: [],
              reason: '',
              previous: [],
              seconds: 20,
              expiredCertificate: '',
            ),
          ),
        ),
      );
    },
    'the menu of a session': (tester) async {
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
      await settle(tester);
      await tester.tap(key('mobile.actions'));
    },
    'two panes, one to fill': (tester) async {
      ref.read(tabsProvider.notifier)
        ..openHost(phoneHost('h1', 'web-1'))
        ..split(Axis.vertical);
    },
    'the tabs': (tester) async {
      ref.read(tabsProvider.notifier).openHost(phoneHost('h1', 'web-1'));
      await settle(tester);
      await tester.tap(key('mobile.tabs'));
    },
    'the palette': (tester) async {
      await tester.tap(key('mobile.search'));
    },
    'SFTP, the server': sftp,
    'SFTP, this phone': (tester) async {
      await sftp(tester);
      await tester.tap(find.text('Este equipo').first);
    },
    'SFTP, typing a path': (tester) async {
      await sftp(tester);
      await tester.longPress(find.text('notas.txt'));
      await settle(tester);
      await tester.tap(find.text('Ir a una ruta…'));
      await settle(tester);
      expect(key('remote.path'), findsOneWidget);
    },
    'the menu of a file': (tester) async {
      await sftp(tester);
      await tester.longPress(find.text('notas.txt'));
    },
    'the transfers': (tester) async {
      await sftp(tester);
      ref.read(transferQueueProvider).poke();
      await settle(tester);
      await tester.tap(key('queue.open'));
    },
    for (final page in PageKind.values)
      if (page != PageKind.log)
        'the page ${page.name}': (tester) async {
          ref.read(tabsProvider.notifier).openPage(page);
        },
  };

  for (final (way, size) in [
    ('', portrait),
    (', on its side', landscape),
    // The narrowest there is, or a wider one with its display zoomed.
    (', on a narrow one', const Size(320, 568)),
  ]) {
    for (final MapEntry(key: name, value: open) in screens.entries) {
      testWidgets('$name$way', (tester) async {
        final semantics = tester.ensureSemantics();
        await startPhone(tester, ref, size: size);
        await open(tester);
        await settle(tester);
        final named = await const TargetsNamed().evaluate(tester);
        expect([
          ...smallTargets(tester),
          if (!named.passed) '${named.reason}',
        ], isEmpty);
        semantics.dispose();
        core.transferList = [];
        await endPhone(tester);
      });
    }
  }

  // Between the system's bars a phone on its side has some 260 for a page:
  // its title, search and filters alone take that.
  testWidgets('on its side a search with no results can go on', (tester) async {
    await startPhone(tester, ref, size: landscape);
    ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
    await settle(tester);
    await tester.showKeyboard(key('hosts.search'));
    final field = tester.state(
      find.descendant(
        of: key('hosts.search'),
        matching: find.byType(EditableText),
      ),
    );
    for (final typed in ['zzz', 'web']) {
      tester.testTextInput.enterText(typed);
      await settle(tester);
      expect(
        tester.state(
          find.descendant(
            of: key('hosts.search'),
            matching: find.byType(EditableText),
          ),
        ),
        same(field),
        reason: typed,
      );
      expect(tester.testTextInput.isVisible, isTrue, reason: typed);
    }
    expect(key('hosts.row.web-1'), findsOneWidget);
    expect(key('hosts.row.db-primary'), findsNothing);
    core.transferList = [];
    await endPhone(tester);
  });

  for (final (page, first, row) in [
    (PageKind.hosts, 'hosts.group.Producción', 'hosts.row.web-1'),
    (PageKind.logs, 'logs.row.log-true', 'logs.row.log-false'),
  ]) {
    testWidgets('on its side the page ${page.name} lists something', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 28, bottom: 24);
      await startPhone(tester, ref, size: landscape);
      ref.read(tabsProvider.notifier).openPage(page);
      await settle(tester);
      // The keyboard would leave nothing: it waits for a tap.
      expect(tester.testTextInput.isVisible, isFalse);
      // The list begins in sight, and a flick shows the rest whole.
      expect(key(first).hitTestable(), findsOneWidget);
      await tester.drag(key(first), const Offset(0, -160));
      await settle(tester);
      final at = tester.getRect(key(row));
      expect(at.top, greaterThanOrEqualTo(28 + 48));
      expect(at.bottom, lessThanOrEqualTo(landscape.height - 24));
      core.transferList = [];
      await endPhone(tester);
    });
  }
}
