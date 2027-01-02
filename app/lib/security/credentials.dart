import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../core/vault_changes.dart';
import '../core/vault_state.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/credentials.dart';
import '../src/rust/api/security.dart';
import '../ui/confirm.dart';
import '../settings/setting_row.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'unlock.dart';

final savedCredentialsProvider = FutureProvider<List<SavedCredential>>((
  ref,
) async {
  if (ref.watch(securityProvider).phase != VaultPhase.unlocked) return [];
  // What is there stays until the new ones come: watched, it would show as
  // if it had nothing yet.
  ref.listen(vaultChangesProvider, (_, _) => ref.invalidateSelf());
  return ref.read(vaelikProvider).savedCredentials();
});

class StoredCredentials extends ConsumerWidget {
  const StoredCredentials({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = owOf(context);
    final c = ow.colors;
    if (ref.watch(securityProvider).phase != VaultPhase.unlocked) {
      return const SizedBox.shrink();
    }
    return ref
        .watch(savedCredentialsProvider)
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) =>
              Text(l.errStorage, style: TextStyle(color: c.danger)),
          data: (entries) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionLabel(l.vaultSavedCredentials),
              const SizedBox(height: OwSpace.s4),
              Text(
                l.vaultCredentialExplain,
                style: TextStyle(
                  fontSize: OwText.small,
                  height: 1.4,
                  color: c.textMuted,
                ),
              ),
              const SizedBox(height: OwSpace.s4),
              if (entries.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s6,
                    vertical: OwSpace.s5,
                  ),
                  decoration: BoxDecoration(
                    color: c.sunken,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(ow.shape.radius),
                  ),
                  child: Text(
                    l.vaultCredentialsEmpty,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                )
              else
                for (final entry in entries)
                  SettingRow(
                    label: entry.label,
                    help: entry.kind == CredentialKind.password
                        ? l.vaultCredentialPassword
                        : l.vaultCredentialPassphrase,
                    control: IconButton(
                      style: IconButton.styleFrom(
                        minimumSize: const Size(40, 40),
                      ),
                      icon: const Icon(Icons.delete_outline),
                      tooltip: l.delete,
                      onPressed: () async {
                        final changes = ref.read(vaultChangesProvider.notifier);
                        final messenger = ScaffoldMessenger.of(context);
                        final sure = await confirmDestructive(
                          context,
                          title: l.forgetCredentialTitle(entry.label),
                          body: l.forgetCredentialBody,
                          action: l.delete,
                          actionKey: const ValueKey(
                            'credential.delete.confirm',
                          ),
                        );
                        if (!sure) return;
                        try {
                          await changes.write(
                            (app) => app.forgetCredential(id: entry.id),
                          );
                        } on Object catch (e) {
                          if (!messenger.mounted) return;
                          showErrorNotice(
                            messenger,
                            l.deleteFailed(errorReason(l, e)),
                            e,
                          );
                        }
                      },
                    ),
                  ),
            ],
          ),
        );
  }
}
