// Who logs in: the identity, the user and the keys. With the port, which is
// read between them.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../identities/identities.dart';
import '../../keys/key_picker.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

import 'inheritance.dart';

class AuthenticationSection extends ConsumerWidget {
  const AuthenticationSection({
    super.key,
    required this.inheritance,
    this.connectionFirst = false,
    required this.onNewIdentity,
    required this.onEditIdentity,
  });

  final SettingsInheritance inheritance;
  final bool connectionFirst;

  /// A new one is asked for, to be the one chosen.
  final VoidCallback onNewIdentity;
  final ValueChanged<String> onEditIdentity;

  Widget _identityPicker(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.ow.colors;
    final f = inheritance.form;
    const none = '';
    const create = '+';
    final result = ref.watch(identitiesProvider);
    if (!result.hasValue) {
      return result.hasError
          ? TextButton(
              onPressed: () =>
                  ref.read(identitiesProvider.notifier).readFiles(),
              child: Text(l.retry),
            )
          : const LinearProgressIndicator();
    }
    final identities = result.value!;
    final value = f.identity == IdentityChoice.use ? f.identityId : none;
    Widget title(String text) => Row(
      children: [
        Icon(Icons.badge_outlined, size: 16, color: c.textMuted),
        const SizedBox(width: 8),
        Expanded(child: Text(text, overflow: TextOverflow.ellipsis)),
      ],
    );
    Widget item(String text, String? sub, {bool warn = false}) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, overflow: TextOverflow.ellipsis),
        if (sub != null)
          Text(
            sub,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: OwText.small,
              color: warn ? c.warn : c.textSubtle,
            ),
          ),
      ],
    );
    final choices = [
      for (final i in identities)
        (i.id, i.spec.label, identityNote(l, i), missingKeys(i).isNotEmpty),
      if (value.isNotEmpty && identityById(identities, value) == null)
        (value, l.deletedIdentity, null, true),
      (none, l.identityNone, l.identityNoneNote, false),
      (create, l.newIdentityEllipsis, null, false),
    ];
    final menu = DropdownButtonFormField<String>(
      key: ValueKey('settings.identity.$value'),
      style: fieldTextStyle(context),
      focusNode: f.focus['identity'],
      decoration: InputDecoration(errorText: f.errorOn('identity')),
      isExpanded: true,
      itemHeight: null,
      initialValue: value,
      selectedItemBuilder: (context) => [
        for (final (_, text, _, _) in choices) title(text),
      ],
      items: [
        for (final (id, text, sub, warn) in choices)
          DropdownMenuItem(
            value: id,
            child: id == create
                ? Text(text, style: TextStyle(color: c.accentText))
                : item(text, sub, warn: warn),
          ),
      ],
      onChanged: (v) {
        if (v == create) {
          onNewIdentity();
        } else {
          f.edited('identity');
          f.update(() {
            f.identity = v == none ? IdentityChoice.none : IdentityChoice.use;
            f.identityId = v ?? '';
          });
        }
      },
    );
    // The chosen row is filled with the focus color, and on the theme's own
    // what goes under a name does not read.
    return Theme(
      data: Theme.of(context).copyWith(focusColor: c.selected),
      child: menu,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final f = inheritance.form;
    final protocol = inheritance.protocol;
    final inForce = inheritance.identityInForce;
    Widget identity() => inheritance.row(
      l,
      field: 'identity',
      label: l.identity,
      editor: _identityPicker(context, ref),
      noteAction: inForce == null
          ? null
          : (l.editTheIdentity, () => onEditIdentity(inForce)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (protocol == ProtocolKind.ssh) ...[
          if (!connectionFirst) identity(),
          inheritance.row(
            l,
            field: 'user',
            label: l.user,
            mono: true,
            editor: TextField(
              key: const ValueKey('settings.user'),
              controller: f.user,
              autofocus: inheritance.takesFocus('user'),
              style: monoStyle(context, size: 13, color: ow.colors.text),
            ),
          ),
        ],
        if (protocol != ProtocolKind.serial)
          inheritance.row(
            l,
            field: 'port',
            label: l.port,
            mono: true,
            editor: TextField(
              key: const ValueKey('settings.port'),
              controller: f.port,
              focusNode: f.focus['port'],
              autofocus: inheritance.takesFocus('port'),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => f.edited('port'),
              style: monoStyle(context, size: 13, color: ow.colors.text),
              decoration: InputDecoration(errorText: f.errorOn('port')),
            ),
          ),
        if (connectionFirst && protocol == ProtocolKind.ssh) identity(),
        if (protocol == ProtocolKind.ssh)
          inheritance.row(
            l,
            field: 'identity_files',
            label: l.keys,
            mono: true,
            editor: TextField(
              key: const ValueKey('settings.keys'),
              controller: f.keys,
              autofocus: inheritance.takesFocus('identity_files'),
              minLines: 1,
              maxLines: 4,
              style: monoStyle(context, size: 13, color: ow.colors.text),
              decoration: InputDecoration(
                helperText: l.keysHelp,
                suffixIcon: IconButton(
                  key: const ValueKey('settings.pickKey'),
                  tooltip: l.chooseSshKey,
                  icon: const Icon(Icons.key),
                  onPressed: () async {
                    final path = await showSshKeyPicker(context);
                    if (!context.mounted || path == null) return;
                    final paths = f.keys.text
                        .split('\n')
                        .where((p) => p.trim().isNotEmpty)
                        .toList();
                    if (!paths.contains(path)) {
                      f.update(() => f.keys.text = [...paths, path].join('\n'));
                      f.edited('identity_files');
                    }
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}
