import 'package:vaelik/settings/open.dart';
import 'package:vaelik/core/vault_changes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/logs/logs.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/known_hosts.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/page.dart';

import 'lock_fakes.dart';
import 'vigia_fixtures.dart';

class _Empty extends VigiaCore {
  _Empty() {
    keyList = [];
    hostList = [];
    workspaceList = [];
    snippetList = [];
    tunnelList = [];
    logList = [];
  }

  @override
  Future<List<IdentityView>> identities() async => [];
  @override
  String knownHostsFile() => '~/.ssh/known_hosts';
  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async => [];
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'every empty library has an action and notices a new host at $scale',
      (tester) async {
        final core = _Empty();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          scale: scale,
          size: scale == 1 ? const Size(1280, 800) : const Size(760, 480),
        );
        final tabs = ref.read(tabsProvider.notifier);
        for (final (page, key) in [
          (PageKind.workspaces, 'vigia.spaces.hosts'),
          (PageKind.knownHosts, 'vigia.known.hosts'),
          (PageKind.logs, 'vigia.logs.hosts'),
          (PageKind.snippets, 'snippets.new'),
          (PageKind.keys, 'keys.new'),
          (PageKind.identities, 'identities.new'),
          (PageKind.tunnels, 'vigia.tunnels.hosts'),
        ]) {
          tabs.openPage(page);
          await tester.pumpAndSettle();
          final match = find.descendant(
            of: find.byType(OwEmptyState),
            matching: vigiaKey(key),
          );
          expect(match, findsOneWidget, reason: page.name);
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(match);
          await tester.pumpAndSettle();
          if (scale == 1) await captureVigia(tester, 'vacio-${page.name}');
        }
        expect(vigiaKey('tunnels.new'), findsNothing);
        core.hostList = vigiaHosts();
        ref.read(vaultChangesProvider.notifier).opened();
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.tunnels.hosts'), findsNothing);
        expect(vigiaKey('tunnels.new'), findsOneWidget);
        tabs.openPage(PageKind.workspaces);
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.space.new'), findsOneWidget);
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets(
    'separate entries and recordings survive filters, refresh and settings',
    (tester) async {
      final core = _Empty();
      final ref = await vigiaDesktop(tester, data: core);
      final tabs = ref.read(tabsProvider.notifier);
      tabs.openPage(PageKind.logs);
      await tester.pumpAndSettle();
      String summary() => tester.widget<Text>(vigiaKey('logs.summary')).data!;
      expect(summary(), contains('0 sesiones · 0 grabaciones'));
      core.logList = [
        for (var i = 0; i < 31; i++)
          logEntry('$i', label: 'Brisa', recorded: false, commands: 0),
      ];
      ref.read(logsProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(summary(), contains('31 sesiones · 0 grabaciones · 0 B'));
      expect(vigiaKey('logs.search'), findsNothing);
      expect(vigiaKey('logs.metadata'), findsOneWidget);
      expect(find.text('Sin grabación'), findsWidgets);
      await captureVigia(tester, 'registros-sin-grabaciones');
      core.logList = [logEntry('atlas', label: 'Atlas'), ...core.logList];
      ref.read(logsProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(summary(), contains('32 sesiones · 1 grabación'));
      expect(vigiaKey('logs.search'), findsOneWidget);
      expect(vigiaKey('logs.metadata'), findsNothing);
      expect(find.text('Abrir grabación'), findsOneWidget);
      await captureVigia(tester, 'registros-con-grabacion');
      await tester.tap(vigiaKey('logs.settings'));
      await tester.pumpAndSettle();
      expect(ref.read(settingsSectionProvider), SettingsSection.logs);
      final counts = vigiaKey('settings.logUsage');
      await tester.ensureVisible(counts);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(counts).data,
        contains('32 sesiones · 1 grabación'),
      );
      await captureVigia(tester, 'registros-ajustes');
      await tester.ensureVisible(vigiaKey('settings.logDeleteAll'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('settings.logDeleteAll'));
      await tester.pumpAndSettle();
      expect(vigiaKey('settings.logDeleteAll.confirm'), findsOneWidget);
      expect(find.textContaining('32 sesiones · 1 grabación'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(core.logList, hasLength(32));
      await finishVigia(tester, ref);
    },
  );
}
