import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../core/save_file.dart';
import '../l10n/l10n.dart';
import '../keys/keys.dart';
import '../src/rust/api/backups.dart';
import '../src/rust/api/security.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;
import '../ui/tokens.dart';
import 'quarantine.dart';
import 'state.dart';
import 'unlock.dart';

class VaultBackups extends ConsumerWidget {
  const VaultBackups({super.key});
  Future<void> open(BuildContext context, {BackupFormat? format}) async {
    final to = format == null
        ? null
        : await chooseSave(
            format == BackupFormat.encrypted
                ? 'openward.owvault'
                : 'openward.json',
          );
    final path = format == null
        ? (await pickFile(
            types: const [
              XTypeGroup(label: 'OpenWard', extensions: ['owvault', 'json']),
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
      builder: (_) => VaultBackupDialog(path: path, format: format),
    );
    // On a phone, the copy just written goes where the user says.
    if (to != null && await File(to.path).exists()) {
      await to.finish();
    } else {
      await to?.cancel();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = owOf(context).colors;
    final unlocked = ref.watch(securityProvider).phase == VaultPhase.unlocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.backupTitle, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(l.backupScope, style: TextStyle(color: c.textMuted)),
        if (!unlocked) ...[
          const SizedBox(height: 8),
          Text(
            l.backupUnlockFirst,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: unlocked
                  ? () => open(context, format: BackupFormat.encrypted)
                  : null,
              child: Text(l.backupExportEncrypted),
            ),
            OutlinedButton(
              onPressed: unlocked
                  ? () => open(context, format: BackupFormat.json)
                  : null,
              child: Text(l.backupExportJson),
            ),
            OutlinedButton(
              onPressed: unlocked ? () => open(context) : null,
              child: Text(l.backupRestore),
            ),
          ],
        ),
      ],
    );
  }
}

/// `format == null` previews/restores; otherwise exports. Contents stay in Rust.
class VaultBackupDialog extends ConsumerStatefulWidget {
  const VaultBackupDialog({required this.path, this.format, super.key});
  final String path;
  final BackupFormat? format;
  @override
  ConsumerState<VaultBackupDialog> createState() => _VaultBackupDialogState();
}

class _VaultBackupDialogState extends ConsumerState<VaultBackupDialog> {
  final credential = TextEditingController();
  bool useKit = false, ack = false, busy = false;
  BackupPreview? preview;
  String? error;
  bool get restoring => widget.format == null;
  bool get plaintext => widget.format == BackupFormat.json;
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
    final app = ref.read(openWardProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final l = context.l10n;
    var leftOut = 0;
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
          await app.restoreVaultBackup(
            path: widget.path,
            credential: credential.text,
            useKit: useKit,
            expectedDigest: preview!.digest,
            confirmed: ack,
          );
          container.invalidate(libraryProvider);
          container.invalidate(keysProvider);
        } else {
          leftOut = await app.exportVaultBackup(
            path: widget.path,
            format: widget.format!,
            password: credential.text,
            acknowledgePlaintext: ack,
          );
        }
        if (mounted) {
          final message = restoring
              ? context.l10n.backupRestored
              : leftOut > 0
              ? context.l10n.backupExportedPartial(leftOut)
              : context.l10n.backupExported;
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(message),
              // Time to read that it is not whole.
              duration: Duration(seconds: leftOut > 0 ? 12 : 4),
            ),
          );
        }
      }
    } on Object catch (e) {
      if (!mounted) return showLateError(l.backupFailed, e);
      setState(
        () => error = !isVaultError(e, VaultErrorKind.credential)
            ? l.backupFailed
            : useKit
            ? l.vaultWrongKit
            : l.vaultWrongPassword,
      );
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
              if (restoring) ...[
                Text(l.backupRestoreExplain),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.backupUseKit),
                  value: useKit,
                  onChanged: busy
                      ? null
                      : (v) => setState(() {
                          useKit = v;
                          preview = null;
                          ack = false;
                        }),
                ),
                const SizedBox(height: 8),
                Text(
                  l.backupCredentialExplain,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                const SizedBox(height: 12),
              ],
              if (plaintext || restoring)
                VaultSecretField(
                  fieldKey: const ValueKey('backup.credential'),
                  controller: credential,
                  enabled: !busy,
                  label: restoring
                      ? l.backupSourceCredential
                      : l.vaultCurrentPassword,
                  onChanged: (_) => setState(() {
                    if (restoring) {
                      preview = null;
                      ack = false;
                    }
                  }),
                ),
              if (restoring) ...[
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
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: TextStyle(color: c.danger)),
              ],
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
