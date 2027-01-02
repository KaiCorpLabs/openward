import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/library.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../home/recent.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../ui/double_click.dart';
import '../ui/page.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/chrome.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show withKeys;
import '../window/sidebar_state.dart';
import 'editors.dart';
import 'group_header.dart';
import 'host_actions.dart';
import 'host_row.dart';
import 'library_panel.dart';
import 'open_tabs.dart';
import 'status.dart';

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

  /// What scrolls is one place for Tab, in the order it is in. Its rows out of
  /// view are laid out behind the search and the buttons, and would go in
  /// among them.
  final _rowsOrder = ReadingOrderTraversalPolicy();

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
    const under = [HostsEntry(), LibraryPanel()];
    final Widget Function(bool short) body;
    // An address can be typed with no host saved.
    if (empty && results == null) {
      final none = _Empty(
        onNew: () => actions.editHost(),
        onImport: actions.import,
      );
      body = (short) =>
          short ? ListView(children: [none, const LibraryPanel()]) : none;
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
        OpenTabs(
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
          Expanded(
            child: FocusTraversalGroup(
              policy: _rowsOrder,
              child: RowsFocus(child: body(short)),
            ),
          ),
          if (!short) ...[if (!empty) const HostsEntry(), const LibraryPanel()],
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
      SectionHeader(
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
            trailing: agoLabel(context, r.at),
          ),
        );
      }
    }
    if (rows.isEmpty) return const [];
    final shown = _recentShown ?? !start;
    return [
      SectionHeader(
        key: const ValueKey('sidebar.recent'),
        label: l.paletteRecent,
        trailing: '${rows.length}',
        shown: shown,
        onToggle: () => setState(() => _recentShown = !shown),
      ),
      if (shown) ...rows,
    ];
  }

  /// An address connected to without saving it: a double click or Enter
  /// connects again; its menu saves it.
  Widget _addressRow(
    QuickTarget t, {
    required String key,
    required String title,
    required String subtitle,
    required Widget trailing,
    bool clearAfter = false,
  }) => AddressRow(
    // The keyboard goes with its row, and not with its place in the list.
    key: ValueKey('row.$key'),
    id: key,
    title: title,
    subtitle: subtitle,
    trailing: trailing,
    oneClick: clearAfter,
    clicks: _clicks,
    onConnect: () {
      ref.read(tabsProvider.notifier).openAddress(t);
      if (clearAfter) _clearSearch();
    },
    onSave: () => _saveAddress(t),
    actions: _actions,
  );

  /// `at`: when it was last connected, for the recent ones.
  Widget _hostRow(HostView h, List<TerminalController> sessions, {int? at}) =>
      HostRow(
        // The keyboard goes with its host, and not with its place in the
        // list: Enter would connect to the one that took it.
        key: ValueKey('row.${h.id}'),
        host: h,
        sessions: sessionsOf(h, sessions),
        at: at,
        selected: h.id == _selected,
        clicks: _clicks,
        onSelect: () => setState(() => _selected = h.id),
        actions: _actions,
      );
}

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
    final l = context.l10n;
    return Consumer(
      builder: (context, ref, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            controller.clear();
            ref.read(searchProvider.notifier).set('');
          },
        },
        child: OwFilterField(
          bar: true,
          fieldKey: const ValueKey('sidebar.search'),
          controller: controller,
          focusNode: focusNode,
          hint: l.sidebarSearchHint,
          onChanged: ref.read(searchProvider.notifier).set,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => onSubmitted(),
          // A phone's keyboard goes; a real one goes on here.
          onEditingComplete: touchFirst ? null : () {},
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
    final l = context.l10n;
    return Center(
      child: SingleChildScrollView(
        child: OwEmptyState(
          compact: true,
          icon: Icons.dns_outlined,
          title: l.noHostsTitle,
          body: l.noHostsBody,
          action: Column(
            children: [
              SizedBox(
                width: 200,
                child: FilledButton(onPressed: onNew, child: Text(l.newHost)),
              ),
              const SizedBox(height: OwSpace.s4),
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
      ),
    );
  }
}
