import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/providers.dart';
import '../core/vault_changes.dart';
import '../core/vault_state.dart' show securityProvider, vaultVisible;
import '../l10n/l10n.dart';
import '../src/rust/api/snippets.dart';
import '../src/rust/api/vault.dart' show HostView, ProtocolKind;
import '../core/visible_text.dart';
import '../tabs/drag.dart' show paneTitle;
import '../tabs/tabs.dart';
import '../terminal/controller.dart';
import '../ui/announce.dart' show announce;
import '../ui/confirm.dart';
import '../ui/notices.dart'
    show appMessenger, appNavigator, showPlainErrorNotice;
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/widgets.dart';

/// The saved snippets, by name.
class SnippetsNotifier extends Notifier<List<SnippetView>> {
  @override
  List<SnippetView> build() {
    ref.listen(vaultChangesProvider, (_, _) => _read());
    return ref.read(vaelikProvider).snippetsForExecution();
  }

  void _read() {
    final app = ref.read(vaelikProvider);
    if (vaultOpen(app)) state = app.snippetsForExecution();
  }
}

final snippetsProvider = NotifierProvider<SnippetsNotifier, List<SnippetView>>(
  SnippetsNotifier.new,
);

/// What is asked of the core about snippets, and what changes them. Not
/// in [SnippetsNotifier]: asking for that reads them all.
///
/// Take it before the first `await`: by the time it is needed the widget
/// may be gone, and its `ref` with it.
class SnippetsRepository {
  SnippetsRepository(this._ref);

  final Ref _ref;

  VaultChanges get _changes => _ref.read(vaultChangesProvider.notifier);

  /// Returns its id.
  Future<String> create(SnippetSpec spec) =>
      _changes.write((app) => app.createSnippet(spec: spec));

  /// Saves `spec` over `old`, as it was read. What changed meanwhile and what
  /// was changed here go together; only the same field fails.
  Future<void> update(SnippetView old, SnippetSpec spec) => _changes.write(
    (app) =>
        app.updateSnippet(id: old.id, rev: old.rev, spec: spec, base: old.spec),
  );

  Future<void> delete(String id) => _changes.write((app) => app.delete(id: id));

  /// Only the last one deleted, and not once the vault has locked.
  Future<void> undoDelete(String id) =>
      _changes.write((app) => app.undoDelete(id: id));
}

final snippetsRepositoryProvider = Provider<SnippetsRepository>(
  SnippetsRepository.new,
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

/// What each open terminal is called, as its pane's header says: numbered
/// where two of a tab are alike. As they are now: one that closes numbers
/// the others anew.
Map<TerminalController, String> terminalNames(
  BuildContext context,
  TabsState tabs,
) => {
  for (final tab in tabs.tabs.whereType<SessionTab>())
    for (final MapEntry(key: pane, value: name) in paneNames(
      tab.panes,
      (p) => paneTitle(context, p),
    ).entries)
      ?pane.controller: name,
};

/// A terminal as the user was told of it: what it was called then, and the
/// shell it had ([TerminalController.shellGeneration]).
typedef SnippetTarget = ({TerminalController terminal, String name, int shell});

/// `terminals` as they are now.
List<SnippetTarget> snippetTargetsNow(
  BuildContext context,
  ProviderContainer ref,
  List<TerminalController> terminals,
) {
  final names = terminalNames(context, ref.read(tabsProvider));
  return [
    for (final c in terminals)
      (terminal: c, name: names[c] ?? c.displayTitle, shell: c.shellGeneration),
  ];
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

/// Sends `s` to `targets`, as they were when they were shown; by default, the
/// front tab's panes that receive while broadcasting, or its active one. Asks
/// first for its variables and, with more than one pane, says where it goes.
/// `typeOnly` leaves it without Enter. A pane whose session went meanwhile
/// gets nothing, and a notice says so. `context` must outlive a change of tab
/// (the root navigator's).
Future<void> runSnippet(
  BuildContext context,
  ProviderContainer ref,
  SnippetView s, {
  bool? typeOnly,
  List<SnippetTarget>? targets,
}) => _run(
  context,
  ref,
  s,
  targets: targets ?? snippetTargetsNow(context, ref, snippetTargets(ref)),
  only: typeOnly ?? s.spec.typeOnly,
);

/// `again`: what was approved did not get there. It is another sending, so it
/// is reviewed whatever it is.
Future<void> _run(
  BuildContext context,
  ProviderContainer ref,
  SnippetView s, {
  required List<SnippetTarget> targets,
  required bool only,
  bool again = false,
}) async {
  if (targets.isEmpty) return;
  List<_SnippetSend> approved;
  if (s.variables.asked.isNotEmpty) {
    final answered = await showDialog<List<_SnippetSend>>(
      context: context,
      builder: (_) => _RunDialog(snippet: s, targets: targets, typeOnly: only),
      useRootNavigator: true,
    );
    if (answered == null) return;
    approved = answered;
  } else {
    approved = [
      for (final t in targets)
        (target: t, text: renderFor(ref, s, t.terminal, const {})),
    ];
    if (again ||
        (only &&
            Vigia.of(context) &&
            approved.any((send) => hasHidden(send.text, lines: false))) ||
        s.requiresReview ||
        s.variables.builtins.isNotEmpty ||
        targets.length > 1) {
      if (!await reviewSnippetCommands(
        context,
        label: s.spec.label,
        commands: [
          for (final (:target, :text) in approved)
            SnippetCommand(
              destination: snippetDestination(
                target.terminal,
                name: target.name,
              ),
              text: text,
            ),
        ],
        typeOnly: only,
      )) {
        return;
      }
    }
  }
  final missed = <SnippetTarget>[];
  for (final (:target, :text) in approved) {
    final c = target.terminal;
    if (c.shellGeneration != target.shell || !_hasShell(c)) {
      missed.add(target);
      continue;
    }
    c.sendFromOutside(text, enter: !only);
  }
  focusAfterSnippet(ref, targets);
  if (missed.isNotEmpty) _tellMissed(ref, s.id, missed, only: only);
}

/// Gives the keyboard back to the first of `targets`, or to the terminal in
/// front if that one closed.
void focusAfterSnippet(ProviderContainer ref, List<SnippetTarget> targets) {
  final first = targets.first.terminal;
  (first.isDisposed ? ref.read(tabsProvider).currentSession : first)
      ?.focusTerminal
      ?.call();
}

/// A shell is there to read what is sent. One on this computer reads what
/// came before it was ready.
bool _hasShell(TerminalController c) =>
    !c.isDisposed &&
    c.shellReady &&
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
  List<SnippetTarget> missed, {
  required bool only,
}) {
  final there = [
    for (final (:terminal, name: _, shell: _) in missed)
      if (!terminal.isDisposed && terminal.phase != Phase.closed) terminal,
  ];
  tellNotSent(
    (l) => l.snippetNotSentTo(
      [for (final t in missed) visibleName(t.name)].join(', '),
    ),
    // What it offers counts too: the same panes may have closed since.
    key: [
      'snippet',
      id,
      only,
      for (final t in missed) identityHashCode(t.terminal),
      'there',
      for (final c in there) identityHashCode(c),
    ].join(' '),
    action: there.isEmpty
        ? null
        : (l) => SnackBarAction(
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
                  // Called as they are now: the panes may have been numbered
                  // anew since the notice came up.
                  targets: snippetTargetsNow(window, ref, [
                    for (final c in there)
                      if (!c.isDisposed) c,
                  ]),
                  only: only,
                  again: true,
                ),
              );
            },
          ),
  );
}

/// A notice that a command did not reach its terminal, in the app's window.
void tellNotSent(
  String Function(AppLocalizations l) words, {
  Object? key,
  SnackBarAction Function(AppLocalizations l)? action,
}) {
  final messenger = appMessenger.currentState;
  if (messenger == null) return;
  final l = messenger.context.l10n;
  final text = words(l);
  showPlainErrorNotice(messenger, text, key: key, action: action?.call(l));
  // A notice is a live region, which Flutter's Linux window does not tell
  // the screen reader about. Also when the same one is already up. With the
  // vault locked the notice is under the lock, and its names are not said.
  final app = ProviderScope.containerOf(messenger.context, listen: false);
  if (defaultTargetPlatform == TargetPlatform.linux &&
      vaultVisible(app.read(securityProvider))) {
    announce(messenger.context, text);
  }
}

typedef _SnippetSend = ({SnippetTarget target, String text});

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
                  if (typeOnly &&
                      Vigia.of(context) &&
                      commands.any(
                        (command) => command.text.contains(RegExp(r'[\r\n]')),
                      ))
                    Text(
                      l.vigiaReviewLines,
                      style: TextStyle(color: context.ow.colors.warn),
                    ),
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
    required this.typeOnly,
  });

  final SnippetView snippet;
  final List<SnippetTarget> targets;
  final bool typeOnly;

  @override
  State<_RunDialog> createState() => _RunDialogState();
}

class _RunDialogState extends State<_RunDialog> {
  Map<String, String> _shownValues = const {};
  List<_SnippetSend> _shownCommands = const [];
  late final _fields = snippetFields(widget.snippet);
  final _sendButton = FocusNode(debugLabel: 'snippet.send');

  @override
  void dispose() {
    _sendButton.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _values => snippetValues(_fields);

  String _where(SnippetTarget t) =>
      visibleName(snippetDestination(t.terminal, name: t.name));

  /// Enter held down, from what opened this or from a field, approves
  /// nothing: it takes another press. Kept also from the platform, which
  /// would submit the field with it.
  KeyEventResult _key(FocusNode _, KeyEvent e) =>
      e is KeyRepeatEvent &&
          (e.logicalKey == LogicalKeyboardKey.enter ||
              e.logicalKey == LogicalKeyboardKey.numpadEnter)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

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
        (target: t, text: renderFor(ref, widget.snippet, t.terminal, values)),
    ];
    Widget preview(_SnippetSend command) {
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
                _where(command.target),
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              ),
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

    final names = _fields.keys.toList();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _key,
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
                          // The command is read before it is sent.
                          onSubmitted: (_) => i == names.length - 1
                              ? _sendButton.requestFocus()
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
                      children: [for (final s in _shownCommands) preview(s)],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.typeOnly
                        ? l.snippetTypeOnlyNote
                        : l.snippetWithEnter,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textSubtle,
                    ),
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
              focusNode: _sendButton,
              style: many ? warnButtonStyle(c) : null,
              onPressed: _send,
              child: Text(
                many ? l.sendToPanes(widget.targets.length) : l.sendAction,
              ),
            ),
          ],
        ),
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
