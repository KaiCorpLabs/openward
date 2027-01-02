// The «Hosts» page: every saved host in its groups, a search over them,
// filters by environment, favorite, tag and system, and what each one can
// do. The sidebar keeps only what is used every day.

import '../ui/environment.dart';
import '../ui/filter_pill.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/keys.dart';
import '../core/library.dart';
import '../core/platform.dart';
import '../home/recent.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../ui/list_focus.dart' show revealRow;
import '../ui/row_keys.dart';
import '../ui/search_picker.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../ui/wolf.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show withKeys;
import 'filters.dart';
import 'group_header.dart';
import 'host_actions.dart';
import 'host_row.dart';
import 'status.dart';
import '../ui/vigia_host.dart';
import 'vigia_inspector.dart';

part 'vigia_hosts.dart';

class HostsPage extends ConsumerStatefulWidget {
  const HostsPage({super.key});

  @override
  ConsumerState<HostsPage> createState() => _HostsPageState();
}

class _HostsPageState extends ConsumerState<HostsPage> {
  final _filters = HostFilters();
  final Set<String> _collapsed = {};
  bool _inspect = true;
  Set<String> _activeIds = const {};
  _HostOrder _order = _HostOrder.library;
  Map<String, int> _lastSeen = const {};

  void _change(VoidCallback change) => setState(change);

  String? _selected;

  /// Cards instead of rows; the choice lasts while the app runs.
  static bool _cards = false;

  /// Each host's card, by the host's id: with another width it goes to
  /// another line, and takes the focus along.
  final _cardKeys = <String, GlobalKey>{};

  /// What takes the keyboard in each host's row or card and in each group's
  /// title, by their ids: the search sends it there.
  final _nodes = <String, FocusNode>{};
  final _firstDetail = FocusNode(debugLabel: 'HostInspector.first');
  final _panel = FocusNode(
    debugLabel: 'HostInspector',
    canRequestFocus: false,
    skipTraversal: true,
  );

  FocusNode _node(String id) =>
      _nodes[id] ??= FocusNode(debugLabel: 'HostsPage');

  @override
  void dispose() {
    _filters.dispose();
    _firstDetail.dispose();
    _panel.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  List<HostSection> _sections(Library library) => _filters.sections(
    library,
    folded: _collapsed,
    compare: _order == _HostOrder.library ? null : _compareHosts,
  );

  void _select(String id) {
    if (mounted && id != _selected) setState(() => _selected = id);
  }

  /// Enter in the search: the host called what was typed, or else the first
  /// one in sight.
  void _connectFound() {
    final host = _filters.found(
      ref.read(libraryProvider),
      compare: _order == _HostOrder.library ? null : _compareHosts,
    );
    if (host != null) HostActions(context, ref).connect(host);
  }

  /// Down in the search: to the first host, or to the first group when it
  /// has none near.
  void _toList() {
    bool there(FocusNode? node) => node?.context?.mounted ?? false;
    // A list that was scrolled down has to build its start again.
    if (_nodes.values.where(there).firstOrNull case final any?) {
      final list = Scrollable.of(any.context!).position;
      if (list.pixels > list.minScrollExtent) list.jumpTo(list.minScrollExtent);
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        final sections = _sections(ref.read(libraryProvider));
        final host = sections.expand((s) => s.hosts).firstOrNull;
        final group = sections.map((s) => s.group).nonNulls.firstOrNull;
        final node = [
          _nodes[host?.id],
          _nodes[group?.id],
        ].where(there).firstOrNull;
        if (node == null) return;
        node.requestFocus();
        revealRow(node.context!);
      })
      ..ensureVisualUpdate();
  }

  KeyEventResult _onSearchKey(FocusNode _, KeyEvent event) {
    // An input method picks its words with these keys. Android's marks every
    // word being written, and gets the keys of a keyboard first.
    if (_filters.query.value.composing.isValid &&
        defaultTargetPlatform != TargetPlatform.android) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (const SingleActivator(LogicalKeyboardKey.escape).accepts(event, keys)) {
      setState(_filters.query.clear);
      return KeyEventResult.handled;
    }
    if (const SingleActivator(LogicalKeyboardKey.arrowDown)
        .accepts(event, keys)) {
      _toList();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final library = ref.watch(libraryProvider);
    // Watched too: it is built again with what is left.
    ref.listen(libraryProvider, (_, now) => _filters.prune(now));
    // Of all the hosts, not of those found: the columns stay while typing.
    final hasEnvironment = library.hosts.any((h) => h.environment != null);
    final hasSystem = library.hosts.any((h) => systemKnown(h.system?.code));
    // Which sessions there are, not every change of focus or panes.
    ref.watch(tabsProvider.select((s) => Object.hashAll(s.sessions)));
    final sessions = ref.read(tabsProvider).sessions.toList();
    final recent = ref.watch(recentProvider).connections;
    final actions = HostActions(context, ref);
    // When each host was last connected: the newest entry comes first.
    final last = <String, int>{};
    for (final r in recent) {
      if (r.hostId case final id?) last.putIfAbsent(id, () => r.at);
    }
    if (Vigia.of(context)) {
      return ListenableBuilder(
        listenable: Listenable.merge(sessions),
        builder: (context, _) {
          // A retained transcript does not mean this host is still open.
          // Filter, row indicator and inspector use the same live set.
          final live = sessions.where((c) => c.phase != Phase.closed).toList();
          _activeIds = {for (final c in live) ?c.hostId};
          _filters.activeIds = _activeIds;
          _lastSeen = last;
          return _desktopHosts(context, library, live, actions);
        },
      );
    }
    final sections = _filters.sections(library, folded: _collapsed);
    final empty = library.hosts.isEmpty && library.groups.isEmpty;
    final top = [
      _header(context, library, actions),
      const SizedBox(height: 14),
      if (!empty) ...[
        _search(context),
        const SizedBox(height: 12),
        FilterBar(
          library: library,
          filters: _filters,
          update: setState,
          onMoreTags: _pickTags,
        ),
        const SizedBox(height: 12),
      ],
    ];
    // A phone on its side has no height for them and the hosts: they
    // scroll away with the list.
    final short = shortLayout(context);
    return ColoredBox(
      color: c.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s14,
          OwSpace.s11,
          OwSpace.s14,
          OwSpace.s6,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!short) ...top,
            // The same one with no host left: the keyboard stays in it.
            Expanded(
              key: const ValueKey('hosts.list'),
              child: RowsFocus(
                child: empty
                    ? short
                          ? ListView(
                              children: [...top, _empty(context, actions)],
                            )
                          : Center(
                              child: SingleChildScrollView(
                                child: _empty(context, actions),
                              ),
                            )
                    // On its side always the list, with the search in it:
                    // another one would drop what is being typed.
                    : sections.isEmpty && !short
                    ? _nothing(context)
                    : LayoutBuilder(
                        builder: (context, box) => _list(
                          context,
                          sections,
                          HostColumns(
                            box.maxWidth,
                            hasEnvironment: hasEnvironment,
                            hasSystem: hasSystem,
                          ),
                          sessions,
                          last,
                          actions,
                          showLoose: sections.any((s) => s.group != null),
                          top: short ? top : const [],
                        ),
                      ),
              ),
            ),
            // Its keys and its drag are the desktop's.
            if (!empty && !touchFirst) ...[
              Divider(height: 1, color: c.border),
              const SizedBox(height: 10),
              _hints(context),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Library library, HostActions actions) {
    final l = context.l10n;
    final ow = context.ow;
    final title = Theme.of(context).textTheme.titleLarge;
    final countStyle = monoStyle(
      context,
      size: 13,
      color: ow.colors.textSubtle,
    );
    final count = '${library.hosts.length}';
    return LayoutBuilder(
      builder: (context, box) {
        // How wide a button with its icon and its text is, and one with its
        // icon alone.
        double labelled(String text, {double padding = 14}) =>
            2 * padding +
            16 +
            8 +
            2 +
            textWidth(
              context,
              text,
              TextStyle(
                fontFamily: ow.fonts.ui,
                fontSize: OwText.body,
                fontWeight: FontWeight.w600,
              ),
            );
        final icon = switch (Theme.of(context).materialTapTargetSize) {
          MaterialTapTargetSize.padded => kMinInteractiveDimension,
          MaterialTapTargetSize.shrinkWrap => OwSize.control(36),
        };
        final here = Device.localTerminal;
        final fixed =
            textWidth(context, l.hosts, title ?? const TextStyle()) +
            10 +
            textWidth(context, count, countStyle) +
            8.0 * (here ? 4 : 3) +
            (here ? icon : 0) +
            2 * icon;
        final main = labelled(l.newHost, padding: 16);
        // As the room goes, the texts go: the lesser buttons' first, then
        // the local terminal's, and the main one's the last.
        final showMain = fixed + main <= box.maxWidth;
        final withLocal = fixed + main - icon + labelled(l.localTerminal);
        final showLocal = here && withLocal <= box.maxWidth;
        final lesserTexts = labelled(l.importEllipsis) + labelled(l.newGroup);
        final showLesser =
            (here ? withLocal : fixed + main) - 2 * icon + lesserTexts <=
            box.maxWidth;
        Widget button(
          String key,
          IconData icon,
          String text,
          VoidCallback f, {
          required bool label,
          String? hint,
        }) {
          if (!label) {
            return IconButton(
              key: ValueKey(key),
              tooltip: hint ?? text,
              onPressed: f,
              icon: Icon(icon, size: 18),
            );
          }
          final button = OutlinedButton.icon(
            key: ValueKey(key),
            onPressed: f,
            icon: Icon(icon, size: 16),
            label: Text(text),
          );
          if (hint == null) return button;
          return Tooltip(message: hint, child: button);
        }

        final name = [
          Semantics(header: true, child: Text(l.hosts, style: title)),
          const SizedBox(width: 10),
          Text(count, style: countStyle),
        ];
        final buttons = [
          if (here) ...[
            button(
              'hosts.local',
              Icons.terminal,
              l.localTerminal,
              ref.read(tabsProvider.notifier).openLocal,
              label: showLocal,
              hint: withKeys(l.openLocal, AppShortcut.openLocal.label(l)),
            ),
            const SizedBox(width: 8),
          ],
          button(
            'hosts.import',
            Icons.file_download_outlined,
            l.importEllipsis,
            actions.import,
            label: showLesser,
          ),
          const SizedBox(width: 8),
          button(
            'hosts.newGroup',
            Icons.create_new_folder_outlined,
            l.newGroup,
            () => actions.editGroup(),
            label: showLesser,
          ),
          const SizedBox(width: 8),
          if (!showMain)
            IconButton.filled(
              key: const ValueKey('hosts.new'),
              tooltip: l.newHost,
              onPressed: () => actions.editHost(),
              icon: const Icon(Icons.add, size: 18),
            )
          else
            FilledButton.icon(
              key: const ValueKey('hosts.new'),
              onPressed: () => actions.editHost(),
              icon: const Icon(Icons.add, size: 16),
              label: Text(l.newHost),
            ),
        ];
        // The smallest window with large text: not even the icons fit
        // beside the name.
        if (fixed + icon > box.maxWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: name),
              const SizedBox(height: OwSpace.s3),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: buttons),
            ],
          );
        }
        return Row(children: [...name, const Spacer(), ...buttons]);
      },
    );
  }

  Widget _search(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    return Row(
      children: [
        Expanded(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            includeSemantics: false,
            onKeyEvent: _onSearchKey,
            child: TextField(
              key: const ValueKey('hosts.search'),
              controller: _filters.query,
              // A finger comes to tap a host; the keyboard would cover them.
              autofocus: !touchFirst,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _connectFound(),
              // A phone's keyboard goes; a real one goes on here.
              onEditingComplete: touchFirst ? null : () {},
              style: const TextStyle(fontSize: OwText.body),
              decoration: InputDecoration(
                isDense: OwSize.dense,
                hintText: l.hostsSearchHint,
                prefixIcon: Icon(Icons.search, size: 16, color: c.textSubtle),
                prefixIconConstraints: const BoxConstraints(minWidth: 36),
                contentPadding: const EdgeInsets.symmetric(
                  vertical: OwSpace.s5,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: ButtonStyle(visualDensity: OwSize.density),
          segments: [
            ButtonSegment(
              value: false,
              tooltip: l.hostsViewList,
              icon: Icon(
                Icons.view_list_outlined,
                key: const ValueKey('hosts.view.list'),
                size: 16,
                semanticLabel: l.hostsViewList,
              ),
            ),
            ButtonSegment(
              value: true,
              tooltip: l.hostsViewCards,
              icon: Icon(
                Icons.grid_view,
                key: const ValueKey('hosts.view.cards'),
                size: 16,
                semanticLabel: l.hostsViewCards,
              ),
            ),
          ],
          selected: {_cards},
          onSelectionChanged: (s) => setState(() => _cards = s.first),
        ),
      ],
    );
  }

  /// Any of the tags, when there are too many to have them all in sight.
  Future<void> _pickTags(List<MapEntry<String, int>> tags) async {
    final l = context.l10n;
    final picked = await pickSeveral<String>(
      context,
      title: l.hostsPickTags,
      hint: l.hostsFindTag,
      nothing: l.hostsNoTagMatches,
      items: [
        for (final t in tags)
          PickerItem(value: t.key, title: t.key, trailing: '${t.value}'),
      ],
      chosen: {..._filters.tags},
    );
    if (picked == null || !mounted) return;
    setState(() {
      _filters.tags
        ..clear()
        ..addAll(picked);
      // The hosts may have changed meanwhile.
      _filters.prune(ref.read(libraryProvider));
    });
  }

  Widget _list(
    BuildContext context,
    List<HostSection> sections,
    HostColumns cols,
    List<TerminalController> sessions,
    Map<String, int> last,
    HostActions actions, {
    required bool showLoose,
    required List<Widget> top,
    String? inspectedId,
    bool docked = false,
  }) {
    final l = context.l10n;
    Widget item(HostView h, {bool card = false, int depth = 0}) => HostItem(
      host: h,
      card: card,
      depth: depth,
      cols: cols,
      sessions: sessionsOf(h, sessions),
      last: last[h.id],
      selected: h.id == (inspectedId ?? _selected),
      docked: docked,
      node: _node(h.id),
      onSelect: () => _select(h.id),
      actions: actions,
    );
    // A host dropped on a group goes into it; on «No group», out of any.
    Widget head(HostSection s) => GroupDrop(
      groupId: s.group?.id,
      onDrop: (h) => actions.moveToGroup(h, s.group?.id),
      child: GroupHeader(
        key: ValueKey('hosts.group.${s.group?.name ?? ''}'),
        title: s.group?.name ?? l.hostsNoGroup,
        env: s.group?.environment,
        count: s.count,
        depth: s.depth,
        open: s.open,
        node: s.group == null ? null : _node(s.group!.id),
        onToggle: s.group == null || _filters.active
            ? null
            : () => setState(() {
                final id = s.group!.id;
                _collapsed.contains(id)
                    ? _collapsed.remove(id)
                    : _collapsed.add(id);
              }),
        onEdit: s.group == null
            ? null
            : () => actions.editGroup(id: s.group!.id),
        onMenu: s.group == null
            ? null
            : (at) => actions.menu(at, actions.groupMenu(s.group!)),
      ),
    );
    final metrics = Vigia.of(context) ? HostTileMetrics(context) : null;
    // A line of cards uses the same height regardless of its host labels.
    Iterable<(double, Widget Function())> lines(HostSection s) sync* {
      final inset = metrics != null
          ? math.min(cols.width * .18, s.depth * 16.0)
          : s.depth * 16.0;
      final width = math.max(0.0, cols.width - inset);
      final minWidth = metrics != null
          ? MediaQuery.textScalerOf(context).scale(250)
          : 250;
      final n = ((width + 10) / minWidth).floor().clamp(1, 6);
      final w = (width - 10 * (n - 1)) / n;
      final height = metrics?.card(w) ?? 0;
      for (var i = 0; i < s.hosts.length; i += n) {
        final pad = EdgeInsets.fromLTRB(
          inset,
          i == 0 ? OwSpace.s2 : 0,
          0,
          i + n < s.hosts.length ? OwSpace.s5 : OwSpace.s4,
        );
        yield (
          height + pad.vertical,
          () => Padding(
            padding: pad,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                for (final h in s.hosts.skip(i).take(n))
                  SizedBox(
                    key: _cardKeys[h.id] ??= GlobalKey(),
                    width: w,
                    child: item(h, card: true),
                  ),
              ],
            ),
          ),
        );
      }
    }

    // Only the controls at the top can take arbitrary height on desktop.
    // The classic list continues to measure each row as it is laid out.
    final prefix = [
      ...top,
      if (sections.isEmpty)
        _nothing(context)
      else if (!_cards && top.isEmpty && metrics == null)
        ColumnTitles(cols: cols),
    ];
    final items = <(double, Widget Function())>[
      for (final s in sections) ...[
        if (s.group != null || showLoose) (metrics?.group ?? 0, () => head(s)),
        if (_cards)
          ...lines(s)
        else
          for (final h in s.hosts)
            (
              metrics?.row(cols.width, environment: h.environment != null) ?? 0,
              () => item(h, depth: s.depth),
            ),
      ],
    ];
    if (metrics != null) {
      return CustomScrollView(
        slivers: [
          if (prefix.isNotEmpty) SliverList.list(children: prefix),
          if (items.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(bottom: OwSpace.s6),
              sliver: SliverVariedExtentList.builder(
                itemCount: items.length,
                itemExtentBuilder: (i, _) =>
                    i < items.length ? items[i].$1 : null,
                itemBuilder: (_, i) => items[i].$2(),
              ),
            ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: OwSpace.s6),
      itemCount: prefix.length + items.length,
      itemBuilder: (_, i) =>
          i < prefix.length ? prefix[i] : items[i - prefix.length].$2(),
    );
  }

  Widget _nothing(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(l.noResults, style: TextStyle(color: c.textMuted)),
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('hosts.clear'),
          onPressed: () => setState(_filters.clear),
          child: Text(l.hostsClearFilters),
        ),
      ],
    );
  }

  Widget _empty(BuildContext context, HostActions actions) {
    final l = context.l10n;
    final c = context.ow.colors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Wolf(WolfPose.calm),
            const SizedBox(height: 16),
            Text(
              l.noHostsTitle,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              l.noHostsBody,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textMuted, height: 1.45),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton(
                  onPressed: () => actions.editHost(),
                  child: Text(l.newHost),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: actions.import,
                  child: Text(l.importEllipsis),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _hints(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final style = TextStyle(fontSize: OwText.small, color: c.textMuted);
    Widget hint(String keys, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyCap(keys),
        const SizedBox(width: 6),
        Text(text, style: style),
      ],
    );
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        hint('↩', l.hostsHintConnect),
        hint(isApple ? '⌥↩' : 'Alt+↩', 'SFTP'),
        hint('E', l.hostsHintEdit),
        hint('F', l.hostsHintFavorite),
        Text(l.hostsHintDrag, style: style),
      ],
    );
  }
}
