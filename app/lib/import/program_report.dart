import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart' show showAnswerNotice;
import '../identities/identities.dart' show namesText;
import '../l10n/l10n.dart';
import '../src/rust/api/programs.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'programs.dart';

/// What came in, and what to look at: keys that did not, hosts that
/// cannot come, settings left out. `keyUsers`: who uses each key saved, by
/// its path, if that is known.
Future<void> showProgramReport(
  BuildContext context,
  ProgramPreview preview,
  ProgramReport report,
  String groupName, {
  Map<String, List<String>> keyUsers = const {},
}) => showDialog<void>(
  context: context,
  builder: (context) => _Report(
    preview: preview,
    report: report,
    groupName: groupName,
    keyUsers: keyUsers,
  ),
);

/// The things to look at, as lines.
List<String> reportChecks(
  AppLocalizations l,
  ProgramPreview preview,
  ProgramReport report,
) => [
  for (final path in report.exposedKeys) l.checkKeyExposed(path),
  for (final label in report.withoutKey) l.checkWithoutKey(label),
  for (final i in preview.items)
    if (!i.isGroup && i.unsupported != null)
      i.unsupported == noAddress
          ? l.checkNoAddress(i.label)
          : l.checkNotImported(i.label, protocolName(i.unsupported!)),
  for (final w in report.warnings) warningText(l, w),
];

class _Report extends StatelessWidget {
  const _Report({
    required this.preview,
    required this.report,
    required this.groupName,
    required this.keyUsers,
  });

  final ProgramPreview preview;
  final ProgramReport report;
  final String groupName;
  final Map<String, List<String>> keyUsers;

  /// What came in besides the hosts, which the title counts.
  List<(IconData, String)> _came(AppLocalizations l) {
    final r = report;
    return [
      if (r.completed > 0) (Icons.dns_outlined, l.madeCompleted(r.completed)),
      if (r.groups > 0) (Icons.folder_outlined, l.madeGroups(r.groups)),
      if (r.identities > 0)
        (Icons.badge_outlined, l.madeIdentities(r.identities)),
      if (r.tunnels > 0) (Icons.swap_horiz, l.madeTunnels(r.tunnels)),
      if (r.snippets > 0) (Icons.terminal, l.madeSnippets(r.snippets)),
      if (r.knownHosts > 0)
        (Icons.verified_user_outlined, l.madeKnownHosts(r.knownHosts)),
      for (final path in r.savedKeys) ...[
        (Icons.key_outlined, l.madeKey(path)),
        // A key saved alone changes what was here before: it says whose.
        if (keyUsers[path] case final who? when who.isNotEmpty)
          (Icons.link, l.madeKeyUsers(who.length, namesText(l, who))),
      ],
    ];
  }

  List<(IconData, String)> _lines(AppLocalizations l) => [
    ..._came(l),
    if (report.skipped > 0) (Icons.history, l.madeSkipped(report.skipped)),
  ];

  String _text(AppLocalizations l) {
    final checks = reportChecks(l, preview, report);
    return [
      _title(l),
      for (final (_, line) in _lines(l)) '- $line',
      if (checks.isNotEmpty) ...[
        '',
        l.checkTitle(checks.length),
        for (final c in checks) '- $c',
      ],
    ].join('\n');
  }

  /// Without hosts there may still be something new: a tunnel of one that
  /// was here, or what another lacked.
  String _title(AppLocalizations l) {
    final program = programName(preview.program);
    return report.hosts == 0 && _came(l).isNotEmpty
        ? l.reportTitleNoHosts(program)
        : l.reportTitle(report.hosts, program);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final checks = reportChecks(l, preview, report);
    final group = preview.group ?? groupName;
    return AlertDialog(
      title: Text(_title(l)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (report.hosts > 0)
                Text(
                  l.reportWhere2(group),
                  style: TextStyle(color: c.textMuted),
                ),
              const SizedBox(height: 10),
              for (final (icon, line) in _lines(l))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: OwSpace.s2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 15, color: c.accentText),
                      const SizedBox(width: 10),
                      Expanded(child: Text(line)),
                    ],
                  ),
                ),
              if (checks.isNotEmpty) ...[
                const SizedBox(height: 12),
                Callout(
                  tone: Tone.warn,
                  padding: const EdgeInsets.all(OwSpace.s6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.checkTitle(checks.length),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      for (final check in checks)
                        Padding(
                          padding: const EdgeInsets.only(top: OwSpace.s1),
                          child: Text(
                            '• $check',
                            style: const TextStyle(fontSize: OwText.small),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Callout(
                tone: Tone.info,
                padding: const EdgeInsets.all(OwSpace.s6),
                child: Text(
                  l.reimportNote,
                  style: const TextStyle(fontSize: OwText.small),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            unawaited(Clipboard.setData(ClipboardData(text: _text(l))));
            if (ScaffoldMessenger.maybeOf(context) case final messenger?) {
              showAnswerNotice(messenger, l.importReportCopied);
            }
          },
          child: Text(l.copyReport),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(l.ok),
        ),
      ],
    );
  }
}
