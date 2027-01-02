import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/workspaces/workspaces.dart';
import 'package:vaelik/workspaces/workspaces_page.dart';

import 'fakes.dart';
import 'phone.dart';

/// What is done to its workspaces.
class _Core extends PhoneCore {
  final names = <String>[];

  /// The names of those saved anew, and what was saved over another.
  final created = <String>[];
  final replaced = <({String id, String name, int tabs})>[];

  /// What the last of those said it had read.
  WorkspaceSpec? read;

  @override
  Future<String> createWorkspace({required WorkspaceSpec spec}) async {
    created.add(spec.name);
    tellChange();
    return 'new';
  }

  @override
  Future<BigInt> updateWorkspace({
    required String id,
    required BigInt rev,
    required WorkspaceSpec spec,
    WorkspaceSpec? base,
  }) async {
    read = base;
    replaced.add((id: id, name: spec.name, tabs: spec.tabs.length));
    tellChange();
    return rev + BigInt.one;
  }

  @override
  Future<BigInt> renameWorkspace({
    required String id,
    required BigInt rev,
    required String name,
  }) async {
    names.add(name);
    tellChange();
    return rev + BigInt.one;
  }
}

/// A saved one, of two tabs and three sessions.
WorkspaceView _saved(String id, String name) => WorkspaceView(
  id: id,
  rev: BigInt.one,
  spec: WorkspaceSpec(
    name: name,
    tabs: const [
      WorkspaceTabSpec(title: 'web', panes: []),
      WorkspaceTabSpec(title: 'db', panes: []),
    ],
    active: 0,
  ),
  sessions: 3,
);

/// The page with a local terminal open, on a desktop.
Future<void> _page(WidgetTester tester, _Core core) async {
  Device.debugMobile = false;
  final container = phoneContainer(core);
  container.read(tabsProvider.notifier).openLocal();
  await startPhone(
    tester,
    container,
    size: tablet,
    home: const Scaffold(body: WorkspacesPage()),
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Finder _key(String key) => find.byKey(ValueKey(key));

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
    await tester.tap(find.byKey(const ValueKey('workspace.menu.w')));
    await _settle(tester);
    await tester.tap(find.text('Renombrar'));
    await _settle(tester);
    final field = find.byKey(const ValueKey('workspace.rename'));
    final save = find.widgetWithText(FilledButton, 'Guardar');
    await tester.enterText(field, '  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(field, findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await tester.enterText(field, 'Locales');
    await tester.pump();
    await tester.tap(save);
    await _settle(tester);
    expect(field, findsNothing);
    expect(core.names, ['Locales']);
    await endPhone(tester);
  });

  testWidgets('the open tabs take the place of a saved one only once agreed '
      'to', (tester) async {
    final core = _Core()..workspaceList = [_saved('w', 'Guardia')];
    await _page(tester, core);
    Future<void> ask() async {
      await tester.tap(_key('workspace.menu.w'));
      await _settle(tester);
      await tester.tap(find.text('Cambiar por las pestañas abiertas'));
      await _settle(tester);
    }

    await ask();
    expect(find.text('¿Reemplazar «Guardia»?'), findsOneWidget);
    // What is lost, and what takes its place.
    expect(
      find.textContaining('Ahora guarda 2 pestañas · 3 sesiones.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('las pestañas abiertas: 1 pestaña · 1 sesión.'),
      findsOneWidget,
    );
    expect(core.replaced, isEmpty);
    await tester.tap(find.text('Cancelar'));
    await _settle(tester);
    expect(_key('workspace.replace.confirm'), findsNothing);
    expect(core.replaced, isEmpty);

    final asked = core.workspaceList.single.spec;
    await ask();
    // Renamed elsewhere while it asks: what it read is what it asked about.
    core
      ..workspaceList = [_saved('w', 'Noche')]
      ..tellChange();
    await _settle(tester);
    await tester.tap(_key('workspace.replace.confirm'));
    await _settle(tester);
    expect(core.replaced, [(id: 'w', name: 'Guardia', tabs: 1)]);
    expect(core.read, same(asked));
    expect(
      find.text('«Noche» tiene ahora las pestañas abiertas.'),
      findsOneWidget,
    );
    await endPhone(tester);
  });

  testWidgets('saved under the name of another, it asks and takes its place', (
    tester,
  ) async {
    final core = _Core()..workspaceList = [_saved('w', 'Guardia')];
    await _page(tester, core);
    await tester.tap(_key('workspaces.save'));
    await _settle(tester);
    await tester.enterText(_key('workspace.name'), ' guardia ');
    await tester.tap(_key('workspace.save'));
    await _settle(tester);
    expect(find.text('¿Reemplazar «Guardia»?'), findsOneWidget);

    // Cancelled, the name is there to change.
    await tester.tap(find.text('Cancelar').last);
    await _settle(tester);
    expect(_key('workspace.replace.confirm'), findsNothing);
    expect(find.text(' guardia '), findsOneWidget);
    expect(core.created, isEmpty);
    expect(core.replaced, isEmpty);

    await tester.tap(_key('workspace.save'));
    await _settle(tester);
    await tester.tap(_key('workspace.replace.confirm'));
    await _settle(tester);
    expect(_key('workspace.name'), findsNothing);
    expect(core.replaced, [(id: 'w', name: 'Guardia', tabs: 1)]);
    expect(core.created, isEmpty);
    expect(find.text('«Guardia» guardado.'), findsOneWidget);

    // A name of its own is saved with no question.
    await tester.tap(_key('workspaces.save'));
    await _settle(tester);
    await tester.enterText(_key('workspace.name'), ' Noche ');
    await tester.tap(_key('workspace.save'));
    await _settle(tester);
    expect(core.created, ['Noche']);
    expect(core.replaced, hasLength(1));
    await endPhone(tester);
  });

  testWidgets('renamed to a name that is taken, it says so and stays open', (
    tester,
  ) async {
    final core = _Core()
      ..workspaceList = [_saved('a', 'Guardia'), _saved('b', 'Locales')];
    await _page(tester, core);
    await tester.tap(_key('workspace.menu.a'));
    await _settle(tester);
    await tester.tap(find.text('Renombrar'));
    await _settle(tester);
    final field = _key('workspace.rename');
    final save = find.widgetWithText(FilledButton, 'Guardar');
    const taken = 'Ya hay un espacio de trabajo con ese nombre.';
    await tester.enterText(field, ' LOCALES ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(field, findsOneWidget);
    expect(find.text(taken), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(core.names, isEmpty);

    // Its own, in capitals, is not taken.
    await tester.enterText(field, 'GUARDIA');
    await tester.pump();
    expect(find.text(taken), findsNothing);
    await tester.tap(save);
    await _settle(tester);
    expect(core.names, ['GUARDIA']);
    await endPhone(tester);
  });

  testWidgets('two with the same name are told apart', (tester) async {
    final core = _Core()
      ..workspaceList = [_saved('a', 'Guardia'), _saved('b', 'Guardia')];
    await _page(tester, core);
    for (final id in ['a', 'b']) {
      expect(_key('workspace.$id'), findsOneWidget);
      expect(_key('workspace.open.$id'), findsOneWidget);
      expect(_key('workspace.menu.$id'), findsOneWidget);
    }
    await endPhone(tester);
  });

  test('of two that differ in their letter case, the one written the same', () {
    final all = [_saved('a', 'Guardia'), _saved('b', 'guardia')];
    expect(workspaceNamed(all, ' guardia ')?.id, 'b');
    expect(workspaceNamed(all, 'GUARDIA')?.id, 'a');
    expect(workspaceNamed(all, 'Guardias'), isNull);
  });
}
