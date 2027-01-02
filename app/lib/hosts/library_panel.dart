// What is under the sidebar's list: the way to every host, and what is kept
// besides them.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/settings.dart';
import '../l10n/l10n.dart';
import '../tabs/tabs.dart';
import '../tunnels/tunnels.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show withKeys;
import 'group_header.dart';
import 'library_entries.dart';

/// Every host, on their page: how many and in how many groups.
class HostsEntry extends ConsumerWidget {
  const HostsEntry({super.key});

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

/// What is kept besides hosts, by name, in two columns: tunnels,
/// identities, keys, snippets, workspaces and trusted host keys, each with
/// how many. It folds to its title, and stays so the next time: it is under
/// the list of what is open and the favorites, and takes its room.
class LibraryPanel extends ConsumerWidget {
  const LibraryPanel({super.key});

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
              SectionHeader(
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
    final radius = BorderRadius.circular(ow.shape.row);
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
          radius: ow.shape.row,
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
