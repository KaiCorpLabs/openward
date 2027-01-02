// SFTP on a desktop, with both panes kept on screen. The two file
// names share a long prefix; checking that a Text widget exists isn't
// enough to tell if the user can tell one from the other.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/sftp/sftp_view.dart';
import 'package:vaelik/sftp/files.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/vigia.dart';

import 'fakes.dart';
import 'sftp_fakes.dart';
import 'vigia_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    RustLib.initMock(api: LocalSideApi());
    await loadVigiaFonts();
  });
  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('resize both SFTP sides at $scale without losing identity', (
      tester,
    ) async {
      const first = 'registro-proyecto-produccion-revision-enero-2027.log';
      const other = 'registro-proyecto-pruebas-revision-enero-2027.log';
      const prefix = 'registro-proyecto-pr';
      final app = SftpVaelik();
      for (final name in [first, other]) {
        app.server.write('/home/demo/$name', 'test');
      }
      final container = fakeContainer(app);
      final c = openSftpTab(container);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        RepaintBoundary(
          key: vigiaCanvas,
          child: Vigia(
            child: sftpApp(
              container,
              Theme(
                data: materialTheme(
                  vigiaTheme(OwThemes.grafito, const Settings()),
                ),
                child: SftpView(controller: c),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      c.remote.click(first);
      await tester.pumpAndSettle();
      for (final w in [
        480,
        488,
        520,
        568,
        600,
        640,
        680,
        720,
        740,
        760,
        800,
        856,
        900,
        960,
        1008,
        1110,
        1280,
      ]) {
        tester.view.physicalSize = Size(w.toDouble(), 760);
        await tester.pumpAndSettle();
        expect(c.remote.path, '/home/demo');
        expect(c.remote.selected, contains(first));
        for (final name in [first, other]) {
          final text = find.text(name);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final distinguishing = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: prefix.length,
              extentOffset: prefix.length + 1,
            ),
          );
          expect(
            paragraph.constraints.maxWidth,
            greaterThanOrEqualTo(150),
            reason: '$w points at $scale',
          );
          expect(
            distinguishing.any((box) => box.right > box.left),
            isTrue,
            reason: '$w points at $scale, $name',
          );
          expect(
            find.ancestor(
              of: text,
              matching: find.byWidgetPredicate(
                (w) => w is Tooltip && (w.message?.contains(name) ?? false),
              ),
            ),
            findsOneWidget,
          );
        }
        if (scale == 1 && w == 1280) await captureVigia(tester, 'sftp');
      }
      // 760 x 480 minus the sidebar, tab strip and window insets.
      tester.view.physicalSize = const Size(500, 420);
      await tester.pumpAndSettle();
      expect(c.remote.path, '/home/demo');
      expect(vigiaKey('remote.copy').hitTestable(), findsOneWidget);
      expect(vigiaKey('remote.filter').hitTestable(), findsOneWidget);
      expect(vigiaKey('remote.row.$first').hitTestable(), findsOneWidget);
      await captureVigia(tester, 'sftp-corto-$scale');
      if (scale > 1) {
        final actions = vigiaKey('remote.folderActions');
        final l = tester.element(actions).l10n;
        await tester.tap(actions);
        await tester.pumpAndSettle();
        final choice = find.text(l.sortBySize);
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(c.remote.sortBy, SortBy.size);
        expect(c.remote.selected, contains(first));
        await tester.tap(actions);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(c.remote.sortBy, SortBy.size);
        expect(c.remote.selected, contains(first));
      }
      await finishVigia(tester, container);
    });
  }
}
