import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform.dart';
import '../core/settings.dart';
import '../core/version.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/vaelik_mark.dart';
import '../ui/vaelik_signature.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show keysFor;

/// The edition of the news [showWhatsNew] tells, seen once per person. A new
/// one goes last in [_editions] too, and its entries first in [newsItems].
const newsVersion = '0.5.0-beta.1.1';

/// Every edition there has been, oldest first, as `seenNews` keeps it: who
/// skipped some sees all that came after theirs. A release without news has
/// none, and the first two shared one.
const _editions = [
  '0.2',
  '0.2.0-beta.3',
  '0.3.0-beta.1',
  '0.3.0-beta.2',
  '0.3.0-beta.3',
  '0.3.0-beta.4',
  '0.3.1-beta.1',
  '0.3.1-beta.2',
  '0.3.1-beta.4',
  '0.3.1-beta.5',
  '0.3.1-beta.6',
  '0.3.1-beta.7',
  '0.3.3-beta.1',
  '0.3.4-beta.1',
  '0.4.0-beta.1',
  '0.4.0-beta.2',
  '0.4.0-beta.3',
  '0.4.0-beta.4',
  '0.4.0-beta.5',
  '0.4.0-beta.6',
  '0.4.0-beta.7',
  '0.4.0-beta.8',
  '0.4.0-beta.9',
  '0.4.0-beta.10',
  '0.5.0-beta.1',
  newsVersion,
];

@visibleForTesting
List<String> get newsEditions => _editions;

/// Who updated and has not seen this release's news yet.
bool shouldShowNews(Settings s) => s.welcomed && s.seenNews != newsVersion;

/// What came since the news this person saw, in one dialog. Marks it seen.
Future<void> showWhatsNew(
  BuildContext context,
  WidgetRef ref, {
  bool afterUpdate = false,
}) async {
  final seen = ref.read(settingsProvider).seenNews;
  ref
      .read(settingsProvider.notifier)
      .update((s) => s.copyWith(seenNews: newsVersion));
  await showDialog<void>(
    context: context,
    builder: (_) => _WhatsNew(seen: seen, afterUpdate: afterUpdate),
  );
}

/// One entry of the news.
@immutable
class NewsItem {
  const NewsItem(
    this.edition,
    this.icon,
    this.title,
    this.body, {
    this.here = true,
  });

  /// The one of [_editions] that brought it, or that wrote it anew.
  final String edition;
  final IconData icon;
  final String title;
  final String body;

  /// Whether this device has it.
  final bool here;
}

/// Every entry, the newest first.
@visibleForTesting
List<NewsItem> newsItems(AppLocalizations l) => [
  NewsItem(
    '0.5.0-beta.1.1',
    Icons.space_dashboard_outlined,
    l.vigiaNewsTitle,
    l.vigiaNewsBody,
    here: !Device.mobile,
  ),
  NewsItem(
    '0.5.0-beta.1',
    Icons.badge_outlined,
    l.newsNameTitle,
    l.newsNameBody,
  ),
  NewsItem('0.5.0-beta.1', Icons.auto_awesome, l.newsLogoTitle, l.newsLogoBody),
  // A phone has no `~/.ssh` of its own.
  NewsItem(
    '0.4.0-beta.10',
    Icons.fingerprint,
    l.newsKnownTitle,
    l.newsKnownBody,
    here: Device.userFiles,
  ),
  NewsItem(
    '0.4.0-beta.10',
    Icons.swap_horiz,
    l.newsTunnelRoomTitle,
    [
      l.newsTunnelRoomBody,
      if (Device.system == 'mac' && !Device.mobile) l.newsTunnelRoomMac,
    ].join(' '),
  ),
  NewsItem(
    '0.4.0-beta.10',
    Icons.keyboard_outlined,
    l.newsDialogTitle,
    l.newsDialogBody,
  ),
  NewsItem(
    '0.4.0-beta.10',
    Icons.key_outlined,
    l.newsAgentTitle,
    l.newsAgentBody,
    here: Device.system == 'win',
  ),
  NewsItem('0.4.0-beta.9', Icons.speed, l.newsNoWaitTitle, l.newsNoWaitBody),
  NewsItem(
    '0.4.0-beta.9',
    Icons.subject,
    l.newsHugeLogsTitle,
    l.newsHugeLogsBody,
  ),
  NewsItem(
    '0.4.0-beta.9',
    Icons.format_color_text,
    l.newsRulesTitle,
    l.newsRulesBody,
  ),
  NewsItem(
    '0.4.0-beta.8',
    Icons.view_sidebar_outlined,
    l.newsRoomTitle,
    // A phone has neither the «+» nor a terminal of its own.
    [
      l.newsRoomBody,
      if (Device.localTerminal) l.newsRoomLocal(AppShortcut.openLocal.label(l)),
    ].join(' '),
  ),
  NewsItem(
    '0.4.0-beta.8',
    Icons.wifi_tethering,
    l.newsReturnTitle,
    l.newsReturnBody,
  ),
  NewsItem(
    '0.4.0-beta.8',
    Icons.key_outlined,
    l.newsRsaTitle,
    l.newsRsaBody(l.legacyHostKeys),
  ),
  NewsItem(
    '0.4.0-beta.8',
    Icons.keyboard_outlined,
    l.newsScrollTitle,
    l.newsScrollBody(keysFor('⇧⇞', '${l.shiftPrefix}${l.keyBarPageUp}')),
    here: !touchFirst,
  ),
  NewsItem(
    '0.4.0-beta.8',
    Icons.subject,
    l.newsLogGapsTitle,
    l.newsLogGapsBody,
  ),
  NewsItem(
    '0.4.0-beta.7',
    Icons.sync,
    l.newsTransfersTitle,
    l.newsTransfersBody,
  ),
  NewsItem(
    '0.4.0-beta.7',
    Icons.folder_open_outlined,
    l.newsBigFoldersTitle,
    l.newsBigFoldersBody,
  ),
  NewsItem(
    '0.4.0-beta.7',
    Icons.keyboard_outlined,
    l.newsSftpKeysTitle,
    l.newsSftpKeysBody(keysFor('⌘⇧G', 'Ctrl+L')),
  ),
  NewsItem(
    '0.4.0-beta.7',
    Icons.file_download_outlined,
    l.newsReimportTitle,
    l.newsReimportBody,
  ),
  NewsItem('0.4.0-beta.7', Icons.tune, l.newsImportedTitle, l.newsImportedBody),
  NewsItem('0.4.0-beta.6', Icons.lock_clock, l.newsLockTitle, l.newsLockBody),
  NewsItem(
    '0.4.0-beta.6',
    Icons.password,
    l.newsPasswordTitle,
    l.newsPasswordBody,
  ),
  NewsItem(
    '0.4.0-beta.6',
    Icons.save_outlined,
    l.newsKitCopyTitle,
    l.newsKitCopyBody,
  ),
  NewsItem(
    '0.4.0-beta.6',
    Icons.fact_check_outlined,
    l.newsKitTitle,
    l.newsKitBody,
  ),
  NewsItem(
    '0.4.0-beta.6',
    Icons.key_outlined,
    l.newsStoredKeysTitle,
    l.newsStoredKeysBody,
  ),
  NewsItem(
    '0.4.0-beta.5',
    Icons.swap_horiz,
    l.newsTunnelScopeTitle,
    l.newsTunnelScopeBody,
  ),
  NewsItem(
    '0.4.0-beta.5',
    Icons.healing,
    l.newsDamagedTitle,
    l.newsDamagedBody,
  ),
  NewsItem(
    '0.4.0-beta.5',
    Icons.folder_outlined,
    l.newsCopiesTitle,
    l.newsCopiesBody,
  ),
  NewsItem(
    '0.4.0-beta.5',
    Icons.wifi_tethering,
    l.newsAwaitTitle,
    l.newsAwaitBody,
  ),
  NewsItem('0.4.0-beta.4', Icons.terminal, l.newsScreenTitle, l.newsScreenBody),
  NewsItem(
    '0.4.0-beta.3',
    Icons.desktop_windows,
    l.newsDesktopTitle,
    l.newsDesktopBody,
  ),
  NewsItem(
    '0.4.0-beta.2',
    Icons.lock_outline,
    l.newsVaultTitle,
    l.newsVaultBody,
  ),
  NewsItem(
    '0.4.0-beta.1',
    Icons.restore,
    l.newsRecoveryTitle,
    l.newsRecoveryBody,
  ),
  NewsItem('0.3.4-beta.1', Icons.cable, l.newsLinesTitle, l.newsLinesBody),
  NewsItem(
    '0.3.4-beta.1',
    Icons.wifi_tethering,
    l.newsMoshTitle,
    l.newsMoshBody,
  ),
  NewsItem(
    '0.3.4-beta.1',
    Icons.usb,
    l.newsSecurityKeysTitle,
    l.newsSecurityKeysBody,
  ),
  NewsItem('0.3.4-beta.1', Icons.tune, l.newsTerminalTitle, l.newsTerminalBody),
  NewsItem(
    '0.3.4-beta.1',
    Icons.keyboard_tab,
    l.newsSuggestTitle,
    l.newsSuggestBody,
  ),
  NewsItem(
    '0.3.4-beta.1',
    Icons.grid_view,
    l.newsManyHostsTitle,
    l.newsManyHostsBody,
  ),
  NewsItem(
    '0.3.3-beta.1',
    Icons.subject,
    l.newsLogsTitle,
    l.newsLogsBody(AppShortcut.logs.label(l)),
  ),
  NewsItem(
    '0.3.1-beta.7',
    Icons.dns_outlined,
    l.newsSystemTitle2,
    l.newsSystemBody2,
  ),
  NewsItem(
    '0.3.1-beta.5',
    Icons.palette_outlined,
    l.newsMoreThemesTitle,
    l.newsMoreThemesBody,
  ),
  NewsItem(
    '0.3.1-beta.4',
    Icons.dns_outlined,
    l.newsSidebarTitle,
    l.newsSidebarBody(AppShortcut.hosts.label(l)),
  ),
  NewsItem(
    '0.3.1-beta.2',
    Icons.vertical_split_outlined,
    l.newsPanesTitle2,
    l.newsPanesBody2(
      keysFor(AppShortcut.equalizePanes.label(l), l.paneOptions),
    ),
  ),
  NewsItem(
    '0.3.1-beta.1',
    Icons.label_important_outline,
    l.newsEnvTitle,
    l.newsEnvBody,
  ),
  NewsItem(
    '0.3.1-beta.1',
    Icons.star_outline_rounded,
    l.newsFavoritesTitle,
    l.newsFavoritesBody,
  ),
  NewsItem(
    '0.3.0-beta.4',
    Icons.edit_note,
    l.newsEditorTitle,
    l.newsEditorBody,
  ),
  NewsItem(
    '0.3.0-beta.4',
    Icons.home_outlined,
    l.newsStartTitle,
    l.newsStartBody,
  ),
  NewsItem(
    '0.3.0-beta.4',
    Icons.keyboard_outlined,
    l.newsShortcutsTitle,
    l.newsShortcutsBody(AppShortcut.shortcuts.label(l)),
  ),
  NewsItem(
    '0.3.0-beta.4',
    Icons.route_outlined,
    l.newsHopsTitle,
    l.newsHopsBody,
  ),
  NewsItem(
    '0.3.0-beta.3',
    Icons.view_sidebar_outlined,
    l.newsFocusTitle,
    l.newsFocusBody(AppShortcut.toggleSidebar.label(l)),
  ),
  NewsItem(
    '0.3.0-beta.3',
    Icons.keyboard_command_key,
    l.newsSearchTitle,
    l.newsSearchBody(AppShortcut.palette.label(l)),
  ),
  NewsItem(
    '0.3.0-beta.3',
    Icons.network_ping,
    l.newsLatencyTitle,
    l.newsLatencyBody,
  ),
  NewsItem(
    '0.3.0-beta.2',
    Icons.wifi_tethering,
    l.newsConnectionTitle,
    l.newsConnectionBody,
  ),
  NewsItem(
    '0.3.0-beta.1',
    Icons.history,
    l.newsPaletteTitle,
    l.newsPaletteBody(AppShortcut.palette.label(l)),
  ),
  NewsItem(
    '0.3.0-beta.1',
    Icons.dashboard_outlined,
    l.newsWorkspacesTitle,
    l.newsWorkspacesBody,
  ),
  NewsItem('0.3.0-beta.1', Icons.key_outlined, l.newsKeysTitle, l.newsKeysBody),
  NewsItem(
    '0.2.0-beta.3',
    Icons.file_download_outlined,
    l.newsImportTitle,
    l.newsImportBody,
  ),
  NewsItem(
    '0.2.0-beta.3',
    Icons.vertical_split_outlined,
    l.newsPanesTitle,
    l.newsPanesBody(
      AppShortcut.splitRight.label(l),
      AppShortcut.broadcast.label(l),
    ),
  ),
  NewsItem(
    '0.2',
    Icons.visibility_outlined,
    l.newsThemesTitle,
    l.newsThemesBody,
  ),
  NewsItem(
    '0.2',
    Icons.folder_outlined,
    l.newsSftpTitle,
    l.newsSftpBody(AppShortcut.openSftp.label(l)),
  ),
  NewsItem('0.2', Icons.swap_horiz, l.newsTunnelsTitle, l.newsTunnelsBody),
  NewsItem(
    '0.2',
    Icons.badge_outlined,
    l.newsIdentitiesTitle,
    l.newsIdentitiesBody,
  ),
  NewsItem(
    '0.2',
    Icons.terminal,
    l.newsSnippetsTitle,
    l.newsSnippetsBody(AppShortcut.snippets.label(l)),
  ),
];

class _WhatsNew extends StatefulWidget {
  const _WhatsNew({required this.seen, required this.afterUpdate});

  final bool afterUpdate;

  /// The edition this person had seen; empty for none.
  final String seen;

  @override
  State<_WhatsNew> createState() => _WhatsNewState();
}

class _WhatsNewState extends State<_WhatsNew> {
  /// The older ones too.
  bool _all = false;

  /// Whether an entry came after what this person saw. An edition that is
  /// not known, as a later version's, leaves only the last one.
  bool _fresh(NewsItem item) {
    final seen = widget.seen;
    if (seen.isEmpty) return true;
    return _editions.contains(seen)
        ? _editions.indexOf(item.edition) > _editions.indexOf(seen)
        : item.edition == newsVersion;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final desktop = Vigia.of(context);
    final items = [
      for (final item in newsItems(l))
        if (item.here) item,
    ];
    final fresh = items.where(_fresh).toList();
    // On desktop present this release and put previous
    // editions behind an explicit history action, even after a long gap.
    final first = !desktop && fresh.isNotEmpty
        ? fresh
        : [
            for (final item in items)
              if (item.edition == items.first.edition) item,
          ];
    final earlier = [
      for (final item in items)
        if (!first.contains(item)) item,
    ];
    final body = SingleChildScrollView(
      padding: desktop
          ? const EdgeInsets.symmetric(vertical: OwSpace.s10)
          : EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desktop) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: VaelikSignature(),
            ),
            const SizedBox(height: OwSpace.s5),
            Text(
              l.vigiaBuild(appVersion, packageBuild),
              style: TextStyle(color: c.textMuted, fontSize: OwText.body),
            ),
            const SizedBox(height: OwSpace.s8),
          ] else ...[
            Text(l.whatsNewIntro, style: TextStyle(color: c.textMuted)),
            const SizedBox(height: 8),
          ],
          for (final item in first)
            _entry(context, item, fresh: fresh.isNotEmpty),
          if (_all)
            for (final item in earlier)
              _entry(context, item, fresh: desktop && _fresh(item))
          else if (earlier.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: OwSpace.s5),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('news.all'),
                  onPressed: () => setState(() => _all = true),
                  child: Text(desktop ? l.vigiaNewsOlder : l.whatsNewAll),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.only(top: OwSpace.s5),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.border)),
            ),
            child: Text(
              desktop ? l.vigiaNewsReport : l.whatsNewReport,
              style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
            ),
          ),
        ],
      ),
    );
    final actions = <Widget>[
      FilledButton(
        key: const ValueKey('news.start'),
        autofocus: true,
        style: desktop
            ? FilledButton.styleFrom(
                minimumSize: const Size(120, 40),
                visualDensity: VisualDensity.standard,
              )
            : null,
        onPressed: () => Navigator.pop(context),
        child: Text(desktop && !widget.afterUpdate ? l.close : l.startAction),
      ),
    ];
    if (desktop) {
      return VigiaDialog(
        icon: Glyph.sparkles,
        title: l.whatsNew,
        width: 624,
        body: body,
        actions: actions,
        showClose: true,
      );
    }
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
      content: SizedBox(width: 560, child: body),
      actions: actions,
    );
  }

  Widget _entry(BuildContext context, NewsItem item, {required bool fresh}) {
    final ow = context.ow;
    final c = ow.colors;
    return Container(
      padding: EdgeInsets.symmetric(
        vertical: Vigia.of(context) ? OwSpace.s8 : OwSpace.s5,
      ),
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
            child: Icon(item.icon, size: 16, color: c.accentText),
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
                        item.title,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (fresh) ...[
                      const SizedBox(width: 8),
                      Pill(context.l10n.newsFresh),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  item.body,
                  style: TextStyle(
                    fontSize: Vigia.of(context) ? OwText.body : OwText.small,
                    color: c.textMuted,
                    height: Vigia.of(context) ? 1.45 : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
