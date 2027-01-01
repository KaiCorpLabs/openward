import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform.dart';
import '../core/settings.dart';
import '../core/version.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import '../ui/vaelik_mark.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show keysFor;

/// The edition of the news [showWhatsNew] tells, seen once per person. A
/// new one shows them again to who saw an earlier one: 0.2.0-beta.2 added
/// the importers, 0.2.0-beta.3 dragging tabs and panes, 0.3.0-beta.1 the
/// palette and history, workspaces, keys and CSV files, 0.3.0-beta.2 the
/// connection that notices a server gone and the persistent session,
/// 0.3.0-beta.3 the sidebar that folds, ⌘K for everything and the latency
/// in sight, 0.3.0-beta.4 the lighter editor, the start page, the
/// shortcuts sheet and each hop's latency, 0.3.1-beta.1 the environment,
/// the system and the favorites, 0.3.1-beta.2 panes that are handled
/// without guessing, 0.3.1-beta.4 the hosts on their page and the sidebar
/// for every day, 0.3.1-beta.5 seven more theme families, 0.3.1-beta.6 the
/// new logo, 0.3.1-beta.7 each server's system by its logo, 0.3.3-beta.1
/// the session logs, 0.3.4-beta.1 Telnet and serial ports, Mosh, security
/// keys, the terminal's options, suggestions, and snippets on several hosts,
/// 0.4.0-beta.5 where each tunnel listens, damaged records set aside, copies
/// that say what they left out and reconnecting with the vault locked,
/// 0.4.0-beta.6 editors that outlive a lock, a password any keyboard opens (in
/// vaults earlier versions do not), backups only the kit opens, the kit's sheet
/// and stored keys, 0.4.0-beta.7 copies that go on after a cut, huge folders,
/// SFTP from the keyboard and importing again, 0.4.0-beta.8 the library that
/// folds, everything back after a cut, RSA without SHA-1, the history from the
/// keyboard and logs that say what they lack, 0.4.0-beta.9 a window that does
/// not wait, huge logs and highlighting rules with a limit, 0.4.0-beta.10
/// changed keys that do not look new, tunnels that wait for room, a dialog
/// that keeps the keyboard and the agent of Windows, 0.5.0-beta.1 the name
/// and its logo.
const newsVersion = '0.5.0-beta.1';

/// Who updated and has not seen this release's news yet.
bool shouldShowNews(Settings s) => s.welcomed && s.seenNews != newsVersion;

/// What this release brings, in one dialog. Marks it seen.
Future<void> showWhatsNew(BuildContext context, WidgetRef ref) async {
  ref
      .read(settingsProvider.notifier)
      .update((s) => s.copyWith(seenNews: newsVersion));
  await showDialog<void>(context: context, builder: (_) => const _WhatsNew());
}

class _WhatsNew extends StatelessWidget {
  const _WhatsNew();

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    // Marked new: what came after who saw the news before.
    final items = [
      (Icons.badge_outlined, l.newsNameTitle, l.newsNameBody, true),
      (Icons.auto_awesome, l.newsLogoTitle, l.newsLogoBody, true),
      // A phone has no `~/.ssh` of its own.
      if (Device.userFiles)
        (Icons.fingerprint, l.newsKnownTitle, l.newsKnownBody, false),
      (
        Icons.swap_horiz,
        l.newsTunnelRoomTitle,
        [
          l.newsTunnelRoomBody,
          if (Device.system == 'mac' && !Device.mobile) l.newsTunnelRoomMac,
        ].join(' '),
        false,
      ),
      (Icons.keyboard_outlined, l.newsDialogTitle, l.newsDialogBody, false),
      if (Device.system == 'win')
        (Icons.key_outlined, l.newsAgentTitle, l.newsAgentBody, false),
      (Icons.speed, l.newsNoWaitTitle, l.newsNoWaitBody, false),
      (Icons.subject, l.newsHugeLogsTitle, l.newsHugeLogsBody, false),
      (Icons.format_color_text, l.newsRulesTitle, l.newsRulesBody, false),
      (
        Icons.view_sidebar_outlined,
        l.newsRoomTitle,
        // A phone has neither the «+» nor a terminal of its own.
        [
          l.newsRoomBody,
          if (Device.localTerminal)
            l.newsRoomLocal(AppShortcut.openLocal.label(l)),
        ].join(' '),
        false,
      ),
      (Icons.wifi_tethering, l.newsReturnTitle, l.newsReturnBody, false),
      (
        Icons.key_outlined,
        l.newsRsaTitle,
        l.newsRsaBody(l.legacyHostKeys),
        false,
      ),
      if (!touchFirst)
        (
          Icons.keyboard_outlined,
          l.newsScrollTitle,
          l.newsScrollBody(keysFor('⇧⇞', '${l.shiftPrefix}${l.keyBarPageUp}')),
          false,
        ),
      (Icons.subject, l.newsLogGapsTitle, l.newsLogGapsBody, false),
      (Icons.sync, l.newsTransfersTitle, l.newsTransfersBody, false),
      (
        Icons.folder_open_outlined,
        l.newsBigFoldersTitle,
        l.newsBigFoldersBody,
        false,
      ),
      (
        Icons.keyboard_outlined,
        l.newsSftpKeysTitle,
        l.newsSftpKeysBody(keysFor('⌘⇧G', 'Ctrl+L')),
        false,
      ),
      (
        Icons.file_download_outlined,
        l.newsReimportTitle,
        l.newsReimportBody,
        false,
      ),
      (Icons.tune, l.newsImportedTitle, l.newsImportedBody, false),
      (Icons.lock_clock, l.newsLockTitle, l.newsLockBody, false),
      (Icons.password, l.newsPasswordTitle, l.newsPasswordBody, false),
      (Icons.save_outlined, l.newsKitCopyTitle, l.newsKitCopyBody, false),
      (Icons.fact_check_outlined, l.newsKitTitle, l.newsKitBody, false),
      (Icons.key_outlined, l.newsStoredKeysTitle, l.newsStoredKeysBody, false),
      (Icons.swap_horiz, l.newsTunnelScopeTitle, l.newsTunnelScopeBody, false),
      (Icons.healing, l.newsDamagedTitle, l.newsDamagedBody, false),
      (Icons.folder_outlined, l.newsCopiesTitle, l.newsCopiesBody, false),
      (Icons.wifi_tethering, l.newsAwaitTitle, l.newsAwaitBody, false),
      (Icons.terminal, l.newsScreenTitle, l.newsScreenBody, false),
      (Icons.desktop_windows, l.newsDesktopTitle, l.newsDesktopBody, false),
      (Icons.lock_outline, l.newsVaultTitle, l.newsVaultBody, false),
      (Icons.restore, l.newsRecoveryTitle, l.newsRecoveryBody, false),
      (Icons.cable, l.newsLinesTitle, l.newsLinesBody, false),
      (Icons.wifi_tethering, l.newsMoshTitle, l.newsMoshBody, false),
      (Icons.usb, l.newsSecurityKeysTitle, l.newsSecurityKeysBody, false),
      (Icons.tune, l.newsTerminalTitle, l.newsTerminalBody, false),
      (Icons.keyboard_tab, l.newsSuggestTitle, l.newsSuggestBody, false),
      (Icons.grid_view, l.newsManyHostsTitle, l.newsManyHostsBody, false),
      (
        Icons.subject,
        l.newsLogsTitle,
        l.newsLogsBody(AppShortcut.logs.label(l)),
        false,
      ),
      (Icons.dns_outlined, l.newsSystemTitle2, l.newsSystemBody2, false),
      (
        Icons.palette_outlined,
        l.newsMoreThemesTitle,
        l.newsMoreThemesBody,
        false,
      ),
      (
        Icons.dns_outlined,
        l.newsSidebarTitle,
        l.newsSidebarBody(AppShortcut.hosts.label(l)),
        false,
      ),
      (
        Icons.vertical_split_outlined,
        l.newsPanesTitle2,
        l.newsPanesBody2(
          keysFor(AppShortcut.equalizePanes.label(l), l.paneOptions),
        ),
        false,
      ),
      (Icons.label_important_outline, l.newsEnvTitle, l.newsEnvBody, false),
      (
        Icons.star_outline_rounded,
        l.newsFavoritesTitle,
        l.newsFavoritesBody,
        false,
      ),
      (Icons.edit_note, l.newsEditorTitle, l.newsEditorBody, false),
      (Icons.home_outlined, l.newsStartTitle, l.newsStartBody, false),
      (
        Icons.keyboard_outlined,
        l.newsShortcutsTitle,
        l.newsShortcutsBody(AppShortcut.shortcuts.label(l)),
        false,
      ),
      (Icons.route_outlined, l.newsHopsTitle, l.newsHopsBody, false),
      (
        Icons.view_sidebar_outlined,
        l.newsFocusTitle,
        l.newsFocusBody(AppShortcut.toggleSidebar.label(l)),
        false,
      ),
      (
        Icons.keyboard_command_key,
        l.newsSearchTitle,
        l.newsSearchBody(AppShortcut.palette.label(l)),
        false,
      ),
      (Icons.network_ping, l.newsLatencyTitle, l.newsLatencyBody, false),
      (
        Icons.wifi_tethering,
        l.newsConnectionTitle,
        l.newsConnectionBody,
        false,
      ),
      (
        Icons.history,
        l.newsPaletteTitle,
        l.newsPaletteBody(AppShortcut.palette.label(l)),
        false,
      ),
      (
        Icons.dashboard_outlined,
        l.newsWorkspacesTitle,
        l.newsWorkspacesBody,
        false,
      ),
      (Icons.key_outlined, l.newsKeysTitle, l.newsKeysBody, false),
      (
        Icons.file_download_outlined,
        l.newsImportTitle,
        l.newsImportBody,
        false,
      ),
      (Icons.visibility_outlined, l.newsThemesTitle, l.newsThemesBody, false),
      (
        Icons.vertical_split_outlined,
        l.newsPanesTitle,
        l.newsPanesBody(
          AppShortcut.splitRight.label(l),
          AppShortcut.broadcast.label(l),
        ),
        false,
      ),
      (
        Icons.folder_outlined,
        l.newsSftpTitle,
        l.newsSftpBody(AppShortcut.openSftp.label(l)),
        false,
      ),
      (Icons.swap_horiz, l.newsTunnelsTitle, l.newsTunnelsBody, false),
      (
        Icons.badge_outlined,
        l.newsIdentitiesTitle,
        l.newsIdentitiesBody,
        false,
      ),
      (
        Icons.terminal,
        l.newsSnippetsTitle,
        l.newsSnippetsBody(AppShortcut.snippets.label(l)),
        false,
      ),
    ];
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(
        OwSpace.s12,
        OwSpace.s10,
        OwSpace.s12,
        0,
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const VaelikMark(size: 18),
              const SizedBox(width: 8),
              Text(
                'Vaelik $appVersion',
                style: TextStyle(
                  fontSize: OwText.small,
                  fontWeight: FontWeight.w600,
                  color: c.accentText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Semantics(header: true, child: Text(l.whatsNew)),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l.whatsNewIntro, style: TextStyle(color: c.textMuted)),
              const SizedBox(height: 8),
              for (final (icon, title, body, fresh) in items)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: OwSpace.s5),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.border)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(ow.shape.radius),
                        ),
                        child: Icon(icon, size: 16, color: c.accentText),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (fresh) ...[
                                  const SizedBox(width: 8),
                                  Pill(l.newsFresh),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              body,
                              style: TextStyle(
                                fontSize: OwText.small,
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                padding: const EdgeInsets.only(top: OwSpace.s5),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.border)),
                ),
                child: Text(
                  l.whatsNewReport,
                  style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('news.start'),
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(l.startAction),
        ),
      ],
    );
  }
}
