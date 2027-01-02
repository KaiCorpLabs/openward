// What the terminal does with the host: its log, how it reads and shows it,
// and what the server is told.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/library.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

import 'form.dart';
import 'inheritance.dart';
import 'rows.dart';

class TerminalSection extends ConsumerWidget {
  const TerminalSection({super.key, required this.inheritance});

  final SettingsInheritance inheritance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final f = inheritance.form;
    final protocol = inheritance.protocol;
    final schemes = inheritance.schemes(l);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        inheritance.row(
          l,
          field: 'session_log',
          label: l.sessionLog,
          editor: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<bool>(
                style: fieldTextStyle(context),
                key: const ValueKey('settings.sessionLog'),
                autofocus: inheritance.takesFocus('session_log'),
                initialValue: f.sessionLog ?? false,
                isExpanded: true,
                items: [
                  DropdownMenuItem(value: true, child: Text(l.sessionLogOn)),
                  DropdownMenuItem(value: false, child: Text(l.sessionLogOff)),
                ],
                onChanged: (v) => f.update(() => f.sessionLog = v),
              ),
              const SizedBox(height: 8),
              Text(
                l.sessionLogNote,
                style: TextStyle(
                  fontSize: OwText.small,
                  color: ow.colors.textMuted,
                ),
              ),
            ],
          ),
        ),
        inheritance.row(
          l,
          field: 'encoding',
          label: l.encodingLabel,
          editor: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                style: fieldTextStyle(context),
                key: const ValueKey('settings.encoding'),
                autofocus: inheritance.takesFocus('encoding'),
                initialValue: f.encoding ?? 'utf-8',
                isExpanded: true,
                items: [
                  for (final c in {
                    ...ref.read(hostsRepositoryProvider).charsets(),
                    ?f.encoding,
                  })
                    DropdownMenuItem(value: c, child: Text(charsetLabel(c))),
                ],
                onChanged: (v) => f.update(() => f.encoding = v),
              ),
              const SizedBox(height: 8),
              Text(
                protocol == ProtocolKind.ssh
                    ? l.encodingNoteMosh
                    : l.encodingNote,
                style: TextStyle(
                  fontSize: OwText.small,
                  color: ow.colors.textMuted,
                ),
              ),
            ],
          ),
        ),
        inheritance.row(
          l,
          field: 'backspace',
          label: l.backspaceLabel,
          editor: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<BackspaceKind>(
                style: fieldTextStyle(context),
                key: const ValueKey('settings.backspace'),
                autofocus: inheritance.takesFocus('backspace'),
                initialValue: f.backspace ?? BackspaceKind.delete,
                isExpanded: true,
                items: [
                  for (final b in BackspaceKind.values)
                    DropdownMenuItem(
                      value: b,
                      child: Text(backspaceLabel(l, b)),
                    ),
                ],
                onChanged: (v) => f.update(() => f.backspace = v),
              ),
              const SizedBox(height: 8),
              Text(
                l.backspaceNote,
                style: TextStyle(
                  fontSize: OwText.small,
                  color: ow.colors.textMuted,
                ),
              ),
            ],
          ),
        ),
        inheritance.row(
          l,
          field: 'terminal_scheme',
          label: l.terminalSchemeLabel,
          editor: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                style: fieldTextStyle(context),
                key: const ValueKey('settings.terminalScheme'),
                autofocus: inheritance.takesFocus('terminal_scheme'),
                initialValue: f.terminalScheme ?? '',
                isExpanded: true,
                items: [
                  DropdownMenuItem(value: '', child: Text(l.terminalSchemeApp)),
                  for (final (id, name) in schemes)
                    DropdownMenuItem(value: id, child: Text(name)),
                  // One that is gone (an imported scheme deleted).
                  if (f.terminalScheme case final id?
                      when id.isNotEmpty && !schemes.any((s) => s.$1 == id))
                    DropdownMenuItem(value: id, child: Text(id)),
                ],
                onChanged: (v) => f.update(() => f.terminalScheme = v),
              ),
              const SizedBox(height: 8),
              Text(
                l.terminalSchemeNote,
                style: TextStyle(
                  fontSize: OwText.small,
                  color: ow.colors.textMuted,
                ),
              ),
            ],
          ),
        ),
        if (inheritance.startupRow)
          inheritance.row(
            l,
            field: 'startup_snippet',
            label: l.startupSnippet,
            editor: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  style: fieldTextStyle(context),
                  key: const ValueKey('settings.startupSnippet'),
                  autofocus: inheritance.takesFocus('startup_snippet'),
                  initialValue: f.startupSnippet ?? '',
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(l.startupSnippetNone),
                    ),
                    for (final s in inheritance.startupSnippets)
                      DropdownMenuItem(value: s.id, child: Text(s.spec.label)),
                    // One deleted since, or that asks for values now.
                    if (f.startupSnippet case final id?
                        when id.isNotEmpty &&
                            !inheritance.startupSnippets.any((s) => s.id == id))
                      DropdownMenuItem(
                        value: id,
                        child: Text(l.startupSnippetGone),
                      ),
                  ],
                  onChanged: (v) => f.update(() => f.startupSnippet = v),
                ),
                if (!inheritance.telnetHost) ...[
                  const SizedBox(height: 8),
                  Text(
                    l.startupSnippetNote,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: ow.colors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (inheritance.snippetUnused)
          Padding(
            padding: const EdgeInsets.only(
              left: editorLabelWidth,
              right: editorResetWidth,
              bottom: OwSpace.s5,
            ),
            child: Text(
              l.startupSnippetTelnet,
              key: const ValueKey('settings.startupSnippetTelnet'),
              style: TextStyle(
                fontSize: OwText.small,
                color: ow.colors.textMuted,
              ),
            ),
          ),
        if (protocol != ProtocolKind.serial)
          inheritance.row(
            l,
            field: 'term',
            label: l.termType,
            mono: true,
            editor: TextField(
              key: const ValueKey('settings.term'),
              controller: f.term,
              autofocus: inheritance.takesFocus('term'),
              style: monoStyle(context, size: 13, color: ow.colors.text),
              decoration: const InputDecoration(hintText: defaultTerm),
            ),
          ),
        if (protocol == ProtocolKind.ssh)
          inheritance.row(
            l,
            field: 'env',
            label: l.envVars,
            mono: true,
            editor: TextField(
              key: const ValueKey('settings.env'),
              controller: f.env,
              focusNode: f.focus['env'],
              autofocus: inheritance.takesFocus('env'),
              onChanged: (_) => f.edited('env'),
              minLines: 1,
              maxLines: 6,
              style: monoStyle(context, size: 13, color: ow.colors.text),
              decoration: InputDecoration(
                helperText: l.envVarsHelp,
                helperMaxLines: 3,
                errorText: f.errorOn('env'),
                errorMaxLines: 4,
              ),
            ),
          ),
      ],
    );
  }
}
