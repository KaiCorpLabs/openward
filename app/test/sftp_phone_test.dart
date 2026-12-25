// The browser on a phone: saving a file of this side through the system's
// sheet (MV-111), and room for the names of the server's.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/sftp/sftp_view.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

import 'phone.dart';
import 'sftp_fakes.dart';

const _files = MethodChannel('openward/files');
const _paths = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  group('saving a file somewhere else', () {
    late Completer<bool> answer;
    late List<MethodCall> calls;

    Future<void> save(WidgetTester tester) async {
      answer = Completer();
      calls = [];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(_paths, (_) async => '/home/me')
        ..setMockMethodCallHandler(_files, (call) {
          calls.add(call);
          return answer.future;
        });
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(_paths, null)
          ..setMockMethodCallHandler(_files, null);
      });
      Device.debugMobile = true;
      final ref = phoneContainer(SftpOpenWard());
      final c = openSftpTab(ref);
      await startPhone(
        tester,
        ref,
        home: Scaffold(body: SftpView(controller: c)),
      );
      await tester.tap(find.text('Este equipo').first);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('here.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Guardar en…'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // Here and not in the channel: what that throws, the app shows.
      expect(calls.single.method, 'export');
      expect(calls.single.arguments, {
        // This side's paths go by the system the test runs on.
        'path': p.join('/home/me', 'here.txt'),
        'name': 'here.txt',
      });
    }

    final bar = find.byKey(const ValueKey('sftp.working'));

    testWidgets('shows it goes on, and that it is done', (tester) async {
      await save(tester);
      expect(bar, findsOneWidget);
      answer.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(bar, findsNothing);
      expect(find.text('Guardado: here.txt.'), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('cancelled in the sheet, it says nothing', (tester) async {
      await save(tester);
      answer.complete(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(bar, findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      await endPhone(tester);
    });

    testWidgets('a copy that fails says so', (tester) async {
      await save(tester);
      answer.completeError(
        PlatformException(code: 'export', message: 'ENOSPC'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(bar, findsNothing);
      expect(
        find.textContaining('No se ha podido guardar here.txt'),
        findsOneWidget,
      );
      await endPhone(tester);
    });
  });

  testWidgets('a path is typed from the menu, and the field fits', (
    tester,
  ) async {
    Device.debugMobile = true;
    final app = SftpOpenWard()
      ..server.write('/home/demo/notas.txt', 'x')
      ..server.write('/var/www/site/index.html', 'x');
    final ref = phoneContainer(app);
    final c = openSftpTab(ref);
    await startPhone(
      tester,
      ref,
      size: const Size(320, 568),
      home: Scaffold(body: SftpView(controller: c)),
    );
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('notas.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ir a una ruta…'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = find.byKey(const ValueKey('remote.path'));
    final at = tester.getRect(field);
    expect(at.width, greaterThan(200));
    expect(at.right, lessThan(320));
    await tester.enterText(field, '/var/www/site');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(c.remote.path, '/var/www/site');
    expect(field, findsNothing);
    // And let go with its button.
    await tester.longPress(find.text('index.html'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ir a una ruta…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('remote.path.close')));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(tester.takeException(), isNull);
    await endPhone(tester);
  });

  testWidgets('the server\'s names have room', (tester) async {
    Device.debugMobile = true;
    final app = SftpOpenWard()
      ..server.write('/home/demo/copia-de-seguridad.tar.gz', 'x');
    final ref = phoneContainer(app);
    final c = openSftpTab(ref);
    await startPhone(
      tester,
      ref,
      home: Scaffold(body: SftpView(controller: c)),
    );
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final name = find.text('copia-de-seguridad.tar.gz');
    expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines, false);
    await endPhone(tester);
  });
}
