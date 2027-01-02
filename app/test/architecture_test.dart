// What may import what. The base comes in layers, each on top of the ones
// before it: `l10n`, `core` and `ui`. The features and what stands loose in
// `lib` go above, and nothing in the base knows of them: one import the
// other way and a change in a page reaches everything. The analyzer does not
// look at this; the test reads the imports.
//
// Some features do import each other (the start page opens tabs, and a tab
// shows the start page). Those pairs are in [_mutual], which only gets
// shorter.
//
// What the app reads of the vault is read again by one alone,
// `VaultChanges`. And who calls the core is counted: a page, an editor or a
// dialog asks the repository of what it shows.
//
// And how long the `State` of a widget may be: past [_most] lines, what it
// does goes to objects with their own state, as in `terminal/input`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What each layer of the base may import, besides itself and the bridge.
const _base = {
  'l10n': <String>{},
  'core': {'l10n'},
  'ui': {'l10n', 'core'},
};

/// The generated bridge (`lib/src/rust`), under everything.
const _bridge = 'src';

/// What is loose in `lib`: the app itself.
const _root = 'lib';

/// The folders that import each other, in alphabetical order. Not to be
/// added to: move what both need to the one below, or to the base.
const _mutual = {
  ('history', 'tabs'),
  ('history', 'terminal'),
  ('home', 'hosts'),
  ('home', 'palette'),
  ('home', 'tabs'),
  ('hosts', 'identities'),
  ('hosts', 'import'),
  ('hosts', 'keys'),
  ('hosts', 'logs'),
  ('hosts', 'settings'),
  ('hosts', 'snippets'),
  ('hosts', 'tabs'),
  ('hosts', 'tunnels'),
  ('hosts', 'window'),
  ('identities', 'keys'),
  ('keys', 'security'),
  (_root, 'security'),
  ('logs', 'settings'),
  ('logs', 'tabs'),
  ('palette', 'window'),
  ('security', 'settings'),
  ('security', 'sftp'),
  ('security', 'tabs'),
  ('security', 'window'),
  ('sftp', 'tabs'),
  ('snippets', 'tabs'),
  ('snippets', 'terminal'),
  ('snippets', 'window'),
  ('tabs', 'terminal'),
  ('tabs', 'tunnels'),
  ('tabs', 'window'),
  ('tabs', 'workspaces'),
  ('welcome', 'window'),
};

/// Imports between folders: from one to another, the files that do it.
typedef Graph = Map<(String, String), List<String>>;

final _directive = RegExp(
  r'''^(?:import|export|part)\s+['"][^;]*;''',
  multiLine: true,
);
final _quoted = RegExp(r'''['"]([^'"]+)['"]''');

String _folder(String path) =>
    path.contains('/') ? path.substring(0, path.indexOf('/')) : _root;

/// The graph of `sources`, by their path in `lib`.
Graph graphOf(Map<String, String> sources) {
  final graph = <(String, String), List<String>>{};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    final self = Uri.parse('package:vaelik/$path');
    for (final directive in _directive.allMatches(source)) {
      // More than one when it depends on the platform (`if (dart.library…)`).
      for (final uri in _quoted.allMatches(directive[0]!)) {
        final to = self.resolve(uri[1]!);
        if (!to.isScheme('package') || to.pathSegments.first != 'vaelik') {
          continue;
        }
        final target = to.pathSegments.skip(1).join('/');
        final edge = (_folder(path), _folder(target));
        if (edge.$1 == edge.$2) continue;
        (graph[edge] ??= []).add('lib/$path imports lib/$target');
      }
    }
  }
  return graph;
}

/// What the base imports from above it.
List<String> upwards(Graph graph) => [
  for (final MapEntry(key: (from, to), value: files) in graph.entries)
    if (_base[from] case final below? when to != _bridge && !below.contains(to))
      ...files,
];

/// What is wrong with the pairs that import each other, for what `known`
/// allows.
List<String> pairs(Graph graph, Set<(String, String)> known) {
  final found = {
    for (final (a, b) in graph.keys)
      if (a.compareTo(b) < 0 && graph.containsKey((b, a))) (a, b),
  };
  return [
    for (final (a, b) in found.difference(known))
      [
        '$a and $b import each other:',
        ...graph[(a, b)]!,
        ...graph[(b, a)]!,
      ].join('\n  '),
    for (final (a, b) in known.difference(found))
      '$a and $b do not import each other any more: take them out of _mutual',
  ];
}

/// What is read of the vault, each in the file that defines it. They hear
/// of its changes by themselves, and a write goes through
/// `VaultChanges.write`.
const _ofTheVault = {
  'identitiesProvider',
  'keysProvider',
  'knownHostCountProvider',
  'libraryProvider',
  'savedCredentialsProvider',
  'snippetsProvider',
  'tunnelBoardProvider',
  'vaultChangesProvider',
  'workspacesProvider',
};

/// The one that listens to the core: a second one silences it.
const _listener = 'core/vault_changes.dart';

final _comment = RegExp(r'//[^\n]*');
final _reread = RegExp(r'\b(?:invalidate|refresh)\(\s*(\w+)');

/// Who goes around [_listener] in `sources`: listens to the vault, or has
/// something of it read again from outside.
List<String> around(Map<String, String> sources) {
  final found = <String>[];
  for (final MapEntry(key: path, value: source) in sources.entries) {
    final code = source.replaceAll(_comment, '');
    if (path != _listener && code.contains('watchVault(')) {
      found.add('lib/$path listens to the vault');
    }
    for (final m in _reread.allMatches(code)) {
      final name = m[1]!;
      if (_ofTheVault.contains(name) && !code.contains('final $name =')) {
        found.add('lib/$path has $name read again');
      }
    }
  }
  return found;
}

/// Who names `vaelikProvider`, which is how the core is called, and how many
/// times. Only to go down: what a screen needs of hosts, identities, keys,
/// snippets, tunnels or workspaces, it asks of their repository.
const _callers = {
  'core/library.dart': 3,
  'core/local_documents.dart': 2,
  'core/providers.dart': 2,
  'core/vault_changes.dart': 3,
  'core/vault_state.dart': 2,
  'home.dart': 2,
  'identities/identities.dart': 3,
  'import/import_dialog.dart': 1,
  'import/programs.dart': 2,
  'keys/keys.dart': 3,
  'known_hosts/known_hosts.dart': 1,
  'known_hosts/known_hosts_page.dart': 2,
  'logs/log_chip.dart': 1,
  'logs/log_viewer.dart': 8,
  'logs/logs.dart': 6,
  'logs/logs_page.dart': 3,
  'palette/command_palette.dart': 1,
  'security/backups.dart': 4,
  'security/boundary.dart': 5,
  'security/credentials.dart': 1,
  'security/new_password.dart': 1,
  'security/onboarding.dart': 2,
  'security/quarantine.dart': 2,
  'security/recovery.dart': 1,
  'security/settings.dart': 8,
  'security/start_over.dart': 5,
  'security/state.dart': 1,
  'security/unlock.dart': 4,
  'settings/report.dart': 1,
  'settings/settings_page.dart': 3,
  'sftp/transfers.dart': 1,
  'snippets/snippets.dart': 2,
  'startup.dart': 1,
  'tabs/background_work.dart': 1,
  'tabs/close_guard.dart': 1,
  'tabs/tabs.dart': 7,
  'tunnels/tunnels.dart': 3,
  'welcome/first_run.dart': 1,
  'window/menu_bar.dart': 1,
  'workspaces/workspaces.dart': 2,
};

/// The folders of what has a repository, and the one file of each that
/// calls the core. That of the hosts is in `core/library.dart`.
const _repositories = {
  'hosts': null,
  'identities': 'identities/identities.dart',
  'keys': 'keys/keys.dart',
  'snippets': 'snippets/snippets.dart',
  'tunnels': 'tunnels/tunnels.dart',
  'workspaces': 'workspaces/workspaces.dart',
};

final _core = RegExp(r'\bvaelikProvider\b');

/// How many times each of `sources` names the core.
Map<String, int> callers(Map<String, String> sources) => {
  for (final MapEntry(key: path, value: source) in sources.entries)
    if (_core.allMatches(source.replaceAll(_comment, '')).length case final n
        when n > 0)
      path: n,
};

/// What is wrong with who calls the core, for what `known` allows.
List<String> calls(Map<String, int> found, Map<String, int> known) => [
  for (final path in {...found.keys, ...known.keys})
    if ((found[path] ?? 0, known[path] ?? 0) case (final now, final before)
        when now != before)
      now > before
          ? 'lib/$path names vaelikProvider $now times, not $before: ask a '
                'repository or a controller'
          : 'lib/$path names vaelikProvider $now times: lower its $before in '
                '_callers',
];

/// The lines that the body of a `State` may have.
const _most = 1000;

/// Those that have more, by file and class, and how many. Only to go down,
/// and not to be added to.
const _long = <String, int>{};

/// A class that extends `State`, `ConsumerState` or one of the app's own
/// named like them, up to the brace that opens it.
final _state = RegExp(
  r'^(?:\w+ )*class (\w+)[^{;]*?\bextends\s+\w*State\b[^{;]*\{',
  multiLine: true,
);

/// What counts when matching braces: they, and what may hide one.
final _token = RegExp(r'''[{}]|//|/\*|(?:\br)?('{3}|"{3}|['"])''');

/// Where the block that opens at `open` ends, past its brace.
int _blockEnd(String source, int open) {
  var depth = 0;
  var at = open;
  while (true) {
    final m = _token.allMatches(source, at).firstOrNull;
    if (m == null) return source.length;
    at = m.end;
    switch (m[0]!) {
      case '{':
        depth++;
      case '}':
        if (--depth == 0) return at;
      case '//':
        at = source.indexOf('\n', at);
        if (at < 0) return source.length;
      case '/*':
        at = _commentEnd(source, at);
      case final quote:
        at = _stringEnd(source, at, m[1]!, raw: quote.startsWith('r'));
    }
  }
}

/// Where the block comment whose text starts at `at` ends: they nest.
int _commentEnd(String source, int at) {
  var depth = 1;
  for (final m in RegExp(r'/\*|\*/').allMatches(source, at)) {
    depth += m[0] == '/*' ? 1 : -1;
    if (depth == 0) return m.end;
  }
  return source.length;
}

/// Where the string whose text starts at `at` ends, with the code inside it.
int _stringEnd(String source, int at, String quote, {required bool raw}) {
  while (at < source.length) {
    if (source.startsWith(quote, at)) return at + quote.length;
    if (!raw && source.startsWith(r'${', at)) {
      at = _blockEnd(source, at + 1);
    } else {
      at += !raw && source.startsWith(r'\', at) ? 2 : 1;
    }
  }
  return source.length;
}

/// The lines of the body of each `State` of `sources`, both braces' too.
Map<String, int> states(Map<String, String> sources) => {
  for (final MapEntry(key: path, value: source) in sources.entries)
    for (final m in _state.allMatches(source))
      '$path ${m[1]}':
          '\n'
              .allMatches(
                source.substring(m.end - 1, _blockEnd(source, m.end - 1)),
              )
              .length +
          1,
};

/// What is wrong with how long they are, for what `known` allows.
List<String> tooLong(Map<String, int> found, Map<String, int> known) => [
  for (final name in {...found.keys, ...known.keys})
    if ((found[name] ?? 0, known[name]) case (final now, final before))
      if (now > (before ?? _most))
        'lib/$name has $now lines, ${before ?? _most} at most: give what it '
            'does to objects of their own'
      else if (before != null && now <= _most)
        'lib/$name has $now lines: take it out of _long'
      else if (before != null && now < before)
        'lib/$name has $now lines: lower its $before in _long',
];

/// The app's own code; Windows lists `lib\ui`.
Map<String, String> _sources() => {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
    if (f.path.replaceAll(r'\', '/') case final path
        when path.endsWith('.dart') && !path.startsWith('lib/$_bridge/'))
      path.substring('lib/'.length): f.readAsStringSync(),
};

void main() {
  test('it sees what it looks for', () {
    final graph = graphOf({
      'app.dart': "import 'ui/page.dart';",
      'core/a.dart': '''
// import '../tabs/comment.dart';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:vaelik/tabs/tabs.dart'
    show tabs;
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import 'b.dart';
''',
      'l10n/l10n.dart': "export '../core/a.dart';",
      'ui/page.dart': "import '../app.dart';",
      'hosts/editor/form.dart': "import '../../tabs/tabs.dart';",
      'tabs/tabs.dart': '''
import 'stub.dart'
    if (dart.library.io) '../hosts/hosts.dart';
import '../core/a.dart';
''',
    });
    expect(upwards(graph), [
      'lib/core/a.dart imports lib/tabs/tabs.dart',
      'lib/l10n/l10n.dart imports lib/core/a.dart',
      'lib/ui/page.dart imports lib/app.dart',
    ]);
    const known = {
      ('core', 'l10n'),
      ('core', 'tabs'),
      ('hosts', 'tabs'),
      (_root, 'ui'),
    };
    expect(pairs(graph, known), isEmpty);
    // One that is new, with who does it, and one that is gone.
    expect(
      pairs(graph, {...known, ('home', 'logs')}..remove(('hosts', 'tabs'))),
      [
        'hosts and tabs import each other:\n'
            '  lib/hosts/editor/form.dart imports lib/tabs/tabs.dart\n'
            '  lib/tabs/tabs.dart imports lib/hosts/hosts.dart',
        contains('home and logs do not'),
      ],
    );
  });

  test('it sees who goes around VaultChanges', () {
    expect(
      around({
        _listener: 'app.watchVault().listen(tell);',
        'home.dart': '// Not watchVault() nor invalidate(keysProvider).',
        'tabs/tabs.dart': 'app.watchVault().listen(tell);',
        'keys/keys.dart': '''
final keysProvider = make();
void again(Ref ref) => ref.invalidate(keysProvider);
''',
        'security/backups.dart': '''
container.invalidate(
  libraryProvider,
);
ref.invalidate(logsProvider);
final _ = ref.refresh(keysProvider.future);
''',
      }),
      [
        'lib/tabs/tabs.dart listens to the vault',
        'lib/security/backups.dart has libraryProvider read again',
        'lib/security/backups.dart has keysProvider read again',
      ],
    );
  });

  test('it sees who calls the core', () {
    final found = callers({
      'hosts/hosts_page.dart': '''
// Not vaelikProvider.
final app = ref.read(vaelikProvider);
ref
    .read(vaelikProvider)
    .lockVault();
''',
      'keys/keys.dart': 'ref.read(vaelikProvider).keys();',
      'tabs/tabs.dart': 'ref.read(tabsProvider); // vaelikProvider',
    });
    expect(found, {'hosts/hosts_page.dart': 2, 'keys/keys.dart': 1});
    expect(calls(found, found), isEmpty);
    // One more than there were, one that is new, and one that is gone.
    expect(calls(found, {'hosts/hosts_page.dart': 1, 'tabs/tabs.dart': 1}), [
      contains('hosts/hosts_page.dart names vaelikProvider 2 times, not 1'),
      contains('keys/keys.dart names vaelikProvider 1 times, not 0'),
      contains('tabs/tabs.dart names vaelikProvider 0 times: lower'),
    ]);
  });

  test('it sees how long a State is', () {
    final found = states({
      // Each line has a brace that is not one, or a string that hides where
      // it ends.
      'tabs/tabs.dart': r'''
// class _CommentState extends State<Tabs> {
class Tabs extends StatefulWidget {
  State<Tabs> createState() => _TabsState();
}

class _TabsState extends State<Tabs> {
  // It's a }.
  /* } /* } */ } */
  final a = '}' "}" '\'}';
  final b = r'\' '}';
  final c = '${{'}': "${'}'}"}['}']} }';
  final d = """
}'
""";
  void e() {}
}

class After {
}
''',
      'hosts/page.dart': '''
abstract class PageState<T extends Page>
    extends ConsumerState<T>
    with Mixed<T> {
}
class _OwnState extends PageState<Own> {}
class _Notifier extends Notifier<State> {
}
''',
    });
    expect(found, {
      'tabs/tabs.dart _TabsState': 11,
      'hosts/page.dart PageState': 2,
      'hosts/page.dart _OwnState': 1,
    });
    expect(tooLong(found, const {}), isEmpty);

    expect(tooLong({'a': _most, 'b': _most + 1}, const {}), [
      contains('lib/b has 1001 lines, 1000 at most'),
    ]);
    // One as it was, one that grew, one that shrank, one short enough and
    // one that is gone.
    expect(
      tooLong(
        {'a': 1200, 'b': 1201, 'c': 1199, 'd': _most},
        {'a': 1200, 'b': 1200, 'c': 1200, 'd': 1200, 'e': 1200},
      ),
      [
        contains('lib/b has 1201 lines, 1200 at most'),
        contains('lib/c has 1199 lines: lower its 1200'),
        contains('lib/d has 1000 lines: take it out'),
        contains('lib/e has 0 lines: take it out'),
      ],
    );
  });

  final sources = _sources();
  final graph = graphOf(sources);

  test('only VaultChanges says when the vault is read again', () {
    for (final name in _ofTheVault) {
      expect(
        sources.values.where((s) => s.contains('final $name =')),
        hasLength(1),
        reason: 'renamed? $name is what this test looks for',
      );
    }
    expect(sources[_listener], contains('watchVault('));
    final found = around(sources);
    expect(
      found,
      isEmpty,
      reason:
          'Write with VaultChanges.write, and listen to '
          'vaultChangesProvider.\n${found.join('\n')}',
    );
  });

  test('no more of the app calls the core than did', () {
    final wrong = calls(callers(sources), _callers);
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no State is longer than it may be', () {
    final found = states(sources);
    expect(
      found.keys,
      contains('terminal/terminal_pane.dart TerminalPaneState'),
      reason: 'renamed? it is how this test knows that it finds them',
    );
    final wrong = tooLong(found, _long);
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('what has a repository calls the core from there alone', () {
    for (final MapEntry(key: folder, value: file) in _repositories.entries) {
      expect(callers(sources).keys.where((path) => _folder(path) == folder), [
        ?file,
      ], reason: 'ask the repository');
    }
  });

  test('the base imports nothing from above it', () {
    final found = upwards(graph);
    expect(
      found,
      isEmpty,
      reason:
          'Move what it needs down, or let the feature hand it in (see '
          'tellNotSavedProvider).\n${found.join('\n')}',
    );
  });

  test('no more folders import each other than did', () {
    final wrong = pairs(graph, _mutual);
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });
}
