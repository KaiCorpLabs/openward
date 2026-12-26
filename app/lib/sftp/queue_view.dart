// The transfer queue: a strip under the browser, the list when opened, and
// a mark in the tab bar while anything moves.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/sftp.dart';
import '../terminal/visible_text.dart' show visibleName;
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'dialogs.dart';
import 'format.dart';
import 'transfers.dart';

/// "1 en curso · 2 en cola · 1 con error · 2 sin copiar".
String queueSummary(AppLocalizations l, List<TransferView> jobs) {
  // One cut off that goes on by itself is not in need of anybody.
  int count(TransferState s) => jobs
      .where((j) => (j.reconnecting ? TransferState.queued : j.state) == s)
      .length;
  final parts = [
    if (count(TransferState.running) > 0)
      l.queueRunning(count(TransferState.running)),
    if (count(TransferState.queued) > 0)
      l.queueQueued(count(TransferState.queued)),
    if (count(TransferState.paused) > 0)
      l.queuePaused(count(TransferState.paused)),
    if (count(TransferState.failed) > 0)
      l.queueFailed(count(TransferState.failed)),
  ];
  if (parts.isEmpty) parts.add(l.queueAllDone);
  // Here too: with the list closed, "done" alone would hide it.
  final uncopied = jobs
      .where((j) => j.state == TransferState.done)
      .fold(0, (n, j) => n + j.uncopied);
  if (uncopied > 0) parts.add(l.queueUncopied(uncopied));
  return parts.join(' · ');
}

/// What a job copies: the file or folder, or the first of those chosen.
String jobName(AppLocalizations l, TransferView j) =>
    j.sources > 1 ? l.jobManyNames(j.shownName, j.sources - 1) : j.shownName;

/// What a job is doing, in a line.
String jobStatus(AppLocalizations l, TransferView j) {
  String size(int n) => formatSize(l, n);
  switch (j.state) {
    case TransferState.queued:
      if (j.waits == TransferWait.host) return l.jobWaitsHost(j.host);
      if (j.waits == TransferWait.turn) return l.jobWaitsTurn;
      return j.total > 0 ? l.jobQueued(size(j.total)) : l.jobQueuedNoSize;
    case TransferState.running:
      if (j.total == 0) return l.jobCounting;
      final left = j.rate > 0
          ? formatDuration(
              Duration(seconds: ((j.total - j.done) / j.rate).ceil()),
            )
          : null;
      final rate = j.rate > 0 ? '${size(j.rate.round())}/s' : null;
      return [
        l.jobProgress(size(j.done), size(j.total)),
        ?rate,
        if (left != null) l.timeLeft(left),
      ].join(' · ');
    case TransferState.paused:
      return l.jobPaused(size(j.done), size(j.total));
    case TransferState.failed:
      final e = j.error;
      if (e != null && e.kind == FileErrorKind.lost) {
        final (done, total) = (size(j.done), size(j.total));
        return switch (j.waits) {
          TransferWait.connection => l.jobLostWaits(done, total),
          TransferWait.browser => l.jobLostNoTab(done, total, j.host),
          _ => l.jobLost(done, total),
        };
      }
      return e == null ? l.jobFailed : fileErrorText(l, e);
    case TransferState.done:
      final skipped = j.skipped > 0 ? ' · ${l.jobSkipped(j.skipped)}' : '';
      final done = j.uncopied > 0
          ? l.jobDoneUncopied(j.uncopied, size(j.total))
          : l.jobDone(size(j.total));
      return '$done$skipped';
    case TransferState.cancelled:
      return l.jobCancelled;
  }
}

/// What a job that stopped leaves to look at: a file half written on the
/// server or, if it is done, the first thing it did not copy and why, or else
/// what there is to know of what it copied.
String? jobNote(AppLocalizations l, TransferView j) {
  if (!j.moving && j.incomplete.isNotEmpty) {
    return _andMore(
      l,
      l.jobIncomplete(visibleName(j.incomplete.first)),
      j.incomplete.length - 1,
    );
  }
  if (j.state == TransferState.done && j.uncopiedWhy.isNotEmpty) {
    return _andMore(l, fileErrorText(l, j.uncopiedWhy.first), j.uncopied - 1);
  }
  if (!j.moving && j.notes.isNotEmpty) {
    return _andMore(l, _noteText(l, j.notes.first), j.notes.length - 1);
  }
  return null;
}

String _noteText(AppLocalizations l, TransferNote n) {
  final path = visibleName(n.path);
  return switch (n.kind) {
    TransferNoteKind.notKept => l.jobNoteNotKept(path),
    TransferNoteKind.stillPrivate => l.jobNoteStillPrivate(path),
    TransferNoteKind.setAside => l.jobNoteSetAside(path),
  };
}

String _andMore(AppLocalizations l, String first, int more) =>
    more > 0 ? l.jobUncopiedMore(first, more) : first;

/// Whether [showUncopied] has more than a job's line, which is cut short.
bool _hasMore(TransferView j) =>
    (j.state == TransferState.done && j.uncopiedWhy.isNotEmpty) ||
    (!j.moving && j.notes.isNotEmpty);

/// Everything a job left out, each with why; and, apart, what there is to
/// know of what it copied.
Future<void> showUncopied(BuildContext context, TransferView j) {
  final l = context.l10n;
  final name = jobName(l, j);
  final more = j.uncopied - j.uncopiedWhy.length;
  final leftOut = [
    for (final why in j.uncopiedWhy) fileErrorText(l, why),
    if (more > 0) l.uncopiedAndMore(more),
  ];
  final notes = [for (final note in j.notes) _noteText(l, note)];
  Widget line(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
    child: Text(text),
  );
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(j.uncopied > 0 ? l.uncopiedTitle(name) : name),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Of one that failed, the rest is not all there.
            if (j.uncopied > 0 && j.state == TransferState.done) ...[
              Text(l.uncopiedHint, style: const TextStyle(height: 1.45)),
              const SizedBox(height: OwSpace.s5),
            ],
            Flexible(
              child: SelectionArea(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: leftOut.length + notes.length,
                  itemBuilder: (context, i) {
                    if (i < leftOut.length) return line(leftOut[i]);
                    final note = line(notes[i - leftOut.length]);
                    if (i > leftOut.length || leftOut.isEmpty) return note;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Divider(height: OwSpace.s8),
                        note,
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(l.close),
        ),
      ],
    ),
  );
}

/// Where a job goes: `~/dist → web-1:/var/www/app`.
String jobRoute(AppLocalizations l, TransferView j) {
  final up = j.direction == TransferDirection.upload;
  final from = up ? _parent(j.source) : '${j.host}:${_parent(j.source)}';
  final to = up ? '${j.host}:${j.destDir}' : j.destDir;
  final what = j.isDir ? '${l.jobFolder(j.files)} ' : '';
  return visibleName('$what$from → $to');
}

String _parent(String path) {
  final i = path.replaceAll('\\', '/').lastIndexOf('/');
  return i <= 0 ? path : path.substring(0, i);
}

class _SmallButton extends StatelessWidget {
  const _SmallButton(
    this.text, {
    required this.onPressed,
    this.accent = false,
    super.key,
  });

  final String text;
  final VoidCallback? onPressed;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: Size(0, OwSize.control(28)),
        padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
        textStyle: smallButtonText(context),
        foregroundColor: accent ? c.accentText : null,
        backgroundColor: accent ? c.accentSoft : null,
      ),
      child: Text(text),
    );
  }
}

/// Under the browser while there are transfers: closed, a line with what
/// moves; open, every job.
class QueueView extends ConsumerWidget {
  const QueueView({super.key, required this.open, required this.onToggle});

  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(transferQueueProvider);
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        if (queue.jobs.isEmpty) return const SizedBox.shrink();
        // A phone on its side, or a small one, has no height for both: the
        // queue goes over the files.
        if (compactLayout(context) && MediaQuery.sizeOf(context).height < 640) {
          return _QueueStrip(
            queue: queue,
            onOpen: () => _showQueue(context, queue),
          );
        }
        return open
            ? QueuePanel(queue: queue, onHide: onToggle)
            : _QueueStrip(queue: queue, onOpen: onToggle);
      },
    );
  }
}

Future<void> _showQueue(BuildContext context, TransferQueue queue) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: SizedBox(
          width: 760,
          child: QueuePanel(
            queue: queue,
            onClose: () => Navigator.pop(context),
          ),
        ),
      ),
    );

/// Narrower than this the queue goes in more lines: a phone's.
const _narrowQueue = 600.0;

/// Narrower than this the list's four buttons, when all are there, leave no
/// room beside them for how it goes.
const _allButtons = 760.0;

class _QueueStrip extends StatelessWidget {
  const _QueueStrip({required this.queue, required this.onOpen});

  final TransferQueue queue;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) =>
        _strip(context, narrow: box.maxWidth < _narrowQueue),
  );

  Widget _strip(BuildContext context, {required bool narrow}) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final running = queue.jobs
        .where((j) => j.state == TransferState.running)
        .firstOrNull;
    final progress = queue.progress;
    final bar = progress == null
        ? null
        : ClipRRect(
            borderRadius: BorderRadius.circular(ow.shape.radiusSmall),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: c.sunken,
              color: c.accent,
            ),
          );
    final now = running == null
        ? null
        : Text(
            '${jobName(l, running)} · ${jobStatus(l, running)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: monoStyle(context, color: c.textMuted),
          );
    // The button at the end of the row: what is left of it takes the
    // rest, so the button never floats in the middle.
    final line = Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Icon(Icons.swap_vert, size: 16, color: c.accentText),
              const SizedBox(width: 10),
              Text(
                l.transfers,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  queueSummary(l, queue.jobs),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.textMuted),
                ),
              ),
              if (bar != null && !narrow) ...[
                const SizedBox(width: 12),
                SizedBox(width: 200, child: bar),
              ],
              if (now != null && !narrow) ...[
                const SizedBox(width: 12),
                Flexible(flex: 2, child: now),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        _SmallButton(
          l.showQueue,
          key: const ValueKey('queue.open'),
          onPressed: onOpen,
        ),
      ],
    );
    return Container(
      height: narrow ? null : OwSize.bar(44),
      margin: const EdgeInsets.fromLTRB(OwSpace.s4, 0, OwSpace.s4, OwSpace.s4),
      padding: EdgeInsets.fromLTRB(
        OwSpace.s6,
        0,
        OwSpace.s4,
        narrow && (bar != null || now != null) ? OwSpace.s4 : 0,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: narrow
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line,
                ?bar,
                if (now != null) ...[const SizedBox(height: 4), now],
              ],
            )
          : line,
    );
  }
}

/// Every job, with what can be done to it. It follows the queue by itself:
/// a dialog over the app has nobody above to build it again.
class QueuePanel extends StatelessWidget {
  const QueuePanel({super.key, required this.queue, this.onHide, this.onClose});

  final TransferQueue queue;

  /// Folds it back into a strip; without it, it is not offered.
  final VoidCallback? onHide;

  /// Closes the dialog it is in, which stays when the queue empties.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: queue,
    builder: (context, _) =>
        LayoutBuilder(builder: (context, box) => _panel(context, box.maxWidth)),
  );

  Widget _panel(BuildContext context, double width) {
    // What the buttons and the names take grows with the text.
    final scale = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final narrow = width < _narrowQueue * scale;
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final buttons = [
      if (queue.underway > 0)
        _SmallButton(l.pauseAll, onPressed: queue.pauseAll),
      if (queue.jobs.any((j) => j.finished))
        _SmallButton(
          l.clearFinished,
          key: const ValueKey('queue.clear'),
          onPressed: queue.clearFinished,
        ),
      // Not for one that stays, as only it says what it left half written, or
      // goes on by itself.
      if (queue.jobs.any(
        (j) =>
            j.state == TransferState.failed &&
            j.incomplete.isEmpty &&
            !j.reconnecting,
      ))
        _SmallButton(
          l.clearFailed,
          key: const ValueKey('queue.clearFailed'),
          onPressed: queue.clearFailed,
        ),
      if (onHide != null) _SmallButton(l.hideQueue, onPressed: onHide),
      if (onClose != null)
        _SmallButton(
          l.close,
          key: const ValueKey('queue.close'),
          onPressed: onClose,
        ),
    ];
    // Below, they go with the list: with large text they may be as high as
    // the panel, and leave no room for it.
    final buttonsBelow =
        buttons.isNotEmpty &&
        (narrow || (buttons.length > 3 && width < _allButtons * scale));
    final first = buttonsBelow ? 1 : 0;
    return Container(
      height: math.min(
        280,
        MediaQuery.sizeOf(context).height - 2 * OwSpace.s24,
      ),
      margin: const EdgeInsets.fromLTRB(OwSpace.s4, 0, OwSpace.s4, OwSpace.s4),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              OwSpace.s6,
              OwSpace.s4,
              OwSpace.s4,
              OwSpace.s4,
            ),
            child: Row(
              children: [
                Icon(Icons.swap_vert, size: 16, color: c.accentText),
                const SizedBox(width: 10),
                Text(
                  l.transfers,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    queueSummary(l, queue.jobs),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.textMuted),
                  ),
                ),
                if (!buttonsBelow)
                  for (final b in buttons) ...[const SizedBox(width: 6), b],
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: first + queue.jobs.length,
              itemBuilder: (context, i) {
                if (i < first) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(
                      OwSpace.s6,
                      0,
                      OwSpace.s4,
                      OwSpace.s4,
                    ),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(spacing: 6, children: buttons),
                    ),
                  );
                }
                final job = queue.jobs[i - first];
                return _JobRow(job: job, queue: queue, narrow: narrow);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow({required this.job, required this.queue, required this.narrow});

  final TransferView job;
  final TransferQueue queue;

  /// One thing under another instead of beside it.
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final j = job;
    final up = j.direction == TransferDirection.upload;
    final failed = j.state == TransferState.failed && !j.reconnecting;
    final tone = switch (j.state) {
      TransferState.failed when failed => c.danger,
      TransferState.done || TransferState.cancelled => c.textSubtle,
      TransferState.running => c.accentText,
      _ => c.textMuted,
    };
    final progress = j.state == TransferState.running && j.total > 0
        ? j.done / j.total
        : null;
    final note = switch (jobNote(l, j)) {
      final text? => visibleName(text),
      null => null,
    };
    final icon = Tooltip(
      message: up ? l.upload : l.download,
      child: Icon(
        up ? Icons.arrow_upward : Icons.arrow_downward,
        size: 16,
        color: tone,
      ),
    );
    final what = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          jobName(l, j),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        Text(
          jobRoute(l, j),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: monoStyle(context, size: 12, color: c.textSubtle),
        ),
      ],
    );
    final status = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          jobStatus(l, j),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: OwText.small,
            color: failed ? c.danger : c.text,
          ),
        ),
        if (note != null)
          Tooltip(
            message: note,
            child: Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: OwText.small, color: c.warn),
            ),
          ),
        if (progress != null)
          Padding(
            padding: const EdgeInsets.only(top: OwSpace.s3),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(context.ow.shape.radiusSmall),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: c.sunken,
                color: c.accent,
              ),
            ),
          ),
      ],
    );
    final buttons = Wrap(
      spacing: 6,
      children: [
        // One that waits for its connection would go on by itself.
        if (j.underway)
          _SmallButton(l.pause, onPressed: () => queue.pause(j.id)),
        if (j.state == TransferState.failed &&
            j.error?.kind == FileErrorKind.other)
          _SmallButton(
            l.details,
            onPressed: () => showErrorDetails(context, j.error!),
          ),
        if (_hasMore(j))
          _SmallButton(
            l.uncopiedShow,
            onPressed: () => showUncopied(context, j),
          ),
        if (j.state == TransferState.paused || failed)
          _SmallButton(
            l.resume,
            accent: true,
            onPressed: () => queue.resume(j.id),
          ),
        if (!j.finished)
          _SmallButton(l.cancel, onPressed: () => queue.cancel(j.id))
        else
          _SmallButton(l.remove, onPressed: () => queue.remove(j.id)),
      ],
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s6,
        OwSpace.s4,
        OwSpace.s4,
        OwSpace.s4,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Row(
        crossAxisAlignment: narrow
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          icon,
          const SizedBox(width: 12),
          if (narrow)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  what,
                  const SizedBox(height: 4),
                  status,
                  Align(alignment: Alignment.centerRight, child: buttons),
                ],
              ),
            )
          else ...[
            Expanded(flex: 5, child: what),
            const SizedBox(width: 14),
            Expanded(flex: 6, child: status),
            const SizedBox(width: 12),
            buttons,
          ],
        ],
      ),
    );
  }
}

/// In the tab bar while there are transfers not finished: how far they
/// have got. Opens the queue.
class TransferIndicator extends ConsumerWidget {
  const TransferIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(transferQueueProvider);
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        if (queue.active == 0) return const SizedBox.shrink();
        final ow = context.ow;
        final c = ow.colors;
        final l = context.l10n;
        final progress = queue.progress;
        final failed = queue.jobs.any(
          (j) => j.state == TransferState.failed && !j.reconnecting,
        );
        final text = progress != null
            ? NumberFormat.percentPattern(l.localeName)
                  .format((progress * 100).floor() / 100)
            : '${queue.active}';
        return Padding(
          padding: const EdgeInsets.only(right: OwSpace.s4, bottom: OwSpace.s2),
          child: Tooltip(
            message: '${l.transfers}: ${queueSummary(l, queue.jobs)}',
            child: OutlinedButton.icon(
              key: const ValueKey('queue.indicator'),
              onPressed: () => _showQueue(context, queue),
              style: OutlinedButton.styleFrom(
                minimumSize: Size(0, OwSize.control(28)),
                padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
                foregroundColor: failed ? c.danger : c.accentText,
                backgroundColor: failed ? c.dangerSoft : c.accentSoft,
                side: BorderSide(color: failed ? c.dangerLine : c.accent),
                textStyle: smallButtonText(context),
              ),
              icon: const Icon(Icons.swap_vert, size: 15),
              label: Text(text),
            ),
          ),
        );
      },
    );
  }
}
