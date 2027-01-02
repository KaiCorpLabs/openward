// The sidebar's open tabs.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/platform.dart';
import '../l10n/l10n.dart';
import '../tabs/close_guard.dart' as guard;
import '../tabs/tabs.dart';
import '../tabs/titles.dart';
import '../ui/environment.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'group_header.dart';
import 'host_actions.dart';
import 'status.dart';

/// The open terminal and file tabs, one row each; local shells (and tabs
/// of the same host) with the same name go in one row, «Local × 4», that
/// goes through them.
class OpenTabs extends ConsumerWidget {
  const OpenTabs({super.key, required this.shown, required this.onToggle});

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
            SectionHeader(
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
      for (final i in indices) ...tabConnections(state.tabs[i]),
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
              borderRadius: BorderRadius.circular(ow.shape.row),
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
                  borderRadius: BorderRadius.circular(ow.shape.row),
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
                          const SizedBox(width: OwSpace.s5),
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
