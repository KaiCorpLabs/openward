import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/workspaces/workspaces.dart';
import 'package:vaelik/workspaces/workspaces_page.dart';

import 'fakes.dart';
import 'phone.dart';

/// One workspace, and the names it is given.
class _Core extends PhoneCore {
  final names = <String>[];

  @override
  Future<BigInt> renameWorkspace({
    required String id,
    required BigInt rev,
    required String name,
  }) async {
    names.add(name);
    return rev + BigInt.one;
  }
}

void main() {
  setUpAll(initPhone);

  testWidgets('the open tabs, laid out as they are, and opened again', (
    tester,
  ) async {
    final app = FakeVaelik();
    final container = fakeContainer(app);
    final tabs = container.read(tabsProvider.notifier);
    TabsState state() => container.read(tabsProvider);

    tabs
      ..openPage(PageKind.settings)
      ..openLocal()
      ..split(Axis.vertical);
    final split = state().current! as SessionTab;
    tabs.fillPane(
      split,
      split.panes.active,
      target: QuickTarget.parse('deploy@db.example.com:2222'),
    );
    tabs.rename(1, 'db');
    tabs.openPage(PageKind.keys);

    final spec = captureWorkspace(state(), '  Producción ');
    expect(spec.name, 'Producción');
    expect(spec.tabs, hasLength(1), reason: 'pages are left out');
    final panes = spec.tabs.single.panes;
    expect(panes.map((p) => p.split?.vertical), [true, null, null]);
    expect(panes[1].target, const WorkspaceTarget());
    expect(
      panes[2].target,
      const WorkspaceTarget(
        address: 'db.example.com',
        user: 'deploy',
        port: 2222,
      ),
    );
    expect(panes.map((p) => p.active), [false, false, true]);
    expect(spec.tabs.single.title, 'db');
    expect(tabTargets(spec.tabs.single), [panes[1].target, panes[2].target]);

    // Opened again after what is open: new connections, the same layout.
    final calls = app.calls.length;
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    openWorkspace(
      ref,
      WorkspaceView(id: 'w', rev: BigInt.one, spec: spec, sessions: 2),
    );
    expect(app.calls.sublist(calls), ['local', 'connect db.example.com']);
    final opened = state().current! as SessionTab;
    expect(opened, isNot(same(split)));
    expect(opened.panes.isSplit, isTrue);
    expect(opened.panes.active.controller?.customTitle, 'db');
  });

  testWidgets('an address whose user has a colon opens there again, and not '
      'the local shell', (tester) async {
    final app = FakeVaelik();
    final container = fakeContainer(app);
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    openWorkspace(
      ref,
      WorkspaceView(
        id: 'w',
        rev: BigInt.one,
        spec: const WorkspaceSpec(
          name: 'gateways',
          tabs: [
            WorkspaceTabSpec(
              panes: [
                WorkspacePane(
                  target: WorkspaceTarget(
                    address: 'telnet://admin:web@warpgate',
                  ),
                  active: true,
                ),
              ],
            ),
          ],
          active: 0,
        ),
        sessions: 1,
      ),
    );
    expect(app.calls, ['connect telnet warpgate']);
    final target = container.read(tabsProvider).sessions.single.target!;
    expect((target.user, target.address), ('admin:web', 'warpgate'));
  });

  testWidgets('the tab in front, or the last kept one before it', (
    tester,
  ) async {
    final container = fakeContainer(FakeVaelik());
    final tabs = container.read(tabsProvider.notifier);
    TabsState state() => container.read(tabsProvider);

    tabs
      ..openPage(PageKind.settings)
      ..openLocal()
      ..openPage(PageKind.keys)
      ..openLocal();
    expect(capturedActive(state()), 1, reason: 'the second session');
    tabs.select(1);
    expect(capturedActive(state()), 0);
    // A page in front: the session before it, not the one after.
    tabs.select(2);
    expect(capturedActive(state()), 0);
    tabs.select(0);
    expect(capturedActive(state()), 0);
  });

  testWidgets('with no name, the dialog that renames stays open', (
    tester,
  ) async {
    final core = _Core()
      ..workspaceList = [
        WorkspaceView(
          id: 'w',
          rev: BigInt.one,
          spec: const WorkspaceSpec(name: 'Guardia', tabs: [], active: 0),
          sessions: 0,
        ),
      ];
    await startPhone(
      tester,
      phoneContainer(core),
      size: tablet,
      home: const Scaffold(body: WorkspacesPage()),
    );
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.tap(find.byKey(const ValueKey('workspace.menu.Guardia')));
    await settle();
    await tester.tap(find.text('Renombrar'));
    await settle();
    final field = find.byKey(const ValueKey('workspace.rename'));
    final save = find.widgetWithText(FilledButton, 'Guardar');
    await tester.enterText(field, '  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle();
    expect(field, findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await tester.enterText(field, 'Locales');
    await tester.pump();
    await tester.tap(save);
    await settle();
    expect(field, findsNothing);
    expect(core.names, ['Locales']);
    await endPhone(tester);
  });
}
