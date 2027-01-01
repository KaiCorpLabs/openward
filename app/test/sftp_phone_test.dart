// The browser on a phone: saving a file of this side through the system's
// sheet (MV-111), and room for the names of the server's.

import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/sftp/sftp_view.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart' show ConflictView;
import 'package:vaelik/src/rust/frb_generated.dart';

import 'fakes.dart';
import 'phone.dart';
import 'sftp_fakes.dart';

const _files = MethodChannel('vaelik/files');
const _paths = MethodChannel('plugins.flutter.io/path_provider');

/// The system's picker, answered.
class _Picker extends FileSelectorPlatform {
  _Picker(this.path);

  final String path;

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => [XFile(path)];
}

void main() {
  final local = LocalSideApi();
  setUpAll(() => RustLib.initMock(api: local));

  /// The app's own folder is `dir`.
  void own(WidgetTester tester, String dir) {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(_paths, (_) async => dir);
    addTearDown(() => messenger.setMockMethodCallHandler(_paths, null));
  }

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
      final ref = phoneContainer(SftpVaelik());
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
    final app = SftpVaelik()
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

  testWidgets('a screen reader opens the menu of the folder', (tester) async {
    final semantics = tester.ensureSemantics();
    Device.debugMobile = true;
    final app = SftpVaelik();
    final ref = phoneContainer(app);
    final c = openSftpTab(ref);
    await startPhone(
      tester,
      ref,
      home: Scaffold(body: SftpView(controller: c)),
    );
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    final area = tester.getSemantics(
      find.bySemanticsLabel('Contenido de la carpeta'),
    );
    area.owner!.performAction(area.id, SemanticsAction.longPress);
    await tester.pumpAndSettle();
    expect(find.text('Ir a una ruta…'), findsOneWidget);
    semantics.dispose();
    await endPhone(tester);
  });

  testWidgets('files brought in show with the other side seen meanwhile', (
    tester,
  ) async {
    final tmp = Directory.systemTemp.createTempSync('vk-bring');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final here = Directory(p.join(tmp.path, 'here'))..createSync();
    final file = File(p.join(tmp.path, 'notas.txt'))..writeAsStringSync('x');
    final was = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _Picker(file.path);
    addTearDown(() => FileSelectorPlatform.instance = was);
    own(tester, here.path);
    Device.debugMobile = true;
    final ref = phoneContainer(SftpVaelik());
    final c = openSftpTab(ref);
    await startPhone(
      tester,
      ref,
      home: Scaffold(body: SftpView(controller: c)),
    );
    await tester.tap(find.text('Este equipo').first);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Esta carpeta está vacía'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar archivos del teléfono…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('sftp.working')), findsOneWidget);
    local.tree[here.path] = [fileEntry('notas.txt')];
    addTearDown(() => local.tree.remove(here.path));
    await tester.tap(find.text('web-1').first);
    await tester.pump();
    expect(find.byKey(const ValueKey('sftp.working')), findsNothing);
    // The disk goes step by step: each ends out of the test's clock, and
    // goes on within it.
    for (var i = 0; i < 100 && c.local.selected.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(File(p.join(here.path, 'notas.txt')).existsSync(), isTrue);
    expect([for (final e in c.local.entries) e.name], ['notas.txt']);
    expect(c.local.selected, {'notas.txt'});
    await endPhone(tester);
  });

  testWidgets('a copy asks what to do with the other side on view', (
    tester,
  ) async {
    own(tester, '/home/me');
    Device.debugMobile = true;
    final app = SftpVaelik();
    app.server
      ..write('/home/demo/notas.txt', 'x')
      ..looking = Completer()
      ..conflictList = [
        ConflictView(
          source: '/home/demo/notas.txt',
          ours: fileEntry('notas.txt', modified: 100),
          theirs: fileEntry('notas.txt', modified: 50),
        ),
      ];
    final ref = phoneContainer(app);
    final c = openSftpTab(ref);
    await startPhone(
      tester,
      ref,
      // Of the widest: the question is a table.
      size: const Size(590, 900),
      home: Scaffold(body: SftpView(controller: c)),
    );
    app.sftpEvents.add(sftpConnected);
    await tester.pumpAndSettle();
    await tester.tap(find.text('notas.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('remote.copy')));
    await tester.pump();
    await tester.tap(find.text('Este equipo').first);
    await tester.pumpAndSettle();
    app.server.looking!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ya existe en Este equipo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('conflict.go')));
    await tester.pumpAndSettle();
    expect(app.calls, ['download /home/demo/notas.txt']);
    await endPhone(tester);
  });

  testWidgets('the server\'s names have room', (tester) async {
    Device.debugMobile = true;
    final app = SftpVaelik()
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

  // Nothing else tells it once it had connected.
  testWidgets('on its side, the line under the files only says what is wrong', (
    tester,
  ) async {
    Device.debugMobile = true;
    final core = SftpVaelik();
    final ref = phoneContainer(core);
    final c = openSftpTab(ref);
    await startPhone(
      tester,
      ref,
      size: landscape,
      home: Scaffold(body: SftpView(controller: c)),
    );
    Future<void> send(SessionEvent e) async {
      core.sftpEvents.add(e);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    SessionEvent health({required bool stalled}) => event(
      SessionEventKind.health,
      health: HealthView(
        stalled: stalled,
        silentMs: BigInt.from(stalled ? 5000 : 0),
      ),
    );
    final said = find.textContaining('Sin respuesta · ');
    await send(sftpConnected);
    expect(find.textContaining('aes256-gcm'), findsNothing);
    await send(health(stalled: true));
    expect(said, findsOneWidget);
    await send(health(stalled: false));
    expect(said, findsNothing);
    await send(keyChanged());
    final review = find.widgetWithText(TextButton, 'Revisar la clave…');
    expect(review, findsOneWidget);
    expect(tester.getSize(review).height, greaterThanOrEqualTo(44));
    await turnPhone(tester, portrait);
    expect(tester.getSize(review).height, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);
    await endPhone(tester);
  });
}
