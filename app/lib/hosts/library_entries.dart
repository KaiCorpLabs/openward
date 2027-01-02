// The library's pages, as the sidebar and the rail list them.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../identities/identities.dart';
import '../keys/keys.dart';
import '../known_hosts/known_hosts.dart';
import '../l10n/l10n.dart';
import '../logs/logs.dart' show logsProvider;
import '../snippets/snippets.dart';
import '../src/rust/api/logs.dart' show LogEnd;
import '../tabs/tabs.dart';
import '../tabs/titles.dart';
import '../tunnels/tunnels.dart';
import '../workspaces/workspaces.dart';

/// A library page: its icon, name and how many things it has.
typedef LibraryEntry = ({
  PageKind page,
  IconData icon,
  String label,
  int count,
  int open,
});

/// The library's pages and what is in each; tunnels say how many are open.
/// From a build that listens to the tunnel board.
List<LibraryEntry> libraryEntries(BuildContext context, WidgetRef ref) {
  final l = context.l10n;
  final board = ref.watch(tunnelBoardProvider);
  final known = ref.watch(knownHostCountProvider).value ?? 0;
  // Not each command that runs in one.
  final (logs, recording) = ref.watch(
    logsProvider.select(
      (all) => (
        all.length,
        all.where((e) => e.end == LogEnd.open && e.recorded).length,
      ),
    ),
  );
  return [
    (
      page: PageKind.tunnels,
      icon: Icons.swap_horiz,
      label: l.tunnels,
      count: board.tunnels.length,
      open: board.open,
    ),
    (
      page: PageKind.identities,
      icon: Icons.badge_outlined,
      label: l.identities,
      count: ref.watch(identitiesProvider).value?.length ?? 0,
      open: 0,
    ),
    (
      page: PageKind.keys,
      icon: Icons.key_outlined,
      label: l.keys,
      count: ref.watch(keysProvider).value?.length ?? 0,
      open: 0,
    ),
    (
      page: PageKind.snippets,
      icon: pageIcon(PageKind.snippets),
      label: l.snippets,
      count: ref.watch(snippetsProvider).length,
      open: 0,
    ),
    (
      page: PageKind.workspaces,
      icon: Icons.dashboard_outlined,
      label: l.workspaces,
      count: ref.watch(workspacesProvider).length,
      open: 0,
    ),
    (
      page: PageKind.knownHosts,
      icon: pageIcon(PageKind.knownHosts),
      label: l.knownHosts,
      count: known,
      open: 0,
    ),
    (
      page: PageKind.logs,
      icon: pageIcon(PageKind.logs),
      label: l.logs,
      count: logs,
      open: recording,
    ),
  ];
}

/// «Túneles · 3 · 1 abierto»: zeros are noise.
String libraryEntryText(BuildContext context, LibraryEntry e) => [
  e.label,
  if (e.count > 0) '${e.count}',
  if (e.open > 0) context.l10n.openCount(e.open),
].join(' · ');
