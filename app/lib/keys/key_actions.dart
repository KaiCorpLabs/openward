// What can be done to a key from its row, besides copying and putting it
// on a server: renaming it, giving it another passphrase, exporting it,
// finding it in the file manager and deleting it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../core/save_file.dart';
import '../core/ssh_files.dart';
import '../core/vault_changes.dart';
import '../identities/identities.dart' show baseName;
import '../l10n/l10n.dart';
import '../src/rust/api/keychain.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'keys.dart';

/// How the file manager is called here, for «Show in …».
String revealLabel(AppLocalizations l) => Platform.isMacOS
    ? l.revealInFinder
    : Platform.isWindows
    ? l.revealInExplorer
    : l.revealInFolder;

/// A folder in the system's file manager.
Future<void> revealFolder(String dir) async {
  if (Platform.isMacOS) {
    await Process.run('open', [dir]);
  } else if (Platform.isWindows) {
    await Process.run('explorer', [dir]);
  } else {
    await launchUrl(Uri.directory(dir));
  }
}

/// The key's file in the file manager: chosen, where the system can.
Future<void> revealKey(WidgetRef ref, SshKey k) async {
  final file = ref.read(vaelikProvider).keyFilePath(path: k.path);
  if (Platform.isMacOS) {
    await Process.run('open', ['-R', file]);
  } else if (Platform.isWindows) {
    await Process.run('explorer', ['/select,', file]);
  } else {
    await launchUrl(Uri.directory(File(file).parent.path));
  }
}

/// A copy of the private key where the user says, readable only by them; if
/// that disk cannot keep it so, it is said.
Future<void> exportKey(BuildContext context, WidgetRef ref, SshKey k) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  // The dialogs of macOS and Windows ask before replacing a file; the one
  // of Linux does not.
  final asks = Theme.of(context).platform != TargetPlatform.linux;
  final to = await chooseSave(k.name);
  if (to == null) return;
  if (!context.mounted) return to.cancel();
  final app = ref.read(vaelikProvider);
  try {
    if (k.path.startsWith('vault:')) {
      final sure = await confirmDestructive(
        context,
        title: l.exportEllipsis,
        body: l.vaultExportKeyWarning,
        action: l.exportEllipsis,
      );
      if (!sure) return await to.cancel();
    }
    final replace = await File(to.path).exists();
    if (replace && !asks) {
      if (!context.mounted) return await to.cancel();
      final sure = await confirmDestructive(
        context,
        title: l.replaceFileTitle(baseName(to.path)),
        body: l.replaceFileBody(to.path),
        action: l.choiceReplace,
      );
      if (!sure) return await to.cancel();
    }
    final private = await app.exportKey(
      path: k.path,
      to: to.path,
      replace: replace,
    );
    if (!await to.finish()) return;
    showAnswerNotice(
      messenger,
      private
          ? l.keyExported(k.name, to.shown)
          : l.keyExportedExposed(k.name, to.shown),
      // Time to read that others can read it.
      duration: private ? null : const Duration(seconds: 12),
    );
  } catch (e) {
    await to.cancel();
    showErrorNotice(messenger, l.keyFailed, e);
  }
}

/// Asks, saying who uses it, then deletes it.
Future<void> deleteKey(BuildContext context, WidgetRef ref, SshKey k) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final changes = ref.read(vaultChangesProvider.notifier);
  final files = ref.read(sshFilesProvider.notifier);
  final stored = isStoredKey(k.path);
  final who = k.usedBy.join(', ');
  final sure = await confirmDestructive(
    context,
    title: l.deleteKeyTitle(k.name),
    body: [
      k.path.startsWith('enclave:')
          ? l.enclaveDelete
          : stored
          ? l.deleteStoredKeyBody
          : l.deleteKeyBody(k.path),
      if (k.usedBy.isNotEmpty)
        stored ? l.deleteStoredKeyUsed(who) : l.deleteKeyUsed(who),
    ].join('\n\n'),
    action: l.delete,
    actionKey: const ValueKey('key.delete.confirm'),
  );
  if (!sure) return;
  (String, Object)? failed;
  try {
    if (await changes.write((app) => app.deleteKey(path: k.path))
        case final f?) {
      failed = (keyFailureText(l, f, k.name, stored: stored), f);
    }
  } catch (e) {
    failed = (keyThrownText(l, e, l.deleteFailed(errorReason(l, e))), e);
  }
  // After a failure too, as in a rename: it may be gone.
  files.changed();
  if (failed case (final text, final e)?) {
    return showErrorNotice(messenger, text, e);
  }
  showAnswerNotice(messenger, l.keyDeleted(k.name));
}

/// A new name for the key; the hosts that use it follow.
Future<void> renameKey(BuildContext context, SshKey k) =>
    showDialog<void>(context: context, builder: (_) => _RenameKey(k));

/// Another passphrase for the key, or none.
Future<void> changeKeyPassphrase(BuildContext context, SshKey k) =>
    showDialog<void>(context: context, builder: (_) => _Passphrase(k));

class _RenameKey extends ConsumerStatefulWidget {
  const _RenameKey(this.k);

  final SshKey k;

  @override
  ConsumerState<_RenameKey> createState() => _RenameKeyState();
}

class _RenameKeyState extends ConsumerState<_RenameKey> {
  late final _name = TextEditingController(text: widget.k.name);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Enter reaches here while the button waits.
    if (_busy) return;
    final l = context.l10n;
    final name = _name.text.trim();
    if (name == widget.k.name) return Navigator.pop(context);
    // By the time it ends the dialog may be gone, and its `ref` with it.
    final changes = ref.read(vaultChangesProvider.notifier);
    final files = ref.read(sshFilesProvider.notifier);
    setState(() => _busy = true);
    (String, Object)? failed;
    try {
      final r = await changes.write(
        (app) => app.renameKey(path: widget.k.path, name: name),
      );
      if (r.failure case final f?) {
        final stored = isStoredKey(widget.k.path);
        failed = (keyFailureText(l, f, name, stored: stored), f);
      }
    } catch (e) {
      failed = (keyThrownText(l, e, saveErrorText(l, e)), e);
    }
    // After a failure too: a vault that locks meanwhile refuses the answer,
    // not the change, which may be made.
    files.changed();
    if (!mounted) {
      if (failed case (final text, final e)?) showLateError(text, e);
      return;
    }
    if (failed case (final text, _)?) {
      return setState(() {
        _busy = false;
        _error = text;
      });
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    return AlertDialog(
      title: Text(l.keyRenameTitle(widget.k.name)),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('key.rename.name'),
              controller: _name,
              autofocus: true,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                prefixText: isStoredKey(widget.k.path) ? null : '~/.ssh/',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l.keyRenameNote,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        OwBusyButton(
          key: const ValueKey('key.rename.save'),
          busy: _busy,
          onPressed: _save,
          label: l.rename,
        ),
      ],
    );
  }
}

class _Passphrase extends ConsumerStatefulWidget {
  const _Passphrase(this.k);

  final SshKey k;

  @override
  ConsumerState<_Passphrase> createState() => _PassphraseState();
}

class _PassphraseState extends ConsumerState<_Passphrase> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    // Dart cannot wipe strings; the fields at least let go of them.
    for (final c in [_old, _new, _again]) {
      c.clear();
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final l = context.l10n;
    if (_new.text != _again.text) {
      return setState(() => _error = l.passphrasesDiffer);
    }
    // As in the one above: it may end without the dialog.
    final changes = ref.read(vaultChangesProvider.notifier);
    final files = ref.read(sshFilesProvider.notifier);
    setState(() => _busy = true);
    (String, Object)? failed;
    try {
      final failure = await changes.write(
        (app) => app.changeKeyPassphrase(
          path: widget.k.path,
          old: widget.k.encrypted ? _old.text : null,
          new_: _new.text.isEmpty ? null : _new.text,
        ),
      );
      if (failure case final f?) {
        failed = (keyFailureText(l, f, widget.k.name), f);
      }
    } catch (e) {
      failed = (keyThrownText(l, e, saveErrorText(l, e)), e);
    }
    files.changed();
    if (!mounted) {
      // Locking closes this dialog: the window says it.
      if (failed case (final text, final e)?) showLateError(text, e);
      return;
    }
    if (failed case (final text, _)?) {
      return setState(() {
        _busy = false;
        _error = text;
      });
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    showAnswerNotice(messenger, l.keyPassphraseChanged(widget.k.name));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    Widget field(TextEditingController controller, String label, Key key) =>
        TextField(
          key: key,
          controller: controller,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(labelText: label),
        );
    return AlertDialog(
      title: Text(l.keyPassphraseTitle(widget.k.name)),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.k.encrypted) ...[
              field(
                _old,
                l.currentPassphrase,
                const ValueKey('key.passphrase.old'),
              ),
              const SizedBox(height: 10),
            ],
            field(_new, l.newPassphrase, const ValueKey('key.passphrase.new')),
            const SizedBox(height: 10),
            field(
              _again,
              l.repeatPassphrase,
              const ValueKey('key.passphrase.again'),
            ),
            const SizedBox(height: 10),
            Text(
              l.keyPassphraseEmpty,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
            if (_error case final e?) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(e, style: TextStyle(color: c.danger)),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        OwBusyButton(
          key: const ValueKey('key.passphrase.save'),
          busy: _busy,
          onPressed: _save,
          label: l.save,
        ),
      ],
    );
  }
}

/// A copy of the key's file in the vault; the file goes only if asked.
Future<void> storeKeyInVault(
  BuildContext context,
  WidgetRef ref,
  SshKey key,
) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final changes = ref.read(vaultChangesProvider.notifier);
  final files = ref.read(sshFilesProvider.notifier);
  final how = await showDialog<_StoreHow>(
    context: context,
    builder: (_) => const _StoreKey(),
  );
  if (how == null) return;
  try {
    final result = await changes.write(
      (app) => app.storeKeyFile(
        path: key.path,
        removeSource: how.remove,
        passphrase: how.passphrase,
      ),
    );
    if (result.failure case final failure?) {
      showErrorNotice(messenger, l.keyFailed, failure);
    }
  } catch (e) {
    showErrorNotice(messenger, keyThrownText(l, e, saveErrorText(l, e)), e);
  }
  files.changed();
}

typedef _StoreHow = ({String? passphrase, bool remove});

/// Its field's text lives as long as the dialog, which is still drawn while
/// it closes.
class _StoreKey extends StatefulWidget {
  const _StoreKey();

  @override
  State<_StoreKey> createState() => _StoreKeyState();
}

class _StoreKeyState extends State<_StoreKey> {
  final _phrase = TextEditingController();
  bool _remove = false;

  @override
  void dispose() {
    _phrase.clear();
    _phrase.dispose();
    super.dispose();
  }

  void _store() {
    final _StoreHow how = (
      passphrase: _phrase.text.isEmpty ? null : _phrase.text,
      remove: _remove,
    );
    Navigator.pop(context, how);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.vaultStoreKey),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l.vaultMoveKeyExplain),
          TextField(
            key: const ValueKey('key.store.passphrase'),
            controller: _phrase,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: l.vaultImportPassphrase),
          ),
          CheckboxListTile(
            key: const ValueKey('key.store.remove'),
            value: _remove,
            title: Text(l.vaultRemoveSource),
            onChanged: (v) => setState(() => _remove = v ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.vaultCancel),
        ),
        FilledButton(
          key: const ValueKey('key.store.save'),
          onPressed: _store,
          child: Text(l.vaultStoreKey),
        ),
      ],
    );
  }
}
