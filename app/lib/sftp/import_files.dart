// A phone's files brought into the app's folder, to upload from there.

import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:path/path.dart' as p;

import '../src/rust/api/sftp.dart';
import 'files.dart';

/// Copies what the user picked into `dir` and returns the names there.
/// Never over a file of the same name: the new one goes next to it, as
/// "name (1).ext", like the core's "keep both". Each is copied under a
/// temporary name first, so one that is cut short is not taken for good.
/// Throws a [FileError]; the files before it are in.
Future<List<String>> importFiles(
  Iterable<XFile> picked, {
  required String dir,
  required FileSystem fs,
}) async {
  final names = <String>[];
  for (final file in picked) {
    final part = fs.paths.join(
      dir,
      '.${file.name}.ow-${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      await File(file.path).copy(part);
      names.add(await _settle(fs, part, dir, file.name));
    } on FileSystemException catch (e) {
      // The core's own error type, which is neither.
      // ignore: only_throw_errors
      throw _asFileError(e, file.name);
    } finally {
      await _discard(part);
    }
  }
  return names;
}

/// Gives `part` its name, or the first free one after it.
Future<String> _settle(
  FileSystem fs,
  String part,
  String dir,
  String name,
) async {
  final ext = p.extension(name);
  final stem = name.substring(0, name.length - ext.length);
  for (var n = 0; ; n++) {
    final candidate = n == 0 ? name : '$stem ($n)$ext';
    try {
      await fs.rename(part, fs.paths.join(dir, candidate));
      return candidate;
    } on FileError catch (e) {
      if (e.kind != FileErrorKind.exists) rethrow;
    }
  }
}

/// What is left of a copy that did not finish. Once it has its name there
/// is nothing.
Future<void> _discard(String part) async {
  try {
    await File(part).delete();
  } on FileSystemException {
    /* Not there. */
  }
}

FileError _asFileError(FileSystemException e, String name) => FileError(
  // The same numbers on Android and iOS.
  kind: switch (e.osError?.errorCode) {
    2 => FileErrorKind.notFound,
    1 || 13 => FileErrorKind.denied,
    _ => FileErrorKind.other,
  },
  path: name,
  message: e.toString(),
);
