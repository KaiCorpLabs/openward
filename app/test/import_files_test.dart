// The phone's files brought into the app's folder: never over one that is
// there, and whole or not at all.

import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/sftp/files.dart';
import 'package:openward/sftp/import_files.dart';
import 'package:openward/src/rust/api/sftp.dart';
import 'package:path/path.dart' as p;

/// The disk, with the core's rule: a rename never goes over something.
class _Disk extends Fake implements FileSystem {
  @override
  p.Context get paths => p.context;

  @override
  Future<void> rename(String from, String to) async {
    if (FileSystemEntity.typeSync(to) != FileSystemEntityType.notFound) {
      // The core's own error type, which is neither.
      // ignore: only_throw_errors
      throw FileError(kind: FileErrorKind.exists, path: to, message: 'exists');
    }
    File(from).renameSync(to);
  }
}

void main() {
  late Directory tmp;
  late Directory here;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ow-import');
    here = Directory(p.join(tmp.path, 'here'))..createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  // With the system's own separator: an XFile takes its name from after the
  // last one, and this runs on Windows too.
  XFile picked(String name, String text, [String from = 'picked']) {
    final f = File(p.join(tmp.path, from, name))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    return XFile(f.path);
  }

  Map<String, String> found() => {
    for (final f in here.listSync().whereType<File>())
      p.basename(f.path): f.readAsStringSync(),
  };

  Future<List<String>> import(List<XFile> files) =>
      importFiles(files, dir: here.path, fs: _Disk());

  test('a file goes in with its name', () async {
    expect(await import([picked('a.txt', 'one')]), ['a.txt']);
    expect(found(), {'a.txt': 'one'});
  });

  test('one of the same name stays, and the new one goes next to it', () async {
    File(p.join(here.path, 'notas.txt')).writeAsStringSync('from the server');
    File(p.join(here.path, 'notas (1).txt')).writeAsStringSync('from before');
    expect(await import([picked('notas.txt', 'mine')]), ['notas (2).txt']);
    expect(found(), {
      'notas.txt': 'from the server',
      'notas (1).txt': 'from before',
      'notas (2).txt': 'mine',
    });
  });

  test('two picked with one name are both kept', () async {
    expect(
      await import([picked('.env', 'one', 'x'), picked('.env', 'two', 'y')]),
      ['.env', '.env (1)'],
    );
    expect(found(), {'.env': 'one', '.env (1)': 'two'});
  });

  test('a copy that fails says why, and leaves nothing half-written', () async {
    final gone = XFile(p.join(tmp.path, 'b.txt'));
    await expectLater(
      import([picked('a.txt', 'one'), gone]),
      throwsA(
        isA<FileError>()
            .having((e) => e.kind, 'kind', FileErrorKind.notFound)
            .having((e) => e.path, 'path', 'b.txt'),
      ),
    );
    expect(found(), {'a.txt': 'one'});
  });

  test('a folder that takes no files', () async {
    Process.runSync('chmod', ['500', here.path]);
    addTearDown(() => Process.runSync('chmod', ['700', here.path]));
    await expectLater(
      import([picked('a.txt', 'one')]),
      throwsA(
        isA<FileError>().having((e) => e.kind, 'kind', FileErrorKind.denied),
      ),
    );
  }, skip: Platform.isWindows ? 'POSIX permissions' : null);
}
