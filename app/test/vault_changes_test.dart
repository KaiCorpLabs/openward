// A change to the vault, told once by the core, reaches all that shows
// something of it: no screen says so, and none reads it twice.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/ssh_files.dart';
import 'package:vaelik/core/vault_changes.dart';
import 'package:vaelik/core/vault_state.dart';
import 'package:vaelik/identities/identities.dart';
import 'package:vaelik/keys/keys.dart';
import 'package:vaelik/known_hosts/known_hosts_page.dart';
import 'package:vaelik/security/credentials.dart';
import 'package:vaelik/snippets/snippets.dart';
import 'package:vaelik/src/rust/api/credentials.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tunnels/tunnels.dart';
import 'package:vaelik/welcome/whats_new.dart';
import 'package:vaelik/workspaces/workspaces.dart';

import 'fakes.dart';
import 'key_fakes.dart' show sshKey, storedPath;
import 'lock_fakes.dart';

/// One thing of each kind, all called alike, and how often each was read.
class _Core extends LockCore {
  _Core() {
    fill('before');
  }

  List<IdentityView> identityList = [];
  List<SavedCredential> credentialList = [];
  int trusted = 1;

  /// What the vault holds now, with no word of it.
  void fill(String name) {
    groupList = [];
    hostList = [hostView(name)];
    snippetList = [
      SnippetView(
        id: 's',
        rev: BigInt.one,
        spec: SnippetSpec(label: name, script: 'uptime'),
        variables: const SnippetVariables(asked: [], builtins: []),
        requiresReview: false,
      ),
    ];
    identityList = [
      IdentityView(
        id: 'i',
        rev: BigInt.one,
        spec: IdentitySpec(label: name),
        keys: const [],
        groups: const [],
        hosts: const [],
        chooserIds: const [],
        hostCount: 0,
      ),
    ];
    keyList = [sshKey(storedPath, name)];
    workspaceList = [
      WorkspaceView(
        id: 'w',
        rev: BigInt.one,
        spec: WorkspaceSpec(name: name, tabs: const [], active: 0),
        sessions: 0,
      ),
    ];
    tunnelList = [
      TunnelView(
        id: 't',
        rev: BigInt.one,
        spec: TunnelSpec(
          label: name,
          hostId: 'h',
          kind: TunnelKind.local,
          listenPort: 5433,
          destHost: 'localhost',
          destPort: 5432,
          autostart: false,
        ),
        scope: TunnelScope.loopback,
        hostLabel: 'h',
        imported: false,
        state: TunnelStateKind.closed,
        port: 0,
        connections: 0,
        outOfFiles: false,
        onConnect: false,
      ),
    ];
    credentialList = [
      SavedCredential(id: 'c', label: name, kind: CredentialKind.password),
    ];
  }

  @override
  List<SnippetView> snippetsForExecution() {
    count('snippets');
    return super.snippetsForExecution();
  }

  @override
  Future<List<IdentityView>> identities() async {
    count('identities');
    if (locked) throw lockedError;
    return identityList;
  }

  @override
  Future<List<SshKey>> keys() {
    count('keys');
    return super.keys();
  }

  @override
  List<WorkspaceView> workspaces() {
    count('workspaces');
    return super.workspaces();
  }

  @override
  List<TunnelView> tunnels() {
    count('tunnels');
    return super.tunnels();
  }

  @override
  Future<List<SavedCredential>> savedCredentials() async {
    count('credentials');
    if (locked) throw lockedError;
    return credentialList;
  }

  @override
  Future<int> knownHostCount() async => trusted;
}

/// What there is of the vault, by the name of what reads it from the core.
const _kinds = [
  'hosts',
  'snippets',
  'identities',
  'keys',
  'workspaces',
  'tunnels',
  'credentials',
];

/// All of [_kinds] the same.
Map<String, T> _each<T>(T value) => {for (final kind in _kinds) kind: value};

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  late _Core core;
  late ProviderContainer container;
  setUp(() {
    core = _Core();
    container = fakeContainer(core);
  });

  VaultChanges changes() => container.read(vaultChangesProvider.notifier);

  /// How often each was read since the counts were cleared.
  Map<String, int> reads() => {
    for (final kind in _kinds) kind: core.counts[kind] ?? 0,
  };

  /// What each of them has on hand, asked for as a screen that opens does.
  Future<Map<String, String>> shown() async => {
    'hosts': container.read(libraryProvider).hosts.single.id,
    'snippets': container.read(snippetsProvider).single.spec.label,
    'identities': (await container.read(identitiesProvider.future))
        .single
        .spec
        .label,
    'keys': (await container.read(keysProvider.future)).single.name,
    'workspaces': container.read(workspacesProvider).single.spec.name,
    'tunnels': container.read(tunnelBoardProvider).tunnels.single.spec.label,
    'credentials': (await container.read(savedCredentialsProvider.future))
        .single
        .label,
  };

  /// As screens that stay open.
  void watchAll() {
    container
      ..listen(libraryProvider, (_, _) {})
      ..listen(snippetsProvider, (_, _) {})
      ..listen(identitiesProvider, (_, _) {})
      ..listen(keysProvider, (_, _) {})
      ..listen(workspacesProvider, (_, _) {})
      ..listen(tunnelBoardProvider, (_, _) {})
      ..listen(savedCredentialsProvider, (_, _) {});
  }

  /// Past the 30 ms in which a burst is read once.
  Future<void> burst(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 40));

  testWidgets('one notice changes all that is watched, each read once', (
    tester,
  ) async {
    watchAll();
    expect(await shown(), _each('before'));
    core
      ..counts.clear()
      ..fill('after')
      ..tellChange();
    await burst(tester);
    expect(reads(), _each(1), reason: 'nobody asked for it');
    expect(await shown(), _each('after'));
    await tester.pump(const Duration(seconds: 1));
    expect(reads(), _each(1));
  });

  testWidgets('and what nobody watches then is not left behind', (
    tester,
  ) async {
    expect(await shown(), _each('before'));
    core
      ..counts.clear()
      ..fill('after')
      ..tellChange();
    await burst(tester);
    expect(await shown(), _each('after'));
    expect(reads(), _each(1));
    // Nor the next time.
    core
      ..fill('later')
      ..tellChange();
    await burst(tester);
    expect(await shown(), _each('later'));
    expect(reads(), _each(2));
  });

  testWidgets('the count of trusted keys goes with it', (tester) async {
    expect(await container.read(knownHostCountProvider.future), 1);
    core
      ..trusted = 2
      ..tellChange();
    await burst(tester);
    expect(await container.read(knownHostCountProvider.future), 2);
  });

  /// It keeps the last one who listens, and the others hear nothing.
  testWidgets('the core has a single listener', (tester) async {
    watchAll();
    await shown();
    await container.read(knownHostCountProvider.future);
    expect(core.counts['watchVault'], 1);
  });

  /// A file of ~/.ssh is nothing to the vault: who touches it says so.
  testWidgets('a file of ~/.ssh is read by the keys and the identities', (
    tester,
  ) async {
    watchAll();
    await shown();
    core
      ..counts.clear()
      ..fill('after');
    container.read(sshFilesProvider.notifier).changed();
    await tester.pump();
    expect(reads(), {..._each(0), 'keys': 1, 'identities': 1});
    expect((await container.read(keysProvider.future)).single.name, 'after');

    core
      ..counts.clear()
      ..phase(VaultPhase.locked);
    container.read(sshFilesProvider.notifier).changed();
    await tester.pump();
    expect(reads(), _each(0), reason: 'opening reads it all');
  });

  /// The list would be a bar for a moment, and lose the keyboard.
  testWidgets('the saved credentials stay on show while they are read', (
    tester,
  ) async {
    await shown();
    final seen = <AsyncValue<List<SavedCredential>>>[];
    container.listen(savedCredentialsProvider, (_, now) => seen.add(now));
    core
      ..fill('after')
      ..tellChange();
    await burst(tester);
    expect(seen.last.value?.single.label, 'after');
    expect(seen.where((s) => s.isReloading || !s.hasValue), isEmpty);
  });

  testWidgets('a burst is read once', (tester) async {
    watchAll();
    await shown();
    core.counts.clear();
    for (final name in ['one', 'two', 'three']) {
      core
        ..fill(name)
        ..tellChange();
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(reads(), _each(0), reason: 'more may come');
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads(), _each(1));
    expect(await shown(), _each('three'));
  });

  testWidgets('locked, a notice reads nothing and empties nothing; opening '
      'reads once', (tester) async {
    watchAll();
    // As the window does (`security/boundary.dart`).
    container.listen(securityProvider, (before, now) {
      if (vaultVisible(now) && !vaultVisible(before!)) changes().opened();
    });
    await shown();
    // Told as it locks: its turn comes with the vault closed.
    core
      ..counts.clear()
      ..fill('after')
      ..tellChange()
      ..phase(VaultPhase.locked);
    await burst(tester);
    core.tellChange();
    await burst(tester);
    expect(reads(), _each(0));
    expect(container.read(libraryProvider).hosts.single.id, 'before');
    expect(container.read(snippetsProvider).single.spec.label, 'before');
    expect(
      container.read(identitiesProvider).value!.single.spec.label,
      'before',
    );
    expect(container.read(keysProvider).value!.single.name, 'before');
    expect(container.read(workspacesProvider).single.spec.name, 'before');
    expect(
      container.read(tunnelBoardProvider).tunnels.single.spec.label,
      'before',
    );
    // These go: nothing but their page shows them.
    expect(container.read(savedCredentialsProvider).value, isEmpty);

    core.phase(VaultPhase.unlocked);
    await burst(tester);
    expect(reads(), _each(1));
    expect(await shown(), _each('after'));
    await tester.pump(const Duration(seconds: 1));
    expect(reads(), _each(1));
  });

  testWidgets('the window reads the hosts once as the vault opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await pumpApp(tester, core, seenNews: newsVersion);
    core.phase(VaultPhase.locked);
    await tester.pumpAndSettle();
    core
      ..counts.clear()
      ..fill('after')
      ..tellChange();
    await burst(tester);
    expect(core.counts['hosts'], isNull);
    await unlock(tester);
    expect(core.counts['hosts'], 1);
    expect(app.read(libraryProvider).hosts.single.id, 'after');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  group('a write', () {
    testWidgets('once back, what it changed has been read, and once', (
      tester,
    ) async {
      watchAll();
      await shown();
      core.counts.clear();
      final id = await changes().write(
        (app) => app.createHost(
          spec: const HostSpec(label: 'new', address: 'new.example.com'),
        ),
      );
      // With no wait for the rest of a burst.
      expect(container.read(libraryProvider).host(id)?.label, 'new');
      expect(core.counts['hosts'], 1);
      await tester.pump(const Duration(seconds: 1));
      expect(reads(), _each(1));
    });

    testWidgets('that fails leaves on show what it did get to do', (
      tester,
    ) async {
      watchAll();
      await shown();
      core.counts.clear();
      await expectLater(
        changes().write<void>((_) async {
          core
            ..fill('half')
            ..tellChange();
          throw lockedError;
        }),
        throwsA(lockedError),
      );
      expect(container.read(libraryProvider).hosts.single.id, 'half');
      await burst(tester);
      expect(await shown(), _each('half'));
      expect(reads(), _each(1));
    });

    testWidgets('that changes nothing reads nothing', (tester) async {
      watchAll();
      await shown();
      core.counts.clear();
      await changes().write((_) async {});
      await tester.pump(const Duration(seconds: 1));
      expect(reads(), _each(0));
    });

    testWidgets('that ends once the app is gone is nobody\'s', (tester) async {
      await shown();
      final saving = Completer<void>();
      final writing = changes().write((_) => saving.future);
      container.dispose();
      saving.complete();
      await writing;
      expect(tester.takeException(), isNull);
    });
  });
}
