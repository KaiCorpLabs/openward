import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/platform.dart';
import '../src/rust/api/sftp.dart';
import '../terminal/visible_text.dart' show visibleName;

/// The two sides of the browser.
enum Side { local, remote }

/// One side's file operations. Errors are [FileError]s.
abstract class FileSystem {
  /// Path rules: this machine's, or POSIX on the server.
  p.Context get paths;

  /// Where browsing starts.
  Future<String> home();
  Future<List<FileEntry>> list(String dir);

  /// Effective target metadata, following an explicitly selected root link.
  Future<FileEntry?> stat(String path);
  Future<void> mkdir(String path);

  /// Never over something that exists.
  Future<void> rename(String from, String to);
  Future<void> remove(List<String> paths);

  /// Returns how many entries changed.
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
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
  Future<List<FileEntry>> list(String dir) => localList(path: dir);

  @override
  Future<FileEntry?> stat(String path) => localStat(path: path);

  @override
  Future<void> mkdir(String path) => localMkdir(path: path);

  @override
  Future<void> rename(String from, String to) =>
      localRename(from: from, to: to);

  @override
  Future<void> remove(List<String> paths) => localRemove(paths: paths);

  @override
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
  }) async => (await localChmod(
    path: path,
    mode: mode,
    recursive: recursive,
    preserveSpecial: preserveSpecial,
  )).toInt();
}

class RemoteFileSystem implements FileSystem {
  const RemoteFileSystem(this.browser);

  final SftpBrowser browser;

  @override
  p.Context get paths => p.posix;

  @override
  Future<String> home() => browser.home();

  @override
  Future<List<FileEntry>> list(String dir) => browser.list(path: dir);

  @override
  Future<FileEntry?> stat(String path) => browser.stat(path: path);

  @override
  Future<void> mkdir(String path) => browser.mkdir(path: path);

  @override
  Future<void> rename(String from, String to) =>
      browser.rename(from: from, to: to);

  @override
  Future<void> remove(List<String> paths) => browser.remove(paths: paths);

  @override
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
  }) async => (await browser.chmod(
    path: path,
    mode: mode,
    recursive: recursive,
    preserveSpecial: preserveSpecial,
  )).toInt();
}

enum SortBy { name, size, modified }

/// What came of [FilePane.open].
enum Opened {
  /// The folder is on view.
  listed,

  /// Something else was opened meanwhile: that is what shows, or will.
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

/// One side of the browser: where it is, what is there, what is selected
/// and how it is shown.
class FilePane extends ChangeNotifier {
  FilePane(this.side, this.fs);

  final Side side;
  final FileSystem fs;

  /// The folder shown; empty until the first listing.
  String path = '';

  /// The home folder, shown as `~`.
  String? homePath;

  List<FileEntry> entries = const [];
  bool loading = false;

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
      _names = {for (final e in entries) e.name: NaturalName(e.name)};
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

  /// Shows the home folder. Where it is has to be asked, and that too may
  /// come late: what was opened meanwhile stays.
  Future<void> goHome() async {
    final asked = ++_opening;
    _going = null;
    _why = null;
    loading = true;
    error = null;
    _notify();
    try {
      final home = homePath = await fs.home();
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

  /// Lists `dir` and shows it. A folder that cannot be listed leaves the
  /// one shown, with the error. Only the latest call shows: an answer that
  /// comes late does not take the view back.
  Future<Opened> open(String dir, {bool keepSelection = false}) =>
      _open(dir, keepSelection: keepSelection);

  /// As [open]; `why`, if given, is the error that stays on view.
  Future<Opened> _open(
    String dir, {
    required bool keepSelection,
    FileError? why,
  }) async {
    final asked = ++_opening;
    _going = dir;
    _why = why;
    loading = true;
    _notify();
    try {
      final list = await fs.list(dir);
      if (asked != _opening) return Opened.superseded;
      final same = dir == path;
      path = dir;
      entries = list;
      error = why;
      _stale = false;
      if (!same || !keepSelection) {
        selected.clear();
        cursor = null;
        _anchor = null;
        filter = '';
      } else {
        final names = {for (final e in list) e.name};
        selected.retainWhere(names.contains);
        if (cursor != null && !names.contains(cursor)) cursor = null;
      }
      return Opened.listed;
    } on FileError catch (e) {
      if (asked != _opening) return Opened.superseded;
      error = why ?? e;
      if (_stale && !_disposed) {
        // Nobody left after all, and what was done here does not show yet.
        _stale = false;
        await _open(path, keepSelection: true, why: e);
      }
      return Opened.failed;
    } finally {
      if (asked == _opening) {
        _going = null;
        _why = null;
        loading = false;
        _notify();
      }
    }
  }

  /// The latest [open] or [goHome], to tell late answers.
  int _opening = 0;

  /// The folder being opened, until it answers.
  String? _going;

  /// The folder on view was to be listed again, and was not, with another
  /// one on its way.
  bool _stale = false;

  /// Why nobody left, while the folder on view is listed again after that:
  /// another [refresh] meanwhile keeps it on view too.
  FileError? _why;

  Future<void> refresh() => path.isEmpty
      ? Future.value()
      : _open(path, keepSelection: true, why: _why);

  /// Lists `dir` again if it is the one on view and nobody is leaving it:
  /// showing what a question or a copy did there must not undo a way
  /// elsewhere. If that way leads nowhere, it is listed then. With the tab
  /// closed there is nobody to show it to, nor a server to ask.
  Future<void> refreshAt(String dir) async {
    if (_disposed || path != dir || dir.isEmpty) return;
    if ((_going ?? dir) == dir) return refresh();
    _stale = true;
  }

  /// The folder above; selects the one it came from.
  Future<void> up() async {
    final from = path;
    final parent = paths.dirname(path);
    if (parent == path) return;
    await open(parent);
    final name = paths.basename(from);
    if (entries.any((e) => e.name == name)) {
      selected
        ..clear()
        ..add(name);
      cursor = _anchor = name;
      _notify();
    }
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

  @override
  void dispose() {
    _disposed = true;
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
