import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/ui/list_focus.dart';
import 'package:vaelik/ui/row_keys.dart';

void main() {
  /// A row with a star in it, as a host's. What was done, in order.
  Future<List<String>> start(WidgetTester tester, {FocusNode? node}) async {
    final done = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                height: 60,
                child: RowKeys(
                  focusNode: node,
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter): () =>
                        done.add('connect'),
                    const CharacterActivator('e'): () => done.add('edit'),
                  },
                  onMenu: (at) => done.add('menu ${at.dx} ${at.dy}'),
                  builder: (context, node) => InkWell(
                    focusNode: node,
                    onTap: node.requestFocus,
                    child: Row(
                      children: [
                        const Text('web'),
                        IconButton(
                          key: const ValueKey('star'),
                          onPressed: () => done.add('star'),
                          icon: const Icon(Icons.star),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return done;
  }

  /// The keyboard on the star, and not on the row around it.
  void focusStar(WidgetTester tester) =>
      Focus.of(tester.element(find.byIcon(Icons.star))).requestFocus();

  testWidgets('the row with the keyboard does what its keys say', (
    tester,
  ) async {
    final done = await start(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(done, isEmpty, reason: 'without the focus');
    await tester.tap(find.text('web'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    expect(done, ['connect', 'edit']);
  });

  testWidgets('a button in the row keeps its own Enter', (tester) async {
    final done = await start(tester);
    focusStar(tester);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    expect(done, ['star']);
  });

  testWidgets('the menu key and Shift+F10 open the menu under the row', (
    tester,
  ) async {
    final done = await start(tester);
    Future<void> shiftF10() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }

    await tester.tap(find.text('web'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await shiftF10();
    // From its button too.
    focusStar(tester);
    await tester.pump();
    await shiftF10();
    const menu = 'menu 20.0 80.0';
    expect(done, [menu, menu, menu]);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    expect(done, hasLength(3), reason: 'F10 alone is no menu');
  });

  testWidgets('a menu key held down opens one menu', (tester) async {
    final done = await start(tester);
    await tester.tap(find.text('web'));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
    expect(done, hasLength(1));
  });

  testWidgets('a caller with the row\'s node sends the keyboard to it', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    final done = await start(tester, node: node);
    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(done, ['connect']);
  });

  testWidgets('a row that goes away leaves its keys to no other, and the '
      'arrows go on from its place', (tester) async {
    final done = <String>[];
    Future<void> show(List<String> hosts) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RowsFocus(
            child: ListView(
              children: [
                for (final h in hosts)
                  RowKeys(
                    key: ValueKey(h),
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter): () =>
                          done.add(h),
                    },
                    builder: (context, node) => InkWell(
                      focusNode: node,
                      onTap: node.requestFocus,
                      child: SizedBox(height: 40, child: Text(h)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    for (final (arrow, to) in [
      (LogicalKeyboardKey.arrowDown, 'nas'),
      (LogicalKeyboardKey.arrowUp, 'db'),
      (LogicalKeyboardKey.tab, 'nas'),
    ]) {
      await show(['lab', 'db', 'web', 'nas']);
      // The one that had it before is still there.
      await tester.tap(find.text('db'));
      await tester.pump();
      await tester.tap(find.text('web'));
      await tester.pump();
      await show(['lab', 'db', 'nas']);
      await press(LogicalKeyboardKey.enter);
      expect(done, isEmpty);
      await press(arrow);
      await press(LogicalKeyboardKey.enter);
      expect(done, [to]);
      done.clear();
    }
  });

  testWidgets('revealRow brings a row in from either side', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: 100,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (var i = 0; i < 20; i++)
                    SizedBox(key: ValueKey(i), width: 50, height: 40),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Future<Rect> reveal(int i) async {
      revealRow(tester.element(find.byKey(ValueKey(i))));
      await tester.pump();
      return tester.getRect(find.byKey(ValueKey(i)));
    }

    expect((await reveal(10)).bottom, 100, reason: 'from under it');
    expect((await reveal(9)).top, 20, reason: 'in view, nothing moves');
    expect((await reveal(3)).top, 0, reason: 'from over it');
  });
}
