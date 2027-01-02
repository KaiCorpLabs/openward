// The measuring tools do count, and the figures taken with them, each with
// the limit that its fix left it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/hosts/editor/form.dart' show SettingsForm;
import 'package:vaelik/hosts/editor/settings_fields.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/hosts/host_row.dart';
import 'package:vaelik/hosts/hosts_page.dart';
import 'package:vaelik/src/rust/api/local_data.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/welcome/whats_new.dart';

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
        ..transfersSince(revision: BigInt.zero)
        ..logs()
        ..securityState()
        ..inherited(identityId: '')
        ..writeLocalDocument(kind: LocalDocument.recent, json: '[]')
        ..readLocalDocument(kind: LocalDocument.recent)
        // Looks at the logs by itself.
        ..logsUsage();
      expect(core.counts, {
        'hosts': 2,
        'transfersSince': 1,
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

  group('the figures', () {
    /// The page of [hosts], as cards or as rows, measured; [how] they are
    /// in the figures. Only those that fit are there, whatever the hosts.
    Future<void> page(
      WidgetTester tester,
      List<HostView> hosts, {
      List<GroupView> groups = const [],
      String how = '',
      bool cards = true,
    }) async {
      final (view, one) = cards ? ('cards', 'card') : ('list', 'row');
      // At 1400 by 900 there is room for some 45 cards or 20 rows, with
      // those about to come into view.
      const most = 80;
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
      await tester.tap(find.byKey(ValueKey('hosts.view.$view')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(ValueKey('hosts.$one.host0-1')), findsOneWidget);
      final there = mounted('$HostItem');
      measured('UI-119', '${one}s mounted with $n hosts$how', there);
      final builds = countBuilds();
      // Every host has it.
      await tester.enterText(
        find.byKey(const ValueKey('hosts.search')),
        'host',
      );
      await tester.pump(const Duration(milliseconds: 100));
      final typed = builds['$HostItem'] ?? 0;
      measured('UI-119', '${one}s built by a search with $n hosts$how', typed);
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
        find.byKey(ValueKey('hosts.$one.host${n - 1}-1')).hitTestable(),
        findsOneWidget,
      );
      final atTheEnd = mounted('$HostItem');
      measured(
        'UI-119',
        '${one}s mounted at the end of $n hosts$how',
        atTheEnd,
      );
      expect(there, inInclusiveRange(1, most));
      expect(typed, inInclusiveRange(1, most));
      expect(atTheEnd, inInclusiveRange(1, most));
      // The choice outlives the page.
      await tester.tap(find.byKey(const ValueKey('hosts.view.list')));
      await tester.pump(const Duration(milliseconds: 100));
      await endPhone(tester);
    }

    // Semantics are not measured, and a thousand cards take their time.
    for (final n in [1000, 2000]) {
      testWidgets(
        'UI-119: the cards there are with $n hosts',
        (tester) => page(tester, manyHosts(n)),
        semanticsEnabled: false,
      );

      testWidgets(
        'UI-119: the rows there are with $n hosts',
        (tester) => page(tester, manyHosts(n), cards: false),
        semanticsEnabled: false,
      );
    }

    testWidgets(
      'UI-119: the cards there are with 1000 hosts in groups',
      (tester) => page(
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
      final app = builds['$VaelikApp'] ?? 0;
      final material = builds['$MaterialApp'] ?? 0;
      measured('UI-166', 'VaelikApp builds in $changes changes', app);
      measured('UI-166', 'MaterialApp builds in $changes changes', material);
      // The changes did arrive.
      expect(container.read(settingsProvider).terminalPadding, changes - 1);
      expect(app, 0);
      expect(material, 0);
    });

    /// The editor of a host with [settings], and one [change] of its form;
    /// [how] the host is in the figures. [row] is of «Advanced». It asks
    /// three times, for what to unfold, the fields and the address, and
    /// reads what it inherits [most] times at the most.
    Future<void> oneChange(
      WidgetTester tester,
      SettingsSpec settings, {
      required String row,
      required void Function(SettingsForm form) change,
      String how = '',
      int most = 3,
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
      expect(inherited, inInclusiveRange(1, most));
      expect(security, inInclusiveRange(1, 3));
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
        // The fields read it without the identity too, for its own row.
        most: 5,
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
