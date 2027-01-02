// What can be done with the files of one side: copied, opened, renamed,
// deleted… with the questions that go before and what is said after.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart' show openFiles;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/keys.dart';
import '../core/save_file.dart';
import '../core/settings.dart';
import '../core/visible_text.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/sftp.dart';
import '../ui/announce.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import 'dialogs.dart';
import 'import_files.dart';
import 'open_safety.dart';
import 'remote_edit.dart';
import 'sftp_controller.dart';

/// What the buttons, the menu, the keys and the mouse do with the files of
/// one side. It tells its listeners when [working] changes.
class FilePaneActions extends ChangeNotifier {
  FilePaneActions(this.ref, this.controller, this.side);

  final WidgetRef ref;
  final SftpController controller;
  final Side side;

  /// The pane's, where the questions open.
  BuildContext get context => ref.context;

  FilePane get pane => controller.pane(side);
  bool get remote => side == Side.remote;
  FilePane get other => controller.pane(remote ? Side.local : Side.remote);

  bool _disposed = false;

  /// Its pane may go while a file is brought in.
  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Files being brought in or saved elsewhere, on a phone.
  bool get working => _working > 0;
  int _working = 0;

  /// There is where to copy to: both ends, and a folder on view there.
  bool get joined => controller.connected != null && other.path.isNotEmpty;

  /// What is selected can be copied to the other side: the one rule, for
  /// the button, the menu and the keys.
  bool get canCopy =>
      joined && !controller.checking && pane.selection.isNotEmpty;

  /// Where a notice goes. With the pane gone (another tab in front, or a
  /// phone's other side) the window has it; with the tab closed, nobody
  /// waits for it.
  ScaffoldMessengerState? get _notices {
    if (context.mounted) return ScaffoldMessenger.of(context);
    return controller.isDisposed ? null : appMessenger.currentState;
  }

  void say(String text) {
    if (_notices case final notices?) showAnswerNotice(notices, text);
  }

  /// Runs a file operation; its error goes to a snackbar, in the words of
  /// `say` if it has any for it. True if it went well. Of what was stopped
  /// here nothing is said: whoever did it knows.
  Future<bool> _run(
    Future<void> Function() op, {
    String? Function(AppLocalizations l, FileError e)? say,
  }) async {
    try {
      await op();
      return true;
    } on FileError catch (e) {
      if (e.kind == FileErrorKind.cancelled) return false;
      if (_notices case final notices?) {
        final l = notices.context.l10n;
        _sayFailed(say?.call(l, e) ?? fileErrorText(l, e), e);
      }
      return false;
    }
  }

  /// Why nothing can be done with what has a name that is not text: it cannot
  /// be sent as it is, and what is shown in its place names something else.
  void sayUnnamed() => say(context.l10n.nameNotText);

  /// A failure in words, with the system's own if they say more.
  void _sayFailed(String text, Object e) {
    final notices = _notices;
    if (notices == null) return;
    hasDetails(e)
        ? showErrorNotice(notices, text, e)
        : showPlainErrorNotice(notices, text);
  }

  // Each takes what it acts on, and the folder it is in, as they were when
  // it was asked for: with its question open the listing of another folder
  // may arrive, or the tab be on another server.

  /// Shows what an action did in `dir`, with `name` selected, if the pane
  /// is still there.
  Future<void> _refreshAt(Folder dir, {String? name}) =>
      pane.refreshAt(dir.path, select: name);

  /// Whether `e`, in `dir`, opens like a folder; null if it cannot be told,
  /// and that is said. A link in a listing that has not ended is asked about
  /// here: taken for a file, the folder it leads to would be copied.
  Future<bool?> _isFolder(FileEntry e, Folder dir) async {
    if (e.isDir || pane.isFollowed(e.name)) return e.isDir;
    FileEntry? there;
    final known = await _run(
      () async => there = await dir.fs.stat(dir.at(e.name)),
    );
    return known ? there?.isDir ?? false : null;
  }

  /// Copies `paths`, which are of the side `from` and in `dir` if they were
  /// on view, into the folder `to` of the other.
  Future<void> copy(
    List<String> paths, {
    required Side from,
    Folder? dir,
    required Folder to,
  }) async {
    final l = context.l10n;
    final destDir = to.path;
    final server = to.server ?? dir?.server;
    if (destDir.isEmpty || paths.isEmpty || server == null) return;
    final where = from == Side.local ? controller.label : l.thisComputer;
    var left = 0;
    var unasked = false;
    final ok = await _run(
      () => controller.copy(
        from,
        paths,
        destDir,
        server: server,
        ask: (conflicts) async {
          // Looking may take a while: with the pane gone the window asks,
          // unless its tab was closed.
          final at = context.mounted
              ? context
              : controller.isDisposed
              ? null
              : appNavigator.currentContext;
          if (at == null || !at.mounted) {
            unasked = true;
            return null;
          }
          final answer = await askConflicts(
            at,
            conflicts: conflicts,
            total: paths.length,
            where: where,
            dest: destDir,
          );
          if (answer != null) {
            left = conflicts.where((v) => leavesOut(answer[v.source])).length;
          }
          return answer;
        },
      ),
    );
    // The queue only tells of what is copied.
    if (unasked) say(l.conflictUnasked(where));
    if (ok && left > 0) say(l.conflictSkipped(left, where));
  }

  /// Brings a remote file here and opens it with this computer's app for
  /// it, or one chosen; each save goes back up while this tab is open.
  Future<void> openHere(FileEntry e, Folder dir, {bool choose = false}) async {
    if (e.garbled) return sayUnnamed();
    final folder = await _isFolder(e, dir);
    final server = dir.server;
    if (folder == null || server == null || !context.mounted) return;
    if (folder) {
      if (pane.folder == dir) await pane.enter(e);
      return;
    }
    final l = context.l10n;
    Future<void> Function(String) opener = openWithSystem;
    if (choose) {
      if (Platform.isWindows) {
        opener = openWithChooser;
      } else {
        final program = await _askProgram(e.name);
        if (program == null || program.trim().isEmpty) return;
        opener = (path) => openWithProgram(path, program);
      }
    } else if (runsWhenOpened(e.name) case final type?) {
      // The system would run it, and the server wrote it.
      final run = await confirmAction(
        context,
        title: l.openRunsTitle(e.shownName),
        body: l.openRunsBody(type),
        action: l.openRunsAction,
        danger: true,
        icon: Icons.warning_amber_rounded,
        actionKey: const ValueKey('sftp.openRuns.run'),
      );
      if (!run || !context.mounted) return;
    }
    try {
      await controller.edits.open(dir.at(e.name), e, opener, server: server);
      if (context.mounted) {
        announce(context, l.openRemoteFollowing(e.shownName));
      }
    } on Object catch (error) {
      // Not only the server's: the program, or a disk with no room.
      final text = l.openRemoteFailed(e.shownName, errorReason(l, error));
      context.mounted ? _sayFailed(text, error) : showLateError(text, error);
    }
  }

  /// The program to open a file with, the last one used offered again.
  Future<String?> _askProgram(String name) async {
    final l = context.l10n;
    final last = ref.read(settingsProvider).openWith;
    final settings = ref.read(settingsProvider.notifier);
    final program = await askText(
      context,
      title: l.openWithTitle(visibleName(name)),
      action: l.openRemote,
      initial: last,
      label: l.openWithProgram,
      help: isApple ? l.openWithHelpMac : l.openWithHelp,
      fieldKey: const ValueKey('sftp.openWith.program'),
    );
    if (program != null && program.trim().isNotEmpty) {
      settings.update((s) => s.copyWith(openWith: program.trim()));
    }
    return program;
  }

  Future<void> copySelection() async {
    if (!canCopy) return;
    await copyEntries(pane.selection, pane.folder, to: other.folder);
  }

  Future<void> copyEntries(
    List<FileEntry> entries,
    Folder dir, {
    required Folder to,
  }) async {
    final named = _named(entries);
    if (named.isEmpty) return;
    final paths = [for (final e in named) dir.at(e.name)];
    await copy(paths, from: side, dir: dir, to: to);
  }

  /// Those of `entries` something can be done with; the rest is said to stay.
  List<FileEntry> _named(List<FileEntry> entries) {
    final named = [
      for (final e in entries)
        if (!e.garbled) e,
    ];
    if (entries.length > named.length) {
      named.isEmpty
          ? sayUnnamed()
          : say(context.l10n.namesNotText(entries.length - named.length));
    }
    return named;
  }

  /// Enters a folder. A file is copied to the other side, if `copies`.
  Future<void> activate(FileEntry e, {bool copies = true}) async {
    if (e.garbled) return sayUnnamed();
    final dir = pane.folder, to = other.folder;
    final folder = await _isFolder(e, dir);
    if (folder == null || !context.mounted || pane.folder != dir) return;
    if (folder) {
      await pane.enter(e);
    } else if (copies && joined) {
      await copyEntries([e], dir, to: to);
    }
  }

  /// Copies files the user picks (Files, Drive, Downloads…) into this
  /// side's folder, to upload from there.
  Future<void> importFilesInto(Folder dir) async {
    final picked = await openFiles();
    if (picked.isEmpty) return;
    var names = const <String>[];
    final ok = await _busy(
      () => _run(
        () async =>
            names = await importFiles(picked, dir: dir.path, fs: dir.fs),
      ),
    );
    // Its side may have gone from view; what it lists stays.
    await _refreshAt(dir, name: ok ? names.last : null);
  }

  /// Hands a file of this side to the system's "save to" sheet. Its copy
  /// may take a while: a dump, or a place in the cloud.
  Future<void> saveTo(FileEntry e, Folder dir) => _busy(() async {
    try {
      if (await exportFile(dir.at(e.name)) && context.mounted) {
        say(context.l10n.mobileSavedTo(e.shownName));
      }
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      showErrorNotice(
        ScaffoldMessenger.of(context),
        context.l10n.mobileSaveFailed(e.shownName),
        error,
      );
    }
  });

  /// Shows a bar over the listing while `work` goes on.
  Future<T> _busy<T>(Future<T> Function() work) async {
    _working++;
    _tell();
    try {
      return await work();
    } finally {
      _working--;
      _tell();
    }
  }

  /// With no folder on view there is nowhere to make one.
  Future<void> newFolder(Folder dir) async {
    if (dir.path.isEmpty) return;
    final l = context.l10n;
    final name = await askName(context, title: l.newFolder, action: l.create);
    if (name == null) return;
    final ok = await _run(() => dir.fs.mkdir(dir.at(name)));
    await _refreshAt(dir, name: ok ? name : null);
  }

  Future<void> rename(FileEntry e, Folder dir) async {
    if (e.garbled) return sayUnnamed();
    final l = context.l10n;
    final name = await askName(
      context,
      title: l.renameTitle(e.shownName),
      action: l.rename,
      initial: e.name,
    );
    if (name == null || name == e.name) return;
    final ok = await _run(() => dir.fs.rename(dir.at(e.name), dir.at(name)));
    await _refreshAt(dir, name: ok ? name : null);
  }

  Future<void> permissions(FileEntry e, Folder dir) async {
    if (e.garbled) return sayUnnamed();
    final l = context.l10n;
    final done = await showPermissions(
      context,
      entry: e,
      path: dir.at(e.name),
      fs: dir.fs,
    );
    if (done == null) return;
    if (done.stopped) {
      say(l.permStopped);
    } else if (done.changed > 1) {
      say(l.permApplied(done.changed));
    }
    await _refreshAt(dir);
  }

  /// One at a time on each side: how far it is shows over the list.
  Future<void> delete(List<FileEntry> entries, Folder dir) async {
    if (entries.isEmpty || pane.doing(FileTaskKind.deleting)) return;
    final l = context.l10n;
    final named = _named(entries);
    if (named.isEmpty) return;
    final ok = await confirmDelete(
      context,
      entries: named,
      host: remote ? controller.label : null,
    );
    if (!ok || pane.doing(FileTaskKind.deleting)) return;
    final task = FileTask(FileTaskKind.deleting, named.length);
    final paths = [for (final e in named) dir.at(e.name)];
    final gone = await _run(
      () => pane.during(task, () => dir.fs.remove(paths, task: task)),
      // It is in a folder that was to go, and stays with it.
      say: (l, e) => e.kind == FileErrorKind.badName
          ? l.deleteNotText(visibleName(e.path))
          : null,
    );
    if (task.cancelled) {
      say(l.deleteStopped(task.done));
    } else if (gone && task.told && context.mounted) {
      announce(context, l.deletingDone);
    }
    await _refreshAt(dir);
  }

  /// The path of each to the clipboard, a line each; with none, `dir`. With
  /// no folder on view there is none to copy: what was copied stays.
  void copyPaths(List<FileEntry> entries, Folder dir) {
    if (dir.path.isEmpty) return;
    final paths = entries.isEmpty
        ? [dir.path]
        : [for (final e in entries) dir.at(e.name)];
    unawaited(Clipboard.setData(ClipboardData(text: paths.join('\n'))));
  }
}
