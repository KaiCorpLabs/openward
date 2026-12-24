import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../history/history.dart';
import '../home/recent.dart';
import '../keys/key_actions.dart' show revealFolder, revealLabel;
import '../keys/keys.dart';
import '../l10n/l10n.dart';
import '../logs/logs.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/quarantine.dart';
import '../tabs/tabs.dart';
import '../ui/confirm.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/chrome.dart';
import 'state.dart';
import 'unlock.dart' show owOf;

/// What did not open with the vault and the core set aside: read when it
/// is unlocked, and after each try. Empty while it is locked.
class QuarantineNotifier extends Notifier<List<QuarantineView>> {
  @override
  List<QuarantineView> build() {
    final visible = ref.watch(securityProvider.select(vaultVisible));
    if (visible) unawaited(_load());
    return const [];
  }

  bool get _visible => ref.mounted && vaultVisible(ref.read(securityProvider));

  Future<void> _load() async {
    try {
      final found = await ref.read(openWardProvider).quarantine();
      if (_visible) state = found;
    } on Object {
      // Locked again meanwhile: the next unlock reads it.
    }
  }

  /// Reads it all again; what opens now is back in the app.
  Future<void> retry() => _change((app) => app.retryQuarantine());

  /// Deletes for good what `items` are, unless they open by now.
  Future<void> discard(List<QuarantineView> items) => _change(
    (app) => app.discardQuarantine(keys: [for (final i in items) i.key]),
  );

  Future<void> _change(
    Future<List<QuarantineView>> Function(OpenWard app) change,
  ) async {
    // A document that opens again is read before anything writes on it.
    final history = ref.read(historyProvider.notifier)..hold();
    final recent = ref.read(recentProvider.notifier)..hold();
    try {
      final left = await change(ref.read(openWardProvider));
      if (_visible) state = left;
    } catch (_) {
      // Part of it may be done.
      if (ref.mounted) await _load();
      rethrow;
    } finally {
      if (ref.mounted) {
        history.reload();
        recent.reload();
        if (_visible) {
          ref.read(libraryProvider.notifier).refresh();
          ref.invalidate(keysProvider);
          ref.invalidate(logsProvider);
          ref.read(tabsProvider.notifier).restoreSshSessions();
        }
      }
    }
  }
}

final quarantineProvider =
    NotifierProvider<QuarantineNotifier, List<QuarantineView>>(
      QuarantineNotifier.new,
    );

/// The records of the vault among them: what a copy goes without.
int damagedRecords(List<QuarantineView> items) =>
    items.where((i) => i.kind == QuarantineKind.record).length;

String quarantineName(AppLocalizations l, QuarantineView i) => switch (i.kind) {
  QuarantineKind.record => l.quarantineRecord,
  QuarantineKind.history => l.quarantineHistory,
  QuarantineKind.recent => l.quarantineRecent,
  QuarantineKind.tabs => l.quarantineTabs,
  QuarantineKind.recording => l.quarantineRecording,
  QuarantineKind.recordings => l.quarantineRecordings,
};

String quarantineReason(AppLocalizations l, DamageKind d) => switch (d) {
  DamageKind.unauthenticated => l.damageUnauthenticated,
  DamageKind.missingKey => l.damageMissingKey,
  DamageKind.malformed => l.damageMalformed,
  DamageKind.refused => l.damageRefused,
  DamageKind.unsealed => l.damageUnsealed,
  DamageKind.unreadable => l.damageUnreadable,
};

Future<void> showQuarantine(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const QuarantineDialog(),
);

/// Over the app after unlocking: how many did not open, until it is closed
/// or there are none. The list is a click away, and in the settings.
class QuarantineNotice extends ConsumerStatefulWidget {
  const QuarantineNotice({this.top = true, super.key});

  /// Nothing above it: it makes room for the window's buttons.
  final bool top;

  @override
  ConsumerState<QuarantineNotice> createState() => _QuarantineNoticeState();
}

class _QuarantineNoticeState extends ConsumerState<QuarantineNotice> {
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final n = ref.watch(quarantineProvider).length;
    final buttons =
        widget.top && customTitleBar && !ref.watch(fullScreenProvider);
    return Material(
      color: c.warnSoft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.warnLine)),
        ),
        child: SafeArea(
          top: widget.top,
          bottom: false,
          child: Row(
            children: [
              if (buttons)
                const SizedBox(width: windowButtonsWidth, height: topBarHeight),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s4,
                    vertical: OwSpace.s2,
                  ),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      l.quarantineNotice(n),
                      style: TextStyle(color: c.text),
                    ),
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('quarantine.review'),
                style: TextButton.styleFrom(foregroundColor: c.text),
                onPressed: () => showQuarantine(appNavigator.currentContext!),
                child: Text(l.review),
              ),
              IconButton(
                key: const ValueKey('quarantine.dismiss'),
                tooltip: l.close,
                icon: const Icon(Icons.close, size: 16),
                onPressed: ref.read(quarantineSeenProvider.notifier).seen,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The notice was closed: not shown again until the next unlock.
class QuarantineSeen extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(securityProvider.select(vaultVisible));
    return false;
  }

  void seen() => state = true;
}

final quarantineSeenProvider = NotifierProvider<QuarantineSeen, bool>(
  QuarantineSeen.new,
);

/// Which they are and what can be done: try again, see the files, discard.
class QuarantineDialog extends ConsumerStatefulWidget {
  const QuarantineDialog({super.key});
  @override
  ConsumerState<QuarantineDialog> createState() => _QuarantineDialogState();
}

class _QuarantineDialogState extends ConsumerState<QuarantineDialog> {
  bool busy = false;

  /// What the last try came to.
  String? said;

  Future<void> run(Future<void> Function(QuarantineNotifier q) change) async {
    final before = ref.read(quarantineProvider).length;
    setState(() {
      busy = true;
      said = null;
    });
    String? result;
    try {
      await change(ref.read(quarantineProvider.notifier));
    } catch (e) {
      if (mounted) {
        final l = context.l10n;
        result = l.quarantineFailed(errorReason(l, e));
      }
    }
    if (!mounted) return;
    final left = ref.read(quarantineProvider).length;
    if (left == before) result ??= context.l10n.quarantineStill;
    setState(() {
      busy = false;
      said = result;
    });
  }

  Future<void> discard(List<QuarantineView> items) async {
    final l = context.l10n;
    final sure = await confirmDestructive(
      context,
      title: l.quarantineDiscardTitle(items.length),
      body: [
        l.quarantineDiscardBody,
        // Not known which: said of any.
        if (damagedRecords(items) > 0) l.quarantineDiscardRecords,
      ].join('\n\n'),
      action: l.quarantineDiscard,
    );
    if (sure && mounted) await run((q) => q.discard(items));
  }

  void reveal(List<QuarantineView> items) {
    final onlyLogs = items.every(
      (i) =>
          i.kind == QuarantineKind.recording ||
          i.kind == QuarantineKind.recordings,
    );
    unawaited(
      revealFolder(
        onlyLogs
            ? ref.read(openWardProvider).logsDir()
            : ref.read(settingsFileProvider).parent.path,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final items = ref.watch(quarantineProvider);
    // The folder itself is not to be thrown away.
    final discardable = [
      for (final i in items)
        if (i.kind != QuarantineKind.recordings) i,
    ];
    final small = TextStyle(fontSize: OwText.small, color: c.textMuted);
    return AlertDialog(
      title: Text(
        items.isEmpty ? l.quarantineNone : l.quarantineTitle(items.length),
      ),
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(items.isEmpty ? l.quarantineNoneBody : l.quarantineBody),
            if (damagedRecords(items) > 0) ...[
              const SizedBox(height: OwSpace.s4),
              Text(l.quarantineHostKeys),
            ],
            if (items.isNotEmpty) ...[
              const SizedBox(height: OwSpace.s5),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final i in items)
                      ListTile(
                        key: ValueKey('quarantine.${i.key}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(quarantineName(l, i)),
                        subtitle: Text(
                          [
                            quarantineReason(l, i.damage),
                            if (i.name.isNotEmpty) i.name,
                          ].join(' · '),
                          style: small,
                        ),
                        trailing: i.kind == QuarantineKind.recordings
                            ? null
                            : TextButton(
                                onPressed: busy ? null : () => discard([i]),
                                child: Text(l.quarantineDiscardEllipsis),
                              ),
                      ),
                  ],
                ),
              ),
            ],
            if (said case final text?) ...[
              const SizedBox(height: OwSpace.s4),
              Semantics(
                liveRegion: true,
                child: Text(text, style: TextStyle(color: c.danger)),
              ),
            ],
            if (busy) ...[
              const SizedBox(height: OwSpace.s4),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
      actions: [
        if (items.isNotEmpty) ...[
          if (discardable.length > 1)
            TextButton(
              key: const ValueKey('quarantine.discardAll'),
              style: TextButton.styleFrom(foregroundColor: c.danger),
              onPressed: busy ? null : () => discard(discardable),
              child: Text(l.quarantineDiscardAll),
            ),
          // A phone's folder is the app's own: no file manager opens it.
          if (Device.runsPrograms)
            OutlinedButton(
              key: const ValueKey('quarantine.folder'),
              onPressed: () => reveal(items),
              child: Text(revealLabel(l)),
            ),
          OutlinedButton(
            key: const ValueKey('quarantine.retry'),
            onPressed: busy ? null : () => run((q) => q.retry()),
            child: Text(l.quarantineRetry),
          ),
        ],
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(l.close),
        ),
      ],
    );
  }
}

/// In Settings → Security, while there are any.
class QuarantineSection extends ConsumerWidget {
  const QuarantineSection({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final n = ref.watch(quarantineProvider).length;
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: OwSpace.s4),
      child: Callout(
        tone: Tone.warn,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.quarantineTitle(n),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: OwSpace.s3),
            Text(l.quarantineBody),
            const SizedBox(height: OwSpace.s6),
            OutlinedButton(
              key: const ValueKey('settings.quarantine'),
              onPressed: () => showQuarantine(context),
              child: Text(l.review),
            ),
          ],
        ),
      ),
    );
  }
}
