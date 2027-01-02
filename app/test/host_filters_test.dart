// The filters of the «Hosts» page without the page: what they leave, in
// which order, and the pills that turn them on.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/library.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/filters.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'lock_fakes.dart';
import 'phone.dart';

const _live = EnvironmentView(name: 'live', short: 'live', color: 'red');
const _debian = SystemView(
  code: 'deb',
  name: 'Debian 12',
  kind: SystemKind.osRelease,
  evidence: '',
);

HostView _host(
  String id, {
  String? group,
  List<String> tags = const [],
  int? favorite,
  EnvironmentView? env,
  SystemView? system,
}) => HostView(
  id: id,
  label: id,
  address: '10.0.0.1',
  groupId: group,
  tags: tags,
  user: 'deploy',
  port: 22,
  environment: env,
  system: system,
  favorite: favorite,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

void main() {
  late HostFilters filters;
  setUp(() => filters = HostFilters());
  tearDown(() => filters.dispose());

  /// Each section: its group, how deep, how many, whether it is open, and
  /// its hosts.
  List<String> shown(Library library, {Set<String> folded = const {}}) => [
    for (final s in filters.sections(library, folded: folded))
      '${s.group?.name ?? '-'} ${s.depth} ${s.count} '
          '${s.open ? 'open' : 'folded'} ${s.hosts.map((h) => h.id).toList()}',
  ];

  group('the sections', () {
    final library = Library(
      groups: const [
        GroupView(id: 'prod', name: 'prod'),
        GroupView(id: 'eu', name: 'eu', parentId: 'prod'),
        GroupView(id: 'old', name: 'old'),
      ],
      hosts: [
        _host('lab'),
        _host('db', group: 'eu', tags: ['pg']),
        _host('web', group: 'prod'),
      ],
    );

    test('go by groups, each before those in it, and then the loose ones', () {
      expect(filters.active, isFalse);
      expect(shown(library), [
        'prod 0 2 open [web]',
        'eu 1 1 open [db]',
        'old 0 0 open []',
        '- 0 1 open [lab]',
      ]);
    });

    test('a folded group counts what is in it, and a filter opens it', () {
      expect(shown(library, folded: {'prod'}), [
        'prod 0 2 folded []',
        'old 0 0 open []',
        '- 0 1 open [lab]',
      ]);
      filters.tags.add('pg');
      expect(filters.active, isTrue);
      expect(shown(library, folded: {'prod'}), [
        'prod 0 1 open []',
        'eu 1 1 open [db]',
      ]);
      filters.clear();
      expect(shown(library, folded: {'prod'}).first, 'prod 0 2 folded []');
    });
  });

  test('Enter goes to the host called so before the first in sight, and only '
      'to one that is', () {
    final library = Library(
      groups: const [],
      hosts: [
        _host('db-old', tags: ['x']),
        _host('db'),
      ],
    );
    expect(filters.found(library), isNull, reason: 'nothing typed');
    filters.query.text = 'd';
    expect(filters.found(library)?.id, 'db-old');
    filters.query.text = 'db';
    expect(filters.found(library)?.id, 'db');
    filters.tags.add('x');
    expect(filters.found(library)?.id, 'db-old');
    filters.query.text = 'nas';
    expect(filters.found(library), isNull);
  });

  test('those that no host has any more go, and what is typed stays', () {
    final all = [
      _host('web', tags: ['api'], env: _live, system: _debian, favorite: 0),
      _host('lab'),
    ];
    void on() {
      filters
        ..query.text = 'lab'
        ..env = 'live'
        ..favorites = true
        ..tags.add('api')
        ..systems.addAll(['deb', '?']);
    }

    on();
    filters.prune(Library(groups: const [], hosts: all));
    expect(filters.env, 'live');
    expect(filters.favorites, isTrue);
    expect(filters.tags, {'api'});
    expect(filters.systems, {'deb', '?'});

    // «Unknown» alone goes too: with no system known it has no pill.
    filters.prune(Library(groups: const [], hosts: [all.last]));
    expect(filters.env, isNull);
    expect(filters.favorites, isFalse);
    expect(filters.tags, isEmpty);
    expect(filters.systems, isEmpty);
    expect(filters.query.text, 'lab');
  });

  group('the pills', () {
    setUpAll(initPhone);

    testWidgets('a tag that is on is in sight among too many, and the rest are '
        'asked for', (tester) async {
      Device.debugMobile = false;
      String tag(int i) => 't${'$i'.padLeft(3, '0')}';
      Finder pill(int i) => find.byKey(ValueKey('hosts.filter.tag.${tag(i)}'));
      final library = Library(
        groups: const [],
        hosts: [
          for (var i = 0; i < 150; i++) _host('h$i', tags: [tag(i)]),
        ],
      );
      filters.tags.add(tag(100));
      List<String>? asked;
      await startPhone(
        tester,
        phoneContainer(LockCore()),
        size: const Size(1170, 780),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => FilterBar(
              library: library,
              filters: filters,
              update: setState,
              onMoreTags: (tags) => asked = [for (final t in tags) t.key],
            ),
          ),
        ),
      );
      expect(pill(11), findsOneWidget);
      expect(pill(12), findsNothing);
      expect(pill(100), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hosts.filter.tags.more')));
      expect(asked, hasLength(150));

      await tester.tap(pill(0));
      await tester.pump();
      expect(filters.tags, {tag(0), tag(100)});
      // Off, it is one of the rest again.
      await tester.tap(pill(100));
      await tester.pump();
      expect(filters.tags, {tag(0)});
      expect(pill(100), findsNothing);
      await endPhone(tester);
    });
  });
}
