// The status line under a session tab: the active pane's connection, its
// round trip, and what can be done from there.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform.dart';

import '../l10n/l10n.dart';
import '../logs/log_chip.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart' show ProtocolKind;
import '../terminal/controller.dart';
import '../snippets/palette.dart';
import '../tunnels/tunnels_page.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import 'session_navigation.dart' show connectionCancelled;
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import 'connection_motion.dart';
import 'connection_panels.dart';
import 'latency.dart';
import 'messages.dart';
import 'tabs.dart';

class StatusBar extends ConsumerWidget {
  const StatusBar({super.key, required this.controller, this.panes});

  final TerminalController controller;
  final Panes? panes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final s = controller;
    final failure = s.closed?.failure;
    final failed =
        s.phase == Phase.closed && (failure != null || s.error != null);
    final stalled = s.stalledSince != null && s.phase == Phase.connected;
    final k = s.phase == Phase.connected && !stalled ? s.connected : null;
    final pq = k?.postQuantum ?? false;
    final vigia = Vigia.of(context);
    // The initial failure has one set of actions in the central panel.
    // Keep the bar available for sessions that ended after showing output.
    final inCard = vigia && !s.everConnected && (failed || s.cancelled);
    final declined = vigia && connectionCancelled(s);
    final color = failed && !declined ? c.danger : c.textMuted;
    final small = TextStyle(fontSize: OwText.small, color: color);

    // What it says, for a screen reader where the line is one control.
    var said = '';
    final Widget Function({required bool scrolls}) line;
    if (k != null) {
      // The algorithms and the route are in the latency's card and in the
      // connection's details: here, how it is doing.
      final via = viaText(l, s);
      final ssh = k.protocol == ProtocolKind.ssh;
      final latency = [
        const SizedBox(width: 6),
        // Only SSH asks the server how long it takes (Mosh's own bar
        // says when the server is late).
        if (ssh && !k.mosh) LatencyChip(controller: s),
      ];
      final rtt = ssh && !k.mosh ? s.rttMs : null;
      said = [
        l.statusConnected,
        if (pq) l.postQuantum,
        if (k.mosh) 'Mosh',
        if (k.protocol == ProtocolKind.telnet) l.statusUnencrypted,
        if (k.protocol == ProtocolKind.serial) k.host,
        if (s.persistent case final p?) p.inTmux ? 'tmux' : l.tmuxMissing,
        if (rtt != null)
          s.rttHigh ? l.latencyHighLabel(rtt) : l.latencyLabel(rtt),
        ?via,
      ].join(', ');
      Widget row({required bool scrolls}) => Row(
        mainAxisSize: scrolls ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Icon(
            switch (k.protocol) {
              ProtocolKind.ssh =>
                pq ? Icons.verified_user_outlined : Icons.lock_outline,
              ProtocolKind.telnet => Icons.lock_open,
              ProtocolKind.serial => Icons.cable,
            },
            size: 14,
            color: pq
                ? c.accent
                : k.protocol == ProtocolKind.telnet
                ? c.warn
                : c.textMuted,
          ),
          const SizedBox(width: 8),
          Text(
            l.statusConnected,
            style: TextStyle(
              fontSize: OwText.small,
              color: c.text,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (touchFirst) ...latency,
          if (pq) ...[
            const SizedBox(width: 8),
            Tooltip(message: l.postQuantumTip, child: Pill(l.postQuantum)),
          ],
          // Over Mosh: the session roams, and SSH only started it.
          if (k.mosh) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: l.moshTip,
              child: const Pill('Mosh', key: ValueKey('status.mosh')),
            ),
          ],
          // Telnet: what is typed goes as it is.
          if (k.protocol == ProtocolKind.telnet) ...[
            const SizedBox(width: 8),
            Pill(
              l.statusUnencrypted,
              key: const ValueKey('status.unencrypted'),
              tone: PillTone.warm,
            ),
          ],
          if (k.protocol == ProtocolKind.serial) ...[
            const SizedBox(width: 8),
            Text(k.host, style: monoStyle(context, size: OwText.small)),
          ],
          if (s.persistent case final p?) tmuxPill(context, p),
          if (!touchFirst) ...latency,
          if (via != null)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: OwSpace.s2),
                child: Text(
                  via,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
              ),
            ),
        ],
      );
      // It moves along with what does not fit; the shield and how it is
      // doing come first.
      line = ({required scrolls}) => scrolls
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: row(scrolls: true),
            )
          : row(scrolls: false);
    } else {
      line = ({required scrolls}) => Row(
        children: [
          Icon(
            stalled
                ? Icons.wifi_tethering_error
                : switch (s.phase) {
                    Phase.connecting => Icons.hourglass_empty,
                    Phase.reconnecting => Icons.sync,
                    Phase.connected => Icons.lock_outline,
                    Phase.running => Icons.computer,
                    Phase.closed =>
                      failed && !declined
                          ? Icons.error_outline
                          : Icons.link_off,
                  },
            size: 14,
            color: stalled ? c.warn : color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: stalled
                ? StalledText(controller: s)
                : Text(
                    declined ? l.vigiaCancelled : statusText(l, s),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
          ),
        ],
      );
    }
    final inset = ow.shape.insetTerminal;
    return LayoutBuilder(
      // Narrow (a small window, a pane of a split), the actions as icons:
      // their names stay in the tooltips, nothing is cut without a word.
      builder: (context, box) {
        // Larger text takes the room of the words sooner.
        final narrow = box.maxWidth < heightForText(context, 640);
        // And on a phone the chips too: with their words there would be no
        // room for the line itself.
        final phone = narrow && (touchFirst || vigia);
        return Container(
          // For a finger, its buttons' height and the border.
          height: heightForText(context, OwSize.control(29) + 1),
          padding: EdgeInsets.symmetric(
            horizontal: inset ? OwSpace.s8 : OwSpace.s6,
          ),
          decoration: BoxDecoration(
            color: inset ? c.window : c.sunken,
            border: inset ? null : Border(top: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              if (panes?.broadcast ?? false)
                Padding(
                  padding: const EdgeInsets.only(right: OwSpace.s6),
                  child: Text(
                    l.broadcastStatus(panes!.receiving),
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.warn,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              // Connected, the line opens the connection's details.
              Expanded(
                child: k != null
                    ? _ConnectedLine(
                        said: touchFirst || narrow ? said : null,
                        onTap: () => showConnectionInfo(context, s),
                        child: line(scrolls: touchFirst || narrow),
                      )
                    : line(scrolls: false),
              ),
              if (!inCard && failure?.kind == FailureKind.hostKeyChanged)
                TextButton(
                  onPressed: () => showHostKeyChanged(context, ref, s),
                  child: Text(l.reviewKey),
                )
              else if ((!inCard && failed ? failure ?? s.errorCause : null)
                  case final e?)
                DetailsButton(e),
              if (k != null && s.hostId != null)
                TunnelChip(
                  hostId: s.hostId!,
                  hostLabel: s.label,
                  narrow: phone,
                ),
              // Split, each pane says it in its header.
              if (!(panes?.isSplit ?? false) && s.hasLog)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: OwSpace.s3),
                  child: LogChip(
                    controller: s,
                    narrow: phone,
                    onDone: () => s.focusTerminal?.call(),
                  ),
                ),
              if (!vigia &&
                  (s.phase == Phase.connected || s.phase == Phase.running))
                _StatusAction(
                  key: const ValueKey('status.snippets'),
                  narrow: narrow,
                  icon: Icons.text_snippet_outlined,
                  label: l.snippets,
                  keys: AppShortcut.snippets.label(l),
                  onPressed: () => showSnippetPalette(context),
                ),
              if (!vigia && k != null && s.overSsh)
                _StatusAction(
                  key: const ValueKey('status.sftp'),
                  narrow: narrow,
                  icon: Icons.folder_outlined,
                  label: l.openSftp,
                  keys: AppShortcut.openSftp.label(l),
                  onPressed: () => ref
                      .read(tabsProvider.notifier)
                      .openSftp(
                        hostId: s.hostId,
                        target: s.target,
                        label: s.label,
                      ),
                ),
              if (vigia &&
                  !narrow &&
                  (s.phase == Phase.connected || s.phase == Phase.running)) ...[
                const SizedBox(width: OwSpace.s4),
                Text('UTF-8', style: small),
                const SizedBox(width: OwSpace.s8),
                Tooltip(
                  message: l.vigiaTerminalSize,
                  child: Text(
                    '${s.fontSize.toStringAsFixed(s.fontSize % 1 == 0 ? 0 : 1)} pt',
                    style: small,
                  ),
                ),
              ],
              if (!inCard && s.phase == Phase.closed)
                _StatusAction(
                  narrow: narrow,
                  icon: Icons.refresh,
                  label: s.isLocal ? l.restart : l.reconnect,
                  onPressed: s.start,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// How the connection is doing, which opens its details.
class _ConnectedLine extends StatelessWidget {
  const _ConnectedLine({
    required this.said,
    required this.onTap,
    required this.child,
  });

  /// The name of the whole line where it scrolls: what scrolls is apart for
  /// a screen reader, and would leave the control with none. Null where the
  /// words in it are its name.
  final String? said;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // As high as the bar, to be pressed.
    final line = SizedBox(height: double.infinity, child: child);
    final said = this.said;
    if (said == null) return InkWell(onTap: onTap, child: line);
    return Semantics(
      container: true,
      button: true,
      label: said,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        excludeFromSemantics: true,
        // The latency in it opens the same.
        child: ExcludeFocus(child: ExcludeSemantics(child: line)),
      ),
    );
  }
}

/// An action of the status bar: its icon and name, with its shortcut;
/// only the icon when narrow, the rest in its tooltip.
class _StatusAction extends StatelessWidget {
  const _StatusAction({
    super.key,
    required this.narrow,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.keys,
  });

  final bool narrow;
  final IconData icon;
  final String label;
  final String? keys;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    // A phone has no such keys.
    final keys = touchFirst ? null : this.keys;
    if (narrow) {
      return IconButton(
        tooltip: keys == null ? label : '$label  $keys',
        onPressed: onPressed,
        iconSize: 14,
        // The compact density would take 8 off these.
        visualDensity: VisualDensity.standard,
        constraints: BoxConstraints(
          minWidth: OwSize.control(28),
          minHeight: OwSize.control(28),
        ),
        padding: EdgeInsets.zero,
        icon: Icon(icon, color: c.textMuted),
      );
    }
    return TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: c.textMuted),
      onPressed: onPressed,
      icon: Icon(icon, size: 14),
      label: keys == null ? Text(label) : _Keyed(label, keys),
    );
  }
}

/// An action's name and its shortcut, the shortcut quieter.
class _Keyed extends StatelessWidget {
  const _Keyed(this.text, this.keys);

  final String text;
  final String keys;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: '$text '),
        TextSpan(
          text: keys,
          style: monoStyle(
            context,
            size: 12,
            color: context.ow.colors.textSubtle,
          ),
        ),
      ],
    ),
    style: const TextStyle(fontSize: OwText.small),
  );
}

/// Shows [child] once [delay] has passed since it was first built.
class Delayed extends StatefulWidget {
  const Delayed({super.key, required this.delay, required this.child});

  final Duration delay;
  final Widget child;

  @override
  State<Delayed> createState() => _DelayedState();
}

class _DelayedState extends State<Delayed> {
  Timer? _timer;
  late bool _shown = widget.delay == Duration.zero;

  @override
  void initState() {
    super.initState();
    if (!_shown) {
      _timer = Timer(widget.delay, () => setState(() => _shown = true));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? widget.child : const SizedBox.shrink();
}
