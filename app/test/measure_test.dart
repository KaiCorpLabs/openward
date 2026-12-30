// The measuring tools do count, and the first figures taken with them: how
// things are before their findings are fixed.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/app.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/hosts/editor/form.dart' show SettingsForm;
import 'package:openward/hosts/editor/settings_fields.dart';
import 'package:openward/hosts/editors.dart';
import 'package:openward/hosts/hosts_page.dart';
import 'package:openward/src/rust/api/local_data.dart';
import 'package:openward/src/rust/api/sftp.dart';
import 'package:openward/src/rust/api/vault.dart';
import 'package:openward/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'measure.dart';
import 'phone.dart';

/// Its host sets something of «Advanced», which opens with all its rows.
class _EditorCore extends LockCore {
  _EditorCore(this.settings);

  final SettingsSpec settings;

  @override
  HostDetail host({required String id}) => HostDetail(
    id: id,
    rev: BigInt.one,
    spec: HostSpec(
      label: 'web',
      address: 'web.example.com',
      groupId: 'prod',
      settings: settings,
    ),
    effective: const SettingsSpec(),
    origins: const [],
  );
}

void main() {
  setUpAll(initPhone);

  group('the tools', () {
    testWidgets('count each build, and leave the hook as it was', (
      tester,
    ) async {
      var others = 0;
      void other(Element element, bool builtOnce) => others++;
      // Run from the last one to the first.
      addTearDown(() {
        debugOnRebuildDirtyWidget = null;
      });
      addTearDown(() => expect(debugOnRebuildDirtyWidget, same(other)));
      debugOnRebuildDirtyWidget = other;
      final builds = countBuilds();
      late StateSetter change;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, set) {
            change = set;
            return const SizedBox();
          },
        ),
      );
      expect(builds['StatefulBuilder'], 1);
      builds.clear();
      others = 0;
      for (var i = 0; i < 3; i++) {
        change(() {});
        await tester.pump();
      }
      expect(builds, {'StatefulBuilder': 3});
      expect(others, 3, reason: 'who was listening goes on');
    });

    testWidgets('count only what is inside another, if told', (tester) async {
      final builds = countBuilds(under: Center);
      await tester.pumpWidget(
        Builder(
          builder: (_) =>
              Center(child: Builder(builder: (_) => const SizedBox())),
        ),
      );
      expect(builds['Builder'], 1);
      expect(builds['Center'], isNull);
    });

    testWidgets('find every widget there is, seen or not', (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              Text('a'),
              Offstage(child: Text('b')),
            ],
          ),
        ),
      );
      expect(mounted('Text'), 2);
      expect(mounted('Table'), 0);
    });

    test('count what the core is asked, apart from what it is told', () {
      final core = LockCore();
      core
        ..hosts()
        ..hosts()
        ..transfers()
        ..logs()
        ..securityState()
        ..inherited(identityId: '')
        ..writeLocalDocument(kind: LocalDocument.recent, json: '[]')
        ..readLocalDocument(kind: LocalDocument.recent)
        // Looks at the logs by itself.
        ..logsUsage();
      expect(core.counts, {
        'hosts': 2,
        'transfers': 1,
        'logs': 1,
        'securityState': 1,
        'inherited': 1,
        'writeLocalDocument': 1,
        'readLocalDocument': 1,
      });
      expect(core.calls, isEmpty);
    });

    test('make as many as asked, each its own', () {
      expect({for (final h in manyHosts(50)) h.id}, hasLength(50));
      expect({for (final h in manyHosts(50)) h.label}, hasLength(50));
      expect({for (final e in manyLogs(50)) e.id}, hasLength(50));
      expect({for (final j in manyTransfers(50)) j.id}, hasLength(50));
      expect(
        manyTransfers(1, state: TransferState.running).single.state,
        TransferState.running,
      );
    });

    test('leave a line for each figure', () {
      final lines = <String>[];
      runZoned(
        () => measured('UI-0', 'things', 3),
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );
      expect(lines, ['measured: UI-0 things 3']);
    });
  });

  group('before', () {
    /// The page of [hosts] as cards, measured; [how] they are in the figures.
    Future<void> cards(
      WidgetTester tester,
      List<HostView> hosts, {
      List<GroupView> groups = const [],
      String how = '',
    }) async {
      Device.debugMobile = false;
      final core = LockCore()
        ..groupList = groups
        ..hostList = hosts;
      final n = hosts.length;
      await startPhone(
        tester,
        phoneContainer(core),
        size: const Size(1400, 900),
        home: const Scaffold(body: HostsPage()),
      );
      await tester.tap(find.byKey(const ValueKey('hosts.view.cards')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('hosts.card.host0-1')), findsOneWidget);
      final there = mounted('_HostItem');
      measured('UI-119', 'cards mounted with $n hosts$how', there);
      final builds = countBuilds();
      // Every host has it.
      await tester.enterText(
        find.byKey(const ValueKey('hosts.search')),
        'host',
      );
      await tester.pump(const Duration(milliseconds: 100));
      final typed = builds['_HostItem'] ?? 0;
      measured('UI-119', 'cards built by a search with $n hosts$how', typed);
      // To the end, however far it turns out to be.
      final list = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      for (var i = 0; i < 50 && list.pixels < list.maxScrollExtent; i++) {
        list.jumpTo(list.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      expect(
        find.byKey(ValueKey('hosts.card.host${n - 1}-1')).hitTestable(),
        findsOneWidget,
      );
      final atTheEnd = mounted('_HostItem');
      measured('UI-119', 'cards mounted at the end of $n hosts$how', atTheEnd);
      // UI-119 will ask for only those that fit, whatever the hosts.
      expect(there, inInclusiveRange(1, n));
      expect(typed, inInclusiveRange(1, 2 * n));
      expect(atTheEnd, inInclusiveRange(1, n));
      // The choice outlives the page.
      await tester.tap(find.byKey(const ValueKey('hosts.view.list')));
      await tester.pump(const Duration(milliseconds: 100));
      await endPhone(tester);
    }

    // Semantics are not measured, and a thousand cards take their time.
    testWidgets(
      'UI-119: the cards there are with 1000 hosts',
      (tester) => cards(tester, manyHosts(1000)),
      semanticsEnabled: false,
    );

    testWidgets(
      'UI-119: the cards there are with 1000 hosts in groups',
      (tester) => cards(
        tester,
        [
          for (var i = 0; i < 1000; i++)
            hostView('host$i', groupId: 'g${i ~/ 100}'),
        ],
        groups: [
          for (var i = 0; i < 10; i++) GroupView(id: 'g$i', name: 'g$i'),
        ],
        how: ' in 10 groups',
      ),
      semanticsEnabled: false,
    );

    testWidgets('UI-166: the app built again for a setting it does not use', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = await pumpApp(
        tester,
        LockCore(),
        seenNews: newsVersion,
      );
      final builds = countBuilds();
      const changes = 10;
      for (var i = 0; i < changes; i++) {
        container
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(terminalPadding: i.toDouble()));
        await tester.pump();
      }
      final app = builds['$OpenWardApp'] ?? 0;
      final material = builds['$MaterialApp'] ?? 0;
      measured('UI-166', 'OpenWardApp builds in $changes changes', app);
      measured('UI-166', 'MaterialApp builds in $changes changes', material);
      // The changes did arrive.
      expect(container.read(settingsProvider).terminalPadding, changes - 1);
      // UI-166 will ask for none.
      expect(app, inInclusiveRange(1, 2 * changes));
      expect(material, inInclusiveRange(1, 2 * changes));
    });

    /// The editor of a host with [settings], and one [change] of its form;
    /// [how] the host is in the figures. [row] is of «Advanced».
    Future<void> oneChange(
      WidgetTester tester,
      SettingsSpec settings, {
      required String row,
      required void Function(SettingsForm form) change,
      String how = '',
    }) async {
      Device.debugMobile = false;
      final core = _EditorCore(settings);
      late BuildContext root;
      late WidgetRef ref;
      await startPhone(
        tester,
        phoneContainer(core),
        // Tall enough for all of it.
        size: const Size(1280, 4000),
        home: Scaffold(
          body: Consumer(
            builder: (context, r, _) {
              root = context;
              ref = r;
              return const SizedBox();
            },
          ),
        ),
      );
      unawaited(showHostEditor(root, ref, id: 'web'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(row)), findsOneWidget);
      final form = tester
          .widget<SettingsFields>(find.byType(SettingsFields))
          .form;
      final builds = countBuilds();
      core.counts.clear();
      // As its menu does. Typing in most fields does not tell the form.
      form.update(() => change(form));
      await tester.pump();
      expect(builds['$SettingsFields'], 1);
      final inherited = core.counts['inherited'] ?? 0;
      final security = core.counts['securityState'] ?? 0;
      measured('UI-149', 'inherited() for one change$how', inherited);
      measured('UI-149', 'securityState() for one change$how', security);
      // UI-149 will ask for a few of each.
      expect(inherited, inInclusiveRange(1, 100));
      expect(security, inInclusiveRange(1, 100));
      await endPhone(tester);
    }

    testWidgets(
      'UI-149: what the host editor asks for one change',
      (tester) => oneChange(
        tester,
        const SettingsSpec(keepaliveSecs: 10),
        row: 'settings.keepalive',
        change: (form) => form.keepalive = 30,
      ),
    );

    testWidgets(
      'UI-149: the same with an identity chosen',
      (tester) => oneChange(
        tester,
        const SettingsSpec(
          keepaliveSecs: 10,
          identity: IdentityChoice.use,
          identityId: 'ops',
        ),
        row: 'settings.keepalive',
        change: (form) => form.keepalive = 30,
        how: ' with an identity',
      ),
    );

    testWidgets(
      'UI-149: the same over Telnet',
      (tester) => oneChange(
        tester,
        const SettingsSpec(
          protocol: ProtocolKind.telnet,
          connectTimeoutSecs: 10,
        ),
        row: 'settings.connectTimeout',
        change: (form) => form.connectTimeout = 30,
        how: ' over Telnet',
      ),
    );
  });
}
