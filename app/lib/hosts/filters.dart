// The filters of the «Hosts» page: what is asked for, which hosts that
// leaves, and the pills that say it.

import 'package:flutter/material.dart';

import '../core/library.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../ui/environment.dart';
import '../ui/filter_pill.dart';
import '../ui/tokens.dart';

/// A group (or the hosts in none) and its hosts that pass the filters.
class HostSection {
  const HostSection(this.group, this.depth, this.count, this.open, this.hosts);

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

/// The system's filter: unknown («?») whether connecting could not tell
/// it or has not yet.
String hostSystemKey(HostView h) {
  final code = h.system?.code;
  return systemKnown(code) ? code! : '?';
}

/// What is asked of the hosts. It tells nobody of its changes: who shows
/// them makes them in its `setState`.
class HostFilters {
  /// What is typed in the search.
  final query = TextEditingController();

  /// An environment, by its name.
  String? env;
  bool favorites = false;
  bool inSession = false;
  Set<String> activeIds = const {};
  final Set<String> tags = {};
  final Set<String> systems = {};

  void dispose() => query.dispose();

  bool get active =>
      query.text.trim().isNotEmpty ||
      env != null ||
      favorites ||
      inSession ||
      tags.isNotEmpty ||
      systems.isNotEmpty;

  void clear() {
    query.clear();
    env = null;
    favorites = false;
    inSession = false;
    tags.clear();
    systems.clear();
  }

  /// Lets go of the filters that no host has any more: they have nothing to
  /// press, and would go on hiding hosts.
  void prune(Library library) {
    final hosts = library.hosts;
    if (!hosts.any((h) => h.environment?.name == env)) env = null;
    if (!hosts.any((h) => h.favorite != null)) favorites = false;
    final left = {for (final h in hosts) ...h.tags};
    tags.removeWhere((t) => !left.contains(t));
    final known = {for (final h in hosts) hostSystemKey(h)};
    systems.removeWhere((s) => !known.contains(s) || !known.any(systemKnown));
  }

  /// What the filters leave, in the order it is shown, with the groups
  /// `folded` by hand closed.
  List<HostSection> sections(
    Library library, {
    Set<String> folded = const {},
    Comparator<HostView>? compare,
  }) {
    final matcher = HostMatcher(query.text, library);
    bool keep(HostView h) {
      if (!matcher.isEmpty && !matcher.matches(h)) return false;
      if (env != null && h.environment?.name != env) return false;
      if (favorites && h.favorite == null) return false;
      if (inSession && !activeIds.contains(h.id)) return false;
      if (tags.isNotEmpty && !h.tags.any(tags.contains)) return false;
      if (systems.isNotEmpty && !systems.contains(hostSystemKey(h))) {
        return false;
      }
      return true;
    }

    final filtering = active;
    final counted = <String, int>{};
    int countUnder(String id) => counted[id] ??=
        library.hostsIn(id).where(keep).length +
        library.groupsIn(id).fold(0, (n, g) => n + countUnder(g.id));
    final sections = <HostSection>[];
    void walk(String? parent, int depth) {
      for (final g in library.groupsIn(parent)) {
        final n = countUnder(g.id);
        if (filtering && n == 0) continue;
        // A search or a filter opens every group it finds something in.
        final open = filtering || !folded.contains(g.id);
        sections.add(
          HostSection(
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
      sections.add(HostSection(null, 0, loose.length, true, loose));
    }
    if (compare != null) {
      for (final section in sections) {
        if (section.hosts.length > 1) section.hosts.sort(compare);
      }
    }
    return sections;
  }

  /// Enter in the search: the host called what was typed, or else the first
  /// one in sight.
  HostView? found(Library library, {Comparator<HostView>? compare}) {
    final matcher = HostMatcher(query.text, library);
    if (matcher.isEmpty) return null;
    final all = [
      for (final s in sections(library, compare: compare)) ...s.hosts,
    ];
    return all.where(matcher.isExact).firstOrNull ?? all.firstOrNull;
  }
}

/// All, each environment, the favorites; then the tags and the systems.
class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.library,
    required this.filters,
    required this.update,
    required this.onMoreTags,
  });

  final Library library;
  final HostFilters filters;

  /// Makes a change in the filters and shows it: the page's `setState`.
  final void Function(VoidCallback change) update;

  /// Asks for the tags that are not in sight, of all of them by how many
  /// hosts have each. The page does it: the bar may be built anew
  /// somewhere else meanwhile (a phone that turns).
  final ValueChanged<List<MapEntry<String, int>>> onMoreTags;

  @override
  Widget build(BuildContext context) {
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
      final system = hostSystemKey(h);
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
      ...sorted.skip(most).where((t) => filters.tags.contains(t.key)),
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
            on: !filters.active,
            onTap: () => update(filters.clear),
          ),
          for (final (e, n)
              in (envs.values.toList()..sort((a, b) => b.$2 - a.$2)))
            FilterPill(
              key: ValueKey('hosts.filter.env.${e.name}'),
              text: e.name,
              count: n,
              env: e,
              on: filters.env == e.name,
              onTap: () => update(
                () => filters.env = filters.env == e.name ? null : e.name,
              ),
            ),
          if (favorites > 0)
            FilterPill(
              key: const ValueKey('hosts.filter.favorites'),
              text: l.favorites,
              count: favorites,
              star: true,
              on: filters.favorites,
              onTap: () => update(() => filters.favorites = !filters.favorites),
            ),
          if (tags.isNotEmpty) gap(),
          for (final t in shown)
            FilterPill(
              key: ValueKey('hosts.filter.tag.${t.key}'),
              text: t.key,
              count: t.value,
              on: filters.tags.contains(t.key),
              onTap: () => update(
                () => filters.tags.contains(t.key)
                    ? filters.tags.remove(t.key)
                    : filters.tags.add(t.key),
              ),
            ),
          if (more > 0)
            FilterPill(
              key: const ValueKey('hosts.filter.tags.more'),
              text: l.hostsMoreTags(more),
              semanticLabel: '${l.hostsPickTags}, ${l.hostsMoreTags(more)}',
              count: null,
              on: false,
              onTap: () => onMoreTags(sorted),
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
                on: filters.systems.contains(code),
                onTap: () => update(
                  () => filters.systems.contains(code)
                      ? filters.systems.remove(code)
                      : filters.systems.add(code),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
