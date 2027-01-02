// The «Claves» page: the private keys in ~/.ssh, with their type and
// fingerprint and who uses them; making and bringing in keys, and putting
// one on a server.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform.dart' show touchFirst;
import '../core/vault_state.dart';
import '../identities/identities.dart' show certificatePill;
import '../l10n/l10n.dart';
import '../src/rust/api/keychain.dart';
import '../src/rust/api/security.dart';
import '../ui/announce.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_credential.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import 'key_actions.dart';
import 'key_dialogs.dart';
import 'keys.dart';

class KeysPage extends ConsumerStatefulWidget {
  const KeysPage({super.key});

  @override
  ConsumerState<KeysPage> createState() => _KeysPageState();
}

class _KeysPageState extends ConsumerState<KeysPage> {
  final _query = TextEditingController();

  /// The key just made or brought in, marked for a moment.
  String? _fresh;
  String? _note;

  @override
  void initState() {
    super.initState();
    // Files change outside Vaelik: read them again on each visit.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(keysProvider.notifier).readFiles();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _added(SshKey? key) {
    if (key == null) return;
    setState(() {
      _fresh = key.path;
      _note = isStoredKey(key.path)
          ? context.l10n.storedKeyAdded(key.name)
          : context.l10n.keyAdded(key.path);
    });
    announce(context, _note!);
  }

  Future<void> _copy(SshKey key) async {
    final l = context.l10n;
    final line = await ref.read(keysRepositoryProvider).publicLine(key.path);
    if (!mounted) return;
    if (line == null) {
      setState(() => _note = l.noPublicKey(key.name));
      return;
    }
    await Clipboard.setData(ClipboardData(text: line));
    if (!mounted) return;
    setState(() => _note = l.publicKeyCopied(key.name));
    announce(context, _note!);
  }

  Future<void> _upload(SshKey key) async {
    final line = await ref.read(keysRepositoryProvider).publicLine(key.path);
    if (!mounted) return;
    if (line == null) {
      setState(() => _note = context.l10n.noPublicKey(key.name));
      return;
    }
    await showInstallKeyDialog(context, key, line);
  }

  /// What tells each row apart, by the key's path: its name, and its path
  /// too if one before it has that name (a file and its copy in the vault).
  static Map<String, String> _rowIds(List<SshKey> keys) {
    final names = <String>{};
    return {
      for (final k in keys)
        k.path: names.add(k.name) ? k.name : '${k.name} ${k.path}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final result = ref.watch(keysProvider);
    final all = result.value ?? const <SshKey>[];
    final q = _query.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? all
        : [
            for (final k in all)
              if ([
                k.name,
                k.comment ?? '',
                k.fingerprint ?? '',
                k.algorithm ?? '',
                ...k.usedBy,
              ].any((s) => s.toLowerCase().contains(q)))
                k,
          ];
    // Of all of them: what the filter hides does not change a row's.
    final ids = _rowIds(all);
    final empty = Vigia.of(context) && result.hasValue && all.isEmpty;
    final actions = Wrap(
      alignment: empty ? WrapAlignment.center : WrapAlignment.start,
      spacing: OwSpace.s4,
      runSpacing: OwSpace.s4,
      children: [
        if (Vigia.of(context))
          VigiaButton(
            l.importKeyAction,
            icon: Glyph.fileUp,
            key: const ValueKey('keys.import'),
            onPressed: () async => _added(await showImportKeyDialog(context)),
          )
        else
          OutlinedButton.icon(
            key: const ValueKey('keys.import'),
            onPressed: () async => _added(await showImportKeyDialog(context)),
            icon: const Icon(Icons.file_download_outlined, size: 16),
            label: Text(l.importKeyAction),
          ),
        if (Vigia.of(context))
          VigiaButton(
            l.newKeyAction,
            icon: Glyph.plus,
            tone: VigiaTone.primary,
            key: const ValueKey('keys.new'),
            onPressed: () async => _added(await showNewKeyDialog(context)),
          )
        else
          FilledButton.icon(
            key: const ValueKey('keys.new'),
            onPressed: () async => _added(await showNewKeyDialog(context)),
            icon: const Icon(Icons.add, size: 16),
            label: Text(l.newKeyAction),
          ),
      ],
    );
    return ColoredBox(
      color: c.surface,
      child: ListView(
        padding: libraryPadding(context),
        children: [
          OwPageHeader(
            title: l.keys,
            intro: empty
                ? null
                : ref.watch(securityProvider.select((s) => s.phase)) ==
                      VaultPhase.legacy
                ? l.keysIntro
                : l.keysIntroVault,
            action: empty ? null : actions,
          ),
          const SizedBox(height: 16),
          if (!empty)
            OwFilterField(
              key: const ValueKey('keys.query'),
              controller: _query,
              hint: l.searchKeys,
              onChanged: (_) => setState(() {}),
            ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s5),
              child: Text(_note!, style: TextStyle(color: c.textMuted)),
            ),
          const SizedBox(height: 12),
          if (result.isLoading) const LinearProgressIndicator(),
          if (result.hasError)
            Row(
              children: [
                Expanded(child: Text(l.errInternal)),
                TextButton(
                  onPressed: () => ref.read(keysProvider.notifier).readFiles(),
                  child: Text(l.retry),
                ),
              ],
            ),
          if (result.hasValue && all.isEmpty)
            OwEmptyState(
              icon: Icons.key_outlined,
              title: l.noKeys,
              body: empty ? l.vigiaEmptyKeys : l.noKeysBody,
              action: empty ? actions : null,
            )
          else if (result.hasValue && shown.isEmpty)
            OwEmptyState.noMatch(
              filter: _query.text.trim(),
              onClear: () => setState(_query.clear),
            )
          else if (shown.isNotEmpty)
            if (Vigia.of(context))
              for (final k in shown) _row(context, k, ids[k.path]!)
            else
              OwDataTable(
                widths: _widths,
                headings: [
                  l.keyColumn,
                  l.typeAndFingerprint,
                  l.protection,
                  l.usedBy,
                  '',
                ],
                hideBelow: const [null, null, 600, 700, null],
                rows: [for (final k in shown) _row(context, k, ids[k.path]!)],
              ),
        ],
      ),
    );
  }

  // The last one, in 320 of width, a button for a finger.
  List<double> get _widths => [1.5, 1.9, 0.9, 1.2, touchFirst ? 0.95 : 0.8];

  Widget _row(BuildContext context, SshKey k, String id) {
    final c = context.ow.colors;
    final l = context.l10n;
    final fresh = k.path == _fresh;
    final desktop = Vigia.of(context);
    final cells = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isStoredKey(k.path) ? k.name : k.path,
            overflow: desktop ? TextOverflow.visible : TextOverflow.ellipsis,
            style: monoStyle(context, size: 12, color: c.text),
          ),
          if (k.comment != null)
            Text(
              k.comment!,
              overflow: desktop ? TextOverflow.visible : TextOverflow.ellipsis,
              style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
            ),
          if (k.certificate)
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s1),
              child: certificatePill(
                l,
                expired:
                    k.certificateUntilMs != null &&
                    k.certificateUntilMs! <=
                        DateTime.now().millisecondsSinceEpoch,
                untilMs: k.certificateUntilMs,
                plain: l.withCertificate,
              ),
            ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (k.damaged)
            Text(l.keyDamaged, style: TextStyle(color: c.warn))
          else ...[
            Text(k.algorithm ?? l.unknownKeyType),
            Text(
              k.fingerprint ?? l.fingerprintNeedsPublic,
              overflow: desktop ? TextOverflow.visible : TextOverflow.ellipsis,
              style: monoStyle(context, size: 12, color: c.textSubtle),
            ),
          ],
        ],
      ),
      if (k.path.startsWith('enclave:'))
        Row(
          children: [
            Icon(Icons.fingerprint, size: 14, color: c.accentText),
            const SizedBox(width: 6),
            Flexible(child: Text(l.enclaveStored)),
          ],
        )
      else if (k.securityKey)
        // Its secret is on the key: no passphrase to warn about.
        Row(
          children: [
            Icon(Icons.usb, size: 14, color: c.accentText),
            const SizedBox(width: 6),
            Flexible(child: Text(l.securityKeyPill)),
          ],
        )
      else
        Row(
          children: [
            // Open and in amber without a passphrase: a closed lock would
            // say the opposite.
            Icon(
              (k.encrypted || k.path.startsWith('vault:'))
                  ? Icons.lock_outline
                  : Icons.lock_open,
              size: 14,
              color: (k.encrypted || k.path.startsWith('vault:'))
                  ? c.accentText
                  : c.warn,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                k.path.startsWith('vault:')
                    ? l.vaultStoredKey
                    : k.encrypted
                    ? l.withPassphrase
                    : l.withoutPassphrase,
                style: TextStyle(
                  color: (k.encrypted || k.path.startsWith('vault:'))
                      ? c.text
                      : c.warn,
                ),
              ),
            ),
          ],
        ),
      Text(
        k.usedBy.isEmpty ? '—' : k.usedBy.join(', '),
        overflow: desktop ? TextOverflow.visible : TextOverflow.ellipsis,
        maxLines: desktop ? null : 2,
        style: TextStyle(color: k.usedBy.isEmpty ? c.textSubtle : c.text),
      ),
      // Narrow, the buttons go on to a second line.
      Wrap(
        alignment: WrapAlignment.end,
        children: [
          if (!k.damaged) ...[
            if (desktop)
              VigiaAction(
                Glyph.copy,
                l.copyPublicKey,
                key: ValueKey('key.copy.$id'),
                onPressed: () => _copy(k),
              )
            else
              IconButton(
                key: ValueKey('key.copy.$id'),
                tooltip: l.copyPublicKey,
                iconSize: 15,
                visualDensity: OwSize.density,
                icon: const Icon(Icons.copy_outlined),
                onPressed: () => _copy(k),
              ),
            if (desktop)
              VigiaAction(
                Glyph.upload,
                l.installKeyAction,
                key: ValueKey('key.upload.$id'),
                onPressed: () => _upload(k),
              )
            else
              IconButton(
                key: ValueKey('key.upload.$id'),
                tooltip: l.installKeyAction,
                iconSize: 15,
                visualDensity: OwSize.density,
                icon: const Icon(Icons.cloud_upload_outlined),
                onPressed: () => _upload(k),
              ),
          ],
          PopupMenuButton<VoidCallback>(
            key: ValueKey('key.menu.$id'),
            tooltip: l.moreActions,
            iconSize: 15,
            icon: desktop
                ? VigiaIcon(Glyph.ellipsis, semanticLabel: l.moreActions)
                : const Icon(Icons.more_horiz),
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              for (final (text, action) in [
                if (!k.damaged) (l.renameEllipsis, () => renameKey(context, k)),
                if (!k.damaged && !k.path.startsWith('enclave:')) ...[
                  (
                    l.keyPassphraseEllipsis,
                    () => changeKeyPassphrase(context, k),
                  ),
                  (l.exportEllipsis, () => exportKey(context, ref, k)),
                ],
                if (!isStoredKey(k.path))
                  (revealLabel(l), () => revealKey(ref, k)),
                if (!isStoredKey(k.path) &&
                    ref.read(securityProvider).phase == VaultPhase.unlocked)
                  (l.vaultStoreKey, () => storeKeyInVault(context, ref, k)),
                (l.deleteEllipsis, () => deleteKey(context, ref, k)),
              ])
                PopupMenuItem(
                  value: action,
                  height: OwSize.control(36),
                  child: Text(text),
                ),
            ],
          ),
        ],
      ),
    ];
    if (desktop) {
      return VigiaCredential(
        key: ValueKey('key.$id'),
        icon: Glyph.keyRound,
        title: cells.first,
        actions: cells.last,
        facts: [
          (l.typeAndFingerprint, cells[1], 6),
          (l.protection, cells[2], 3),
          (l.usedBy, cells[3], 3),
        ],
        highlight: fresh,
      );
    }
    return OwTableRow(
      key: ValueKey('key.$id'),
      color: fresh ? c.accentSoft.withValues(alpha: 0.5) : null,
      widths: _widths,
      cells: cells,
    );
  }
}
