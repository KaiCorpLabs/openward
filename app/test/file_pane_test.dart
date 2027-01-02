// The pieces of a side of an SFTP tab, each without the panel around it:
// its actions, its path, its rows and columns, its keys, and the lines that
// tell of what goes on. `sftp_keys_test.dart` has them all together.

import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/sftp/file_pane_actions.dart';
import 'package:vaelik/sftp/file_pane_keys.dart';
import 'package:vaelik/sftp/file_pane_path.dart';
import 'package:vaelik/sftp/file_pane_rows.dart';
import 'package:vaelik/sftp/sftp_controller.dart';
import 'package:vaelik/sftp/status_bars.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/frb_generated.dart';

import 'fakes.dart';
import 'sftp_fakes.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  late SftpVaelik app;
  late SftpController c;
  late FilePaneActions actions;
  late FilePanePath path;
  late FilePaneRows rows;
  late FilePaneKeys keys;
  late PaneFocus places;

  /// Something else that takes the keyboard.
  late FocusNode beside;

  /// Where the menu was asked for, and of what.
  late List<(Offset, String?)> menus;
  late int cleared;

  /// The pieces of `side`, with nothing on view but `child`. The server has
  /// a folder, `sub`, and two files.
  Future<void> bench(
    WidgetTester tester, {
    Side side = Side.remote,
    bool connected = true,
    Widget Function()? child,
  }) async {
    app = SftpVaelik()
      ..server.write('/home/demo/sub/in.txt', 'x')
      ..server.write('/home/demo/there.txt', 'x')
      ..server.write('/home/demo/two.txt', 'x');
    final container = fakeContainer(app);
    c = openSftpTab(container);
    places = PaneFocus();
    beside = FocusNode(debugLabel: 'beside');
    menus = [];
    cleared = 0;
    var made = false;
    await tester.pumpWidget(
      sftpApp(
        container,
        Consumer(
          builder: (context, ref, _) {
            if (!made) {
              made = true;
              actions = FilePaneActions(ref, c, side);
              path = FilePanePath(actions, places.list);
              rows = FilePaneRows(
                actions,
                places.list,
                menu: (at, e) async => menus.add((at, e?.name)),
              );
              keys = FilePaneKeys(
                actions,
                path,
                rows,
                places: places,
                filterFocus: FocusNode(),
                onCleared: () => cleared++,
              );
            }
            return Column(
              children: [
                Focus(focusNode: beside, child: const SizedBox(height: 10)),
                Expanded(
                  child: Focus(
                    focusNode: places.list,
                    onKeyEvent: keys.onKey,
                    // Built again with what is listed by then.
                    child: ListenableBuilder(
                      listenable: c.pane(side),
                      builder: (_, _) => child?.call() ?? const SizedBox(),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    addTearDown(() {
      path.dispose();
      rows.dispose();
      places.dispose();
      beside.dispose();
    });
    if (connected) app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    expect(c.remote.path, connected ? '/home/demo' : '');
    expect(c.local.path, '/home/me');
  }

  FileEntry entry(String name) =>
      c.remote.entries.firstWhere((e) => e.name == name);

  group('the actions', () {
    testWidgets('copy what is selected, with a folder on each side', (
      tester,
    ) async {
      await bench(tester);
      expect(actions.canCopy, isFalse, reason: 'nothing is selected');
      c.remote.click('two.txt');
      expect(actions.canCopy, isTrue);
      c.remote.setFilter('there');
      expect(actions.canCopy, isFalse, reason: 'it does not show');
    });

    testWidgets('and not before the server answers', (tester) async {
      await bench(tester, side: Side.local, connected: false);
      c.local.click('here.txt');
      expect(actions.canCopy, isFalse);
    });

    /// What the system's sheet will answer.
    Completer<bool> sheet(WidgetTester tester) {
      const files = MethodChannel('vaelik/files');
      final answer = Completer<bool>();
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(files, (_) => answer.future);
      addTearDown(() => messenger.setMockMethodCallHandler(files, null));
      return answer;
    }

    testWidgets('tell that a file is on its way, and that it is not', (
      tester,
    ) async {
      await bench(tester, side: Side.local);
      final answer = sheet(tester);
      final told = <bool>[];
      actions.addListener(() => told.add(actions.working));
      final saving = actions.saveTo(fileEntry('here.txt'), actions.pane.folder);
      expect(told, [true]);
      answer.complete(false);
      await saving;
      expect(told, [true, false]);
    });

    testWidgets('and end in peace with the pane gone', (tester) async {
      await bench(tester, side: Side.local);
      final answer = sheet(tester);
      final saving = actions.saveTo(fileEntry('here.txt'), actions.pane.folder);
      actions.dispose();
      answer.complete(false);
      await saving;
      expect(actions.working, isFalse);
    });
  });

  group('the path', () {
    testWidgets('of a server that has not answered is not typed', (
      tester,
    ) async {
      await bench(tester, connected: false);
      path.start();
      expect(path.typing, isFalse);
    });

    testWidgets('is offered selected, and leads there', (tester) async {
      await bench(tester);
      path.start();
      expect(path.typing, isTrue);
      expect(path.text.text, '/home/demo');
      expect(path.text.selection.textInside(path.text.text), '/home/demo');
      await path.goTo('sub');
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo/sub');
      expect(path.typing, isFalse);
      expect(places.list.hasPrimaryFocus, isTrue);
    });

    testWidgets('typed anew is not closed by the answer to the one before', (
      tester,
    ) async {
      await bench(tester);
      final wait = app.server.slow['/home/demo/sub'] = Completer();
      path.start();
      final going = path.goTo('sub');
      path.start();
      wait.complete();
      await going;
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo/sub');
      expect(path.typing, isTrue);
    });

    testWidgets('that leads nowhere stays, selected', (tester) async {
      await bench(tester);
      path.start();
      path.text.text = '/nope';
      await path.goTo('/nope');
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo');
      expect(path.typing, isTrue);
      expect(path.text.selection.textInside('/nope'), '/nope');
      expect(
        [for (final a in tester.takeAnnouncements()) a.message],
        ['No existe: /nope'],
      );
    });
  });

  group('the rows', () {
    void press(String name) => rows.pointerDown(
      entry(name),
      const PointerDownEvent(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
      ),
    );

    testWidgets('open with a second press on the same one', (tester) async {
      await bench(tester);
      press('sub');
      press('two.txt');
      press('sub');
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo', reason: 'another was in between');
      expect(c.remote.selected, {'sub'});
      // However long that took, one of these is the second in a row.
      press('sub');
      press('sub');
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo/sub');
    });

    testWidgets('share a drag until something else is selected', (
      tester,
    ) async {
      await bench(tester);
      c.remote.selectAll();
      final all = rows.dragSelection();
      expect(all.paths, hasLength(3));
      expect(identical(rows.dragSelection(), all), isTrue);
      c.remote.click('two.txt');
      expect(rows.dragSelection().paths, ['/home/demo/two.txt']);
    });

    testWidgets('have their menu under them when a key asks for it', (
      tester,
    ) async {
      await bench(
        tester,
        child: () => Builder(
          builder: (context) => FileList(
            rows,
            path,
            columns: FileColumns.of(context, remote: true, width: null),
          ),
        ),
      );
      final list = tester.getRect(find.byKey(rows.area));
      rows.menuByKey();
      expect(menus.single.$1.dy, list.top);
      expect(menus.single.$2, isNull, reason: 'it is the folder\'s');
      c.remote.click('there.txt');
      await tester.pumpAndSettle();
      rows.menuByKey();
      final row = tester.getRect(
        find.byKey(const ValueKey('remote.row.there.txt')),
      );
      expect(row.top, greaterThan(list.top));
      expect(menus.last.$1.dy, row.bottom);
      expect(menus.last.$2, 'there.txt');
    });
  });

  group('the columns', () {
    late ProviderContainer container;
    setUp(() => container = fakeContainer(SftpVaelik()));

    Future<(bool, bool)> shown(
      WidgetTester tester,
      double? width, {
      bool remote = true,
      double scale = 1,
    }) async {
      late FileColumns columns;
      await tester.pumpWidget(
        sftpApp(
          container,
          MediaQuery(
            data: MediaQueryData(
              size: const Size(1200, 800),
              textScaler: TextScaler.linear(scale),
            ),
            child: Builder(
              builder: (context) {
                columns = FileColumns.of(context, remote: remote, width: width);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (columns.showsModified, columns.showsMode);
    }

    testWidgets('go one by one as the side gets narrow', (tester) async {
      expect(await shown(tester, null), (true, true));
      expect(await shown(tester, 500), (true, true));
      expect(await shown(tester, 400), (true, false));
      expect(await shown(tester, 300), (false, false));
    });

    testWidgets('and as the text grows', (tester) async {
      expect(await shown(tester, 500, scale: 2), (false, false));
    });

    testWidgets('with no permissions for this machine\'s', (tester) async {
      expect(await shown(tester, 500, remote: false), (true, false));
    });
  });

  group('the keys', () {
    /// As when the pane is built, which is in a frame: what it leaves for
    /// after it waits for one.
    Future<void> follow(WidgetTester tester) async {
      keys.followActive();
      tester.binding.scheduleFrame();
      await tester.pump();
      await tester.pump();
    }

    testWidgets('move among the files, and Esc leaves none chosen', (
      tester,
    ) async {
      await bench(tester);
      places.list.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(c.remote.cursor, 'sub');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(c.remote.selected, {'sub', 'there.txt'});
      expect(cleared, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(c.remote.selected.isEmpty, isTrue);
      expect(cleared, 1, reason: 'the pane does not tell of it');
      await tester.pumpAndSettle();
    });

    testWidgets('go to the side that becomes active, once', (tester) async {
      await bench(tester);
      beside.requestFocus();
      await tester.pump();
      await follow(tester);
      expect(beside.hasPrimaryFocus, isTrue, reason: 'it is the other side');
      c.focus(Side.remote);
      await follow(tester);
      expect(places.list.hasPrimaryFocus, isTrue);
      // Each piece of news builds the pane again.
      beside.requestFocus();
      await tester.pump();
      await follow(tester);
      expect(beside.hasPrimaryFocus, isTrue);
    });

    testWidgets('but not while a path is typed', (tester) async {
      await bench(tester);
      beside.requestFocus();
      await tester.pump();
      path.start();
      c.focus(Side.remote);
      await follow(tester);
      expect(places.list.hasFocus, isFalse);
    });
  });

  group('a task over the list', () {
    final strip = find.byKey(const ValueKey('task.deleting'));

    Future<FileTask> start(WidgetTester tester) async {
      final task = FileTask(FileTaskKind.deleting, 3);
      await tester.pumpWidget(
        sftpApp(fakeContainer(SftpVaelik()), TaskStrip(task)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(strip, findsNothing);
      return task;
    }

    testWidgets('shows if it lasts, and is told once', (tester) async {
      final task = await start(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(strip, findsOneWidget);
      expect(task.told, isTrue);
      expect(tester.takeAnnouncements(), hasLength(1));
      task.end();
      await tester.pump();
      expect(strip, findsNothing);
    });

    testWidgets('and is not seen nor told if it ends at once', (tester) async {
      final task = await start(tester);
      task.end();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(strip, findsNothing);
      expect(task.told, isFalse);
    });
  });
}
