import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../home/recent.dart';
import '../l10n/l10n.dart';
import '../palette/command_palette.dart' show agoText;
import '../src/rust/api/vault.dart';
import '../tabs/close_guard.dart' as guard;
import '../tabs/tab_strip.dart' show pageIcon, tabTitle;
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../identities/identities.dart';
import '../keys/keys.dart';
import '../known_hosts/known_hosts_page.dart' show knownHostCountProvider;
import '../logs/logs.dart' show logsProvider;
import '../src/rust/api/logs.dart' show LogEnd;
import '../snippets/snippets.dart';
import '../tunnels/tunnels.dart';
import '../ui/double_click.dart';
import '../ui/environment.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/chrome.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show withKeys;
import '../window/sidebar_state.dart';
import '../workspaces/workspaces.dart';
import 'editors.dart';
import 'host_actions.dart';
import '../tabs/drag.dart';

/// What is used every day: the open tabs, the favorites and the recent
/// connections, with a search over every host (Enter connects, to an
/// address too). Every host is on the Hosts page, one click below; the
/// library is a row of icons under it.
class Sidebar extends ConsumerStatefulWidget {
  const Sidebar({
    super.key,
    required this.searchFocus,
    this.overWindow = false,
    this.inDrawer = false,
  });

  /// The search over the hosts.
  final FocusNode searchFocus;

  /// Shown over the window (the sidebar is hidden or a rail): no room for
  /// the window buttons, and a button to keep it open instead of folding.
  final bool overWindow;

  /// In the phone's drawer: no window buttons, and nothing to fold.
  final bool inDrawer;

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  // From what is still searched: the sidebar comes back (folded and
  // opened, a rail) with the filter it left on.
  late final _search = TextEditingController(text: ref.read(searchProvider));
  String? _selected;
  final _clicks = DoubleClicks();

  /// Each section opened or folded by hand; until then the open tabs show,
  /// and the favorites and recent ones fold while the start page shows
  /// them in the middle.
  bool? _openShown;
  bool? _favoritesShown;
  bool? _recentShown;

  @override
  void dispose() {
    _search.dispose();
    _clicks.dispose();
    super.dispose();
  }

  HostActions get _actions => HostActions(context, ref);

  /// What was typed, as an address, when Enter goes to it: no host matches,
  /// or it can only be an address, and that of none of them.
  QuickTarget? _typed(List<HostView> found) {
    final text = _search.text;
    final target = QuickTarget.parse(text);
    if (found.isEmpty) return target;
    final matcher = HostMatcher(text, ref.read(libraryProvider));
    return typedFirst(target, found, matcher) ? target : null;
  }

  void _clearSearch() {
    _search.clear();
    ref.read(searchProvider.notifier).set('');
  }

  /// Enter in the search: the address typed or the first host found, the
  /// one that is at the top.
  void _submit() {
    // Of what the field says now: it may not have been drawn yet.
    final results = ref.read(searchResultsProvider);
    if (results == null) return;
    final target = _typed(results);
    if (target == null) {
      if (results.firstOrNull case final first?) _actions.connect(first);
      return;
    }
    ref.read(tabsProvider.notifier).openAddress(target);
    _clearSearch();
  }

  /// The editor reads the hosts again by itself: by then the sidebar may be
  /// gone, if it was over the window.
  void _saveAddress(QuickTarget t) =>
      unawaited(showHostEditor(context, ref, draft: draftFromTarget(t)));

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final results = ref.watch(searchResultsProvider);
    // Which sessions there are, not every change of focus or panes.
    ref.watch(tabsProvider.select((s) => Object.hashAll(s.sessions)));
    final sessions = ref.read(tabsProvider).sessions.toList();
    final start = ref.watch(tabsProvider.select((s) => s.current == null));
    final ow = context.ow;
    final l = context.l10n;
    final actions = _actions;
    final empty = library.hosts.isEmpty && library.groups.isEmpty;
    // With this little height, what is always in sight (some 560 for
    // fingers, 430 for a mouse) would leave hardly any to the list: the
    // hosts and the library scroll with the rest. A phone on its side or a
    // very small one, a tablet with its keyboard up, a low window.
    final onItsSide = widget.inDrawer && shortLayout(context);
    final least = heightForText(context, touchFirst ? 700 : 580);
    const under = [_HostsEntry(), _Library()];
    final Widget Function(bool short) body;
    // An address can be typed with no host saved.
    if (empty && results == null) {
      final none = _Empty(
        onNew: () => actions.editHost(),
        onImport: actions.import,
      );
      body = (short) =>
          short ? ListView(children: [none, const _Library()]) : none;
    } else if (results != null) {
      final target = _typed(results);
      final top = target != null
          ? _addressRow(
              target,
              key: 'sidebar.connectTyped',
              title: l.connectToAddress(target.label),
              subtitle: l.notSaved,
              trailing: const KeyCap('↩'),
              clearAfter: true,
            )
          : results.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(OwSpace.s6),
              child: Text(
                QuickTarget.problemOf(_search.text) == TargetProblem.password
                    ? l.addressWithPassword
                    : l.noResults,
                textAlign: TextAlign.center,
                style: TextStyle(color: ow.colors.textSubtle),
              ),
            )
          : null;
      final over = [?top];
      // A search can find hundreds: rows are made as they show.
      body = (short) => ListView.builder(
        padding: EdgeInsets.fromLTRB(
          OwSpace.s4,
          results.isEmpty ? OwSpace.s4 : 0,
          OwSpace.s4,
          OwSpace.s4,
        ),
        itemCount: over.length + results.length + (short ? under.length : 0),
        itemBuilder: (context, i) {
          if (i < over.length) return over[i];
          final host = i - over.length;
          return host < results.length
              ? _hostRow(results[host], sessions)
              : under[host - results.length];
        },
      );
    } else {
      final rows = [
        _OpenTabs(
          shown: _openShown ?? true,
          onToggle: (shown) => setState(() => _openShown = !shown),
        ),
        ..._favorites(library, sessions, start),
        ..._recent(library, sessions, start),
      ];
      body = (short) => ListView(
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s4,
          0,
          OwSpace.s4,
          OwSpace.s4,
        ),
        children: [...rows, if (short) ...under],
      );
    }
    return LayoutBuilder(
      builder: (context, box) =>
          _around(body, onItsSide || box.maxHeight < least, empty),
    );
  }

  /// What is always in sight around `body`: the search over it, and under it
  /// the hosts, the library (unless they are `short` of height, and in it)
  /// and the buttons.
  Widget _around(Widget Function(bool short) body, bool short, bool empty) {
    final ow = context.ow;
    final l = context.l10n;
    final actions = _actions;
    return ColoredBox(
      color: ow.colors.window,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.overWindow && !widget.inDrawer)
            const WindowButtonsSpace(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              OwSpace.s6,
              OwSpace.s2,
              OwSpace.s6,
              OwSpace.s4,
            ),
            child: _SearchField(
              controller: _search,
              focusNode: widget.searchFocus,
              onSubmitted: _submit,
            ),
          ),
          Expanded(child: RowsFocus(child: body(short))),
          if (!short) ...[if (!empty) const _HostsEntry(), const _Library()],
          Container(
            padding: const EdgeInsets.all(OwSpace.s6),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: ow.colors.border)),
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final icons = [
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: l.moreActions,
                      icon: const Icon(Icons.more_horiz, size: 18),
                      onPressed: () {
                        final box = context.findRenderObject()! as RenderBox;
                        final at = box.localToGlobal(
                          Offset(0, box.size.height + 4),
                        );
                        unawaited(
                          actions.menu(at, [
                            actions.item(l.newGroup, () => actions.editGroup()),
                            actions.item(l.importEllipsis, actions.import),
                          ]),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: l.settings,
                    icon: const Icon(Icons.settings_outlined, size: 18),
                    onPressed: () => ref
                        .read(tabsProvider.notifier)
                        .openPage(PageKind.settings),
                  ),
                  if (!widget.inDrawer)
                    widget.overWindow
                        ? IconButton(
                            key: const ValueKey('sidebar.pin'),
                            tooltip: withKeys(
                              l.pinSidebar,
                              AppShortcut.toggleSidebar.label(l),
                            ),
                            icon: const Icon(Icons.push_pin_outlined, size: 18),
                            onPressed: ref
                                .read(sidebarProvider.notifier)
                                .toggle,
                          )
                        : IconButton(
                            key: const ValueKey('sidebar.fold'),
                            tooltip: withKeys(
                              l.foldSidebar,
                              AppShortcut.toggleSidebar.label(l),
                            ),
                            icon: const Icon(
                              Icons.view_sidebar_outlined,
                              size: 18,
                            ),
                            onPressed: ref
                                .read(sidebarProvider.notifier)
                                .toggle,
                          ),
                ];
                // When empty, the empty state has its own button; keep the
                // utility buttons balanced without an empty Expanded gap.
                if (empty) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: icons,
                  );
                }
                final labelWidth = textWidth(
                  context,
                  l.newHost,
                  TextStyle(
                    fontFamily: ow.fonts.ui,
                    fontSize: OwText.body,
                    fontWeight: FontWeight.w500,
                  ),
                );
                // Padding (16) + icon (16) + gap (8) + border (2) + margin (4).
                final buttonMinWidth = labelWidth + 46;
                final iconsWidth = icons.length * 36.0;
                final inlineFits =
                    buttonMinWidth + 6 + iconsWidth <= box.maxWidth;
                final newHostButton = OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: OwSpace.s4),
                  ),
                  onPressed: () => actions.editHost(),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(
                    l.newHost,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                );
                if (inlineFits) {
                  return Row(
                    children: [
                      Expanded(child: newHostButton),
                      const SizedBox(width: 6),
                      ...icons,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    newHostButton,
                    const SizedBox(height: OwSpace.s3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: icons,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// The favorites, in their order; with none yet, how to have them.
  List<Widget> _favorites(
    Library library,
    List<TerminalController> sessions,
    bool start,
  ) {
    final favorites = library.favorites;
    final l = context.l10n;
    final ow = context.ow;
    final shown = _favoritesShown ?? (favorites.isEmpty || !start);
    return [
      _SectionHeader(
        key: const ValueKey('sidebar.favorites'),
        label: l.favorites,
        trailing: '${favorites.length}',
        shown: shown,
        lead: Icon(Icons.star_rounded, size: 14, color: ow.colors.warn),
        onToggle: () => setState(() => _favoritesShown = !shown),
      ),
      if (shown && favorites.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s4,
            OwSpace.s1,
            OwSpace.s4,
            OwSpace.s3,
          ),
          child: Text(
            l.favoritesEmptyShort,
            style: TextStyle(
              fontSize: OwText.small,
              color: ow.colors.textSubtle,
            ),
          ),
        ),
      if (shown)
        for (final h in favorites) _hostRow(h, sessions),
    ];
  }

  /// The last places connected to that are not already at hand (open, or
  /// a favorite), newest first.
  List<Widget> _recent(
    Library library,
    List<TerminalController> sessions,
    bool start,
  ) {
    final l = context.l10n;
    final recent = ref.watch(recentProvider).connections;
    final open = {for (final s in sessions) ?s.hostId};
    final places = {for (final s in sessions) ?s.target?.label};
    final rows = <Widget>[];
    for (final r in recent) {
      if (rows.length == 5) break;
      if (r.hostId case final id?) {
        final h = library.host(id);
        if (h == null || h.favorite != null || open.contains(id)) continue;
        rows.add(_hostRow(h, sessions, at: r.at));
      } else if (r.address case final a?) {
        final t = QuickTarget.parseStored(a);
        // Once, however it was written each time.
        if (t == null || !places.add(t.label)) continue;
        rows.add(
          _addressRow(
            t,
            key: 'sidebar.recent.${t.label}',
            title: t.label,
            subtitle: l.notSaved,
            trailing: _ago(r.at),
          ),
        );
      }
    }
    if (rows.isEmpty) return const [];
    final shown = _recentShown ?? !start;
    return [
      _SectionHeader(
        key: const ValueKey('sidebar.recent'),
        label: l.paletteRecent,
        trailing: '${rows.length}',
        shown: shown,
        onToggle: () => setState(() => _recentShown = !shown),
      ),
      if (shown) ...rows,
    ];
  }

  Widget _ago(int at) => Text(
    agoText(
      context.l10n,
      DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)),
    ),
    style: TextStyle(
      fontSize: OwText.small,
      color: context.ow.colors.textMuted,
    ),
  );

  /// An address connected to without saving it: a double click or Enter
  /// connects again; its menu saves it.
  Widget _addressRow(
    QuickTarget t, {
    required String key,
    required String title,
    required String subtitle,
    required Widget trailing,
    bool clearAfter = false,
  }) {
    final ow = context.ow;
    final l = context.l10n;
    void connect() {
      ref.read(tabsProvider.notifier).openAddress(t);
      if (clearAfter) _clearSearch();
    }

    final actions = _actions;
    void menu(Offset at) => unawaited(
      actions.menu(at, [
        actions.item(l.connect, connect),
        actions.item(l.saveAsHost, () => _saveAddress(t)),
      ]),
    );
    return GestureDetector(
      // The keyboard goes with its row, and not with its place in the list.
      key: ValueKey('row.$key'),
      excludeFromSemantics: true,
      onSecondaryTapDown: (d) => menu(d.globalPosition),
      // A touch screen's right click.
      onLongPressStart: touchFirst ? (d) => menu(d.globalPosition) : null,
      child: Padding(
        padding: const EdgeInsets.only(bottom: OwSpace.s1),
        child: RowKeys(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter): connect,
            const SingleActivator(LogicalKeyboardKey.numpadEnter): connect,
          },
          onMenu: menu,
          builder: (context, node) => FocusOutline(
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(ow.shape.radius + 2),
              child: MergeSemantics(
                child: Semantics(
                  button: true,
                  // Where a click only selects and a double click connects,
                  // a screen reader's tap connects.
                  onTap: connect,
                  customSemanticsActions: {
                    CustomSemanticsAction(label: l.connect): connect,
                    CustomSemanticsAction(label: l.saveAsHost): () =>
                        _saveAddress(t),
                  },
                  child: InkWell(
                    key: ValueKey(key),
                    focusNode: node,
                    borderRadius: BorderRadius.circular(ow.shape.radius + 2),
                    onTapDown: (_) => _clicks.down(key),
                    onTapCancel: _clicks.cancel,
                    onTap: clearAfter || touchFirst
                        ? connect
                        : () {
                            if (_clicks.second(key)) connect();
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: OwSpace.s4,
                        vertical: OwSpace.s3,
                      ),
                      child: Row(
                        children: [
                          const SystemBadge(code: '?'),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: monoStyle(context, size: 12),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          trailing,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A saved host: a click picks it, a double click or Enter connects in a
  /// new tab; dragged onto a terminal it opens in a pane there. `at`: when
  /// it was last connected, for the recent ones.
  Widget _hostRow(HostView h, List<TerminalController> sessions, {int? at}) {
    final ow = context.ow;
    final l = context.l10n;
    final selected = h.id == _selected;
    final actions = _actions;
    final mine = [
      for (final c in sessions)
        if (c.hostId == h.id) c,
    ];
    void menu(Offset at) {
      setState(() => _selected = h.id);
      unawaited(actions.menu(at, actions.hostMenu(h)));
    }

    return WindowDraggable(
      // The keyboard goes with its host, and not with its place in the list:
      // Enter would connect to the one that took it.
      key: ValueKey('row.${h.id}'),
      data: HostDrag(h),
      subtitle: hostAddress(h),
      child: GestureDetector(
        excludeFromSemantics: true,
        onSecondaryTapDown: (d) => menu(d.globalPosition),
        // A touch screen's right click.
        onLongPressStart: touchFirst ? (d) => menu(d.globalPosition) : null,
        child: Padding(
          padding: const EdgeInsets.only(bottom: OwSpace.s1),
          child: Material(
            color: selected ? ow.colors.selected : Colors.transparent,
            shadowColor: Colors.black26,
            elevation: selected && !ow.colors.dark ? 1 : 0,
            borderRadius: BorderRadius.circular(ow.shape.radius + 2),
            // Enter connects, but not from the star; the row is named by its
            // status, label and address, with «connect» among its actions.
            child: RowKeys(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): () =>
                    actions.connect(h),
                const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                    actions.connect(h),
              },
              onMenu: menu,
              builder: (context, node) => FocusOutline(
                child: MergeSemantics(
                  child: Semantics(
                    button: true,
                    selected: selected,
                    customSemanticsActions: {
                      CustomSemanticsAction(label: l.connect): () =>
                          actions.connect(h),
                      if (overSsh(h))
                        CustomSemanticsAction(label: l.openSftp): () =>
                            actions.sftp(h),
                      CustomSemanticsAction(label: l.editEllipsis): () =>
                          actions.editHost(id: h.id),
                      CustomSemanticsAction(
                        label: h.favorite == null
                            ? l.addFavorite
                            : l.removeFavorite,
                      ): () =>
                          actions.toggleFavorite(h),
                    },
                    child: _hostInk(h, mine, at, node),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hostInk(
    HostView h,
    List<TerminalController> mine,
    int? at,
    FocusNode node,
  ) {
    final ow = context.ow;
    final l = context.l10n;
    final env = h.environment;
    final system = h.system;
    final actions = _actions;
    return _Hovered(
      builder: (hovered) => InkWell(
        key: ValueKey('sidebar.host.${h.label}'),
        focusNode: node,
        borderRadius: BorderRadius.circular(ow.shape.radius + 2),
        onTapDown: (_) => _clicks.down(h.id),
        onTapCancel: _clicks.cancel,
        // A tap connects on a phone, as a double click does here.
        onTap: touchFirst
            ? () {
                setState(() => _selected = h.id);
                actions.connect(h);
              }
            : () {
                setState(() => _selected = h.id);
                if (_clicks.second(h.id)) actions.connect(h);
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: OwSpace.s4,
            vertical: OwSpace.s3,
          ),
          child: Row(
            children: [
              SystemBadge(code: system?.code, env: env),
              // Read with the row: «Debian 12, Producción».
              Semantics(
                label: [
                  if (system != null)
                    system.name.isEmpty
                        ? systemName(l, system.code)
                        : system.name,
                  if (env != null) shownEnv(l, env).name,
                ].join(', '),
                child: const SizedBox(width: 10),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The name and its mark, in words as well as color.
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            h.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                        ),
                        if (env != null) ...[
                          const SizedBox(width: 6),
                          ExcludeSemantics(child: EnvChip(env)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      hostAddress(h),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(context, size: 12),
                    ),
                  ],
                ),
              ),
              // On hover, the star; otherwise how its tabs are doing, or
              // when it was last used.
              if (hovered)
                SizedBox.square(
                  dimension: OwSize.control(28),
                  child: IconButton(
                    key: ValueKey('host.favorite.${h.label}'),
                    tooltip: h.favorite == null
                        ? l.addFavorite
                        : l.removeFavorite,
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    color: h.favorite == null
                        ? ow.colors.textSubtle
                        : ow.colors.warn,
                    icon: Icon(
                      h.favorite == null
                          ? Icons.star_outline_rounded
                          : Icons.star_rounded,
                    ),
                    onPressed: () => actions.toggleFavorite(h),
                  ),
                )
              else if (mine.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s4),
                  child: HostStatusDot(mine),
                )
              else if (at != null)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s4),
                  child: _ago(at),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A section's title: it folds and opens its rows.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    super.key,
    required this.label,
    required this.shown,
    required this.onToggle,
    this.trailing,
    this.hint,
    this.lead,
    this.top = OwSpace.s6,
  });

  final String label;
  final bool shown;
  final VoidCallback onToggle;

  /// How many there are in it, or what is going on in it, and `hint` in
  /// more words.
  final String? trailing;
  final String? hint;
  final Widget? lead;

  /// The room over it, after another section's rows.
  final double top;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final title = Container(
      constraints: BoxConstraints(minHeight: OwSize.control(0)),
      padding: EdgeInsets.fromLTRB(OwSpace.s4, top, OwSpace.s4, OwSpace.s3),
      child: Row(
        children: [
          if (lead != null) ...[lead!, const SizedBox(width: 6)],
          Expanded(child: SectionLabel(label, trailing: trailing)),
          const SizedBox(width: 4),
          Icon(
            shown ? Icons.expand_more : Icons.chevron_right,
            size: 14,
            color: ow.colors.textSubtle,
          ),
        ],
      ),
    );
    return FocusOutline(
      radius: ow.shape.radius,
      child: Semantics(
        expanded: shown,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(ow.shape.radius),
          onTap: onToggle,
          // Inside, for the keyboard to stay on the title as it folds.
          child: hint == null
              ? title
              : Tooltip(
                  message: hint,
                  waitDuration: OwMotion.hint,
                  child: title,
                ),
        ),
      ),
    );
  }
}

/// The open terminal and file tabs, one row each; local shells (and tabs
/// of the same host) with the same name go in one row, «Local × 4», that
/// goes through them.
class _OpenTabs extends ConsumerWidget {
  const _OpenTabs({required this.shown, required this.onToggle});

  final bool shown;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tabsProvider);
    final tabs = state.tabs;
    final listenable = Listenable.merge([
      for (final t in tabs)
        ...switch (t) {
          SessionTab(:final panes) => [panes, ...panes.controllers],
          SftpTab(:final controller) => [controller],
          PageTab() => const <Listenable>[],
        },
    ]);
    // What a row's menu closes may come after the row is gone.
    final section = context;
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final rows = <String, List<int>>{};
        for (final (i, t) in tabs.indexed) {
          final key = switch (t) {
            SessionTab(:final panes) when !panes.isSplit =>
              switch (panes.active.controller) {
                final c? =>
                  'session:${c.hostId ?? c.target?.label ?? ''}:'
                      '${tabTitle(context, t)}',
                null => 'tab:$i',
              },
            SessionTab() || SftpTab() => 'tab:$i',
            PageTab() => null,
          };
          if (key != null) rows.putIfAbsent(key, () => []).add(i);
        }
        if (rows.isEmpty) return const SizedBox.shrink();
        final l = context.l10n;
        final count = rows.values.fold(0, (n, r) => n + r.length);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionHeader(
              key: const ValueKey('sidebar.open'),
              label: l.openSection,
              trailing: '$count',
              shown: shown,
              onToggle: () => onToggle(shown),
            ),
            if (shown)
              for (final indices in rows.values)
                _OpenRow(
                  indices: indices,
                  state: state,
                  onClose: (tabs) {
                    if (!section.mounted) return;
                    unawaited(guard.closeTabs(section, tabs));
                  },
                ),
          ],
        );
      },
    );
  }
}

class _OpenRow extends ConsumerWidget {
  const _OpenRow({
    required this.indices,
    required this.state,
    required this.onClose,
  });

  /// The tabs it stands for, in their order.
  final List<int> indices;
  final TabsState state;
  final ValueChanged<List<OpenTab>> onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final library = ref.watch(libraryProvider);
    final tabs = ref.read(tabsProvider.notifier);
    final first = state.tabs[indices.first];
    final title = tabTitle(context, first);
    final controllers = [
      for (final i in indices)
        if (state.tabs[i] case SessionTab(:final panes)) ...panes.controllers,
    ];
    final env = tabHost(first, library)?.environment;
    final lead = tabBadge(first, library);
    final selected = indices.contains(state.active);
    final status = controllers.isEmpty ? null : hostStatus(controllers);
    void open() {
      // Through the tabs of the row, one after another.
      final at = indices.indexOf(state.active);
      tabs.select(at < 0 ? indices.first : indices[(at + 1) % indices.length]);
    }

    // The tabs themselves: others may close with the menu open.
    final mine = [for (final i in indices) state.tabs[i]];
    void close() => onClose(mine);

    final closeText = indices.length == 1
        ? l.closeTab
        : l.closeTabs(indices.length);
    final actions = HostActions(context, ref);
    void menu(Offset at) =>
        unawaited(actions.menu(at, [actions.item(closeText, close)]));
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapDown: (d) => menu(d.globalPosition),
      // A touch screen's right click.
      onLongPressStart: touchFirst ? (d) => menu(d.globalPosition) : null,
      child: Padding(
        padding: const EdgeInsets.only(bottom: OwSpace.hair),
        child: RowKeys(
          onMenu: menu,
          builder: (context, node) => FocusOutline(
            child: Material(
              color: selected ? c.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(ow.shape.radius + 2),
              child: Semantics(
                button: true,
                selected: selected,
                label: [
                  title,
                  if (env != null) shownEnv(l, env).name,
                  if (indices.length > 1) l.openTabsCount(indices.length),
                  if (status != null) hostStatusText(l, status),
                ].join(', '),
                onTap: open,
                customSemanticsActions: {
                  CustomSemanticsAction(label: closeText): close,
                },
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('sidebar.open.$title'),
                  focusNode: node,
                  borderRadius: BorderRadius.circular(ow.shape.radius + 2),
                  onTap: open,
                  child: SizedBox(
                    height: OwSize.control(32),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: OwSpace.s4,
                      ),
                      child: Row(
                        children: [
                          lead,
                          const SizedBox(width: 9),
                          // The name and its mark together; the count and
                          // how it is doing, at the end.
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (env != null) ...[
                                  const SizedBox(width: 8),
                                  EnvChip(env),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (indices.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(right: OwSpace.s4),
                              child: Text(
                                '× ${indices.length}',
                                style: monoStyle(context, size: 12),
                              ),
                            ),
                          if (status != null) StatusDot(status, size: 7),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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

/// Every host, on their page: how many and in how many groups.
class _HostsEntry extends ConsumerWidget {
  const _HostsEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final (hosts, groups) = ref.watch(
      libraryProvider.select((l) => (l.hosts.length, l.groups.length)),
    );
    final current = ref.watch(tabsProvider.select((s) => s.current));
    final here = current is PageTab && current.page == PageKind.hosts;
    final summary = l.hostsSummary(hosts, groups);
    final radius = BorderRadius.circular(ow.shape.radiusLarge);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s4,
        OwSpace.s3,
        OwSpace.s4,
        OwSpace.s3,
      ),
      child: Tooltip(
        message: withKeys(l.shortcutHosts, AppShortcut.hosts.label(l)),
        waitDuration: OwMotion.hint,
        child: Semantics(
          button: true,
          selected: here,
          label: '${l.hosts}, $summary',
          onTap: () => ref.read(tabsProvider.notifier).openPage(PageKind.hosts),
          excludeSemantics: true,
          child: FocusOutline(
            radius: ow.shape.radiusLarge,
            child: Material(
              color: here ? c.selected : c.raised,
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: BorderSide(color: here ? c.accent : c.border),
              ),
              child: InkWell(
                key: const ValueKey('sidebar.hosts'),
                borderRadius: radius,
                onTap: () =>
                    ref.read(tabsProvider.notifier).openPage(PageKind.hosts),
                child: Container(
                  constraints: BoxConstraints(minHeight: OwSize.control(0)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s5,
                    vertical: OwSpace.s4,
                  ),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      const label = TextStyle(fontWeight: FontWeight.w600);
                      final keys = AppShortcut.hosts.label(l);
                      final small = TextStyle(
                        fontSize: OwText.small,
                        color: c.textMuted,
                      );
                      // The shortcut gives way first when the row is tight
                      // (a narrow sidebar, large text, «Ctrl+Mayús+H»): the
                      // tooltip says it too, and the summary is only here.
                      final rest =
                          17 +
                          10 +
                          8 +
                          4 +
                          16 +
                          textWidth(context, l.hosts, label) +
                          textWidth(context, summary, small);
                      final showKeys =
                          box.maxWidth >=
                          rest + 8 + KeyCap.widthOf(context, keys);
                      return Row(
                        children: [
                          Icon(
                            Icons.dns_outlined,
                            size: 17,
                            color: c.accentText,
                          ),
                          const SizedBox(width: 10),
                          Text(l.hosts, style: label),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: small,
                            ),
                          ),
                          if (showKeys) ...[
                            const SizedBox(width: 8),
                            KeyCap(keys),
                          ],
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right,
                            size: 16,
                            color: c.textSubtle,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether the mouse is over its child.
class _Hovered extends StatefulWidget {
  const _Hovered({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_Hovered> createState() => _HoveredState();
}

class _HoveredState extends State<_Hovered> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: widget.builder(_hovered),
  );
}

/// A host's mark: how its open tabs are doing, if it has any.
class HostStatusDot extends StatelessWidget {
  const HostStatusDot(this.sessions, {super.key});

  final List<TerminalController> sessions;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(sessions),
      builder: (context, _) {
        final l = context.l10n;
        final status = hostStatus(sessions);
        return Tooltip(
          message: hostStatusText(l, status),
          child: StatusDot(status),
        );
      },
    );
  }
}

/// The best of a host's sessions. One that is open but gets no answer goes
/// before one that is still connecting: it may go on, and says more of how
/// the host is doing.
Status hostStatus(Iterable<TerminalController> sessions) {
  const best = [
    Status.connected,
    Status.warning,
    Status.connecting,
    Status.failed,
  ];
  final all = sessions.map(tabStatus).toSet();
  return best.where(all.contains).firstOrNull ?? Status.idle;
}

/// A host's mark, in words.
String hostStatusText(AppLocalizations l, Status status) => switch (status) {
  Status.connected => l.statusConnected,
  Status.warning => l.statusNotAnswering,
  Status.connecting => l.statusConnecting,
  Status.failed => l.statusFailed,
  Status.idle => l.statusIdle,
};

/// One session's mark.
Status tabStatus(TerminalController c) => switch (c.phase) {
  Phase.connecting || Phase.reconnecting => Status.connecting,
  Phase.connected ||
  Phase.running => c.stalledSince != null ? Status.warning : Status.connected,
  Phase.closed =>
    c.closed?.failure != null || c.error != null ? Status.failed : Status.idle,
};

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final l = context.l10n;
    return Consumer(
      builder: (context, ref, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            controller.clear();
            ref.read(searchProvider.notifier).set('');
          },
        },
        child: TextField(
          key: const ValueKey('sidebar.search'),
          controller: controller,
          focusNode: focusNode,
          onChanged: ref.read(searchProvider.notifier).set,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => onSubmitted(),
          // A phone's keyboard goes; a real one goes on here.
          onEditingComplete: touchFirst ? null : () {},
          style: const TextStyle(fontSize: OwText.body),
          decoration: InputDecoration(
            hintText: l.sidebarSearchHint,
            prefixIcon: const Icon(Icons.search, size: 16),
            prefixIconConstraints: const BoxConstraints(minWidth: 34),
            contentPadding: const EdgeInsets.symmetric(vertical: OwSpace.s4),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ow.shape.control),
              borderSide: BorderSide(color: ow.colors.control),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ow.shape.control),
              borderSide: BorderSide(color: ow.colors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ow.shape.control),
              borderSide: BorderSide(color: ow.colors.accent, width: 1.5),
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onNew, required this.onImport});

  final VoidCallback onNew;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final l = context.l10n;
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(OwSpace.s12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dns_outlined, size: 30, color: ow.colors.textSubtle),
            const SizedBox(height: 10),
            Text(l.noHostsTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              l.noHostsBody,
              textAlign: TextAlign.center,
              style: TextStyle(color: ow.colors.textMuted, height: 1.45),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: 200,
              child: FilledButton(onPressed: onNew, child: Text(l.newHost)),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: 200,
              child: OutlinedButton(
                onPressed: onImport,
                child: Text(l.importEllipsis),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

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

/// What is kept besides hosts, by name, in two columns: tunnels,
/// identities, keys, snippets, workspaces and trusted host keys, each with
/// how many. It folds to its title, and stays so the next time: it is under
/// the list of what is open and the favorites, and takes its room.
class _Library extends ConsumerWidget {
  const _Library();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final l = context.l10n;
    final board = ref.watch(tunnelBoardProvider);
    final folded = ref.watch(settingsProvider.select((s) => s.libraryFolded));
    return Container(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s4,
        OwSpace.s2,
        OwSpace.s4,
        OwSpace.s3,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ow.colors.border)),
      ),
      // Again as tunnels open and close.
      child: ListenableBuilder(
        listenable: board,
        builder: (context, _) {
          // An open tunnel is not to be forgotten with its row. What is
          // being recorded is in sight already, among what is open.
          final open = folded ? board.open : 0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SectionHeader(
                key: const ValueKey('sidebar.library'),
                label: l.library,
                shown: !folded,
                trailing: open > 0 ? l.openCount(open) : null,
                hint: open > 0 ? '${l.tunnels} · ${l.openCount(open)}' : null,
                top: OwSpace.s3,
                onToggle: () => ref
                    .read(settingsProvider.notifier)
                    .update((s) => s.copyWith(libraryFolded: !folded)),
              ),
              if (!folded)
                Consumer(
                  builder: (context, ref, _) =>
                      _rows(context, ref, libraryEntries(context, ref)),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Two columns, each entry with its name: six icons alone said little.
  Widget _rows(BuildContext context, WidgetRef ref, List<LibraryEntry> all) {
    final current = ref.watch(tabsProvider.select((s) => s.current));
    bool here(PageKind page) => current is PageTab && current.page == page;
    Widget button(LibraryEntry e, {required bool allowWrap}) => _LibraryButton(
      entry: e,
      selected: here(e.page),
      allowWrap: allowWrap,
      onPressed: () => ref.read(tabsProvider.notifier).openPage(e.page),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final colWidth = (box.maxWidth - 2) / 2;
        final twoColumns = all.every((e) {
          final selected = here(e.page);
          final labelStyle = TextStyle(
            fontSize: OwText.body,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          );
          final countWidth = e.count > 0
              ? 4 +
                    textWidth(
                      context,
                      '${e.count}',
                      monoStyle(context, size: 12),
                    )
              : 0.0;
          final needed =
              OwSpace.s4 * 2 +
              16 +
              8 +
              textWidth(context, e.label, labelStyle) +
              countWidth +
              2;
          return needed <= colWidth;
        });
        if (!twoColumns) {
          return Column(
            children: [for (final e in all) button(e, allowWrap: true)],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < all.length; i += 2)
              Row(
                children: [
                  Expanded(child: button(all[i], allowWrap: false)),
                  const SizedBox(width: 2),
                  Expanded(
                    child: i + 1 < all.length
                        ? button(all[i + 1], allowWrap: false)
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _LibraryButton extends StatelessWidget {
  const _LibraryButton({
    required this.entry,
    required this.selected,
    required this.allowWrap,
    required this.onPressed,
  });

  final LibraryEntry entry;
  final bool selected;
  final bool allowWrap;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final e = entry;
    final text = libraryEntryText(context, e);
    final radius = BorderRadius.circular(ow.shape.radius + 2);
    return Tooltip(
      message: text,
      waitDuration: OwMotion.hintSoon,
      child: Semantics(
        button: true,
        selected: selected,
        label: text,
        onTap: onPressed,
        excludeSemantics: true,
        child: FocusOutline(
          radius: ow.shape.radius + 2,
          child: Material(
            color: selected ? c.selected : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              key: ValueKey('library.${e.page.name}'),
              borderRadius: radius,
              onTap: onPressed,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: heightForText(context, OwSize.control(30)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s4,
                    vertical: OwSpace.s2,
                  ),
                  child: Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            e.icon,
                            size: 16,
                            color: selected
                                ? c.text
                                : e.count == 0
                                ? c.textSubtle
                                : c.textMuted,
                          ),
                          if (e.open > 0)
                            const Positioned(
                              right: -4,
                              top: -3,
                              child: StatusDot(Status.connected, size: 6),
                            ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          e.label,
                          maxLines: allowWrap ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: OwText.body,
                            color: selected ? c.text : c.textMuted,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                      if (e.count > 0) ...[
                        const SizedBox(width: 4),
                        Text('${e.count}', style: monoStyle(context, size: 12)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
