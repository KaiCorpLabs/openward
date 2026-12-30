import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'core_folder.dart';
import 'fakes.dart';

class _Core extends FakeOpenWard {
  @override
  bool isDisposed = false;
}

/// A folder where a file comes up each time it is deleted, `times` times.
class _Busy extends Fake implements Directory {
  _Busy(this.times);
  final int times;
  int tries = 0;
  bool _there = true;
  @override
  bool existsSync() => _there;
  @override
  Future<Directory> delete({bool recursive = false}) async {
    if (tries++ < times) {
      throw const FileSystemException('Deletion failed', '/the/folder');
    }
    _there = false;
    return this;
  }

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => [File('/the/folder/logs/one.json')];
}

void main() {
  late List<String> said;
  setUp(() {
    said = [];
    final real = debugPrint;
    debugPrint = (text, {wrapWidth}) => said.add(text ?? '');
    addTearDown(() => debugPrint = real);
  });

  test('a folder goes once its core has written everything', () async {
    final dir = await Directory.systemTemp.createTemp('openward-folder-');
    File('${dir.path}/logs/one.json').createSync(recursive: true);
    final core = _Core()
      ..settling = Completer()
      ..disk = Completer();
    var gone = false;
    final deleting = deleteCoreFolder(
      dir,
      core: core,
    ).whenComplete(() => gone = true);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(gone, isFalse, reason: 'a session is still ending');
    core.settling!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(gone, isFalse, reason: 'a document is not on disk');
    expect(dir.existsSync(), isTrue);

    core.disk!.complete();
    await deleting;
    expect(dir.existsSync(), isFalse);
    expect(said, isEmpty);
  });

  test('a core that was disposed is asked nothing', () async {
    final dir = await Directory.systemTemp.createTemp('openward-folder-');
    final core = _Core()
      ..isDisposed = true
      ..settling = Completer();
    await deleteCoreFolder(dir, core: core);
    expect(dir.existsSync(), isFalse);
  });

  test(
    'one that is written to meanwhile is tried again, and says so',
    () async {
      final dir = _Busy(2);
      await deleteCoreFolder(dir);
      expect(dir.tries, 3);
      expect(said.single, contains('one.json'));
    },
  );

  test('one that cannot be deleted fails, saying what it has', () async {
    final dir = _Busy(1 << 30);
    await expectLater(
      deleteCoreFolder(dir, patience: const Duration(milliseconds: 250)),
      throwsA(isA<FileSystemException>()),
    );
    expect(dir.tries, greaterThan(1));
    expect(said.last, contains('one.json'));
  });
}
