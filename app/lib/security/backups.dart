import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/library.dart';
import '../core/providers.dart';
import '../core/save_file.dart';
import '../core/vault_changes.dart';
import '../core/vault_state.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/backups.dart';
import '../src/rust/api/security.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import '../settings/setting_row.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'failure.dart';
import 'quarantine.dart';
import 'settings.dart';
import 'start_over.dart';
import 'state.dart';
import 'unlock.dart';

/// A copy the user chose to restore, once this vault has a password and a
/// kit: setting them closes whatever was open.
class PendingRestore extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool value) => state = value;
}

final pendingRestoreProvider = NotifierProvider<PendingRestore, bool>(
  PendingRestore.new,
);

/// Goes on with a [pendingRestoreProvider] once the vault takes it.
class RestoreWhenReady extends ConsumerStatefulWidget {
  const RestoreWhenReady({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<RestoreWhenReady> createState() => _RestoreWhenReadyState();
}

class _RestoreWhenReadyState extends ConsumerState<RestoreWhenReady> {
  @override
  Widget build(BuildContext context) {
    final protected =
        ref.watch(securityProvider).phase == VaultPhase.unlocked &&
        !ref.watch(vaultNeedsPasswordProvider);
    if (ref.watch(pendingRestoreProvider) && protected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !ref.read(pendingRestoreProvider)) return;
        ref.read(pendingRestoreProvider.notifier).set(false);
        unawaited(openBackup(this.context));
      });
    }
    return widget.child;
  }
}

/// Restores a copy into this vault, which first gets a password and a kit if
/// it has none.
Future<void> restoreCopy(BuildContext context, WidgetRef ref) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // Reading the vault while it changes would wait for it.
  bool unprotected() => switch (container.read(securityProvider).phase) {
    VaultPhase.legacy || VaultPhase.legacyPaused => true,
    VaultPhase.unlocked => container.read(vaultNeedsPasswordProvider),
    _ => false,
  };
  if (!unprotected()) return openBackup(context);
  final pending = container.read(pendingRestoreProvider.notifier)..set(true);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const VaultSetup(),
  );
  // Closed without finishing.
  if (unprotected()) pending.set(false);
}

/// Saves a copy in `format`, or restores one when it is null.
Future<void> openBackup(BuildContext context, {BackupFormat? format}) async {
  if (format == null) {
    final app = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(vaelikProvider);
    if (!app.vaultTakesARestore()) return startOver(context);
  }
  final to = format == null
      ? null
      : await chooseSave(
          datedName('vaelik', format == BackupFormat.json ? 'json' : 'vaelik'),
        );
  final path = format == null
      ? (await pickFile(
          types: const [
            // `owvault` was 0.4's: it does not open, and picking one says
            // what to do instead.
            XTypeGroup(
              label: 'Vaelik',
              extensions: ['vaelik', 'json', 'owvault'],
            ),
          ],
        ))?.path
      : to?.path;
  if (path == null || !context.mounted) {
    await to?.cancel();
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        VaultBackupDialog(path: path, format: format, keep: to?.finish),
  );
  await to?.cancel();
}

class VaultBackups extends ConsumerWidget {
  const VaultBackups({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final unlocked = ref.watch(securityProvider).phase == VaultPhase.unlocked;
    // What is saved or deleted decides whether it is empty.
    ref.watch(libraryProvider);
    final restores = unlocked && ref.read(vaelikProvider).vaultTakesARestore();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l.backupTitle),
        const SizedBox(height: OwSpace.s4),
        Text(
          unlocked ? l.backupScope : l.backupUnlockFirst,
          style: TextStyle(
            fontSize: OwText.small,
            height: 1.4,
            color: c.textMuted,
          ),
        ),
        SettingRow(
          label: l.backupExportEncrypted,
          help: l.backupEncryptedHelp,
          control: OutlinedButton(
            key: const ValueKey('backup.export'),
            onPressed: unlocked
                ? () => openBackup(context, format: BackupFormat.encrypted)
                : null,
            child: Text(l.exportEllipsis),
          ),
        ),
        SettingRow(
          label: l.backupExportJson,
          help: l.backupJsonHelp,
          control: OutlinedButton(
            key: const ValueKey('backup.exportJson'),
            onPressed: unlocked
                ? () => openBackup(context, format: BackupFormat.json)
                : null,
            child: Text(l.exportEllipsis),
          ),
        ),
        SettingRow(
          label: l.backupRestore,
          help: l.backupRestoreHelp,
          control: OutlinedButton(
            key: const ValueKey('backup.restore'),
            onPressed: restores ? () => openBackup(context) : null,
            child: Text(l.backupRestoreAction),
          ),
        ),
        StartOverSection(unlocked: unlocked, needed: unlocked && !restores),
      ],
    );
  }
}

/// `format == null` previews/restores; otherwise exports. Contents stay in Rust.
class VaultBackupDialog extends ConsumerStatefulWidget {
  const VaultBackupDialog({
    required this.path,
    this.format,
    this.keep,
    super.key,
  });
  final String path;
  final BackupFormat? format;

  /// Takes the copy just written where the user says, on a phone; false if
  /// they chose nowhere.
  final Future<bool> Function()? keep;
  @override
  ConsumerState<VaultBackupDialog> createState() => _VaultBackupDialogState();
}

class _VaultBackupDialogState extends ConsumerState<VaultBackupDialog> {
  final credential = TextEditingController();
  bool withKit = false, kitOnly = false, ack = false, busy = false;

  /// What the file to restore says it is.
  BackupFormat? found;
  BackupPreview? preview;
  String? error;

  /// What the core said, when `error` does not say all of it.
  Object? cause;
  bool get restoring => widget.format == null;
  bool get plaintext => widget.format == BackupFormat.json;
  bool get useKit => withKit || found == BackupFormat.kitOnly;

  @override
  void initState() {
    super.initState();
    if (restoring) unawaited(identify());
  }

  Future<void> identify() async {
    setState(() => busy = true);
    try {
      final format = await ref
          .read(vaelikProvider)
          .vaultBackupFormat(path: widget.path);
      if (mounted) setState(() => found = format);
    } on Object catch (e) {
      if (mounted) setState(() => fail(context.l10n, e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void fail(AppLocalizations l, Object e) {
    cause = null;
    if (isVaultError(e, VaultErrorKind.exists)) {
      error = l.backupExists;
    } else if (isVaultError(e, VaultErrorKind.credential)) {
      error = useKit ? l.vaultWrongKit : l.vaultWrongPassword;
    } else {
      error = l.backupFailed(errorReason(l, e));
      cause = e;
    }
  }

  @override
  void dispose() {
    credential.clear();
    credential.dispose();
    super.dispose();
  }

  Future<void> act({bool inspect = false}) async {
    setState(() {
      busy = true;
      error = null;
      if (inspect) {
        preview = null;
        ack = false;
      }
    });
    final app = ref.read(vaelikProvider);
    final changes = ref.read(vaultChangesProvider.notifier);
    final l = context.l10n;
    var leftOut = 0;
    var kept = true;
    try {
      if (inspect) {
        final result = await app.previewVaultBackup(
          path: widget.path,
          credential: credential.text,
          useKit: useKit,
        );
        if (mounted) setState(() => preview = result);
      } else {
        if (restoring) {
          await changes.write(
            (app) => app.restoreVaultBackup(
              path: widget.path,
              credential: credential.text,
              useKit: useKit,
              expectedDigest: preview!.digest,
              confirmed: ack,
            ),
          );
        } else {
          leftOut = await app.exportVaultBackup(
            path: widget.path,
            format: kitOnly ? BackupFormat.kitOnly : widget.format!,
            password: credential.text,
            acknowledgePlaintext: ack,
          );
          kept = await widget.keep?.call() ?? true;
        }
        if (mounted) {
          final message = restoring
              ? context.l10n.backupRestored
              : !kept
              ? context.l10n.backupNotKept
              : leftOut > 0
              ? context.l10n.backupExportedPartial(leftOut)
              : kitOnly
              ? context.l10n.backupExportedKitOnly
              : context.l10n.backupExported;
          Navigator.of(context).pop();
          showAnswerNotice(
            ScaffoldMessenger.of(context),
            message,
            // Time to read that it is not whole.
            duration: Duration(seconds: leftOut > 0 ? 12 : 4),
          );
        }
      }
    } on Object catch (e) {
      if (!mounted) {
        return showLateError(l.backupFailed(errorReason(l, e)), e);
      }
      setState(() => fail(l, e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final damaged = restoring
        ? 0
        : damagedRecords(ref.watch(quarantineProvider));
    final secret = restoring
        ? found == BackupFormat.encrypted || found == BackupFormat.kitOnly
        : plaintext;
    final ready = restoring
        ? preview != null && preview!.destinationEmpty && ack
        : !plaintext || ack && credential.text.isNotEmpty;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(
          restoring
              ? l.backupRestore
              : plaintext
              ? l.backupExportJson
              : l.backupExportEncrypted,
        ),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.backupScope),
              const SizedBox(height: 12),
              if (damaged > 0) ...[
                Text(
                  l.backupWithoutDamaged(damaged),
                  style: TextStyle(color: c.danger),
                ),
                const SizedBox(height: 12),
              ],
              if (plaintext) ...[
                Text(l.backupPlaintextWarning),
                const SizedBox(height: 12),
              ],
              if (!restoring && !plaintext) ...[
                Text(l.backupStrength),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('backup.kitOnly'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.backupKitOnly),
                  subtitle: Text(l.backupKitOnlyExplain),
                  value: kitOnly,
                  onChanged: busy ? null : (v) => setState(() => kitOnly = v),
                ),
              ],
              if (restoring) ...[
                Text(l.backupRestoreExplain),
                const SizedBox(height: 8),
              ],
              if (found == BackupFormat.encrypted) ...[
                SwitchListTile(
                  key: const ValueKey('backup.withKit'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.backupUseKit),
                  value: withKit,
                  onChanged: busy
                      ? null
                      : (v) => setState(() {
                          withKit = v;
                          preview = null;
                          ack = false;
                        }),
                ),
                const SizedBox(height: 8),
              ],
              if (found case final format?) ...[
                Text(
                  switch (format) {
                    BackupFormat.encrypted => l.backupCredentialExplain,
                    BackupFormat.kitOnly => l.backupOnlyKitOpens,
                    BackupFormat.json => l.backupJsonOpens,
                  },
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                const SizedBox(height: 12),
              ],
              if (secret)
                VaultSecretField(
                  fieldKey: const ValueKey('backup.credential'),
                  controller: credential,
                  enabled: !busy,
                  label: !restoring
                      ? l.vaultCurrentPassword
                      : useKit
                      ? l.vaultKit
                      : l.vaultPassword,
                  onChanged: (_) => setState(() {
                    if (restoring) {
                      preview = null;
                      ack = false;
                    }
                  }),
                ),
              if (found != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  key: const ValueKey('backup.preview'),
                  onPressed: busy ? null : () => act(inspect: true),
                  child: Text(l.backupPreview),
                ),
              ],
              if (preview case final p?) ...[
                const SizedBox(height: 12),
                Text(l.backupSummary(p.items, p.secrets, p.unreadable)),
                if (!p.destinationEmpty) ...[
                  const SizedBox(height: 8),
                  Text(l.backupNeedsEmpty, style: TextStyle(color: c.danger)),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () {
                            final navigator = Navigator.of(context);
                            navigator.pop();
                            unawaited(startOver(navigator.context));
                          },
                    child: Text(l.startOver),
                  ),
                ],
                if (p.format == BackupFormat.json) ...[
                  const SizedBox(height: 8),
                  Text(l.backupPlaintextWarning),
                ],
              ],
              if (plaintext || restoring && preview != null) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const ValueKey('backup.confirm'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    restoring ? l.backupConfirmRestore : l.backupAcknowledge,
                  ),
                  value: ack,
                  onChanged: busy
                      ? null
                      : (v) => setState(() => ack = v ?? false),
                ),
              ],
              if (error case final text?) VaultFailure(text, cause: cause),
              if (busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            key: const ValueKey('backup.submit'),
            onPressed: busy || !ready ? null : () => act(),
            child: Text(restoring ? l.backupRestore : l.backupSave),
          ),
        ],
      ),
    );
  }
}
