import 'package:vaelik/core/library.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/vigia_controls.dart';

import 'lock_fakes.dart';
import 'vigia_fixtures.dart';

class _Pins extends VigiaCore {
  _Pins() {
    hostList = [for (var i = 0; i < 6; i++) hostView('test$i', favorite: i)];
  }
  int moves = 0;

  @override
  Future<void> orderFavorites({required List<String> ids}) async {
    moves++;
    hostList = [
      for (final (position, id) in ids.indexed)
        hostView(id, favorite: position),
    ];
    tellChange();
  }
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });
  Finder card(int i) => vigiaKey('start.favorite.test$i-1');
  testWidgets(
    'menu key reorders a favorite across rows, then Enter opens that host',
    (tester) async {
      final app = _Pins();
      final ref = await vigiaDesktop(tester, data: app);
      final third = card(2);
      final fourth = card(3);
      expect(
        tester.getTopLeft(fourth).dy,
        greaterThan(tester.getTopLeft(third).dy),
      );
      await tester.tap(third);
      await tester.pumpAndSettle();
      expect(tester.widget<VigiaTile>(third).selected, isTrue);
      expect(vigiaKey('vigia.favorite.connect.test2'), findsOneWidget);
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.text('Mover después'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.moves, 1);
      expect(ref.read(libraryProvider).favorites[3].id, 'test2');
      expect(
        tester.getTopLeft(fourth).dy,
        lessThan(tester.getTopLeft(third).dy),
      );
      expect(tester.widget<VigiaTile>(third).focusNode!.hasFocus, isTrue);
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).currentSession?.hostId, 'test2');
      await finishVigia(tester, ref);
    },
  );

  testWidgets('cancelled drag is never a second click on a favorite or host', (
    tester,
  ) async {
    final app = _Pins();
    final ref = await vigiaDesktop(tester, data: app);
    Future<void> cancel(Finder item) async {
      await tester.tap(item);
      await tester.pump();
      final p = tester.getCenter(item);
      final gesture = await tester.startGesture(
        p,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await gesture.moveTo(const Offset(72, 140));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).sessions, isEmpty);
      expect(app.moves, 0);
    }

    await cancel(card(0));
    await captureVigia(tester, 'favorito-seleccionado');
    await tester.tap(vigiaKey('vigia.favorite.connect.test0'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).currentSession?.hostId, 'test0');
    ref.read(tabsProvider.notifier).close(0);
    ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
    await tester.pumpAndSettle();
    await cancel(vigiaKey('hosts.row.test0-1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).currentSession?.hostId, 'test0');
    expect(tester.takeException(), isNull);
    await finishVigia(tester, ref);
  });
}
