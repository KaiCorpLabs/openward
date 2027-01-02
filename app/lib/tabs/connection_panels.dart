// What a tab shows about its connection besides the terminal: progress hop
// by hop, a lost connection coming back, a failure with what to do about
// it, the details of a live connection, and a host key that changed.

import '../core/library.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/errors.dart';
import '../core/vault_changes.dart';
import '../core/visible_text.dart';
import '../hosts/editors.dart' show showHostEditor;
import '../l10n/l10n.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart' show ProtocolKind;
import '../terminal/controller.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import '../ui/wolf.dart';
import 'connection_motion.dart';
import 'messages.dart';
import 'session_navigation.dart';
import 'tabs.dart';

part 'vigia_connection.dart';

/// The labels of a connection's details, and what lines up under them.
const double _labelColumn = 140;

/// A card over the terminal, in the theme's raised color.
class OverlayPanel extends StatelessWidget {
  const OverlayPanel({super.key, required this.child, this.width = 440});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return Container(
      constraints: BoxConstraints(maxWidth: width),
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s11,
        OwSpace.s10,
        OwSpace.s11,
        OwSpace.s8,
      ),
      decoration: BoxDecoration(
        color: ow.colors.raised,
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        border: Border.all(color: ow.colors.outline),
        boxShadow: OwElevation.overlay,
      ),
      child: child,
    );
  }
}

/// A card over a pane that has nothing else to show: in its middle, and
/// scrolling when it does not fit. It tells the card how tall the pane is.
class OverPane extends StatelessWidget {
  const OverPane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.ow.colors.scrim,
    child: LayoutBuilder(
      builder: (context, box) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(OwSpace.s8),
          child: _PaneHeight(box.maxHeight, child: child),
        ),
      ),
    ),
  );
}

class _PaneHeight extends InheritedWidget {
  const _PaneHeight(this.height, {required super.child});

  final double height;

  /// The pane's, or the window's where the card is a dialog.
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneHeight>()?.height ??
      MediaQuery.sizeOf(context).height;

  @override
  bool updateShouldNotify(_PaneHeight old) => old.height != height;
}

/// The route, hop by hop: done, in progress (and what it is doing), or
/// still ahead. Each state has its own mark, not just a color.
class _RouteSteps extends StatelessWidget {
  const _RouteSteps({required this.controller});

  final ConnectionController controller;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final s = controller;
    final stage = s.stage;
    final current = stage?.hop ?? 0;
    final steps = s.route.isEmpty ? [s.label] : s.route;
    Widget row(
      Widget icon,
      String text, {
      String? detail,
      bool dim = false,
      bool now = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
      child: Row(
        children: [
          SizedBox(width: 18, height: 18, child: Center(child: icon)),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                color: dim ? c.textSubtle : c.text,
                fontWeight: now ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          if (detail != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                detail,
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            ),
          ],
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // This computer is already the route's first node: here, only the
        // hops and how each is going.
        for (var i = 0; i < steps.length; i++)
          if (i < current)
            row(Icon(Icons.check, size: 16, color: c.accent), steps[i])
          else if (i == current && stage != null)
            row(
              OwSpinner(color: c.text),
              steps[i],
              now: true,
              detail: switch (stage.stage) {
                StageKind.connecting => l.stepConnecting,
                StageKind.authenticating => l.stepAuthenticating,
                StageKind.touchKey => l.stepTouchKey,
                StageKind.touchId => l.enclaveBusy,
                StageKind.openingShell => l.stepOpeningShell,
                StageKind.openingSftp => l.stepOpeningSftp,
              },
            )
          else
            row(
              Icon(Icons.radio_button_unchecked, size: 14, color: c.textSubtle),
              steps[i],
              dim: true,
            ),
      ],
    );
  }
}

/// What a server says before it lets anyone in, as its own words: under its
/// name, as plain text that goes nowhere, and in no more room than this.
class ServerSays extends StatelessWidget {
  const ServerSays(this.banner, {super.key});

  final BannerView banner;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(OwSpace.s5),
      decoration: BoxDecoration(
        color: ow.colors.sunken,
        borderRadius: BorderRadius.circular(ow.shape.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.serverSays(banner.label),
            style: TextStyle(
              fontSize: OwText.small,
              color: ow.colors.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: SelectableText(
                banner.text,
                style: const TextStyle(height: 1.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The command approved for a connection that is not up yet: that it waits,
/// with a way to drop it, or that it will not be sent any more.
class QueuedCommand extends StatelessWidget {
  const QueuedCommand(this.controller, {super.key});

  final TerminalController controller;

  /// Whether `s` has one.
  static bool of(ConnectionController s) =>
      s is TerminalController && s.sendWhenUp != null;

  @override
  Widget build(BuildContext context) {
    final command = controller.sendWhenUp;
    if (command == null) return const SizedBox.shrink();
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final waits = controller.phase != Phase.closed;
    return Container(
      key: const ValueKey('connection.queued'),
      width: double.infinity,
      padding: const EdgeInsets.all(OwSpace.s5),
      decoration: BoxDecoration(
        color: c.sunken,
        borderRadius: BorderRadius.circular(ow.shape.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            !waits
                ? l.commandNotSent
                : command.enter
                ? l.commandWaiting
                : l.commandWaitingTyped,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
          const SizedBox(height: OwSpace.s2),
          // It was read whole when it was approved: here it only has to be
          // told from others, and leave «Cancel» its room.
          Text.rich(
            visibleText(
              command.text,
              style: monoStyle(context, color: c.text),
              mark: monoStyle(context, color: c.warn),
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          if (waits)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('connection.queued.drop'),
                onPressed: controller.dropQueued,
                child: Text(l.discardChanges),
              ),
            ),
        ],
      ),
    );
  }
}

/// Over an empty terminal while the first connection comes up.
class ConnectingCard extends StatelessWidget {
  const ConnectingCard({super.key, required this.controller, this.wolf = true});

  final ConnectionController controller;

  /// The brand's wolf over it, when there is room. Not where a terminal in
  /// use is beside it.
  final bool wolf;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (Vigia.of(context)) return _desktopProgress(context);
    final via = viaText(l, controller);
    return OverlayPanel(
      width: 500,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Column(
              children: [
                // What it says and «Cancel» go first: in a low pane, and with
                // what a server says at length.
                if (wolf &&
                    controller.banner == null &&
                    !QueuedCommand.of(controller) &&
                    _PaneHeight.of(context) >= heightForText(context, 480)) ...[
                  const Wolf(WolfPose.connecting, height: 112),
                  const SizedBox(height: 14),
                ],
                Text(
                  l.connectingTo(controller.label),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (via != null)
                  Text(
                    via,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.ow.colors.textMuted),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          connectingRoute(l, controller),
          const SizedBox(height: 4),
          _RouteSteps(controller: controller),
          if (controller.banner case final said?) ...[
            const SizedBox(height: 12),
            ServerSays(said),
          ],
          if (controller case final TerminalController t
              when QueuedCommand.of(t)) ...[
            const SizedBox(height: OwSpace.s6),
            QueuedCommand(t),
          ],
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton(
              onPressed: controller.cancel,
              child: Text(l.cancel),
            ),
          ),
        ],
      ),
    );
  }
}

/// Across the top of a terminal whose connection was lost: why, which
/// try is next and when, and that typing goes nowhere meanwhile.
class ReconnectBanner extends StatefulWidget {
  const ReconnectBanner({super.key, required this.controller});

  final ConnectionController controller;

  @override
  State<ReconnectBanner> createState() => _ReconnectBannerState();
}

class _ReconnectBannerState extends State<ReconnectBanner>
    with CountsSeconds<ReconnectBanner> {
  /// The least width, at the usual text size, with the actions in the text's
  /// own line.
  static const _besideText = 320.0;

  @override
  bool get counting => widget.controller.reconnectAt != null;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final s = widget.controller;
    final r = s.reconnecting;
    final at = s.reconnectAt;
    final String text;
    var lost = '';
    if (r != null) {
      final f = r.reason;
      final reason = f.kind != FailureKind.network
          ? failureText(l, f)
          : f.net == NetKind.lost
          ? ''
          : networkReason(l, f);
      final why = reason.isEmpty
          ? ''
          : ' (${reason.endsWith('.') ? reason.substring(0, reason.length - 1) : reason})';
      lost = l.connectionLost(s.label, why);
    }
    final stage = s.stage;
    if (s.awaitingUnlock) {
      text = '${l.connectionLost(s.label, '')} ${l.awaitingUnlock}';
    } else if (at != null && r != null) {
      text = '$lost ${retryText(l, s, r, at)} ${l.inputNotSent}';
    } else {
      text = stage == null
          ? l.reconnectingEllipsis
          : l.reconnectingStage(stageText(l, stage));
    }
    final more = at != null && r != null && moreInDetails(r.reason);
    final actions = [
      if (more) DetailsButton(r.reason),
      if (at != null)
        OutlinedButton(
          onPressed: s.retryNow,
          style: compactButtonStyle(context, line: c.warnLine),
          child: Text(l.retryNow),
        ),
      TextButton(
        onPressed: s.cancel,
        style: TextButton.styleFrom(foregroundColor: c.textMuted),
        child: Text(l.cancel),
      ),
    ];
    Widget said({required bool alone}) => Row(
      children: [
        Icon(Icons.sync, size: 16, color: c.warn),
        const SizedBox(width: 10),
        Expanded(
          // Not a live region, which would read out every second: the cut is
          // announced once (Announcer).
          child: Semantics(
            container: true,
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.text),
            ),
          ),
        ),
        if (!alone) ...actions,
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s6,
        OwSpace.s5,
        OwSpace.s6,
        OwSpace.s1,
      ),
      child: Callout(
        tone: Tone.warn,
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s6,
          OwSpace.s3,
          OwSpace.s3,
          OwSpace.s3,
        ),
        // Three do not fit beside the text on a phone, nor two in half of a
        // small window or with large text: they go under it.
        child: LayoutBuilder(
          builder: (context, box) =>
              !more && box.maxWidth >= heightForText(context, _besideText)
              ? said(alone: false)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    said(alone: true),
                    Wrap(alignment: WrapAlignment.end, children: actions),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A key that changed is being looked at, in its dialog: the cards behind it
/// hide, those of the other panes too, so that only its fingerprints are on
/// view.
final reviewingHostKey = ValueNotifier(false);

/// Over a terminal that never connected: what went wrong and what can be
/// done. A changed host key gets its own card: stopping is what it offers
/// first, trusting the new key takes a second look.
class FailureCard extends ConsumerWidget {
  const FailureCard({super.key, required this.controller});

  final ConnectionController controller;

  /// Its pane, or its tab when it is the only one.
  void _closeTab(WidgetRef ref) =>
      ref.read(tabsProvider.notifier).closeConnection(controller);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final s = controller;
    final failure = s.closed?.failure;
    final theme = Theme.of(context);
    if (failure != null && failure.kind == FailureKind.hostKeyChanged) {
      final saved = failure.previous.isEmpty
          ? null
          : failure.previous.first.fingerprint;
      return ValueListenableBuilder(
        valueListenable: reviewingHostKey,
        // In its place, and with what has the keyboard, for when it is back.
        builder: (context, reviewing, card) =>
            Opacity(opacity: reviewing ? 0 : 1, child: card),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Callout(
            tone: Tone.danger,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: c.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.keyChangedTitle(failure.label),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: c.danger,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(l.keyChangedBody, style: const TextStyle(height: 1.45)),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(OwSpace.s5),
                  decoration: BoxDecoration(
                    color: c.sunken,
                    borderRadius: BorderRadius.circular(ow.shape.radius),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (saved != null)
                        _KeyLine(label: l.keySaved, fingerprint: saved),
                      _KeyLine(
                        label: l.keyReceived,
                        fingerprint: failure.fingerprint,
                        highlight: true,
                      ),
                    ],
                  ),
                ),
                if (s case final TerminalController t
                    when QueuedCommand.of(t)) ...[
                  const SizedBox(height: OwSpace.s6),
                  QueuedCommand(t),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => showHostKeyChanged(context, ref, s),
                      style: TextButton.styleFrom(foregroundColor: c.danger),
                      child: Text(l.trustNewKeyEllipsis),
                    ),
                    FilledButton(
                      onPressed: () => _closeTab(ref),
                      child: Text(
                        Vigia.of(context)
                            ? _closeScope(context, ref)
                            : l.closeTheTab,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (Vigia.of(context)) return _desktopProblem(context, ref);
    return OverlayPanel(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, color: c.danger),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l.cannotConnect(s.label),
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(statusText(l, s), style: const TextStyle(height: 1.45)),
          if (s.banner case final said?) ...[
            const SizedBox(height: 12),
            ServerSays(said),
          ],
          if (s case final TerminalController t when QueuedCommand.of(t)) ...[
            const SizedBox(height: OwSpace.s6),
            QueuedCommand(t),
          ],
          const SizedBox(height: 14),
          // The details on the left and the actions on the right; on a
          // phone too narrow for them in a row, one under the other.
          Builder(
            builder: (context) {
              final e = s.closed?.failure ?? s.errorCause;
              return Wrap(
                alignment: e == null
                    ? WrapAlignment.end
                    : WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 8,
                children: [
                  ?(e == null ? null : DetailsButton(e)),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => _closeTab(ref),
                        child: Text(l.closeTheTab),
                      ),
                      FilledButton(onPressed: s.start, child: Text(l.tryAgain)),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _KeyLine extends StatelessWidget {
  const _KeyLine({
    required this.label,
    required this.fingerprint,
    this.highlight = false,
  });

  final String label;
  final String fingerprint;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OwSpace.s1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: heightForText(context, 76),
            child: Text(
              label,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
          ),
          Expanded(
            child: SelectableText(
              fingerprint,
              style: monoStyle(context, color: highlight ? c.danger : c.text),
            ),
          ),
        ],
      ),
    );
  }
}

/// The new and the old fingerprints of a host whose key changed; trusting
/// the new one takes an explicit confirmation. The connection may have gone
/// meanwhile (the menu bar can close its tab): what was trusted stays, and
/// nothing is started.
Future<void> showHostKeyChanged(
  BuildContext context,
  WidgetRef ref,
  ConnectionController c,
) async {
  final f = c.closed?.failure;
  if (f == null || f.kind != FailureKind.hostKeyChanged) return;
  final l = context.l10n;
  final changes = ref.read(vaultChangesProvider.notifier);
  final bool? trusted;
  reviewingHostKey.value = true;
  try {
    trusted = await showDialog<bool>(
      context: context,
      builder: (context) => _HostKeyChangedDialog(failure: f),
    );
  } finally {
    reviewingHostKey.value = false;
  }
  if (trusted != true) return;
  try {
    await changes.write(
      (app) => app.trustHostKey(
        host: f.host,
        port: f.port,
        key: f.key,
        previousKeys: f.previous.map((p) => p.key).toList(),
      ),
    );
  } catch (e) {
    if (context.mounted) {
      showErrorNotice(
        ScaffoldMessenger.of(context),
        l.saveKeyFailed(errorReason(l, e)),
        e,
      );
    }
    return;
  }
  if (!c.isDisposed && identical(c.closed?.failure, f)) c.start();
}

class _HostKeyChangedDialog extends StatefulWidget {
  const _HostKeyChangedDialog({required this.failure});

  final FailureView failure;

  @override
  State<_HostKeyChangedDialog> createState() => _HostKeyChangedDialogState();
}

class _HostKeyChangedDialogState extends State<_HostKeyChangedDialog> {
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final theme = Theme.of(context);
    final f = widget.failure;
    final where = hostAndPort(f.host, f.port);
    final inOpenSsh = f.previous.any((p) => p.source == KeySourceKind.openSsh);
    return AlertDialog(
      // In a low window or with large text it does not fit.
      scrollable: true,
      title: OwDialogTitle(
        l.keyChangedTitle(f.label),
        icon: Icons.gpp_maybe_outlined,
        color: c.danger,
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.keyChangedDialogBody(where),
              style: const TextStyle(height: 1.45),
            ),
            const SizedBox(height: 16),
            Text(l.keyBefore, style: theme.textTheme.titleSmall),
            for (final p in f.previous)
              Padding(
                padding: const EdgeInsets.only(top: OwSpace.s2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      p.fingerprint,
                      style: monoStyle(context, color: c.text),
                    ),
                    Text(
                      p.source == KeySourceKind.vaelik
                          ? l.keyInVaelik
                          : l.keyInKnownHosts,
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(l.keyNow(f.algorithm), style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            SelectableText(
              f.fingerprint,
              style: monoStyle(context, color: c.text),
            ),
            if (inOpenSsh) ...[
              const SizedBox(height: 12),
              Text(
                l.openSshStillWarns(
                  'ssh-keygen -R ${f.port == 22 ? f.host : '"[${f.host}]:${f.port}"'}',
                ),
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            ],
            const SizedBox(height: 12),
            CheckboxListTile(
              value: _checked,
              onChanged: (v) => setState(() => _checked = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l.checkedFingerprint),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          style: dangerButtonStyle(c),
          onPressed: _checked ? () => Navigator.pop(context, true) : null,
          child: Text(l.trustNewKey),
        ),
      ],
    );
  }
}

/// The details of a live connection.
Future<void> showConnectionInfo(BuildContext context, ConnectionController c) {
  final k = c.connected;
  if (k == null) return Future.value();
  final l = context.l10n;
  final ssh = k.protocol == ProtocolKind.ssh;
  final where = switch (k.protocol) {
    ProtocolKind.ssh => hostAndPort(k.host, k.port),
    ProtocolKind.telnet => hostAndPort(k.host, k.port, usual: 23),
    ProtocolKind.serial => k.host,
  };
  final took = Duration(milliseconds: k.connectMs.round());
  final trust = switch (k.trust) {
    TrustKind.known => l.trustKnown,
    TrustKind.new_ => l.trustNew,
    TrustKind.certified => l.trustCertified(k.ca),
  };
  return showDialog<void>(
    context: context,
    builder: (context) {
      final ow = context.ow;
      Widget row(String name, String value, {bool mono = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _labelColumn,
              child: Text(name, style: TextStyle(color: ow.colors.textMuted)),
            ),
            Expanded(
              child: SelectableText(
                value,
                style: mono ? monoStyle(context, color: ow.colors.text) : null,
              ),
            ),
          ],
        ),
      );
      return AlertDialog(
        scrollable: true,
        title: Text(l.connectionDetails),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row(l.name, c.label),
              row(l.destination, k.user == null ? where : '${k.user}@$where'),
              if (c.route.length > 1)
                row(l.route, [l.routeStart, ...c.route].join(' → ')),
              // Nothing of SSH's to tell: what it is, and that Telnet
              // encrypts nothing.
              if (!ssh)
                row(
                  l.protocol,
                  k.protocol == ProtocolKind.telnet
                      ? l.telnetUnencrypted
                      : l.protocolSerial,
                ),
              if (ssh) ...[
                row(
                  l.keyExchange,
                  k.postQuantum ? l.postQuantumKex(k.kex) : k.kex,
                  mono: true,
                ),
                // What the word means, too: a phone has no tooltip for it.
                Padding(
                  padding: const EdgeInsets.only(
                    left: _labelColumn,
                    bottom: OwSpace.s2,
                  ),
                  child: Text(
                    k.postQuantum ? l.postQuantumTip : l.noPostQuantumNote,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: ow.colors.textMuted,
                    ),
                  ),
                ),
                row(l.cipher, k.cipher, mono: true),
                row(l.hostKey, k.hostKeyAlgorithm, mono: true),
                row(l.fingerprint, k.fingerprint, mono: true),
                row(l.trust, trust),
                if (k.agentForward) row(l.agentForward, l.agentForwardInfo),
                if (k.shared) row(l.sharedConnection, l.sharedConnectionInfo),
              ],
              // Of this connection now, while it is on view. Mosh is not
              // asked.
              if (ssh && !k.mosh)
                ListenableBuilder(
                  listenable: c,
                  builder: (context, _) => switch (c.rttMs) {
                    _ when c.phase != Phase.connected =>
                      const SizedBox.shrink(),
                    _ when c.stalledSince != null => row(
                      l.latency,
                      l.statusNotAnswering,
                    ),
                    final ms? => row(l.latency, l.milliseconds(ms)),
                    null => const SizedBox.shrink(),
                  },
                ),
              // Over a shared connection it would be what another one took.
              if (!k.shared)
                row(
                  l.tookToConnect,
                  took < const Duration(seconds: 10)
                      ? l.milliseconds(took.inMilliseconds)
                      : awayText(l, took),
                ),
            ],
          ),
        ),
        actions: [
          if (ssh)
            OutlinedButton(
              onPressed: () {
                unawaited(
                  Clipboard.setData(ClipboardData(text: k.fingerprint)),
                );
                Navigator.pop(context);
              },
              child: Text(l.copyFingerprint),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.close),
          ),
        ],
      );
    },
  );
}
