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
// And what the app reads of the vault is read again by one alone,
// `VaultChanges`.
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
  ('home', 'logs'),
  ('home', 'palette'),
  ('home', 'tabs'),
  ('hosts', 'identities'),
  ('hosts', 'import'),
  ('hosts', 'keys'),
  ('hosts', 'logs'),
  ('hosts', 'palette'),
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
