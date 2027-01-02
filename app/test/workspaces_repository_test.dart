// What [WorkspacesRepository] asks of the core, and that what it did is on
// show by the time it answers.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/workspaces/workspaces.dart';

import 'fakes.dart';

WorkspaceSpec spec(String name) =>
    WorkspaceSpec(name: name, tabs: const [], active: 0);

WorkspaceView workspace(String id, String name) =>
    WorkspaceView(id: id, rev: BigInt.from(7), spec: spec(name), sessions: 0);

/// A core that writes down what it is asked, tells of it and then answers,
/// or fails with part of it done.
class _Core extends FakeVaelik {
  _Core() {
    workspaceList = [workspace('w1', 'old')];
  }

  VaultError? failure;

  void _wrote(String call, List<WorkspaceView> now) {
    calls.add(call);
    workspaceList = now;
    tellChange();
    if (failure case final e?) throw e;
  }

  @override
  List<WorkspaceView> workspaces() {
    count('workspaces');
    return super.workspaces();
  }

  @override
  Future<String> createWorkspace({required WorkspaceSpec spec}) async {
    _wrote('create ${spec.name}', [
      ...workspaceList,
      workspace('w2', spec.name),
    ]);
    return 'w2';
  }

  @override
  Future<BigInt> updateWorkspace({
    required String id,
    required BigInt rev,
    required WorkspaceSpec spec,
    WorkspaceSpec? base,
  }) async {
    _wrote('update $id at $rev: ${base?.name} to ${spec.name}', [
      workspace(id, spec.name),
    ]);
    return rev + BigInt.one;
  }

  @override
  Future<void> delete({required String id}) async {
    _wrote('delete $id', []);
  }

  @override
  Future<BigInt> renameWorkspace({
    required String id,
    required BigInt rev,
    required String name,
  }) async {
    _wrote('rename $id at $rev: $name', [workspace(id, name)]);
    return rev + BigInt.one;
  }
}

void main() {
  late _Core core;
  late ProviderContainer container;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
  });

  WorkspacesRepository repository() =>
      container.read(workspacesRepositoryProvider);

  /// The names on show, with no wait for the rest of a burst.
  List<String> shown() => [
    for (final v in container.read(workspacesProvider)) v.spec.name,
  ];

  test('each write asks for its own, and is on show once back', () async {
    container.listen(workspacesProvider, (_, _) {});
    expect(shown(), ['old']);
    core.counts.clear();

    expect(await repository().create(spec('new')), 'w2');
    expect(shown(), ['old', 'new']);

    await repository().update(workspace('w1', 'old'), spec('changed'));
    expect(shown(), ['changed']);

    await repository().rename(workspace('w1', 'changed'), 'renamed');
    expect(shown(), ['renamed']);

    await repository().delete('w1');
    expect(shown(), isEmpty);

    expect(core.calls, [
      'create new',
      'update w1 at 7: old to changed',
      'rename w1 at 7: renamed',
      'delete w1',
    ]);
    expect(
      core.counts['workspaces'],
      core.calls.length,
      reason: 'one read each',
    );
  });

  test('a failure comes out as it is, with what it did on show', () async {
    container.listen(workspacesProvider, (_, _) {});
    const failure = VaultError(kind: VaultErrorKind.other, message: 'half');
    core.failure = failure;
    final old = workspace('w1', 'old');
    for (final write in <Future<void> Function()>[
      () => repository().create(spec('new')),
      () => repository().update(old, spec('changed')),
      () => repository().rename(old, 'renamed'),
      () => repository().delete('gone'),
    ]) {
      await expectLater(write(), throwsA(same(failure)));
      expect(shown(), [for (final v in core.workspaceList) v.spec.name]);
    }
  });

  test('writing reads no list that nobody asked for', () async {
    await repository().update(workspace('w1', 'old'), spec('changed'));
    expect(core.calls, hasLength(1));
    expect(core.counts['workspaces'], isNull);
  });
}
