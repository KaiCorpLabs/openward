// What [SnippetsRepository] asks of the core, and that what it did is on
// show by the time it answers.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/snippets/snippets.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'fakes.dart';

SnippetSpec spec(String name) => SnippetSpec(label: name, script: 'uptime');

SnippetView snippet(String id, String name) => SnippetView(
  id: id,
  rev: BigInt.from(7),
  spec: spec(name),
  variables: const SnippetVariables(asked: [], builtins: []),
  requiresReview: false,
);

/// A core that writes down what it is asked, tells of it and then answers,
/// or fails with part of it done.
class _Core extends FakeVaelik {
  _Core() {
    snippetList = [snippet('s1', 'old')];
  }

  VaultError? failure;

  void _wrote(String call, List<SnippetView> now) {
    calls.add(call);
    snippetList = now;
    tellChange();
    if (failure case final e?) throw e;
  }

  @override
  List<SnippetView> snippetsForExecution() {
    count('snippets');
    return super.snippetsForExecution();
  }

  @override
  Future<String> createSnippet({required SnippetSpec spec}) async {
    _wrote('create ${spec.label}', [...snippetList, snippet('s2', spec.label)]);
    return 's2';
  }

  @override
  Future<BigInt> updateSnippet({
    required String id,
    required BigInt rev,
    required SnippetSpec spec,
    SnippetSpec? base,
  }) async {
    _wrote('update $id at $rev: ${base?.label} to ${spec.label}', [
      snippet(id, spec.label),
    ]);
    return rev + BigInt.one;
  }

  @override
  Future<void> delete({required String id}) async {
    _wrote('delete $id', []);
  }

  @override
  Future<void> undoDelete({required String id}) async {
    _wrote('undo delete $id', [snippet('s1', 'old')]);
  }
}

void main() {
  late _Core core;
  late ProviderContainer container;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
  });

  SnippetsRepository repository() => container.read(snippetsRepositoryProvider);

  /// The names on show, with no wait for the rest of a burst.
  List<String> shown() => [
    for (final v in container.read(snippetsProvider)) v.spec.label,
  ];

  test('each write asks for its own, and is on show once back', () async {
    container.listen(snippetsProvider, (_, _) {});
    expect(shown(), ['old']);
    core.counts.clear();

    expect(await repository().create(spec('new')), 's2');
    expect(shown(), ['old', 'new']);

    await repository().update(snippet('s1', 'old'), spec('changed'));
    expect(shown(), ['changed']);

    await repository().delete('s1');
    expect(shown(), isEmpty);

    await repository().undoDelete('s1');
    expect(shown(), ['old']);

    expect(core.calls, [
      'create new',
      'update s1 at 7: old to changed',
      'delete s1',
      'undo delete s1',
    ]);
    expect(core.counts['snippets'], core.calls.length, reason: 'one read each');
  });

  test('a failure comes out as it is, with what it did on show', () async {
    container.listen(snippetsProvider, (_, _) {});
    const failure = VaultError(kind: VaultErrorKind.other, message: 'half');
    core.failure = failure;
    final old = snippet('s1', 'old');
    for (final write in <Future<void> Function()>[
      () => repository().create(spec('new')),
      () => repository().update(old, spec('changed')),
      () => repository().delete('gone'),
      () => repository().undoDelete('gone'),
    ]) {
      await expectLater(write(), throwsA(same(failure)));
      expect(shown(), [for (final v in core.snippetList) v.spec.label]);
    }
  });

  test('writing reads no list that nobody asked for', () async {
    await repository().update(snippet('s1', 'old'), spec('changed'));
    expect(core.calls, hasLength(1));
    expect(core.counts['snippets'], isNull);
  });
}
