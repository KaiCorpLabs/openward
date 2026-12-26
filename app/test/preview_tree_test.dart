// The preview's tree on its own: the order of its rows, what a click picks,
// and how little it reads again (UI-120).

import 'package:flutter_test/flutter_test.dart';
import 'package:openward/import/preview_tree.dart';
import 'package:openward/src/rust/api/programs.dart';

ProgramItem _group(String id, {String? parent, bool existing = false}) =>
    ProgramItem(
      id: id,
      isGroup: true,
      label: id,
      address: '',
      parent: parent,
      existing: existing,
      jumps: const [],
      tunnels: 0,
      tags: const [],
    );

ProgramItem _host(
  String id, {
  String? label,
  String? parent,
  bool existing = false,
  bool completes = false,
  int tunnels = 0,
  String? unsupported,
  List<String> jumps = const [],
  List<String>? jumpIds,
}) => ProgramItem(
  id: id,
  isGroup: false,
  label: label ?? id,
  address: '$id.example.com',
  parent: parent,
  existing: existing,
  completes: completes,
  unsupported: unsupported,
  jumps: jumps,
  jumpIds: jumpIds ?? jumps,
  tunnels: tunnels,
  tags: const [],
);

ProgramWarning _warning(
  String? item,
  String subject, [
  ProgramWarningKind kind = ProgramWarningKind.mosh,
]) => ProgramWarning(item: item, subject: subject, kind: kind, detail: '');

/// One that counts who asks where it is.
class _Counted extends ProgramItem {
  _Counted(ProgramItem i, this._asked)
    : super(
        id: i.id,
        isGroup: i.isGroup,
        label: i.label,
        address: i.address,
        parent: i.parent,
        existing: i.existing,
        jumps: i.jumps,
        tunnels: i.tunnels,
        tags: i.tags,
      );

  final void Function() _asked;

  @override
  String? get parent {
    _asked();
    return super.parent;
  }
}

void main() {
  List<String> ids(PreviewTree t, [Set<String> closed = const {}]) => [
    for (final i in t.visible(closed)) t.rows[i].item.id,
  ];
  int row(PreviewTree t, String id) =>
      t.rows.indexWhere((r) => r.item.id == id);
  ProgramItem item(PreviewTree t, String id) => t.rows[row(t, id)].item;

  test('a group, its groups and then its hosts', () {
    final t = PreviewTree([
      _group('b'),
      _group('a'),
      _group('b1', parent: 'b'),
      _host('loose'),
      _host('in-b', parent: 'b'),
      _host('in-b1', parent: 'b1'),
      _host('lost', parent: 'nowhere'),
    ]);
    expect(ids(t), ['b', 'b1', 'in-b1', 'in-b', 'a', 'loose', 'lost']);
    expect([for (final r in t.rows) r.depth], [0, 1, 2, 1, 0, 0, 0]);
    expect([for (final r in t.rows) r.parent], [-1, 0, 1, 0, -1, -1, -1]);
    final b = t.rows[0];
    expect((b.below, b.hosts, b.pickable), (3, 2, 2));
    expect((t.hosts, t.groups, t.pickable), (4, 3, 4));
    expect(ids(t, {'b1'}), ['b', 'b1', 'in-b', 'a', 'loose', 'lost']);
    expect(ids(t, {'b'}), ['b', 'a', 'loose', 'lost']);
    expect(ids(t, {'b', 'b1'}), ['b', 'a', 'loose', 'lost']);
  });

  test('two groups inside each other are shown, and once', () {
    final t = PreviewTree([
      _group('a', parent: 'b'),
      _group('b', parent: 'a'),
      _host('in-b', parent: 'b'),
      _host('loose'),
    ]);
    expect(ids(t), ['loose', 'a', 'b', 'in-b']);
    expect(t.rows[1].hosts, 1);
    expect((t.hosts, t.groups), (2, 2));
  });

  test('however deep it goes', () {
    final t = PreviewTree([
      _group('g0'),
      for (var i = 1; i < 20000; i++) _group('g$i', parent: 'g${i - 1}'),
      _host('last', parent: 'g19999'),
    ]);
    expect(t.rows.last.depth, 20000);
    expect(t.rows.first.hosts, 1);
    expect(ids(t, {'g1'}), ['g0', 'g1']);
  });

  test('a host comes with what it jumps through, and goes with it', () {
    final t = PreviewTree([
      _host('edge'),
      _host('bastion', jumps: ['edge']),
      _host('web', jumps: ['bastion']),
      _host('db', jumps: ['bastion', '192.0.2.7']),
      _host('other'),
    ]);
    expect(t.state, isTrue);
    t.pick(item(t, 'edge'), false);
    expect(t.picked, {'other'});
    expect(t.state, isNull);
    t.pick(item(t, 'web'), true);
    expect(t.picked, {'other', 'web', 'bastion', 'edge'});
    t.pick(item(t, 'web'), false);
    expect(t.picked, {'other', 'bastion', 'edge'});
    t.pickUnder(null, false);
    expect(t.picked, isEmpty);
    expect(t.state, isFalse);
  });

  test('of two hosts with one name, it goes through its own', () {
    final t = PreviewTree([
      _host('gate-1', label: 'gate'),
      _host('gate-2', label: 'gate'),
      _host('web', jumps: ['gate'], jumpIds: ['gate-2']),
    ]);
    t.pickUnder(null, false);
    t.pick(item(t, 'web'), true);
    expect(t.picked, {'web', 'gate-2'});
    expect(t.freshPicked, 2);
    t.pick(item(t, 'gate-1'), true);
    t.pick(item(t, 'gate-1'), false);
    expect(t.picked, {'web', 'gate-2'}, reason: 'not what it goes through');
    t.pick(item(t, 'gate-2'), false);
    expect(t.picked, isEmpty);
  });

  test('what is here already goes alone, and drags nothing', () {
    final t = PreviewTree([
      _host('gate', existing: true, tunnels: 2),
      _host('old', existing: true),
      _host('part', existing: true, completes: true, jumps: ['new']),
      _host('rdp', unsupported: 'rdp'),
      _host('new', jumps: ['gate', 'old', 'rdp'], tunnels: 1),
    ]);
    expect(t.picked, {'gate', 'part', 'new'});
    expect((t.fresh, t.freshPicked, t.pickable, t.tunnels), (1, 1, 3, 3));
    t.pick(item(t, 'gate'), false);
    expect(t.picked, {'part', 'new'});
    expect(t.tunnels, 1);
    t.pick(item(t, 'new'), false);
    expect(t.picked, {'part'}, reason: 'it was here before what it goes by');
    t.pick(item(t, 'new'), true);
    expect(t.picked, {'part', 'new'});
    t
      ..pickUnder(null, false)
      ..pick(item(t, 'part'), true);
    expect(t.picked, {'part'});
    expect((t.freshPicked, t.tunnels), (0, 0));
  });

  test('a group says what there is picked in it', () {
    final t = PreviewTree([
      _group('g'),
      _group('empty'),
      _group('g1', parent: 'g'),
      _host('one', parent: 'g'),
      _host('two', parent: 'g1'),
      _host('rdp', parent: 'g1', unsupported: 'rdp'),
    ]);
    expect(t.stateOf(row(t, 'g')), isTrue);
    expect(t.stateOf(row(t, 'empty')), isFalse);
    expect(t.rows[row(t, 'empty')].pickable, 0);
    t.pickUnder(row(t, 'g1'), false);
    expect(t.picked, {'one'});
    expect(t.stateOf(row(t, 'g')), isNull);
    expect(t.stateOf(row(t, 'g1')), isFalse);
    expect(t.stateOf(row(t, 'one')), isTrue);
    expect(t.stateOf(row(t, 'rdp')), isFalse);
    t.pickUnder(row(t, 'g'), true);
    expect(t.picked, {'one', 'two'});
  });

  test('it warns of what is picked, and of the whole file', () {
    final t = PreviewTree(
      [
        _group('g'),
        _group('h'),
        _host('web', parent: 'g'),
        _host('db', parent: 'h'),
        _host('old', parent: 'h', existing: true, tunnels: 1),
      ],
      [
        _warning('web', 'web'),
        _warning(null, 'file'),
        _warning('g', 'g'),
        _warning('h', 'h'),
        _warning('old', 'its tunnel'),
        _warning('gone', 'gone'),
      ],
    );
    List<String?> said() => [for (final w in t.warningsNow) w.subject];
    const all = ['web', 'file', 'g', 'h', 'its tunnel', 'gone'];
    expect(said(), all);
    expect(t.warningsOf(row(t, 'web')), 1);
    expect(t.warningsOf(row(t, 'g')), 1);
    expect(t.warningsOf(row(t, 'db')), 0);
    t.pick(item(t, 'web'), false);
    expect(said(), ['file', 'h', 'its tunnel', 'gone']);
    // With only a tunnel for a host that is here, nothing goes in its group.
    t.pick(item(t, 'db'), false);
    expect(said(), ['file', 'its tunnel', 'gone']);
    t.pickUnder(null, false);
    expect(said(), ['file', 'gone']);
    // All the others are still in the list, in their place.
    expect([for (final w in t.warnings) w.subject], all);
    expect(
      [for (var n = 0; n < all.length; n++) t.appliesNow(n)],
      [false, true, false, false, false, true],
    );
  });

  test('what cannot come is not in the list of what may change', () {
    final t = PreviewTree(
      [
        _group('g'),
        _host('rdp', parent: 'g', unsupported: 'rdp'),
        _host('old', existing: true),
        _host('web'),
      ],
      [
        _warning('rdp', 'rdp'),
        _warning('g', 'g'),
        _warning('old', 'old'),
        _warning('web', 'web'),
      ],
    );
    expect([for (final w in t.warnings) w.subject], ['web']);
    t.pickUnder(null, false);
    expect([for (final w in t.warnings) w.subject], ['web']);
    expect(t.warningsNow, isEmpty);
  });

  test('a tunnel that a host here still lacks is always said', () {
    const broken = ProgramWarningKind.brokenTunnel;
    final t = PreviewTree(
      [_host('old', existing: true), _host('new')],
      [_warning('old', 'Redis', broken), _warning('new', 'Mongo', broken)],
    );
    List<String?> said() => [for (final w in t.warningsNow) w.subject];
    expect(said(), ['Redis', 'Mongo']);
    expect(t.warningsOf(row(t, 'old')), 0);
    expect(t.warningsOf(row(t, 'new')), 1);
    t.pickUnder(null, false);
    expect(said(), ['Redis']);
  });

  test('a click does not walk the inventory again', () {
    var asked = 0;
    final t = PreviewTree([
      for (var g = 0; g < 100; g++) _Counted(_group('g$g'), () => asked++),
      for (var h = 0; h < 5000; h++)
        _Counted(_host('h$h', parent: 'g${h % 100}'), () => asked++),
    ]);
    expect(asked, lessThanOrEqualTo(2 * 5100));
    asked = 0;
    t
      ..pick(item(t, 'h7'), false)
      ..pickUnder(0, false)
      ..pickUnder(null, true)
      ..visible({'g3'});
    for (var i = 0; i < t.rows.length; i++) {
      t.stateOf(i);
    }
    expect(asked, 0);
  });

  test('everything through one bastion, off and on', () {
    final t = PreviewTree([
      _host('bastion'),
      for (var h = 0; h < 5000; h++) _host('h$h', jumps: ['bastion']),
    ]);
    t.pick(item(t, 'bastion'), false);
    expect(t.picked, isEmpty);
    t.pickUnder(null, true);
    expect(t.picked, hasLength(5001));
    t.pickUnder(null, false);
    expect(t.picked, isEmpty);
  });
}
