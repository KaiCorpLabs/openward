// How often the hosts are read from the core, and what is built again for
// it: the read is synchronous, and grows with the vault (UI-148).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/providers.dart';
import 'package:openward/home.dart';
import 'package:openward/hosts/host_actions.dart';
import 'package:openward/src/rust/api/security.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/welcome/whats_new.dart';

import 'fakes.dart';
import 'lock_fakes.dart';
import 'measure.dart';

/// Tells of each change as the core does: before it answers who asked for
/// it (`integration_test/ffi_test.dart` checks that it does).
class _TellingCore extends LockCore {
  @override
  Future<void> setFavorite({required String id, required bool favorite}) async {
    hostList = [
      for (final h in hostList)
        if (h.id != id)
          h
        else
          hostView(id, groupId: h.groupId, favorite: favorite ? 9 : null),
    ];
    vaultEvents.add(true);
    // The answer comes in a message of its own.
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  /// The whole window, with a session open to `db`.
  Future<ProviderContainer> window(WidgetTester tester, LockCore core) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = await pumpApp(tester, core, seenNews: newsVersion);
    container
        .read(tabsProvider.notifier)
        .openHost(container.read(libraryProvider).host('db')!);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return container;
  }

  /// Takes the window away and lets its timers end.
  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  testWidgets('UI-148: what starring a host reads and builds', (tester) async {
    final core = _TellingCore();
    final container = await window(tester, core);
    final home = tester.state<ConsumerState>(find.byType(Home));
    HostView web() => container.read(libraryProvider).host('web')!;
    expect(web().favorite, isNull);
    final builds = countBuilds();
    core.counts.clear();
    unawaited(HostActions(home.context, home.ref).toggleFavorite(web()));
    await tester.pump(const Duration(milliseconds: 1));
    expect(web().favorite, 9, reason: 'seen as soon as it is done');
    // Past the 30 ms in which a burst of changes is read once.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(web().favorite, 9);
    final reads = core.counts['hosts'] ?? 0;
    final entry = builds['_HostsEntry'] ?? 0;
    final tab = builds['_Tab'] ?? 0;
    measured('UI-148', 'hosts() for one star', reads);
    measured('UI-148', 'builds of the «Hosts» entry for one star', entry);
    measured('UI-148', 'builds of a tab for one star', tab);
    expect(reads, 1);
    expect(entry, 0, reason: 'there are as many hosts and groups');
    expect(tab, 0, reason: 'its host is the same');
    await end(tester);
  });

  testWidgets('UI-148: what the core changes by itself is read, once', (
    tester,
  ) async {
    final core = _TellingCore();
    final container = await window(tester, core);
    final builds = countBuilds();
    core.counts.clear();
    // Another host, and a mark for the one with a tab.
    core.hostList = [
      hostView('new'),
      hostView('web', groupId: 'prod'),
      const HostView(
        id: 'db',
        label: 'db-1',
        address: 'db.example.com',
        tags: [],
        user: 'deploy',
        port: 22,
        environment: EnvironmentView(
          name: 'Producción',
          short: 'prod',
          color: 'red',
        ),
        protocol: ProtocolKind.ssh,
        terminalScheme: '',
        startupSnippet: '',
      ),
    ];
    // A burst.
    for (var i = 0; i < 3; i++) {
      core.vaultEvents.add(true);
      await tester.pump(const Duration(milliseconds: 5));
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(core.counts['hosts'], 1);
    expect(container.read(libraryProvider).host('new'), isNotNull);
    expect(builds['_HostsEntry'], 1, reason: 'one host more');
    expect(builds['_Tab'], 1, reason: 'its host is marked now');
    await end(tester);
  });

  test('UI-148: only a change told after the last read is read again', () {
    final core = LockCore();
    final container = fakeContainer(core);
    final library = container.read(libraryProvider.notifier);
    int reads() => core.counts['hosts'] ?? 0;
    expect(reads(), 1);
    library
      ..changed()
      ..refresh()
      ..catchUp();
    expect(reads(), 2);
    library
      ..changed()
      ..catchUp()
      ..catchUp();
    expect(reads(), 3);
    // Locked there is nothing to read, and it is not forgotten.
    core.security = securityView(VaultPhase.locked);
    library
      ..changed()
      ..refresh()
      ..catchUp();
    expect(reads(), 3);
    expect(container.read(libraryProvider).hosts, hasLength(2));
    core.security = securityView(VaultPhase.unlocked);
    library.catchUp();
    expect(reads(), 4);
  });
}
