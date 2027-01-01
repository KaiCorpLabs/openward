// The «Hosts» page: every saved host in its groups, a search over them,
// filters by environment, favorite, tag and system, and what each one can
// do. The sidebar keeps only what is used every day.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/match.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../home/recent.dart';
import '../l10n/l10n.dart';
import '../palette/command_palette.dart' show agoText;
import '../src/rust/api/vault.dart';
import '../tabs/drag.dart';
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../terminal/keys.dart';
import '../ui/double_click.dart';
import '../ui/environment.dart';
import '../ui/focus_ring.dart';
import '../ui/list_focus.dart' show revealRow;
import '../ui/row_keys.dart';
import '../ui/search_picker.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../ui/wolf.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show withKeys;
import 'host_actions.dart';
import 'sidebar.dart' show hostStatus, hostStatusText;

class HostsPage extends ConsumerStatefulWidget {
  const HostsPage({super.key});

  @override
  ConsumerState<HostsPage> createState() => _HostsPageState();
}

/// A group (or the hosts in none) and its hosts that pass the filters.
class _Section {
  const _Section(this.group, this.depth, this.count, this.open, this.hosts);

  /// Null for the hosts in no group.
  final GroupView? group;
  final int depth;

  /// Hosts in it and under it that pass the filters.
  final int count;
  final bool open;
  final List<HostView> hosts;
}

/// How many tags have a filter in sight, and on a phone: the rest are in a
/// list to search, or they would leave no room for the hosts.
const _tagsShown = 12;
const _tagsShownCompact = 6;

/// Which columns the list has room for, of those that say something.
class _Columns {
  const _Columns(
    this.width, {
    required bool hasEnvironment,
    required bool hasSystem,
  }) : star = width >= 480,
       address = width >= 620,
       environment = width >= 760 && hasEnvironment,
       system = width >= 900 && hasSystem;

  final double width;

  /// The star to press. Without it (a phone), the favorites show theirs by
  /// the name, and the menu of a long press changes it.
  final bool star;
  final bool address;
  final bool environment;
  final bool system;
}

class _HostsPageState extends ConsumerState<HostsPage> {
  final _query = TextEditingController();
  final Set<String> _collapsed = {};

  /// An environment, by its name.
  String? _env;
  bool _favorites = false;
  final Set<String> _tags = {};
  final Set<String> _systems = {};
  String? _selected;

  /// Cards instead of rows; the choice lasts while the app runs.
  static bool _cards = false;

  /// Each host's card, by the host's id: with another width it goes to
  /// another line, and takes the focus along.
  final _cardKeys = <String, GlobalKey>{};

  /// What takes the keyboard in each host's row or card and in each group's
  /// title, by their ids: the search sends it there.
  final _nodes = <String, FocusNode>{};

  FocusNode _node(String id) =>
      _nodes[id] ??= FocusNode(debugLabel: 'HostsPage');

  @override
  void dispose() {
    _query.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  bool get _filtering =>
      _query.text.trim().isNotEmpty ||
      _env != null ||
      _favorites ||
      _tags.isNotEmpty ||
      _systems.isNotEmpty;

  void _clear() => setState(() {
    _query.clear();
    _env = null;
    _favorites = false;
    _tags.clear();
    _systems.clear();
  });

  /// Lets go of the filters that no host has any more: they have nothing to
  /// press, and would go on hiding hosts.
  void _prune(Library library) {
    final hosts = library.hosts;
    if (!hosts.any((h) => h.environment?.name == _env)) _env = null;
    if (!hosts.any((h) => h.favorite != null)) _favorites = false;
    final tags = {for (final h in hosts) ...h.tags};
    _tags.removeWhere((t) => !tags.contains(t));
    final systems = {for (final h in hosts) _systemKey(h)};
    _systems.removeWhere(
      (s) => !systems.contains(s) || !systems.any(systemKnown),
    );
  }

  void _select(String id) {
    if (mounted && id != _selected) setState(() => _selected = id);
  }

  /// The system's filter: unknown («?») whether connecting could not tell
  /// it or has not yet.
  static String _systemKey(HostView h) {
    final code = h.system?.code;
    return systemKnown(code) ? code! : '?';
  }

  /// What the system is called, for the column and the search.
  static String systemText(BuildContext context, HostView h) {
    final s = h.system;
    if (s == null) return '—';
    return s.name.isEmpty ? systemName(context.l10n, s.code) : s.name;
  }

  /// What the filters leave, in the order it is shown.
  List<_Section> _sections(Library library) {
    final matcher = HostMatcher(_query.text, library);
    bool keep(HostView h) {
      if (!matcher.isEmpty && !matcher.matches(h)) return false;
      if (_env != null && h.environment?.name != _env) return false;
      if (_favorites && h.favorite == null) return false;
      if (_tags.isNotEmpty && !h.tags.any(_tags.contains)) return false;
      if (_systems.isNotEmpty && !_systems.contains(_systemKey(h))) {
        return false;
      }
      return true;
    }

    final filtering = _filtering;
    final counted = <String, int>{};
    int countUnder(String id) => counted[id] ??=
        library.hostsIn(id).where(keep).length +
        library.groupsIn(id).fold(0, (n, g) => n + countUnder(g.id));
    final sections = <_Section>[];
    void walk(String? parent, int depth) {
      for (final g in library.groupsIn(parent)) {
        final n = countUnder(g.id);
        if (filtering && n == 0) continue;
        // A search or a filter opens every group it finds something in.
        final open = filtering || !_collapsed.contains(g.id);
        sections.add(
          _Section(
            g,
            depth,
            n,
            open,
            open ? library.hostsIn(g.id).where(keep).toList() : const [],
          ),
        );
        if (open) walk(g.id, depth + 1);
      }
    }

    walk(null, 0);
    final loose = library.hostsIn(null).where(keep).toList();
    if (loose.isNotEmpty) {
      sections.add(_Section(null, 0, loose.length, true, loose));
    }
    return sections;
  }

  /// Enter in the search: the host called what was typed, or else the first
  /// one in sight.
  void _connectFound() {
    final library = ref.read(libraryProvider);
    final matcher = HostMatcher(_query.text, library);
    if (matcher.isEmpty) return;
    final found = [for (final s in _sections(library)) ...s.hosts];
    final host = found.where(matcher.isExact).firstOrNull ?? found.firstOrNull;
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
    if (_query.value.composing.isValid &&
        defaultTargetPlatform != TargetPlatform.android) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (const SingleActivator(LogicalKeyboardKey.escape).accepts(event, keys)) {
      setState(_query.clear);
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
    ref.listen(libraryProvider, (_, now) => _prune(now));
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
    final sections = _sections(library);
    final empty = library.hosts.isEmpty && library.groups.isEmpty;
    final top = [
      _header(context, library, actions),
      const SizedBox(height: 14),
      if (!empty) ...[
        _search(context),
        const SizedBox(height: 12),
        _filters(context, library),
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
                          _Columns(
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
          return Tooltip(
            message: hint,
            waitDuration: OwMotion.hint,
            child: button,
          );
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
              controller: _query,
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

  /// All, each environment, the favorites; then the tags and the systems.
  Widget _filters(BuildContext context, Library library) {
    final l = context.l10n;
    final c = context.ow.colors;
    final hosts = library.hosts;
    final envs = <String, (EnvironmentView, int)>{};
    final tags = <String, int>{};
    final systems = <String, int>{};
    for (final h in hosts) {
      if (h.environment case final e?) {
        envs[e.name] = (e, (envs[e.name]?.$2 ?? 0) + 1);
      }
      for (final t in h.tags) {
        tags[t] = (tags[t] ?? 0) + 1;
      }
      final system = _systemKey(h);
      systems[system] = (systems[system] ?? 0) + 1;
    }
    int byCount(MapEntry<String, int> a, MapEntry<String, int> b) {
      final n = b.value - a.value;
      return n != 0 ? n : a.key.compareTo(b.key);
    }

    final sorted = tags.entries.toList()..sort(byCount);
    final most = compactLayout(context) ? _tagsShownCompact : _tagsShown;
    // One that is on is always in sight.
    final shown = [
      ...sorted.take(most),
      ...sorted.skip(most).where((t) => _tags.contains(t.key)),
    ];
    final more = sorted.length - shown.length;
    final favorites = hosts.where((h) => h.favorite != null).length;
    Widget gap() => Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: OwSpace.s2),
      color: c.border,
    );
    return Semantics(
      label: l.hostsFilters,
      container: true,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilterPill(
            key: const ValueKey('hosts.filter.all'),
            text: l.hostsAll,
            count: hosts.length,
            on: !_filtering,
            onTap: _clear,
          ),
          for (final (e, n)
              in (envs.values.toList()..sort((a, b) => b.$2 - a.$2)))
            FilterPill(
              key: ValueKey('hosts.filter.env.${e.name}'),
              text: e.name,
              count: n,
              env: e,
              on: _env == e.name,
              onTap: () =>
                  setState(() => _env = _env == e.name ? null : e.name),
            ),
          if (favorites > 0)
            FilterPill(
              key: const ValueKey('hosts.filter.favorites'),
              text: l.favorites,
              count: favorites,
              star: true,
              on: _favorites,
              onTap: () => setState(() => _favorites = !_favorites),
            ),
          if (tags.isNotEmpty) gap(),
          for (final t in shown)
            FilterPill(
              key: ValueKey('hosts.filter.tag.${t.key}'),
              text: t.key,
              count: t.value,
              on: _tags.contains(t.key),
              onTap: () => setState(
                () => _tags.contains(t.key)
                    ? _tags.remove(t.key)
                    : _tags.add(t.key),
              ),
            ),
          if (more > 0)
            FilterPill(
              key: const ValueKey('hosts.filter.tags.more'),
              text: l.hostsMoreTags(more),
              semanticLabel: '${l.hostsPickTags}, ${l.hostsMoreTags(more)}',
              count: null,
              on: false,
              onTap: () => _pickTags(sorted),
            ),
          // Only with some system known: «unknown» alone is all of them.
          if (systems.keys.any(systemKnown)) ...[
            gap(),
            for (final code in [
              for (final s in systemCodes)
                if (systems.containsKey(s)) s,
            ])
              FilterPill(
                key: ValueKey('hosts.filter.system.$code'),
                text: systemName(l, code),
                system: code,
                count: systems[code]!,
                on: _systems.contains(code),
                onTap: () => setState(
                  () => _systems.contains(code)
                      ? _systems.remove(code)
                      : _systems.add(code),
                ),
              ),
          ],
        ],
      ),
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
      chosen: {..._tags},
    );
    if (picked == null || !mounted) return;
    setState(() {
      _tags
        ..clear()
        ..addAll(picked);
      // The hosts may have changed meanwhile.
      _prune(ref.read(libraryProvider));
    });
  }

  Widget _list(
    BuildContext context,
    List<_Section> sections,
    _Columns cols,
    List<TerminalController> sessions,
    Map<String, int> last,
    HostActions actions, {
    required bool showLoose,
    required List<Widget> top,
  }) {
    final l = context.l10n;
    List<TerminalController> mine(HostView h) => [
      for (final s in sessions)
        if (s.hostId == h.id) s,
    ];
    Widget item(HostView h, {bool card = false, int depth = 0}) => _HostItem(
      host: h,
      card: card,
      depth: depth,
      cols: cols,
      sessions: mine(h),
      last: last[h.id],
      selected: h.id == _selected,
      node: _node(h.id),
      onSelect: () => _select(h.id),
      actions: actions,
    );
    // A host dropped on a group goes into it; on «No group», out of any.
    Widget head(_Section s) => _GroupDrop(
      groupId: s.group?.id,
      onDrop: (h) => actions.moveToGroup(h, s.group?.id),
      child: _GroupHeader(
        key: ValueKey('hosts.group.${s.group?.name ?? ''}'),
        title: s.group?.name ?? l.hostsNoGroup,
        env: s.group?.environment,
        count: s.count,
        depth: s.depth,
        open: s.open,
        node: s.group == null ? null : _node(s.group!.id),
        onToggle: s.group == null || _filtering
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
    // A section's cards by lines, each about 250 wide.
    Iterable<Widget Function()> lines(_Section s) sync* {
      final width = math.max(0.0, cols.width - s.depth * 16);
      final n = ((width + 10) / 250).floor().clamp(1, 6);
      final w = (width - 10 * (n - 1)) / n;
      for (var i = 0; i < s.hosts.length; i += n) {
        yield () => Padding(
          padding: EdgeInsets.fromLTRB(
            s.depth * 16.0,
            i == 0 ? OwSpace.s2 : 0,
            0,
            i + n < s.hosts.length ? OwSpace.s5 : OwSpace.s4,
          ),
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
        );
      }
    }

    // Rows and lines of cards are made as they scroll into view: a thousand
    // hosts make as many widgets as fit on the screen. With the page's top
    // among them there is no height for the titles.
    final items = <Widget Function()>[
      for (final w in top) () => w,
      if (sections.isEmpty)
        () => _nothing(context)
      else if (!_cards && top.isEmpty)
        () => _ColumnTitles(cols: cols),
      for (final s in sections) ...[
        if (s.group != null || showLoose) () => head(s),
        if (_cards)
          ...lines(s)
        else
          for (final h in s.hosts) () => item(h, depth: s.depth),
      ],
    ];
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: OwSpace.s6),
      itemCount: items.length,
      itemBuilder: (context, i) => items[i](),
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
          onPressed: _clear,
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

/// A filter: on or off, with how many hosts it has.
class FilterPill extends StatelessWidget {
  const FilterPill({
    super.key,
    required this.text,
    required this.count,
    required this.on,
    required this.onTap,
    this.env,
    this.star = false,
    this.system,
    this.semanticLabel,
  });

  final String text;

  /// Null for one that filters nothing by itself: it has more of them.
  final int? count;
  final bool on;
  final VoidCallback onTap;
  final EnvironmentView? env;
  final bool star;

  /// A system's code, for its logo before the name.
  final String? system;

  /// For a screen reader, when the text alone does not say what it does.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final tint = env == null ? null : envColors(c, env!.color);
    final (fg, bg, line) = on
        ? tint != null
              ? (tint.fg, tint.soft, tint.line)
              : (c.onPrimary, c.primary, c.primary)
        : (c.text, Colors.transparent, c.control);
    final style = TextStyle(fontSize: OwText.small, color: fg);
    return Semantics(
      button: true,
      selected: on,
      label: semanticLabel ?? (count == null ? text : '$text, $count'),
      onTap: onTap,
      excludeSemantics: true,
      child: FocusOutline(
        radius: 999,
        child: Material(
          color: bg,
          shape: StadiumBorder(side: BorderSide(color: line)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: OwSize.control(0)),
              padding: const EdgeInsets.symmetric(
                horizontal: OwSpace.s5,
                vertical: OwSpace.s3,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (tint != null) ...[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: tint.fg,
                        borderRadius: BorderRadius.circular(
                          context.ow.shape.radiusSmall,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (star) ...[
                    Icon(Icons.star_rounded, size: 14, color: on ? fg : c.warn),
                    const SizedBox(width: 4),
                  ],
                  if (system case final code?) ...[
                    SystemGlyph(code: code, color: fg, size: 14),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  if (count case final count?) ...[
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: monoStyle(
                        context,
                        size: 12,
                        color: fg.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The list's column titles.
class _ColumnTitles extends StatelessWidget {
  const _ColumnTitles({required this.cols});

  final _Columns cols;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: c.textSubtle,
      fontSize: OwText.small,
      letterSpacing: 0.6,
    );
    Text t(String s) => Text(s.toUpperCase(), style: style, maxLines: 1);
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s6,
          0,
          OwSpace.s6,
          OwSpace.s3,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: _cells(
          cols,
          star: const SizedBox.shrink(),
          badge: const SizedBox.shrink(),
          name: t(l.hostsColName),
          address: t(l.hostsColAddress),
          system: t(l.hostsColSystem),
          env: t(l.hostsColEnvironment),
          dot: const SizedBox.shrink(),
          trailing: Align(
            alignment: Alignment.centerRight,
            child: t(l.hostsColLast),
          ),
        ),
      ),
    );
  }
}

/// A row's cells, in the columns there is room for.
Widget _cells(
  _Columns cols, {
  required Widget star,
  required Widget badge,
  required Widget name,
  required Widget address,
  required Widget system,
  required Widget env,
  required Widget dot,
  required Widget trailing,
  double indent = 0,
}) => Row(
  children: [
    SizedBox(width: indent),
    if (cols.star) ...[
      SizedBox(width: OwSize.control(28), child: star),
      const SizedBox(width: 6),
    ],
    SizedBox(width: 32, child: badge),
    const SizedBox(width: 12),
    Expanded(flex: 12, child: name),
    if (cols.address) ...[
      const SizedBox(width: 12),
      Expanded(flex: 15, child: address),
    ],
    if (cols.system) ...[
      const SizedBox(width: 12),
      SizedBox(width: 120, child: system),
    ],
    if (cols.environment) ...[
      const SizedBox(width: 12),
      SizedBox(width: 110, child: env),
    ],
    const SizedBox(width: 12),
    SizedBox(width: 10, child: dot),
    const SizedBox(width: 12),
    // The buttons of a hover need the most; a phone has none.
    SizedBox(width: cols.star ? 196 : 84, child: trailing),
  ],
);

/// A group's title: it folds, opens its editor on a double click, and has
/// its menu on a right click.
/// Where a dragged host can be dropped to go into a group: outlined while
/// one is over it, if it is not there already.
class _GroupDrop extends StatelessWidget {
  const _GroupDrop({
    required this.groupId,
    required this.onDrop,
    required this.child,
  });

  final String? groupId;
  final void Function(HostView host) onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return DragTarget<WindowDrag>(
      onWillAcceptWithDetails: (d) =>
          d.data is HostDrag && (d.data as HostDrag).host.groupId != groupId,
      onAcceptWithDetails: (d) => onDrop((d.data as HostDrag).host),
      builder: (context, over, _) => over.isEmpty
          ? child
          : Tooltip(
              message: context.l10n.dropHereToMove,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  color: ow.colors.accentSoft.withValues(alpha: 0.35),
                  border: Border.all(color: ow.colors.accent, width: 2),
                  borderRadius: BorderRadius.circular(ow.shape.radius),
                ),
                child: child,
              ),
            ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    super.key,
    required this.title,
    required this.env,
    required this.count,
    required this.depth,
    required this.open,
    required this.node,
    required this.onToggle,
    required this.onEdit,
    required this.onMenu,
  });

  final String title;
  final EnvironmentView? env;
  final int count;
  final int depth;
  final bool open;

  /// What takes the keyboard; null where there is nothing to do with it.
  final FocusNode? node;
  final VoidCallback? onToggle;
  final VoidCallback? onEdit;
  final ValueChanged<Offset>? onMenu;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final row = Container(
      constraints: BoxConstraints(minHeight: OwSize.control(0)),
      padding: EdgeInsets.fromLTRB(
        8.0 + depth * 16,
        OwSpace.s7,
        OwSpace.s4,
        OwSpace.s3,
      ),
      child: Row(
        children: [
          Icon(
            open ? Icons.expand_more : Icons.chevron_right,
            size: 16,
            color: onToggle == null ? Colors.transparent : c.textSubtle,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, color: c.text),
            ),
          ),
          if (env case final env?) ...[
            const SizedBox(width: 8),
            Semantics(label: shownEnv(l, env).name, child: EnvChip(env)),
          ],
          const SizedBox(width: 8),
          Text('$count', style: monoStyle(context, size: 12)),
        ],
      ),
    );
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapDown: onMenu == null
          ? null
          : (d) => onMenu!(d.globalPosition),
      // A touch screen's right click.
      onLongPressStart: touchFirst
          ? (onMenu == null ? null : (d) => onMenu!(d.globalPosition))
          : null,
      child: RowKeys(
        focusNode: node,
        onMenu: onMenu,
        bindings: {
          if (onToggle != null && open)
            const SingleActivator(LogicalKeyboardKey.arrowLeft): onToggle!,
          if (onToggle != null && !open)
            const SingleActivator(LogicalKeyboardKey.arrowRight): onToggle!,
        },
        builder: (context, node) => FocusOutline(
          radius: ow.shape.radius,
          child: MergeSemantics(
            child: Semantics(
              header: true,
              expanded: onToggle == null ? null : open,
              button: onToggle != null,
              customSemanticsActions: {
                CustomSemanticsAction(label: l.editGroup): ?onEdit,
              },
              child: InkWell(
                borderRadius: BorderRadius.circular(ow.shape.radius),
                focusNode: node,
                // While filtering it does not fold, but has its menu.
                canRequestFocus: onToggle != null || onMenu != null,
                onTap: onToggle == null
                    ? null
                    : () {
                        if (!touchFirst) node.requestFocus();
                        onToggle!();
                      },
                onDoubleTap: onEdit,
                child: row,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A host as a row or a card: a click picks it and leaves the keyboard on
/// it, a double click or Enter connects; ⌥Enter opens its files, E its
/// editor, F stars it. Dragged to the tab bar, it opens there.
class _HostItem extends StatefulWidget {
  const _HostItem({
    required this.host,
    required this.card,
    required this.depth,
    required this.cols,
    required this.sessions,
    required this.last,
    required this.selected,
    required this.node,
    required this.onSelect,
    required this.actions,
  });

  final HostView host;
  final bool card;
  final int depth;
  final _Columns cols;

  /// Its open sessions.
  final List<TerminalController> sessions;

  /// When it was last connected, in ms since the epoch.
  final int? last;
  final bool selected;

  /// What takes the keyboard in it.
  final FocusNode node;
  final VoidCallback onSelect;
  final HostActions actions;

  @override
  State<_HostItem> createState() => _HostItemState();
}

class _HostItemState extends State<_HostItem> {
  bool _hovered = false;
  final _clicks = DoubleClicks();

  @override
  void initState() {
    super.initState();
    KeyboardMode.active.addListener(_onKeyboard);
  }

  @override
  void dispose() {
    KeyboardMode.active.removeListener(_onKeyboard);
    _clicks.dispose();
    super.dispose();
  }

  /// The first key on a row that was clicked shows its buttons, for Tab to
  /// go to them. They do not go with a press of the pointer: it may be on
  /// one of them.
  void _onKeyboard() {
    if (KeyboardMode.active.value && widget.node.hasFocus) setState(() {});
  }

  /// A click on it, with either button.
  void _pick() {
    // A phone's keyboard, if it is up, stays.
    if (!touchFirst) widget.node.requestFocus();
    widget.onSelect();
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final h = widget.host;
    final a = widget.actions;
    final radius = widget.card ? ow.shape.radiusLarge : ow.shape.radius + 2;
    final item = InkWell(
      key: ValueKey('hosts.${widget.card ? 'card' : 'row'}.${h.label}'),
      borderRadius: BorderRadius.circular(radius),
      focusNode: widget.node,
      // Tab and the arrows pick it too.
      onFocusChange: (focused) {
        setState(() {});
        if (focused) widget.onSelect();
      },
      onTapDown: (_) => _clicks.down(h.id),
      onTapCancel: _clicks.cancel,
      // A tap connects on a phone, as a double click does here.
      onTap: touchFirst
          ? () {
              widget.onSelect();
              a.connect(h);
            }
          : () {
              _pick();
              if (_clicks.second(h.id)) a.connect(h);
            },
      child: widget.card ? _card(context) : _row(context),
    );
    return WindowDraggable(
      data: HostDrag(h),
      subtitle: hostAddress(h),
      child: GestureDetector(
        excludeFromSemantics: true,
        onSecondaryTapDown: (d) {
          _pick();
          unawaited(a.menu(d.globalPosition, a.hostMenu(h)));
        },
        // A touch screen's right click.
        onLongPressStart: touchFirst
            ? ((d) {
                widget.onSelect();
                unawaited(a.menu(d.globalPosition, a.hostMenu(h)));
              })
            : null,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: RowKeys(
            focusNode: widget.node,
            onMenu: (at) => unawaited(a.menu(at, a.hostMenu(h))),
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): () =>
                  a.connect(h),
              const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                  a.connect(h),
              const SingleActivator(LogicalKeyboardKey.enter, alt: true): () =>
                  a.sftp(h),
              // Held down, they are still for one host, and once.
              const CharacterActivator('e', includeRepeats: false): () =>
                  a.editHost(id: h.id),
              const CharacterActivator('f', includeRepeats: false): () =>
                  a.toggleFavorite(h),
            },
            builder: (context, _) => FocusOutline(
              radius: radius,
              child: Padding(
                padding: EdgeInsets.only(bottom: widget.card ? 0 : OwSpace.s1),
                child: Material(
                  color: widget.selected
                      ? c.selected
                      : widget.card
                      ? c.raised
                      : _hovered
                      ? c.hover
                      : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                    side: widget.card
                        ? BorderSide(color: c.control)
                        : BorderSide.none,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: MergeSemantics(
                    child: Semantics(
                      button: true,
                      selected: widget.selected,
                      customSemanticsActions: {
                        CustomSemanticsAction(label: l.connect): () =>
                            a.connect(h),
                        if (overSsh(h))
                          CustomSemanticsAction(label: l.openSftp): () =>
                              a.sftp(h),
                        CustomSemanticsAction(label: l.editEllipsis): () =>
                            a.editHost(id: h.id),
                        CustomSemanticsAction(
                          label: h.favorite == null
                              ? l.addFavorite
                              : l.removeFavorite,
                        ): () =>
                            a.toggleFavorite(h),
                      },
                      child: item,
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

  Widget _star(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final h = widget.host;
    final on = h.favorite != null;
    return SizedBox.square(
      dimension: OwSize.control(28),
      child: IconButton(
        key: ValueKey('hosts.star.${h.label}'),
        tooltip: on ? l.removeFavorite : l.addFavorite,
        padding: EdgeInsets.zero,
        iconSize: 17,
        color: on ? c.warn : c.textSubtle,
        icon: Icon(on ? Icons.star_rounded : Icons.star_outline_rounded),
        onPressed: () => widget.actions.toggleFavorite(h),
      ),
    );
  }

  /// How it is doing and when it was last used, if it is known; on hover or
  /// with the keyboard on it, its actions instead.
  Widget _trailing(BuildContext context, {required bool compact}) {
    final l = context.l10n;
    final c = context.ow.colors;
    final h = widget.host;
    final a = widget.actions;
    final keyboard = widget.node.hasFocus && KeyboardMode.active.value;
    if (!touchFirst && (_hovered || keyboard)) {
      Widget small(String key, IconData icon, String tip, VoidCallback f) =>
          SizedBox.square(
            dimension: OwSize.control(28),
            child: IconButton(
              key: ValueKey('hosts.$key.${h.label}'),
              tooltip: tip,
              padding: EdgeInsets.zero,
              iconSize: 15,
              style: IconButton.styleFrom(
                side: BorderSide(color: c.control),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(context.ow.shape.radius),
                ),
              ),
              icon: Icon(icon),
              onPressed: f,
            ),
          );
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton(
            key: ValueKey('hosts.connect.${h.label}'),
            onPressed: () => a.connect(h),
            style: FilledButton.styleFrom(
              minimumSize: Size(0, OwSize.control(28)),
              padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
              visualDensity: OwSize.density,
            ),
            child: Text(l.connect),
          ),
          if (!compact) ...[
            if (overSsh(h)) ...[
              const SizedBox(width: 6),
              small('sftp', Icons.folder_outlined, l.openSftp, () => a.sftp(h)),
            ],
            const SizedBox(width: 4),
            small(
              'edit',
              Icons.edit_outlined,
              l.editEllipsis,
              () => a.editHost(id: h.id),
            ),
          ],
        ],
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge(widget.sessions),
      builder: (context, _) {
        final status = hostStatus(widget.sessions);
        final last = widget.last;
        return Text(
          status == Status.connected
              ? l.hostsOpenNow
              : status == Status.warning || status == Status.connecting
              ? hostStatusText(l, status)
              // The list of the recent ones is short, and can be off: that it
              // is not there does not mean never.
              : last == null
              ? ''
              : agoText(
                  l,
                  DateTime.now().difference(
                    DateTime.fromMillisecondsSinceEpoch(last),
                  ),
                ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: OwText.small, color: c.textMuted),
        );
      },
    );
  }

  Widget _dot() => widget.sessions.isEmpty
      ? const SizedBox.shrink()
      : ListenableBuilder(
          listenable: Listenable.merge(widget.sessions),
          builder: (context, _) =>
              Center(child: StatusDot(hostStatus(widget.sessions))),
        );

  Widget _row(BuildContext context) {
    final c = context.ow.colors;
    final h = widget.host;
    final env = h.environment;
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
        child: _cells(
          widget.cols,
          indent: widget.depth * 16.0,
          star: _star(context),
          badge: SystemBadge(code: h.system?.code, env: env),
          name: Row(
            children: [
              Flexible(
                child: Text(
                  h.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              if (!widget.cols.star && h.favorite != null)
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s2),
                  child: Icon(Icons.star_rounded, size: 14, color: c.warn),
                ),
              for (final t in h.tags.take(2))
                Padding(
                  padding: const EdgeInsets.only(left: OwSpace.s3),
                  child: Pill.tag(t),
                ),
            ],
          ),
          address: Text(
            hostAddress(h),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: monoStyle(context, size: 12),
          ),
          system: Text(
            _HostsPageState.systemText(context, h),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
          env: Align(
            alignment: Alignment.centerLeft,
            child: env == null
                ? Text('—', style: TextStyle(color: c.textSubtle))
                : Semantics(
                    label: shownEnv(context.l10n, env).name,
                    child: EnvChip(env),
                  ),
          ),
          dot: _dot(),
          trailing: Align(
            alignment: Alignment.centerRight,
            child: _trailing(context, compact: false),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final h = widget.host;
    final env = h.environment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 2,
          color: env == null ? c.border : envColors(c, env.color).fg,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s5,
            OwSpace.s4,
            OwSpace.s5,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SystemBadge(code: h.system?.code, env: env, size: 28),
                  const Spacer(),
                  _dot(),
                  const SizedBox(width: 6),
                  _star(context),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                h.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                hostAddress(h),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle(context, size: 12),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: OwSize.control(28),
                child: Row(
                  children: [
                    if (env != null)
                      Semantics(
                        label: shownEnv(l, env).name,
                        child: EnvChip(env),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _trailing(context, compact: true),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
