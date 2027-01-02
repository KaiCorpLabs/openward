// What [TunnelsRepository] asks of the core, and that what it did is on
// show by the time it answers.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tunnels/tunnels.dart';

import 'fakes.dart';
import 'lock_fakes.dart';

TunnelSpec spec(String name) => TunnelSpec(
  label: name,
  hostId: 'h',
  kind: TunnelKind.local,
  listenPort: 5433,
  destHost: 'localhost',
  destPort: 5432,
  autostart: false,
);

TunnelView tunnel(String id, String name) => TunnelView(
  id: id,
  rev: BigInt.from(7),
  spec: spec(name),
  scope: TunnelScope.loopback,
  hostLabel: 'h',
  imported: false,
  state: TunnelStateKind.closed,
  port: 0,
  connections: 0,
  outOfFiles: false,
  onConnect: false,
);

/// A core that writes down what it is asked, tells of it and then answers,
/// or fails with part of it done.
class _Core extends LockCore {
  _Core() {
    tunnelList = [tunnel('t1', 'old')];
  }

  VaultError? failure;

  void _wrote(String call, List<TunnelView> now) {
    calls.add(call);
    tunnelList = now;
    tellChange();
    if (failure case final e?) throw e;
  }

  @override
  List<TunnelView> tunnels() {
    count('tunnels');
    return super.tunnels();
  }

  @override
  Future<String> createTunnel({required TunnelSpec spec}) async {
    _wrote('create ${spec.label}', [...tunnelList, tunnel('t2', spec.label)]);
    return 't2';
  }

  @override
  Future<BigInt> updateTunnel({
    required String id,
    required BigInt rev,
    required TunnelSpec spec,
    TunnelSpec? base,
  }) async {
    _wrote('update $id at $rev: ${base?.label} to ${spec.label}', [
      tunnel(id, spec.label),
    ]);
    return rev + BigInt.one;
  }

  @override
  Future<void> delete({required String id}) async {
    _wrote('delete $id', []);
  }

  @override
  Future<void> undoDelete({required String id}) async {
    _wrote('undo delete $id', [tunnel('t1', 'old')]);
  }

  /// What keeps a port from being used.
  TunnelErrorView? problem;
  @override
  Future<TunnelErrorView?> listenProblem({
    String? listenAddress,
    required int port,
  }) async {
    calls.add('problem $listenAddress $port');
    if (failure case final e?) throw e;
    return problem;
  }

  @override
  int? freePortNear({String? listenAddress, required int port}) {
    calls.add('free $listenAddress $port');
    return port + 1;
  }
}

void main() {
  late _Core core;
  late ProviderContainer container;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
  });

  TunnelsRepository repository() => container.read(tunnelsRepositoryProvider);

  /// The names on show, with no wait for the rest of a burst.
  List<String> shown() => [
    for (final v in container.read(tunnelBoardProvider).tunnels) v.spec.label,
  ];

  test('each write asks for its own, and is on show once back', () async {
    container.listen(tunnelBoardProvider, (_, _) {});
    expect(shown(), ['old']);
    core.counts.clear();

    expect(await repository().create(spec('new')), 't2');
    expect(shown(), ['old', 'new']);

    await repository().update(tunnel('t1', 'old'), spec('changed'));
    expect(shown(), ['changed']);

    await repository().delete('t1');
    expect(shown(), isEmpty);

    await repository().undoDelete('t1');
    expect(shown(), ['old']);

    expect(core.calls, [
      'create new',
      'update t1 at 7: old to changed',
      'delete t1',
      'undo delete t1',
    ]);
    expect(core.counts['tunnels'], core.calls.length, reason: 'one read each');
  });

  test('a failure comes out as it is, with what it did on show', () async {
    container.listen(tunnelBoardProvider, (_, _) {});
    const failure = VaultError(kind: VaultErrorKind.other, message: 'half');
    core.failure = failure;
    final old = tunnel('t1', 'old');
    for (final write in <Future<void> Function()>[
      () => repository().create(spec('new')),
      () => repository().update(old, spec('changed')),
      () => repository().delete('gone'),
      () => repository().undoDelete('gone'),
    ]) {
      await expectLater(write(), throwsA(same(failure)));
      expect(shown(), [for (final v in core.tunnelList) v.spec.label]);
    }
  });

  test('writing reads no list that nobody asked for', () async {
    await repository().update(tunnel('t1', 'old'), spec('changed'));
    expect(core.calls, hasLength(1));
    expect(core.counts['tunnels'], isNull);
  });

  test('it asks about a port without writing', () async {
    const busy = TunnelErrorView(
      kind: TunnelErrorKind.portInUse,
      port: 80,
      remote: false,
      message: 'm',
    );
    core.problem = busy;
    expect(
      await repository().listenProblem(listenAddress: '0.0.0.0', port: 80),
      same(busy),
    );
    expect(repository().freePortNear(listenAddress: '0.0.0.0', port: 80), 81);
    expect(core.calls, ['problem 0.0.0.0 80', 'free 0.0.0.0 80']);
    core.failure = lockedError;
    await expectLater(
      repository().listenProblem(port: 80),
      throwsA(same(lockedError)),
    );
  });
}
