// What is done to a saved host or group from wherever it is listed: what
// deleting one says before, and the notices that take a change back.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart' show appNavigator;
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/hosts/host_actions.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tunnels/tunnels.dart';
import 'package:vaelik/ui/environment.dart' show envPresets;

import 'lock_fakes.dart';
import 'phone.dart';

class _Core extends LockCore {
  /// Why nothing can be changed.
  VaultError? failure;
  void _fail() {
    if (failure case final f?) throw f;
  }

  @override
  Future<void> delete({required String id}) async {
    _fail();
    await super.delete(id: id);
  }

  @override
  Future<void> setFavorite({required String id, required bool favorite}) async {
    _fail();
    await super.setFavorite(id: id, favorite: favorite);
  }

  @override
  Future<BigInt> updateHost({
    required String id,
    required BigInt rev,
    required HostSpec spec,
    HostSpec? base,
  }) async {
    _fail();
    return super.updateHost(id: id, rev: rev, spec: spec, base: base);
  }
}

const _diskFailed = VaultError(
  kind: VaultErrorKind.storage,
  message: 'storage: disk I/O error',
);

TunnelView _tunnel(String id, String hostId) => TunnelView(
  id: id,
  rev: BigInt.one,
  spec: TunnelSpec(
    label: id,
    hostId: hostId,
    kind: TunnelKind.local,
    listenPort: 5433,
    destHost: 'localhost',
    destPort: 5432,
    autostart: false,
  ),
  scope: TunnelScope.loopback,
  hostLabel: hostId,
  imported: false,
  state: TunnelStateKind.closed,
  port: 0,
  connections: 0,
  outOfFiles: false,
  onConnect: false,
);

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  final en = lookupAppLocalizations(const Locale('en'));
  Finder key(String k) => find.byKey(ValueKey(k));

  late _Core core;
  late ProviderContainer container;
  late HostActions actions;
  setUp(() {
    Device.debugMobile = false;
    core = _Core();
    container = phoneContainer(core);
  });

  Library library() => container.read(libraryProvider);
  HostView host(String id) => library().host(id)!;

  /// A page that keeps its actions in [actions].
  Widget page() => Scaffold(
    body: Consumer(
      builder: (context, ref, _) {
        actions = HostActions(context, ref);
        return const SizedBox();
      },
    ),
  );

  Future<void> show(WidgetTester tester, {Size size = const Size(1280, 800)}) =>
      startPhone(tester, container, size: size, home: page());

  /// Until what `action` shows is there.
  Future<void> run(WidgetTester tester, Future<void> action) async {
    unawaited(action);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  testWidgets('deleting a host says how many tunnels go, and is undone', (
    tester,
  ) async {
    core.tunnelList = [
      for (final id in ['a', 'b', 'c']) _tunnel(id, 'web'),
      _tunnel('d', 'db'),
    ];
    await show(tester);
    final board = container.read(tunnelBoardProvider);
    await run(tester, actions.delete('web', 'web-1', group: false));
    expect(find.text(es.deleteHostBody(3)), findsOneWidget);
    expect(core.calls, isEmpty);

    await tap(tester, key('host.delete.confirm'));
    expect(find.text(es.hostDeleted('web-1')), findsOneWidget);
    expect([for (final h in library().hosts) h.id], ['db']);
    expect([for (final t in board.tunnels) t.id], ['d']);

    await tap(tester, find.text(es.undo));
    expect(core.calls, ['delete web', 'undo delete web']);
    expect(host('web').groupId, 'prod');
    expect(board.ofHost('web'), hasLength(3));
    await endPhone(tester);
  });

  testWidgets('cancelled, the host stays', (tester) async {
    await show(tester);
    await run(tester, actions.delete('web', 'web-1', group: false));
    expect(find.text(es.deleteHostBody(0)), findsOneWidget);
    await tap(tester, find.text(es.cancel));
    expect(core.calls, isEmpty);
    expect(find.text(es.undo), findsNothing);
    await endPhone(tester);
  });

  testWidgets('it is undone also once the page that deleted it is gone', (
    tester,
  ) async {
    await show(tester);
    unawaited(
      appNavigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => page()),
      ),
    );
    await tester.pumpAndSettle();
    await run(tester, actions.delete('web', 'web-1', group: false));
    await tap(tester, key('host.delete.confirm'));
    appNavigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tap(tester, find.text(es.undo));
    expect(core.calls, ['delete web', 'undo delete web']);
    expect(library().host('web'), isNotNull);
    await endPhone(tester);
  });

  testWidgets('an undo that comes too late says so', (tester) async {
    await show(tester);
    await run(tester, actions.delete('web', 'web-1', group: false));
    await tap(tester, key('host.delete.confirm'));
    // Another one since, from another window.
    await core.delete(id: 'db');
    await tap(tester, find.text(es.undo));
    expect(find.text(es.saveFailed(es.errNotFound)), findsOneWidget);
    expect(library().hosts, isEmpty);
    await endPhone(tester);
  });

  testWidgets('a host that others jump through stays, and it says why', (
    tester,
  ) async {
    await show(tester);
    core.failure = const VaultError(
      kind: VaultErrorKind.inUse,
      message: 'in use',
    );
    await run(tester, actions.delete('web', 'web-1', group: false));
    await tap(tester, key('host.delete.confirm'));
    expect(find.text(es.hostInUse('web-1')), findsOneWidget);
    expect(find.text(es.undo), findsNothing);
    expect(library().host('web'), isNotNull);
    await endPhone(tester);
  });

  testWidgets('deleting a group says what its hosts lose, and is undone', (
    tester,
  ) async {
    final production = envPresets(en).first;
    core
      ..groupList = const [
        GroupView(id: 'prod', name: 'prod'),
        GroupView(id: 'eu', name: 'eu', parentId: 'prod'),
      ]
      ..hostList = [
        hostView('web', groupId: 'prod'),
        hostView('db', groupId: 'eu'),
        hostView('nas'),
      ]
      ..groupSettings['prod'] = SettingsSpec(
        user: 'deploy',
        environment: EnvironmentKind.mark,
        environmentName: production.name,
        environmentShort: production.short,
        environmentColor: production.color,
      );
    await show(tester);
    await run(tester, actions.delete('prod', 'prod', group: true));
    expect(
      find.text(
        '${es.deleteGroupBody} ${es.deleteGroupInherit(2)} '
        '${es.deleteGroupMark(es.envProduction)}',
      ),
      findsOneWidget,
    );

    await tap(tester, key('host.delete.confirm'));
    expect(find.text(es.groupDeleted('prod')), findsOneWidget);
    expect(host('web').groupId, isNull);
    expect(library().group('eu')!.parentId, isNull);

    await tap(tester, find.text(es.undo));
    expect(host('web').groupId, 'prod');
    expect(library().group('eu')!.parentId, 'prod');
    await endPhone(tester);
  });

  testWidgets('a group that sets nothing takes nothing away', (tester) async {
    await show(tester);
    await run(tester, actions.delete('prod', 'Producción', group: true));
    expect(find.text(es.deleteGroupBody), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('nor does one with no hosts in it', (tester) async {
    core
      ..hostList = [hostView('db')]
      ..groupSettings['prod'] = const SettingsSpec(user: 'deploy');
    await show(tester);
    await run(tester, actions.delete('prod', 'Producción', group: true));
    expect(find.text(es.deleteGroupBody), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('a host moved to another group goes back to its own', (
    tester,
  ) async {
    await show(tester);
    await run(tester, actions.moveToGroup(host('web'), null));
    expect(host('web').groupId, isNull);
    expect(
      find.text(es.movedToGroup('web-1', es.hostsNoGroup)),
      findsOneWidget,
    );
    await tap(tester, find.text(es.undo));
    expect(host('web').groupId, 'prod');

    // And out of any, if it was in none.
    await run(tester, actions.moveToGroup(host('db'), 'prod'));
    expect(host('db').groupId, 'prod');
    expect(find.text(es.movedToGroup('db-1', 'Producción')), findsOneWidget);
    await tap(tester, find.text(es.undo));
    expect(host('db').groupId, isNull);
    await endPhone(tester);
  });

  testWidgets('a move that cannot be undone says why', (tester) async {
    await show(tester);
    await run(tester, actions.moveToGroup(host('web'), null));
    core.failure = _diskFailed;
    await tap(tester, find.text(es.undo));
    expect(find.text(es.saveFailed(es.errStorage)), findsOneWidget);
    expect(host('web').groupId, isNull);
    await endPhone(tester);
  });

  testWidgets('a move that fails has nothing to undo', (tester) async {
    await show(tester);
    core.failure = _diskFailed;
    await run(tester, actions.moveToGroup(host('web'), null));
    expect(find.text(es.saveFailed(es.errStorage)), findsOneWidget);
    expect(find.text(es.undo), findsNothing);
    expect(host('web').groupId, 'prod');
    await endPhone(tester);
  });

  testWidgets('a star that cannot be kept says why', (tester) async {
    await show(tester);
    await run(tester, actions.toggleFavorite(host('web')));
    expect(host('web').favorite, isNotNull);
    core.failure = _diskFailed;
    await run(tester, actions.toggleFavorite(host('web')));
    expect(find.text(es.saveFailed(es.errStorage)), findsOneWidget);
    expect(host('web').favorite, isNotNull);
    await endPhone(tester);
  });

  testWidgets('a copy is made beside the host and opens in its editor', (
    tester,
  ) async {
    // Tall enough for all of it.
    await show(tester, size: const Size(1280, 4000));
    await run(tester, actions.duplicate(host('web')));
    final copy = library().hosts.last;
    expect(copy.label, es.copyOfName('web-1'));
    expect((copy.address, copy.groupId), ('web.example.com', 'prod'));
    expect(
      find.descendant(
        of: key('host.label'),
        matching: find.text(es.copyOfName('web-1')),
      ),
      findsOneWidget,
    );
    await endPhone(tester);
  });
}
