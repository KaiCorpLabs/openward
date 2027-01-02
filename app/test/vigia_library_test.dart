import 'package:vaelik/core/vault_changes.dart';
import 'package:flutter/services.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/ui/vigia_controls.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/known_hosts.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'lock_fakes.dart';
import 'vigia_fixtures.dart';

class _Library extends VigiaCore {
  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async => const [
    ImportPreview(
      alias: 'Atlas',
      user: 'deploy',
      address: 'atlas.example.com',
      jumps: [],
      existing: true,
      tunnels: 0,
    ),
    ImportPreview(
      alias: 'Faro',
      user: 'ops',
      address: '2001:db8:1::30',
      port: 2222,
      jumps: [],
      existing: false,
      tunnels: 0,
    ),
    ImportPreview(
      alias: 'Cumbre',
      user: 'dev',
      address: 'cumbre.example.com',
      jumps: ['Faro'],
      existing: false,
      tunnels: 1,
      agentForward: true,
    ),
  ];
  _Library() {
    tunnelList = [
      TunnelView(
        id: '1',
        rev: BigInt.one,
        spec: const TunnelSpec(
          label: 'Métricas',
          hostId: 'atlas',
          kind: TunnelKind.local,
          listenPort: 3000,
          destHost: 'grafana.example.com',
          destPort: 3000,
          autostart: false,
        ),
        scope: TunnelScope.loopback,
        hostLabel: 'Atlas',
        imported: false,
        state: TunnelStateKind.closed,
        port: 0,
        connections: 0,
        outOfFiles: false,
        onConnect: false,
      ),
    ];
    keyList = [
      const SshKey(
        path: '~/.ssh/ejemplo_ed25519',
        name: 'ejemplo_ed25519',
        algorithm: 'Ed25519',
        fingerprint: 'SHA256:synthetic',
        encrypted: true,
        securityKey: false,
        hasPublic: true,
        certificate: false,
        usedBy: ['Atlas'],
        damaged: false,
      ),
    ];
    logList = [logEntry('1', label: 'Brisa', commands: 4, recorded: false)];
  }

  @override
  Future<List<IdentityView>> identities() async => [
    IdentityView(
      id: 'ops',
      rev: BigInt.one,
      spec: const IdentitySpec(label: 'Operaciones', user: 'ops'),
      keys: const [],
      groups: const [],
      hosts: const ['Brisa'],
      chooserIds: const ['brisa'],
      hostCount: 1,
    ),
  ];
  @override
  String knownHostsFile() => '~/.ssh/known_hosts';
  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async => [
    const KnownHostRow(
      source: KnownSourceKind.vaelik,
      id: '1',
      line: 0,
      text: '',
      hosts: 'atlas.example.com',
      algorithm: 'ssh-ed25519',
      fingerprint: 'SHA256:synthetic',
      saved: ['Atlas'],
    ),
  ];
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  testWidgets('collapsing key categories never replaces the selected child', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester, data: _Library());
    await tester.tap(vigiaKey('vigia.keys.expand'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.nav.identities'));
    await tester.pumpAndSettle();
    expect(
      (ref.read(tabsProvider).current as PageTab).page,
      PageKind.identities,
    );
    final before = ref.read(tabsProvider);
    await tester.tap(vigiaKey('vigia.keys.expand'));
    await tester.pumpAndSettle();
    expect(vigiaKey('vigia.nav.identities'), findsNothing);
    expect(ref.read(tabsProvider).current, same(before.current));
    expect(ref.read(tabsProvider).tabs.length, before.tabs.length);
    await finishVigia(tester, ref);
  });

  for (final (size, scale, language) in [
    (const Size(1280, 800), 1.0, Language.es),
    (const Size(760, 480), 2.0, Language.es),
    (const Size(1024, 680), 1.5, Language.en),
  ]) {
    testWidgets('the desktop library at $size × $scale / $language', (
      tester,
    ) async {
      final data = _Library();
      final ref = await vigiaDesktop(
        tester,
        data: data,
        size: size,
        scale: scale,
        language: language,
      );
      for (final p in [
        PageKind.workspaces,
        PageKind.snippets,
        PageKind.tunnels,
        PageKind.keys,
        PageKind.identities,
        PageKind.knownHosts,
        PageKind.logs,
        PageKind.settings,
      ]) {
        ref.read(tabsProvider.notifier).openPage(p);
        await tester.pumpAndSettle();
        expect((ref.read(tabsProvider).current as PageTab).page, p);
        if (scale == 1) await captureVigia(tester, p.name);
        expect(tester.takeException(), isNull, reason: p.name);
      }
      await finishVigia(tester, ref);
    });
  }

  testWidgets(
    'save a new workspace without connecting, review all targets, cancel and open',
    (tester) async {
      final data = VigiaCore();
      final ref = await vigiaDesktop(tester, data: data);
      await tester.tap(vigiaKey('vigia.nav.workspaces'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.space.new'));
      await tester.pumpAndSettle();
      await tester.enterText(vigiaKey('vigia.space.name'), 'desarrollo WEB ');
      await tester.tap(vigiaKey('vigia.space.host.norte'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ya hay'), findsOneWidget);
      await tester.enterText(vigiaKey('vigia.space.name'), 'Servicios');
      await tester.enterText(vigiaKey('vigia.space.search'), 'deploy');
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.space.host.norte'), findsNothing);
      await tester.tap(vigiaKey('vigia.space.host.atlas'));
      await tester.pumpAndSettle();
      await captureVigia(tester, 'nuevo-espacio');
      await tester.tap(vigiaKey('vigia.space.create'));
      await tester.pumpAndSettle();
      expect(
        data.workspaceList.last.spec.tabs.map(
          (t) => t.panes.single.target?.hostId,
        ),
        ['norte', 'atlas'],
      );
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await tester.tap(vigiaKey('workspace.open.space-2'));
      await tester.pumpAndSettle();
      expect(find.text('Producción'), findsWidgets);
      expect(find.text('Producción · 1 sesión'), findsOneWidget);
      expect(find.text('Preproducción · 1 sesión'), findsOneWidget);
      expect(find.text('ana@norte.example.com:2222'), findsWidgets);
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await captureVigia(tester, 'revisar-espacio');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await tester.tap(vigiaKey('workspace.open.space-2'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.openSpace.confirm'));
      await tester.pump();
      expect(ref.read(tabsProvider).sessions.map((s) => s.hostId), [
        'norte',
        'atlas',
      ]);
      await finishVigia(tester, ref);
    },
  );

  testWidgets(
    'at double scale, close the workspace review from Start without connecting',
    (tester) async {
      final ref = await vigiaDesktop(
        tester,
        size: const Size(760, 480),
        scale: 2,
      );
      final space = vigiaKey('vigia.space.brisa');
      // At 200% the lazy grid ends below the viewport. Reach the
      // workspace the way a user does, letting the sliver build it.
      await scrollVigiaStart(tester, space);
      await tester.pumpAndSettle();
      await tester.tap(space);
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.openSpace.confirm'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await finishVigia(tester, ref);
    },
  );

  testWidgets('a destination removed during review cancels workspace launch', (
    tester,
  ) async {
    final data = VigiaCore();
    final ref = await vigiaDesktop(tester, data: data);
    ref.read(tabsProvider.notifier).openPage(PageKind.workspaces);
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('workspace.open.atlas'));
    await tester.pumpAndSettle();
    final confirm = vigiaKey('vigia.openSpace.confirm');
    expect(tester.widget<VigiaButton>(confirm).onPressed, isNotNull);
    data.hostList = data.hostList.where((h) => h.id != 'norte').toList();
    ref.read(vaultChangesProvider.notifier).opened();
    await tester.pumpAndSettle();
    expect(tester.widget<VigiaButton>(confirm).onPressed, isNull);
    expect(
      find.text(tester.element(confirm).l10n.vigiaSpaceChanged),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(ref.read(tabsProvider).sessions, isEmpty);
    await finishVigia(tester, ref);
  });

  for (final closed in [false, true]) {
    testWidgets(
      'the snippet destination stays bound when a tab is ${closed ? "closed" : "moved"}',
      (tester) async {
        final data = VigiaCore();
        final ref = await vigiaDesktop(tester, data: data, connected: true);
        final first = ref.read(tabsProvider).sessions.single;
        final tabs = ref.read(tabsProvider.notifier);
        tabs.openLocal();
        ref.read(tabsProvider).currentSession!.phase = Phase.running;
        tabs.openPage(PageKind.snippets);
        await tester.pumpAndSettle();
        await tester.tap(vigiaKey('snippet.run.Estado del sistema'));
        await tester.pumpAndSettle();
        expect(find.textContaining('brisa.example.com'), findsWidgets);
        if (!closed) await captureVigia(tester, 'elegir-terminal');
        if (closed) {
          tabs.close(0);
        } else {
          tabs.move(0, 1);
        }
        await tester.pumpAndSettle();
        await tester.tap(vigiaKey('vigia.target.0'));
        await tester.pumpAndSettle();
        expect(data.sessions.last.sentTexts, isEmpty);
        expect(data.sessions.last.pastedTexts, isEmpty);
        if (closed) {
          expect(data.sessions.first.pastedTexts, isEmpty);
        } else {
          expect(ref.read(tabsProvider).currentSession, same(first));
          expect(data.sessions.first.pastedTexts, ['uptime']);
          expect(data.sessions.first.sentTexts, isEmpty);
        }
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets(
    'the tab list follows a page through a reorder and ignores a closed page',
    (tester) async {
      final ref = await vigiaDesktop(tester, data: _Library());
      final tabs = ref.read(tabsProvider.notifier);
      for (final p in [
        PageKind.workspaces,
        PageKind.snippets,
        PageKind.identities,
        PageKind.keys,
        PageKind.tunnels,
      ]) {
        tabs.openPage(p);
      }
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.tabList'));
      await tester.pumpAndSettle();
      final first = ref.read(tabsProvider).tabs.first;
      tabs.move(0, 3);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.tabChoice.0'));
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).current, same(first));
      await tester.tap(vigiaKey('vigia.tabList'));
      await tester.pumpAndSettle();
      tabs.close(0);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.tabChoice.0'));
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).current, same(first));
      await finishVigia(tester, ref);
    },
  );

  for (final (size, scale) in [
    (const Size(1280, 800), 1.0),
    (const Size(760, 480), 2.0),
  ]) {
    testWidgets(
      'review SSH import and cancel with addresses and warnings intact at $scale',
      (tester) async {
        final core = _Library();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          size: size,
          scale: scale,
        );
        final hosts = core.hostList.toList();
        final start = vigiaKey('start.import');
        await scrollVigiaStart(tester, start);
        await tester.pumpAndSettle();
        await tester.tap(start);
        await tester.pumpAndSettle();
        if (scale == 1) await captureVigia(tester, 'importar');
        final source = vigiaKey('import.from.ssh-config');
        final l = tester.element(source).l10n;
        final review = find.descendant(
          of: source,
          matching: find.text(l.review),
        );
        await tester.ensureVisible(review);
        await tester.pumpAndSettle();
        await tester.tap(review);
        await tester.pumpAndSettle();
        expect(find.text('ops@[2001:db8:1::30]:2222'), findsOneWidget);
        expect(find.text(l.forwardsAgent), findsOneWidget);
        expect(find.text(l.alreadyImported), findsOneWidget);
        if (scale == 1) await captureVigia(tester, 'importar-ssh');
        final item = find.text('Faro');
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        final confirm = tester.widget<VigiaButton>(
          vigiaKey('vigia.import.confirm'),
        );
        expect(confirm.label, l.importN(0));
        expect(confirm.onPressed, isNull);
        await tester.tap(vigiaKey('vigia.import.cancel'));
        await tester.pumpAndSettle();
        expect(core.hostList, hosts);
        expect(ref.read(tabsProvider).tabs, isEmpty);
        await finishVigia(tester, ref);
      },
    );
  }

  for (final (size, scale) in [
    (const Size(760, 480), 2.0),
    (const Size(1100, 590), 1.5),
  ]) {
    testWidgets(
      'stable navigation and reveal a selected tool at $size × $scale',
      (tester) async {
        final ref = await vigiaDesktop(
          tester,
          data: _Library(),
          size: size,
          scale: scale,
        );
        final tabs = ref.read(tabsProvider.notifier);
        final hosts = vigiaKey('vigia.nav.hosts');
        final settings = vigiaKey('vigia.nav.settings');
        final tools = vigiaKey('vigia.nav.scroll');
        final before = tester.getRect(hosts);
        final footer = tester.getRect(settings);
        void anchored() {
          expect(tester.getRect(hosts), before);
          expect(tester.getRect(settings), footer);
          expect(hosts.hitTestable(), findsOneWidget);
          expect(settings.hitTestable(), findsOneWidget);
        }

        final expand = vigiaKey('vigia.keys.expand');
        await tester.ensureVisible(expand);
        await tester.pumpAndSettle();
        await tester.tap(expand);
        await tester.pumpAndSettle();
        anchored();
        await tester.drag(tools, const Offset(0, -800));
        await tester.pumpAndSettle();
        anchored();
        expect(vigiaKey('vigia.nav.logs').hitTestable(), findsOneWidget);
        for (final page in [
          PageKind.sessions,
          PageKind.knownHosts,
          PageKind.logs,
        ]) {
          tabs.openPage(page);
          await tester.pumpAndSettle();
          final active = vigiaKey('vigia.nav.${page.name}');
          expect(active.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(tools).contains(tester.getCenter(active)),
            isTrue,
          );
          anchored();
          expect(tester.takeException(), isNull);
        }
        if (scale == 2) await captureVigia(tester, 'navegacion-200');
        await tester.tap(hosts);
        await tester.pumpAndSettle();
        anchored();
        expect(
          (ref.read(tabsProvider).current as PageTab).page,
          PageKind.hosts,
        );
        await finishVigia(tester, ref);
      },
    );
  }
}
