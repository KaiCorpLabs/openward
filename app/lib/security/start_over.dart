import 'dart:async';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../l10n/formats.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/backups.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/widgets.dart';
import 'unlock.dart';
import 'backups.dart';

/// Whether the next start is with a new vault, which only the core knows:
/// read again when the user changes it.
class StartsOver extends Notifier<bool> {
  @override
  bool build() => ref.read(vaelikProvider).startsOver();
  Future<void> prepare() async {
    await ref.read(vaelikProvider).startOver();
    state = true;
  }

  Future<void> cancel() async {
    await ref.read(vaelikProvider).cancelStartOver();
    state = false;
  }
}

final startsOverProvider = NotifierProvider<StartsOver, bool>(StartsOver.new);

/// Guides from this vault to a new one: a copy first, then the change, which
/// the core makes when the app opens again.
Future<void> startOver(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const StartOverDialog(),
);

class StartOverDialog extends ConsumerStatefulWidget {
  const StartOverDialog({super.key});
  @override
  ConsumerState<StartOverDialog> createState() => _StartOverDialogState();
}

class _StartOverDialogState extends ConsumerState<StartOverDialog> {
  bool ready = false, busy = false;
  String? error;

  Future<void> run(Future<void> Function() change) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await change();
    } on Object catch (e) {
      if (mounted) {
        final l = context.l10n;
        setState(() => error = l.startOverFailed(errorReason(l, e)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final prepared = ref.watch(startsOverProvider);
    final change = ref.read(startsOverProvider.notifier);
    return AlertDialog(
      title: Text(l.startOverTitle),
      scrollable: true,
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (prepared)
              Text(l.startOverPending)
            else ...[
              Text(l.startOverBody),
              const SizedBox(height: 12),
              Text(l.startOverExposed),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => openBackup(context, format: BackupFormat.encrypted),
                child: Text(l.startOverSaveCopy),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const ValueKey('startOver.ready'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.startOverReady),
                value: ready,
                onChanged: busy
                    ? null
                    : (v) => setState(() => ready = v ?? false),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(error!, style: TextStyle(color: c.danger)),
            ],
          ],
        ),
      ),
      actions: [
        if (prepared) ...[
          TextButton(
            key: const ValueKey('startOver.cancel'),
            onPressed: busy
                ? null
                : () => run(() async {
                    await change.cancel();
                    if (context.mounted) Navigator.pop(context);
                  }),
            child: Text(l.startOverCancel),
          ),
          // A phone closes its apps itself.
          FilledButton(
            key: const ValueKey('startOver.quit'),
            onPressed: busy
                ? null
                : () {
                    Navigator.pop(context);
                    if (!Device.mobile) unawaited(quit());
                  },
            child: Text(Device.mobile ? l.close : l.startOverQuit),
          ),
        ] else ...[
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          OwBusyButton(
            key: const ValueKey('startOver.go'),
            busy: busy,
            onPressed: ready ? () => run(change.prepare) : null,
            label: l.startOverGo,
          ),
        ],
      ],
    );
  }
}

/// As closing the window: it asks first when sessions would be lost.
Future<void> quit() async {
  await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
}

/// In the settings: the way to a new vault, whether it is on its way, and
/// the vaults that were set aside.
class StartOverSection extends ConsumerStatefulWidget {
  const StartOverSection({
    required this.unlocked,
    required this.needed,
    super.key,
  });
  final bool unlocked;

  /// This vault has data, so no copy can be restored in it.
  final bool needed;
  @override
  ConsumerState<StartOverSection> createState() => _StartOverSectionState();
}

class _StartOverSectionState extends ConsumerState<StartOverSection> {
  Future<void> delete(PreviousVaultView previous, String date) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final app = ref.read(vaelikProvider);
    if (!await confirmDestructive(
      context,
      title: l.previousVaultDeleteTitle(date),
      body: l.previousVaultDeleteBody,
      action: l.delete,
      actionKey: const ValueKey('previousVault.delete'),
    )) {
      return;
    }
    try {
      await app.deletePreviousVault(name: previous.name);
    } on Object catch (e) {
      showErrorNotice(messenger, l.startOverFailed(errorReason(l, e)), e);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final muted = TextStyle(color: c.textMuted);
    final previous = ref.read(vaelikProvider).previousVaults();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (ref.watch(startsOverProvider)) ...[
          const SizedBox(height: 16),
          Text(l.startOverPending, style: TextStyle(color: c.warn)),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => startOver(context),
            child: Text(l.review),
          ),
        ] else if (widget.needed) ...[
          const SizedBox(height: 16),
          Text(l.startOverWhy, style: muted),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('startOver.open'),
            onPressed: () => startOver(context),
            child: Text(l.startOver),
          ),
        ],
        for (final p in previous) ...[
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final at = DateTime.fromMillisecondsSinceEpoch(p.at * 1000);
              final date =
                  '${shortDate(l, at, year: true)} '
                  '${timeFormat(l).format(at)}';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.previousVault(date)),
                  const SizedBox(height: 4),
                  Text(l.previousVaultBody, style: muted),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (Device.runsPrograms)
                        OutlinedButton(
                          onPressed: () => launchUrl(Uri.directory(p.path)),
                          child: Text(l.startupShowFolder),
                        ),
                      OutlinedButton(
                        onPressed: widget.unlocked
                            ? () => delete(p, date)
                            : null,
                        child: Text(l.previousVaultDelete),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}
