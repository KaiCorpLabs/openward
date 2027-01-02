// What changes an identity: each one asks the core for that and nothing
// else, and once it is done the list has it, with no screen saying so.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/identities/identities.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'fakes.dart';

const _spec = IdentitySpec(label: 'deploy', user: 'ana');

IdentityView _identity(String id, int rev) => IdentityView(
  id: id,
  rev: BigInt.from(rev),
  spec: _spec,
  keys: const [],
  groups: const [],
  hosts: const [],
  chooserIds: const [],
  hostCount: 0,
);

class _Core extends FakeVaelik {
  _Core() {
    security = securityView(VaultPhase.unlocked);
  }

  final asked = <String>[];

  /// What the next change ends with, made or not.
  VaultError? fails;

  /// Goes up with each change, and the list says it.
  int version = 0;

  T _changed<T>(String what, T answer) {
    asked.add(what);
    version++;
    tellChange();
    if (fails case final failure?) throw failure;
    return answer;
  }

  IdentityView _view(String id) => _identity(id, version);

  @override
  Future<List<IdentityView>> identities() async {
    count('identities');
    return [_view('i')];
  }

  @override
  Future<IdentityView> identity({required String id}) async => _view(id);

  @override
  List<IdentityUseRow> identityUse({
    required String identityId,
    required List<String> choosers,
  }) {
    asked.add('who $identityId $choosers');
    return const [];
  }

  @override
  Future<String> createIdentity({required IdentitySpec spec}) async =>
      _changed('create ${spec.label}', 'new');

  @override
  Future<BigInt> updateIdentity({
    required String id,
    required BigInt rev,
    required IdentitySpec spec,
    IdentitySpec? base,
  }) async => _changed(
    'update $id $rev ${base?.label} to ${spec.label}',
    rev + BigInt.one,
  );

  @override
  Future<int> useIdentity({
    required String identityId,
    required List<String> choosers,
  }) async => _changed('use $identityId $choosers', choosers.length);

  @override
  Future<void> delete({required String id}) async =>
      _changed('delete $id', null);
}

void main() {
  late _Core core;
  late ProviderContainer container;
  late IdentitiesRepository identities;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
    identities = container.read(identitiesRepositoryProvider);
  });

  /// By what the core is asked: the change, and what it answers.
  final changes = <String, (Future<Object?> Function(), Object?)>{
    'create deploy': (() => identities.create(_spec), 'new'),
    'update i 4 deploy to ops': (
      () => identities.update(
        _identity('i', 4),
        const IdentitySpec(label: 'ops'),
      ),
      anything,
    ),
    'use i [h, g]': (() => identities.use('i', ['h', 'g']), 2),
    'delete i': (() => identities.delete('i'), null),
  };

  for (final MapEntry(key: what, value: (change, answer)) in changes.entries) {
    /// The version the list shows, as a page that stays open.
    Future<int> shown() async =>
        (await container.read(identitiesProvider.future)).single.rev.toInt();

    test('$what: done, and read once', () async {
      container.listen(identitiesProvider, (_, _) {});
      expect(await shown(), 0);
      core.counts.clear();
      expect(await change(), answer);
      expect(core.asked, [what]);
      expect(await shown(), 1);
      expect(core.counts['identities'], 1);
    });

    test('$what: what failed is said, and read too', () async {
      container.listen(identitiesProvider, (_, _) {});
      expect(await shown(), 0);
      const failure = VaultError(kind: VaultErrorKind.locked, message: 'x');
      core.fails = failure;
      await expectLater(change(), throwsA(same(failure)));
      expect(await shown(), 1, reason: 'part of it may be done');
    });
  }

  test('asking for it, or for one of them, does not read them all', () async {
    expect((await identities.identity('one')).id, 'one');
    expect(identities.identityUse('i', ['h']), isEmpty);
    expect(core.asked, ['who i [h]']);
    expect(core.counts['identities'], isNull);
  });

  test('locked, who uses it is not known, and the core is not asked', () {
    core.security = securityView(VaultPhase.locked);
    expect(identities.identityUse('i', ['h']), isNull);
    expect(core.asked, isEmpty);
  });
}
