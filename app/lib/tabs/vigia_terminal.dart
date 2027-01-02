import 'settings_navigation.dart';
import '../core/library.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../core/systems.dart' show systemKnown;
import '../history/history.dart';
import '../history/replay.dart';
import '../hosts/host_actions.dart' show HostActions;
import '../ui/vigia_host.dart';
import '../hosts/vigia_inspector.dart';
import '../l10n/l10n.dart';
import '../snippets/snippet_editor.dart';
import '../snippets/snippets.dart';
import '../src/rust/api/snippets.dart';
import '../src/rust/api/vault.dart';
import '../terminal/controller.dart';
import '../core/visible_text.dart';
import '../ui/tokens.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_destination.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart';
import 'close_guard.dart' as guard;
import 'connection_panels.dart';
import 'find_bar.dart';
import 'session_navigation.dart';
import 'tab_strip.dart';
import 'tabs.dart';
import 'vigia_pane.dart';

part 'vigia_tools.dart';

/// Concentration is a transient property of the front session. It must not
/// rewrite the user's sidebar preference or survive switching to a page.
class _Concentration extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(tabsProvider.select((s) => s.current), (_, _) => state = false);
    return false;
  }

  void toggle() => state = !state;
}

final concentrationProvider = NotifierProvider<_Concentration, bool>(
  _Concentration.new,
);

class _ToolsChoice extends Notifier<bool?> {
  @override
  bool? build() => null;

  void choose(bool show) => state = show;
}

/// Null adapts automatically, until a user chooses explicitly.
final _toolsProvider = NotifierProvider<_ToolsChoice, bool?>(_ToolsChoice.new);

bool _canInsert(TerminalController c) =>
    !c.isDisposed &&
    c.shellReady &&
    (c.phase == Phase.connected || c.phase == Phase.running) &&
    c.prompts.isEmpty;

/// Only changes what surrounds the pane tree. The renderer, prompts, drop
/// targets, broadcast notice and status line stay together in [child].
class VigiaTerminal extends ConsumerWidget {
  const VigiaTerminal({super.key, required this.tab, required this.child});
  final SessionTab tab;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final active = tab.controller;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final focus = ref.watch(concentrationProvider);
    final tools = ref.watch(_toolsProvider);
    final tabs = ref.read(tabsProvider.notifier);
    return LayoutBuilder(
      builder: (context, box) {
        final room = box.maxWidth;
        final short = box.maxHeight < 280 * scale;
        final supportsDock = room >= 810 && room / scale >= 665 && !short;
        final side = (room * .268).clamp(256.0, 340.0);

        void toggleFocus() {
          ref.read(concentrationProvider.notifier).toggle();
          tabs.focusActive(tab);
        }

        return ListenableBuilder(
          listenable: active ?? tab.panes,
          child: child,
          builder: (context, content) {
            final ready = active != null && _canInsert(active);
            final docked =
                supportsDock &&
                !focus &&
                ready &&
                (tools ?? !tab.panes.isSplit);
            void toggleTools() {
              if (active == null || !ready) return;
              if (!supportsDock || focus) {
                unawaited(
                  showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      backgroundColor: c.window,
                      insetPadding: const EdgeInsets.all(OwSpace.s8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 364,
                          maxHeight: 640,
                        ),
                        child: _TerminalTools(
                          controller: active,
                          detached: true,
                        ),
                      ),
                    ),
                  ).whenComplete(() {
                    if (context.mounted &&
                        identical(ref.read(tabsProvider).current, tab)) {
                      tabs.focusActive(tab);
                    }
                  }),
                );
              } else {
                ref.read(_toolsProvider.notifier).choose(!docked);
                tabs.focusActive(tab);
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (active != null)
                  _SessionHeader(
                    tab: tab,
                    controller: active,
                    tools: docked,
                    focused: focus,
                    short: short,
                    onTools: ready ? toggleTools : null,
                    onFocus: toggleFocus,
                  )
                else if (focus)
                  Align(
                    alignment: Alignment.centerRight,
                    child: VigiaButton(
                      l.vigiaLeaveFocus,
                      icon: Glyph.minimize,
                      tone: VigiaTone.quiet,
                      onPressed: toggleFocus,
                    ),
                  ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: content!),
                      if (docked)
                        SizedBox(
                          width: side,
                          child: _TerminalTools(
                            key: ObjectKey(active),
                            controller: active,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _SessionHeader extends ConsumerWidget {
  const _SessionHeader({
    required this.tab,
    required this.controller,
    required this.tools,
    required this.focused,
    required this.onTools,
    required this.onFocus,
    required this.short,
  });

  final SessionTab tab;
  final TerminalController controller;
  final bool tools;
  final bool focused;
  final bool short;
  final VoidCallback? onTools;
  final VoidCallback onFocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = controller;
    final ow = context.ow;
    final colors = ow.colors;
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    final host = c.hostId == null
        ? null
        : ref.watch(
            libraryProvider.select((library) => library.host(c.hostId!)),
          );
    final split = tab.panes.isSplit;
    final current = tab.panes.active;
    final title = visibleName(
      split
          ? (terminalNames(context, ref.read(tabsProvider))[c] ??
                c.displayTitle)
          : c.displayTitle,
    );
    final detail = visibleName(liveDestination(l, c, host));
    final sftp =
        c.overSsh && (host == null || host.protocol == ProtocolKind.ssh);
    final find = withKeys(l.findInTerminal, AppShortcut.find.label(l));
    final splitRight = withKeys(l.splitRight, AppShortcut.splitRight.label(l));
    final fileLabel = withKeys(l.openSftp, AppShortcut.openSftp.label(l));
    final status = connectionStateLabel(l, c);
    final focusHint = focused ? l.vigiaLeaveFocus : l.vigiaFocus;
    final phase = desktopStatus(c);
    final connected = phase == Status.connected;

    void splitPane(Axis direction) => tabs.split(direction);
    void search() => c.findOpen ? c.closeFind() : c.openFind();
    void files() => tabs.openSftpHere();

    List<PopupMenuEntry<VoidCallback>> menu(BuildContext context) {
      PopupMenuItem<VoidCallback> item(
        String label,
        VoidCallback on, [
        AppShortcut? shortcut,
      ]) => menuItem(context, label, shortcut?.label(l) ?? '', on);
      return [
        if (c.connected != null)
          item(l.vigiaConnectionInfo, () => showConnectionInfo(context, c)),
        if (host != null)
          item(l.vigiaDetails, () => showHostInspector(context, host.id)),
        if (connected &&
            sftp &&
            host != null &&
            !systemKnown(host.system?.code) &&
            liveDestination(l, c, host) == destinationOf(host))
          item(
            l.findOutSystem,
            () => HostActions(context, ref).findOutSystem(host),
          ),
        item(
          l.renameTabTitle,
          () => renameTab(context, ref.read(tabsProvider).active),
        ),
        item(l.findInTerminal, search, AppShortcut.find),
        if (sftp) item(l.openSftp, files, AppShortcut.openSftp),
        if (onTools != null)
          item(tools ? l.vigiaHideTools : l.vigiaShowTools, onTools!),
        item(focusHint, onFocus),
        const PopupMenuDivider(),
        item(
          l.splitRight,
          () => splitPane(Axis.horizontal),
          AppShortcut.splitRight,
        ),
        item(
          l.splitDown,
          () => splitPane(Axis.vertical),
          AppShortcut.splitDown,
        ),
        if (split) ...[
          item(l.equalizePanes, tabs.equalize, AppShortcut.equalizePanes),
          item(
            tab.panes.maximized == null ? l.maximizePane : l.restorePanes,
            tabs.toggleMaximize,
            AppShortcut.maximizePane,
          ),
          item(
            tab.panes.broadcast ? l.broadcastOff : l.broadcastOn,
            tabs.toggleBroadcast,
            AppShortcut.broadcast,
          ),
        ],
        const PopupMenuDivider(),
        item(
          l.vigiaSettingsTerminal,
          () => openSettings(ref, SettingsSection.terminal),
        ),
        if (c.phase == Phase.closed)
          item(c.isLocal ? l.restart : l.reconnect, c.start),
        item(
          split ? l.closePane : l.closeTab,
          () => guard.closePane(context, tab, current),
          AppShortcut.closeTab,
        ),
        if (split)
          item(
            l.vigiaCloseGroup(tab.panes.leaves.length),
            () => guard.closeTabs(context, [tab]),
          ),
      ];
    }

    return Material(
      color: colors.surface,
      child: Container(
        key: const ValueKey('vigia.session.header'),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final compact = w / scale < 670;
            final searching = c.findOpen && c.prompts.isEmpty;
            final toolbarHeight = scale > 1.55 ? 40.0 : OwSpace.s16;
            final slim = short || focused;
            final pad = compact || slim ? OwSpace.s3 : OwSpace.s6;
            final env = host?.environment;
            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? OwSpace.s4 : OwSpace.s9,
                vertical: pad,
              ),
              child: Row(
                children: [
                  SizedBox(height: slim ? toolbarHeight : 42),
                  if (!slim && w > 470) ...[
                    if (host != null)
                      Tooltip(
                        message: '$status · $detail',
                        child: HostPortrait(host, size: 42, active: connected),
                      )
                    else
                      Container(
                        height: 42,
                        width: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.raised,
                          borderRadius: BorderRadius.circular(ow.shape.row),
                        ),
                        child: VigiaIcon(
                          Glyph.squareTerminal,
                          color: colors.accentText,
                          size: OwSpace.s11,
                        ),
                      ),
                    const SizedBox(width: OwSpace.s6),
                  ],
                  Expanded(
                    child: Tooltip(
                      message: '$title · $detail · $status',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: VigiaPaneName(
                                  base: visibleName(c.displayTitle),
                                  name: title,
                                  showTooltip: false,
                                  style: TextStyle(
                                    fontWeight: OwWeight.strong,
                                    color: colors.text,
                                    fontSize: slim ? OwText.lead : OwText.label,
                                    letterSpacing: -.2,
                                  ),
                                ),
                              ),
                              if (env != null) ...[
                                const SizedBox(width: OwSpace.s4),
                                Flexible(
                                  child: EnvironmentName(
                                    env,
                                    compact: compact,
                                    plain: slim,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (!slim) ...[
                            const SizedBox(height: OwSpace.s2),
                            VigiaDestination(
                              detail,
                              tooltip: false,
                              style: monoStyle(
                                context,
                                size: OwText.small,
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: OwSpace.s4),
                  // Replace only the action cluster. Even the first and last
                  // terminal cells stay visible without resizing the PTY.
                  if (searching)
                    SizedBox(
                      width: (w * .56).clamp(184.0, 380.0),
                      height: slim ? toolbarHeight : 42,
                      child: FindBar(
                        key: ObjectKey(c),
                        controller: c,
                        inline: true,
                      ),
                    )
                  else ...[
                    if (w > 430)
                      VigiaAction(
                        Glyph.search,
                        find,
                        selected: c.findOpen,
                        key: const ValueKey('vigia.find'),
                        onPressed: search,
                      ),
                    if (w > 532)
                      VigiaAction(
                        Glyph.columns2,
                        splitRight,
                        key: const ValueKey('vigia.split'),
                        onPressed: () => splitPane(Axis.horizontal),
                      ),
                    if (sftp && w > 370) ...[
                      if (!compact && !slim) ...[
                        const SizedBox(width: OwSpace.s4),
                        VigiaButton(
                          'SFTP',
                          key: const ValueKey('vigia.session.files'),
                          icon: Glyph.folder,
                          small: true,
                          tooltip: fileLabel,
                          onPressed: files,
                        ),
                        const SizedBox(width: OwSpace.s6),
                        Container(
                          height: OwSpace.s10,
                          width: 1,
                          color: colors.outline,
                        ),
                        const SizedBox(width: OwSpace.s6),
                      ] else
                        VigiaAction(
                          Glyph.folder,
                          fileLabel,
                          key: const ValueKey('vigia.session.files'),
                          onPressed: files,
                        ),
                    ],
                    if (w > 318)
                      VigiaAction(
                        Glyph.panelRight,
                        tools ? l.vigiaHideTools : l.vigiaShowTools,
                        key: const ValueKey('vigia.toggleTools'),
                        selected: tools,
                        onPressed: onTools,
                      ),
                    if (w > 340 || focused)
                      VigiaAction(
                        focused ? Glyph.minimize : Glyph.maximize,
                        focusHint,
                        key: const ValueKey('vigia.focus'),
                        selected: focused,
                        onPressed: onFocus,
                      ),
                  ],
                  VigiaMenu<VoidCallback>(
                    key: const ValueKey('vigia.session.menu'),
                    icon: Glyph.ellipsis,
                    tooltip: l.vigiaSessionActions,
                    outlined: false,
                    size: OwSpace.s16,
                    items: menu,
                    onSelected: (f) {
                      // A tab or pane can finish while this menu is open.
                      if (context.mounted &&
                          identical(ref.read(tabsProvider).current, tab) &&
                          identical(tab.controller, c) &&
                          !c.isDisposed) {
                        f();
                      }
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
