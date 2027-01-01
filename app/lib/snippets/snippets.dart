import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart' show appMessenger, appNavigator;
import '../core/providers.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/snippets.dart';
import '../src/rust/api/vault.dart' show HostView, ProtocolKind;
import '../terminal/visible_text.dart';
import '../tabs/drag.dart' show paneTitle;
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../ui/announcer.dart' show announce;
import '../ui/confirm.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';

/// The saved snippets, by name.
class SnippetsNotifier extends Notifier<List<SnippetView>> {
  @override
  List<SnippetView> build() => ref.read(vaelikProvider).snippetsForExecution();

  void refresh() {
    final app = ref.read(vaelikProvider);
    if (vaultOpen(app)) state = app.snippetsForExecution();
  }
}

final snippetsProvider = NotifierProvider<SnippetsNotifier, List<SnippetView>>(
  SnippetsNotifier.new,
);

/// `{{name}}`, as the core reads them (an escaped `\{{` is not one).
final snippetVariable = RegExp(
  r'(?<!\\)\{\{\s*([\p{L}_][\p{L}\p{N}_-]*)\s*\}\}',
  unicode: true,
);

/// Where a snippet goes from the front tab: its active pane and, while
/// broadcasting, the other panes that receive.
List<TerminalController> snippetTargets(ProviderContainer ref) {
  final tab = ref.read(tabsProvider).current;
  if (tab is! SessionTab) return const [];
  final active = tab.controller;
  if (active == null || active.isDisposed) return const [];
  return [
    active,
    for (final c in tab.panes.mirrorsOf(active))
      if (!c.isDisposed) c,
  ];
}

/// What each terminal of the front tab is called, as its pane's header says:
/// numbered where two are alike. As they are now: one that closes would
/// number the others anew.
Map<TerminalController, String> snippetTargetNames(
  BuildContext context,
  ProviderContainer ref,
) {
  final tab = ref.read(tabsProvider).current;
  if (tab is! SessionTab) return const {};
  return {
    for (final MapEntry(key: pane, value: name) in paneNames(
      tab.panes,
      (p) => paneTitle(context, p),
    ).entries)
      ?pane.controller: name,
  };
}

/// The values a pane fills in itself: its host, address, user and port.
Map<String, String> builtinValues(
  ProviderContainer ref,
  TerminalController c,
) => builtinValuesIn(ref.read(libraryProvider), c);

/// [builtinValues], with the library at hand.
Map<String, String> builtinValuesIn(Library library, TerminalController c) {
  final host = c.hostId == null ? null : library.host(c.hostId!);
  final t = c.target;
  final localUser =
      Platform.environment['USER'] ?? Platform.environment['USERNAME'] ?? '';
  return {
    'host': c.label,
    'address': host?.address ?? t?.address ?? 'localhost',
    'user': host?.user ?? t?.user ?? localUser,
    'port': '${host?.port ?? t?.port ?? (c.isLocal ? '' : 22)}',
  };
}

Map<String, String> builtinValuesForHost(HostView host) => {
  'host': host.label,
  'address': host.address,
  'user': host.user,
  'port': '${host.port}',
};

/// Where `c` is, called `name` (its title, by default).
String snippetDestination(TerminalController c, {String? name}) {
  final connected = c.connected;
  final title = name ?? c.displayTitle;
  return connected == null
      ? title
      : '$title · ${connected.host}:${connected.port}';
}

/// A field for each variable that `s` asks for, with its default value.
Map<String, TextEditingController> snippetFields(SnippetView s) => {
  for (final name in s.variables.asked)
    name: TextEditingController(
      text: s.spec.defaults.where((d) => d.name == name).firstOrNull?.value,
    ),
};

/// What was written in them. One left empty has no value, and its variable
/// is sent as it is written in the snippet.
Map<String, String> snippetValues(Map<String, TextEditingController> fields) =>
    {
      for (final e in fields.entries)
        if (e.value.text.isNotEmpty) e.key: e.value.text,
    };

String renderFor(
  ProviderContainer ref,
  SnippetView s,
  TerminalController c,
  Map<String, String> asked,
) => renderSnippet(
  script: s.spec.script,
  values: [
    for (final e in {...builtinValues(ref, c), ...asked}.entries)
      SnippetValue(name: e.key, value: e.value),
  ],
);

/// Whether `s` can run without asking anything: what a startup snippet
/// and the menus that run at once need.
bool asksNothing(SnippetView s) => s.variables.asked.isEmpty;

/// Whether what is typed as the connection opens would land in the login: a
/// Telnet server asks who it is in the terminal itself. What answers there
/// stays in the device's logs as a user's name.
bool startsAtLogin(HostView host) => host.protocol == ProtocolKind.telnet;

/// The startup snippet of `c`'s host (its own or its groups'), filled in
/// for it; null for none, one deleted since, one that asks for values, or a
/// host that opens at its login.
FutureOr<StartupCommand?> prepareStartupSnippet(
  Library library,
  List<SnippetView> snippets,
  TerminalController c, {
  Future<bool> Function(SnippetView snippet, String text)? review,
}) {
  final hostId = c.hostId;
  if (hostId == null) return null;
  final host = library.host(hostId);
  if (host == null || startsAtLogin(host)) return null;
  final id = host.startupSnippet;
  if (id.isEmpty) return null;
  final s = snippets.where((s) => s.id == id).firstOrNull;
  if (s == null || !asksNothing(s)) return null;
  final text = renderSnippet(
    script: s.spec.script,
    values: [
      for (final e in builtinValuesIn(library, c).entries)
        SnippetValue(name: e.key, value: e.value),
    ],
  );
  if (s.requiresReview || s.variables.builtins.isNotEmpty) {
    if (review == null) return (text: null, cancelled: true);
    return review(
      s,
      text,
    ).then((approved) => (text: approved ? text : null, cancelled: !approved));
  }
  return (text: text, cancelled: false);
}

/// Sends `s` to the front tab: the panes that receive while broadcasting,
/// or the active one. Asks first for its variables and, with more than
/// one pane, says where it goes. `typeOnly` leaves it without Enter. A pane
/// whose session went meanwhile gets nothing, and a notice says so.
/// `context` must outlive a change of tab (the root navigator's).
Future<void> runSnippet(
  BuildContext context,
  ProviderContainer ref,
  SnippetView s, {
  bool? typeOnly,
}) => _run(
  context,
  ref,
  s,
  targets: snippetTargets(ref),
  names: snippetTargetNames(context, ref),
  only: typeOnly ?? s.spec.typeOnly,
);

/// `again`: what was approved did not get there. It is another sending, so it
/// is reviewed whatever it is.
Future<void> _run(
  BuildContext context,
  ProviderContainer ref,
  SnippetView s, {
  required List<TerminalController> targets,
  required Map<TerminalController, String> names,
  required bool only,
  bool again = false,
}) async {
  if (targets.isEmpty) return;
  List<_SnippetSend> approved;
  if (s.variables.asked.isNotEmpty) {
    final answered = await showDialog<List<_SnippetSend>>(
      context: context,
      builder: (_) => _RunDialog(
        snippet: s,
        targets: targets,
        names: names,
        typeOnly: only,
      ),
      useRootNavigator: true,
    );
    if (answered == null) return;
    approved = answered;
  } else {
    approved = [
      for (final c in targets)
        (
          target: c,
          generation: c.shellGeneration,
          text: renderFor(ref, s, c, const {}),
        ),
    ];
    if (again ||
        s.requiresReview ||
        s.variables.builtins.isNotEmpty ||
        targets.length > 1) {
      if (!await reviewSnippetCommands(
        context,
        label: s.spec.label,
        commands: [
          for (final command in approved)
            SnippetCommand(
              destination: snippetDestination(
                command.target,
                name: names[command.target],
              ),
              text: command.text,
            ),
        ],
        typeOnly: only,
      )) {
        return;
      }
    }
  }
  final missed = <TerminalController>[];
  for (final command in approved) {
    final c = command.target;
    if (c.shellGeneration != command.generation || !_hasShell(c)) {
      missed.add(c);
      continue;
    }
    final text = command.text;
    if (only) {
      c.session.paste(text: text, allowUnsafe: true);
    } else {
      c.session.text(text: '$text\n');
    }
  }
  targets.first.focusTerminal?.call();
  if (missed.isNotEmpty) {
    _tellMissed(ref, s.id, missed, names: names, only: only);
  }
}

/// A shell is there to read what is sent. One on this computer reads what
/// came before it was ready.
bool _hasShell(TerminalController c) =>
    !c.isDisposed &&
    switch (c.phase) {
      Phase.closed || Phase.reconnecting => false,
      Phase.connecting => c.isLocal,
      Phase.connected || Phase.running => true,
    };

/// Says which terminals did not get the snippet `id`, and offers to send it
/// to those still there. It keeps nothing of the snippet: the notice stays
/// until it is closed, also through a lock.
void _tellMissed(
  ProviderContainer ref,
  String id,
  List<TerminalController> missed, {
  required Map<TerminalController, String> names,
  required bool only,
}) {
  final messenger = appMessenger.currentState;
  if (messenger == null) return;
  final l = messenger.context.l10n;
  final text = l.snippetNotSentTo(
    [for (final c in missed) visibleName(names[c] ?? c.displayTitle)]
        .join(', '),
  );
  final there = [
    for (final c in missed)
      if (!c.isDisposed && c.phase != Phase.closed) c,
  ];
  messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      persist: true,
      showCloseIcon: true,
      action: there.isEmpty
          ? null
          : SnackBarAction(
              label: l.snippetSendAgain,
              onPressed: () {
                final s = ref
                    .read(snippetsProvider)
                    .where((s) => s.id == id)
                    .firstOrNull;
                final window = appNavigator.currentContext;
                if (s == null || window == null) return;
                unawaited(
                  _run(
                    window,
                    ref,
                    s,
                    targets: [
                      for (final c in there)
                        if (!c.isDisposed) c,
                    ],
                    names: names,
                    only: only,
                    again: true,
                  ),
                );
              },
            ),
    ),
  );
  // A notice is a live region, which Flutter's Linux window does not tell
  // the screen reader about.
  if (defaultTargetPlatform == TargetPlatform.linux) {
    announce(messenger.context, text);
  }
}

typedef _SnippetSend = ({
  TerminalController target,
  int generation,
  String text,
});

/// The exact command reviewed for a destination, never rendered again after consent.
class SnippetCommand {
  const SnippetCommand({required this.destination, required this.text});
  final String destination;
  final String text;
}

Widget snippetCommandPreview(BuildContext context, SnippetCommand command) {
  final c = context.ow.colors;
  return Padding(
    padding: const EdgeInsets.all(OwSpace.s4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          visibleName(command.destination),
          style: TextStyle(color: c.textMuted),
        ),
        const SizedBox(height: 6),
        Text.rich(
          visibleText(
            command.text,
            style: monoStyle(context, size: 12, color: c.text),
            mark: monoStyle(context, size: 12, color: c.warn),
          ),
        ),
      ],
    ),
  );
}

Future<bool> reviewSnippetCommands(
  BuildContext context, {
  required String label,
  required List<SnippetCommand> commands,
  bool typeOnly = false,
  bool startup = false,
}) async =>
    await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) {
        final l = context.l10n;
        return AlertDialog(
          title: Text(
            startup
                ? l.snippetStartupReview
                : l.runSnippetTitle(visibleName(label)),
          ),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.snippetReviewHelp),
                  for (final command in commands)
                    snippetCommandPreview(context, command),
                  Text(typeOnly ? l.snippetTypeOnlyNote : l.snippetWithEnter),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel),
            ),
            FilledButton(
              key: const ValueKey('snippet.review.run'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.sendAction),
            ),
          ],
        );
      },
    ) ??
    false;

/// What a snippet asks for, and the command each pane gets.
class _RunDialog extends StatefulWidget {
  const _RunDialog({
    required this.snippet,
    required this.targets,
    required this.names,
    required this.typeOnly,
  });

  final SnippetView snippet;
  final List<TerminalController> targets;
  final Map<TerminalController, String> names;
  final bool typeOnly;

  @override
  State<_RunDialog> createState() => _RunDialogState();
}

class _RunDialogState extends State<_RunDialog> {
  Map<String, String> _shownValues = const {};
  List<_SnippetSend> _shownCommands = const [];
  late final _fields = snippetFields(widget.snippet);

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _values => snippetValues(_fields);

  String _where(TerminalController t) =>
      visibleName(snippetDestination(t, name: widget.names[t]));

  void _send() {
    if (!mapEquals(_shownValues, _values)) {
      setState(() {});
      return;
    }
    Navigator.pop(context, _shownCommands);
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final many = widget.targets.length > 1;
    final values = _values;
    final ref = ProviderScope.containerOf(context);
    _shownValues = Map.of(values);
    _shownCommands = [
      for (final t in widget.targets)
        (
          target: t,
          generation: t.shellGeneration,
          text: renderFor(ref, widget.snippet, t, values),
        ),
    ];
    Widget preview(TerminalController t) {
      final text = _shownCommands
          .firstWhere((command) => identical(command.target, t))
          .text;
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s5,
          vertical: OwSpace.s3,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (many)
              Text(
                _where(t),
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
            Text.rich(
              visibleText(
                text,
                style: monoStyle(context, size: 12, color: c.text),
                mark: monoStyle(context, size: 12, color: c.warn),
              ),
            ),
          ],
        ),
      );
    }

    final names = _fields.keys.toList();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
      },
      child: AlertDialog(
        title: Text(l.runSnippetTitle(widget.snippet.spec.label)),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (names.isNotEmpty) ...[
                  Text(
                    l.runSnippetHint,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final (i, name) in names.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: OwSpace.s5),
                      child: TextField(
                        key: ValueKey('snippet.var.$name'),
                        controller: _fields[name],
                        autofocus: i == 0,
                        style: monoStyle(context, size: 13, color: c.text),
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => i == names.length - 1
                            ? _send()
                            : FocusScope.of(context).nextFocus(),
                        decoration: InputDecoration(
                          labelText: name,
                          labelStyle: monoStyle(
                            context,
                            size: 13,
                            color: c.warn,
                          ),
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (many) ...[
                      Icon(Icons.podcasts, size: 14, color: c.warn),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        many
                            ? l.runSnippetBroadcast(widget.targets.length)
                            : l.runSnippetIn(_where(widget.targets.first)),
                        style: TextStyle(
                          fontSize: OwText.small,
                          fontWeight: FontWeight.w600,
                          color: many ? c.warn : c.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: c.sunken,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(ow.shape.radius),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (final t in widget.targets) preview(t)],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.typeOnly ? l.snippetTypeOnlyNote : l.snippetWithEnter,
                  style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
                ),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            key: const ValueKey('snippet.send'),
            style: many ? warnButtonStyle(c) : null,
            onPressed: _send,
            child: Text(
              many ? l.sendToPanes(widget.targets.length) : l.sendAction,
            ),
          ),
        ],
      ),
    );
  }
}

/// Chips for a snippet's variables: asked ones warm, the session's grey.
class VariableChips extends StatelessWidget {
  const VariableChips(this.variables, {super.key});

  final SnippetVariables variables;

  @override
  Widget build(BuildContext context) {
    if (variables.asked.isEmpty && variables.builtins.isEmpty) {
      return Text('—', style: TextStyle(color: context.ow.colors.textSubtle));
    }
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final v in variables.asked) Pill(v, tone: PillTone.warm),
        for (final v in variables.builtins) Pill(v, tone: PillTone.neutral),
      ],
    );
  }
}
