import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart' show hostAndPort;
import '../core/errors.dart';
import '../core/library.dart';
import '../core/providers.dart';
import '../import/programs.dart' show withProgress;
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/widgets.dart';

/// Shows what `~/.ssh/config` has, lets the user pick, imports that, and
/// says what did not carry over. With `previews`, what it has is known.
Future<void> importSshConfig(
  BuildContext context,
  WidgetRef ref, {
  List<ImportPreview>? previews,
}) async {
  final l = context.l10n;
  final hosts = ref.read(hostsRepositoryProvider);
  final file = ref.read(sshConfigFileProvider);
  // Where to say that it failed, also if this page is gone by then.
  final messenger = ScaffoldMessenger.of(context);
  void failed(Object e) =>
      showErrorNotice(messenger, l.importFailed(errorReason(l, e)), e);
  final List<ImportPreview> found;
  try {
    found =
        previews ??
        await withProgress(
          context,
          l.readingFile,
          hosts.previewSshConfig(file),
        );
  } catch (e) {
    return failed(e);
  }
  if (!context.mounted) return;
  final only = await showDialog<List<String>>(
    context: context,
    builder: (context) => _PickDialog(previews: found),
  );
  if (only == null || only.isEmpty || !context.mounted) return;
  final ImportReport report;
  try {
    report = await withProgress(
      context,
      l.importingNow,
      hosts.importSshConfig(file, only: only),
    );
  } catch (e) {
    return failed(e);
  }
  if (!context.mounted) return;
  await showImportReport(context, report);
}

/// Whether there is more to say than how many came in.
bool reportNeedsLook(ImportReport r) =>
    r.warnings.isNotEmpty || r.agentForwards > 0;

/// What came in; a dialog only when something did not, or lets a server use
/// the user's keys.
Future<void> showImportReport(BuildContext context, ImportReport report) {
  final l = context.l10n;
  if (!reportNeedsLook(report)) {
    showAnswerNotice(ScaffoldMessenger.of(context), reportSummary(l, report));
    return Future.value();
  }
  return showDialog<void>(
    context: context,
    builder: (context) => _ReportDialog(report: report),
  );
}

String reportSummary(AppLocalizations l, ImportReport r) {
  final parts = [
    if (r.created > 0) l.reportCreated(r.created),
    if (r.tunnels > 0) l.reportTunnels(r.tunnels),
    if (r.skipped > 0) l.reportSkipped(r.skipped),
  ];
  return parts.isEmpty
      ? l.importNothing
      : '${parts.join('; ')}. ${l.reportWhere}';
}

String _warning(AppLocalizations l, ImportWarning w) {
  final at = w.line > 0 ? ' (${_short(w.file)}:${w.line})' : '';
  return switch (w.kind) {
    ImportWarningKind.unsupported => l.warnUnsupported(w.subject, at),
    ImportWarningKind.match => l.warnMatch(at),
    ImportWarningKind.badValue => l.warnBadValue(w.subject, at, w.detail),
    ImportWarningKind.stricter => l.warnStricter(at),
    ImportWarningKind.includeTooDeep => l.warnIncludeTooDeep(at),
    ImportWarningKind.unreadable => l.warnUnreadable(_short(w.file)),
    ImportWarningKind.denied => l.warnDenied(_short(w.file)),
    ImportWarningKind.jumpLossy => l.warnJumpLossy(w.subject, w.detail),
    ImportWarningKind.jumpItself => l.warnJumpItself(w.subject),
  };
}

String _short(String path) {
  final i = path.lastIndexOf('/.ssh/');
  return i < 0 ? path : '~${path.substring(i)}';
}

/// The hosts of a `~/.ssh/config` to pick from. Picking a host picks the
/// hosts it jumps through; leaving one out leaves out the hosts that need
/// it. Hosts imported before are shown but cannot be picked.
class ImportPicker extends StatefulWidget {
  const ImportPicker({
    super.key,
    required this.previews,
    required this.onChanged,
  });

  final List<ImportPreview> previews;

  /// The aliases picked, after every change (and once at the start).
  final ValueChanged<List<String>> onChanged;

  @override
  State<ImportPicker> createState() => _ImportPickerState();
}

class _ImportPickerState extends State<ImportPicker> {
  late final Set<String> _picked = {for (final p in _new) p.alias};
  bool _all = false;

  /// What can be picked: new hosts, and hosts imported before that bring
  /// tunnels they did not have.
  Iterable<ImportPreview> get _new => widget.previews.where(_pickable);

  bool _pickable(ImportPreview p) => !p.existing || p.tunnels > 0;

  ImportPreview? _find(String alias) =>
      widget.previews.where((p) => p.alias == alias).firstOrNull;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.onChanged(_picked.toList()),
    );
  }

  void _pick(ImportPreview p, bool on) {
    setState(() {
      if (on) {
        // And what it jumps through, all the way.
        final queue = [p];
        while (queue.isNotEmpty) {
          final next = queue.removeLast();
          if ((next.existing && !identical(next, p)) ||
              !_picked.add(next.alias)) {
            continue;
          }
          queue.addAll(next.jumps.map(_find).whereType<ImportPreview>());
        }
      } else {
        // And whatever jumps through it.
        final queue = [p.alias];
        while (queue.isNotEmpty) {
          final gone = queue.removeLast();
          _picked.remove(gone);
          for (final other in widget.previews) {
            if (_picked.contains(other.alias) && other.jumps.contains(gone)) {
              queue.add(other.alias);
            }
          }
        }
      }
    });
    widget.onChanged(_picked.toList());
  }

  void _pickAll(bool on) {
    setState(() {
      _picked.clear();
      if (on) _picked.addAll(_new.map((p) => p.alias));
    });
    widget.onChanged(_picked.toList());
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final fresh = _new.length;
    final shown = _all ? widget.previews : widget.previews.take(6).toList();
    final rest = widget.previews.length - shown.length;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: c.sunken,
            child: CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _picked.isEmpty
                  ? false
                  : _picked.length == fresh
                  ? true
                  : null,
              tristate: true,
              onChanged: fresh == 0
                  ? null
                  : (_) => _pickAll(_picked.length != fresh),
              title: Text(
                l.selectAll,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              secondary: Text(
                l.selectedOf(_picked.length, fresh),
                style: TextStyle(color: c.textMuted),
              ),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [for (final p in shown) _row(context, p)],
            ),
          ),
          if (rest > 0)
            Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: TextButton.icon(
                onPressed: () => setState(() => _all = true),
                icon: const Icon(Icons.expand_more, size: 16),
                label: Text(l.showRest(rest)),
                style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  minimumSize: Size.fromHeight(OwSize.control(38)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, ImportPreview p) {
    final c = context.ow.colors;
    final l = context.l10n;
    final where = [
      if (p.user != null) '${p.user}@',
      p.address,
      if (p.port != null && p.port != 22) ':${p.port}',
    ].join();
    final notes = [
      if (p.existing) l.alreadyImported,
      if (!p.existing && p.jumps.isNotEmpty) l.jumpsVia(p.jumps.join(' → ')),
      if (p.tunnels > 0) l.bringsTunnels(p.tunnels),
    ];
    final note = notes.isEmpty ? null : notes.join(' · ');
    final forwards = p.agentForward && !p.existing;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: CheckboxListTile(
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        value: _pickable(p) && _picked.contains(p.alias),
        onChanged: _pickable(p) ? (v) => _pick(p, v ?? false) : null,
        title: Vigia.of(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.alias,
                    style: TextStyle(
                      fontWeight: OwWeight.strong,
                      fontSize: OwText.lead,
                      color: _pickable(p) ? c.text : c.textMuted,
                    ),
                  ),
                  const SizedBox(height: OwSpace.s1),
                  Text(
                    [
                      if (p.user != null) '${p.user}@',
                      hostAndPort(p.address, p.port ?? 22, usual: -1),
                    ].join(),
                    style: monoStyle(
                      context,
                      color: c.textMuted,
                      size: OwText.small,
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: Text(
                      p.alias,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: _pickable(p) ? c.text : c.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      where,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(context),
                    ),
                  ),
                ],
              ),
        // Under it: as long as the way to it, and beside the address it
        // would leave no room for it.
        subtitle: !forwards && note == null
            ? null
            : Wrap(
                spacing: OwSpace.s4,
                children: [
                  if (forwards)
                    Text(
                      l.forwardsAgent,
                      style: TextStyle(fontSize: OwText.small, color: c.warn),
                    ),
                  if (note != null)
                    Text(
                      note,
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: c.textSubtle,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _PickDialog extends StatefulWidget {
  const _PickDialog({required this.previews});

  final List<ImportPreview> previews;

  @override
  State<_PickDialog> createState() => _PickDialogState();
}

class _PickDialogState extends State<_PickDialog> {
  List<String> _only = const [];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final empty = widget.previews.isEmpty;
    if (Vigia.of(context)) {
      return VigiaDialog(
        title: l.importTitle,
        icon: Glyph.fileUp,
        width: 690,
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: OwSpace.s8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                empty
                    ? l.importNothing
                    : '${l.importFound(widget.previews.length)} ${l.importKeepsFile}',
                style: TextStyle(
                  color: c.textMuted,
                  fontSize: OwText.lead,
                  height: 1.45,
                ),
              ),
              if (!empty) ...[
                const SizedBox(height: OwSpace.s7),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (MediaQuery.sizeOf(context).height * .55).clamp(
                      360.0,
                      560.0,
                    ),
                  ),
                  child: ImportPicker(
                    previews: widget.previews,
                    onChanged: (only) => setState(() => _only = only),
                  ),
                ),
                const SizedBox(height: OwSpace.s5),
                Text(
                  l.importIntoGroup,
                  style: TextStyle(fontSize: OwText.body, color: c.textMuted),
                ),
              ],
            ],
          ),
        ),
        actions: [
          VigiaButton(
            empty ? l.close : l.cancel,
            key: const ValueKey('vigia.import.cancel'),
            onPressed: () => Navigator.pop(context),
          ),
          if (!empty)
            VigiaButton(
              l.importN(_only.length),
              key: const ValueKey('vigia.import.confirm'),
              icon: Glyph.fileUp,
              tone: VigiaTone.primary,
              onPressed: _only.isEmpty
                  ? null
                  : () => Navigator.pop(context, _only),
            ),
        ],
      );
    }
    return AlertDialog(
      title: Text(l.importTitle),
      content: SizedBox(
        width: 600,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              empty
                  ? l.importNothing
                  : '${l.importFound(widget.previews.length)} ${l.importKeepsFile}',
              style: TextStyle(color: c.textMuted, height: 1.45),
            ),
            if (!empty) ...[
              const SizedBox(height: 14),
              Flexible(
                child: ImportPicker(
                  previews: widget.previews,
                  onChanged: (only) => setState(() => _only = only),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l.importIntoGroup,
                style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(empty ? l.close : l.cancel),
        ),
        if (!empty)
          FilledButton(
            onPressed: _only.isEmpty
                ? null
                : () => Navigator.pop(context, _only),
            child: Text(l.importN(_only.length)),
          ),
      ],
    );
  }
}

class _ReportDialog extends StatelessWidget {
  const _ReportDialog({required this.report});

  final ImportReport report;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(l.importTitle),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(reportSummary(l, report)),
            if (report.agentForwards > 0) ...[
              const SizedBox(height: 16),
              Callout(
                tone: Tone.warn,
                padding: const EdgeInsets.all(OwSpace.s6),
                child: Text(l.reportAgentForwards(report.agentForwards)),
              ),
            ],
            if (report.warnings.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(l.reportNotEverything, style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final w in report.warnings)
                      Padding(
                        padding: const EdgeInsets.only(bottom: OwSpace.s3),
                        child: Text(
                          '• ${_warning(l, w)}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.ok),
        ),
      ],
    );
  }
}
