// The identity editor over a core that is not there.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/editors.dart' show agentSocketExample;
import 'package:vaelik/identities/identity_editor.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'lock_fakes.dart';
import 'phone.dart';

class _Core extends LockCore {
  IdentitySpec? kept;

  /// What the last save said it had read.
  IdentitySpec? read;

  /// The one there is to edit.
  IdentityView? editing;
  @override
  Future<IdentityView> identity({required String id}) async => editing!;

  @override
  Future<BigInt> updateIdentity({
    required String id,
    required BigInt rev,
    required IdentitySpec spec,
    IdentitySpec? base,
  }) async {
    calls.add('update $id $rev');
    read = base;
    kept = spec;
    tellChange();
    return rev + BigInt.one;
  }

  bool deleteIdentityFails = false;
  @override
  Future<void> delete({required String id}) async {
    if (deleteIdentityFails) {
      throw const VaultError(
        kind: VaultErrorKind.storage,
        message: 'read-only',
      );
    }
    await super.delete(id: id);
  }

  @override
  Future<String> createIdentity({required IdentitySpec spec}) async {
    kept = spec;
    tellChange();
    return 'deploy';
  }

  @override
  Future<KeyView> keyInfo({
    required String path,
    required List<String> certificateFiles,
  }) async => KeyView(path: path, state: KeyStateKind.found);
}

/// «deploy», as `hosts` hosts use it.
IdentityView _identity({
  int hosts = 0,
  IdentitySpec spec = const IdentitySpec(label: 'deploy'),
}) => IdentityView(
  id: 'id1',
  rev: BigInt.from(4),
  spec: spec,
  keys: const [],
  groups: [if (hosts > 0) 'Producción'],
  hosts: const [],
  chooserIds: [if (hosts > 0) 'prod'],
  hostCount: hosts,
);

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  final path = find.byKey(const ValueKey('identity.keyPath'));

  Future<_Core> open(WidgetTester tester, {IdentityView? saved}) async {
    Device.debugMobile = false;
    final core = _Core()..editing = saved;
    late BuildContext root;
    late WidgetRef ref;
    await startPhone(
      tester,
      phoneContainer(core),
      size: const Size(1280, 1600),
      home: Scaffold(
        body: Consumer(
          builder: (context, r, _) {
            root = context;
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    unawaited(showIdentityEditor(root, ref, id: saved?.id));
    await tester.pumpAndSettle();
    return core;
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, l.save));
    await tester.pumpAndSettle();
  }

  testWidgets('saving adds the key path being typed', (tester) async {
    final core = await open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('identity.label')),
      'deploy',
    );
    await tester.enterText(path, '/srv/keys/a');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(path, '/srv/keys/b');
    await save(tester);
    expect(core.kept?.identityFiles, ['/srv/keys/a', '/srv/keys/b']);
    await endPhone(tester);
  });

  testWidgets('saved over a change of meanwhile, it says what it read', (
    tester,
  ) async {
    final opened = _identity(
      spec: const IdentitySpec(label: 'deploy', user: 'ana'),
    );
    final core = await open(tester, saved: opened);
    core
      ..editing = _identity(
        spec: const IdentitySpec(label: 'deploy', user: 'ops'),
      )
      ..tellChange();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('identity.label')),
      'deploy-1',
    );
    await save(tester);
    expect(core.calls, ['update id1 4']);
    expect(core.kept?.label, 'deploy-1');
    expect(core.read, same(opened.spec));
    await endPhone(tester);
  });

  testWidgets('what stops it from saving leaves the key in the list', (
    tester,
  ) async {
    final core = await open(tester);
    await tester.enterText(path, '/srv/keys/a');
    await save(tester);
    expect(core.kept, isNull);
    expect(find.text(l.identityNeedsName), findsOneWidget);
    expect(find.byTooltip(l.removeKey), findsOneWidget);
    expect(tester.widget<TextField>(path).controller!.text, isEmpty);
    await endPhone(tester);
  });

  testWidgets('the example of an agent socket is the host editor\'s', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text(l.agentOtherSocket));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == agentSocketExample,
      ),
      findsOneWidget,
    );
    await endPhone(tester);
  });

  final socket = find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.hintText == agentSocketExample,
  );

  testWidgets('another agent needs its socket, and is saved with it and with '
      '«only these keys»', (tester) async {
    final core = await open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('identity.label')),
      'deploy',
    );
    await tester.tap(find.text(l.agentOtherSocket));
    await tester.tap(find.byKey(const ValueKey('identity.only')));
    await tester.pumpAndSettle();
    await save(tester);
    expect(core.kept, isNull);
    expect(find.text(l.missingSocket), findsOneWidget);
    await tester.enterText(socket, ' /run/agent.sock ');
    await save(tester);
    expect(core.kept?.agent, AgentKind.socket);
    expect(core.kept?.agentSocket, '/run/agent.sock');
    expect(core.kept?.identitiesOnly, isTrue);
    await endPhone(tester);
  });

  testWidgets('with no agent, the socket that it had is not kept', (
    tester,
  ) async {
    final core = await open(
      tester,
      saved: _identity(
        spec: const IdentitySpec(
          label: 'deploy',
          user: 'ops',
          identitiesOnly: true,
          agent: AgentKind.socket,
          agentSocket: '/run/agent.sock',
        ),
      ),
    );
    expect(
      tester.widget<TextField>(socket).controller!.text,
      '/run/agent.sock',
    );
    await tester.tap(find.text(l.agentNone));
    await tester.pumpAndSettle();
    expect(socket, findsNothing);
    await save(tester);
    expect(core.calls, ['update id1 4']);
    expect(core.kept?.agent, AgentKind.off);
    expect(core.kept?.agentSocket, isEmpty);
    // The rest, as it was.
    expect(core.kept?.identitiesOnly, isTrue);
    expect(core.kept?.user, 'ops');
    await endPhone(tester);
  });

  group('deleting one', () {
    final confirm = find.byKey(const ValueKey('identity.delete.confirm'));
    final editor = find.byKey(const ValueKey('identity.label'));

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    for (final (hosts, body) in [
      (3, l.deleteIdentityBody(3)),
      (0, l.deleteIdentityUnused),
    ]) {
      testWidgets('that $hosts hosts use says so, and asks', (tester) async {
        final core = await open(tester, saved: _identity(hosts: hosts));
        await tap(tester, find.widgetWithText(TextButton, l.delete));
        expect(find.text(l.deleteIdentityTitle('deploy')), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        await tap(
          tester,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(l.cancel),
          ),
        );
        expect(core.calls, isEmpty);
        expect(editor, findsOneWidget);

        await tap(tester, find.widgetWithText(TextButton, l.delete));
        await tap(tester, confirm);
        expect(core.calls, ['delete id1']);
        expect(editor, findsNothing);
        await endPhone(tester);
      });
    }

    testWidgets('that cannot be says why in the panel, which stays', (
      tester,
    ) async {
      final core = await open(tester, saved: _identity());
      core.deleteIdentityFails = true;
      await tap(tester, find.widgetWithText(TextButton, l.delete));
      await tap(tester, confirm);
      expect(find.text(l.deleteFailed(l.errStorage)), findsOneWidget);
      expect(editor, findsOneWidget);
      await endPhone(tester);
    });
  });
}
