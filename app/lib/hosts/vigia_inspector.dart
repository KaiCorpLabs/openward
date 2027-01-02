import '../core/library.dart';
import '../ui/notices.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../home/recent.dart';
import '../identities/identities.dart';
import '../l10n/l10n.dart';
import '../core/format.dart' show agoText;
import '../src/rust/api/vault.dart';
import '../tabs/session_navigation.dart';
import '../tabs/tabs.dart';
import '../ui/environment.dart';
import '../ui/tokens.dart';
import '../ui/vigia_controls.dart';
import '../workspaces/workspaces.dart';
import '../workspaces/vigia_workspace.dart';
import 'host_actions.dart';
import '../ui/vigia_host.dart';

/// A detached inspector for small windows and for the terminal. Keep only
/// the identifier in the route; a host can be renamed or deleted meanwhile.
Future<void> showHostInspector(BuildContext context, String id) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: context.ow.colors.raised,
        insetPadding: const EdgeInsets.all(OwSpace.s12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: HostInspector(
            id: id,
            onHide: () => Navigator.pop(context),
            detached: true,
          ),
        ),
      ),
    );

class HostInspector extends ConsumerWidget {
  const HostInspector({
    super.key,
    required this.id,
    required this.onHide,
    this.detached = false,
    this.firstDetail,
  });
  final String id;
  final VoidCallback onHide;
  final bool detached;
  final FocusNode? firstDetail;

  String? _identity(WidgetRef ref) {
    final identities = ref.watch(identitiesProvider).asData?.value;
    if (identities == null || identities.isEmpty) return null;
    // No key paths or material in the panel. Resolve only the effective
    // identity label, including identities inherited through groups.
    try {
      final settings = ref.read(hostsRepositoryProvider).host(id).effective;
      if (settings.identity != IdentityChoice.use) return null;
      return identities
          .where((i) => i.id == settings.identityId)
          .firstOrNull
          ?.spec
          .label;
    } on VaultError {
      // A lock or deletion can race the projection being refreshed.
      return null;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final library = ref.watch(libraryProvider);
    final h = library.host(id);
    if (h == null) {
      return Padding(
        padding: const EdgeInsets.all(OwSpace.s12),
        child: Row(
          children: [
            Expanded(child: Text(l.deletedHost)),
            VigiaAction(Glyph.x, l.vigiaHideDetails, onPressed: onHide),
          ],
        ),
      );
    }
    final actions = HostActions(context, ref);
    final starred = h.favorite != null;
    final identity = _identity(ref);
    final last = ref
        .watch(recentProvider)
        .connections
        .where((r) => r.hostId == id)
        .firstOrNull;
    final spaces = ref
        .watch(workspacesProvider)
        .where(
          (w) => w.spec.tabs.expand(tabTargets).any((t) => t?.hostId == id),
        );
    final sessions = ref
        .watch(tabsProvider)
        .sessions
        .where((s) => s.hostId == id)
        .toList();
    final group = h.groupId == null ? null : library.group(h.groupId!);
    final system = h.system;
    final serial = h.protocol == ProtocolKind.serial;
    final time = last == null
        ? l.vigiaNotConnected
        : '${l.hostsColLast} · ${agoText(l, DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last.at)))}';

    void leave() {
      if (detached) onHide();
    }

    Future<void> copy() async {
      final messenger = ScaffoldMessenger.of(context);
      if (await runAction(
        context,
        () => Clipboard.setData(ClipboardData(text: destinationOf(h))),
        failed: (_, _) => l.vigiaCopyFailed,
      )) {
        showAnswerNotice(messenger, l.vigiaCopiedSsh);
      }
    }

    Widget pair(
      Glyph icon,
      String label,
      String value, {
      bool mono = true,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s4),
      child: LayoutBuilder(
        builder: (context, box) {
          final key = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              VigiaIcon(icon, size: OwIcon.normal, color: c.textSubtle),
              const SizedBox(width: OwSpace.s3),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(color: c.textMuted, fontSize: OwText.body),
                ),
              ),
            ],
          );
          final narrow =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 224;
          final content = SelectableText(
            value,
            textAlign: narrow ? TextAlign.left : TextAlign.right,
            style: TextStyle(
              fontFamily: mono ? ow.fonts.mono : ow.fonts.ui,
              color: c.text,
              fontSize: mono ? OwText.small : OwText.body,
            ),
          );
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                key,
                const SizedBox(height: OwSpace.s2),
                content,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * .41),
                child: key,
              ),
              const SizedBox(width: OwSpace.s4),
              Expanded(child: content),
            ],
          );
        },
      ),
    );

    return Container(
      key: const ValueKey('vigia.inspector'),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        border: Border.all(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: _InspectorScroll(
        id: id,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 2.34,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  KeyedSubtree(
                    key: ValueKey('vigia.inspector.$id'),
                    child: HostLandscape(h),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0, .55, 1],
                        colors: [
                          c.raised.withValues(alpha: .12),
                          c.raised.withValues(alpha: 0),
                          c.raised,
                        ],
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.all(OwSpace.s5),
                      child: Row(
                        children: [
                          VigiaAction(
                            Glyph.star,
                            starred ? l.removeFavorite : l.addFavorite,
                            key: const ValueKey('vigia.inspector.star'),
                            focusNode: firstDetail,
                            color: starred ? c.tagWarm : null,
                            filled: starred,
                            photo: true,
                            onPressed: () => actions.toggleFavorite(h),
                          ),
                          const Spacer(),
                          VigiaAction(
                            Glyph.image,
                            l.vigiaHostImage,
                            key: const ValueKey('vigia.inspector.art'),
                            photo: true,
                            onPressed: () => chooseLandscape(context, h),
                          ),
                          const SizedBox(width: OwSpace.s4),
                          VigiaAction(
                            detached ? Glyph.x : Glyph.panelRightClose,
                            l.vigiaHideDetails,
                            key: const ValueKey('vigia.inspector.close'),
                            photo: true,
                            onPressed: onHide,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                OwSpace.s10,
                OwSpace.s3,
                OwSpace.s10,
                OwSpace.s8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: OwSpace.s5,
                    runSpacing: OwSpace.s3,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          h.label,
                          style: TextStyle(
                            color: c.text,
                            fontSize: OwText.display,
                            letterSpacing: -.7,
                            fontWeight: OwWeight.strong,
                            height: 1.2,
                          ),
                        ),
                      ),
                      if (h.environment case final env?) EnvironmentName(env),
                    ],
                  ),
                  const SizedBox(height: OwSpace.s4),
                  Row(
                    children: [
                      VigiaIcon(
                        Glyph.clock3,
                        size: OwIcon.small,
                        color: c.textSubtle,
                      ),
                      const SizedBox(width: OwSpace.s3),
                      Expanded(
                        child: Text(
                          time,
                          style: TextStyle(
                            color: c.textSubtle,
                            fontSize: OwText.small,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: OwSpace.s9),
                  ListenableBuilder(
                    listenable: Listenable.merge(sessions),
                    builder: (context, _) {
                      final live = sessions
                          .where((s) => s.phase != Phase.closed)
                          .toList();
                      // Never guess between two sessions on the same host.
                      final resume = live.length == 1 ? live.single : null;
                      void primary() {
                        if (resume == null) {
                          actions.connect(h);
                        } else {
                          resumeDestination(ref, resume);
                        }
                        leave();
                      }

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LayoutBuilder(
                            builder: (context, box) {
                              final wide =
                                  box.maxWidth /
                                      MediaQuery.textScalerOf(context)
                                          .scale(1) >
                                  217;
                              final start = VigiaButton(
                                resume != null ? l.resume : l.connect,
                                key: const ValueKey('vigia.inspector.connect'),
                                tone: VigiaTone.primary,
                                after: Glyph.arrowUpRight,
                                onPressed: primary,
                              );
                              final more = Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (overSsh(h)) ...[
                                    VigiaAction(
                                      Glyph.folder,
                                      l.openSftp,
                                      key: const ValueKey(
                                        'vigia.inspector.files',
                                      ),
                                      size: 40,
                                      outlined: true,
                                      onPressed: () {
                                        actions.sftp(h);
                                        leave();
                                      },
                                    ),
                                    const SizedBox(width: OwSpace.s4),
                                  ],
                                  VigiaAction(
                                    Glyph.pencil,
                                    l.editEllipsis,
                                    key: const ValueKey('vigia.inspector.edit'),
                                    size: 40,
                                    outlined: true,
                                    onPressed: () => actions.editHost(id: h.id),
                                  ),
                                ],
                              );
                              return wide
                                  ? Row(
                                      children: [
                                        Expanded(child: start),
                                        const SizedBox(width: OwSpace.s4),
                                        more,
                                      ],
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        start,
                                        const SizedBox(height: OwSpace.s4),
                                        more,
                                      ],
                                    );
                            },
                          ),
                          if (resume != null || live.length > 1)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: VigiaButton(
                                resume != null
                                    ? l.vigiaNewConnection
                                    : l.vigiaMoreSessions,
                                small: true,
                                tone: VigiaTone.link,
                                icon: resume != null
                                    ? Glyph.plus
                                    : Glyph.panelsTopLeft,
                                onPressed: () {
                                  if (resume != null) {
                                    actions.connect(h);
                                  } else {
                                    ref
                                        .read(tabsProvider.notifier)
                                        .openPage(PageKind.sessions);
                                  }
                                  leave();
                                },
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  Divider(height: OwSpace.s16, color: c.border),
                  pair(
                    Glyph.globe,
                    serial ? l.port : l.vigiaAddress,
                    h.address,
                  ),
                  if (h.user.isNotEmpty) pair(Glyph.userRound, l.user, h.user),
                  if (!serial) pair(Glyph.hash, l.port, '${h.port}'),
                  if (!overSsh(h))
                    pair(
                      Glyph.cable,
                      l.protocol,
                      serial ? l.protocolSerial : 'Telnet',
                    ),
                  if (serial)
                    pair(Glyph.activity, l.hostsColAddress, hostAddress(h)),
                  if (identity != null)
                    pair(Glyph.keyRound, l.identity, identity, mono: false),
                  if (system != null)
                    pair(
                      Glyph.monitor,
                      l.hostsColSystem,
                      system.name.isNotEmpty
                          ? system.name
                          : systemName(l, system.code),
                      mono: false,
                    ),
                  if (overSsh(h) &&
                      !systemKnown(system?.code) &&
                      sessions.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: VigiaButton(
                        l.findOutSystem,
                        icon: Glyph.monitor,
                        small: true,
                        wrap: true,
                        key: const ValueKey('vigia.system.inspect'),
                        tone: VigiaTone.link,
                        onPressed: () => actions.findOutSystem(h),
                      ),
                    ),
                  if (group != null)
                    pair(Glyph.folder, l.group, group.name, mono: false),
                  if (h.tags.isNotEmpty)
                    pair(Glyph.layers, l.tags, h.tags.join(' · '), mono: false),
                  if (spaces.isNotEmpty) ...[
                    Divider(height: OwSpace.s16, color: c.border),
                    Text(
                      l.vigiaSpaces,
                      style: TextStyle(
                        color: c.textMuted,
                        fontWeight: OwWeight.medium,
                      ),
                    ),
                    const SizedBox(height: OwSpace.s3),
                    for (final w in spaces)
                      VigiaTile(
                        tooltip: tabsSummary(l, w.spec.tabs),
                        onTap: () async {
                          final opened = await reviewWorkspace(context, ref, w);
                          if (opened && context.mounted) leave();
                        },
                        padding: const EdgeInsets.symmetric(
                          vertical: OwSpace.s4,
                        ),
                        child: Row(
                          children: [
                            VigiaIcon(
                              Glyph.layoutGrid,
                              size: OwIcon.normal,
                              color: c.textMuted,
                            ),
                            const SizedBox(width: OwSpace.s4),
                            Expanded(
                              child: Text(
                                w.spec.name,
                                style: TextStyle(color: c.text),
                              ),
                            ),
                            VigiaIcon(
                              Glyph.chevronRight,
                              color: c.textMuted,
                              size: OwIcon.normal,
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (overSsh(h)) ...[
                    const SizedBox(height: OwSpace.s5),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: VigiaButton(
                        l.vigiaCopySsh,
                        key: const ValueKey('vigia.inspector.copy'),
                        tone: VigiaTone.link,
                        small: true,
                        icon: Glyph.copy,
                        onPressed: copy,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Start at the top for a different host without replacing the keyboard
/// stops and their semantic nodes for each arrow through the library.
class _InspectorScroll extends StatefulWidget {
  const _InspectorScroll({required this.id, required this.child});
  final String id;
  final Widget child;

  @override
  State<_InspectorScroll> createState() => _InspectorScrollState();
}

class _InspectorScrollState extends State<_InspectorScroll> {
  final scroll = ScrollController(keepScrollOffset: false);
  @override
  void didUpdateWidget(_InspectorScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id && scroll.hasClients && scroll.offset > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SingleChildScrollView(controller: scroll, child: widget.child);
}
