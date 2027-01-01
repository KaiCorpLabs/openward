import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/match.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/src/rust/api/vault.dart';

HostView _host(
  String id,
  String label,
  String address, {
  String user = '',
  String? group,
  List<String> tags = const [],
  SystemView? system,
}) => HostView(
  id: id,
  label: label,
  address: address,
  groupId: group,
  tags: tags,
  user: user,
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
  system: system,
);

SystemView _system(String code, [String name = '']) => SystemView(
  code: code,
  name: name,
  kind: SystemKind.values.first,
  evidence: '',
);

GroupView _group(String id, String name, {String? parent}) =>
    GroupView(id: id, name: name, parentId: parent);

void main() {
  final library = Library(
    hosts: [
      _host('1', 'web-1', '10.0.0.1', group: 'web'),
      _host('2', 'web-2', 'web-2.example.com', group: 'staging'),
      _host('3', 'db-main', 'db.prod.example.com', user: 'postgres'),
      _host('4', 'cobweb', '10.0.9.9', tags: ['legacy']),
      _host('5', 'bastion', 'jump.example.com', group: 'prod'),
    ],
    groups: [
      _group('prod', 'Producción'),
      _group('web', 'Web', parent: 'prod'),
      _group('staging', 'Pruebas'),
    ],
  );
  List<String> found(String q) => [
    for (final h in HostMatcher(q, library).filter(library.hosts)) h.label,
  ];

  test('every word somewhere in the host', () {
    // «web prod»: web-1 is in Web, under Producción; db-main's address
    // says prod but not web; web-2 is in Pruebas.
    expect(found('web prod'), ['web-1']);
    expect(found('WEB   Producción'), ['web-1']);
    expect(found('postgres'), ['db-main'], reason: 'by user');
    expect(found('legacy'), ['cobweb'], reason: 'by tag');
    expect(found('pruebas'), ['web-2'], reason: 'by group');
    expect(found('nothing here'), isEmpty);
  });

  test('ranked by where it matched: the label first, its start best', () {
    expect(found('web'), ['web-1', 'web-2', 'cobweb']);
    // The same place in each: by label.
    expect(found('example'), ['bastion', 'db-main', 'web-2']);
    // The label's letters in order, but not the address's digits.
    expect(found('bstn'), ['bastion']);
    expect(found('101'), isEmpty);
    expect(HostMatcher('  ', library).isEmpty, isTrue);
  });

  test('a group that loops is read once', () {
    final looped = Library(
      hosts: [_host('1', 'a', 'a.example.com', group: 'x')],
      groups: [
        _group('x', 'X', parent: 'y'),
        _group('y', 'Y', parent: 'x'),
      ],
    );
    expect(HostMatcher('y', looped).filter(looped.hosts), hasLength(1));
    expect(HostMatcher('z', looped).filter(looped.hosts), isEmpty);
  });

  test('matchScore: the start, a word, anywhere, then the letters', () {
    expect(matchScore('web-1', ''), 0);
    expect(matchScore('prod-web', 'web'), 1);
    expect(matchScore('cobweb', 'web'), 2);
    expect(matchScore('bastion', 'btn'), 3);
    expect(matchScore('bastion', 'nb'), isNull);
  });

  test('what was typed whole goes before what starts with it', () {
    final hosts = [
      _host('1', 'db-10', '10.0.0.50'),
      _host('2', 'db-1', '10.0.0.5'),
      _host('3', '10.0.0.5-old', '10.9.9.9'),
    ];
    for (final order in [hosts, hosts.reversed.toList()]) {
      final library = Library(hosts: order, groups: const []);
      List<String> found(String q) => [
        for (final h in HostMatcher(q, library).filter(order)) h.label,
      ];
      expect(found(' DB-1 '), ['db-1', 'db-10']);
      expect(found('10.0.0.5').first, 'db-1');
    }
    final matcher = HostMatcher('10.0.0.5', library);
    expect(matcher.isExact(hosts[0]), isFalse);
    expect(matcher.isExact(hosts[1]), isTrue);
    expect(HostMatcher('', library).isExact(_host('4', '', '')), isFalse);
  });

  test('by the system, as it is called or by its code', () {
    final hosts = [
      _host('1', 'web-1', '10.0.0.1', system: _system('deb', 'GNU 12')),
      _host('2', 'web-2', '10.0.0.2', system: _system('ubu')),
      _host('3', 'mail', '10.0.0.3', system: _system('?', 'Banner')),
      _host('4', 'nas', '10.0.0.4'),
    ];
    final library = Library(hosts: hosts, groups: const []);
    List<String> found(String q) => [
      for (final h in HostMatcher(q, library).filter(hosts)) h.label,
    ];
    expect(found('deb'), ['web-1'], reason: 'by its code');
    expect(found('gnu web'), ['web-1'], reason: 'by its name');
    expect(found('ubuntu'), ['web-2'], reason: 'without a name, its brand');
    expect(found('?'), isEmpty);
    expect(found('banner'), isEmpty, reason: 'not known');
  });

  test('tier: a start, anywhere or elsewhere, scattered letters', () {
    int? tier(String q, HostView h) => HostMatcher(q, library).tier(h);
    final h = _host(
      '9',
      'the-server-main',
      'cobweb.example.com',
      user: 'ops',
      tags: ['term-x'],
      group: 'web',
    );
    expect(tier('the', h), 0);
    expect(tier('main', h), 0);
    expect(tier('example', h), 0, reason: 'a word of the address');
    expect(tier('erve', h), 1);
    expect(tier('ops', h), 1, reason: 'the user');
    expect(tier('producción', h), 1, reason: 'a group');
    expect(tier('tsm', h), 2);
    expect(tier('term', h), 1, reason: 'whole in a tag beats scattered');
    expect(tier('the tsm', h), 2, reason: 'its weakest word');
    expect(tier('the zzz', h), isNull);
    expect(tier('', h), 0);
    expect([0, 1, 2, 3].map(matchTier), [0, 0, 1, 2]);
  });
}
