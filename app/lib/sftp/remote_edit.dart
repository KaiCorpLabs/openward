// Remote files opened in an app of this computer: a copy here, followed
// while the SFTP tab is open; each time it is saved it goes back up, and
// if the server's changed meanwhile, the user is asked first.

import 'dart:async';
import 'dart:convert' show Utf8Codec;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher_string.dart';

import '../core/providers.dart' show vaultOpen;
import '../src/rust/api/app.dart';
import '../src/rust/api/sftp.dart';
import 'dialogs.dart' show askChangedThere, sayUploadFailed;
import 'open_safety.dart';
import 'transfers.dart';

/// How the folders of the copies start, in the system's temporary folder.
const openCopiesPrefix = 'vaelik-open-';

/// Held while its folder is in use: a later start leaves it alone.
const _lockName = '.vaelik-lock';

/// The folders this run made: its own lock does not keep them from it.
final _ours = <String>{};

/// A file here at a moment: when it was written and its size.
typedef _Look = (DateTime, int);

/// How the file at `path` is now; null if it is not there (deleted, or a
/// program that is putting another in its place).
_Look? _look(String path) => _asLook(FileStat.statSync(path));

/// The same, without waiting for the disk.
Future<_Look?> _lookLater(String path) async =>
    _asLook(await FileStat.stat(path));

_Look? _asLook(FileStat stat) =>
    stat.type == FileSystemEntityType.file ? (stat.modified, stat.size) : null;

enum EditFailureKind {
  /// Its copy was cancelled in the queue, or taken out of it.
  cancelled,

  /// The program asked for did not start.
  noProgram,

  /// No app of this computer opened it.
  noApp,
}

/// Why a remote file did not open here, or did not go up, when no file had
/// the fault ([FileError]).
class EditFailure implements Exception {
  const EditFailure(this.kind, {this.program = '', this.detail = ''});

  final EditFailureKind kind;

  /// The one asked for.
  final String program;

  /// The system's own words, for «Detalles».
  final String detail;

  @override
  String toString() => detail;
}

/// One remote file with its copy here.
class RemoteEdit {
  RemoteEdit({
    required this.remote,
    required this.local,
    required this.server,
    required this.remoteModified,
    required (DateTime, int) now,
  }) : _seen = now,
       _same = now;

  /// Its path on the server.
  final String remote;

  /// Its copy on this computer.
  final String local;

  /// The server it came from ([SftpBrowser.server]). On another, a file with
  /// the same path is another file: nothing goes up while the tab is there.
  final String server;

  /// The server's modification time when this copy and its file were last
  /// the same (seconds since the epoch): brought, or uploaded.
  int? remoteModified;

  /// The copy as last seen. A save changes it.
  _Look _seen;

  /// The copy when it was last the same as the server's.
  _Look _same;

  /// When it last went up; null if not yet.
  DateTime? uploaded;

  /// Why the last upload failed; null if it did not.
  Object? failure;

  /// The server's changed too, and it was not uploaded over it.
  bool conflict = false;

  /// On its way up, or being asked about.
  bool busy = false;

  String get name => remote.split('/').last;

  /// The copy has changes that the server does not.
  bool get unsaved {
    final now = _look(local);
    return now != null && now != _same;
  }
}

/// What to do when the server's file changed since it was opened: true
/// uploads over it.
typedef ChangedThere = Future<bool> Function(RemoteEdit edit);

/// The files of one SFTP tab opened here.
class RemoteEdits extends ChangeNotifier {
  RemoteEdits({required this.app, required this.browser, required this.queue});

  final Vaelik app;
  final SftpBrowser browser;
  final TransferQueue queue;

  /// Asked when the server's copy changed. It belongs to no view: the save
  /// may come with another tab in front, or after the view that opened the
  /// file is gone.
  ChangedThere onChangedThere = askChangedThere;

  /// Told when a save does not go up, for the same reason.
  void Function(RemoteEdit edit) onUploadFailed = sayUploadFailed;

  final List<RemoteEdit> edits = [];

  /// Those no longer followed: their copies stay until the tab closes.
  final List<RemoteEdit> _stopped = [];

  /// The copies with changes the server does not have, which go when the
  /// tab closes; also those no longer followed.
  List<RemoteEdit> get unsaved => [
    for (final e in [...edits, ..._stopped])
      if (e.unsaved) e,
  ];

  Timer? _watch;
  bool _disposed = false;

  /// The folder the copies go to, made once, for this user alone: the
  /// files may hold secrets. It goes with the tab; if the app ends first,
  /// the next start takes it ([cleanStaleOpenCopies]).
  Directory? _dir;
  RandomAccessFile? _lock;
  Directory get _folder {
    final made = _dir;
    if (made != null) return made;
    final dir = Directory.systemTemp.createTempSync(openCopiesPrefix);
    if (!Platform.isWindows) Process.runSync('chmod', ['700', dir.path]);
    _ours.add(dir.path);
    _lock = File('${dir.path}/$_lockName').openSync(mode: FileMode.write)
      ..lockSync();
    return _dir = dir;
  }

  /// Brings `remote`, of `server`, here and calls `opener` with its copy; from
  /// then on, each save goes up. One open already is opened again, not copied.
  /// If nothing opens a new one, there is nothing to follow.
  Future<void> open(
    String remote,
    FileEntry entry,
    Future<void> Function(String local) opener, {
    required String server,
  }) async {
    final had = edits
        .where((e) => e.remote == remote && e.server == server)
        .firstOrNull;
    if (had != null) return opener(had.local);
    // A folder of its own: two files of the same name do not meet.
    final dir = Directory(
      '${_folder.path}/${DateTime.now().microsecondsSinceEpoch}',
    )..createSync(recursive: true);
    await _transfer(TransferDirection.download, server, remote, dir.path);
    if (_disposed) return;
    final local = '${dir.path}/${entry.name}';
    await markFromOutside(local);
    final now = _look(local);
    if (now == null) throw FileSystemException('The copy is not there', local);
    final edit = RemoteEdit(
      remote: remote,
      local: local,
      server: server,
      remoteModified: entry.modified,
      now: now,
    );
    edits.add(edit);
    notifyListeners();
    _watch ??= Timer.periodic(const Duration(seconds: 1), (_) {
      // The disk has not answered the last one yet.
      if (_looking == 0) unawaited(check());
    });
    try {
      await opener(local);
    } on Object {
      _forget(edit);
      rethrow;
    }
  }

  /// Stops following `edit`: its saves stay here.
  void stop(RemoteEdit edit) {
    if (edits.remove(edit)) _stopped.add(edit);
    _unwatch();
    notifyListeners();
  }

  /// Leaves `edit` as if it had never been here, its copy too; one with
  /// changes the server does not have stays.
  void _forget(RemoteEdit edit) {
    if (_disposed || edit.unsaved || !edits.remove(edit)) return;
    _unwatch();
    try {
      File(edit.local).parent.deleteSync(recursive: true);
    } on FileSystemException {
      // Something holds it: it goes with the tab.
    }
    notifyListeners();
  }

  /// With nothing left to follow, stops looking.
  void _unwatch() {
    if (edits.isNotEmpty) return;
    _watch?.cancel();
    _watch = null;
  }

  /// Completes once the vault is open. Locked, the core answers nothing
  /// about the server or the queue: that is not a failure, it waits.
  Future<void> _opened() async {
    while (!_disposed && !vaultOpen(app)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// How `e` is on its server now. One that the lock cut off is asked again.
  Future<FileEntry?> _stat(RemoteEdit e) async {
    while (true) {
      await _opened();
      try {
        return await browser.stat(server: e.server, path: e.remote);
      } on Object {
        if (_disposed || vaultOpen(app)) rethrow;
      }
    }
  }

  /// Uploads the copies saved since they were last seen; those saved while
  /// the vault is locked, once it opens.
  Future<void> check() async {
    if (!vaultOpen(app)) return;
    for (final e in [...edits]) {
      if (await _saved(e)) await upload(e);
    }
  }

  /// Looks that the disk has not answered.
  int _looking = 0;

  /// Whether `e` was saved since it was last seen. The answer is of a moment
  /// ago: not if it went up meanwhile, or is on its way.
  Future<bool> _saved(RemoteEdit e) async {
    if (e.busy) return false;
    final seen = e._seen;
    _looking++;
    final _Look? now;
    try {
      now = await _lookLater(e.local);
    } finally {
      _looking--;
    }
    return now != null &&
        now != seen &&
        !_disposed &&
        !e.busy &&
        e._seen == seen &&
        edits.contains(e);
  }

  /// Uploads what was saved a moment ago, or waits for it if it is on its
  /// way, without asking anything: if the server's changed too, or it
  /// cannot be, it stays here and says so. With the vault locked none can.
  Future<void> flush() async {
    if (!vaultOpen(app)) return;
    for (final e in [...edits]) {
      while (e.busy && !_disposed) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (e.unsaved && !e.conflict && e.failure == null) {
        await _upload(e, (_) async => false);
      }
    }
  }

  /// Uploads `e`'s copy as it is now. If the server's changed since they
  /// were the same, only `over` it, or if the user says so.
  Future<void> upload(RemoteEdit e, {bool over = false}) =>
      _upload(e, over ? (_) async => true : (e) => onChangedThere(e));

  Future<void> _upload(RemoteEdit e, ChangedThere ask) async {
    var now = _look(e.local);
    if (e.busy || _disposed || now == null) return;
    e.busy = true;
    _tell();
    try {
      final there = await _stat(e);
      final changed =
          there != null &&
          e.remoteModified != null &&
          there.modified != e.remoteModified;
      if (changed && !await ask(e)) {
        // Kept here. The server's time stays the one this copy comes from,
        // so the next save finds it changed still, and asks again.
        e
          .._seen = now
          ..conflict = true
          ..failure = null;
        return;
      }
      if (_disposed) return;
      final dir = e.remote.contains('/')
          ? e.remote.substring(0, e.remote.lastIndexOf('/'))
          : '.';
      // Saved again while it was asked: that is what goes up.
      now = _look(e.local) ?? now;
      await _transfer(
        TransferDirection.upload,
        e.server,
        e.local,
        dir.isEmpty ? '/' : dir,
      );
      e
        ..remoteModified = (await _stat(e))?.modified
        .._seen = now
        .._same = now
        ..uploaded = DateTime.now()
        ..conflict = false
        ..failure = null;
    } on Object catch (error) {
      e
        .._seen = now!
        ..failure = error;
    } finally {
      e.busy = false;
      _tell();
    }
    if (e.failure != null && !_disposed) onUploadFailed(e);
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  /// Queues one copy, from or to `server`, and waits for it to end.
  Future<void> _transfer(
    TransferDirection direction,
    String server,
    String source,
    String destDir,
  ) async {
    BigInt id;
    do {
      await _opened();
      if (_disposed) return;
      id = app.transfer(
        browser: browser,
        server: server,
        direction: direction,
        sources: [
          TransferSource(path: source, onConflict: ConflictChoice.replace),
        ],
        destDir: destDir,
        interactive: true,
      );
      // It locked right then, and nothing was queued.
    } while (id == BigInt.zero && !vaultOpen(app));
    // Before anyone hears of it.
    queue.toldApart.add(id);
    try {
      await _ended(id);
    } finally {
      queue.toldApart.remove(id);
    }
  }

  /// Waits for the copy `id` to end.
  Future<void> _ended(BigInt id) async {
    var told = queue.poke();
    while (!_disposed) {
      final job = queue.jobs.where((j) => j.id == id).firstOrNull;
      switch (job?.state) {
        case TransferState.done:
          return;
        case TransferState.failed || TransferState.cancelled:
        case null when told:
          // The core's own error type (generated), as the queue shows it.
          // ignore: only_throw_errors
          throw job?.error ?? const EditFailure(EditFailureKind.cancelled);
        default:
      }
      // The queue asks the core while anything moves: here it is only read.
      if (queue.watching) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }
      // Paused, or locked: it goes on, and how it went is known once it opens.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await _opened();
      if (!_disposed) told = queue.poke();
    }
  }

  /// The tab closes: nothing goes up any more, and the copies go.
  @override
  void dispose() {
    _disposed = true;
    _watch?.cancel();
    final dir = _dir;
    if (dir != null) {
      _lock?.closeSync();
      _ours.remove(dir.path);
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Open in a program that holds it (Windows): the next start's.
      }
    }
    super.dispose();
  }
}

/// Copies `e`'s copy, as it is now, into `dir`, under its own name or, if
/// that is taken, a free one: nothing there is written over. The mark of
/// having come from outside ([markFromOutside]) goes with it.
Future<String> keepCopy(RemoteEdit e, String dir) async {
  final name = p.basename(e.local);
  final stem = p.basenameWithoutExtension(name), ext = p.extension(name);
  for (var n = 0; ; n++) {
    final to = p.join(dir, n == 0 ? name : '$stem ($n)$ext');
    if (await FileSystemEntity.type(to, followLinks: false) !=
        FileSystemEntityType.notFound) {
      continue;
    }
    await File(e.local).copy(to);
    return to;
  }
}

/// Deletes the copies an earlier run left in `temp` (the system's
/// temporary folder): those whose lock is free, as the run that held it
/// ended however it ended; and those of a version before the lock, a day
/// on. Another Vaelik that is open keeps its own. Only folders: a link
/// of that name is not followed.
Future<void> cleanStaleOpenCopies({Directory? temp, DateTime? now}) async {
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 1));
  try {
    await for (final e in (temp ?? Directory.systemTemp).list(
      followLinks: false,
    )) {
      final name = e.path.substring(
        e.path.lastIndexOf(Platform.pathSeparator) + 1,
      );
      if (e is! Directory || !name.startsWith(openCopiesPrefix)) continue;
      if (_ours.contains(e.path)) continue;
      try {
        if (await _left(e, cutoff)) await e.delete(recursive: true);
      } on FileSystemException {
        // Someone else's, or in use: it stays.
      }
    }
  } on FileSystemException {
    // No temporary folder to look in.
  }
}

/// Whether `dir`'s run is over.
Future<bool> _left(Directory dir, DateTime cutoff) async {
  final stat = await dir.stat();
  // Ours are 0700; one of another user's would not open anyway.
  if (!Platform.isWindows && stat.mode & 0x1ff != 0x1c0) return false;
  final lock = File('${dir.path}/$_lockName');
  if (!await lock.exists()) return stat.modified.isBefore(cutoff);
  final held = await lock.open(mode: FileMode.append);
  try {
    await held.lock();
    return true;
  } on FileSystemException {
    return false;
  } finally {
    await held.close();
  }
}

/// Runs `exe`, or throws what `failed` makes of the system's words. With
/// `wait` it is one that hands the file over and ends (`open`), so how it
/// ended counts; without, it may be the program itself, which stays while
/// the file is open: one that starts and fails later is not noticed.
Future<void> _launch(
  String exe,
  List<String> args,
  EditFailure Function(String detail) failed, {
  bool wait = false,
}) async {
  try {
    if (!wait) {
      await Process.start(exe, args, mode: ProcessStartMode.detached);
      return;
    }
    final ended = await Process.run(
      exe,
      args,
      stdoutEncoding: null,
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (ended.exitCode == 0) return;
    throw failed('$exe: ${ended.exitCode}\n${ended.stderr}'.trim());
  } on ProcessException catch (e) {
    throw failed('$e');
  }
}

/// Opens `path` with this computer's app for it. `os` is
/// [Platform.operatingSystem]'s name, to try another's way.
Future<void> openWithSystem(String path, {String? os}) async {
  EditFailure failed(String detail) =>
      EditFailure(EditFailureKind.noApp, detail: detail);
  switch (os ?? Platform.operatingSystem) {
    case 'macos':
      await _launch('open', [path], failed, wait: true);
    case 'windows':
      // ShellExecute with the path as the file to open: no `cmd` reads
      // the name, which the server chose (`x&calc` ran `calc`). The plain
      // path, not a file: URL: nothing to encode and decode on the way.
      if (!await launchUrlString(path)) await openWithChooser(path);
    default:
      await _launch('xdg-open', [path], failed);
  }
}

/// Opens `path` with `program`: an app's name or bundle on macOS
/// (`TextEdit`, `/Applications/Visual Studio Code.app`), a command
/// elsewhere (`code --wait`, `"/opt/My Editor/bin/edit" -n`).
Future<void> openWithProgram(String path, String program) async {
  final asked = program.trim();
  // The path of a program, spaces and all, needs no quotes on its own.
  final whole = p.isAbsolute(asked) && FileSystemEntity.isFileSync(asked);
  final words = whole ? [asked] : splitCommand(asked);
  final exe = words.firstOrNull ?? '';
  if (exe.isEmpty) throw EditFailure(EditFailureKind.noProgram, program: asked);
  if (Platform.isMacOS &&
      !whole &&
      !exe.startsWith('/usr') &&
      !asked.contains('/bin/')) {
    // An app's name is all of it, spaces and apostrophes too; only a pair
    // of quotes round it is not.
    final quoted = RegExp(r'''^(["'])(.*)\1$''').firstMatch(asked);
    final app = quoted?[2] ?? asked;
    await _launch(
      'open',
      ['-a', app, path],
      (detail) =>
          EditFailure(EditFailureKind.noProgram, program: app, detail: detail),
      wait: true,
    );
    return;
  }
  await _launch(
    exe,
    [...words.skip(1), path],
    (detail) =>
        EditFailure(EditFailureKind.noProgram, program: exe, detail: detail),
  );
}

/// The words of a typed command. Spaces separate them, unless they are
/// within quotes, simple or double; one left open ends with the text. No
/// shell reads it: `$` and `*` are only letters, and so is a backslash.
List<String> splitCommand(String text) {
  final words = <String>[];
  final word = StringBuffer();
  // `""` is a word too, an empty one.
  var within = false;
  String? quote;
  for (final ch in text.split('')) {
    if (quote != null) {
      ch == quote ? quote = null : word.write(ch);
    } else if (ch == '"' || ch == "'") {
      quote = ch;
      within = true;
    } else if (ch.trim().isNotEmpty) {
      word.write(ch);
      within = true;
    } else if (within) {
      words.add('$word');
      word.clear();
      within = false;
    }
  }
  if (within) words.add('$word');
  return words;
}

/// Windows' own «Open with» dialog for `path`.
Future<void> openWithChooser(String path) => Process.start('rundll32.exe', [
  'shell32.dll,OpenAs_RunDLL',
  path,
], mode: ProcessStartMode.detached);
