import '../core/library.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../ui/vigia_host.dart';
import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_destination.dart';
import '../ui/widgets.dart';
import '../workspaces/workspaces_page.dart';
import 'close_guard.dart' as guard;
import 'drag.dart';
import 'session_navigation.dart';
import 'tabs.dart';

class SessionsPage extends ConsumerWidget {
  const SessionsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final state = ref.watch(tabsProvider);
    final tabs = ref.read(tabsProvider.notifier);
    final all = openDestinations(state).toList();
    return ColoredBox(
      color: c.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          return ListView(
            padding: vigiaPagePadding(box.maxWidth),
            children: [
              VigiaHeading(
                l.vigiaSessions,
                action: Wrap(
                  spacing: OwSpace.s4,
                  runSpacing: OwSpace.s4,
                  children: [
                    if (all.isNotEmpty)
                      VigiaButton(
                        l.saveWorkspaceTitle,
                        icon: Glyph.layoutGrid,
                        onPressed: () => saveWorkspaceDialog(context, ref),
                      ),
                    VigiaButton(
                      l.localTerminal,
                      icon: Glyph.squareTerminal,
                      tone: VigiaTone.primary,
                      onPressed: tabs.openLocal,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: OwSpace.s12),
              if (all.isEmpty) ...[
                const SizedBox(height: OwSpace.s12),
                const Center(child: VigiaPortrait(height: 110, compass: true)),
                Text(
                  l.vigiaNoSessions,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.text,
                    fontWeight: OwWeight.strong,
                    fontSize: OwText.page,
                  ),
                ),
                const SizedBox(height: OwSpace.s4),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Text(
                      l.vigiaNoSessionsBody,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.textMuted, height: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: OwSpace.s8),
                Center(
                  child: VigiaButton(
                    l.vigiaViewHosts,
                    icon: Glyph.server,
                    onPressed: () => tabs.openPage(PageKind.hosts),
                  ),
                ),
              ] else ...[
                Text(
                  l.workspaceSessions(all.length),
                  style: TextStyle(color: c.textSubtle),
                ),
                const SizedBox(height: OwSpace.s6),
                for (final target in all)
                  _SessionRow(
                    key: ObjectKey(target.connection),
                    target: target,
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _SessionRow extends ConsumerWidget {
  const _SessionRow({super.key, required this.target});
  final OpenDestination target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final tab = target.tab;
    final connection = target.connection;
    final id = connection.hostId;
    final host = id == null
        ? null
        : ref.watch(libraryProvider.select((s) => s.host(id)));
    final split = tab is SessionTab && tab.panes.isSplit;
    final files = tab is SftpTab;
    void resume() => resumeDestination(ref, connection);
    return Padding(
      padding: const EdgeInsets.only(bottom: OwSpace.s5),
      child: ListenableBuilder(
        listenable: tab is SessionTab
            ? Listenable.merge([tab.panes, ...tab.panes.controllers])
            : connection,
        builder: (context, _) {
          final title = tab is SessionTab
              ? paneNames(
                      tab.panes,
                      (p) => paneTitle(context, p),
                    )[target.pane] ??
                    connection.label
              : l.sftpTabTitle(connection.label);
          final subtitle = liveDestination(l, connection, host);
          final phase = connectionStateLabel(l, connection);
          return VigiaTile(
            tooltip: '$title · $subtitle · $phase',
            onTap: resume,
            color: c.raised,
            border: c.border,
            radius: ow.shape.radiusLarge,
            padding: const EdgeInsets.all(OwSpace.s6),
            child: LayoutBuilder(
              builder: (context, box) {
                final wide =
                    box.maxWidth >
                    610 * MediaQuery.textScalerOf(context).scale(1);
                final status = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDot(desktopStatus(connection)),
                    const SizedBox(width: OwSpace.s3),
                    Flexible(
                      child: Text(
                        phase,
                        style: TextStyle(
                          color: c.textMuted,
                          fontSize: OwText.small,
                        ),
                      ),
                    ),
                  ],
                );
                return Row(
                  children: [
                    if (box.maxWidth > 260) ...[
                      if (host != null)
                        HostPortrait(host)
                      else
                        Container(
                          width: 46,
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.sunken,
                            borderRadius: BorderRadius.circular(ow.shape.row),
                          ),
                          child: VigiaIcon(
                            files ? Glyph.folder : Glyph.squareTerminal,
                            color: c.accentText,
                          ),
                        ),
                      const SizedBox(width: OwSpace.s7),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (split) ...[
                                VigiaIcon(
                                  Glyph.columns2,
                                  size: OwIcon.normal,
                                  color: c.textMuted,
                                ),
                                const SizedBox(width: OwSpace.s3),
                              ],
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.text,
                                    fontSize: OwText.label,
                                    fontWeight: OwWeight.strong,
                                  ),
                                ),
                              ),
                              if (wide && host?.environment != null) ...[
                                const SizedBox(width: OwSpace.s4),
                                Flexible(
                                  child: EnvironmentName(host!.environment!),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: OwSpace.s2),
                          VigiaDestination(
                            subtitle,
                            tooltip: false,
                            style: TextStyle(
                              color: c.textMuted,
                              fontSize: OwText.small,
                              fontFamily: ow.fonts.mono,
                            ),
                          ),
                          if (!wide) ...[
                            const SizedBox(height: OwSpace.s2),
                            if (host?.environment != null)
                              EnvironmentName(host!.environment!, plain: true),
                            status,
                          ],
                        ],
                      ),
                    ),
                    if (wide) ...[
                      const SizedBox(width: OwSpace.s6),
                      status,
                      const SizedBox(width: OwSpace.s12),
                    ],
                    if (box.maxWidth > 320)
                      VigiaAction(
                        Glyph.arrowUpRight,
                        connection.phase == Phase.closed
                            ? l.vigiaOpenTab
                            : l.resume,
                        color: c.accentText,
                        onPressed: resume,
                      ),
                    VigiaAction(
                      Glyph.x,
                      split ? l.closePane : l.closeTab,
                      onPressed: () async {
                        if (split) {
                          await guard.closePane(context, tab, target.pane!);
                        } else {
                          await guard.closeTabs(context, [tab]);
                        }
                      },
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}
