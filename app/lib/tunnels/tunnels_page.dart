// The «Túneles» page and what the rest of the app shows of tunnels: the
// count in a terminal's status bar with its popover, and the notice of one
// that did not open on connect.

import '../core/library.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart' show hostAndPort;
import '../ui/vigia_host.dart';
import '../core/visible_text.dart';
import '../hosts/host_actions.dart' show overSsh;
import '../tabs/tabs.dart' show PageKind, tabsProvider;
import '../hosts/import_ssh_config.dart';
import '../l10n/l10n.dart';
import '../sftp/format.dart' show formatDate;
import '../src/rust/api/tunnels.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import 'format.dart';
import 'tunnel_editor.dart';
import 'tunnels.dart';

part 'vigia_tunnel.dart';

/// Whom a tunnel lets in besides the machine that listens; `null` for
/// nobody.
String? openToText(AppLocalizations l, TunnelView t) => switch (t.scope) {
  TunnelScope.loopback => null,
  TunnelScope.network =>
    t.spec.kind == TunnelKind.remote ? l.theServerNetwork : l.theLocalNetwork,
  TunnelScope.address => l.tunnelForWhoReaches(listenText(t)),
};

String kindText(AppLocalizations l, TunnelKind k) => switch (k) {
  TunnelKind.local => l.kindLocalShort,
  TunnelKind.remote => l.kindRemoteShort,
  TunnelKind.dynamic_ => l.kindDynamicShort,
};

String stateText(AppLocalizations l, TunnelView t) => switch (t.state) {
  TunnelStateKind.closed => l.tunnelClosed,
  TunnelStateKind.opening => l.tunnelOpening,
  TunnelStateKind.open =>
    t.connections > 0 ? l.tunnelOpenWith(t.connections) : l.tunnelOpen,
  TunnelStateKind.reconnecting => l.reconnectingEllipsis,
  TunnelStateKind.waiting => l.tunnelWaiting,
  TunnelStateKind.failed =>
    t.error?.kind == TunnelErrorKind.lost ? l.tunnelLost : l.tunnelFailed,
};

/// The last connection that an open one could not carry where it leads: why,
/// where, when, and how many there were.
String refusedText(AppLocalizations l, TunnelView t, {DateTime? now}) {
  final r = t.refused;
  if (r == null) return '';
  final to = r.destination;
  final why = switch (r.kind) {
    // A remote one's leave from here.
    _ when t.spec.kind == TunnelKind.remote => l.tunnelRefusedHere(to),
    TunnelRefusalKind.notAllowed => l.tunnelRefusedNotAllowed(t.hostLabel, to),
    TunnelRefusalKind.unreachable => l.tunnelRefusedUnreachable(
      t.hostLabel,
      to,
    ),
    TunnelRefusalKind.other => l.tunnelRefusedOther(t.hostLabel, to),
  };
  final when = formatDate(l, r.atMs.toInt() ~/ 1000, now: now);
  return '$why ${l.tunnelRefusedTimes(r.count, when)}';
}

/// The error, for «Detalles», when the core's words say more than ours.
TunnelErrorView? _details(TunnelView t) => switch (t.error) {
  final e?
      when e.kind == TunnelErrorKind.connection ||
          e.kind == TunnelErrorKind.other =>
    e,
  _ => null,
};

/// A clause on its own: capitalized.
String _sentence(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// The port to offer instead of one that is taken or not allowed: one that
/// can be used here, where the tunnel listens, or the next one on the server.
int? suggestedPort(WidgetRef ref, TunnelView t) {
  final e = t.error;
  switch (e?.kind) {
    case TunnelErrorKind.portInUse || TunnelErrorKind.portNotAllowed:
      if (e!.remote) return e.port < 65535 ? e.port + 1 : null;
      return ref
          .read(tunnelsRepositoryProvider)
          .freePortNear(listenAddress: t.spec.listenAddress, port: e.port);
    default:
      return null;
  }
}

/// Saves `t` with another port and opens it.
Future<void> useOtherPort(
  BuildContext context,
  WidgetRef ref,
  TunnelView t,
  int port,
) async {
  final board = ref.read(tunnelBoardProvider);
  final tunnels = ref.read(tunnelsRepositoryProvider);
  final s = t.spec;
  final saved = await runAction(
    context,
    () => tunnels.update(
      t,
      TunnelSpec(
        label: s.label,
        hostId: s.hostId,
        kind: s.kind,
        listenPort: port,
        listenAddress: s.listenAddress,
        destHost: s.destHost,
        destPort: s.destPort,
        autostart: s.autostart,
      ),
    ),
  );
  if (!saved) return;
  final updated = board.byId(t.id);
  if (updated != null && context.mounted) {
    await openTunnel(context, ref, updated);
  }
}

class TunnelsPage extends ConsumerStatefulWidget {
  const TunnelsPage({super.key});

  @override
  ConsumerState<TunnelsPage> createState() => _TunnelsPageState();
}

class _TunnelsPageState extends ConsumerState<TunnelsPage> {
  late final TunnelBoard _board = ref.read(tunnelBoardProvider);
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _matches(TunnelView t) {
    final f = _filter.text.trim().toLowerCase();
    if (f.isEmpty) return true;
    return [
      t.spec.label,
      t.hostLabel,
      forwardText(t),
    ].any((s) => s.toLowerCase().contains(f));
  }

  Future<void> _import() => importSshConfig(context, ref);

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final noHosts =
        Vigia.of(context) &&
        !ref.watch(libraryProvider.select((lib) => lib.hosts.any(overSsh)));
    return ColoredBox(
      color: c.surface,
      child: ListenableBuilder(
        listenable: _board,
        builder: (context, _) {
          final all = _board.tunnels;
          final shown = all.where(_matches).toList();
          final empty = Vigia.of(context) && all.isEmpty;
          final missing = empty && noHosts;
          final actions = Wrap(
            alignment: empty ? WrapAlignment.center : WrapAlignment.start,
            spacing: OwSpace.s4,
            runSpacing: OwSpace.s4,
            children: [
              if (Vigia.of(context))
                VigiaButton(
                  l.importFromSshConfig,
                  icon: Glyph.fileUp,
                  onPressed: _import,
                )
              else
                OutlinedButton(
                  onPressed: _import,
                  child: Text(l.importFromSshConfig),
                ),
              if (missing)
                VigiaButton(
                  l.vigiaViewHosts,
                  key: const ValueKey('vigia.tunnels.hosts'),
                  icon: Glyph.server,
                  tone: VigiaTone.primary,
                  onPressed: () =>
                      ref.read(tabsProvider.notifier).openPage(PageKind.hosts),
                )
              else if (Vigia.of(context))
                VigiaButton(
                  l.newTunnel,
                  key: const ValueKey('tunnels.new'),
                  icon: Glyph.plus,
                  tone: VigiaTone.primary,
                  onPressed: () => showTunnelEditor(context, ref),
                )
              else
                FilledButton.icon(
                  key: const ValueKey('tunnels.new'),
                  onPressed: () => showTunnelEditor(context, ref),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(l.newTunnel),
                ),
            ],
          );
          return ListView(
            padding: libraryPadding(context),
            children: [
              OwPageHeader(
                title: l.tunnels,
                intro: empty ? null : l.tunnelsIntro,
                action: empty ? null : actions,
              ),
              const SizedBox(height: 16),
              if (all.isEmpty)
                OwEmptyState(
                  icon: Icons.swap_horiz,
                  title: l.noTunnels,
                  body: empty
                      ? (missing ? l.vigiaNoTunnelHosts : l.vigiaEmptyTunnels)
                      : l.noTunnelsBody,
                  action: empty ? actions : null,
                )
              else ...[
                OwFilterField(
                  controller: _filter,
                  hint: l.filterTunnels,
                  onChanged: (_) => setState(() {}),
                  count: l.tunnelsCount(all.length, _board.open),
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  OwEmptyState.noMatch(
                    filter: _filter.text.trim(),
                    onClear: () => setState(_filter.clear),
                  )
                else if (Vigia.of(context))
                  for (final tunnel in shown) _row(context, tunnel)
                else
                  OwDataTable(
                    widths: _widths,
                    headings: [
                      l.name,
                      l.tunnelType,
                      l.forward,
                      l.host,
                      l.onConnect,
                      l.state,
                    ],
                    hideBelow: const [null, 560, null, 660, 760, null],
                    rows: [for (final t in shown) _row(context, t)],
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.info_outline, size: 14, color: c.textSubtle),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.tunnelsKeepConnection,
                        style: TextStyle(
                          fontSize: OwText.small,
                          color: c.textSubtle,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  static const _widths = [1.1, 0.65, 2.45, 0.85, 1.2, 1.5];

  Widget _row(BuildContext context, TunnelView t) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final desktop = Vigia.of(context);
    final failed = t.state == TunnelStateKind.failed;
    final waiting = t.state == TunnelStateKind.waiting;
    final tone = switch (t.state) {
      TunnelStateKind.open => c.accentText,
      TunnelStateKind.failed => c.danger,
      _ => c.textMuted,
    };
    final suggestion = failed ? suggestedPort(ref, t) : null;
    final small = compactButtonStyle(context);
    final action = switch (t.state) {
      TunnelStateKind.open ||
      TunnelStateKind.opening ||
      TunnelStateKind.reconnecting ||
      TunnelStateKind.waiting => OutlinedButton(
        key: ValueKey('tunnel.close.${t.spec.label}'),
        style: small,
        onPressed: () => _board.close(t.id),
        child: Text(l.stopAction),
      ),
      TunnelStateKind.closed || TunnelStateKind.failed => OutlinedButton(
        key: ValueKey('tunnel.open.${t.spec.label}'),
        style: compactButtonStyle(
          context,
          foreground: c.accentText,
          background: c.accentSoft,
        ),
        onPressed: () => openTunnel(context, ref, t),
        child: Text(failed ? l.retry : l.openAction),
      ),
    };
    late final failure = Text(
      _sentence(tunnelErrorText(l, t)),
      style: const TextStyle(fontSize: OwText.small),
    );
    late final failureActions = <Widget>[
      if (_details(t) case final e?) DetailsButton(e),
      if (suggestion != null)
        OutlinedButton(
          style: small,
          onPressed: () => useOtherPort(context, ref, t, suggestion),
          child: Text(l.usePort(suggestion)),
        ),
      TextButton(
        onPressed: () => showTunnelEditor(context, ref, tunnel: t),
        child: Text(l.editEllipsis),
      ),
    ];
    final notices = <Widget>[
      if (waiting) ...[
        const SizedBox(height: 8),
        Callout(
          tone: Tone.warn,
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s3,
            OwSpace.s3,
            OwSpace.s3,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l.tunnelWaitingBody(t.hostLabel),
                  style: const TextStyle(fontSize: OwText.small),
                ),
              ),
              OutlinedButton(
                key: ValueKey('tunnel.open.${t.spec.label}'),
                style: small,
                onPressed: () => openTunnel(context, ref, t),
                child: Text(l.openAction),
              ),
            ],
          ),
        ),
      ],
      if (t.outOfFiles) ...[
        const SizedBox(height: 8),
        Callout(
          tone: Tone.warn,
          padding: const EdgeInsets.symmetric(
            horizontal: OwSpace.s6,
            vertical: OwSpace.s3,
          ),
          child: Text(
            l.tunnelOutOfFiles,
            key: ValueKey('tunnel.files.${t.spec.label}'),
            style: const TextStyle(fontSize: OwText.small),
          ),
        ),
      ],
      if (t.refused != null) ...[
        const SizedBox(height: 8),
        _refused(context, t),
      ],
      if (failed) ...[
        const SizedBox(height: 8),
        Callout(
          tone: Tone.danger,
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s3,
            OwSpace.s3,
            OwSpace.s3,
          ),
          child: desktop
              ? OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  spacing: OwSpace.s5,
                  overflowSpacing: OwSpace.s3,
                  children: [failure, ...failureActions],
                )
              : Row(
                  children: [
                    Expanded(child: failure),
                    ...failureActions,
                  ],
                ),
        ),
      ],
    ];
    if (desktop) {
      return _TunnelCard(
        key: ValueKey('vigia.tunnel.${t.id}'),
        t: t,
        notices: notices,
        onToggle: (on) => _setAutostart(t, on),
        onStop: () => _board.close(t.id),
      );
    }
    return FocusOutline(
      radius: 0,
      child: InkWell(
        onTap: () => showTunnelEditor(context, ref, tunnel: t),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: OwSpace.s8,
            vertical: OwSpace.s5,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
          // The cells, and under them why it failed: more than a row.
          child: Column(
            children: [
              OwDataTable.cells(_widths, [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.spec.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                    if (t.imported)
                      Text(
                        l.fromSshConfig,
                        style: TextStyle(
                          fontSize: OwText.small,
                          color: c.textSubtle,
                        ),
                      ),
                  ],
                ),
                Text(kindText(l, t.spec.kind)),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      forwardText(t),
                      style: monoStyle(context, color: c.text),
                    ),
                    if (openToText(l, t) case final who?)
                      Text(
                        who,
                        key: ValueKey('tunnel.openTo.${t.spec.label}'),
                        style: TextStyle(fontSize: OwText.small, color: c.warn),
                      ),
                  ],
                ),
                Text(t.hostLabel, overflow: TextOverflow.ellipsis),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    label: '${l.onConnect}: ${t.spec.label}',
                    child: Switch(
                      value: t.spec.autostart,
                      onChanged: (v) => _setAutostart(t, v),
                    ),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, box) {
                    final state = Row(
                      children: [
                        StatusDot(switch (t.state) {
                          TunnelStateKind.open => Status.connected,
                          TunnelStateKind.failed => Status.failed,
                          TunnelStateKind.opening ||
                          TunnelStateKind.reconnecting => Status.connecting,
                          TunnelStateKind.waiting => Status.warning,
                          TunnelStateKind.closed => Status.idle,
                        }, size: 8),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            stateText(l, t),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: tone),
                          ),
                        ),
                        if (box.maxWidth >= 140) action,
                      ],
                    );
                    if (box.maxWidth >= 140) return state;
                    // A phone's width: one over the other.
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [state, const SizedBox(height: 4), action],
                    );
                  },
                ),
              ]),
              ...notices,
            ],
          ),
        ),
      ),
    );
  }

  /// A browser through SOCKS asks for places that are not there all the time:
  /// there it is no warning.
  Widget _refused(BuildContext context, TunnelView t) {
    final quiet = t.spec.kind == TunnelKind.dynamic_;
    final text = Row(
      children: [
        Expanded(
          child: Text(
            refusedText(context.l10n, t),
            key: ValueKey('tunnel.refused.${t.spec.label}'),
            style: TextStyle(
              fontSize: OwText.small,
              color: quiet ? context.ow.colors.textMuted : null,
            ),
          ),
        ),
      ],
    );
    if (quiet) return text;
    return Callout(
      tone: Tone.warn,
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s6,
        vertical: OwSpace.s3,
      ),
      child: text,
    );
  }

  Future<void> _setAutostart(TunnelView t, bool on) async {
    final s = t.spec;
    final tunnels = ref.read(tunnelsRepositoryProvider);
    // A failure says so, and the switch stays as it was.
    await runAction(
      context,
      () => tunnels.update(
        t,
        TunnelSpec(
          label: s.label,
          hostId: s.hostId,
          kind: s.kind,
          listenPort: s.listenPort,
          listenAddress: s.listenAddress,
          destHost: s.destHost,
          destPort: s.destPort,
          autostart: on,
        ),
      ),
    );
  }
}

/// In a terminal's status bar: the host's tunnels, and how many are open.
/// Opens a popover to turn them on and off.
class TunnelChip extends ConsumerStatefulWidget {
  const TunnelChip({
    super.key,
    required this.hostId,
    required this.hostLabel,
    this.narrow = false,
  });

  final String hostId;
  final String hostLabel;

  /// How many, without the words.
  final bool narrow;

  @override
  ConsumerState<TunnelChip> createState() => _TunnelChipState();
}

class _TunnelChipState extends ConsumerState<TunnelChip> {
  late final TunnelBoard _board = ref.read(tunnelBoardProvider);

  void _popover() {
    final box = context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.sizeOf(context);
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => Stack(
        children: [
          Positioned(
            right: (screen.width - at.dx - box.size.width).clamp(
              8,
              screen.width,
            ),
            bottom: screen.height - at.dy + 6,
            child: _TunnelPopover(
              hostId: widget.hostId,
              hostLabel: widget.hostLabel,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    return ListenableBuilder(
      listenable: _board,
      builder: (context, _) {
        final mine = _board.ofHost(widget.hostId);
        if (mine.isEmpty) return const SizedBox.shrink();
        final open = mine.where((t) => t.state == TunnelStateKind.open).length;
        final text = open > 0 ? l.tunnelsOpenCount(open) : l.tunnels;
        return Padding(
          padding: const EdgeInsets.only(left: OwSpace.s4),
          child: OutlinedButton.icon(
            key: const ValueKey('status.tunnels'),
            onPressed: _popover,
            // 28: the least a control in a line of text takes.
            style:
                compactButtonStyle(
                  context,
                  foreground: open > 0 ? c.accentText : c.textMuted,
                  background: open > 0 ? c.accentSoft : null,
                  line: open > 0 ? c.accent : c.border,
                ).copyWith(
                  minimumSize: WidgetStatePropertyAll(
                    Size(OwSize.control(0), OwSize.control(28)),
                  ),
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: OwSpace.s4),
                  ),
                ),
            icon: const Icon(Icons.swap_horiz, size: 14),
            label: widget.narrow
                ? Text('$open', semanticsLabel: text)
                : Text(text),
          ),
        );
      },
    );
  }
}

class _TunnelPopover extends ConsumerWidget {
  const _TunnelPopover({required this.hostId, required this.hostLabel});

  final String hostId;
  final String hostLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final board = ref.watch(tunnelBoardProvider);
    return Material(
      color: c.raised,
      elevation: 12,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.outline),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: SizedBox(
        width: 460,
        child: ListenableBuilder(
          listenable: board,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s7,
                  OwSpace.s5,
                  OwSpace.s3,
                  OwSpace.s2,
                ),
                child: Row(
                  children: [
                    Icon(Icons.swap_horiz, size: 16, color: c.accentText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.tunnelsOf(hostLabel),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                        unawaited(
                          showTunnelEditor(context, ref, hostId: hostId),
                        );
                      },
                      child: Text(l.newEllipsis),
                    ),
                  ],
                ),
              ),
              for (final t in board.ofHost(hostId))
                ListTile(
                  dense: true,
                  leading: Switch(
                    // On while it is to be open: off is what closes it.
                    value: switch (t.state) {
                      TunnelStateKind.open ||
                      TunnelStateKind.opening ||
                      TunnelStateKind.reconnecting ||
                      TunnelStateKind.waiting => true,
                      TunnelStateKind.closed || TunnelStateKind.failed => false,
                    },
                    onChanged: (on) =>
                        on ? openTunnel(context, ref, t) : board.close(t.id),
                  ),
                  title: Text(
                    t.spec.label,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(
                    forwardText(t),
                    style: monoStyle(context, size: 12),
                  ),
                  trailing:
                      t.state == TunnelStateKind.open &&
                          t.spec.kind != TunnelKind.remote
                      ? TextButton(
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: 'localhost:${t.port}'),
                          ),
                          child: Text(l.copyAddress),
                        )
                      : Text(
                          stateText(l, t),
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: t.state == TunnelStateKind.failed
                                ? c.danger
                                : c.textMuted,
                          ),
                        ),
                ),
              Container(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s7,
                  OwSpace.s4,
                  OwSpace.s7,
                  OwSpace.s5,
                ),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.border)),
                ),
                child: Text(
                  l.tunnelsStayOpen,
                  style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Over a terminal: the host's tunnels that did not open as it connected.
class TunnelNotices extends ConsumerStatefulWidget {
  const TunnelNotices({super.key, required this.hostId});

  final String hostId;

  @override
  ConsumerState<TunnelNotices> createState() => _TunnelNoticesState();
}

class _TunnelNoticesState extends ConsumerState<TunnelNotices> {
  late final TunnelBoard _board = ref.read(tunnelBoardProvider);

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    return ListenableBuilder(
      listenable: _board,
      builder: (context, _) {
        final failed = [
          for (final t in _board.ofHost(widget.hostId))
            if (t.state == TunnelStateKind.failed && t.onConnect) t,
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final t in failed)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s6,
                  OwSpace.s4,
                  OwSpace.s6,
                  0,
                ),
                child: Callout(
                  tone: Tone.warn,
                  padding: const EdgeInsets.fromLTRB(
                    OwSpace.s6,
                    OwSpace.s3,
                    OwSpace.s3,
                    OwSpace.s3,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: c.warn,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l.tunnelDidNotOpen(
                            t.spec.label,
                            tunnelErrorText(l, t),
                          ),
                          style: TextStyle(color: c.text),
                        ),
                      ),
                      if (_details(t) case final e?) DetailsButton(e),
                      if (suggestedPort(ref, t) case final port?)
                        OutlinedButton(
                          onPressed: () => useOtherPort(context, ref, t, port),
                          style: compactButtonStyle(context, line: c.warnLine),
                          child: Text(l.usePort(port)),
                        ),
                      TextButton(
                        onPressed: () => _board.close(t.id),
                        child: Text(l.ignore),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
