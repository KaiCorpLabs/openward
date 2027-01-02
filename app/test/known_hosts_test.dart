import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/known_hosts/known_hosts.dart';
import 'package:vaelik/known_hosts/known_hosts_page.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/l10n/formats.dart';
import 'package:vaelik/src/rust/api/known_hosts.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'phone.dart';

/// One key in the system's file, wherever that is.
class _Core extends PhoneCore {
  _Core(this.path);

  final String path;

  @override
  String knownHostsFile() => path;

  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async =>
      const [
        KnownHostRow(
          source: KnownSourceKind.file,
          id: '',
          line: 1,
          text: '',
          hosts: '10.0.0.1',
          algorithm: 'ssh-ed25519',
          fingerprint: 'SHA256:abcdefgh',
          saved: [],
        ),
      ];
}

/// One key that Vaelik trusted, years ago.
class _Trusted extends _Core {
  _Trusted() : super('/srv/known_hosts');

  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async => [
    KnownHostRow(
      source: KnownSourceKind.vaelik,
      id: 'k1',
      line: 0,
      addedMs: DateTime(2020, 10, 14).millisecondsSinceEpoch,
      text: '',
      hosts: '10.0.0.1',
      algorithm: 'ssh-ed25519',
      fingerprint: 'SHA256:abcdefgh',
      saved: const [],
    ),
  ];
}

const _ours = KnownHostRow(
  source: KnownSourceKind.vaelik,
  id: 'k1',
  line: 0,
  text: '',
  hosts: '10.0.0.1',
  algorithm: 'ssh-ed25519',
  fingerprint: 'SHA256:ours',
  saved: ['web-1'],
);

KnownHostRow _line(int line, String host) => KnownHostRow(
  source: KnownSourceKind.file,
  id: '',
  line: line,
  text: '$host ssh-ed25519 AAAA',
  hosts: host,
  algorithm: 'ssh-ed25519',
  fingerprint: 'SHA256:$host',
  saved: const [],
);

/// Keys that can be looked up and forgotten, as the core does.
class _Keys extends _Core {
  _Keys() : super('/srv/known_hosts');

  List<KnownHostRow> rows = [
    _ours,
    _line(1, 'db.example.com'),
    _line(2, 'mail.example.com'),
  ];
  final forgotten = <KnownHostRow>[];

  @override
  Future<int> knownHostCount() async => rows.length;

  /// Why it forgets none.
  VaultError? failure;

  @override
  Future<List<KnownHostRow>> knownHostRows({required String query}) async => [
    for (final r in rows)
      if (r.hosts!.contains(query)) r,
  ];

  @override
  Future<void> forgetKnownHost({required KnownHostRow row}) async {
    if (failure case final failure?) throw failure;
    forgotten.add(row);
    rows = [
      for (final r in rows)
        if (r != row) r,
    ];
    // The system's file is not the vault's.
    if (row.source == KnownSourceKind.vaelik) tellChange();
  }
}

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  Finder key(String name) => find.byKey(ValueKey(name));

  Future<_Keys> open(WidgetTester tester) async {
    Device.debugMobile = false;
    final core = _Keys();
    await startPhone(
      tester,
      phoneContainer(core),
      size: tablet,
      home: const Scaffold(body: KnownHostsPage()),
    );
    await tester.pumpAndSettle();
    return core;
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  for (final (id, title, action, others) in [
    ('k1', l.forgetKeyTitle('web-1'), l.forgetAction, ['line1', 'line2']),
    (
      'line2',
      l.forgetFileKeyTitle('mail.example.com', '/srv/known_hosts'),
      l.removeTheLine,
      ['k1', 'line1'],
    ),
  ]) {
    testWidgets('forgetting $id asks, and only that one goes', (tester) async {
      final core = await open(tester);
      final row = core.rows.firstWhere(
        (r) => id == (r.id.isEmpty ? 'line${r.line}' : r.id),
      );
      await tap(tester, key('known.forget.$id'));
      expect(find.text(title), findsOneWidget);
      expect(find.widgetWithText(FilledButton, action), findsOneWidget);
      await tap(tester, find.text(l.cancel));
      expect(core.forgotten, isEmpty);
      expect(key('known.$id'), findsOneWidget);

      await tap(tester, key('known.forget.$id'));
      await tap(tester, key('known.forget.confirm'));
      expect(core.forgotten, [row]);
      expect(key('known.$id'), findsNothing);
      for (final other in others) {
        expect(key('known.$other'), findsOneWidget);
      }
      await endPhone(tester);
    });
  }

  // Of the file's lines the vault has nothing to tell.
  testWidgets('each one forgotten, here or in the file, is counted', (
    tester,
  ) async {
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(KnownHostsPage)),
    )..listen(knownHostCountProvider, (_, _) {});
    await tester.pumpAndSettle();
    expect(container.read(knownHostCountProvider).value, 3);
    for (final (id, left) in [('line1', 2), ('k1', 1)]) {
      await tap(tester, key('known.forget.$id'));
      await tap(tester, key('known.forget.confirm'));
      expect(container.read(knownHostCountProvider).value, left, reason: id);
    }
    await endPhone(tester);
  });

  testWidgets('a file that another program changed says so, and shows as it '
      'is now', (tester) async {
    final core = await open(tester);
    core
      ..failure = const VaultError(
        kind: VaultErrorKind.fileChanged,
        message: 'changed',
      )
      ..rows = [_ours, _line(1, 'new.example.com'), _line(2, 'db.example.com')];
    await tap(tester, key('known.forget.line1'));
    await tap(tester, key('known.forget.confirm'));
    expect(find.text(l.knownHostsFileChanged), findsOneWidget);
    Finder inRow(String id, String text) =>
        find.descendant(of: key('known.$id'), matching: find.text(text));
    expect(inRow('line1', 'new.example.com'), findsOneWidget);
    expect(inRow('line2', 'db.example.com'), findsOneWidget);

    // What is asked for now is what is on screen, and the trouble is over.
    core.failure = null;
    await tap(tester, key('known.forget.line2'));
    await tap(tester, key('known.forget.confirm'));
    expect(core.forgotten, [_line(2, 'db.example.com')]);
    expect(find.text(l.knownHostsFileChanged), findsNothing);
    await endPhone(tester);
  });

  testWidgets('one that cannot be forgotten says why, and stays', (
    tester,
  ) async {
    final core = await open(tester);
    core.failure = const VaultError(
      kind: VaultErrorKind.storage,
      message: 'read-only',
    );
    await tap(tester, key('known.forget.k1'));
    await tap(tester, key('known.forget.confirm'));
    expect(find.text(l.saveFailed(l.errStorage)), findsOneWidget);
    expect(find.text(l.knownHostsFileChanged), findsNothing);
    expect(key('known.k1'), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('a filter that leaves nothing can be taken away', (tester) async {
    await open(tester);
    await tester.enterText(key('known.query'), 'nada');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text(l.noMatches('nada')), findsOneWidget);
    expect(key('known.k1'), findsNothing);
    await tester.tap(find.text(l.clearFilter));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('nada'), findsNothing);
    for (final id in ['k1', 'line1', 'line2']) {
      expect(key('known.$id'), findsOneWidget);
    }
    await endPhone(tester);
  });

  testWidgets('the day a key was trusted is as the region writes it', (
    tester,
  ) async {
    Device.debugMobile = false;
    final platform = tester.platformDispatcher
      ..localesTestValue = const [Locale('en', 'US')];
    debugFormatsPlatform = platform;
    addTearDown(() {
      debugFormatsPlatform = null;
      platform.clearLocalesTestValue();
    });
    await startPhone(
      tester,
      phoneContainer(_Trusted()),
      size: tablet,
      home: Builder(
        builder: (context) => Localizations.override(
          context: context,
          locale: const Locale('en'),
          child: const Scaffold(body: KnownHostsPage()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('trusted on Oct 14, 2020'), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('a long path of the file does not make the filter any taller', (
    tester,
  ) async {
    final filter = find.byWidgetPredicate((w) => w is SegmentedButton);
    Future<double> height(String path) async {
      Device.debugMobile = false;
      await startPhone(
        tester,
        phoneContainer(_Core(path)),
        size: tablet,
        home: const Scaffold(body: KnownHostsPage()),
      );
      await tester.pump();
      // Its name and how many keys it has; the whole path is a hover away.
      expect(
        find.descendant(of: filter, matching: find.text('known_hosts · 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: filter, matching: find.byTooltip(path)),
        findsOneWidget,
      );
      final height = tester.getSize(filter).height;
      await endPhone(tester);
      return height;
    }

    final short = await height('/srv/known_hosts');
    expect(await height('/srv/${'carpeta/' * 10}.ssh/known_hosts'), short);
    // As Windows writes it.
    expect(await height(r'D:\ssh\known_hosts'), short);
  });
}
