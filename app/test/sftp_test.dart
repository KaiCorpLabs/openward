import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/sftp/dialogs.dart';
import 'package:vaelik/sftp/files.dart';
import 'package:vaelik/sftp/format.dart';
import 'package:vaelik/sftp/queue_view.dart';
import 'package:vaelik/sftp/transfers.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/widgets.dart';

import 'fakes.dart';
import 'sftp_fakes.dart' show FakeServer, FakeWork, fileEntry;

FileEntry entry(
  String name, {
  FileKind kind = FileKind.file,
  int size = 0,
  int? modified,
  int? mode,
  bool linkDir = false,
  String? owner,
}) => FileEntry(
  name: name,
  garbled: false,
  kind: kind,
  linkDir: linkDir,
  size: size,
  modified: modified,
  mode: mode,
  owner: owner,
);

/// A server in memory: folder paths and what is in them.
class FakeFiles implements FileSystem {
  FakeFiles(this.tree, {this.statResult});

  Future<FileEntry?> Function(String)? statResult;

  final Map<String, List<FileEntry>> tree;

  @override
  p.Context get paths => p.posix;

  @override
  Future<String> home() async => '/home/demo';

  @override
  Stream<Listed> list(String dir) async* {
    final found = tree[dir];
    if (found == null) {
      // The core's own error type, which is neither.
      // ignore: only_throw_errors
      throw FileError(kind: FileErrorKind.denied, path: dir, message: '');
    }
    yield (entries: found, links: false);
  }

  @override
  Future<FileEntry?> stat(String path) async {
    if (statResult case final result?) return result(path);
    for (final e in tree[paths.dirname(path)] ?? <FileEntry>[]) {
      if (e.name == paths.basename(path)) return e;
    }
    return null;
  }

  @override
  Future<void> mkdir(String path) async {}

  @override
  Future<void> rename(String from, String to) async {}

  @override
  Future<void> remove(List<String> paths, {FileTask? task}) async {}

  @override
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
    FileTask? task,
  }) async {
    chmods.add((path, mode, recursive, preserveSpecial));
    return 1;
  }

  final chmods = <(String, int, bool, bool)>[];
}

/// A server whose `/slow` answers only when told to.
class SlowFiles extends FakeFiles {
  SlowFiles(super.tree);

  final slow = Completer<void>();

  @override
  Stream<Listed> list(String dir) async* {
    if (dir == '/slow') await slow.future;
    yield* super.list(dir);
  }
}

/// A server whose listings come as the test says.
class LiveFiles extends FakeFiles {
  LiveFiles() : super({});

  /// The folders asked for, in order.
  final asked = <String>[];

  /// Those nobody waited for to the end.
  final left = <String>[];
  late StreamController<Listed> _parts;

  @override
  Stream<Listed> list(String dir) {
    asked.add(dir);
    var ended = false;
    // Ended, or left, by each test.
    // ignore: close_sinks
    late final StreamController<Listed> parts;
    parts = StreamController(
      onCancel: () {
        if (!ended && !parts.isClosed) left.add(dir);
        ended = true;
      },
    );
    return (_parts = parts).stream;
  }

  /// More of the latest.
  Future<void> give(List<FileEntry> entries, {bool links = false}) {
    _parts.add((entries: entries, links: links));
    return pumpEventQueue();
  }

  Future<void> end([FileErrorKind? why]) {
    if (why != null) {
      _parts.addError(FileError(kind: why, path: asked.last, message: ''));
    }
    unawaited(_parts.close());
    return pumpEventQueue();
  }
}

/// A server that changes permissions once told to.
class ApplyingFiles extends FakeFiles {
  ApplyingFiles()
    : super(
        {},
        statResult: (_) async =>
            entry('run.sh', kind: FileKind.dir, mode: 0x1ed),
      );

  final server = FakeServer();
  final applied = Completer<void>();

  @override
  Future<int> chmod(
    String path,
    int mode, {
    required bool recursive,
    bool preserveSpecial = true,
    FileTask? task,
  }) => task!.follow(server, (work) async {
    await applied.future;
    (work as FakeWork).check();
    return 9;
  });
}

/// This machine's side as it would be on Windows.
class WindowsFiles extends FakeFiles {
  WindowsFiles() : super({});

  @override
  p.Context get paths => p.windows;
}

/// A server that says where home is when told to.
class LateHome extends FakeFiles {
  LateHome(this.where, super.tree);

  final Completer<String> where;

  @override
  Future<String> home() => where.future;
}

TransferView job({
  int id = 1,
  TransferState state = TransferState.running,
  TransferDirection direction = TransferDirection.upload,
  String name = 'build.tar.gz',
  String dir = '/Users/ana/dist',
  int total = 0,
  int done = 0,
  double rate = 0,
  int skipped = 0,
  int sources = 1,
  int? uncopied,
  List<FileError> uncopiedWhy = const [],
  List<String> incomplete = const [],
  List<TransferNote> notes = const [],
  TransferWait? waits,
  FileError? error,
}) => TransferView(
  id: BigInt.from(id),
  direction: direction,
  name: name,
  source: '$dir/$name',
  sources: sources,
  destDir: '/var/www/app',
  host: 'web-1',
  isDir: false,
  files: 1,
  filesDone: 0,
  skipped: skipped,
  uncopied: uncopied ?? uncopiedWhy.length,
  uncopiedWhy: uncopiedWhy,
  incomplete: incomplete,
  notes: notes,
  total: total,
  done: done,
  rate: rate,
  state: state,
  waits: waits,
  error: error,
);

void main() {
  late AppLocalizations es;
  late AppLocalizations en;

  setUpAll(() async {
    await initializeDateFormatting('es');
    await initializeDateFormatting('en');
    es = lookupAppLocalizations(const Locale('es'));
    en = lookupAppLocalizations(const Locale('en'));
  });

  test('names sort as people expect', () {
    final names = ['file10', 'File2', 'file1', 'b', 'a10b', 'a9b'];
    names.sort(compareNames);
    expect(names, ['a9b', 'a10b', 'b', 'file1', 'File2', 'file10']);
  });

  /// A big folder is sorted once per change, not once per row, key or
  /// footer that asks: ⌘A and an arrow fit in a frame.
  test(
    'a folder of 5000 files is sorted once, however often it is asked',
    () async {
      final pane = FilePane(
        Side.remote,
        FakeFiles({
          '/big': [for (var i = 0; i < 5000; i++) entry('file$i.log', size: i)],
        }),
      );
      await pane.open('/big');
      final shown = pane.visible;
      expect(shown.take(3).map((e) => e.name), [
        'file0.log',
        'file1.log',
        'file2.log',
      ]);
      pane.selectAll();
      final chosen = pane.selection;
      expect(chosen.length, 5000);
      // That they are the same lists is what tells: no time limit would hold
      // on every machine.
      for (var i = 0; i < 5000; i++) {
        expect(identical(pane.visible, shown), isTrue);
        expect(identical(pane.selection, chosen), isTrue);
      }
      pane.selected.remove('file0.log');
      expect(pane.selection.length, 4999);
      pane.setFilter('file1');
      expect(identical(pane.visible, shown), isFalse);
    },
  );

  /// A letter in the filter goes over what is in order; it does not sort
  /// the folder again. The times are printed: they are what the finding was
  /// about, and no limit in them would hold on every machine.
  test('the order is worked out once, not per letter', () async {
    for (final n in [10000, 50000]) {
      final pane = FilePane(
        Side.remote,
        FakeFiles({
          '/big': [
            for (var i = 0; i < n; i++)
              entry('file-${(i * 7919) % n}.log', size: i),
          ],
        }),
      );
      await pane.open('/big');
      Duration time(void Function() work) {
        final watch = Stopwatch()..start();
        work();
        return watch.elapsed;
      }

      final first = time(() => pane.visible);
      final letters = time(() {
        for (var i = 1; i <= 10; i++) {
          pane.setFilter('file-9.log'.substring(0, i));
          pane.visible;
        }
      });
      expect(pane.visible.single.name, 'file-9.log');
      pane.setFilter('');
      pane.selectAll();
      final keys = time(() {
        for (var i = 0; i < 100; i++) {
          pane.moveCursor(1);
          pane.selection;
        }
      });
      debugPrint(
        '$n files: sorted in ${first.inMilliseconds} ms, ten letters in '
        '${letters.inMilliseconds} ms, 100 arrows in ${keys.inMilliseconds} '
        'ms',
      );
      // Ordered at each letter it is several times the first; with room for
      // a pause of the machine.
      expect(letters, lessThan(first * 3));
      expect(keys, lessThan(first * 3));
    }
  });

  /// Open a slow folder, then a quick one: when the slow one answers, the
  /// view stays on the quick one.
  test('a folder that answers late does not take the view back', () async {
    final files = SlowFiles({
      '/slow': [entry('old.txt')],
      '/quick': [entry('new.txt')],
    });
    final pane = FilePane(Side.remote, files);
    final late = pane.open('/slow');
    await pane.open('/quick');
    files.slow.complete();
    await late;
    expect(pane.path, '/quick');
    expect([for (final e in pane.visible) e.name], ['new.txt']);
    expect(pane.loading, isFalse);
  });

  test('a refresh of the folder being left does not bring it back', () async {
    final files = SlowFiles({
      '/slow': [entry('old.txt')],
      '/quick': [entry('new.txt')],
    });
    final pane = FilePane(Side.remote, files);
    await pane.open('/quick');
    final going = pane.open('/slow');
    // As when a copy into it ends, or a question over it is answered.
    await pane.refreshAt('/quick');
    files.slow.complete();
    await going;
    expect(pane.path, '/slow');
    // Nor is the one on view listed for the sake of another.
    files.tree['/slow'] = [entry('older.txt')];
    await pane.refreshAt('/quick');
    expect([for (final e in pane.visible) e.name], ['old.txt']);
    await pane.refreshAt('/slow');
    expect([for (final e in pane.visible) e.name], ['older.txt']);
  });

  test('what it did not list again is, if the way elsewhere fails', () async {
    final files = SlowFiles({
      '/home/demo': [entry('gone.txt'), entry('kept.txt')],
    });
    final pane = FilePane(Side.remote, files);
    await pane.open('/home/demo');
    pane.click('kept.txt');
    final going = pane.open('/slow');
    // As when a question over it is answered, or a copy into it ends.
    files.tree['/home/demo'] = [entry('kept.txt'), entry('new.txt')];
    await pane.refreshAt('/home/demo');
    files.slow.complete();
    await going;
    expect(pane.path, '/home/demo');
    expect([for (final e in pane.visible) e.name], ['kept.txt', 'new.txt']);
    expect(pane.selected, {'kept.txt'});
    expect(pane.error?.path, '/slow', reason: 'why it is still here');
    expect(pane.loading, isFalse);
    // Once is enough.
    files.tree['/home/demo'] = [];
    await pane.open('/nope');
    expect(pane.visible, hasLength(2));
  });

  group('a listing that comes in parts', () {
    late LiveFiles files;
    late FilePane pane;
    setUp(() => pane = FilePane(Side.remote, files = LiveFiles()));

    List<String> names() => [for (final e in pane.visible) e.name];

    /// Shows `/here`, with `names` in it, listed to the end.
    Future<void> here(List<String> names) async {
      final going = pane.open('/here');
      await files.give([for (final name in names) entry(name)]);
      await files.end();
      expect(await going, Opened.listed);
      expect([pane.path, pane.loading, pane.partial], ['/here', false, false]);
    }

    test('shows as it comes, and stops', () async {
      await here(['old.txt']);
      pane
        ..click('old.txt')
        ..setFilter('old');
      var seen = 0;
      final going = pane.open('/big', onView: () => seen++);
      await pumpEventQueue();
      expect([pane.path, pane.loading, pane.coming], ['/here', true, false]);
      expect([seen, pane.canStop], [0, true]);
      await files.give([entry('b.txt')]);
      expect([pane.path, pane.loading, pane.coming], ['/big', true, true]);
      expect(
        [seen, names()],
        [
          1,
          ['b.txt'],
        ],
      );
      expect([pane.selected, pane.filter], [isEmpty, '']);
      // What is done with what is there stays as more comes.
      pane
        ..click('b.txt')
        ..setFilter('.txt');
      await files.give([entry('a.txt'), entry('c.log')]);
      expect(
        [seen, names()],
        [
          1,
          ['a.txt', 'b.txt'],
        ],
      );
      expect(
        [pane.selected, pane.cursor],
        [
          {'b.txt'},
          'b.txt',
        ],
      );
      pane.stop();
      expect(await going, Opened.listed);
      expect(files.left, ['/big'], reason: 'no more is asked for');
      expect([pane.loading, pane.coming, pane.partial], [false, false, true]);
      expect(pane.entries, hasLength(3));
      expect(pane.error, isNull);
    });

    test('stopped before anything came, the view stays', () async {
      await here(['old.txt']);
      final going = pane.open('/big');
      pane.stop();
      expect(await going, Opened.superseded);
      expect([pane.path, pane.loading, pane.partial], ['/here', false, false]);
      expect(names(), ['old.txt']);
      expect(files.left, ['/big']);
    });

    test('that fails halfway leaves what came, and says so', () async {
      final going = pane.open('/big');
      await files.give([entry('a.txt')]);
      await files.end(FileErrorKind.lost);
      expect(await going, Opened.listed);
      expect([pane.path, pane.partial], ['/big', true]);
      expect(pane.error?.kind, FileErrorKind.lost);
      expect(names(), ['a.txt']);
      // Listed to the end, that is forgotten.
      final again = pane.refresh();
      await files.give([entry('a.txt'), entry('b.txt')]);
      expect(names(), ['a.txt']);
      await files.end();
      await again;
      expect([pane.error, pane.partial], [isNull, false]);
      expect(names(), ['a.txt', 'b.txt']);
    });

    test('is left for another one, and is not whole', () async {
      final going = pane.open('/big');
      await files.give([entry('a.txt')]);
      final other = pane.open('/other');
      expect(await going, Opened.superseded);
      expect(files.left, ['/big']);
      await files.end(FileErrorKind.denied);
      expect(await other, Opened.failed);
      expect([pane.path, pane.partial], ['/big', true]);
      expect(pane.error?.path, '/other');
    });

    test('a refresh keeps the rows until it ends', () async {
      await here(['a.txt', 'b.txt']);
      pane.click('b.txt');
      var again = pane.refresh();
      await files.give([entry('c.txt')]);
      expect(names(), ['a.txt', 'b.txt']);
      expect([pane.loading, pane.coming, pane.canStop], [true, false, true]);
      await files.give([entry('b.txt')]);
      await files.end();
      await again;
      expect(
        [names(), pane.selected],
        [
          ['b.txt', 'c.txt'],
          {'b.txt'},
        ],
      );
      // Stopped, they are those there were.
      again = pane.refresh();
      await files.give([entry('d.txt')]);
      pane.stop();
      await again;
      expect(
        [names(), pane.partial],
        [
          ['b.txt', 'c.txt'],
          false,
        ],
      );
    });

    test('is not begun again for what is done meanwhile', () async {
      final going = pane.open('/big');
      await files.give([entry('a.txt')]);
      for (var i = 0; i < 3; i++) {
        await pane.refreshAt('/big', select: 'new');
      }
      expect(files.asked, ['/big']);
      expect(pane.selected, isEmpty);
      await files.end();
      expect(files.asked, ['/big', '/big'], reason: 'once, when it ends');
      await files.give([entry('a.txt'), entry('new')]);
      await files.end();
      expect(await going, Opened.listed);
      expect(
        [names(), pane.selected],
        [
          ['a.txt', 'new'],
          {'new'},
        ],
      );
      expect(files.asked, hasLength(2));
      // Stopped, whoever did it does not want it listed again.
      final again = pane.refresh();
      await pane.refreshAt('/big');
      pane.stop();
      await again;
      expect([files.asked.length, pane.loading], [3, false]);
    });

    test('the folder it came from is selected when it comes', () async {
      Future<void> up(void Function() meanwhile, Set<String> selected) async {
        await here([]);
        final going = pane.up();
        await files.give([entry('etc', kind: FileKind.dir)]);
        meanwhile();
        await files.give([entry('here', kind: FileKind.dir)]);
        await files.end();
        await going;
        expect([pane.path, pane.selected], ['/', selected]);
      }

      await up(() {}, {'here'});
      expect(pane.cursor, 'here');
      // Unless something else was chosen by then.
      await up(() => pane.click('etc'), {'etc'});
    });

    test('a link is known once it is followed', () async {
      final going = pane.open('/srv');
      final link = entry('now', kind: FileKind.link);
      await files.give([entry('a', kind: FileKind.dir), link, entry('b')]);
      expect(names(), ['a', 'b', 'now']);
      expect([pane.isFollowed('now'), pane.isFollowed('b')], [false, true]);
      final followed = entry('now', kind: FileKind.link, linkDir: true);
      await files.give([followed], links: true);
      expect(names(), ['a', 'now', 'b'], reason: 'with the folders');
      expect(pane.isFollowed('now'), isTrue);
      await files.end();
      await going;
      // Stopped before that, it is still to be asked about.
      final again = pane.open('/srv/a');
      await files.give([link]);
      pane.stop();
      await again;
      expect(pane.isFollowed('now'), isFalse);
    });

    test('nobody asks for more once the pane is gone', () async {
      final going = pane.open('/big');
      await files.give([entry('a.txt')]);
      final task = FileTask(FileTaskKind.deleting, 1);
      final deleting = pane.during(task, pumpEventQueue);
      pane.dispose();
      expect(files.left, ['/big']);
      expect(task.cancelled, isTrue);
      expect(await going, Opened.failed);
      await deleting;
    });
  });

  test('a path typed on Windows goes by its rules', () {
    final pane = FilePane(Side.local, WindowsFiles())
      ..homePath = r'C:\Users\ana'
      ..path = r'C:\Users\ana\docs';
    for (final (typed, path) in [
      (r'D:\copias', r'D:\copias'),
      ('D:/copias', r'D:\copias'),
      // A drive alone, as it is written there to change to it.
      ('D:', r'D:\'),
      (' d: ', r'd:\'),
      (r'~\dist', r'C:\Users\ana\dist'),
      ('~/dist', r'C:\Users\ana\dist'),
      (r'..\fotos', r'C:\Users\ana\fotos'),
    ]) {
      expect(pane.resolve(typed), path, reason: typed);
    }
    expect(pane.crumbs(), [
      (r'C:\', r'C:\'),
      ('~', r'C:\Users\ana'),
      ('docs', r'C:\Users\ana\docs'),
    ]);
  });

  test('a home that answers late does not take the view back', () async {
    final home = Completer<String>();
    final pane = FilePane(
      Side.remote,
      LateHome(home, {
        '/home/demo': [entry('old.txt')],
        '/srv': [entry('new.txt')],
      }),
    );
    final going = pane.goHome();
    expect(pane.loading, isTrue);
    await pane.open('/srv');
    home.complete('/home/demo');
    await going;
    expect(pane.path, '/srv');
    expect(pane.loading, isFalse);
    expect(pane.homePath, '/home/demo', reason: 'known now, all the same');
  });

  test('a home that answers once the pane is gone is not listed', () async {
    final home = Completer<String>();
    final pane = FilePane(
      Side.remote,
      LateHome(home, {
        '/home/demo': [entry('old.txt')],
      }),
    );
    final going = pane.goHome();
    pane.dispose();
    home.complete('/home/demo');
    await going;
    expect(pane.path, isEmpty);
  });

  group('a pane', () {
    late FilePane pane;

    setUp(() async {
      pane = FilePane(
        Side.remote,
        FakeFiles({
          '/home/demo': [
            entry('zeta.txt', size: 10, modified: 300),
            entry('Alpha.txt', size: 30, modified: 100),
            entry('.env', size: 5),
            entry('releases', kind: FileKind.dir),
            entry('current', kind: FileKind.link, linkDir: true),
            entry('beta.log', size: 20, modified: 200),
          ],
          '/home/demo/releases': [entry('one', kind: FileKind.dir)],
          '/home': [entry('demo', kind: FileKind.dir)],
        }),
      );
      await pane.goHome();
    });

    List<String> names() => [for (final e in pane.visible) e.name];

    test('folders first, hidden files apart, filter and sort', () {
      expect(names(), [
        'current',
        'releases',
        'Alpha.txt',
        'beta.log',
        'zeta.txt',
      ]);
      pane.toggleHidden();
      expect(names().last, 'zeta.txt');
      expect(names(), contains('.env'));
      pane.toggleHidden();
      pane.setFilter('TXT');
      expect(names(), ['Alpha.txt', 'zeta.txt']);
      pane.setFilter('');
      // Size and date: the largest and the newest first, as in the Finder.
      pane.sort(SortBy.size);
      expect(names().skip(2), ['Alpha.txt', 'beta.log', 'zeta.txt']);
      pane.sort(SortBy.size);
      expect(names().skip(2), ['zeta.txt', 'beta.log', 'Alpha.txt']);
      pane.sort(SortBy.modified);
      expect(names().skip(2), ['zeta.txt', 'beta.log', 'Alpha.txt']);
      expect(names().take(2), ['current', 'releases'], reason: 'folders first');
    });

    test('clicks, ⌘ and ⇧ select as in the Finder', () {
      pane.click('Alpha.txt');
      expect(pane.selected, {'Alpha.txt'});
      pane.click('zeta.txt', range: true);
      expect(pane.selected, {'Alpha.txt', 'beta.log', 'zeta.txt'});
      pane.click('beta.log', toggle: true);
      expect(pane.selected, {'Alpha.txt', 'zeta.txt'});
      expect(pane.selectedBytes, 40);
      pane.moveCursor(-1);
      expect(pane.selected, {'Alpha.txt'});
      pane.moveCursor(1, extend: true);
      expect(pane.selected, {'Alpha.txt', 'beta.log'});
      pane.selectAll();
      expect(pane.selected.length, 5);
    });

    test('the selection is of what shows, in its order', () {
      pane.toggleHidden();
      pane.selectAll();
      expect([for (final e in pane.selection) e.name], names());
      expect(pane.selection, hasLength(6));
      // Filtered out, they are not copied or deleted; back, they are.
      pane.setFilter('txt');
      expect(
        [for (final e in pane.selection) e.name],
        ['Alpha.txt', 'zeta.txt'],
      );
      expect(pane.indexOf('zeta.txt'), 1);
      expect(pane.indexOf('.env'), -1);
      pane.setFilter('');
      pane.toggleHidden();
      expect(pane.selection, hasLength(5));
      pane.sort(SortBy.size);
      expect([for (final e in pane.selection) e.name], names());
      expect(pane.indexOf('zeta.txt'), names().indexOf('zeta.txt'));
      // A range from a row that no longer shows is a click.
      pane.click('beta.log');
      pane.setFilter('txt');
      pane.click('zeta.txt', range: true);
      expect(pane.selected, {'zeta.txt'});
    });

    test('a press within the selection keeps it until released', () {
      pane.click('Alpha.txt');
      pane.click('zeta.txt', range: true);
      pane.press('beta.log');
      expect(pane.selected, {'Alpha.txt', 'beta.log', 'zeta.txt'});
      expect(pane.cursor, 'beta.log');
      // Dragged: all of it went, and it stays selected.
      pane.keepSelection();
      pane.release('beta.log');
      expect(pane.selected, {'Alpha.txt', 'beta.log', 'zeta.txt'});
      // Released without a drag: a click there, as in the Finder.
      pane.press('beta.log');
      pane.release('beta.log');
      expect(pane.selected, {'beta.log'});
      // With ⌘, or outside the selection, the press is the click.
      pane.click('zeta.txt', toggle: true);
      pane.press('zeta.txt', toggle: true);
      expect(pane.selected, {'beta.log'});
      pane.press('Alpha.txt');
      expect(pane.selected, {'Alpha.txt'});
      pane.release('Alpha.txt');
      expect(pane.selected, {'Alpha.txt'});
    });

    test('folders, the way up and the breadcrumb', () async {
      expect(pane.crumbs(), [('/', '/'), ('~', '/home/demo')]);
      await pane.enter(pane.visible.firstWhere((e) => e.name == 'releases'));
      expect(pane.path, '/home/demo/releases');
      expect(pane.crumbs(), [
        ('/', '/'),
        ('~', '/home/demo'),
        ('releases', '/home/demo/releases'),
      ]);
      await pane.up();
      expect(pane.path, '/home/demo');
      expect(pane.selected, {'releases'}, reason: 'it came from there');
      await pane.up();
      expect(pane.crumbs(), [('/', '/'), ('home', '/home')]);
      // Someone at home in the root (a container, an appliance).
      pane.homePath = '/';
      expect(pane.crumbs(), [('/', '/'), ('home', '/home')]);
    });

    test('a path typed goes from where it is, or from home', () {
      for (final (typed, path) in [
        ('/var/www', '/var/www'),
        ('  /var//www/ ', '/var/www'),
        ('releases', '/home/demo/releases'),
        ('../ana', '/home/ana'),
        ('..', '/home'),
        ('/../..', '/'),
        ('~', '/home/demo'),
        ('~/', '/home/demo'),
        ('~/releases/one', '/home/demo/releases/one'),
        ('~/..', '/home'),
        // Another user's home is the server's to know: a name here.
        ('~ana', '/home/demo/~ana'),
        ('', '/home/demo'),
        ('  ', '/home/demo'),
      ]) {
        expect(pane.resolve(typed), path, reason: '«$typed»');
      }
      // Untouched, it is the folder on view, whatever its name.
      pane.path = '/srv/ends in a space ';
      expect(pane.resolve(pane.path), pane.path);
      // Nothing on view yet.
      pane.path = '';
      expect(pane.resolve('releases'), '/home/demo/releases');
      pane.homePath = null;
      expect(pane.resolve('/var'), '/var');
      expect(pane.resolve('~'), '/~');
    });

    test('a folder that cannot be listed leaves the one shown', () async {
      await pane.open('/root');
      expect(pane.path, '/home/demo');
      expect(pane.error?.kind, FileErrorKind.denied);
      expect(fileErrorText(es, pane.error!), 'Sin permiso: /root');
    });
  });

  test('sizes, permissions and times', () {
    expect(formatSize(es, 68), '68 B');
    expect(formatSize(es, 184 * 1024), '184 KB');
    expect(formatSize(es, (2.1 * 1024 * 1024).round()), '2,1 MB');
    expect(formatSize(en, (2.1 * 1024 * 1024).round()), '2.1 MB');
    expect(formatSize(es, 940 * 1024 * 1024), '940 MB');
    expect(formatMode(0x1ec), 'rwxr-xr--');
    expect(octal(0x1ec), '754');
    expect(formatMode(0x3ff), 'rwxrwxrwt'); // 01777
    expect(octal(0x3ff), '1777');
    expect(formatMode(0x5fd), 'rwxrwsr-x'); // 02775
    expect(formatMode(0x9ed), 'rwsr-xr-x'); // 04755
    expect(formatDuration(const Duration(seconds: 19)), '19 s');
    expect(formatDuration(const Duration(seconds: 65)), '1 min 5 s');
    expect(formatDuration(const Duration(minutes: 123)), '2 h 3 min');
    final now = DateTime(2026, 10, 15, 12);
    int at(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
    expect(
      formatDate(es, at(DateTime(2026, 10, 15, 10, 2)), now: now),
      'hoy 10:02',
    );
    expect(
      formatDate(es, at(DateTime(2026, 10, 14, 18, 40)), now: now),
      'ayer 18:40',
    );
    expect(
      formatDate(en, at(DateTime(2026, 10, 14, 18, 40)), now: now),
      'yesterday 18:40',
    );
    expect(formatDate(es, at(DateTime(2026, 10, 2)), now: now), '2 oct');
    expect(
      formatDate(es, at(DateTime(2024, 9, 2)), now: now),
      startsWith('2 sept'),
    );
    expect(formatDate(es, null), '');
  });

  test('the button of the conflicts says what it does', () {
    const replace = ConflictChoice.replace, skip = ConflictChoice.skip;
    const newer = ConflictChoice.newer, both = ConflictChoice.keepBoth;
    for (final (choices, inSpanish, inEnglish) in [
      ([skip], 'Saltar, no copiarlo', 'Skip, do not copy it'),
      ([skip, skip, skip], 'Saltar los 3', 'Skip all 3'),
      ([replace], 'Reemplazar 1', 'Replace 1'),
      ([replace, replace], 'Reemplazar 2', 'Replace 2'),
      ([newer], 'Copiar 1', 'Copy 1'),
      ([both, replace], 'Copiar 2', 'Copy 2'),
      ([replace, skip, skip], 'Reemplazar 1 y saltar 2', 'Replace 1, skip 2'),
      ([both, newer, skip], 'Copiar 2 y saltar 1', 'Copy 2, skip 1'),
    ]) {
      expect(conflictAction(es, choices), inSpanish);
      expect(conflictAction(en, choices), inEnglish);
    }
  });

  test('conflicts suggest replacing only what is older', () {
    ConflictView c(FileEntry ours, FileEntry theirs) =>
        ConflictView(source: '/x', ours: ours, theirs: theirs);
    expect(
      suggestedChoice(c(entry('a', modified: 200), entry('a', modified: 100))),
      ConflictChoice.replace,
    );
    expect(
      suggestedChoice(c(entry('a', modified: 100), entry('a', modified: 200))),
      ConflictChoice.skip,
    );
    expect(suggestedChoice(c(entry('a'), entry('a'))), ConflictChoice.skip);
    final dir = entry('d', kind: FileKind.dir);
    expect(suggestedChoice(c(dir, dir)), ConflictChoice.newer);
    expect(suggestedChoice(c(dir, entry('d'))), ConflictChoice.skip);
  });

  test('the queue in words', () {
    expect(
      queueSummary(es, [
        job(),
        job(state: TransferState.queued),
        job(state: TransferState.queued),
        job(state: TransferState.failed),
      ]),
      '1 en curso · 2 en cola · 1 con error',
    );
    expect(
      queueSummary(es, [job(state: TransferState.done)]),
      'Todo terminado',
    );
    final mb = 1024 * 1024;
    expect(
      jobStatus(es, job(total: 940 * mb, done: 584 * mb, rate: 18.4 * mb)),
      '584 MB de 940 MB · 18 MB/s · quedan 20 s',
    );
    expect(jobStatus(es, job(total: 0)), 'Contando…');
    expect(
      jobStatus(
        es,
        job(
          state: TransferState.failed,
          total: 1229 * mb,
          done: 312 * mb,
          error: const FileError(
            kind: FileErrorKind.lost,
            path: '',
            message: '',
          ),
        ),
      ),
      'Se cortó la conexión con 312 MB de 1,2 GB copiados',
    );
    // What it waits for: its connection, or somebody to open the host.
    TransferView cut(TransferWait waits) => job(
      state: TransferState.failed,
      total: 1229 * mb,
      done: 312 * mb,
      waits: waits,
      error: const FileError(kind: FileErrorKind.lost, path: '', message: ''),
    );
    final (again, closed) = (
      cut(TransferWait.connection),
      cut(TransferWait.browser),
    );
    expect(
      jobStatus(es, again),
      'Se cortó la conexión con 312 MB de 1,2 GB; sigue al reconectar',
    );
    expect(
      jobStatus(es, closed),
      'Se cortó con 312 MB de 1,2 GB; abre web-1 en SFTP para seguir',
    );
    expect(queueSummary(es, [again, closed]), '1 en cola · 1 con error');
    TransferView queued(TransferWait waits) =>
        job(state: TransferState.queued, total: 1229 * mb, waits: waits);
    expect(
      jobStatus(es, queued(TransferWait.host)),
      'En cola: espera a otras copias de web-1',
    );
    expect(
      jobStatus(es, queued(TransferWait.turn)),
      'En cola: espera su turno',
    );
    expect(
      jobStatus(es, job(state: TransferState.done, total: 2048, skipped: 2)),
      'Hecho · 2,0 KB · 2 ya estaban',
    );
    expect(jobRoute(es, job()), '/Users/ana/dist → web-1:/var/www/app');
    // Of several, the first and how many more.
    expect(jobName(es, job()), 'build.tar.gz');
    expect(jobName(es, job(sources: 401)), 'build.tar.gz y 400 más');
    expect(jobName(en, job(sources: 2)), 'build.tar.gz and 1 more');
    expect(
      jobRoute(es, job(direction: TransferDirection.download)),
      'web-1:/Users/ana/dist → /var/www/app',
    );
  });

  group('a job says what it did not copy', () {
    FileError fault(FileErrorKind kind, String path) =>
        FileError(kind: kind, path: path, message: 'in English');
    final broken = fault(FileErrorKind.broken, '/Users/ana/dist/current');
    final outside = fault(FileErrorKind.outside, '/Users/ana/dist/etc');

    test('in the row, and in the strip once all ended', () {
      final j = job(
        state: TransferState.done,
        total: 2048,
        uncopiedWhy: [broken, outside],
      );
      expect(jobStatus(es, j), 'Hecho, con 2 sin copiar · 2,0 KB');
      expect(jobNote(es, j), 'Enlace roto: /Users/ana/dist/current, y 1 más');
      expect(queueSummary(es, [j, job()]), '1 en curso · 2 sin copiar');
      expect(queueSummary(es, [j]), 'Todo terminado · 2 sin copiar');
      final one = job(state: TransferState.done, uncopiedWhy: [outside]);
      expect(
        jobNote(es, one),
        'Enlace hacia fuera de la carpeta: /Users/ana/dist/etc',
      );
      expect(jobNote(es, job(state: TransferState.done)), isNull);
      expect(
        fileErrorText(es, fault(FileErrorKind.special, '/dev/null')),
        'No es un archivo ni una carpeta: /dev/null',
      );
      expect(
        fileErrorText(es, fault(FileErrorKind.badName, '/srv/a:b')),
        'Nombre no admitido en el destino: /srv/a:b',
      );
      // What is wrong with one that is not text is at its source.
      expect(
        fileErrorText(es, fault(FileErrorKind.badName, '/srv/caf\u{FFFD}')),
        'El nombre no es texto válido y no se puede copiar; cámbialo en el '
        'origen: /srv/caf\u{FFFD}',
      );
      for (final (kind, said) in [
        (
          FileErrorKind.folderLink,
          'Enlace a una carpeta, que no se sigue: /srv/a',
        ),
        (FileErrorKind.full, 'No queda espacio en el disco: /srv/a'),
        (FileErrorKind.readOnly, 'El disco es de solo lectura: /srv/a'),
        (FileErrorKind.quota, 'Has llegado al límite de espacio: /srv/a'),
      ]) {
        expect(fileErrorText(es, fault(kind, '/srv/a')), said);
      }
    });

    test('and what there is to know of what it did copy', () {
      const kept = TransferNote(
        kind: TransferNoteKind.notKept,
        path: '/media/usb/dist',
      );
      const private = TransferNote(
        kind: TransferNoteKind.stillPrivate,
        path: '/srv/dist',
      );
      const aside = TransferNote(
        kind: TransferNoteKind.setAside,
        path: '/srv/a.vk-1f.old',
      );
      String? noted(
        List<TransferNote> notes, {
        TransferState state = TransferState.done,
        List<FileError> uncopiedWhy = const [],
      }) => jobNote(
        es,
        job(state: state, notes: notes, uncopiedWhy: uncopiedWhy),
      );
      expect(
        noted([kept]),
        'Copiado, pero el destino no guarda los permisos o la fecha: '
        '/media/usb/dist',
      );
      expect(
        noted([private, kept]),
        'Esta carpeta ya estaba y solo la abre su dueño: /srv/dist, y 1 más',
      );
      expect(
        noted([aside]),
        'El archivo anterior no se pudo borrar y sigue como /srv/a.vk-1f.old',
      );
      expect(noted([kept], state: TransferState.running), isNull);
      // A job that failed may be cleared, and nothing else says it.
      expect(
        noted([aside], state: TransferState.failed),
        'El archivo anterior no se pudo borrar y sigue como /srv/a.vk-1f.old',
      );
      // What is missing comes first.
      expect(
        noted([kept], uncopiedWhy: [broken]),
        'Enlace roto: /Users/ana/dist/current',
      );
    });

    testWidgets('those that failed can be cleared, but not one that only it '
        'says what it left half written, nor goes on by itself', (
      tester,
    ) async {
      // Room for three buttons in the letters of the tests, which are wide.
      await tester.binding.setSurfaceSize(const Size(1200, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = FakeVaelik()
        ..transferList = [
          job(state: TransferState.failed, incomplete: ['/srv/notes.txt']),
          job(
            id: 2,
            state: TransferState.failed,
            waits: TransferWait.connection,
            error: fault(FileErrorKind.lost, ''),
          ),
          job(id: 3, state: TransferState.done),
        ];
      final queue = TransferQueue(app)..poke();
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: materialTheme(OwThemes.grafito),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: queue,
              builder: (context, _) => QueuePanel(queue: queue),
            ),
          ),
        ),
      );
      expect(find.text('Quitar las fallidas'), findsNothing);
      expect(find.text('Reanudar'), findsOneWidget);
      app.transferList = [
        ...app.transferList,
        job(id: 4, state: TransferState.failed),
      ];
      queue.poke();
      await tester.pump();
      await tester.tap(find.text('Quitar las fallidas'));
      expect(app.calls, ['clear failed']);
      app.transferList = [];
      await tester.pump(const Duration(milliseconds: 260));
    });

    testWidgets('one that waits for its connection can be paused', (
      tester,
    ) async {
      final app = FakeVaelik()
        ..transferList = [
          job(
            state: TransferState.failed,
            waits: TransferWait.connection,
            error: fault(FileErrorKind.lost, ''),
          ),
        ];
      final queue = TransferQueue(app)..poke();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: materialTheme(OwThemes.grafito),
          home: Scaffold(body: QueuePanel(queue: queue)),
        ),
      );
      await tester.tap(find.text('Pausar'));
      await tester.tap(find.text('Pausar todo'));
      expect(app.calls, ['pause 1', 'pause all']);
      // It would go on asking.
      queue.dispose();
    });

    testWidgets('with what the names of a server hide written out', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(900, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const name = 'factura\u202Efdp.exe';
      const shown = 'factura⟨RLO⟩fdp.exe';
      final j = job(
        name: name,
        state: TransferState.done,
        uncopied: 5,
        uncopiedWhy: [
          for (final kind in [
            FileErrorKind.folderLink,
            FileErrorKind.badName,
            FileErrorKind.special,
          ])
            fault(kind, '/srv/$name'),
        ],
        notes: [
          for (final kind in TransferNoteKind.values)
            TransferNote(kind: kind, path: '/srv/$name'),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: materialTheme(OwThemes.grafito),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showUncopied(context, j),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Sin copiar de «$shown»'), findsOneWidget);
      // Three left out and three notes.
      expect(find.textContaining('/srv/$shown'), findsNWidgets(6));
      expect(find.textContaining('\u202E'), findsNothing);
      // In the row, too.
      final half = job(state: TransferState.failed, incomplete: ['/srv/$name']);
      expect(jobNote(es, half), 'A medias en el servidor: /srv/$shown');
      for (final kind in FileErrorKind.values) {
        final text = fileErrorText(es, fault(kind, '/srv/$name'));
        expect(text, isNot(contains('\u202E')), reason: kind.name);
      }
    });

    // The width of the window, and the size of the text.
    for (final (width, scale) in [(700.0, 1.0), (780.0, 1.5), (900.0, 2.0)]) {
      testWidgets('with all its buttons the list still says how it goes: '
          '$width, $scale', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final app = FakeVaelik()
          ..transferList = [
            job(),
            job(id: 2, state: TransferState.done),
            job(id: 3, state: TransferState.failed),
          ];
        final queue = TransferQueue(app)..poke();
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('es'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: materialTheme(OwThemes.grafito),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: QueuePanel(queue: queue, onHide: () {}),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        for (final button in [
          'Pausar todo',
          'Quitar las terminadas',
          'Quitar las fallidas',
          'Ocultar',
        ]) {
          expect(find.text(button), findsOneWidget);
        }
        final says = find.text('1 en curso · 1 con error');
        expect(tester.getSize(says).width, greaterThan(200));
        // One moves: the queue would go on asking.
        queue.dispose();
      });
    }

    test('a file half written on the server is named once it stops', () {
      const half = ['/srv/shared/notes.txt'];
      TransferView at(TransferState state) =>
          job(state: state, incomplete: half);
      expect(jobNote(es, at(TransferState.running)), isNull);
      for (final state in [
        TransferState.failed,
        TransferState.paused,
        TransferState.cancelled,
      ]) {
        expect(
          jobNote(es, at(state)),
          'A medias en el servidor: /srv/shared/notes.txt',
        );
      }
    });

    testWidgets('all of them with their why, behind a button', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = FakeVaelik()
        ..transferList = [
          job(
            state: TransferState.done,
            uncopied: 9,
            uncopiedWhy: [broken, outside],
            notes: const [
              TransferNote(kind: TransferNoteKind.stillPrivate, path: '/srv/a'),
            ],
          ),
        ];
      final queue = TransferQueue(app)..poke();
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: materialTheme(OwThemes.grafito),
          home: Scaffold(body: QueuePanel(queue: queue)),
        ),
      );
      expect(find.text('Hecho, con 9 sin copiar · 0 B'), findsOneWidget);
      await tester.tap(find.text('Ver cuáles'));
      await tester.pumpAndSettle();
      expect(find.text('Sin copiar de «build.tar.gz»'), findsOneWidget);
      expect(find.text('Enlace roto: /Users/ana/dist/current'), findsOneWidget);
      expect(
        find.text('Enlace hacia fuera de la carpeta: /Users/ana/dist/etc'),
        findsOneWidget,
      );
      expect(find.text('Y 7 más.'), findsOneWidget);
      expect(
        find.text('Esta carpeta ya estaba y solo la abre su dueño: /srv/a'),
        findsOneWidget,
      );
    });

    for (final (state, uncopied) in [
      (TransferState.done, 0),
      (TransferState.failed, 0),
      (TransferState.failed, 1),
    ]) {
      testWidgets('its notes can all be read: ${state.name}, $uncopied left '
          'out', (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final app = FakeVaelik()
          ..transferList = [
            job(
              state: state,
              uncopiedWhy: [if (uncopied > 0) broken],
              notes: const [
                TransferNote(
                  kind: TransferNoteKind.stillPrivate,
                  path: '/srv/a',
                ),
                TransferNote(
                  kind: TransferNoteKind.setAside,
                  path: '/srv/b.vk-1f.old',
                ),
              ],
            ),
          ];
        final queue = TransferQueue(app)..poke();
        addTearDown(queue.dispose);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('es'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: materialTheme(OwThemes.grafito),
            home: Scaffold(body: QueuePanel(queue: queue)),
          ),
        );
        await tester.tap(find.text('Ver cuáles'));
        await tester.pumpAndSettle();
        Finder said(String text) => find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(text),
        );
        expect(
          said('Esta carpeta ya estaba y solo la abre su dueño: /srv/a'),
          findsOneWidget,
        );
        expect(
          said(
            'El archivo anterior no se pudo borrar y sigue como '
            '/srv/b.vk-1f.old',
          ),
          findsOneWidget,
        );
        // It does not say that something is missing, or that the rest is
        // there, when it is not so.
        final title = uncopied > 0
            ? 'Sin copiar de «build.tar.gz»'
            : 'build.tar.gz';
        expect(said(title), findsOneWidget);
        expect(find.textContaining('El resto está copiado'), findsNothing);
      });
    }
  });

  group('what a name of the server hides is marked', () {
    const name = 'factura\u202Efdp.exe', shown = 'factura⟨RLO⟩fdp.exe';

    test('in every error of a file, and in where a job goes', () {
      for (final kind in FileErrorKind.values) {
        final text = fileErrorText(
          es,
          FileError(kind: kind, path: '/srv/$name', message: ''),
        );
        expect(text, isNot(contains('\u202E')), reason: kind.name);
      }
      expect(
        fileErrorText(
          es,
          const FileError(
            kind: FileErrorKind.denied,
            path: '/srv/$name',
            message: '',
          ),
        ),
        'Sin permiso: /srv/$shown',
      );
      expect(
        jobRoute(es, job(dir: '/Users/ana/$name')),
        '/Users/ana/$shown → web-1:/var/www/app',
      );
    });

    testWidgets('in whose a file is', (tester) async {
      const file = FileEntry(
        name: 'run.sh',
        kind: FileKind.file,
        linkDir: false,
        size: 0,
        mode: 0x1ed,
        owner: name,
        group: name,
        garbled: false,
      );
      await _showPermissions(
        tester,
        FakeFiles({
          '/srv': [file],
        }),
        selected: file,
      );
      expect(find.textContaining(shown, findRichText: true), findsNWidgets(2));
      expect(find.textContaining('\u202E', findRichText: true), findsNothing);
    });

    testWidgets('in the queue', (tester) async {
      final app = FakeVaelik()
        ..transferList = [
          job(
            state: TransferState.paused,
            name: name,
            incomplete: ['/srv/$name'],
          ),
        ];
      final queue = TransferQueue(app)..poke();
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: materialTheme(OwThemes.grafito),
          home: Scaffold(body: QueuePanel(queue: queue)),
        ),
      );
      expect(find.text(shown), findsOneWidget);
      expect(find.text('A medias en el servidor: /srv/$shown'), findsOneWidget);
      expect(find.textContaining('\u202E'), findsNothing);
    });
  });

  testWidgets('of many files that are there, each can be reached', (
    tester,
  ) async {
    const count = 40;
    ConflictView conflict(int n) => ConflictView(
      source: '/here/f$n',
      ours: fileEntry('f$n', modified: 100),
      theirs: fileEntry('f$n', modified: 50),
    );
    final answers = await _askConflicts(tester, [
      for (var n = 0; n < count; n++) conflict(n),
    ]);
    expect(tester.takeException(), isNull);
    // What is for all of them, without going through them.
    final skip = find.widgetWithText(OutlinedButton, 'Saltar');
    expect(skip.hitTestable(), findsOneWidget);
    await tester.tap(skip);
    await tester.pumpAndSettle();
    final last = find.byKey(const ValueKey('conflict.f${count - 1}'));
    await tester.scrollUntilVisible(
      last,
      400,
      scrollable: find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reemplazar').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('conflict.go')));
    await tester.pumpAndSettle();
    expect(answers.single, {
      for (var n = 0; n < count - 1; n++) '/here/f$n': ConflictChoice.skip,
      '/here/f${count - 1}': ConflictChoice.replace,
    });
  });

  testWidgets('permissions: boxes and octal agree, and apply', (tester) async {
    final fs = FakeFiles({
      '/srv': [entry('run.sh', mode: 0x1ed, owner: 'deploy')],
    });
    await _showPermissions(tester, fs);
    expect(find.text('Permisos de run.sh'), findsOneWidget);
    expect(find.textContaining('deploy', findRichText: true), findsOneWidget);
    List<bool?> boxes() => [
      for (final c in tester.widgetList<Checkbox>(find.byType(Checkbox)))
        c.value,
    ];
    // 755: rwx r-x r-x.
    expect(boxes(), [true, true, true, true, false, true, true, false, true]);
    await tester.enterText(find.byKey(const ValueKey('perm.octal')), '600');
    await tester.pump();
    expect(boxes(), [
      true,
      true,
      false,
      false,
      false,
      false,
      false,
      false,
      false,
    ]);
    expect(find.text('rw-------'), findsOneWidget);
    // A box changes the number.
    await tester.tap(find.byType(Checkbox).at(3));
    await tester.pump();
    expect(find.widgetWithText(TextField, '640'), findsOneWidget);
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(fs.chmods, [('/srv/run.sh', 0x1a0, false, true)]);
  });

  for (final mode in [0x3ff, 0x5fd, 0x9ed]) {
    testWidgets('permissions keep special bits in rwx edits: $mode', (
      tester,
    ) async {
      final fs = FakeFiles({
        '/srv': [entry('run.sh', mode: mode)],
      });
      await _showPermissions(tester, fs);
      expect(
        find.widgetWithText(TextField, mode.toRadixString(8)),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const ValueKey('perm.octal')), '640');
      await tester.pump();
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(fs.chmods, [('/srv/run.sh', (mode & 0xe00) | 0x1a0, false, true)]);
    });
  }

  testWidgets('four digits explicitly clear root special bits', (tester) async {
    final fs = FakeFiles({
      '/srv': [entry('run.sh', mode: 0x9ed)],
    });
    await _showPermissions(tester, fs);
    await tester.enterText(find.byKey(const ValueKey('perm.octal')), '0640');
    await tester.pump();
    // Checkbox edits keep the explicit special-bit choice.
    await tester.tap(find.byType(Checkbox).at(5));
    await tester.pump();
    expect(find.widgetWithText(TextField, '0650'), findsOneWidget);
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(fs.chmods, [('/srv/run.sh', 0x1a8, false, false)]);
  });

  testWidgets(
    'link permissions use the current target and allow directory recursion',
    (tester) async {
      final fs = FakeFiles(
        {},
        statResult: (_) async =>
            entry('run.sh', kind: FileKind.dir, mode: 0x3ff),
      );
      await _showPermissions(
        tester,
        fs,
        selected: entry('run.sh', kind: FileKind.link, mode: 0x1ff),
      );
      expect(find.widgetWithText(TextField, '1777'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsOneWidget);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.ensureVisible(find.byKey(const ValueKey('perm.octal')));
      await tester.enterText(find.byKey(const ValueKey('perm.octal')), '750');
      await tester.pump();
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(fs.chmods, [('/srv/run.sh', 0x3e8, true, true)]);
    },
  );

  testWidgets(
    'permission loading, absent attributes and errors never guess a mode',
    (tester) async {
      final pending = Completer<FileEntry?>();
      final fs = FakeFiles({}, statResult: (_) => pending.future);
      await _showPermissions(tester, fs, settle: false);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Aplicar'))
            .onPressed,
        isNull,
      );
      pending.complete(entry('run.sh'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('perm.octal')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Aplicar'))
            .onPressed,
        isNull,
      );
      expect(fs.chmods, isEmpty);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      for (final missing in [true, false]) {
        fs.statResult = (_) async {
          if (missing) return null;
          // ignore: only_throw_errors
          throw const FileError(
            kind: FileErrorKind.denied,
            path: '/srv/run.sh',
            message: '',
          );
        };
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Aplicar'),
              )
              .onPressed,
          isNull,
        );
        expect(find.byKey(const ValueKey('perm.octal')), findsNothing);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
      }
      expect(fs.chmods, isEmpty);
    },
  );

  testWidgets('permissions: Cancel while applying stops it', (tester) async {
    final fs = ApplyingFiles();
    await _showPermissions(tester, fs);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pump();
    expect(find.byType(OwSpinner), findsOneWidget);
    final work = fs.server.works.single;
    work
      ..done = 3
      ..found = 8;
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.text('Cambiando permisos… 3 de 8 encontrados'), findsOneWidget);
    // Esc is its Cancel: it does not leave it going on behind.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(work.cancelled, isTrue);
    expect(find.text('Permisos de run.sh'), findsOneWidget);
    fs.applied.complete();
    await tester.pumpAndSettle();
    expect(find.text('Permisos de run.sh'), findsNothing);
  });

  testWidgets('permissions have a title like any other, with no icon', (
    tester,
  ) async {
    await _showPermissions(tester, ApplyingFiles());
    expect(tester.widget<AlertDialog>(find.byType(AlertDialog)).icon, isNull);
  });

  testWidgets('permissions: Cancel twice leaves the page below', (
    tester,
  ) async {
    final fs = ApplyingFiles();
    await _showPermissions(tester, fs);
    await tester.tap(find.text('Aplicar'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 20));
    // The server answers while the dialog is on its way out.
    expect(find.text('Permisos de run.sh'), findsOneWidget);
    fs.applied.complete();
    await tester.pumpAndSettle();
    expect(find.text('Permisos de run.sh'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('incomplete octal input cannot apply the previous mode', (
    tester,
  ) async {
    final fs = FakeFiles({
      '/srv': [entry('run.sh', mode: 0x180)],
    });
    await _showPermissions(tester, fs);
    await tester.enterText(find.byKey(const ValueKey('perm.octal')), '7');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Aplicar'))
          .onPressed,
      isNull,
    );
    expect(fs.chmods, isEmpty);
  });
}

/// The question about `conflicts`, in the app's theme; what it answers.
Future<List<Map<String, ConflictChoice>?>> _askConflicts(
  WidgetTester tester,
  List<ConflictView> conflicts,
) async {
  final answers = <Map<String, ConflictChoice>?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: materialTheme(OwThemes.grafito),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => answers.add(
              await askConflicts(
                context,
                conflicts: conflicts,
                total: conflicts.length,
                where: 'web-1',
                dest: '/srv',
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return answers;
}

/// The permissions dialog, in the app's theme.
Future<void> _showPermissions(
  WidgetTester tester,
  FileSystem fs, {
  FileEntry? selected,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: materialTheme(OwThemes.grafito),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showPermissions(
              context,
              entry: selected ?? entry('run.sh', mode: 0x1ed, owner: 'deploy'),
              path: '/srv/run.sh',
              fs: fs,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}
