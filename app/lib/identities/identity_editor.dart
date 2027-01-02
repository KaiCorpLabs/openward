import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/vault_changes.dart';
import '../hosts/editors.dart';
import '../keys/key_dialogs.dart' show showImportKeyDialog;
import '../l10n/l10n.dart';
import '../keys/key_picker.dart';
import '../src/rust/api/identities.dart';
import '../src/rust/api/vault.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'identities.dart';
import 'key_inspection.dart';

/// Creates (no `id`) or edits an identity in the side panel. Returns the
/// id of what was saved, or null.
Future<String?> showIdentityEditor(
  BuildContext context,
  WidgetRef ref, {
  String? id,
}) async {
  IdentityView? initial;
  try {
    if (id != null) initial = await ref.read(vaelikProvider).identity(id: id);
  } catch (error) {
    if (context.mounted) await showErrorDetails(context, error);
    return null;
  }
  if (!context.mounted) return null;
  String? saved;
  await showSidePanel(
    context,
    (_) => _IdentityEditor(initial: initial, onSaved: (s) => saved = s),
  );
  return saved;
}

class _IdentityEditor extends ConsumerStatefulWidget {
  const _IdentityEditor({this.initial, required this.onSaved});

  final IdentityView? initial;
  final ValueChanged<String> onSaved;

  @override
  ConsumerState<_IdentityEditor> createState() => _IdentityEditorState();
}

class _IdentityEditorState extends ConsumerState<_IdentityEditor> {
  late final IdentityView? _old = widget.initial;
  late final _label = TextEditingController(text: _old?.spec.label ?? '');
  late final _user = TextEditingController(text: _old?.spec.user ?? '');
  late final _socket = TextEditingController(
    text: _old?.spec.agentSocket ?? '',
  );
  final _typed = TextEditingController();
  late final List<String> _keys = [...?_old?.spec.identityFiles];
  late final List<String> _certs = [...?_old?.spec.certificateFiles];
  late AgentKind _agent = _old?.spec.agent ?? AgentKind.system;
  late bool _only = _old?.spec.identitiesOnly ?? false;
  String? _error;
  Object? _cause;

  String _snapshot() => [
    _label.text,
    _user.text,
    _socket.text,
    _typed.text,
    ..._keys,
    '',
    ..._certs,
    _agent,
    _only,
  ].join('\u0000');

  @override
  void dispose() {
    for (final c in [_label, _user, _socket, _typed]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _sshDir {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '';
    return '$home${Platform.pathSeparator}.ssh';
  }

  Future<String?> _pick() async {
    // A phone hands over a copy, not the file: into the vault with it.
    if (!Device.userFiles) return (await showImportKeyDialog(context))?.path;
    final file = await openFile(initialDirectory: _sshDir);
    return file == null ? null : tildePath(file.path);
  }

  Future<void> _addKey() async {
    final path = await showSshKeyPicker(context);
    if (mounted && path != null && !_keys.contains(path)) {
      setState(() => _keys.add(path));
    }
  }

  void _addTyped() {
    final path = tildePath(_typed.text.trim());
    if (path.isEmpty) return;
    setState(() {
      if (!_keys.contains(path)) _keys.add(path);
      _typed.clear();
    });
  }

  Future<void> _addCert() async {
    final path = await _pick();
    if (mounted && path != null && !_certs.contains(path)) {
      setState(() => _certs.add(path));
    }
  }

  IdentitySpec _spec() => IdentitySpec(
    label: _label.text.trim(),
    user: _user.text.trim().isEmpty ? null : _user.text.trim(),
    identityFiles: _keys,
    certificateFiles: _certs,
    identitiesOnly: _only,
    agent: _agent,
    agentSocket: _agent == AgentKind.socket ? _socket.text.trim() : '',
  );

  Future<void> _save() async {
    final l = context.l10n;
    // Typed and not added: it is meant to go too.
    _addTyped();
    _cause = null;
    if (_label.text.trim().isEmpty) {
      return setState(() => _error = l.identityNeedsName);
    }
    if (_agent == AgentKind.socket && _socket.text.trim().isEmpty) {
      return setState(() => _error = l.missingSocket);
    }
    final changes = ref.read(vaultChangesProvider.notifier);
    try {
      final old = _old;
      final id = await changes.write((app) async {
        if (old == null) return app.createIdentity(spec: _spec());
        await app.updateIdentity(id: old.id, rev: old.rev, spec: _spec());
        return old.id;
      });
      widget.onSaved(id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return showLateError(saveErrorText(l, e), e);
      setState(() {
        _error = saveErrorText(l, e);
        _cause = e;
      });
    }
  }

  Future<void> _delete() async {
    final old = _old;
    if (old == null) return;
    final l = context.l10n;
    final sure = await confirmDestructive(
      context,
      title: l.deleteIdentityTitle(old.spec.label),
      body: old.hostCount > 0
          ? l.deleteIdentityBody(old.hostCount)
          : l.deleteIdentityUnused,
      action: l.delete,
      actionKey: const ValueKey('identity.delete.confirm'),
    );
    if (!sure || !mounted) return;
    final changes = ref.read(vaultChangesProvider.notifier);
    try {
      await changes.write((app) => app.delete(id: old.id));
    } catch (e) {
      final text = l.deleteFailed(errorReason(l, e));
      if (!mounted) return showLateError(text, e);
      return setState(() {
        _error = text;
        _cause = e;
      });
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final mono = monoStyle(context, size: 13, color: c.text);
    final old = _old;
    Widget labelled(String text, Widget field, {String? hint}) =>
        EditorFieldRow(
          text,
          hint == null
              ? field
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field,
                    const SizedBox(height: 4),
                    Text(
                      hint,
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: c.textSubtle,
                      ),
                    ),
                  ],
                ),
          reset: false,
        );
    // Past the labels, under the fields.
    Widget under(Widget child) => Padding(
      padding: const EdgeInsets.only(
        left: editorLabelWidth,
        bottom: OwSpace.s5,
      ),
      child: child,
    );
    return EditorFrame(
      title: old == null ? l.newIdentity : l.editIdentity,
      subtitle: old == null
          ? l.identityEditorHint
          : old.chooserIds.isEmpty
          ? l.usedByNobody
          : l.identityUsedBy(usedByText(l, old)),
      error: _error,
      errorCause: _cause,
      onSave: _save,
      onDelete: old == null ? null : _delete,
      snapshot: _snapshot,
      children: [
        labelled(
          l.name,
          TextField(
            key: const ValueKey('identity.label'),
            controller: _label,
            autofocus: old == null,
          ),
        ),
        labelled(
          l.user,
          TextField(
            key: const ValueKey('identity.user'),
            controller: _user,
            style: mono,
            decoration: InputDecoration(hintText: l.localUser),
          ),
        ),
        labelled(
          l.keys,
          hint: _keys.length > 1 ? l.keysInOrder : null,
          _keys.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(OwSpace.s6),
                  decoration: BoxDecoration(
                    color: c.sunken,
                    border: Border.all(color: c.outline),
                    borderRadius: BorderRadius.circular(ow.shape.radius),
                  ),
                  child: Text(
                    l.noKeysYet,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                )
              : Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: c.sunken,
                    border: Border.all(color: c.outline),
                    borderRadius: BorderRadius.circular(ow.shape.radius),
                  ),
                  child: ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: _keys.length,
                    onReorderItem: (from, to) =>
                        setState(() => _keys.insert(to, _keys.removeAt(from))),
                    itemBuilder: (context, i) => _InspectKeyItem(
                      key: ValueKey(_keys[i]),
                      index: i,
                      query: KeyInspectionQuery(_keys[i], _certs),
                      onRemove: () => setState(() => _keys.removeAt(i)),
                      onAddCert: _addCert,
                      onRemoveCert: (path) =>
                          setState(() => _certs.remove(path)),
                    ),
                  ),
                ),
        ),
        under(
          Row(
            children: [
              OutlinedButton.icon(
                key: const ValueKey('identity.addKey'),
                onPressed: _addKey,
                icon: const Icon(Icons.folder_open_outlined, size: 16),
                label: Text(l.addKeyEllipsis),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const ValueKey('identity.keyPath'),
                  controller: _typed,
                  style: mono,
                  onSubmitted: (_) => _addTyped(),
                  decoration: InputDecoration(
                    isDense: OwSize.dense,
                    hintText: l.orTypeAPath,
                    hintStyle: TextStyle(
                      fontFamily: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.fontFamily,
                      fontSize: OwText.small,
                      color: c.textSubtle,
                    ),
                    suffixIcon: IconButton(
                      tooltip: l.add,
                      icon: const Icon(Icons.add, size: 16),
                      onPressed: _addTyped,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        labelled(
          l.agent,
          SegmentedButton<AgentKind>(
            key: const ValueKey('identity.agent'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: AgentKind.system,
                label: Text(l.agentSystem),
              ),
              ButtonSegment(
                value: AgentKind.socket,
                label: Text(l.agentOtherSocket),
              ),
              ButtonSegment(value: AgentKind.off, label: Text(l.agentNone)),
            ],
            selected: {_agent},
            onSelectionChanged: (s) => setState(() => _agent = s.first),
          ),
        ),
        if (_agent == AgentKind.socket)
          under(
            TextField(
              controller: _socket,
              style: mono,
              decoration: InputDecoration(hintText: agentSocketExample),
            ),
          ),
        const SizedBox(height: 6),
        Material(
          color: c.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: c.border),
            borderRadius: BorderRadius.circular(ow.shape.radius),
          ),
          child: SwitchListTile(
            key: const ValueKey('identity.only'),
            value: _only,
            onChanged: (v) => setState(() => _only = v),
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l.offerOnlyTheseKeys),
            subtitle: Text(
              l.offerOnlyTheseKeysNote,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Callout(
          tone: Tone.info,
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s5,
            OwSpace.s6,
            OwSpace.s5,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 14, color: c.textMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  old != null && old.hostCount > 0
                      ? l.identitySaveChanges(old.hostCount)
                      : l.identityNewNote,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A key of the list: its path and what it is, its certificate, and a
/// handle to move it.
class _InspectKeyItem extends ConsumerWidget {
  const _InspectKeyItem({
    super.key,
    required this.index,
    required this.query,
    required this.onRemove,
    required this.onAddCert,
    required this.onRemoveCert,
  });
  final int index;
  final KeyInspectionQuery query;
  final VoidCallback onRemove;
  final VoidCallback onAddCert;
  final ValueChanged<String> onRemoveCert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(keyInspectionProvider(query));
    final info = result.value;
    if (info != null) {
      return _KeyItem(
        index: index,
        info: info,
        onRemove: onRemove,
        onAddCert: onAddCert,
        onRemoveCert: onRemoveCert,
      );
    }
    return ListTile(
      title: Text(query.path),
      subtitle: result.hasError
          ? Text(context.l10n.errInternal)
          : const LinearProgressIndicator(),
      trailing: IconButton(
        tooltip: context.l10n.removeKey,
        onPressed: onRemove,
        icon: const Icon(Icons.close),
      ),
    );
  }
}

class _KeyItem extends StatelessWidget {
  const _KeyItem({
    required this.index,
    required this.info,
    required this.onRemove,
    required this.onAddCert,
    required this.onRemoveCert,
  });

  final int index;
  final KeyView info;
  final VoidCallback onRemove;
  final VoidCallback onAddCert;
  final ValueChanged<String> onRemoveCert;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final cert = info.certificate;
    final soon = cert == null || cert.expired
        ? null
        : certificateDaysLeft(cert.validBeforeMs);
    final missing = isUnusable(info);
    return Container(
      decoration: BoxDecoration(
        color: c.sunken,
        border: index == 0 ? null : Border(top: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s3,
        OwSpace.s4,
        OwSpace.s3,
        OwSpace.s4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Padding(
                    padding: const EdgeInsets.all(OwSpace.s2),
                    child: Icon(
                      Icons.drag_indicator,
                      size: 16,
                      color: c.textSubtle,
                    ),
                  ),
                ),
              ),
              Icon(Icons.key_outlined, size: 16, color: c.textMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SshKeyLabel(
                      path: info.path,
                      style: monoStyle(
                        context,
                        size: 12,
                        color: missing ? c.warn : c.text,
                      ),
                    ),
                    Text(
                      keyDetail(l, info),
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: missing ? c.warn : c.textSubtle,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l.removeKey,
                visualDensity: OwSize.density,
                iconSize: 16,
                icon: const Icon(Icons.close),
                onPressed: onRemove,
              ),
            ],
          ),
          if (cert != null)
            Container(
              margin: const EdgeInsets.fromLTRB(
                OwSpace.s15,
                OwSpace.s3,
                OwSpace.s2,
                0,
              ),
              padding: const EdgeInsets.fromLTRB(
                OwSpace.s4,
                OwSpace.s2,
                OwSpace.s2,
                OwSpace.s2,
              ),
              decoration: BoxDecoration(
                color: c.raised,
                borderRadius: BorderRadius.circular(ow.shape.radiusSmall),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.workspace_premium_outlined,
                    size: 14,
                    color: c.accentText,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l.certificateTitle,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      baseName(cert.path),
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(context, size: 12, color: c.text),
                    ),
                  ),
                  Text(
                    cert.expired
                        ? l.certExpiredOn(certDate(l, cert))
                        : cert.validBeforeMs == null
                        ? l.certForever
                        : [
                            l.certUntil(certDate(l, cert)),
                            if (soon != null) l.certExpiresIn(soon),
                          ].join(' · '),
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: cert.expired || soon != null
                          ? c.warn
                          : c.accentText,
                    ),
                  ),
                  if (cert.implicit)
                    Padding(
                      padding: const EdgeInsets.only(
                        left: OwSpace.s3,
                        right: OwSpace.s3,
                      ),
                      child: Tooltip(
                        message: l.certNextToKey,
                        child: Icon(Icons.link, size: 14, color: c.textSubtle),
                      ),
                    )
                  else
                    IconButton(
                      tooltip: l.removeCertificate,
                      visualDensity: OwSize.density,
                      iconSize: 14,
                      icon: const Icon(Icons.close),
                      onPressed: () => onRemoveCert(cert.path),
                    ),
                ],
              ),
            )
          else if (info.state == KeyStateKind.found &&
              !info.path.startsWith('enclave:'))
            Padding(
              padding: const EdgeInsets.only(left: OwSpace.s12),
              child: TextButton(
                onPressed: onAddCert,
                style: compactButtonStyle(context, quiet: true),
                child: Text(l.addCertificate),
              ),
            ),
        ],
      ),
    );
  }
}
