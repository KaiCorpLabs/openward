// What the performance findings are measured with: how often each widget is
// built, how many there are, long lists to do it with, and the line that
// leaves the figure in the log of a run. How often the core is asked is in
// `FakeOpenWard.counts`.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/src/rust/api/logs.dart';
import 'package:openward/src/rust/api/sftp.dart';
import 'package:openward/src/rust/api/vault.dart';

import 'lock_fakes.dart';

/// The builds from now to the end of the test, first ones included, by the
/// name of the widget's type (many are private to their file); only those
/// inside a widget of the type [under], if given. Emptied, it starts again.
Map<String, int> countBuilds({Type? under}) {
  final builds = <String, int>{};
  final before = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    before?.call(element, builtOnce);
    if (under != null) {
      var inside = false;
      element.visitAncestorElements((e) {
        inside = e.widget.runtimeType == under;
        return !inside;
      });
      if (!inside) return;
    }
    builds.update(
      '${element.widget.runtimeType}',
      (n) => n + 1,
      ifAbsent: () => 1,
    );
  };
  addTearDown(() {
    debugOnRebuildDirtyWidget = before;
  });
  return builds;
}

/// How many widgets of the type called [type] there are, on the screen or
/// not.
int mounted(String type) => collectAllElementsFrom(
  WidgetsBinding.instance.rootElement!,
  skipOffstage: false,
).where((e) => '${e.widget.runtimeType}' == type).length;

/// [n] hosts, in no group.
List<HostView> manyHosts(int n) => [
  for (var i = 0; i < n; i++) hostView('host$i'),
];

/// [n] logs of sessions that ended.
List<LogEntry> manyLogs(int n) => [
  for (var i = 0; i < n; i++) logEntry('log$i', label: 'host$i-1'),
];

/// [n] files uploaded, or as [state] says.
List<TransferView> manyTransfers(
  int n, {
  TransferState state = TransferState.done,
}) => [
  for (var i = 0; i < n; i++)
    TransferView(
      id: BigInt.from(i),
      direction: TransferDirection.upload,
      name: 'file$i',
      source: '/tmp/file$i',
      sources: 1,
      destDir: '/srv',
      host: 'web-1',
      isDir: false,
      files: 1,
      filesDone: state == TransferState.done ? 1 : 0,
      skipped: 0,
      uncopied: 0,
      uncopiedWhy: const [],
      incomplete: const [],
      notes: const [],
      total: 100,
      done: state == TransferState.done ? 100 : 0,
      rate: 0,
      state: state,
    ),
];

/// Leaves a figure of the finding [id] in the log of the run, to compare
/// before and after its fix.
void measured(String id, String what, num n) {
  // ignore: avoid_print
  print('measured: $id $what $n');
}
