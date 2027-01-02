// Importing ~/.ssh/config: it says that it is on it (UI-147), and which
// hosts forward the agent, before and after (UI-108).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/hosts/import_ssh_config.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

class _Core extends FakeVaelik {
  final previews = Completer<List<ImportPreview>>();
  final report = Completer<ImportReport>();
  final asked = <List<String>?>[];

  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) =>
      previews.future;

  @override
  Future<ImportReport> importSshConfig({
    String? file,
    List<String>? only,
  }) async {
    asked.add(only);
    final came = await report.future;
    tellChange();
    return came;
  }
}

ImportPreview _host(
  String alias, {
  bool agentForward = false,
  bool existing = false,
  List<String> jumps = const [],
  int tunnels = 0,
}) => ImportPreview(
  alias: alias,
  address: '$alias.example.com',
  jumps: jumps,
  existing: existing,
  tunnels: tunnels,
  agentForward: agentForward,
);

ImportReport _report({
  int agentForwards = 0,
  List<ImportWarning> warnings = const [],
}) => ImportReport(
  groupId: 'ssh-config',
  created: 2,
  skipped: 0,
  tunnels: 0,
  agentForwards: agentForwards,
  warnings: warnings,
);

const _match = ImportWarning(
  file: '/tmp/.ssh/config',
  line: 7,
  kind: ImportWarningKind.match,
  subject: '',
  detail: '',
);

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  Future<_Core> open(
    WidgetTester tester,
    Future<void> Function(BuildContext, WidgetRef) run, {
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = _Core();
    late BuildContext root;
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fakeContainer(core),
        child: MaterialApp(
          theme: materialTheme(OwThemes.grafito),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('es'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                root = context;
                ref = r;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    unawaited(run(root, ref));
    // Not settled: something goes round while it works.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return core;
  }

  /// Up to the import on its way.
  Future<_Core> importing(WidgetTester tester) async {
    final core = await open(tester, importSshConfig);
    expect(find.text(es.readingFile), findsOneWidget);
    core.previews.complete([_host('web'), _host('db')]);
    await tester.pumpAndSettle();
    expect(find.text(es.readingFile), findsNothing);
    await tester.tap(find.text(es.importN(2)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(es.importingNow), findsOneWidget);
    expect(core.asked, [
      ['web', 'db'],
    ]);
    return core;
  }

  testWidgets('it says it is importing, and then what came', (tester) async {
    final core = await importing(tester);
    core.report.complete(_report());
    await tester.pumpAndSettle();
    expect(find.text(es.importingNow), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining(es.reportCreated(2)), findsOneWidget);
  });

  testWidgets('one that fails says so, and the wait ends', (tester) async {
    final core = await importing(tester);
    core.report.completeError(
      const VaultError(kind: VaultErrorKind.invalid, message: 'no'),
    );
    await tester.pumpAndSettle();
    expect(find.text(es.importingNow), findsNothing);
    expect(find.text(es.importFailed(es.errInvalid)), findsOneWidget);
  });

  testWidgets('nor is a file that cannot be read left waiting', (tester) async {
    final core = await open(tester, importSshConfig);
    core.previews.completeError(
      const VaultError(kind: VaultErrorKind.invalid, message: 'no'),
    );
    await tester.pumpAndSettle();
    expect(find.text(es.readingFile), findsNothing);
    expect(find.text(es.importFailed(es.errInvalid)), findsOneWidget);
  });

  testWidgets('the hosts that forward the agent say so before', (tester) async {
    await open(
      tester,
      (context, ref) => importSshConfig(
        context,
        ref,
        previews: [
          _host('web', agentForward: true),
          _host('db'),
          _host('old', agentForward: true, existing: true),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(es.forwardsAgent), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(CheckboxListTile, 'web'),
        matching: find.text(es.forwardsAgent),
      ),
      findsOneWidget,
    );
  });

  testWidgets('with a long way to it, all that is said of a host fits', (
    tester,
  ) async {
    const jumps = ['bastion-madrid-01', 'bastion-interno'];
    for (final scale in [1.0, 1.5]) {
      // What does not fit fails by itself.
      await open(
        tester,
        (context, ref) => importSshConfig(
          context,
          ref,
          previews: [
            _host('web', agentForward: true, jumps: jumps, tunnels: 3),
          ],
        ),
        scale: scale,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$scale');
      final row = tester.getRect(find.byType(CheckboxListTile).last);
      final address = tester.getSize(find.text('web.example.com'));
      expect(address.width, greaterThan(100), reason: '$scale');
      for (final said in [
        es.forwardsAgent,
        '${es.jumpsVia(jumps.join(' → '))} · ${es.bringsTunnels(3)}',
      ]) {
        final at = tester.getRect(find.text(said));
        expect(row.contains(at.topLeft), isTrue, reason: '$scale: $said');
        expect(row.contains(at.bottomRight), isTrue, reason: '$scale: $said');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('and the report counts them, with nothing left out', (
    tester,
  ) async {
    await open(
      tester,
      (context, _) => showImportReport(context, _report(agentForwards: 2)),
    );
    await tester.pumpAndSettle();
    expect(find.text(es.reportAgentForwards(2)), findsOneWidget);
    expect(find.text(es.reportNotEverything), findsNothing);
    await tester.tap(find.text(es.ok));
    await tester.pumpAndSettle();

    await open(
      tester,
      (context, _) => showImportReport(context, _report(warnings: [_match])),
    );
    await tester.pumpAndSettle();
    expect(find.text(es.reportNotEverything), findsOneWidget);
    expect(find.text(es.reportAgentForwards(0)), findsNothing);
  });

  group('what is picked', () {
    Finder row(String alias) => find.widgetWithText(CheckboxListTile, alias);
    Set<String> picked(WidgetTester tester, List<ImportPreview> previews) => {
      for (final p in previews)
        if (tester.widget<CheckboxListTile>(row(p.alias)).value!) p.alias,
    };

    Future<_Core> pick(
      WidgetTester tester,
      List<ImportPreview> previews,
    ) async {
      final core = await open(
        tester,
        (context, ref) => importSshConfig(context, ref, previews: previews),
      );
      await tester.pumpAndSettle();
      return core;
    }

    Future<void> tap(WidgetTester tester, String alias) async {
      await tester.tap(row(alias));
      await tester.pumpAndSettle();
    }

    /// Imports `n` hosts: those that were asked of the core.
    Future<List<String>> imported(
      WidgetTester tester,
      _Core core,
      int n,
    ) async {
      await tester.tap(find.text(es.importN(n)));
      await tester.pump();
      core.report.complete(_report());
      await tester.pumpAndSettle();
      return core.asked.single!;
    }

    final chain = [
      _host('web', jumps: ['inner']),
      _host('inner', jumps: ['bastion']),
      _host('bastion'),
      _host('db'),
    ];

    testWidgets('a host brings all that it jumps through', (tester) async {
      final core = await pick(tester, chain);
      expect(picked(tester, chain), {'web', 'inner', 'bastion', 'db'});
      await tap(tester, es.selectAll);
      expect(picked(tester, chain), isEmpty);
      final button = find.widgetWithText(FilledButton, es.importN(0));
      expect(tester.widget<FilledButton>(button).onPressed, isNull);

      await tap(tester, 'web');
      expect(picked(tester, chain), {'web', 'inner', 'bastion'});
      expect(
        await imported(tester, core, 3),
        unorderedEquals(['web', 'inner', 'bastion']),
      );
    });

    testWidgets('without a jump, whoever goes through it is left out', (
      tester,
    ) async {
      final core = await pick(tester, chain);
      await tap(tester, 'bastion');
      expect(picked(tester, chain), {'db'});
      expect(await imported(tester, core, 1), ['db']);
    });

    testWidgets('jumps that go round in a circle end', (tester) async {
      final circle = [
        _host('a', jumps: ['b']),
        _host('b', jumps: ['a']),
        _host('c'),
      ];
      await pick(tester, circle);
      await tap(tester, 'a');
      expect(picked(tester, circle), {'c'});
      await tap(tester, 'b');
      expect(picked(tester, circle), {'a', 'b', 'c'});
    });

    testWidgets('what was imported before is not, unless it brings tunnels', (
      tester,
    ) async {
      final hosts = [
        _host('web', jumps: ['old']),
        _host('old', existing: true),
        _host('tun', existing: true, tunnels: 2),
      ];
      final core = await pick(tester, hosts);
      expect(picked(tester, hosts), {'web', 'tun'});
      expect(find.text(es.selectedOf(2, 2)), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(row('old')).onChanged,
        isNull,
        reason: 'it cannot be picked',
      );
      // Nor does the one that jumps through it pick it.
      await tap(tester, 'web');
      await tap(tester, 'web');
      expect(picked(tester, hosts), {'web', 'tun'});
      expect(await imported(tester, core, 2), unorderedEquals(['web', 'tun']));
    });
  });
}
