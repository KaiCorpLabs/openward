// What [HostsRepository] asks of the core, and that what it did is on show
// by the time it answers.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/library.dart';
import 'package:vaelik/src/rust/api/app.dart' show SerialPortView;
import 'package:vaelik/src/rust/api/vault.dart';

import 'fakes.dart';
import 'lock_fakes.dart' show hostView, lockedError;

final _host = HostDetail(
  id: 'web',
  rev: BigInt.from(7),
  spec: const HostSpec(label: 'web', address: 'web.example.com'),
  effective: const SettingsSpec(),
  origins: const [],
);

final _group = GroupDetail(
  id: 'prod',
  rev: BigInt.from(3),
  spec: const GroupSpec(name: 'prod', settings: SettingsSpec()),
);

const _newHost = HostSpec(label: 'new', address: 'new.example.com');
const _newGroup = GroupSpec(name: 'new', settings: SettingsSpec());

const _report = ImportReport(
  groupId: 'g',
  created: 1,
  skipped: 0,
  tunnels: 0,
  agentForwards: 0,
  warnings: [],
);

/// A core that writes down what it is asked, tells of it and then answers,
/// or fails with part of it done. Each write leaves a host called after it.
class _Core extends FakeVaelik {
  _Core() {
    groupList = [];
    hostList = [hostView('before')];
  }

  VaultError? failure;

  T _wrote<T>(String call, T answer) {
    calls.add(call);
    hostList = [hostView(call)];
    tellChange();
    if (failure case final e?) throw e;
    return answer;
  }

  @override
  HostDetail host({required String id}) {
    calls.add('host $id');
    return _host;
  }

  @override
  GroupDetail group({required String id}) {
    calls.add('group $id');
    return _group;
  }

  @override
  InheritedView inherited({
    String? groupId,
    IdentityChoice? identity,
    required String identityId,
  }) {
    calls.add('inherited $groupId ${identity?.name} "$identityId"');
    return const InheritedView(effective: SettingsSpec(), origins: []);
  }

  @override
  Future<String> createHost({required HostSpec spec}) async =>
      _wrote('create host ${spec.label}', 'h2');

  @override
  Future<BigInt> updateHost({
    required String id,
    required BigInt rev,
    required HostSpec spec,
    HostSpec? base,
  }) async => _wrote(
    'update host $id at $rev: ${base?.label} to ${spec.label}',
    rev + BigInt.one,
  );

  @override
  Future<String> createGroup({required GroupSpec spec}) async =>
      _wrote('create group ${spec.name}', 'g2');

  @override
  Future<BigInt> updateGroup({
    required String id,
    required BigInt rev,
    required GroupSpec spec,
    GroupSpec? base,
  }) async => _wrote(
    'update group $id at $rev: ${base?.name} to ${spec.name}',
    rev + BigInt.one,
  );

  @override
  Future<void> setFavorite({
    required String id,
    required bool favorite,
  }) async => _wrote('favorite $id $favorite', null);

  @override
  Future<void> orderFavorites({required List<String> ids}) async =>
      _wrote('order $ids', null);

  @override
  Future<void> delete({required String id}) async => _wrote('delete $id', null);

  @override
  Future<void> undoDelete({required String id}) async =>
      _wrote('undo delete $id', null);

  @override
  Future<bool> readOsRelease({required String id}) async =>
      _wrote('os-release $id', true);

  @override
  List<String> charsets() => const ['utf-8', 'cp437'];

  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async {
    calls.add('preview $file');
    return const [];
  }

  @override
  Future<ImportReport> importSshConfig({
    String? file,
    List<String>? only,
  }) async => _wrote('import $file $only', _report);
}

void main() {
  late _Core core;
  late ProviderContainer container;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
  });

  HostsRepository repository() => container.read(hostsRepositoryProvider);

  /// The host on show, with no wait for the rest of a burst.
  String shown() => container.read(libraryProvider).hosts.single.id;

  /// Each write, by what it has to ask of the core, and what it answers.
  final writes = <String, (Future<Object?> Function(HostsRepository), Object?)>{
    'create host new': ((r) => r.createHost(_newHost), 'h2'),
    'update host web at 7: web to new': (
      (r) => r.updateHost(_host, _newHost),
      anything,
    ),
    'create group new': ((r) => r.createGroup(_newGroup), 'g2'),
    'update group prod at 3: prod to new': (
      (r) => r.updateGroup(_group, _newGroup),
      anything,
    ),
    'favorite web true': (
      (r) => r.setFavorite('web', favorite: true),
      anything,
    ),
    'order [db, web]': ((r) => r.orderFavorites(['db', 'web']), anything),
    'delete web': ((r) => r.delete('web'), anything),
    'undo delete web': ((r) => r.undoDelete('web'), anything),
    'os-release web': ((r) => r.readOsRelease('web'), true),
    'import config [web]': (
      (r) => r.importSshConfig('config', only: ['web']),
      same(_report),
    ),
  };

  for (final MapEntry(key: call, value: (write, answer)) in writes.entries) {
    test('«$call» is on show once back, read once', () async {
      container.listen(libraryProvider, (_, _) {});
      expect(shown(), 'before');
      core.counts.clear();
      expect(await write(repository()), answer);
      expect(core.calls, [call]);
      expect(shown(), call);
      expect(core.counts['hosts'], 1);
    });

    test('«$call» that fails says why, with what it did on show', () async {
      container.listen(libraryProvider, (_, _) {});
      expect(shown(), 'before');
      core.failure = lockedError;
      await expectLater(write(repository()), throwsA(same(lockedError)));
      expect(shown(), call);
    });
  }

  test('what it reads is what the core says, and changes nothing', () async {
    expect(shown(), 'before');
    core.counts.clear();
    expect(repository().host('web'), same(_host));
    expect(repository().group('prod'), same(_group));
    repository()
      ..inherited(null)
      ..inherited('prod', identity: IdentityChoice.use, identityId: 'deploy');
    await repository().previewSshConfig('config');
    expect(repository().charsets(), ['utf-8', 'cp437']);
    core.ports = const [
      SerialPortView(path: '/dev/ttyUSB0', description: '', usb: true),
    ];
    expect(await repository().serialPorts(), core.ports);
    expect(core.calls, [
      'host web',
      'group prod',
      'inherited null null ""',
      'inherited prod use "deploy"',
      'preview config',
    ]);
    expect(core.counts['hosts'], isNull);
  });

  test('locked, it is not to be read', () async {
    expect(repository().readable, isTrue);
    await core.lockVault();
    expect(repository().readable, isFalse);
  });

  test('writing reads no list that nobody asked for', () async {
    await repository().createHost(_newHost);
    expect(core.counts['hosts'], isNull);
  });
}
