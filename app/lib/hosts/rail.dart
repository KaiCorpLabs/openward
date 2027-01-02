import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart' show HostView;
import '../tabs/tabs.dart';
import '../tabs/titles.dart';
import '../tabs/session_navigation.dart';
import '../terminal/controller.dart';
import '../tunnels/tunnels.dart';
import '../ui/environment.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../ui/vaelik_mark.dart';
import '../ui/vigia.dart';
import '../ui/vigia_icon.dart';
import '../ui/vigia_host.dart';
import '../window/chrome.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart';
import '../window/sidebar_state.dart';
import '../window/vigia_nav_scroll.dart';
import 'host_actions.dart';
import 'library_entries.dart';
import 'status.dart';

/// The sidebar folded to a column of icons. Fixed at the top, the search
/// and the Hosts page; in the middle, the favorites to launch and a counter
/// of the open tabs that lists them; fixed at the bottom, the library (a
/// menu of its pages), opening the sidebar and the settings. However many
/// tabs are open, nothing pushes the ends out of sight.
class SidebarRail extends ConsumerWidget {
  const SidebarRail({super.key, required this.onSearch});

  /// Opens the palette.
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final vigia = Vigia.of(context);
    final c = ow.colors;
    final l = context.l10n;
    final state = ref.watch(tabsProvider);
    final tabs = ref.read(tabsProvider.notifier);
    final library = ref.watch(libraryProvider);
    final current = state.current;
    bool here(PageKind kind) => current is PageTab && current.page == kind;
    Widget divider() => Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s3),
      child: SizedBox(width: 24, child: Divider(height: 1, color: c.border)),
    );
    final open = [
      for (final (i, t) in state.tabs.indexed)
        if (t is SessionTab || t is SftpTab) (i, t),
    ];
    final favorites = library.favorites;
    final sessions = state.sessions.toList();
    Widget favoriteList(ScrollController? controller) => ListView.builder(
      controller: controller,
      itemExtent: vigia ? 40 : null,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: favorites.length,
      itemBuilder: (context, i) {
        final h = favorites[i];
        return Center(
          key: ValueKey(h.id),
          child: _FavoriteButton(
            host: h,
            sessions: [
              for (final s in sessions)
                if (s.hostId == h.id) s,
            ],
          ),
        );
      },
    );
    return ColoredBox(
      color: c.window,
      child: Column(
        children: [
          const WindowButtonsSpace(),
          if (vigia)
            _RailButton(
              key: const ValueKey('rail.start'),
              tooltip: l.startTitle,
              selected: current == null,
              onPressed: tabs.showStart,
              child: const VaelikMark(size: OwSpace.s14),
            ),
          _RailButton(
            key: const ValueKey('rail.search'),
            tooltip: withKeys(l.search, AppShortcut.palette.label(l)),
            onPressed: onSearch,
            child: vigia
                ? VigiaIcon(Glyph.search, color: c.textMuted)
                : Icon(Icons.search, size: 18, color: c.textMuted),
          ),
          _RailButton(
            key: const ValueKey('rail.hosts'),
            tooltip: withKeys(l.hosts, AppShortcut.hosts.label(l)),
            selected: here(PageKind.hosts),
            onPressed: () => tabs.openPage(PageKind.hosts),
            child: vigia
                ? VigiaIcon(
                    Glyph.server,
                    color: here(PageKind.hosts) ? c.accentText : c.textMuted,
                  )
                : Icon(Icons.dns_outlined, size: 18, color: c.accentText),
          ),
          if (vigia)
            _RailButton(
              key: const ValueKey('rail.sessions'),
              tooltip: l.vigiaSessions,
              selected: here(PageKind.sessions),
              onPressed: () => tabs.openPage(PageKind.sessions),
              child: VigiaIcon(
                Glyph.panelsTopLeft,
                color: here(PageKind.sessions) ? c.accentText : c.textMuted,
              ),
            ),
          Expanded(
            // The favorites scroll when they do not fit; the counter stays
            // right under them.
            child: Column(
              children: [
                if (favorites.isNotEmpty) divider(),
                Flexible(
                  // In the order they are in, for Tab: those out of view are
                  // laid out behind the buttons, and would go in among them.
                  child: FocusTraversalGroup(
                    child: vigia
                        ? VigiaNavScroll(
                            key: const ValueKey('vigia.rail.scroll'),
                            builder: favoriteList,
                          )
                        : favoriteList(null),
                  ),
                ),
                if (open.isNotEmpty) ...[
                  divider(),
                  _OpenCounter(open: open, active: state.active),
                ],
              ],
            ),
          ),
          divider(),
          const _LibraryButton(),
          _RailButton(
            key: const ValueKey('rail.expand'),
            tooltip: withKeys(
              l.showSidebar,
              AppShortcut.toggleSidebar.label(l),
            ),
            onPressed: ref.read(sidebarProvider.notifier).toggle,
            child: vigia
                ? VigiaIcon(Glyph.panelLeftOpen, color: c.textMuted)
                : Icon(
                    Icons.view_sidebar_outlined,
                    size: 18,
                    color: c.textMuted,
                  ),
          ),
          _RailButton(
            key: const ValueKey('rail.settings'),
            tooltip: l.settings,
            selected: here(PageKind.settings),
            onPressed: () => tabs.openPage(PageKind.settings),
            child: vigia
                ? VigiaIcon(
                    Glyph.settings2,
                    color: here(PageKind.settings) ? c.accentText : c.textMuted,
                  )
                : Icon(Icons.settings_outlined, size: 18, color: c.textMuted),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// A menu beside the rail button at `context`, level with it.
Future<T?> _menuBeside<T>(BuildContext context, List<PopupMenuEntry<T>> items) {
  final box = context.findRenderObject()! as RenderBox;
  final at = box.localToGlobal(Offset(box.size.width + 6, 0));
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: items,
  );
}

/// A favorite: its tab comes to the front if it has one; otherwise it
/// connects. A dot says it is open.
class _FavoriteButton extends StatelessWidget {
  const _FavoriteButton({required this.host, required this.sessions});

  final HostView host;
  final List<TerminalController> sessions;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final h = host;
    final vigia = Vigia.of(context);
    return Consumer(
      builder: (context, ref, _) => ListenableBuilder(
        listenable: Listenable.merge(sessions),
        builder: (context, _) {
          final live = vigia
              ? sessions.where((s) => s.phase != Phase.closed)
              : sessions;
          final status = live.isEmpty ? null : hostStatus(live);
          return _RailButton(
            key: ValueKey('rail.favorite.${h.label}'),
            tooltip: [
              h.label,
              if (h.environment case final e?)
                vigia ? shownEnv(l, e).name : shownEnv(l, e).short,
              vigia ? destinationOf(h) : hostAddress(h),
              l.favoriteLower,
              if (status == Status.connected)
                l.hostsOpenNow
              else if (status != null)
                hostStatusText(l, status),
            ].join(' · '),
            onPressed: () {
              final state = ref.read(tabsProvider);
              final tabs = ref.read(tabsProvider.notifier);
              if (vigia) {
                final last = ref.read(lastDestinationProvider);
                final matching = state.sessions.where(
                  (s) => s.hostId == h.id && s.phase != Phase.closed,
                );
                final target =
                    matching.where((s) => identical(s, last)).firstOrNull ??
                    matching.firstOrNull;
                if (target == null) {
                  tabs.openHost(h);
                } else {
                  resumeDestination(ref, target);
                }
                return;
              }
              final at = state.tabs.indexWhere(
                (t) =>
                    t is SessionTab &&
                    t.panes.controllers.any((s) => s.hostId == h.id),
              );
              at >= 0 ? tabs.select(at) : tabs.openHost(h);
            },
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (vigia)
                  HostPortrait(h, size: OwSpace.s14)
                else
                  SystemBadge(
                    code: h.system?.code,
                    env: h.environment,
                    size: 24,
                  ),
                if (status != null)
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: Container(
                      padding: const EdgeInsets.all(OwSpace.s1),
                      decoration: BoxDecoration(
                        color: context.ow.colors.window,
                        shape: BoxShape.circle,
                      ),
                      child: StatusDot(status, size: 7),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// How many terminal and file tabs are open; a click lists them, each
/// with its mark, to bring one to the front.
class _OpenCounter extends ConsumerWidget {
  const _OpenCounter({required this.open, required this.active});

  final List<(int, OpenTab)> open;
  final int active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final inFront = open.any((e) => e.$1 == active);
    return Builder(
      builder: (context) => _RailButton(
        key: const ValueKey('rail.open'),
        tooltip: l.openTabsCount(open.length),
        selected: inFront,
        onPressed: () async {
          final library = ref.read(libraryProvider);
          final tabs = ref.read(tabsProvider.notifier);
          final picked = await _menuBeside<OpenTab>(context, [
            PopupMenuItem<OpenTab>(
              enabled: false,
              height: 28,
              child: SectionLabel(l.openSection, trailing: '${open.length}'),
            ),
            for (final (i, t) in open)
              PopupMenuItem<OpenTab>(
                key: ValueKey('rail.open.${tabTitle(context, t)}'),
                value: t,
                height: 36,
                child: _OpenItem(
                  tab: t,
                  library: library,
                  current: i == active,
                ),
              ),
          ]);
          if (!context.mounted || picked == null) return;
          // Tabs may have closed or moved while the menu was visible.
          final index = ref.read(tabsProvider).tabs.indexOf(picked);
          if (index >= 0) tabs.select(index);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (Vigia.of(context))
              VigiaIcon(Glyph.layers, size: OwIcon.normal, color: c.text)
            else
              Icon(Icons.layers_outlined, size: 15, color: c.text),
            Text(
              '${open.length}',
              style: monoStyle(
                context,
                size: 12,
                color: c.text,
              ).copyWith(fontWeight: FontWeight.w600, height: 1.1),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row of the open tabs' list.
class _OpenItem extends StatelessWidget {
  const _OpenItem({
    required this.tab,
    required this.library,
    required this.current,
  });

  final OpenTab tab;
  final Library library;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final env = tabHost(tab, library)?.environment;
    final t = tab;
    final shown = switch (t) {
      SessionTab(:final panes) =>
        panes.active.controller ?? panes.controllers.firstOrNull,
      SftpTab(:final controller) => controller,
      PageTab() => null,
    };
    final desktop = Vigia.of(context);
    final status = shown == null
        ? null
        : desktop
        ? desktopStatus(shown)
        : tabStatus(shown);
    return SizedBox(
      width: 260,
      child: Row(
        children: [
          if (Vigia.of(context) && tabHost(tab, library) != null)
            HostPortrait(tabHost(tab, library)!, size: OwSpace.s14)
          else
            tabBadge(tab, library, tagged: true),
          const SizedBox(width: 10),
          // The name and its mark together; how it is doing, at the end.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    tabTitle(context, tab),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: current ? FontWeight.w600 : FontWeight.w400,
                      color: c.text,
                    ),
                  ),
                ),
                if (env != null) ...[
                  const SizedBox(width: 8),
                  if (Vigia.of(context))
                    Flexible(child: EnvironmentName(env))
                  else
                    EnvChip(env),
                ],
              ],
            ),
          ),
          if (status != null) ...[
            const SizedBox(width: 8),
            Semantics(
              label: desktop
                  ? connectionStateLabel(context.l10n, shown!)
                  : hostStatusText(context.l10n, status),
              child: StatusDot(status, size: 7),
            ),
          ],
        ],
      ),
    );
  }
}

/// The library: a menu of its pages, with how many things each has.
class _LibraryButton extends ConsumerWidget {
  const _LibraryButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ow.colors;
    final l = context.l10n;
    final board = ref.watch(tunnelBoardProvider);
    final current = ref.watch(tabsProvider.select((s) => s.current));
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) => Consumer(
        builder: (context, ref, _) {
          final entries = libraryEntries(context, ref);
          final here = entries.any(
            (e) => current is PageTab && current.page == e.page,
          );
          final open = board.open;
          return Builder(
            builder: (context) => _RailButton(
              key: const ValueKey('rail.library'),
              tooltip: open > 0
                  ? '${l.library} · ${l.tunnels} · ${l.openCount(open)}'
                  : l.library,
              selected: here,
              onPressed: () async {
                final tabs = ref.read(tabsProvider.notifier);
                final page = await _menuBeside<PageKind>(context, [
                  for (final e in entries)
                    PopupMenuItem<PageKind>(
                      key: ValueKey('rail.library.${e.page.name}'),
                      value: e.page,
                      height: 36,
                      child: Row(
                        children: [
                          Icon(e.icon, size: 16, color: c.textMuted),
                          const SizedBox(width: 10),
                          Expanded(child: Text(e.label)),
                          const SizedBox(width: 16),
                          Text(
                            [
                              if (e.count > 0) '${e.count}',
                              if (e.open > 0) l.openCount(e.open),
                            ].join(' · '),
                            style: monoStyle(context, size: 12),
                          ),
                        ],
                      ),
                    ),
                ]);
                if (page != null) tabs.openPage(page);
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (Vigia.of(context))
                    VigiaIcon(
                      Glyph.layoutGrid,
                      color: here ? c.accentText : c.textMuted,
                    )
                  else
                    Icon(Icons.apps, size: 18, color: c.textMuted),
                  if (open > 0)
                    const Positioned(
                      right: -3,
                      top: -2,
                      child: StatusDot(Status.connected, size: 6),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.selected = false,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget child;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s1),
      child: Tooltip(
        message: tooltip,
        preferBelow: false,
        waitDuration: OwMotion.hintSoon,
        child: Semantics(
          button: true,
          selected: selected,
          label: tooltip,
          onTap: onPressed,
          excludeSemantics: true,
          child: FocusOutline(
            radius: ow.shape.row,
            child: Material(
              color: selected ? ow.colors.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(ow.shape.row),
              child: InkWell(
                borderRadius: BorderRadius.circular(ow.shape.row),
                onTap: onPressed,
                // Taller where the count does not fit: with large text.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    maxWidth: 40,
                    minHeight: 36,
                  ),
                  child: Center(heightFactor: 1, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
