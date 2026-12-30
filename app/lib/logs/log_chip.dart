// «Registro» on a pane whose session keeps a log: recording, paused,
// stopped on its own or over; and from its menu, pausing, the log itself,
// and where it is turned on (docs/plan/registros.md).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../core/errors.dart' show showErrorDetails;
import '../core/providers.dart';
import '../hosts/editors.dart' show showHostEditor;
import '../l10n/l10n.dart';
import '../settings/settings_page.dart' show SettingsSection, openSettings;
import '../sftp/format.dart' show formatSize;
import '../src/rust/api/vault.dart' show HostDetail, OriginKind, VaultError;
import '../terminal/controller.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'log_viewer.dart';
import 'logs.dart';

/// What an item of its menu does: it ends when what it opens over the
/// terminal closes.
typedef _Action = FutureOr<void> Function();

/// The pane's log: a dot that is green while it records, «En pausa ·
/// m:ss» while paused, «Registro detenido» if it is not recorded any more
/// and was to be, grey once the connection is over. Nothing if the tab
/// kept no recording.
class LogChip extends ConsumerStatefulWidget {
  const LogChip({
    super.key,
    required this.controller,
    this.onDone,
    this.narrow = false,
  });

  final TerminalController controller;

  /// After its menu: the keyboard back to the terminal.
  final VoidCallback? onDone;

  /// Its icon alone, except paused: how long has to be seen.
  final bool narrow;

  @override
  ConsumerState<LogChip> createState() => _LogChipState();
}

class _LogChipState extends ConsumerState<LogChip> {
  /// Counts the pause up while there is one.
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// The keyboard goes back to the terminal, not to be taken from what the
  /// action opened over it.
  void _do(_Action action) {
    final going = action();
    if (going is Future<void>) {
      unawaited(going.whenComplete(_done));
    } else {
      _done();
    }
  }

  void _done() {
    if (mounted) widget.onDone?.call();
  }

  void _ticking(bool paused) {
    if (paused) {
      _tick ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.controller;
    final live = s.logGoesOn;
    final paused = live && s.log!.paused;
    final stopped = s.logStopped;
    final warn = paused || stopped != null;
    // Not while it is out of sight, as with the vault locked.
    _ticking(paused && TickerMode.valuesOf(context).enabled);
    if (!s.hasLog) return const SizedBox.shrink();
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final since = s.logPausedAt;
    final text = paused
        ? l.logPausedFor(
            clockText(
              since == null
                  ? 0
                  : DateTime.now().difference(since).inSeconds.toDouble(),
            ),
          )
        : stopped != null
        ? l.logChipStopped
        : l.logTab;
    return PopupMenuButton<_Action>(
      key: const ValueKey('log.chip'),
      tooltip: [
        if (stopped != null)
          '${logStopTitle(l, stopped)}. ${logStopText(l, stopped)}'
        else
          live ? l.logRecordingTooltip : l.logEndedTooltip,
        if (s.logOmitted) l.logOmitted,
      ].join('\n'),
      position: PopupMenuPosition.under,
      onSelected: _do,
      onCanceled: widget.onDone,
      itemBuilder: (context) => _items(context, live: live, paused: paused),
      // 28: the least a control in a line of text takes.
      child: Container(
        height: OwSize.control(28),
        constraints: BoxConstraints(minWidth: OwSize.control(0)),
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s4),
        decoration: BoxDecoration(
          color: warn ? c.warnSoft : c.surface,
          border: Border.all(color: warn ? c.warnLine : c.control),
          borderRadius: BorderRadius.circular(ow.shape.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              paused
                  ? Icons.pause
                  : warn
                  ? Icons.warning_amber_rounded
                  : Icons.subject,
              size: 13,
              color: warn ? c.warn : c.textMuted,
            ),
            if (paused || !widget.narrow) ...[
              const SizedBox(width: OwSpace.s2),
              Text(
                text,
                style: TextStyle(
                  fontSize: OwText.small,
                  color: warn ? c.warn : c.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (!warn) ...[
              const SizedBox(width: OwSpace.s3),
              StatusDot(
                s.logOmitted
                    ? Status.warning
                    : live
                    ? Status.connected
                    : Status.idle,
                size: 7,
              ),
            ],
          ],
        ),
      ),
    );
  }

  PopupMenuItem<_Action> _item(
    String key,
    IconData icon,
    String title,
    _Action f, {
    String? help,
    Color? iconColor,
  }) {
    final c = context.ow.colors;
    return PopupMenuItem(
      key: ValueKey(key),
      value: f,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: OwSpace.s1),
            child: Icon(icon, size: 16, color: iconColor ?? c.textMuted),
          ),
          const SizedBox(width: OwSpace.s5),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title),
                if (help != null)
                  Text(
                    help,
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
    );
  }

  List<PopupMenuEntry<_Action>> _items(
    BuildContext context, {
    required bool live,
    required bool paused,
  }) {
    final l = context.l10n;
    final c = context.ow.colors;
    final s = widget.controller;
    final id = s.logId;
    final entry = id == null ? null : ref.read(openWardProvider).log(id: id);
    final String title;
    final String sub;
    if (s.logStopped case final stopped?) {
      title = logStopTitle(l, stopped);
      sub = logStopText(l, stopped);
    } else if (!live) {
      title = l.logMenuEnded;
      sub = entry == null ? '' : timeRange(l, entry);
    } else if (paused) {
      title = l.logMenuPaused;
      sub = l.logMenuPausedSub;
    } else {
      title = l.logMenuTitle;
      sub = [
        if (entry != null)
          l.logMenuSince(DateFormat.Hm(l.localeName).format(started(entry))),
        if (entry != null && entry.bytes > BigInt.zero)
          formatSize(l, entry.bytes.toInt()),
        l.logMenuNeverTyped,
      ].join(' · ');
    }
    final hostId = s.hostId;
    final stop = live && hostId != null ? _stopItem(hostId) : null;
    final items = [
      if (live)
        paused
            ? _item(
                'log.resume',
                Icons.fiber_manual_record,
                l.logResume,
                () => s.pauseLog(false),
                help: l.logResumeHelp,
                iconColor: c.accent,
              )
            : _item(
                'log.pause',
                Icons.pause,
                l.logPause,
                () => s.pauseLog(true),
                help: l.logPauseHelp,
                iconColor: c.warn,
              ),
      if (entry != null && entry.recorded)
        _item(
          'log.openThis',
          Icons.subject,
          l.logOpenThis,
          () => unawaited(openLogById(context, ref, entry.id)),
        ),
      if (s.logStopReason case final why?)
        _item(
          'log.stopReason',
          Icons.info_outline,
          l.details,
          () => showErrorDetails(context, why),
        ),
    ];
    return [
      PopupMenuItem(
        enabled: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(color: c.text, fontWeight: FontWeight.w600),
            ),
            for (final text in [sub, if (s.logOmitted) l.logOmitted])
              if (text.isNotEmpty)
                Text(
                  text,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
          ],
        ),
      ),
      const PopupMenuDivider(),
      if (items.isNotEmpty) ...[...items, const PopupMenuDivider()],
      ?stop,
      _item(
        'log.settings',
        Icons.settings_outlined,
        l.logsSettingsEllipsis,
        () => openSettings(ref, SettingsSection.logs),
      ),
    ];
  }

  /// «No guardar registros de web-1…», with where it is turned on: the
  /// host's editor, or Ajustes when it is on every host.
  PopupMenuItem<_Action>? _stopItem(String hostId) {
    final l = context.l10n;
    final library = ref.read(libraryProvider);
    final host = library.host(hostId);
    if (host == null) return null;
    final HostDetail detail;
    try {
      detail = ref.read(openWardProvider).host(id: hostId);
    } on VaultError {
      // Its group or identity is damaged: there is nothing to edit.
      return null;
    }
    final origin = detail.origins
        .where((o) => o.field == 'session_log')
        .firstOrNull;
    final everywhere = origin?.origin == OriginKind.default_;
    return _item(
      'log.stopHost',
      Icons.edit_outlined,
      l.logStopHost(host.label),
      () => everywhere
          ? openSettings(ref, SettingsSection.logs)
          : showHostEditor(context, ref, id: hostId, field: 'session_log'),
      help: switch (origin?.origin) {
        OriginKind.group => l.logStopFromGroup(
          library.group(origin!.groupId ?? '')?.name ?? '',
        ),
        OriginKind.default_ => l.logStopEverywhere,
        _ => l.logStopOwn,
      },
    );
  }
}
