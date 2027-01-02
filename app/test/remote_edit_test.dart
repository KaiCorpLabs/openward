// Remote files opened here: what goes up when they are saved, what is
// asked, and what closing does with changes the server does not have.

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/core/vault_state.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/sftp/remote_edit.dart';
import 'package:vaelik/sftp/sftp_controller.dart';
import 'package:vaelik/sftp/sftp_view.dart';
import 'package:vaelik/sftp/transfers.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/sftp/unsaved_edits.dart';
import 'package:vaelik/tabs/close_guard.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'package:path/path.dart' as p;

import 'fakes.dart';
import 'measure.dart';
import 'sftp_fakes.dart';

const _remote = '/home/demo/notes.txt';
const _server = 'web-1';
const _lost = FileError(kind: FileErrorKind.lost, path: '', message: 'lost');

/// A failure of `kind` to open a file or to bring it.
Matcher _fails(EditFailureKind kind, {String program = ''}) => throwsA(
  isA<EditFailure>()
      .having((f) => f.kind, 'kind', kind)
      .having((f) => f.program, 'program', program),
);

/// How often the disk is asked for a file's date or size.
class _Looks {
  /// With the app waiting for the answer.
  int waited = 0;

  /// With the answer coming when it comes.
  int later = 0;

  /// Counts those of [work].
  Future<void> during(Future<void> Function() work) => IOOverrides.runZoned(
    work,
    createFile: (path) => _LookedAt(_disk(() => File(path)), this),
    statSync: (path) {
      waited++;
      return _disk(() => FileStat.statSync(path));
    },
    stat: (path) {
      later++;
      return _disk(() => FileStat.stat(path));
    },
  );

  /// The disk itself, where nothing is counted.
  static T _disk<T>(T Function() ask) => Zone.root.run(ask);
}

class _LookedAt extends Fake implements File {
  _LookedAt(this.file, this.looks);

  final File file;
  final _Looks looks;

  @override
  DateTime lastModifiedSync() {
    looks.waited++;
    return file.lastModifiedSync();
  }

  @override
  int lengthSync() {
    looks.waited++;
    return file.lengthSync();
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: LocalSideApi()));

  final es = lookupAppLocalizations(const Locale('es'));

  group('a save of a remote file', () {
    late SftpVaelik app;
    late TransferQueue queue;
    late RemoteEdits edits;

    setUp(() {
      app = SftpVaelik()..server.write(_remote, 'one');
      queue = TransferQueue(app);
      edits = RemoteEdits(app: app, browser: app.server, queue: queue);
    });
    tearDown(() {
      edits.dispose();
      queue.dispose();
    });

    Future<RemoteEdit> open() async {
      final entry = await app.server.stat(server: _server, path: _remote);
      await edits.open(_remote, entry!, (_) async {}, server: _server);
      return edits.edits.single;
    }

    test('goes up', () async {
      final e = await open();
      expect(File(e.local).readAsStringSync(), 'one');
      File(e.local).writeAsStringSync('mine, longer');
      await edits.check();
      expect(app.server.text(_remote), 'mine, longer');
      expect(e.uploaded, isNotNull);
    });

    test('DT-159: with five files open, each look at whether they were '
        'saved', () async {
      for (var i = 0; i < 5; i++) {
        final path = '/home/demo/$i.txt';
        app.server.write(path, 'one');
        final entry = await app.server.stat(server: _server, path: path);
        await edits.open(path, entry!, (_) async {}, server: _server);
      }
      final looks = _Looks();
      await looks.during(edits.check);
      measured(
        'DT-159',
        'answers of the disk that the app waits for, each second with 5 files',
        looks.waited,
      );
      expect((looks.waited, looks.later), (0, 5));
    });

    test('DT-159: a disk that does not answer is not asked again', () async {
      var asked = 0;
      Completer<FileStat>? answer;
      await IOOverrides.runZoned(
        () async {
          final e = await open();
          answer = Completer();
          // Its watch goes on, each second.
          await Future<void>.delayed(const Duration(milliseconds: 2500));
          expect(asked, 1);
          expect(e.busy, isFalse);
        },
        stat: (path) {
          if (answer case final answer?) {
            asked++;
            return answer.future;
          }
          return Zone.root.run(() => FileStat.stat(path));
        },
      );
    });

    test('seen twice at once goes up once', () async {
      final e = await open();
      app.asked.clear();
      File(e.local).writeAsStringSync('mine, longer');
      await Future.wait([edits.check(), edits.check()]);
      expect(app.asked, hasLength(1));
      expect(app.server.text(_remote), 'mine, longer');
    });

    testWidgets('DT-133: how often the queue is asked for while one goes up', (
      tester,
    ) async {
      final e = (await tester.runAsync(open))!;
      app
        ..ends = TransferState.running
        ..counts.clear();
      var over = false;
      final going = edits.upload(e).whenComplete(() => over = true);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      final asked = app.counts['transfersSince'] ?? 0;
      measured(
        'DT-133',
        'times the queue is asked for in 10 s with one file going up',
        asked,
      );
      // The queue's own four a second: waiting for it asks nothing more.
      expect(asked, inInclusiveRange(40, 42));
      expect(over, isFalse);
      // It ends, and that is known.
      app.transferList = manyTransfers(app.transferList.length + 1);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(over, isTrue);
      await going;
      expect(e.failure, isNull);
    });

    test('asks again after a cancelled conflict, and never uploads over the '
        'other\'s until told to', () async {
      var asked = 0, over = false;
      edits.onChangedThere = (_) async {
        asked++;
        return over;
      };
      final e = await open();
      app.server.write(_remote, 'theirs');
      File(e.local).writeAsStringSync('mine 1');
      await edits.check();
      expect(asked, 1);
      expect(app.server.text(_remote), 'theirs');
      // Not saved since: not asked every second.
      await edits.check();
      expect(asked, 1);

      File(e.local).writeAsStringSync('mine, again');
      await edits.check();
      expect(asked, 2, reason: 'the server still has another\'s changes');
      expect(app.server.text(_remote), 'theirs');

      over = true;
      File(e.local).writeAsStringSync('mine, at last');
      await edits.check();
      expect(asked, 3);
      expect(app.server.text(_remote), 'mine, at last');
      // From here on they are the same.
      File(e.local).writeAsStringSync('and one more');
      await edits.check();
      expect(asked, 3);
      expect(app.server.text(_remote), 'and one more');
    });

    group('with the vault locked', () {
      void lock() {
        app
          ..security = securityView(VaultPhase.locked)
          ..server.down = _lost;
      }

      void unlock() {
        app
          ..security = securityView(VaultPhase.unlocked)
          ..server.down = null;
      }

      setUp(() => app.security = securityView(VaultPhase.unlocked));

      test('waits for it to open', () async {
        final e = await open();
        lock();
        File(e.local).writeAsStringSync('mine, longer');
        await edits.check();
        await edits.flush();
        expect(e.failure, isNull);
        expect(e.busy, isFalse);
        expect(app.server.text(_remote), 'one');
        unlock();
        await edits.check();
        expect(app.server.text(_remote), 'mine, longer');
      });

      for (final (name, cut) in [
        ('before it is on its way', false),
        ('halfway', true),
      ]) {
        test('$name, it goes on once it opens', () async {
          var asked = 0;
          edits.onChangedThere = (_) async {
            asked++;
            return false;
          };
          final e = await open();
          cut ? app.onTransfer = lock : app.server.onStat = lock;
          File(e.local).writeAsStringSync('mine, longer');
          var done = false;
          final going = edits.check().whenComplete(() => done = true);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(done, isFalse, reason: 'not failed: it waits');
          unlock();
          await going;
          expect(e.failure, isNull);
          expect(e.unsaved, isFalse);
          expect(app.server.text(_remote), 'mine, longer');
          // Known to be the same as the server's: the next one just goes.
          File(e.local).writeAsStringSync('and one more');
          await edits.check();
          expect(asked, 0);
          expect(app.server.text(_remote), 'and one more');
        });
      }
    });

    test('that failed keeps why, and goes up when tried again', () async {
      final e = await open();
      app.server.down = _lost;
      File(e.local).writeAsStringSync('mine, longer');
      await edits.check();
      expect(e.failure, _lost);
      expect(edits.unsaved, [e]);
      app.server.down = null;
      await edits.upload(e);
      expect(e.failure, isNull);
      expect(edits.unsaved, isEmpty);
      expect(app.server.text(_remote), 'mine, longer');
    });

    test('whose copy is cancelled in the queue says so', () async {
      final entry = await app.server.stat(server: _server, path: _remote);
      app.ends = TransferState.cancelled;
      await expectLater(
        edits.open(_remote, entry!, (_) async {}, server: _server),
        _fails(EditFailureKind.cancelled),
      );
      expect(edits.edits, isEmpty);

      app.ends = null;
      final e = await open();
      app.ends = TransferState.cancelled;
      File(e.local).writeAsStringSync('mine, longer');
      await edits.check();
      expect(
        editStatus(es, e),
        'notes.txt: no se pudo subir. La copia se canceló.',
      );
      expect(hasDetails(e.failure!), isFalse);
      expect(edits.unsaved, [e], reason: 'it is still here');
    });

    test('tells how its copies went, both ways: the queue knows it before '
        'anyone hears of them', () async {
      final heard = <(TransferDirection, TransferState, bool)>[];
      queue.addListener(() {
        final j = queue.jobs.last;
        heard.add((j.direction, j.state, queue.toldApart.contains(j.id)));
      });
      final e = await open();
      expect(queue.toldApart, isEmpty);
      File(e.local).writeAsStringSync('mine, longer');
      await edits.check();
      app.ends = TransferState.failed;
      await edits.upload(e);
      expect(heard, [
        (TransferDirection.download, TransferState.done, true),
        (TransferDirection.upload, TransferState.done, true),
        (TransferDirection.upload, TransferState.failed, true),
      ]);
      expect(queue.toldApart, isEmpty);
    });

    test('that fails is told once it is over', () async {
      final told = <String>[];
      edits.onUploadFailed = (e) => told.add(editStatus(es, e));
      final e = await open();
      File(e.local).writeAsStringSync('mine, longer');
      await edits.check();
      expect(told, isEmpty);
      app.server.down = _lost;
      File(e.local).writeAsStringSync('mine, again');
      await edits.check();
      expect(told, ['notes.txt: no se pudo subir. Se perdió la conexión.']);
    });

    test('with a program that is not there is not one: it says so, and is '
        'not followed', () async {
      // On macOS a bare name is an app's.
      final program = Platform.isMacOS
          ? '/usr/bin/vaelik-no-such-program'
          : 'vaelik-no-such-program';
      final entry = await app.server.stat(server: _server, path: _remote);
      String? copy;
      Object? failure;
      try {
        await edits.open(_remote, entry!, (local) {
          copy = local;
          return openWithProgram(local, '$program --wait');
        }, server: _server);
      } on EditFailure catch (e) {
        failure = e;
        expect(e.kind, EditFailureKind.noProgram);
        expect(e.program, program);
      }
      expect(
        errorReason(es, failure!),
        '«$program» no ha arrancado: puede que no esté instalado o que se '
        'llame de otra forma.',
      );
      expect(hasDetails(failure), isTrue, reason: 'the system said why');
      expect(edits.edits, isEmpty);
      expect(File(copy!).existsSync(), isFalse);

      // One followed already stays: another program may have it open.
      final e = await open();
      await expectLater(
        edits.open(
          _remote,
          entry!,
          (path) => openWithProgram(path, program),
          server: _server,
        ),
        _fails(EditFailureKind.noProgram, program: program),
      );
      expect(edits.edits, [e]);
      expect(File(e.local).existsSync(), isTrue);
    }, skip: Platform.isWindows ? 'it has its own dialog' : null);

    test('of one no longer followed is still told as not uploaded', () async {
      final e = await open();
      edits.stop(e);
      expect(edits.unsaved, isEmpty);
      File(e.local).writeAsStringSync('mine, longer');
      await edits.check();
      expect(app.server.text(_remote), 'one');
      expect(edits.unsaved, [e]);
    });

    test('kept elsewhere writes over nothing', () async {
      final dir = Directory.systemTemp.createTempSync('vaelik-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final e = await open();
      File(e.local).writeAsStringSync('mine');
      File('${dir.path}/notes.txt').writeAsStringSync('another');
      // A link to nothing is something too. (On Windows, links need rights.)
      Platform.isWindows
          ? File('${dir.path}/notes (1).txt').createSync()
          : Link('${dir.path}/notes (1).txt').createSync('/nowhere');
      final kept = await keepCopy(e, dir.path);
      expect(kept, p.join(dir.path, 'notes (2).txt'));
      expect(File(kept).readAsStringSync(), 'mine');
      if (Platform.isMacOS) {
        final mark = ['-p', 'com.apple.quarantine', kept];
        expect(Process.runSync('/usr/bin/xattr', mark).exitCode, 0);
      }
      expect(File('${dir.path}/notes.txt').readAsStringSync(), 'another');
    });
  });

  group('the program to open it with', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('vaelik-test-'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('is a command, whose words quotes keep together', () {
      for (final (text, words) in [
        ('code', ['code']),
        ('  code   --wait ', ['code', '--wait']),
        ('"/opt/My Editor/bin/edit" -n', ['/opt/My Editor/bin/edit', '-n']),
        ("vi -c 'set number'", ['vi', '-c', 'set number']),
        ('/opt/My" "Editor/edit', ['/opt/My Editor/edit']),
        ('edit "" x', ['edit', '', 'x']),
        ('"/opt/My Editor', ['/opt/My Editor']),
        (r'a\ b \$HOME *', [r'a\', 'b', r'\$HOME', '*']),
        ('  ', <String>[]),
      ]) {
        expect(splitCommand(text), words, reason: text);
      }
    });

    test('may have spaces in its path, in quotes or on its own', () async {
      // It writes down what it was given.
      final script = File('${dir.path}/My Editor/bin/edit')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '#!/bin/sh\nprintf "%s|" "\$@" > "\$(dirname "\$0")/given"\n',
        );
      Process.runSync('chmod', ['755', script.path]);
      final given = File('${script.parent.path}/given');
      final file = '${dir.path}/two words.txt';
      for (final (typed, args) in [
        (script.path, '$file|'),
        ('"${script.path}" -n', '-n|$file|'),
      ]) {
        await openWithProgram(file, typed);
        // It is on its own from there.
        for (var i = 0; i < 500; i++) {
          if (given.existsSync() && given.readAsStringSync().endsWith('|')) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(given.readAsStringSync(), args, reason: typed);
        given.deleteSync();
      }
    }, skip: Platform.isWindows ? 'it has its own dialog' : null);

    test('may be an app that is not there', () async {
      final file = File('${dir.path}/notes.txt')..writeAsStringSync('x');
      for (final typed in ['Vaelik No Such App', '"Vaelik No Such App"']) {
        await expectLater(
          openWithProgram(file.path, typed),
          _fails(EditFailureKind.noProgram, program: 'Vaelik No Such App'),
        );
      }
      await expectLater(
        openWithSystem('${dir.path}/gone.txt'),
        _fails(EditFailureKind.noApp),
      );
    }, skip: Platform.isMacOS ? null : 'apps go by their name on macOS');

    test('has to be something', () async {
      for (final typed in ['', '  ', '""']) {
        await expectLater(
          openWithProgram('${dir.path}/notes.txt', typed),
          throwsA(isA<EditFailure>()),
        );
      }
    });
  });

  group('with a file opened from a tab', () {
    late SftpVaelik app;
    late ProviderContainer container;
    late SftpController c;
    late RemoteEdit e;

    /// The app with something else than the tab in front, which has a file
    /// open whose copy has been brought.
    Future<void> open(WidgetTester tester, {bool connected = false}) async {
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      app = SftpVaelik()..server.write(_remote, 'one');
      container = fakeContainer(app);
      c = openSftpTab(container);
      await tester.pumpWidget(sftpApp(container, const Text('elsewhere')));
      if (connected) {
        app.sftpEvents.add(sftpConnected);
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() async {
        final entry = await app.server.stat(server: _server, path: _remote);
        await c.edits.open(_remote, entry!, (_) async {}, server: _server);
      });
      e = c.edits.edits.single;
    }

    BuildContext here(WidgetTester tester) =>
        tester.element(find.text('elsewhere'));

    /// Lets the disk and the timers of `edits` run until `done` (a while,
    /// without one), and shows what came. What reads the disk goes step by
    /// step: each ends out of the test's clock, and goes on within it.
    Future<void> settle(WidgetTester tester, {bool Function()? done}) async {
      for (var i = 0; i < (done == null ? 20 : 500); i++) {
        if (done?.call() ?? false) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      final context = here(tester);
      await tester.runAsync(() async {
        closeTab(context, 0).ignore();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }

    /// A save that could not go up.
    Future<void> failed(WidgetTester tester) async {
      app.server.down = _lost;
      File(e.local).writeAsStringSync('mine, longer');
      await tester.runAsync(c.edits.check);
      expect(e.failure, _lost);
    }

    final dialog = find.byKey(const ValueKey('sftp.unsaved'));
    bool tabOpen() => container.read(tabsProvider).tabs.isNotEmpty;

    testWidgets('a conflict is asked about with its view gone', (tester) async {
      await open(tester);
      app.server.write(_remote, 'theirs');
      File(e.local).writeAsStringSync('mine, longer');
      await tester.runAsync(() async {
        c.edits.check().ignore();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('«notes.txt» cambió en el servidor'), findsOneWidget);
      await tester.tap(find.text('Subir el mío encima'));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(e.failure, isNull);
      expect(app.server.text(_remote), 'mine, longer');
    });

    testWidgets('nothing goes up to another server, whoever says so', (
      tester,
    ) async {
      await open(tester, connected: true);
      app.moves();
      await tester.pumpAndSettle();
      File(e.local).writeAsStringSync('mine, longer');
      await tester.runAsync(c.edits.check);
      expect(app.server.text(_remote), 'one');
      await tester.runAsync(() => c.edits.upload(e, over: true));
      expect(app.server.text(_remote), 'one');
      expect(e.unsaved, isTrue);
      // The one it came from is back.
      app.movesBack();
      await tester.pumpAndSettle();
      await tester.runAsync(() => c.edits.upload(e));
      expect(app.server.text(_remote), 'mine, longer');
    });

    testWidgets('nor before the tab knows that it is on another', (
      tester,
    ) async {
      await open(tester, connected: true);
      app.sftpEvents.add(sftpCut);
      await tester.pump();
      // The connection is made, and the tab has not been told.
      app.server.become('another');
      File(e.local).writeAsStringSync('mine, longer');
      await tester.runAsync(c.edits.check);
      expect(app.server.text(_remote), 'one');
      expect(e.failure, isNotNull);
      expect(e.unsaved, isTrue);
    });

    testWidgets('the tab closes at once if nothing is missing', (tester) async {
      await open(tester);
      final copy = File(e.local);
      expect(copy.existsSync(), isTrue);
      await close(tester);
      expect(dialog, findsNothing);
      expect(tabOpen(), isFalse);
      expect(copy.existsSync(), isFalse, reason: 'the copy goes with it');
    });

    testWidgets('saved and closed at once, it goes up without asking', (
      tester,
    ) async {
      await open(tester);
      File(e.local).writeAsStringSync('mine, longer');
      await close(tester);
      expect(dialog, findsNothing);
      expect(tabOpen(), isFalse);
      expect(app.server.text(_remote), 'mine, longer');
    });

    testWidgets('closing with a failed save asks, and Cancel keeps it', (
      tester,
    ) async {
      await open(tester);
      await failed(tester);
      await close(tester);
      expect(dialog, findsOneWidget);
      expect(
        find.text('notes.txt: no se pudo subir. Se perdió la conexión.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await settle(tester);
      expect(dialog, findsNothing);
      expect(tabOpen(), isTrue);
      expect(File(e.local).readAsStringSync(), 'mine, longer');
    });

    testWidgets('and Discard lets it go', (tester) async {
      await open(tester);
      await failed(tester);
      await close(tester);
      await tester.tap(find.text('Descartar'));
      await settle(tester);
      expect(tabOpen(), isFalse);
      expect(File(e.local).existsSync(), isFalse);
      expect(app.server.text(_remote), 'one');
    });

    testWidgets('and Upload now closes only once it is there', (tester) async {
      await open(tester);
      await failed(tester);
      await close(tester);
      await tester.tap(find.text('Subir ahora'));
      await settle(tester);
      expect(dialog, findsOneWidget, reason: 'still down');
      expect(tabOpen(), isTrue);
      app.server.down = null;
      await tester.tap(find.text('Subir ahora'));
      await settle(tester);
      expect(dialog, findsNothing);
      expect(tabOpen(), isFalse);
      expect(app.server.text(_remote), 'mine, longer');
    });

    testWidgets('and keeping it elsewhere closes with the copy safe', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('vaelik-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final picker = pickFolder;
      addTearDown(() => pickFolder = picker);
      String? chosen;
      pickFolder = () async => chosen;
      await open(tester);
      await failed(tester);
      await close(tester);
      await tester.tap(find.text('Guardar en otra carpeta…'));
      await settle(tester);
      expect(dialog, findsOneWidget, reason: 'no folder chosen');
      chosen = '${dir.path}/gone';
      await tester.tap(find.text('Guardar en otra carpeta…'));
      final why = find.textContaining('No se han podido guardar');
      await settle(tester, done: () => why.evaluate().isNotEmpty);
      expect(why, findsOneWidget);
      expect(tabOpen(), isTrue);
      chosen = dir.path;
      await tester.tap(find.text('Guardar en otra carpeta…'));
      await settle(tester, done: () => !tabOpen());
      expect(tabOpen(), isFalse);
      expect(File('${dir.path}/notes.txt').readAsStringSync(), 'mine, longer');
    });

    testWidgets('a conflict left unanswered is asked about on closing', (
      tester,
    ) async {
      await open(tester);
      c.edits.onChangedThere = (_) async => false;
      app.server.write(_remote, 'theirs');
      File(e.local).writeAsStringSync('mine, longer');
      await tester.runAsync(c.edits.check);
      expect(e.conflict, isTrue);
      await close(tester);
      expect(dialog, findsOneWidget);
      expect(
        find.text('notes.txt: cambió en el servidor y el tuyo no se ha subido'),
        findsOneWidget,
      );
      // Not over the other's without being told.
      await tester.tap(find.text('Subir ahora'));
      await settle(tester);
      expect(dialog, findsOneWidget);
      expect(app.server.text(_remote), 'theirs');
      c.edits.onChangedThere = (_) async => true;
      await tester.tap(find.text('Subir ahora'));
      await settle(tester);
      expect(tabOpen(), isFalse);
      expect(app.server.text(_remote), 'mine, longer');
    });

    testWidgets('the bar says how each stands, with what to do', (
      tester,
    ) async {
      await open(tester);
      await tester.pumpWidget(sftpApp(container, SftpView(controller: c)));
      app.sftpEvents.add(event(SessionEventKind.connected));
      await tester.pumpAndSettle();
      expect(find.text('notes.txt: se sube al guardarlo'), findsOneWidget);
      await failed(tester);
      await tester.pumpAndSettle();
      app.server.down = null;
      app.server.write(_remote, 'theirs');
      c.edits.onChangedThere = (_) async => false;
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      expect(
        find.text('notes.txt: cambió en el servidor y el tuyo no se ha subido'),
        findsOneWidget,
      );
      expect(app.server.text(_remote), 'theirs');
      await tester.tap(find.text('Subir el mío encima'));
      await settle(tester);
      expect(app.server.text(_remote), 'mine, longer');
      expect(find.textContaining('notes.txt: subido a las'), findsOneWidget);
    });

    testWidgets('one that does not go up is told, with the core\'s words if '
        'they say more', (tester) async {
      await open(tester);
      await tester.pumpWidget(sftpApp(container, SftpView(controller: c)));
      app.sftpEvents.add(event(SessionEventKind.connected));
      await tester.pumpAndSettle();
      tester.takeAnnouncements();
      await failed(tester);
      await tester.pumpAndSettle();
      const lost = 'notes.txt: no se pudo subir. Se perdió la conexión.';
      expect(find.text(lost), findsOneWidget);
      expect(tester.takeAnnouncements().map((a) => a.message), [lost]);
      expect(find.text('Detalles'), findsNothing);

      app.server.down = const FileError(
        kind: FileErrorKind.other,
        path: _remote,
        message: 'SSH_FX_FAILURE: quota exceeded',
      );
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      await tester.tap(find.text('Detalles'));
      await tester.pumpAndSettle();
      expect(find.text('SSH_FX_FAILURE: quota exceeded'), findsOneWidget);
    });

    testWidgets('F6 stops at them, before the queue', (tester) async {
      await open(tester);
      await tester.pumpWidget(sftpApp(container, SftpView(controller: c)));
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      bool on(Finder inButton) =>
          Focus.of(tester.element(inButton)).hasPrimaryFocus;
      final stop = find.descendant(
        of: find.byKey(const ValueKey('sftp.edits')),
        matching: find.byIcon(Icons.close),
      );
      Future<void> next() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.f6);
        await tester.pumpAndSettle();
      }

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
      // The header first; with nothing chosen, the footer has nothing to
      // press.
      await next();
      expect(on(stop), isFalse);
      await next();
      expect(on(stop), isTrue);
      await next();
      expect(on(find.text('Ver la cola')), isTrue);
      await next();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'file pane');
      await next();
      await next();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester, done: () => c.edits.edits.isEmpty);
      expect(c.edits.edits, isEmpty);
    });

    testWidgets('one that does not open says so in the panel', (tester) async {
      await open(tester);
      await tester.pumpWidget(sftpApp(container, SftpView(controller: c)));
      app.sftpEvents.add(sftpConnected);
      await tester.pumpAndSettle();
      app.server.write('/home/demo/two.txt', 'x');
      await c.remote.refresh();
      app.ends = TransferState.cancelled;
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('remote.row.two.txt')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir'));
      final said = find.text(
        'two.txt: no se ha podido abrir. La copia se canceló.',
      );
      await settle(tester, done: () => said.evaluate().isNotEmpty);
      expect(said, findsOneWidget);
      expect(find.text('Detalles'), findsNothing);
    }, skip: Platform.isWindows);

    testWidgets('quitting with the vault locked says how many, and names '
        'none', (tester) async {
      await open(tester);
      await failed(tester);
      app.security = securityView(VaultPhase.locked);
      container.read(securityProvider.notifier).sync();
      for (final (button, quits) in [('Cancelar', false), ('Salir', true)]) {
        final quit = confirmQuit(here(tester));
        await tester.pumpAndSettle();
        expect(find.textContaining('1 archivo remoto tiene'), findsOneWidget);
        expect(find.textContaining('notes.txt'), findsNothing);
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        expect(await quit, quits);
        expect(dialog, findsNothing);
      }
    });

    testWidgets('quitting asks too', (tester) async {
      await open(tester);
      final context = here(tester);
      expect(await tester.runAsync(() => confirmQuit(context)), isTrue);
      await failed(tester);
      for (final (button, quits) in [
        ('Cancelar', false),
        ('Descartar', true),
      ]) {
        late Future<bool> quit;
        await tester.runAsync(() async {
          quit = confirmQuit(context);
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await tester.pumpAndSettle();
        expect(dialog, findsOneWidget);
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        expect(await tester.runAsync(() => quit), quits);
        expect(File(e.local).readAsStringSync(), 'mine, longer');
      }
    });
  });
}
