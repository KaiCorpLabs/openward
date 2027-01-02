// The command palette (⌘K, also ⌘P and ⌘⇧P; Ctrl+Shift+K or Ctrl+Shift+P
// elsewhere): the open tabs, recent connections, everything the window
// does, the saved hosts and workspaces, the snippets and the commands run
// before, found by typing a few letters. `>` first: only the actions.

import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/connection.dart' show Phase;
import '../core/format.dart';
import '../core/keys.dart';
import '../core/library.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/vault_state.dart';
import '../history/history.dart';
import '../history/replay.dart';
import '../home/recent.dart';
import '../hosts/editors.dart';
import '../hosts/host_actions.dart' show hostAddress, overSsh;
import '../hosts/serial_dialog.dart';
import '../ui/vigia_host.dart';
import '../tabs/session_navigation.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_destination.dart';
import '../ui/vigia_palette_frame.dart';
import '../import/import_dialog.dart';
import '../keys/key_dialogs.dart';
import '../l10n/l10n.dart';
import '../logs/log_viewer.dart' show openLogById;
import '../snippets/palette.dart';
import '../snippets/snippets.dart';
import '../src/rust/api/security.dart' show VaultPhase;
import '../src/rust/api/vault.dart' show HostView, ProtocolKind;
import '../tabs/close_guard.dart' as guard;
import '../tabs/drag.dart' show paneTitle;
import '../tabs/tab_strip.dart' show renameTab;
import '../tabs/tabs.dart';
import '../tabs/titles.dart';
import '../core/visible_text.dart';
import '../ui/list_focus.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/widgets.dart';
import '../welcome/whats_new.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart';
import '../window/sidebar_state.dart';
import '../workspaces/workspaces.dart';
import '../workspaces/vigia_workspace.dart';
import '../workspaces/workspaces_page.dart';

part 'vigia_palette.dart';

/// In the order they are listed, among those that match as well.
enum _SessionKind { terminal, files }

enum _Kind { tab, recent, host, snippet, history, workspace, action }

/// One thing the palette can do.
class _Entry {
  _Entry({
    required this.kind,
    required this.title,
    required this.icon,
    required this.run,
    this.subtitle,
    this.words,
    this.keys,
    this.pill,
    this.history,
    this.host,
    this.on,
    this.id,
    this.rank = 0,
    this.favorite = false,
    this.typed = false,
    this.typeOnly = false,
    this.literal,
    this.again,
    this.sessionKind,
  });

  /// Only once something is typed: one per host or tab, too many to list
  /// before.
  final bool typed;

  final _Kind kind;

  /// A saved snippet can default to inserting the text without Enter.
  final bool typeOnly;

  /// An explicit address retains its protocol, login and port.
  final String? literal;

  /// Returning to a pane and creating another connection are separate acts.
  final _SessionKind? sessionKind;
  bool get session => sessionKind != null;
  final _Entry? again;

  /// A favorite host: shown before typing, and first among hosts.
  final bool favorite;

  /// An action's name for counting how often it runs.
  final String? id;

  /// Within the same match, lower first: how recently a host was used.
  final int rank;
  final String title;
  final String? subtitle;

  /// Other names it is looked for by; the row does not show them.
  final String? words;
  final IconData icon;

  /// A shortcut that does the same.
  final String? keys;

  /// Where a command ran.
  final String? pill;
  final HistoryEntry? history;

  /// A saved host: found by [HostMatcher], as everywhere.
  final HostView? host;

  /// The saved host that an open tab is on.
  final HostView? on;

  /// `alt`: ⌥↩, type a command without running it.
  final Future<void> Function(bool alt) run;
}

/// Opens the palette over the window whose `context` and `ref` are given:
/// what it picks runs there, once the palette is gone.
Future<void> showCommandPalette(BuildContext context, WidgetRef ref) async {
  final picked = await showDialog<(_Entry, bool)>(
    context: context,
    barrierColor: context.ow.colors.scrim,
    builder: (_) => _Palette(window: context, home: ref),
  );
  if (!context.mounted) return;
  if (picked == null) {
    ref.read(tabsProvider).currentSession?.focusTerminal?.call();
    return;
  }
  final (entry, alt) = picked;
  if (entry.id case final id?) ref.read(recentProvider.notifier).used(id);
  await entry.run(alt);
}

class _Palette extends ConsumerStatefulWidget {
  const _Palette({required this.window, required this.home});

  /// The window's context and ref: entries run after the palette closes.
  final BuildContext window;
  final WidgetRef home;

  @override
  ConsumerState<_Palette> createState() => _PaletteState();
}

class _PaletteState extends ConsumerState<_Palette> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  int _selected = 0;

  /// The entries, made once (the palette shows a moment of the window),
  /// and what shows for the query, scored once per query: moving the
  /// selection with the arrows changes neither.
  List<_Entry>? _entries;
  List<_Entry>? _shownNow;
  String? _shownFor;

  List<_Entry> get _visible {
    final all = _entries ??= _all();
    if (_shownNow == null || _shownFor != _query.text) {
      _shownFor = _query.text;
      final shown = _shown(all);
      _shownNow = Vigia.of(context) ? _distinctDestinations(shown) : shown;
    }
    return _shownNow!;
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Everything, before filtering. The palette is gone by the time an
  /// entry runs, so entries use the window's context and ref.
  List<_Entry> _all() {
    final l = context.l10n;
    final window = widget.window;
    final home = widget.home;
    final tabs = ref.read(tabsProvider.notifier);
    final state = ref.read(tabsProvider);
    final desktop = Vigia.of(context);
    final session = state.currentSession;
    final terminal = session != null && !session.isDisposed;
    // The tab in front, and its active pane if it has others.
    final tab = state.current;
    final panes = tab is SessionTab ? tab.panes : null;
    final split = tab is SessionTab && tab.panes.isSplit ? tab : null;
    final pane = panes?.active;
    final partner = split == null ? null : panes!.swapPartner(pane!);
    final names = split == null
        ? null
        : paneNames(split.panes, (p) => paneTitle(window, p));
    // For this tab, and this pane: with the palette open, a shell may end
    // and take either away.
    void onTab(void Function(int index) f) {
      final at = home.read(tabsProvider).tabs.indexOf(tab!);
      if (at >= 0) f(at);
    }

    void onPane(void Function(SessionTab tab, Pane pane) f) => onTab((_) {
      if (panes!.leaves.contains(pane)) f(tab! as SessionTab, pane!);
    });
    final container = ProviderScope.containerOf(window);
    final deliveries = desktop && terminal
        ? snippetTargetsNow(window, container, snippetTargets(container))
        : const <SnippetTarget>[];
    // If the selected pane, its shell or the broadcast set changed while
    // filtering, a different session must never inherit the command.
    bool stillSelected() {
      if (!desktop) return true;
      final current = snippetTargets(container);
      if (current.isNotEmpty &&
          current.length == deliveries.length &&
          deliveries.indexed.every(
            (item) =>
                identical(item.$2.terminal, current[item.$1]) &&
                item.$2.shell == current[item.$1].shellGeneration,
          )) {
        return true;
      }
      tellNotSent((l) => l.vigiaSnippetChanged);
      return false;
    }

    final phase = ref.read(securityProvider).phase;
    final canLockVault =
        phase == VaultPhase.unlocked || phase == VaultPhase.changing;
    _Entry action(
      String id,
      String title,
      IconData icon,
      VoidCallback f, {
      AppShortcut? shortcut,
      String? words,
    }) => _Entry(
      kind: _Kind.action,
      id: id,
      title: title,
      words: words,
      icon: icon,
      keys: shortcut?.label(l),
      run: (_) async => f(),
    );
    final out = <_Entry>[];
    final library = ref.read(libraryProvider);
    final recent = ref.read(recentProvider);
    final hosts = {for (final h in library.hosts) h.id: h};
    // The open tabs, to jump to by name.
    final desktopTabs = desktop ? _desktopSessions(state, hosts) : null;
    for (final (i, t) in state.tabs.indexed) {
      if (desktopTabs?[t] case final choices?) {
        out.addAll(choices);
        continue;
      }
      final c = switch (t) {
        SessionTab(:final panes) =>
          panes.active.controller ?? panes.controllers.firstOrNull,
        SftpTab(:final controller) => controller,
        _ => null,
      };
      final host = c?.hostId == null ? null : hosts[c!.hostId];
      final last = i == state.tabs.length - 1;
      out.add(
        _Entry(
          kind: _Kind.tab,
          title: tabTitle(window, t),
          subtitle: host != null ? hostAddress(host) : c?.target?.label,
          on: host,
          icon: switch (t) {
            SessionTab() => Icons.terminal,
            SftpTab() => Icons.folder_outlined,
            PageTab(:final page) => pageIcon(page),
          },
          pill: i == state.active ? l.paletteHere : null,
          keys: i < 8
              ? AppShortcut.tabLabel(l, i + 1)
              : last
              ? AppShortcut.lastTab.label(l)
              : null,
          // Where it is by then: one before it may have closed.
          run: (_) async {
            final at = home.read(tabsProvider).tabs.indexOf(t);
            if (at >= 0) tabs.select(at);
          },
        ),
      );
    }

    // Where it connected lately; a host deleted since is left out.
    final now = DateTime.now();
    final recency = <String, int>{};
    for (final (i, r) in recent.connections.indexed) {
      final id = r.hostId;
      final host = id == null ? null : hosts[id];
      final target = r.address == null
          ? null
          : QuickTarget.parseStored(r.address!);
      if (host == null && target == null) continue;
      if (id != null) recency[id] = i;
      out.add(
        _Entry(
          kind: _Kind.recent,
          literal: target?.label,
          title: host?.label ?? target!.label,
          subtitle: host != null ? hostAddress(host) : null,
          on: host,
          icon: Icons.schedule,
          pill: agoText(
            l,
            now.difference(DateTime.fromMillisecondsSinceEpoch(r.at)),
          ),
          rank: i,
          id: null,
          run: (alt) async => host != null
              ? (alt && overSsh(host)
                    ? tabs.openSftp(hostId: host.id, label: host.label)
                    : tabs.openHost(host))
              : tabs.openAddress(target!),
        ),
      );
    }

    if (terminal) {
      final here = historyPlace(session);
      final history = [...ref.read(historyProvider)];
      // This host's first, then the rest; newest first in each.
      history.sort((a, b) {
        final ha = a.where == here ? 0 : 1;
        final hb = b.where == here ? 0 : 1;
        return ha != hb ? ha - hb : b.at - a.at;
      });
      // A saved host by its name now, if it was renamed since.
      final library = ref.read(libraryProvider);
      String named(HistoryEntry h) => h.where.startsWith('host:')
          ? library.host(h.where.substring(5))?.label ?? h.label
          : h.label;
      for (final h in history) {
        out.add(
          _Entry(
            kind: _Kind.history,
            title: h.command,
            icon: Icons.history,
            pill: named(h),
            history: h,
            run: (alt) async {
              if (stillSelected()) {
                await replayHistory(window, container, h, typeOnly: alt);
              }
            },
          ),
        );
      }
    }

    for (final w in ref.read(workspacesProvider)) {
      out.add(
        _Entry(
          kind: _Kind.workspace,
          title: w.spec.name,
          subtitle: workspaceSummary(l, w.spec.tabs.length, w.sessions),
          icon: Icons.dashboard_outlined,
          run: (_) async {
            await reviewWorkspace(window, home, w);
          },
        ),
      );
    }

    out.addAll([
      if (Device.localTerminal)
        action(
          'local',
          l.openLocal,
          Icons.terminal,
          tabs.openLocal,
          shortcut: AppShortcut.openLocal,
        ),
      if (Device.serialPorts)
        action(
          'serial',
          l.serialOpenEllipsis,
          Icons.cable,
          () => showSerialOpen(window, home),
        ),
      action(
        'newHost',
        l.newHost,
        Icons.add,
        () => showHostEditor(window, home),
        shortcut: AppShortcut.newHost,
      ),
      action(
        'sidebar',
        l.toggleSidebar,
        Icons.view_sidebar_outlined,
        home.read(sidebarProvider.notifier).toggle,
        shortcut: AppShortcut.toggleSidebar,
      ),
      if (terminal) ...[
        action(
          'splitRight',
          l.splitRight,
          Icons.vertical_split_outlined,
          () => tabs.split(Axis.horizontal),
          shortcut: AppShortcut.splitRight,
        ),
        action(
          'splitDown',
          l.splitDown,
          Icons.horizontal_split_outlined,
          () => tabs.split(Axis.vertical),
          shortcut: AppShortcut.splitDown,
        ),
        action(
          'broadcast',
          l.paletteBroadcast,
          Icons.cell_tower,
          tabs.toggleBroadcast,
          shortcut: AppShortcut.broadcast,
          // Its name in every language until it had one of its own.
          words: 'broadcast',
        ),
        action(
          'find',
          l.findInTerminal,
          Icons.manage_search,
          () => home.read(tabsProvider).currentSession?.openFind(),
          shortcut: AppShortcut.find,
        ),
        action(
          'snippets',
          l.snippets,
          Icons.terminal,
          () => showSnippetPalette(window),
          shortcut: AppShortcut.snippets,
        ),
        // A router's ROM monitor waits for one.
        if (session.connected?.protocol == ProtocolKind.serial)
          action(
            'break',
            l.serialSendBreak,
            Icons.bolt,
            () => session.session.sendBreak(),
          ),
        if (session.overSsh)
          action(
            'sftp',
            l.openSftp,
            Icons.folder_outlined,
            tabs.openSftpHere,
            shortcut: AppShortcut.openSftp,
          ),
        if (session.logGoesOn)
          session.log!.paused
              ? action(
                  'log.resume',
                  l.logResume,
                  Icons.fiber_manual_record,
                  () => session.pauseLog(false),
                )
              : action(
                  'log.pause',
                  l.logPause,
                  Icons.pause,
                  () => session.pauseLog(true),
                ),
        if (session.logId case final id?)
          action(
            'log.open',
            l.logOpenThis,
            Icons.subject,
            () => openLogById(window, home, id),
          ),
        // Mosh keeps none.
        if (session.phase != Phase.connected ||
            !(session.connected?.mosh ?? false))
          action(
            'clearScrollback',
            l.clearScrollback,
            Icons.cleaning_services_outlined,
            () {
              if (!session.isDisposed) session.session.clearHistory();
            },
          ),
        action(
          'openOther',
          l.openOtherHere,
          Icons.find_replace,
          () => onPane(tabs.openOtherHere),
        ),
      ],
      if (split != null) ...[
        action(
          'maximize',
          split.panes.maximized == null ? l.maximizePane : l.restorePanes,
          split.panes.maximized == null
              ? Icons.fullscreen
              : Icons.fullscreen_exit,
          tabs.toggleMaximize,
          shortcut: AppShortcut.maximizePane,
        ),
        action(
          'equalize',
          l.equalizePanes,
          Icons.view_column_outlined,
          tabs.equalize,
          shortcut: AppShortcut.equalizePanes,
        ),
        // One shown alone has nothing to take from the others.
        if (split.panes.maximized == null) ...[
          action(
            'growPane',
            l.growPane,
            Icons.open_in_full,
            () => tabs.growPane(paneStep),
            shortcut: AppShortcut.growPane,
          ),
          action(
            'shrinkPane',
            l.shrinkPane,
            Icons.close_fullscreen,
            () => tabs.growPane(-paneStep),
            shortcut: AppShortcut.shrinkPane,
          ),
        ],
        if (partner != null)
          action(
            'swapPane',
            l.swapWith(names![partner] ?? ''),
            Icons.swap_horiz,
            () => onPane(tabs.swapPane),
          ),
        action(
          'moveToNewTab',
          l.moveToNewTab,
          Icons.open_in_new,
          () => onPane(tabs.moveToNewTab),
        ),
        action(
          'separate',
          l.separatePanes,
          Icons.call_split,
          () => onTab(tabs.separate),
        ),
      ],
      if (terminal)
        action(
          'renameTab',
          l.paletteRenameTab,
          Icons.edit_outlined,
          () => onTab((i) => unawaited(renameTab(window, i))),
        ),
      if (panes != null && panes.controllers.isNotEmpty)
        action(
          'duplicateTab',
          l.paletteDuplicateTab,
          Icons.copy_outlined,
          () => onTab(tabs.duplicate),
        ),
      if (captureTabs(state).isNotEmpty)
        action('saveTabs', l.saveOpenTabs, Icons.bookmark_add_outlined, () {
          unawaited(saveWorkspaceDialog(window, home));
        }),
      if (tab != null)
        action(
          'closeTab',
          split == null ? l.closeTab : l.closePane,
          Icons.close,
          split == null
              ? () => onTab((i) => unawaited(guard.closeTab(window, i)))
              : () => onPane(
                  (tab, pane) => unawaited(guard.closePane(window, tab, pane)),
                ),
          shortcut: AppShortcut.closeTab,
        ),
      if (split != null)
        action(
          'closeWholeTab',
          desktop ? l.vigiaCloseGroup(split.panes.leaves.length) : l.closeTab,
          Icons.close,
          () => onTab((i) => unawaited(guard.closeTab(window, i))),
        ),
      if (tab != null && state.tabs.length > 1)
        action(
          'closeOtherTabs',
          l.paletteCloseOtherTabs,
          Icons.tab_unselected,
          () => onTab((i) => unawaited(guard.closeOtherTabs(window, i))),
        ),
      action('newKey', l.newKeyAction, Icons.key_outlined, () async {
        if (await showNewKeyDialog(window) != null) {
          tabs.openPage(PageKind.keys);
        }
      }),
      action(
        'import',
        l.importEllipsis,
        Icons.file_download_outlined,
        () => showImport(window, home),
      ),
      action(
        'page.hosts',
        l.goToPage(l.hosts),
        Icons.dns_outlined,
        () => tabs.openPage(PageKind.hosts),
        shortcut: AppShortcut.hosts,
      ),
      action(
        'page.logs',
        l.goToPage(l.logs),
        Icons.history,
        () => tabs.openPage(PageKind.logs),
        shortcut: AppShortcut.logs,
      ),
      for (final (page, title, icon) in [
        (PageKind.keys, l.keys, Icons.key_outlined),
        (PageKind.workspaces, l.workspaces, Icons.dashboard_outlined),
        (PageKind.identities, l.identities, Icons.badge_outlined),
        (PageKind.snippets, l.snippets, Icons.terminal),
        (PageKind.tunnels, l.tunnels, Icons.swap_horiz),
        if (Vigia.of(context))
          (PageKind.sessions, l.vigiaSessions, Icons.web_asset_outlined),
        (PageKind.knownHosts, l.knownHosts, Icons.verified_user_outlined),
      ])
        action(
          'page.${page.name}',
          l.goToPage(title),
          icon,
          () => tabs.openPage(page),
        ),
      action(
        'settings',
        l.settings,
        Icons.settings_outlined,
        () => tabs.openPage(PageKind.settings),
        shortcut: AppShortcut.settings,
      ),
      if (canLockVault)
        _Entry(
          kind: _Kind.action,
          id: 'lockVault',
          title: l.paletteLockVault,
          icon: Icons.lock_outline,
          keys: AppShortcut.lockVault.label(l),
          run: (_) async {
            home.read(historyProvider.notifier).flush();
            await home.read(vaelikProvider).lockVault();
          },
        ),
      action(
        'shortcuts',
        l.shortcutsTitle,
        Icons.keyboard_outlined,
        () => showShortcuts(window),
        shortcut: AppShortcut.shortcuts,
      ),
      action(
        'news',
        l.whatsNew,
        Icons.auto_awesome_outlined,
        () => showWhatsNew(window, home),
      ),
    ]);

    for (final h in library.hosts) {
      final favorite = h.favorite;
      out.add(
        _Entry(
          kind: _Kind.host,
          host: h,
          title: h.label,
          subtitle: hostAddress(h),
          icon: favorite == null
              ? Icons.dns_outlined
              : Icons.star_outline_rounded,
          pill: favorite == null ? null : l.favoriteLower,
          favorite: favorite != null,
          rank: favorite != null
              ? favorite - 100000
              : recency[h.id] ?? RecentNotifier.limit,
          run: (alt) async => alt && overSsh(h)
              ? tabs.openSftp(hostId: h.id, label: h.label)
              : tabs.openHost(h),
        ),
      );
    }

    // In a terminal: «Dividir con …» another tab or a host, on the right
    // of the active pane.
    if (state.current is SessionTab) {
      for (final t in state.tabs) {
        if (t is! SessionTab || identical(t, state.current)) continue;
        out.add(
          _Entry(
            kind: _Kind.action,
            id: 'splitWith',
            title: l.splitWith(tabTitle(window, t)),
            subtitle: l.splitWithNote,
            icon: Icons.vertical_split_outlined,
            typed: true,
            run: (_) async => tabs.splitWith(other: t),
          ),
        );
      }
      for (final h in library.hosts) {
        out.add(
          _Entry(
            kind: _Kind.action,
            id: 'splitWith',
            title: l.splitWith(h.label),
            subtitle: l.splitWithNote,
            icon: Icons.vertical_split_outlined,
            typed: true,
            run: (_) async => tabs.splitWith(host: h),
          ),
        );
      }
    }

    if (terminal) {
      for (final s in ref.read(snippetsProvider)) {
        out.add(
          _Entry(
            kind: _Kind.snippet,
            title: s.spec.label,
            subtitle: s.spec.script.split('\n').first,
            icon: Icons.code,
            typeOnly: s.spec.typeOnly,
            run: (alt) async {
              if (stillSelected()) {
                await runSnippet(
                  window,
                  container,
                  s,
                  targets: desktop ? deliveries : null,
                  typeOnly: alt ? true : null,
                );
              }
            },
          ),
        );
      }
    }
    // The actions that run most go first; the rest keep their order.
    final used = recent.actions;
    final actions = [
      for (final e in out)
        if (e.kind == _Kind.action) e,
    ];
    final order = {for (final (i, e) in actions.indexed) e: i};
    actions.sort((a, b) {
      final n = (used[b.id] ?? 0) - (used[a.id] ?? 0);
      return n != 0 ? n : order[a]! - order[b]!;
    });
    return [
      for (final e in out)
        if (e.kind != _Kind.action) e,
      ...actions,
    ];
  }

  /// With nothing typed, a few of each; otherwise what matches, the
  /// strongest first ([matchTier]; before all, what is called just so) and,
  /// among those, by kind. `>` first keeps only the actions.
  List<_Entry> _shown(List<_Entry> all) {
    var q = _query.text.trim().toLowerCase();
    QuickTarget? target;
    final onlyActions = q.startsWith('>');
    if (onlyActions) {
      q = q.substring(1).trim();
      all = [
        for (final e in all)
          if (e.kind == _Kind.action) e,
      ];
    } else if (q.isNotEmpty) {
      // Saved hosts come as hosts while typing; what was typed by hand
      // stays as a recent connection.
      all = [
        for (final e in all)
          if (e.kind != _Kind.recent || e.subtitle == null) e,
      ];
      target = QuickTarget.parse(_query.text);
    }
    if (q.isEmpty) {
      final counts = <_Kind, int>{};
      final most = {
        _Kind.tab: 9,
        _Kind.recent: 5,
        _Kind.history: 5,
        _Kind.workspace: 5,
        _Kind.action: 1000,
        _Kind.host: 0,
        _Kind.snippet: 0,
      };
      final kept = <_Entry>[
        for (final e in all)
          if (!e.typed &&
              (e.favorite ||
                  (counts[e.kind] = (counts[e.kind] ?? 0) + 1) <=
                      most[e.kind]!))
            e,
      ];
      final order = {for (final (i, e) in kept.indexed) e: i};
      return kept..sort(
        (a, b) => a.kind.index != b.kind.index
            ? a.kind.index - b.kind.index
            : a.favorite && b.favorite
            ? a.rank - b.rank
            : order[a]! - order[b]!,
      );
    }
    final scored = <({_Entry entry, int tier, int score})>[];
    final hosts = HostMatcher(q, ref.read(libraryProvider));
    // Before any kind: with 10.0.0.5 saved, a tab on 10.0.0.50 is not it.
    bool exact(_Entry e) =>
        e.title.toLowerCase() == q ||
        (e.kind == _Kind.tab && e.subtitle?.toLowerCase() == q) ||
        switch (e.on ?? e.host) {
          final h? => hosts.isExact(h),
          null => false,
        };
    for (final e in all) {
      if (e.host case final h?) {
        if ((hosts.tier(h), hosts.score(h)) case (final tier?, final score?)) {
          scored.add((entry: e, tier: exact(e) ? -1 : tier, score: score));
        }
        continue;
      }
      // The title counts for more than what goes with it.
      final found = [
        for (final (i, text) in [e.title, e.subtitle, e.pill, e.words].indexed)
          if (text != null)
            if (matchScore(text, q) case final s?)
              (tier: matchTier(s), score: s + i),
      ];
      if (found.isEmpty) continue;
      scored.add((
        entry: e,
        tier: exact(e) ? -1 : found.map((f) => f.tier).reduce(min),
        score: found.map((f) => f.score).reduce(min),
      ));
    }
    // It looks like an address, and not only like a name.
    final address = target != null && RegExp(r'[@.:]').hasMatch(_query.text);
    // Letters scattered here and there are for when there is nothing else.
    if (address || scored.any((s) => s.tier < 2)) {
      scored.removeWhere((s) => s.tier >= 2);
    }
    // Stable: what is the same keeps its order.
    final order = {for (final (i, e) in all.indexed) e: i};
    scored.sort((a, b) {
      for (final by in [
        a.tier - b.tier,
        a.entry.kind.index - b.entry.kind.index,
        a.score - b.score,
        a.entry.rank - b.entry.rank,
      ]) {
        if (by != 0) return by;
      }
      return order[a.entry]! - order[b.entry]!;
    });
    final counts = <_Kind, int>{};
    final shown = [
      for (final (:entry, tier: _, score: _) in scored)
        if ((counts[entry.kind] = (counts[entry.kind] ?? 0) + 1) <= 30) entry,
    ];
    // A name alone may be a server too, when no saved host has it.
    if (target != null && (address || !shown.any((e) => e.host != null))) {
      final to = target;
      final tabs = ref.read(tabsProvider.notifier);
      final saved = [for (final e in all) ?e.host];
      shown.insert(
        typedFirst(to, saved, hosts) ? 0 : shown.length,
        _Entry(
          kind: _Kind.action,
          title: context.l10n.connectToAddress(to.label),
          literal: to.label,
          icon: Icons.terminal,
          run: (_) async => tabs.openAddress(to),
        ),
      );
    }
    return shown;
  }

  KeyEventResult _key(KeyEvent e, List<_Entry> shown) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    // Also with the cursor in the search, which would keep Esc otherwise.
    if (k == LogicalKeyboardKey.escape) {
      Navigator.maybePop(context);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      if (shown.isEmpty) return KeyEventResult.handled;
      final step = k == LogicalKeyboardKey.arrowDown ? 1 : -1;
      setState(
        () => _selected = (_selected + step + shown.length) % shown.length,
      );
      _reveal();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (shown.isNotEmpty) {
        final alt = HardwareKeyboard.instance.isAltPressed;
        final chosen = shown[_selected.clamp(0, shown.length - 1)];
        final another = HardwareKeyboard.instance.isShiftPressed && !alt;
        Navigator.pop(context, (
          another ? chosen.again ?? chosen : chosen,
          alt,
        ));
      }
      return KeyEventResult.handled;
    }
    // ⌘⌫ (Ctrl+Shift+Backspace): out of the history.
    final mods = hardwareMods();
    final forget = macShortcuts
        ? mods & Mods.superKey != 0
        : mods & Mods.ctrl != 0 && mods & Mods.shift != 0;
    if (k == LogicalKeyboardKey.backspace && forget && shown.isNotEmpty) {
      final h = shown[_selected.clamp(0, shown.length - 1)].history;
      if (h != null) {
        ref.read(historyProvider.notifier).remove(h);
        setState(() => _entries = _shownNow = null);
        _reveal();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _queryChanged(String _) {
    setState(() => _selected = 0);
    _reveal();
  }

  /// Keeps the selected row in view, once it is laid out; with the first,
  /// its heading too.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    final shown = _visible;
    if (shown.isEmpty) return;
    final at = _selected.clamp(0, shown.length - 1);
    if (at == 0) return _scroll.jumpTo(0);
    final row = GlobalObjectKey(shown[at]).currentContext;
    if (row != null) revealRow(row);
  });

  String _heading(AppLocalizations l, _Kind k) => switch (k) {
    _Kind.tab => l.paletteTabs,
    _Kind.recent => l.paletteRecent,
    _Kind.history => l.paletteHistory,
    _Kind.workspace => l.workspaces,
    _Kind.action => l.paletteActions,
    _Kind.host => l.paletteHosts,
    _Kind.snippet => l.snippets,
  };

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final shown = _visible;
    final selected = shown.isEmpty ? -1 : _selected.clamp(0, shown.length - 1);
    if (Vigia.of(context)) return _desktopPalette(shown, selected);
    final mono = monoStyle(context, size: 12);
    Widget hint(String keys, String text) => Padding(
      padding: const EdgeInsets.only(right: OwSpace.s7),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: keys, style: mono),
            TextSpan(text: ' $text'),
          ],
        ),
        style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
      ),
    );
    final rows = <Widget>[];
    _Kind? last;
    for (final (i, e) in shown.indexed) {
      if (e.kind != last) {
        last = e.kind;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(
              OwSpace.s5,
              OwSpace.s4,
              OwSpace.s5,
              OwSpace.s2,
            ),
            child: SectionLabel(_heading(l, e.kind)),
          ),
        );
      }
      rows.add(
        KeyedSubtree(
          key: GlobalObjectKey(e),
          child: _item(context, e, i == selected),
        ),
      );
    }
    final current = selected < 0 ? null : shown[selected];
    return Padding(
      // Over a phone's keyboard, not under it.
      padding: MediaQuery.viewInsetsOf(context),
      child: Align(
        alignment: const Alignment(0, -0.7),
        child: Material(
          color: c.raised,
          elevation: 16,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: c.outline),
            borderRadius: BorderRadius.circular(ow.shape.panel),
          ),
          child: SizedBox(
            width: 620,
            child: Padding(
              padding: const EdgeInsets.all(OwSpace.s3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Focus(
                    onKeyEvent: (_, e) => _key(e, shown),
                    child: TextField(
                      key: const ValueKey('palette.query'),
                      controller: _query,
                      autofocus: true,
                      onChanged: _queryChanged,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        hintText: l.paletteHint,
                        prefixIcon: Icon(
                          Icons.keyboard_command_key,
                          size: 16,
                          color: c.accentText,
                        ),
                      ),
                    ),
                  ),
                  Divider(height: 1, color: c.border),
                  if (shown.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(OwSpace.s7),
                      child: Text(
                        l.paletteNothing,
                        style: TextStyle(color: c.textMuted),
                      ),
                    )
                  else
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 420),
                        // All the rows built, and not only those in view:
                        // the arrows go round from one end to the other.
                        child: SingleChildScrollView(
                          controller: _scroll,
                          padding: const EdgeInsets.only(bottom: OwSpace.s2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: rows,
                          ),
                        ),
                      ),
                    ),
                  Divider(height: 1, color: c.border),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      OwSpace.s5,
                      OwSpace.s4,
                      OwSpace.s3,
                      OwSpace.s3,
                    ),
                    child: Wrap(
                      children: [
                        hint('↑↓', l.paletteChoose),
                        hint('↩', switch (current?.kind) {
                          _Kind.history || _Kind.snippet => l.paletteRun,
                          _Kind.host ||
                          _Kind.recent ||
                          _Kind.workspace ||
                          _Kind.tab => l.paletteOpen,
                          _ => l.paletteDo,
                        }),
                        if (current?.kind == _Kind.history ||
                            current?.kind == _Kind.snippet)
                          hint(isApple ? '⌥↩' : 'Alt+↩', l.paletteTypeOnly),
                        if (current?.kind == _Kind.host ||
                            (current?.kind == _Kind.recent &&
                                current?.subtitle != null))
                          hint(isApple ? '⌥↩' : 'Alt+↩', l.openSftp),
                        if (!_query.text.trimLeft().startsWith('>'))
                          hint('>', l.paletteOnlyActions),
                        if (current?.kind == _Kind.history)
                          hint(
                            keysFor(
                              '⌘⌫',
                              '${l.ctrlShiftPrefix}${l.keyBackspace}',
                            ),
                            l.paletteForget,
                          ),
                        hint('Esc', l.paletteClose),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Classic palette rows are rendered from the entry alone.
Widget _item(BuildContext context, _Entry e, bool selected) {
  final ow = context.ow;
  final c = ow.colors;
  final mono = e.kind == _Kind.history;
  final host = e.host ?? e.on;
  if (!touchFirst && host != null && host.environment != null) {
    final address = e.kind == _Kind.tab && e.subtitle != null
        ? e.subtitle!
        : hostAddress(host);
    final env = host.environment;
    return VigiaTile(
      key: ValueKey('palette.${e.kind.name}.${e.title}'),
      onTap: () => Navigator.pop(context, (e, false)),
      selected: selected,
      color: selected ? c.selected : c.raised,
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s5,
        vertical: OwSpace.s4,
      ),
      tooltip: '${e.title} · $address',
      child: LayoutBuilder(
        builder: (context, box) {
          final compact =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 445;
          return Row(
            children: [
              Icon(e.icon, size: OwIcon.normal, color: c.textMuted),
              const SizedBox(width: OwSpace.s5),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: OwWeight.strong,
                        color: c.text,
                      ),
                    ),
                    const SizedBox(height: OwSpace.s1),
                    Text(
                      address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(
                        context,
                        size: OwText.small,
                        color: c.textMuted,
                      ),
                    ),
                    if (compact && env != null)
                      EnvironmentName(env, plain: true),
                  ],
                ),
              ),
              if (!compact && env != null) ...[
                const SizedBox(width: OwSpace.s4),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .31),
                  child: EnvironmentName(env),
                ),
              ],
              if (!compact && e.kind == _Kind.recent && e.pill != null) ...[
                const SizedBox(width: OwSpace.s4),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .23),
                  child: Text(
                    e.pill!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textSubtle,
                    ),
                  ),
                ),
              ],
              if (host.favorite != null && e.kind == _Kind.host) ...[
                const SizedBox(width: OwSpace.s4),
                Semantics(
                  label: context.l10n.favorite,
                  child: VigiaIcon(
                    Glyph.star,
                    color: c.warn,
                    filled: true,
                    size: OwIcon.small,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
  return SizedBox(
    height: OwSize.control(40),
    child: Material(
      color: selected ? c.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(ow.shape.radius),
      child: InkWell(
        key: ValueKey('palette.${e.kind.name}.${e.title}'),
        borderRadius: BorderRadius.circular(ow.shape.radius),
        onTap: () => Navigator.pop(context, (e, false)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
          child: Row(
            children: [
              Icon(e.icon, size: 15, color: c.textMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        e.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: mono
                            ? monoStyle(context, size: 12, color: c.text)
                            : null,
                      ),
                    ),
                    if (e.subtitle != null) ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          e.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle(
                            context,
                            size: 12,
                            color: c.textSubtle,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (e.pill != null)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s4),
                  child: Pill(e.pill!, tone: PillTone.neutral),
                ),
              // Empty: it has none in this profile.
              if (e.keys case final keys? when keys.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s4),
                  child: KeyCap(keys),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
