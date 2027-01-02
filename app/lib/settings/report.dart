import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/providers.dart';
import '../core/recent_errors.dart';
import '../core/settings.dart';
import '../core/version.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/app.dart';
import '../ui/notices.dart' show showAnswerNotice;
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_dialog.dart';
import '../ui/widgets.dart';

/// What a problem report carries: versions, the system, the look, how much
/// is saved and the errors of this run, by type and place in the code.
/// Never hosts, addresses, users or keys.
Future<String> reportText(
  WidgetRef ref,
  AppLocalizations l,
  String locale,
) async {
  final app = ref.read(vaelikProvider);
  final s = ref.read(settingsProvider);
  final library = ref.read(libraryProvider);
  final theme = switch (s.theme) {
    ThemeChoice.light => s.lightTheme,
    ThemeChoice.dark => s.darkTheme,
    ThemeChoice.system => '${s.lightTheme}/${s.darkTheme}',
  };
  return [
    'Vaelik ${Vigia.of(ref.context) ? l.vigiaBuild(appVersion, packageBuild) : appVersion} (${l.reportCore} ${coreVersion()})',
    '${Platform.operatingSystem} ${Platform.operatingSystemVersion} · '
        '${Abi.current()} · $locale',
    '${l.reportTheme}: $theme (${s.theme.name}) · '
        '${l.reportText} ${(s.textScale * 100).round()} %',
    l.reportCounts(
      library.hosts.length,
      library.groups.length,
      app.tunnels().length,
      (await app.identities()).length,
      app.snippetsForExecution().length,
    ),
    if (recentErrors.all case final errors when errors.isNotEmpty) ...[
      l.reportErrors,
      for (final e in errors) '- $e',
    ],
  ].join('\n');
}

/// Shows what a report would copy, and copies it.
Future<void> showReport(BuildContext context, WidgetRef ref) async {
  final l = context.l10n;
  final locale = Localizations.maybeLocaleOf(context)?.languageCode ?? '';
  final text = await reportText(ref, l, locale);
  if (!context.mounted) return;
  return showDialog<void>(
    context: context,
    builder: (context) {
      final ow = context.ow;
      final c = ow.colors;
      final body = SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.reportWhat, style: TextStyle(color: c.textMuted)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(OwSpace.s6),
              decoration: BoxDecoration(
                color: c.sunken,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(ow.shape.radius),
              ),
              child: SelectableText(
                text,
                style: monoStyle(context, size: 12, color: c.text),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l.reportHow,
              style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
            ),
          ],
        ),
      );
      final actions = [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.close),
        ),
        FilledButton(
          key: const ValueKey('report.copy'),
          onPressed: () {
            unawaited(Clipboard.setData(ClipboardData(text: text)));
            Navigator.pop(context);
            if (ScaffoldMessenger.maybeOf(context) case final messenger?) {
              showAnswerNotice(messenger, l.reportCopied);
            }
          },
          child: Text(l.copyAction),
        ),
      ];
      if (Vigia.of(context)) {
        return VigiaDialog(
          title: l.reportProblem,
          icon: Glyph.circleHelp,
          width: 610,
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: OwSpace.s10),
            child: body,
          ),
          actions: actions,
        );
      }
      return AlertDialog(
        title: Text(l.reportProblem),
        content: body,
        actions: actions,
      );
    },
  );
}
