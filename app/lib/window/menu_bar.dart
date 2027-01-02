import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../core/vault_state.dart';
import '../history/history.dart';
import '../hosts/editors.dart';
import '../l10n/l10n.dart';
import '../palette/command_palette.dart';
import '../src/rust/api/security.dart';
import '../tabs/close_guard.dart' as guard;
import '../tabs/tab_strip.dart' show renameTab;
import '../tabs/tabs.dart';
import '../ui/vigia.dart';
import '../welcome/whats_new.dart';
import 'shortcut_table.dart';
import 'shortcuts.dart';
import 'sidebar_state.dart';

/// Native desktop menu bar wrapping [child] on macOS. On mobile and
/// non-macOS targets it renders [child] directly without altering layout.
///
/// Edit shortcuts (`⌘C`, `⌘V`, `⌘X`, `⌘A`, `⌘Z`) are intentionally omitted
/// here so Cocoa responder and widget/terminal key handling keep ownership
/// inside `TextField` and `TerminalPane`.
class OwMenuBar extends ConsumerWidget {
  const OwMenuBar({
    super.key,
    required this.child,
    this.enabled = true,
    this.onCommandPalette,
    this.onNewHost,
    this.onCloseCurrent,
    this.onWhatsNew,
  });

  final Widget child;

  /// False while first-run onboarding is shown over the window.
  final bool enabled;
  final VoidCallback? onCommandPalette;
  final VoidCallback? onNewHost;
  final VoidCallback? onCloseCurrent;
  final VoidCallback? onWhatsNew;

  static PlatformProvidedMenuItem? _provided(
    PlatformProvidedMenuItemType type,
  ) => PlatformProvidedMenuItem.hasMenu(type)
      ? PlatformProvidedMenuItem(type: type)
      : null;

  static List<PlatformMenuItem> _group(List<PlatformMenuItem?> items) {
    final members = items.nonNulls.toList();
    return members.isEmpty
        ? const []
        : [PlatformMenuItemGroup(members: members)];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usePlatformMenu =
        !Device.mobile &&
        (Platform.isMacOS || defaultTargetPlatform == TargetPlatform.macOS);
    if (!usePlatformMenu) return child;

    ref.watch(
      settingsProvider.select((s) => (s.shortcutProfile, s.terminalKeysFirst)),
    );
    final phase = ref.watch(securityProvider.select((s) => s.phase));
    final tabsState = ref.watch(tabsProvider);
    final tabs = ref.read(tabsProvider.notifier);
    final l = context.l10n;

    final vigia = Vigia.of(context);
    final visible =
        enabled && (phase == VaultPhase.legacy || phase == VaultPhase.unlocked);
    final canLock =
        enabled &&
        (phase == VaultPhase.unlocked || phase == VaultPhase.changing);
    final current = tabsState.current;
    final sessionTab = current is SessionTab ? current : null;
    final isSplit = sessionTab != null && sessionTab.panes.isSplit;
    final isMaximized =
        sessionTab != null && sessionTab.panes.maximized != null;
    final many = tabsState.tabs.length > 1;
    final isBroadcast = sessionTab != null && sessionTab.panes.broadcast;

    void openSettings() => tabs.openPage(PageKind.settings);
    void lockVault() {
      ref.read(historyProvider.notifier).flush();
      unawaited(ref.read(vaelikProvider).lockVault());
    }

    Future<void> newHost() => showHostEditor(context, ref);

    final commandPalette =
        onCommandPalette ?? () => showCommandPalette(context, ref);
    final createHost = onNewHost ?? newHost;
    final closeCurrent = onCloseCurrent ?? () => guard.closeCurrent(context);
    final whatsNew = onWhatsNew ?? () => showWhatsNew(context, ref);
    final toggleSidebar = ref.read(sidebarProvider.notifier).toggle;

    final splitGroup = PlatformMenuItemGroup(
      members: [
        PlatformMenuItem(
          label: l.splitRight,
          shortcut: AppShortcut.splitRight.menu,
          onSelected: visible && sessionTab != null
              ? () => tabs.split(Axis.horizontal)
              : null,
        ),
        PlatformMenuItem(
          label: l.splitDown,
          shortcut: AppShortcut.splitDown.menu,
          onSelected: visible && sessionTab != null
              ? () => tabs.split(Axis.vertical)
              : null,
        ),
      ],
    );
    final paneGroup = PlatformMenuItemGroup(
      members: [
        PlatformMenuItem(
          label: isMaximized ? l.restorePanes : l.maximizePane,
          shortcut: AppShortcut.maximizePane.menu,
          onSelected: visible && isSplit ? tabs.toggleMaximize : null,
        ),
        PlatformMenuItem(
          label: l.equalizePanes,
          shortcut: AppShortcut.equalizePanes.menu,
          onSelected: visible && isSplit ? tabs.equalize : null,
        ),
        // Shown alone, its size would not change.
        PlatformMenuItem(
          label: l.growPane,
          shortcut: AppShortcut.growPane.menu,
          onSelected: visible && isSplit && !isMaximized
              ? () => tabs.growPane(paneStep)
              : null,
        ),
        PlatformMenuItem(
          label: l.shrinkPane,
          shortcut: AppShortcut.shrinkPane.menu,
          onSelected: visible && isSplit && !isMaximized
              ? () => tabs.growPane(-paneStep)
              : null,
        ),
        PlatformMenuItem(
          label: isBroadcast ? l.broadcastOff : l.broadcastOn,
          shortcut: AppShortcut.broadcast.menu,
          onSelected: visible && isSplit ? tabs.toggleBroadcast : null,
        ),
      ],
    );
    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: 'Vaelik',
          menus: [
            ..._group([_provided(PlatformProvidedMenuItemType.about)]),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l.menuPreferences,
                  shortcut: AppShortcut.settings.menu,
                  onSelected: visible ? openSettings : null,
                ),
                if (canLock)
                  PlatformMenuItem(
                    label: l.menuLockVault,
                    shortcut: AppShortcut.lockVault.menu,
                    onSelected: lockVault,
                  ),
              ],
            ),
            ..._group([
              _provided(PlatformProvidedMenuItemType.servicesSubmenu),
            ]),
            ..._group([
              _provided(PlatformProvidedMenuItemType.hide),
              _provided(PlatformProvidedMenuItemType.hideOtherApplications),
              _provided(PlatformProvidedMenuItemType.showAllApplications),
            ]),
            ..._group([_provided(PlatformProvidedMenuItemType.quit)]),
          ],
        ),
        PlatformMenu(
          label: vigia ? l.vigiaMenuSession : l.menuFile,
          menus: [
            PlatformMenuItemGroup(
              members: [
                if (Device.localTerminal)
                  PlatformMenuItem(
                    label: l.newLocalTerminal,
                    shortcut: AppShortcut.openLocal.menu,
                    onSelected: visible ? tabs.openLocal : null,
                  ),
                PlatformMenuItem(
                  label: l.newHost,
                  shortcut: AppShortcut.newHost.menu,
                  onSelected: visible ? createHost : null,
                ),
                PlatformMenuItem(
                  label: vigia ? l.vigiaReopenLayout : l.reopenTab,
                  shortcut: AppShortcut.reopenTab.menu,
                  onSelected: visible && tabs.canReopen ? tabs.reopen : null,
                ),
              ],
            ),
            if (vigia)
              PlatformMenuItem(
                label: l.vigiaMoreSessions,
                onSelected: visible
                    ? () => tabs.openPage(PageKind.sessions)
                    : null,
              ),
            if (!vigia) splitGroup,
            if (!vigia)
              PlatformMenuItemGroup(
                members: [
                  PlatformMenuItem(
                    label: isSplit ? l.closePane : l.closeTab,
                    shortcut: AppShortcut.closeTab.menu,
                    onSelected: visible && current != null
                        ? closeCurrent
                        : null,
                  ),
                ],
              ),
          ],
        ),
        PlatformMenu(
          label: l.menuView,
          menus: [
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l.commandPalette,
                  shortcut: AppShortcut.palette.menu,
                  onSelected: visible ? commandPalette : null,
                ),
                PlatformMenuItem(
                  label: l.toggleSidebar,
                  shortcut: AppShortcut.toggleSidebar.menu,
                  onSelected: visible ? toggleSidebar : null,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l.hosts,
                  shortcut: AppShortcut.hosts.menu,
                  onSelected: visible
                      ? () => tabs.openPage(PageKind.hosts)
                      : null,
                ),
                PlatformMenuItem(
                  label: l.logs,
                  shortcut: AppShortcut.logs.menu,
                  onSelected: visible
                      ? () => tabs.openPage(PageKind.logs)
                      : null,
                ),
              ],
            ),
            if (!vigia) paneGroup,
            ..._group([
              _provided(PlatformProvidedMenuItemType.toggleFullScreen),
            ]),
          ],
        ),
        if (vigia)
          PlatformMenu(
            label: l.vigiaMenuPane,
            menus: [
              splitGroup,
              paneGroup,
              PlatformMenuItemGroup(
                members: [
                  for (final (label, shortcut, direction) in [
                    (l.vigiaGoLeft, AppShortcut.focusLeft, AxisDirection.left),
                    (
                      l.vigiaGoRight,
                      AppShortcut.focusRight,
                      AxisDirection.right,
                    ),
                    (l.vigiaGoUp, AppShortcut.focusUp, AxisDirection.up),
                    (l.vigiaGoDown, AppShortcut.focusDown, AxisDirection.down),
                  ])
                    PlatformMenuItem(
                      label: label,
                      shortcut: isSplit ? shortcut.menu : null,
                      onSelected: visible && isSplit
                          ? () => tabs.focusPane(direction)
                          : null,
                    ),
                ],
              ),
              PlatformMenuItemGroup(
                members: [
                  PlatformMenuItem(
                    label: l.closePane,
                    shortcut: isSplit ? AppShortcut.closeTab.menu : null,
                    onSelected: visible && isSplit ? closeCurrent : null,
                  ),
                ],
              ),
            ],
          ),
        PlatformMenu(
          label: l.menuTab,
          menus: [
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l.renameTab,
                  onSelected: visible && sessionTab?.controller != null
                      ? () => unawaited(renameTab(context, tabsState.active))
                      : null,
                ),
                PlatformMenuItem(
                  label: l.duplicateTab,
                  onSelected:
                      visible &&
                          sessionTab != null &&
                          sessionTab.panes.controllers.isNotEmpty
                      ? () => tabs.duplicate(tabsState.active)
                      : null,
                ),
                PlatformMenuItem(
                  label: l.separatePanes,
                  onSelected: visible && isSplit
                      ? () => tabs.separate(tabsState.active)
                      : null,
                ),
                if (vigia)
                  PlatformMenuItem(
                    label: isSplit
                        ? l.vigiaCloseGroup(sessionTab.panes.leaves.length)
                        : l.closeTab,
                    shortcut: isSplit ? null : AppShortcut.closeTab.menu,
                    onSelected: !visible || current == null
                        ? null
                        : isSplit
                        ? () => unawaited(guard.closeTabs(context, [current]))
                        : closeCurrent,
                  ),
                PlatformMenuItem(
                  label: l.closeOtherTabs,
                  onSelected: visible && many
                      ? () => unawaited(
                          guard.closeOtherTabs(context, tabsState.active),
                        )
                      : null,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l.shortcutNextTab,
                  shortcut: AppShortcut.nextTab.menu,
                  onSelected: visible && many ? () => tabs.cycle(1) : null,
                ),
                PlatformMenuItem(
                  label: l.shortcutPreviousTab,
                  shortcut: AppShortcut.previousTab.menu,
                  onSelected: visible && many ? () => tabs.cycle(-1) : null,
                ),
                if (vigia) ...[
                  PlatformMenuItem(
                    label: l.vigiaMoveTabLeft,
                    onSelected: visible && tabsState.active > 0
                        ? () =>
                              tabs.move(tabsState.active, tabsState.active - 1)
                        : null,
                  ),
                  PlatformMenuItem(
                    label: l.vigiaMoveTabRight,
                    onSelected:
                        visible &&
                            current != null &&
                            tabsState.active < tabsState.tabs.length - 1
                        ? () =>
                              tabs.move(tabsState.active, tabsState.active + 1)
                        : null,
                  ),
                ],
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l.menuWindow,
          menus: [
            ..._group([
              _provided(PlatformProvidedMenuItemType.minimizeWindow),
              _provided(PlatformProvidedMenuItemType.zoomWindow),
            ]),
            ..._group([
              _provided(PlatformProvidedMenuItemType.arrangeWindowsInFront),
            ]),
          ],
        ),
        PlatformMenu(
          label: l.menuHelp,
          menus: [
            PlatformMenuItem(
              label: l.shortcutsTitle,
              shortcut: AppShortcut.shortcuts.menu,
              onSelected: visible ? () => showShortcuts(context) : null,
            ),
            PlatformMenuItem(
              label: l.whatsNew,
              onSelected: visible ? whatsNew : null,
            ),
          ],
        ),
      ],
      child: child,
    );
  }
}
