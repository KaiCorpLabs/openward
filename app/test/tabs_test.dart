import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/tabs/close_guard.dart' as guard;
import 'package:vaelik/tabs/tabs.dart';

import 'address_fake.dart';
import 'fakes.dart';
import 'lock_fakes.dart' show hostView;

void main() {
  setUpAll(initAddresses);

  late FakeVaelik app;
  late ProviderContainer container;
  late TabsNotifier tabs;
  late TabsState Function() state;
  late SettingsNotifier settings;

  setUp(() {
    app = FakeVaelik();
    container = fakeContainer(app);
    tabs = container.read(tabsProvider.notifier);
    state = () => container.read(tabsProvider);
    settings = container.read(settingsProvider.notifier);
  });

  List<String> kinds() => [
    for (final t in state().tabs)
      switch (t) {
        PageTab(:final page) => page.name,
        SessionTab(:final controller) => controller?.label ?? '?',
        SftpTab(:final controller) => 'sftp ${controller.label}',
      },
  ];

  /// A tab connected to the address `name`, in front.
  SessionTab open(String name) {
    tabs.openAddress(QuickTarget.parse(name)!);
    return state().current! as SessionTab;
  }

  /// Splits the active pane of the front tab, with `name` in the new one.
  Pane beside(String name, [Axis axis = Axis.horizontal]) {
    final tab = state().current! as SessionTab;
    tabs.split(axis);
    final pane = tab.panes.active;
    tabs.fillPane(tab, pane, target: QuickTarget.parse(name));
    return pane;
  }

  /// What is in each pane, `?` for one that asks.
  List<String> inPanes(SessionTab tab) => [
    for (final p in tab.panes.leaves) p.controller?.label ?? '?',
  ];

  testWidgets('a page opens once; selecting and going round wraps', (
    tester,
  ) async {
    tabs.openPage(PageKind.settings);
    tabs.openPage(PageKind.keys);
    tabs.openPage(PageKind.settings);
    expect(kinds(), ['settings', 'keys']);
    expect(state().active, 0, reason: 'the open one comes to front');
    tabs.cycle(-1);
    expect(state().active, 1);
    tabs.cycle(1);
    expect(state().active, 0);
    tabs.select(7);
    expect(state().active, 0, reason: 'no such tab');
  });

  testWidgets('sessions start their connection; renamed, and back to '
      'their name', (tester) async {
    tabs.openLocal();
    tabs.openAddress(QuickTarget.parse('deploy@db.example.com:2222')!);
    expect(app.calls, ['local', 'connect db.example.com']);
    expect(state().active, 1);
    final c = state().current! as SessionTab;
    var told = 0;
    c.controller!.addListener(() => told++);
    tabs.rename(1, '  base de datos ');
    expect(told, 1, reason: 'wherever its name is shown hears of it');
    expect(c.controller!.customTitle, 'base de datos');
    expect(c.controller!.displayTitle, 'base de datos');
    tabs.rename(1, '   ');
    expect(c.controller!.customTitle, isNull);
  });

  testWidgets('Telnet and serial ports open as what they are', (tester) async {
    tabs.openAddress(QuickTarget.parse('telnet://sw-1')!);
    tabs.openAddress(QuickTarget.parse('serial://COM3:115200')!);
    expect(app.calls, ['connect telnet sw-1', 'serial COM3 115200 8']);
    final serial = state().current! as SessionTab;
    expect(serial.controller!.displayTitle, 'COM3', reason: 'by its name');
    expect(serial.controller!.overSsh, isFalse);
  });

  testWidgets('moved tabs keep the one in front; closed ones open again '
      'where they were going', (tester) async {
    tabs
      ..openPage(PageKind.settings)
      ..openLocal()
      ..openPage(PageKind.keys);
    final front = state().current;
    tabs.move(2, 0);
    expect(kinds().first, 'keys');
    expect(state().current, same(front));

    tabs.close(0);
    expect(kinds(), ['settings', isNot('keys')]);
    expect(tabs.canReopen, isTrue);
    tabs.reopen();
    expect(kinds().last, 'keys');

    // A session comes back as a new connection to the same place.
    final local = state().tabs.indexWhere((t) => t is SessionTab);
    tabs.close(local);
    await tester.pump();
    final before = app.sessions.length;
    tabs.reopen();
    expect(app.sessions.length, before + 1);
    expect(app.calls.last, 'local');
  });

  testWidgets('a tab closed from the start page leaves it in front', (
    tester,
  ) async {
    tabs
      ..openPage(PageKind.settings)
      ..openPage(PageKind.keys)
      ..showStart();
    tabs.close(0);
    expect(kinds(), ['keys']);
    expect(state().active, -1);
    tabs.close(0);
    expect(state().active, -1);
  });

  /// CX-116.
  testWidgets('a tab closes with its shell as the setting says: one that a '
      'signal ended did not end well', (tester) async {
    Future<bool> closes(OnExit onExit, ClosedView closed) async {
      settings.update((s) => s.copyWith(onExit: onExit));
      tabs.openAddress(QuickTarget.parse('deploy@db.example.com')!);
      app.lastEvents.add(event(SessionEventKind.closed, closed: closed));
      await tester.pump();
      // It closes after a frame, which here no widget asks for.
      tester.binding.scheduleFrame();
      await tester.pump();
      await tester.pump();
      final gone = state().tabs.isEmpty;
      if (!gone) tabs.close(0);
      await tester.pump();
      return gone;
    }

    const killed = ClosedView(signal: 'KILL');
    expect(await closes(OnExit.clean, killed), isFalse);
    expect(await closes(OnExit.always, killed), isTrue);
    expect(await closes(OnExit.never, killed), isFalse);
    // Network devices that say nothing of how it ended.
    expect(await closes(OnExit.clean, const ClosedView()), isTrue);
    expect(await closes(OnExit.clean, const ClosedView(exitCode: 0)), isTrue);
    expect(await closes(OnExit.clean, const ClosedView(exitCode: 1)), isFalse);
  });

  testWidgets('a split tab closes a pane at a time', (tester) async {
    tabs.openLocal();
    final tab = state().current! as SessionTab;
    tabs.split(Axis.horizontal);
    expect(tab.panes.isSplit, isTrue);
    // The new pane asks what to open: filled with a local shell.
    tabs.fillPane(tab, tab.panes.active);
    expect(app.calls, ['local', 'local']);
    tabs.closeCurrent();
    expect(state().tabs, hasLength(1));
    expect(tab.panes.isSplit, isFalse);
    tabs.closeCurrent();
    expect(state().tabs, isEmpty);
    await tester.pump();
  });

  testWidgets('a pane closed twice takes nothing else with it', (tester) async {
    final tab = open('a');
    final b = beside('b');
    tabs.closePane(tab, b);
    tabs.closePane(tab, b);
    expect(state().tabs, [same(tab)]);
    expect(inPanes(tab), ['a']);
    await tester.pump();
  });

  testWidgets('moving between panes: with one maximized, the next one is, and '
      'it is the one that closes', (tester) async {
    final tab = open('a');
    final a = tab.panes.active;
    final b = beside('b');
    tabs.focusPane(AxisDirection.right);
    expect(tab.panes.active, same(b), reason: 'there is none there');
    tabs
      ..toggleMaximize()
      ..focusPane(AxisDirection.left);
    expect(tab.panes.active, same(a));
    expect(tab.panes.maximized, same(a));
    tabs.closeCurrent();
    expect(inPanes(tab), ['b']);
    expect(tab.panes.maximized, isNull);

    tabs
      ..openPage(PageKind.keys)
      ..focusPane(AxisDirection.left);
    expect(kinds(), ['b', 'keys']);
  });

  testWidgets('who watches the tabs hears that a pane is maximized', (
    tester,
  ) async {
    final tab = open('a');
    beside('b');
    var told = 0;
    container.listen(tabsProvider, (_, _) => told++);
    tabs.toggleMaximize();
    await tester.pump();
    expect(tab.panes.maximized, isNotNull);
    expect(told, 1);
  });

  testWidgets('the active pane of the front tab grows', (tester) async {
    final tab = open('a');
    beside('b');
    tabs.growPane(0.1);
    final split = tab.panes.root as PaneSplit;
    expect(split.ratio, closeTo(0.4, 1e-9));
    tabs
      ..openPage(PageKind.keys)
      ..growPane(0.1);
    expect(split.ratio, closeTo(0.4, 1e-9), reason: 'a page has no panes');
  });

  testWidgets('a duplicate goes right after its tab, in front', (tester) async {
    final tab = open('a');
    tabs.openPage(PageKind.keys);
    tabs.duplicate(1);
    expect(kinds(), ['a', 'keys'], reason: 'a page opens once');
    tabs.duplicate(0);
    expect(kinds(), ['a', 'a', 'keys']);
    expect(state().active, 1);
    expect(app.calls, ['connect a', 'connect a']);

    // Of a split tab, the active pane; the first one if that one asks.
    tabs.select(0);
    beside('b');
    tabs.duplicate(0);
    expect(kinds(), ['b', 'b', 'a', 'keys']);
    tabs
      ..select(0)
      ..split(Axis.vertical)
      ..duplicate(0);
    expect(inPanes(tab), ['a', 'b', '?']);
    expect(kinds(), ['?', 'a', 'b', 'a', 'keys']);
  });

  testWidgets('a pane dropped goes where it says, in its tab or in another', (
    tester,
  ) async {
    final target = open('c');
    final c = target.panes.active;
    final from = open('a');
    final a = from.panes.active;
    final b = beside('b');
    final calls = app.calls.length;

    tabs.dropPane(from, b, from, b, DropSide.left);
    expect(inPanes(from), ['a', 'b'], reason: 'onto itself');
    tabs.dropPane(from, a, from, b, DropSide.right);
    expect(inPanes(from), ['b', 'a']);
    expect(from.panes.active, same(a));

    tabs.dropPane(from, b, target, c, DropSide.top);
    expect(inPanes(from), ['a']);
    expect(inPanes(target), ['b', 'c']);
    expect((target.panes.root as PaneSplit).axis, Axis.vertical);
    expect(target.panes.active, same(b));
    expect(state().current, same(target));

    // Alone in its tab, this one goes with it.
    tabs.dropPane(from, a, from, a, DropSide.left);
    expect(state().tabs, hasLength(2));
    tabs.dropPane(from, a, target, c, DropSide.right);
    expect(state().tabs, [same(target)]);
    expect(inPanes(target), ['b', 'c', 'a']);
    expect(app.calls, hasLength(calls), reason: 'nothing connects again');
    await tester.pump();
    expect(app.sessions.any((s) => s.closed || s.isDisposed), isFalse);
  });

  testWidgets('a host dropped on the bar opens in that gap', (tester) async {
    tabs
      ..openPage(PageKind.settings)
      ..openPage(PageKind.keys)
      ..openHostAt(hostView('web'), 0);
    expect(kinds(), ['web-1', 'settings', 'keys']);
    expect(state().active, 0);
    tabs.openHostAt(hostView('db'), 3);
    expect(kinds(), ['web-1', 'settings', 'keys', 'db-1']);
    expect(state().active, 3);
  });

  testWidgets('a host dropped on a pane connects beside it', (tester) async {
    final tab = open('a');
    final a = tab.panes.active;
    beside('b');
    tabs
      ..toggleMaximize()
      ..dropHost(hostView('web'), tab, a, DropSide.bottom);
    expect(inPanes(tab), ['a', 'web-1', 'b']);
    expect(tab.controller!.label, 'web-1');
    expect(tab.panes.maximized, isNull);
    expect(app.calls.last, 'connect web');
  });

  testWidgets('a pane leaves for a tab of its own', (tester) async {
    final tab = open('a');
    final a = tab.panes.active;
    final b = beside('b');
    tabs
      ..openPage(PageKind.keys)
      ..moveToNewTab(tab, b);
    expect(kinds(), ['a', 'b', 'keys'], reason: 'right after the one it left');
    expect(state().active, 1);
    tabs.moveToNewTab(tab, a);
    expect(kinds(), ['a', 'b', 'keys'], reason: 'it has one already');

    tabs.select(0);
    final c = beside('c');
    tabs.detachPane(tab, c, 99);
    expect(kinds(), ['a', 'b', 'keys', 'c'], reason: 'past the end, the end');
    expect(state().active, 3);
  });

  testWidgets('a tab separates into one for each pane, the active one in '
      'place', (tester) async {
    final tab = open('a');
    final b = beside('b');
    beside('c');
    tabs
      ..openPage(PageKind.keys)
      ..select(0);
    tab.panes.focus(b);
    tabs
      ..toggleMaximize()
      ..separate(0);
    expect(kinds(), ['b', 'a', 'c', 'keys']);
    expect(state().current, same(tab));
    expect(tab.panes.maximized, isNull);
    tabs
      ..separate(0)
      ..separate(3);
    expect(state().tabs, hasLength(4), reason: 'nothing to separate');
  });

  testWidgets('closing the others leaves one', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    tabs.openPage(PageKind.settings);
    final keep = open('a');
    open('b');
    tabs.openPage(PageKind.keys);
    await guard.closeOtherTabs(context, 1);
    expect(state().tabs, [same(keep)]);
    expect(state().active, 0);
    await tester.pump();
  });

  testWidgets('a split tab comes back laid out as it was', (tester) async {
    final tab = open('a');
    final b = beside('b');
    tabs.split(Axis.vertical);
    tab.panes
      ..resize(tab.panes.root as PaneSplit, 0.3)
      ..focus(b);
    tabs.close(0);
    await tester.pump();
    app.calls.clear();

    tabs.reopen();
    final again = state().current! as SessionTab;
    expect(inPanes(again), ['a', 'b', '?']);
    final root = again.panes.root as PaneSplit;
    expect((root.axis, root.ratio), (Axis.horizontal, 0.3));
    expect((root.second as PaneSplit).axis, Axis.vertical);
    expect(again.controller!.label, 'b');
    expect(app.calls, ['connect a', 'connect b']);
  });

  testWidgets('only the last twenty closed tabs open again', (tester) async {
    tabs
      ..openPage(PageKind.keys)
      ..close(0);
    for (var i = 0; i < 20; i++) {
      tabs
        ..openPage(PageKind.settings)
        ..close(0);
    }
    for (var i = 0; i < 20; i++) {
      expect(tabs.canReopen, isTrue);
      tabs.reopen();
    }
    expect(tabs.canReopen, isFalse);
    expect(kinds(), ['settings'], reason: 'the first one closed is forgotten');
  });

  testWidgets('a tab joins another: its active pane keeps the keyboard, and '
      'none receives a broadcast until it is let in', (tester) async {
    final target = open('a');
    final a = target.panes.active;
    tabs.split(Axis.horizontal);
    final asks = target.panes.active;
    tabs.toggleBroadcast();
    final other = open('x');
    final y = beside('y');
    final third = open('z');
    tabs.openPage(PageKind.keys);
    final page = state().current!;
    final calls = app.calls.length;

    tabs
      ..bringTab(page, target, asks)
      ..bringTab(target, target, asks)
      ..dropTab(page, target, a, DropSide.left)
      ..dropTab(target, target, a, DropSide.left);
    expect(inPanes(target), ['a', '?'], reason: 'not a page, nor itself');
    expect(state().tabs, hasLength(4));

    tabs.bringTab(other, target, asks);
    expect(inPanes(target), ['a', 'x', 'y']);
    expect(target.panes.active, same(y));
    expect(state().current, same(target));
    tabs.dropTab(third, target, a, DropSide.left);
    expect(inPanes(target), ['z', 'a', 'x', 'y']);
    expect(target.controller!.label, 'z');
    expect(state().tabs, [same(target), same(page)]);
    expect(app.calls, hasLength(calls), reason: 'nothing connects again');

    expect(target.panes.broadcast, isTrue);
    expect(target.panes.leaves.where(target.panes.receives), [same(a)]);
  });

  testWidgets('panes swap places across splits', (tester) async {
    final tab = open('a');
    final a = tab.panes.active;
    tabs.swapPane(tab, a);
    expect(inPanes(tab), ['a'], reason: 'with nobody to swap with');
    beside('b');
    beside('c', Axis.vertical);
    tabs.swapPane(tab, a);
    expect(inPanes(tab), ['b', 'a', 'c']);
    final root = tab.panes.root as PaneSplit;
    expect(root.second, isA<PaneSplit>());
    expect(tab.controller!.label, 'c', reason: 'the keyboard stays');
  });

  testWidgets('the same again in a new pane: the host, the address or a local '
      'shell', (tester) async {
    app.hostList = [hostView('web')];
    String same(void Function() first) {
      first();
      final tab = state().current! as SessionTab;
      tabs.split(Axis.horizontal);
      tabs.fillSame(tab, tab.panes.active);
      return app.calls.last;
    }

    expect(same(() => tabs.openHost(hostView('web'))), 'connect web');
    expect(same(() => open('ops@b')), 'connect b');
    expect(same(tabs.openLocal), 'local');

    // Its host was deleted meanwhile.
    app.hostList = [];
    container.read(libraryProvider.notifier).refresh();
    expect(same(() => tabs.openHost(hostView('web'))), 'local');
  });

  testWidgets('a pane asks again what to open, and its session goes on in the '
      'next tab', (tester) async {
    final tab = open('a');
    final b = beside('b');
    final session = b.controller;
    tabs.openPage(PageKind.keys);
    tabs.select(0);
    var told = 0;
    tab.panes.addListener(() => told++);
    tabs.openOtherHere(tab, b);
    expect(told, 1, reason: 'it had the keyboard, and it is drawn again');
    expect(inPanes(tab), ['a', '?']);
    expect(kinds(), ['?', 'b', 'keys']);
    expect((state().tabs[1] as SessionTab).controller, same(session));
    expect(state().current, same(tab));
  });

  for (final others in [1, 2]) {
    testWidgets('a pane that closed on its own does nothing more, with '
        '$others left', (tester) async {
      final target = open('x');
      final x = target.panes.active;
      final tab = open('a');
      final a = tab.panes.active;
      final b = beside('b');
      if (others == 2) beside('c');
      final left = inPanes(tab).sublist(1);
      // Its shell ended with its menu open, or while it was dragged.
      tabs.closePane(tab, a);
      final calls = app.calls.length;
      tabs
        ..openOtherHere(tab, a)
        ..moveToNewTab(tab, a)
        ..detachPane(tab, a, 0)
        ..focusPaneOf(tab, a)
        ..splitAround(tab, a, DropSide.left)
        ..dropPane(tab, a, tab, b, DropSide.right)
        ..dropPane(tab, a, target, x, DropSide.left)
        // Nor does it take anything in.
        ..dropPane(target, x, tab, a, DropSide.left)
        ..dropTab(target, tab, a, DropSide.left)
        ..dropHost(hostView('web'), tab, a, DropSide.left);
      expect(state().tabs, [same(target), same(tab)]);
      expect(inPanes(target), ['x']);
      expect(inPanes(tab), left);
      expect(app.calls, hasLength(calls));
      expect(tab.panes.leaves, contains(tab.panes.active));
      expect(tab.panes.neighbor(AxisDirection.right), isNull);
      tabs.split(Axis.vertical);
      expect(inPanes(tab), [...left, '?']);
      // After a frame, which here no widget asks for.
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(a.controller!.session.isDisposed, isTrue);
      expect(b.controller!.session.isDisposed, isFalse);
    });
  }

  testWidgets('a pane that moves in its tab goes on in the broadcast as it '
      'was; one that comes in waits to be let in', (tester) async {
    final other = open('x');
    final x = other.panes.active;
    final tab = open('a');
    final a = tab.panes.active;
    final b = beside('b');
    final panes = tab.panes..setBroadcast(true);
    tabs.dropPane(tab, a, tab, b, DropSide.bottom);
    expect(inPanes(tab), ['b', 'a']);
    expect(panes.broadcast, isTrue);
    expect(panes.leaves.where(panes.receives), [b, a]);

    final c = beside('c');
    panes.setReceives(c, false);
    tabs
      ..dropPane(tab, a, tab, c, DropSide.right)
      ..dropPane(tab, c, tab, b, DropSide.left);
    expect(inPanes(tab), ['c', 'b', 'a']);
    expect(panes.leaves.where(panes.receives), [b, a]);

    tabs.dropPane(other, x, tab, a, DropSide.right);
    expect(inPanes(tab), ['c', 'b', 'a', 'x']);
    expect(panes.leaves.where(panes.receives), [b, a]);
    await tester.pump();
  });

  testWidgets('a session is renamed though another pane is the active one, and '
      'not once it is gone', (tester) async {
    final tab = open('a');
    final a = tab.panes.active.controller!;
    final b = beside('b');
    tabs.renameSession(a, ' one ');
    expect(a.customTitle, 'one');
    expect(b.controller!.customTitle, isNull);
    tabs
      ..closeSession(a)
      ..renameSession(a, 'two');
    expect(a.customTitle, 'one');
    expect(b.controller!.customTitle, isNull);
    await tester.pump();
  });
}
