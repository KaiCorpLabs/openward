import '../core/vault_state.dart';
import '../tabs/settings_navigation.dart';
import '../core/library.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../history/history.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/security.dart';
import '../tabs/session_navigation.dart';
import '../tabs/tabs.dart';
import '../ui/tokens.dart';
import '../ui/vaelik_mark.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import 'chrome.dart';
import 'shortcut_table.dart';
import 'shortcuts.dart';
import 'sidebar_state.dart';
import 'vigia_nav_scroll.dart';

/// Desktop navigation always goes through the existing tab model. A page
/// opens once, Start leaves tabs intact, and peeking never takes focus.
class VigiaSidebar extends ConsumerStatefulWidget {
  const VigiaSidebar({super.key, this.overWindow = false});
  final bool overWindow;

  @override
  ConsumerState<VigiaSidebar> createState() => _VigiaSidebarState();
}

class _VigiaSidebarState extends ConsumerState<VigiaSidebar> {
  final _items = {for (final page in PageKind.values) page: GlobalKey()};
  bool _showKeys = false;
  PageKind? _collapsed;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final n = ref.watch(libraryProvider.select((s) => s.hosts.length));
    final state = ref.watch(tabsProvider);
    final selected = switch (state.current) {
      PageTab(:final page) => page,
      SessionTab() || SftpTab() => PageKind.sessions,
      null => null,
    };
    final sessions = openDestinations(state).length;
    final tabs = ref.read(tabsProvider.notifier);
    final canLock = ref.watch(
      securityProvider.select(
        (s) => s.phase == VaultPhase.unlocked || s.phase == VaultPhase.changing,
      ),
    );
    final childSelected =
        selected == PageKind.knownHosts || selected == PageKind.identities;
    final showKeys = _showKeys || (childSelected && _collapsed != selected);
    final middle = switch (selected) {
      PageKind.log => PageKind.logs,
      PageKind.knownHosts ||
      PageKind.identities when !showKeys => PageKind.keys,
      PageKind.hosts || PageKind.settings || null => null,
      _ => selected,
    };
    ref.listen(tabsProvider.select((state) => state.current), (_, next) {
      // Collapsing a branch is not a page change. A keyboard shortcut to
      // one of its children should reveal it again.
      _collapsed = null;
    });

    return ColoredBox(
      color: c.window,
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final enlarged = scale > 1.35;
          final short = box.maxHeight < 680;
          final dense = box.maxHeight < 590;
          final line = enlarged
              ? OwSpace.s24
              : dense
              ? OwSpace.s16
              : short
              ? OwSpace.s18
              : 40.0;
          final inset = short ? OwSpace.s5 : OwSpace.s6;
          Widget item(
            Glyph icon,
            String label,
            PageKind? page, {
            int? count,
            bool secondary = false,
            Widget? end,
          }) {
            final active =
                page == selected ||
                (page == PageKind.keys && childSelected && !showKeys) ||
                (page == PageKind.logs && selected == PageKind.log);
            final ink = active ? c.accentText : c.textMuted;
            return Padding(
              key: _items[page],
              padding: const EdgeInsets.only(bottom: OwSpace.s1),
              child: VigiaTile(
                key: ValueKey('vigia.nav.${page?.name ?? "start"}'),
                radius: ow.shape.radius,
                onTap: () {
                  ref.read(sidebarProvider.notifier).setPeek(false);
                  if (page == null) {
                    tabs.showStart();
                  } else {
                    tabs.openPage(page);
                  }
                },
                selected: active,
                tooltip: label,
                padding: EdgeInsets.only(
                  left: secondary
                      ? (enlarged ? OwSpace.s8 : OwSpace.s12)
                      : OwSpace.s6,
                  right: end != null
                      ? OwSpace.s1
                      : enlarged
                      ? OwSpace.s3
                      : OwSpace.s6,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: line),
                  child: Row(
                    children: [
                      VigiaIcon(
                        icon,
                        size: secondary ? OwIcon.normal : OwIcon.large,
                        color: ink,
                      ),
                      SizedBox(width: enlarged ? OwSpace.s4 : OwSpace.s6),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: enlarged ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: secondary ? OwText.body : OwText.lead,
                            color: ink,
                            fontWeight: active
                                ? OwWeight.strong
                                : OwWeight.medium,
                          ),
                        ),
                      ),
                      if (count != null && count > 0)
                        Text(
                          '$count',
                          style: TextStyle(
                            color: active ? c.accentText : c.textSubtle,
                            fontSize: OwText.small,
                            fontFamily: ow.fonts.mono,
                          ),
                        ),
                      ?end,
                    ],
                  ),
                ),
              ),
            );
          }

          Widget group(String label) => Padding(
            padding: EdgeInsets.fromLTRB(
              OwSpace.s6,
              short ? OwSpace.s4 : OwSpace.s12,
              0,
              OwSpace.s4,
            ),
            child: Semantics(
              header: true,
              child: Text(
                enlarged ? label : label.toUpperCase(),
                maxLines: enlarged ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: OwText.small,
                  fontWeight: OwWeight.medium,
                  letterSpacing: enlarged ? .15 : 1.25,
                  color: c.textSubtle,
                ),
              ),
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: topBarHeight,
                child: Row(
                  children: [
                    const Expanded(child: WindowDragArea()),
                    VigiaAction(
                      widget.overWindow ? Glyph.panelLeftOpen : Glyph.panelLeft,
                      withKeys(
                        widget.overWindow ? l.pinSidebar : l.foldSidebar,
                        AppShortcut.toggleSidebar.label(l),
                      ),
                      key: ValueKey(
                        widget.overWindow ? 'sidebar.pin' : 'sidebar.fold',
                      ),
                      onPressed: ref.read(sidebarProvider.notifier).toggle,
                    ),
                    const SizedBox(width: OwSpace.s6),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!dense)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          OwSpace.s5,
                          short ? OwSpace.s6 : OwSpace.s18,
                          OwSpace.s5,
                          short ? OwSpace.s2 : OwSpace.s4,
                        ),
                        child: const Align(
                          alignment: Alignment.centerLeft,
                          child: VigiaWordmark(),
                        ),
                      ),
                    group(l.library),
                    item(Glyph.house, l.startTitle, null),
                    item(Glyph.server, l.hosts, PageKind.hosts, count: n),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!short)
                      const Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 160,
                        child: VigiaFoothills(),
                      ),
                    VigiaNavScroll(
                      key: const ValueKey('vigia.nav.scroll'),
                      reveal: _items[middle],
                      builder: (controller) => SingleChildScrollView(
                        primary: false,
                        controller: controller,
                        padding: EdgeInsets.symmetric(horizontal: inset),
                        child: FocusTraversalGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              item(
                                Glyph.panelsTopLeft,
                                l.vigiaSessions,
                                PageKind.sessions,
                                count: sessions,
                              ),
                              item(
                                Glyph.layoutGrid,
                                l.vigiaSpaces,
                                PageKind.workspaces,
                              ),
                              group(l.vigiaTools),
                              item(
                                Glyph.waypoints,
                                l.tunnels,
                                PageKind.tunnels,
                              ),
                              item(
                                Glyph.keyRound,
                                l.keys,
                                PageKind.keys,
                                end: VigiaAction(
                                  showKeys
                                      ? Glyph.chevronUp
                                      : Glyph.chevronDown,
                                  '${l.identities} · ${l.knownHosts}',
                                  iconSize: OwIcon.small,
                                  key: const ValueKey('vigia.keys.expand'),
                                  onPressed: () => setState(() {
                                    _showKeys = !showKeys;
                                    _collapsed = showKeys && childSelected
                                        ? selected
                                        : null;
                                  }),
                                ),
                              ),
                              if (showKeys) ...[
                                item(
                                  Glyph.userRound,
                                  l.identities,
                                  PageKind.identities,
                                  secondary: true,
                                ),
                                item(
                                  Glyph.shieldCheck,
                                  l.knownHosts,
                                  PageKind.knownHosts,
                                  secondary: true,
                                ),
                              ],
                              item(
                                Glyph.squareTerminal,
                                l.snippets,
                                PageKind.snippets,
                              ),
                              item(Glyph.history, l.logs, PageKind.logs),
                              const SizedBox(height: OwSpace.s4),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: inset,
                  vertical: short ? OwSpace.s2 : OwSpace.s5,
                ),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.border)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: item(
                        Glyph.settings2,
                        l.settings,
                        PageKind.settings,
                      ),
                    ),
                    VigiaAction(
                      canLock ? Glyph.lockKeyhole : Glyph.lockKeyholeOpen,
                      canLock
                          ? withKeys(
                              l.vaultLock,
                              AppShortcut.lockVault.label(l),
                            )
                          : l.vigiaProtect,
                      key: const ValueKey('vigia.lock'),
                      onPressed: () {
                        if (!canLock) {
                          openSettings(ref, SettingsSection.security);
                          return;
                        }
                        ref.read(historyProvider.notifier).flush();
                        unawaited(ref.read(securityProvider.notifier).lock());
                      },
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class VigiaWordmark extends StatelessWidget {
  const VigiaWordmark({super.key});

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const VaelikMark(size: 32),
        const SizedBox(width: OwSpace.s2),
        Text(
          'Vaelik',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: 'Instrument Sans',
            fontWeight: OwWeight.strong,
            letterSpacing: -1,
            fontSize: OwText.wordmark,
            height: 1.1,
            color: context.ow.colors.text,
          ),
        ),
      ],
    ),
  );
}
