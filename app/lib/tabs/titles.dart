// A tab's name, icon and mark, the same wherever it is listed.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../l10n/l10n.dart';
import '../logs/log_viewer.dart' show logViewerProvider;
import '../logs/logs.dart' show logLabel, whenText;
import '../src/rust/api/vault.dart' show HostView;
import '../ui/environment.dart';
import 'drag.dart';
import 'tabs.dart';

/// A page's icon, the same in its tab, the rail and the palette.
IconData pageIcon(PageKind page) => switch (page) {
  PageKind.hosts => Icons.dns_outlined,
  PageKind.sessions => Icons.web_asset_outlined,
  PageKind.settings => Icons.settings_outlined,
  PageKind.tunnels => Icons.swap_horiz,
  PageKind.identities => Icons.badge_outlined,
  PageKind.keys => Icons.key_outlined,
  // Their own: the terminal's is a shell's, the shield the post-quantum
  // exchange's.
  PageKind.snippets => Icons.text_snippet_outlined,
  PageKind.workspaces => Icons.dashboard_outlined,
  PageKind.knownHosts => Icons.fingerprint,
  PageKind.logs => Icons.history,
  PageKind.log => Icons.subject,
};

/// A tab's name, as its label says.
String tabTitle(BuildContext context, OpenTab tab) {
  final l = context.l10n;
  return switch (tab) {
    // Split: its panes' names, «web-1 · db-primary».
    SessionTab(:final panes) when panes.isSplit => () {
      final names = paneNames(
        panes,
        (p) => paneTitle(context, p),
      ).values.toList();
      final shown = names.take(3).join(' · ');
      return names.length > 3 ? '$shown +${names.length - 3}' : shown;
    }(),
    SessionTab(:final panes) =>
      (panes.active.controller ?? panes.controllers.firstOrNull)
              ?.displayTitle ??
          l.newPane,
    SftpTab(:final controller) => l.sftpTabTitle(controller.label),
    PageTab(:final page) => switch (page) {
      PageKind.hosts => l.hosts,
      PageKind.sessions => l.vigiaSessions,
      PageKind.settings => l.settings,
      PageKind.tunnels => l.tunnels,
      PageKind.identities => l.identities,
      PageKind.keys => l.keys,
      PageKind.snippets => l.snippets,
      PageKind.workspaces => l.workspaces,
      PageKind.knownHosts => l.knownHosts,
      PageKind.logs => l.logs,
      // The recording it shows: «web-1 · ayer, 18:10».
      PageKind.log => switch (ProviderScope.containerOf(
        context,
        listen: false,
      ).read(logViewerProvider)) {
        final v? => l.logTabTitle(logLabel(l, v.entry), whenText(l, v.entry)),
        null => l.logTab,
      },
    },
  };
}

/// The saved host a tab is connected to, if it is one.
HostView? tabHost(OpenTab tab, Library library) {
  final id = switch (tab) {
    SessionTab(:final panes) =>
      (panes.active.controller ?? panes.controllers.firstOrNull)?.hostId,
    SftpTab(:final controller) => controller.hostId,
    PageTab() => null,
  };
  return id == null ? null : library.host(id);
}

/// A tab's mark: its host's system, tinted by its environment; a folder
/// for its files, the panes' glyph when split, a shell for a local one and
/// a server's outline for an address not saved.
Widget tabBadge(
  OpenTab tab,
  Library library, {
  double size = 22,
  bool tagged = false,
}) {
  final host = tabHost(tab, library);
  final env = host?.environment;
  return switch (tab) {
    SftpTab() => SystemBadge(
      icon: Icons.folder_outlined,
      env: env,
      size: size,
      tagged: tagged,
    ),
    SessionTab(:final panes) when panes.isSplit => SystemBadge(
      icon: Icons.vertical_split_outlined,
      env: env,
      size: size,
      tagged: tagged,
    ),
    SessionTab(:final panes) => switch (panes.active.controller ??
        panes.controllers.firstOrNull) {
      final c? when c.isLocal => SystemBadge(icon: Icons.terminal, size: size),
      final c? when c.hostId == null => SystemBadge(code: '?', size: size),
      _ => SystemBadge(
        code: host?.system?.code,
        env: env,
        size: size,
        tagged: tagged,
      ),
    },
    PageTab(:final page) => SystemBadge(icon: pageIcon(page), size: size),
  };
}
