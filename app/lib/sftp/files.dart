import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/platform.dart';
import '../src/rust/api/sftp.dart';
import '../terminal/visible_text.dart' show visibleName;
import 'file_task.dart';

export 'file_task.dart';

/// The two sides of the browser.
enum Side { local, remote }

/// Part of a listing: more entries or, with `links`, links that came before,
/// now with where they lead: each takes the place of the one of its name.
typedef Listed = ({List<FileEntry> entries, bool links});

/// One side's file operations. Errors are [FileError]s.
abstract class FileSystem {
  /// Path rules: this machine's, or POSIX on the server.
  p.Context get paths;

  /// Where browsing starts.
  Future<String> home();

  /// What is in `dir`, as it comes. No more is asked for once nobody listens.
  Stream<Listed> list(String dir);

  /// Effective target metadata, following an explicitly selected root link.
  Future<FileEntry?> stat(String path);
  Future<void> mkdir(String path);

  /// Never over something that exists.
  Future<void> rename(String from, String to);

  /// Deletes them with all they hold. `task`, if given, follows it, and stops
  /// it: then it fails, and so it does with the first error.
  Future<void> remove(List<String> paths, {FileTask? task});

  /// Returns how many entries changed. `task` as in [remove].
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
    FileTask? task,
  });
}

class LocalFileSystem implements FileSystem {
  const LocalFileSystem();

  @override
  p.Context get paths => p.context;

  /// On a phone, the app's own folder, that the system's Files shows: on
  /// iOS, On My iPhone › OpenWard; on Android, the app's external one,
  /// through FilesProvider.kt. Elsewhere, the user's home.
  @override
  Future<String> home() async {
    if (Device.userFiles) return localHome();
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      if (external != null) return external.path;
    }
    return (await getApplicationDocumentsDirectory()).path;
  }

  @override
  Stream<Listed> list(String dir) =>
      localList(path: dir)
          .asStream()
          .map((entries) => (entries: entries, links: false));

  @override
  Future<FileEntry?> stat(String path) => localStat(path: path);

  @override
  Future<void> mkdir(String path) => localMkdir(path: path);

  @override
  Future<void> rename(String from, String to) =>
      localRename(from: from, to: to);

  @override
  Future<void> remove(List<String> paths, {FileTask? task}) =>
      localRemove(paths: paths);

  @override
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
    FileTask? task,
  }) async => (await localChmod(
    path: path,
    mode: mode,
    recursive: recursive,
    preserveSpecial: preserveSpecial,
  )).toInt();
}

/// The files of one server. The browser may come back on another one, or as
/// somebody else: by then all that is asked here fails, and is done nowhere
/// ([FileErrorKind.elsewhere]).
class RemoteFileSystem implements FileSystem {
  const RemoteFileSystem(this.browser, this.server);

  final SftpBrowser browser;

  /// As [SftpBrowser.server] says it; empty, none yet.
  final String server;

  @override
  p.Context get paths => p.posix;

  @override
  Future<String> home() => browser.home(server: server);

  @override
  Stream<Listed> list(String dir) {
    late final FileWork work;
    StreamSubscription<ListBatch>? from;
    late final StreamController<Listed> parts;
    parts = StreamController(
      onListen: () {
        work = browser.work();
        var over = false;
        from = browser
            .list(server: server, path: dir, work: work)
            .listen(
              (batch) {
                if (batch.entries.isNotEmpty) {
                  parts.add((entries: batch.entries, links: batch.links));
                }
                if (batch.error case final error?) parts.addError(error);
                over |= batch.done || batch.error != null;
              },
              onError: parts.addError,
              onDone: () {
                // Cut short, it is not all there is.
                if (!over) {
                  parts.addError(
                    FileError(kind: FileErrorKind.lost, path: dir, message: ''),
                  );
                }
                unawaited(parts.close());
              },
            );
      },
      // Nobody waits for it: the end of the listing would wait too.
      onCancel: () {
        work.cancel();
        unawaited(from?.cancel());
      },
    );
    return parts.stream;
  }

  @override
  Future<FileEntry?> stat(String path) =>
      browser.stat(server: server, path: path);

  @override
  Future<void> mkdir(String path) => browser.mkdir(server: server, path: path);

  @override
  Future<void> rename(String from, String to) =>
      browser.rename(server: server, from: from, to: to);

  @override
  Future<void> remove(List<String> paths, {FileTask? task}) => withWork(
    browser,
    task,
    (work) => browser.remove(server: server, paths: paths, work: work),
  );

  @override
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
    FileTask? task,
  }) async => (await withWork(
    browser,
    task,
    (work) => browser.chmod(
      server: server,
      path: path,
      mode: mode,
      recursive: recursive,
      preserveSpecial: preserveSpecial,
      work: work,
    ),
  )).toInt();
}

/// A folder, and whose files it is among. What is done with what was on view
/// takes this and not only its path: by the time it is done, the tab may be on
/// another server, where the same path is something else.
typedef Folder = ({FileSystem fs, String path});

extension FolderFiles on Folder {
  /// The path of `name`, in it.
  String at(String name) => fs.paths.join(path, name);

  /// The server it is on; null, it is of this computer.
  String? get server => switch (fs) {
    RemoteFileSystem(:final server) => server,
    _ => null,
  };
}

enum SortBy { name, size, modified }

/// What came of [FilePane.open].
enum Opened {
  /// The folder is on view: all of it or, with [FilePane.partial], what came
  /// before it was stopped or failed.
  listed,

  /// Something else was opened meanwhile: that is what shows, or will. Or it
  /// was stopped before anything came, and the view stays where it was.
  superseded,

  /// It could not be listed, and [FilePane.error] says why.
  failed,
}

extension FileEntryX on FileEntry {
  /// Opens like a folder: a directory or a link to one.
  bool get isDir => kind == FileKind.dir || linkDir;

  bool get hidden => name.startsWith('.');

  /// Its name to read, with what it would hide written out: whoever wrote
  /// the file chose it.
  String get shownName => visibleName(name);
}

/// How a listing ends.
enum _End { whole, failed, stopped, superseded }

/// A listing under way: what has come of it, and how it ends.
class _Listing {
  _Listing(this.dir);

  final String dir;

  /// All that has come: a new list with each part, as what is worked out of
  /// it goes by which one it is.
  List<FileEntry> entries = const [];

  /// The links whose target is not known yet.
  final Set<String> unfollowed = {};

  /// What has come is on view.
  bool shown = false;

  /// Why it failed.
  FileError? error;

  final _ended = Completer<_End>();
  StreamSubscription<Listed>? _from;
  Map<String, int>? _rows;

  /// Takes `parts` to the end; `onPart` is called after each one.
  Future<_End> take(Stream<Listed> parts, {required void Function() onPart}) {
    _from = parts.listen(
      (part) {
        _add(part);
        onPart();
      },
      onError: (Object e, StackTrace trace) {
        if (e is FileError) {
          error = e;
          leave(_End.failed);
        } else if (!_ended.isCompleted) {
          _ended.completeError(e, trace);
        }
      },
      onDone: () => leave(_End.whole),
    );
    return _ended.future;
  }

  void _add(Listed part) {
    if (!part.links) {
      entries = [...entries, ...part.entries];
      _rows = null;
      for (final e in part.entries) {
        if (e.kind == FileKind.link) unfollowed.add(e.name);
      }
      return;
    }
    final rows = _rows ??= {
      for (var i = 0; i < entries.length; i++) entries[i].name: i,
    };
    entries = [...entries];
    for (final e in part.entries) {
      if (rows[e.name] case final i?) entries[i] = e;
      unfollowed.remove(e.name);
    }
  }

  /// Ends it here: the rest is not asked for.
  void leave(_End how) {
    if (_ended.isCompleted) return;
    _ended.complete(how);
    unawaited(_from?.cancel());
  }
}

/// One side of the browser: where it is, what is there, what is selected
/// and how it is shown.
class FilePane extends ChangeNotifier {
  FilePane(this.side, this._fs);

  final Side side;

  /// Those of what is on view, always.
  FileSystem get fs => _fs;
  FileSystem _fs;

  /// The folder shown; empty until the first listing.
  String path = '';

  /// The same, to do something in it.
  Folder get folder => (fs: fs, path: path);

  /// The home folder, shown as `~`.
  String? homePath;

  List<FileEntry> entries = const [];
  bool loading = false;

  /// The folder on view was not listed to its end: there may be more.
  bool partial = false;

  /// Its [entries] are still coming.
  bool get coming => _listing?.shown ?? false;

  /// A listing can be [stop]ped, and there is something to stay with.
  bool get canStop => _listing != null && path.isNotEmpty;

  /// Whether it is known where `name`, a link, leads: that is asked once the
  /// rest has come. Of anything else it always is.
  bool isFollowed(String name) => !_unfollowed.contains(name);
  Set<String> _unfollowed = const {};

  /// Why the folder could not be listed.
  FileError? error;

  String filter = '';
  bool showHidden = false;
  SortBy sortBy = SortBy.name;
  bool ascending = true;

  final SelectedNames selected = SelectedNames();

  /// The row with the keyboard.
  String? cursor;
  String? _anchor;
  bool _disposed = false;

  /// What is being asked of many files of this side.
  final List<FileTask> tasks = [];

  bool doing(FileTaskKind kind) => tasks.any((t) => t.kind == kind);

  /// Does `op`, with `task` on view until it ends.
  Future<T> during<T>(FileTask task, Future<T> Function() op) async {
    tasks.add(task);
    _notify();
    try {
      return await op();
    } finally {
      task.end();
      tasks.remove(task);
      _notify();
    }
  }

  p.Context get paths => fs.paths;

  /// What shows, after the filter and the hidden files, sorted with folders
  /// first. Worked out again only when the listing or how it shows changes:
  /// rows, keys and the footer ask for it many times a frame. A letter in
  /// the filter goes over what is already in order.
  List<FileEntry> get visible {
    final all = _inOrder;
    final key = (filter, showHidden);
    final cached = _visible;
    if (cached != null && identical(all, _visibleFrom) && key == _visibleAs) {
      return cached;
    }
    final f = filter.toLowerCase();
    _visibleFrom = all;
    _visibleAs = key;
    _rowsByName = null;
    return _visible = [
      for (final e in all)
        if ((showHidden || !e.hidden) &&
            (f.isEmpty || e.name.toLowerCase().contains(f)))
          e,
    ];
  }

  List<FileEntry>? _visible;
  List<FileEntry>? _visibleFrom;
  Object? _visibleAs;

  /// Every entry, sorted. The names, split once per listing, are most of
  /// the work: another order keeps them.
  List<FileEntry> get _inOrder {
    final key = (sortBy, ascending);
    final listed = identical(entries, _sortedFrom);
    final cached = _sorted;
    if (cached != null && listed && key == _sortedAs) return cached;
    if (!listed) {
      _sortedFrom = entries;
      // One that comes in parts keeps those of the parts before.
      final before = _names;
      _names = {
        for (final e in entries) e.name: before[e.name] ?? NaturalName(e.name),
      };
    }
    final names = _names;
    int byName(FileEntry a, FileEntry b) =>
        names[a.name]!.compareTo(names[b.name]!);
    int by(FileEntry a, FileEntry b) => switch (sortBy) {
      SortBy.name => byName(a, b),
      SortBy.size => a.size.compareTo(b.size),
      SortBy.modified => (a.modified ?? 0).compareTo(b.modified ?? 0),
    };
    _sortedAs = key;
    return _sorted = [...entries]
      ..sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        final c = by(a, b);
        final r = ascending ? c : -c;
        return r != 0 ? r : byName(a, b);
      });
  }

  List<FileEntry>? _sorted;
  List<FileEntry>? _sortedFrom;
  Object? _sortedAs;
  Map<String, NaturalName> _names = const {};

  /// The row of `name` among the [visible]; -1 if it does not show.
  int indexOf(String name) {
    final shown = visible;
    final rows = _rowsByName ??= {
      for (var i = 0; i < shown.length; i++) shown[i].name: i,
    };
    return rows[name] ?? -1;
  }

  Map<String, int>? _rowsByName;

  /// The selected entries, in the order they show.
  List<FileEntry> get selection {
    final shown = visible;
    final cached = _selection;
    if (cached != null &&
        identical(shown, _selectionOf) &&
        selected.version == _selectionVersion) {
      return cached;
    }
    _selectionOf = shown;
    _selectionVersion = selected.version;
    final rows = [
      for (final name in selected)
        if (indexOf(name) case final i when i >= 0) i,
    ]..sort();
    return _selection = [for (final i in rows) shown[i]];
  }

  List<FileEntry>? _selection;
  List<FileEntry>? _selectionOf;
  int _selectionVersion = -1;

  int get selectedBytes => selection
      .where((e) => !e.isDir)
      .fold(0, (sum, e) => sum + e.size.toInt());

  String pathOf(String name) => paths.join(path, name);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// It is the side of `other` from now on. Nothing of the one before stays on
  /// view: it is not there.
  void moveTo(FileSystem other) {
    _leave();
    _fs = other;
    path = '';
    homePath = null;
    entries = const [];
    selected.clear();
    cursor = _anchor = _pressed = _wanted = null;
    filter = '';
    error = _why = null;
    _unfollowed = const {};
    loading = partial = _stale = false;
    _notify();
  }

  /// Shows the home folder. Where it is has to be asked, and that too may
  /// come late: what was opened meanwhile stays.
  Future<void> goHome() async {
    final asked = _leave();
    _why = null;
    loading = true;
    error = null;
    _notify();
    try {
      final from = fs;
      final home = await from.home();
      if (identical(from, fs)) homePath = home;
      if (asked == _opening && !_disposed) await open(home);
    } on FileError catch (e) {
      if (asked == _opening) error = e;
    } finally {
      if (asked == _opening) {
        loading = false;
        _notify();
      }
    }
  }

  /// Lists `dir` and shows it as it comes, the name `select` with the
  /// keyboard once it is there. A folder that cannot be listed leaves the one
  /// shown, with the error. Only the latest call shows: an answer that comes
  /// late does not take the view back. `onView` is called when what is on
  /// view is this one, which may be long before it ends.
  Future<Opened> open(
    String dir, {
    bool keepSelection = false,
    String? select,
    VoidCallback? onView,
  }) =>
      _open(dir, keepSelection: keepSelection, select: select, onView: onView);

  /// As [open]; `why`, if given, is the error that stays on view.
  Future<Opened> _open(
    String dir, {
    required bool keepSelection,
    String? select,
    VoidCallback? onView,
    FileError? why,
  }) async {
    if (_disposed) return Opened.failed;
    final asked = _leave();
    final listing = _listing = _Listing(dir);
    _why = why;
    loading = true;
    _notify();
    // Listed again, a folder changes at once when it ends: its rows would go
    // and come back, and the scroll with them. Another one takes the place of
    // the one on view as soon as there is something of it to see.
    final again = dir == path;

    void show() {
      if (!listing.shown) {
        listing.shown = true;
        if (!again) {
          _stale = false;
          _wanted = select;
        }
        if (!again || !keepSelection) {
          selected.clear();
          cursor = null;
          _anchor = null;
          filter = '';
        }
        path = dir;
        error = why;
        partial = false;
        _unfollowed = listing.unfollowed;
        onView?.call();
      }
      entries = listing.entries;
      if (again && keepSelection) {
        final names = {for (final e in entries) e.name};
        selected.retainWhere(names.contains);
        if (cursor != null && !names.contains(cursor)) cursor = null;
      }
      _selectWanted();
    }

    final _End end;
    try {
      end = await listing.take(
        fs.list(dir),
        onPart: () {
          if (again || asked != _opening) return;
          show();
          _notify();
        },
      );
    } catch (_) {
      // Nothing of files: a mistake of the app's.
      if (asked == _opening) {
        _listing = null;
        loading = false;
        _notify();
      }
      rethrow;
    }
    if (_disposed) return Opened.failed;
    if (asked != _opening) return Opened.superseded;
    switch (end) {
      case _End.whole:
        // Of an empty one no part came.
        if (!listing.shown) show();
        listing.unfollowed.clear();
      case _End.failed || _End.stopped when listing.shown:
        partial = true;
        error = listing.error ?? why;
      case _End.failed:
        error = why ?? listing.error;
      case _End.stopped || _End.superseded:
        break;
    }
    final opened = listing.shown
        ? Opened.listed
        : end == _End.failed
        ? Opened.failed
        : Opened.superseded;
    _listing = null;
    _why = null;
    loading = false;
    // Something was done in the folder on view since it was asked for, and it
    // may not show. Whoever stopped its listing does not want another.
    final stopped = end == _End.stopped && dir == path;
    if (_stale && !stopped) {
      _stale = false;
      await _open(
        path,
        keepSelection: true,
        why: opened == Opened.listed ? why : error,
      );
    } else {
      _stale = false;
      _wanted = null;
      _notify();
    }
    return opened;
  }

  /// Ends the listing under way, if there is one: only the latest shows.
  /// Returns what tells the next one.
  int _leave() {
    final listing = _listing;
    _listing = null;
    if (listing != null) {
      // Its folder may stay on view, with what came.
      if (listing.shown) partial = true;
      listing.leave(_End.superseded);
    }
    return ++_opening;
  }

  /// Asks for no more of the listing under way. What has come of the folder on
  /// view stays, and so does that folder if nothing came of another.
  void stop() => _listing?.leave(_End.stopped);

  /// The latest [open] or [goHome], to tell late answers.
  int _opening = 0;

  /// The latest [open], until it ends.
  _Listing? _listing;

  /// The folder on view is to be listed again when the listing under way
  /// ends: something was done there meanwhile. If that one is of another
  /// folder, only if it leads nowhere.
  bool _stale = false;

  /// Why nobody left, while the folder on view is listed again after that:
  /// another [refresh] meanwhile keeps it on view too.
  FileError? _why;

  Future<void> refresh() => path.isEmpty
      ? Future.value()
      : _open(path, keepSelection: true, why: _why);

  /// Lists `dir` again if it is the one on view, and then selects `select`:
  /// showing what a question or a copy did there must not undo a way
  /// elsewhere, nor begin a long listing again each time. While there is one
  /// under way it waits for it to end, and is not needed if that takes the
  /// view elsewhere. With the tab closed there is nobody to show it to, nor a
  /// server to ask.
  Future<void> refreshAt(String dir, {String? select}) async {
    if (_disposed || path != dir || dir.isEmpty) return;
    _wanted = select ?? _wanted;
    if (_listing == null) return refresh();
    _stale = true;
  }

  /// The name to select once it is listed, unless another is before.
  String? _wanted;

  void _selectWanted() {
    final name = _wanted;
    if (name == null || !entries.any((e) => e.name == name)) return;
    _wanted = null;
    selected
      ..clear()
      ..add(name);
    cursor = _anchor = name;
  }

  /// The folder above; selects the one it came from.
  Future<void> up() async {
    final parent = paths.dirname(path);
    if (path.isEmpty || parent == path) return;
    await open(parent, select: paths.basename(path));
  }

  Future<void> enter(FileEntry e) => open(pathOf(e.name));

  /// `typed` as a path: `~` is the home folder, and what does not start at
  /// the root goes from the folder on view. `..` is worked out on the text,
  /// as [up] does.
  String resolve(String typed) {
    final text = typed.trim();
    // As it is on view, whatever its name starts or ends with.
    if (typed == path || text.isEmpty) return path;
    // A drive alone is its root, where `paths` would see a name.
    final drive =
        paths.style == p.Style.windows && RegExp(r'^[A-Za-z]:$').hasMatch(text);
    if (drive) return '$text${paths.separator}';
    final home = homePath;
    final inHome =
        text == '~' ||
        text.startsWith('~/') ||
        text.startsWith('~${paths.separator}');
    return paths.normalize(
      home != null && inHome
          ? paths.join(home, '.${text.substring(1)}')
          : paths.join(path.isEmpty ? home ?? '/' : path, text),
    );
  }

  /// A click: just this row, or toggled (⌘), or a range from the last (⇧).
  void click(String name, {bool toggle = false, bool range = false}) {
    final anchor = _anchor;
    final a = range && anchor != null ? indexOf(anchor) : -1;
    final b = a < 0 ? -1 : indexOf(name);
    if (b >= 0) {
      final rows = visible.getRange(math.min(a, b), math.max(a, b) + 1);
      selected
        ..clear()
        ..addAll([for (final e in rows) e.name]);
    } else if (toggle) {
      if (!selected.remove(name)) selected.add(name);
      _anchor = name;
    } else {
      selected
        ..clear()
        ..add(name);
      _anchor = name;
    }
    cursor = name;
    _wanted = null;
    _notify();
  }

  /// A row pressed within the selection, until released or dragged.
  String? _pressed;

  /// A press on a row: a [click], except that a plain press on a selected
  /// row keeps the selection, to drag all of it.
  void press(String name, {bool toggle = false, bool range = false}) {
    _pressed = null;
    if (toggle || range || !selected.contains(name)) {
      click(name, toggle: toggle, range: range);
      return;
    }
    _pressed = name;
    cursor = name;
    _wanted = null;
    _notify();
  }

  /// Released without a drag: a press within the selection was a click
  /// there after all, as in the Finder.
  void release(String name) {
    if (_pressed != name) return;
    _pressed = null;
    click(name);
  }

  /// The press became a drag, or was cancelled: the selection stays.
  void keepSelection() => _pressed = null;

  /// Arrow keys: moves the keyboard row, extending the selection with ⇧.
  void moveCursor(int delta, {bool extend = false}) {
    final last = visible.length - 1;
    if (last < 0) return;
    final at = switch (cursor) {
      final name? => indexOf(name),
      null => -1,
    };
    final next = at < 0 ? (delta > 0 ? 0 : last) : (at + delta).clamp(0, last);
    final name = visible[next].name;
    click(name, range: extend);
    if (!extend) _anchor = name;
  }

  void selectAll() {
    selected
      ..clear()
      ..addAll(visible.map((e) => e.name));
    _wanted = null;
    _notify();
  }

  void setFilter(String text) {
    filter = text;
    _notify();
  }

  void toggleHidden() {
    showHidden = !showHidden;
    _notify();
  }

  void sort(SortBy by) {
    if (sortBy == by) {
      ascending = !ascending;
    } else {
      sortBy = by;
      ascending = by == SortBy.name;
    }
    _notify();
  }

  /// The path in parts for the breadcrumb: (label, path), the root first,
  /// always at hand; inside the home folder, `~` stands for the way there.
  List<(String, String)> crumbs() {
    if (path.isEmpty) return const [];
    final parts = paths.split(path);
    final root = parts.first;
    final out = [(root, root)];
    var next = 1;
    final home = homePath;
    if (home != null &&
        home != root &&
        (path == home || paths.isWithin(home, path))) {
      out.add(('~', home));
      next = paths.split(home).length;
    }
    for (var i = next; i < parts.length; i++) {
      out.add((parts[i], paths.joinAll(parts.sublist(0, i + 1))));
    }
    return out;
  }

  /// What was being asked of its files stops: with the tab closed nobody
  /// waits for it, nor sees how far it got.
  @override
  void dispose() {
    _disposed = true;
    _leave();
    for (final task in tasks) {
      task
        ..cancel()
        ..end();
    }
    super.dispose();
  }
}

/// The selected names. It counts its changes, so that what depends on it
/// is worked out again only when it changed.
class SelectedNames extends SetBase<String> {
  final _names = <String>{};

  /// Goes up with every change.
  int version = 0;

  @override
  bool add(String value) {
    final added = _names.add(value);
    if (added) version++;
    return added;
  }

  @override
  bool remove(Object? value) {
    final removed = _names.remove(value);
    if (removed) version++;
    return removed;
  }

  @override
  void clear() {
    if (_names.isNotEmpty) version++;
    _names.clear();
  }

  @override
  bool contains(Object? element) => _names.contains(element);

  @override
  String? lookup(Object? element) => _names.lookup(element);

  @override
  Iterator<String> get iterator => _names.iterator;

  @override
  int get length => _names.length;

  @override
  Set<String> toSet() => _names.toSet();
}

/// A name split once into its runs of digits and of the rest, to sort as
/// [compareNames] does without working it out for every comparison.
class NaturalName implements Comparable<NaturalName> {
  NaturalName(this.name)
    : _parts = [
        for (final m in _runs.allMatches(name.toLowerCase()))
          int.tryParse(m[0]!) ?? m[0]!,
      ];

  final String name;
  final List<Object> _parts;
  static final _runs = RegExp(r'(\d+)|(\D+)');

  @override
  int compareTo(NaturalName other) {
    final x = _parts, y = other._parts;
    for (var i = 0; i < x.length && i < y.length; i++) {
      final a = x[i], b = y[i];
      final c = a is int && b is int
          ? a.compareTo(b)
          : a.toString().compareTo(b.toString());
      if (c != 0) return c;
    }
    final c = x.length.compareTo(y.length);
    return c != 0 ? c : name.compareTo(other.name);
  }
}

/// Names as people sort them: case aside, and numbers by value
/// (`file2` before `file10`).
int compareNames(String a, String b) =>
    NaturalName(a).compareTo(NaturalName(b));
