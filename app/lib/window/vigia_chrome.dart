import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../hosts/host_actions.dart';
import '../hosts/serial_dialog.dart';
import '../l10n/l10n.dart';
import '../palette/command_palette.dart';
import '../ui/tokens.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import 'shortcut_table.dart';
import 'shortcuts.dart';
import '../tabs/tabs.dart';

class VigiaStartTab extends ConsumerWidget {
  const VigiaStartTab({super.key, required this.compact, required this.active});

  final bool compact;
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final title = l.startTitle;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: OwSpace.s2),
      child: VigiaTile(
        key: const ValueKey('vigia.startTab'),
        tooltip: title,
        onTap: ref.read(tabsProvider.notifier).showStart,
        selected: active,
        color: active ? c.raised : c.window,
        border: active ? c.outline : null,
        radius: ow.shape.tab,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? OwSpace.s4 : OwSpace.s6,
        ),
        child: Semantics(
          label: compact ? title : null,
          child: SizedBox(
            height: OwSpace.s16,
            width: compact ? OwSpace.s4 * 2 : 82,
            child: Row(
              children: [
                VigiaIcon(
                  Glyph.house,
                  size: OwIcon.normal,
                  color: active ? c.accentText : c.textMuted,
                ),
                if (!compact) ...[
                  const SizedBox(width: OwSpace.s4),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? c.text : c.textMuted,
                        fontSize: OwText.body,
                        fontWeight: OwWeight.medium,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VigiaWindowActions extends ConsumerWidget {
  const VigiaWindowActions({super.key, required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    final actions = HostActions(context, ref);
    final keys = AppShortcut.palette.label(l);
    final hint = withKeys(l.commandPalette, keys);
    void palette() => unawaited(showCommandPalette(context, ref));
    PopupMenuItem<VoidCallback> row(
      Glyph icon,
      String name,
      VoidCallback action,
    ) => PopupMenuItem(
      value: action,
      height: 38,
      child: Row(
        children: [
          VigiaIcon(icon, color: c.textMuted, size: OwIcon.normal),
          const SizedBox(width: OwSpace.s5),
          Flexible(child: Text(name)),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(right: OwSpace.s4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (compact)
            VigiaAction(
              Glyph.search,
              hint,
              key: const ValueKey('vigia.search'),
              onPressed: palette,
            )
          else
            VigiaTile(
              key: const ValueKey('vigia.search'),
              tooltip: hint,
              onTap: palette,
              padding: const EdgeInsets.symmetric(
                horizontal: OwSpace.s4,
                vertical: OwSpace.s2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VigiaIcon(
                    Glyph.search,
                    color: c.textMuted,
                    size: OwIcon.normal,
                  ),
                  const SizedBox(width: OwSpace.s3),
                  Text(
                    l.search,
                    style: TextStyle(color: c.textMuted, fontSize: OwText.body),
                  ),
                  const SizedBox(width: OwSpace.s4),
                  KeyCap(keys),
                ],
              ),
            ),
          PopupMenuButton<VoidCallback>(
            key: const ValueKey('vigia.globalMenu'),
            tooltip: l.moreActions,
            icon: VigiaIcon(
              Glyph.ellipsis,
              color: c.textMuted,
              semanticLabel: l.moreActions,
            ),
            position: PopupMenuPosition.under,
            padding: EdgeInsets.zero,
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              row(Glyph.search, l.commandPalette, palette),
              row(Glyph.plus, l.newHost, () => actions.editHost()),
              row(Glyph.squareTerminal, l.localTerminal, tabs.openLocal),
              row(
                Glyph.cable,
                l.protocolSerial,
                () => showSerialOpen(context, ref),
              ),
              row(
                Glyph.panelsTopLeft,
                l.vigiaSessions,
                () => tabs.openPage(PageKind.sessions),
              ),
              row(Glyph.fileUp, l.importEllipsis, actions.import),
              const PopupMenuDivider(),
              row(
                Glyph.userRound,
                l.identities,
                () => tabs.openPage(PageKind.identities),
              ),
              row(
                Glyph.shieldCheck,
                l.knownHosts,
                () => tabs.openPage(PageKind.knownHosts),
              ),
              row(
                Glyph.settings2,
                l.settings,
                () => tabs.openPage(PageKind.settings),
              ),
              row(
                Glyph.keyboard,
                l.shortcutsTitle,
                () => showShortcuts(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
