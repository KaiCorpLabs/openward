import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/library.dart';
import '../core/visible_text.dart' show visibleName;
import '../hosts/editors.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/snippets.dart';
import '../tabs/tabs.dart';
import '../tabs/session_navigation.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/undo.dart';
import '../ui/widgets.dart';
import 'snippets.dart';
import 'snippets_page.dart';

/// Creates (no `snippet`) or edits a snippet in the side panel. True if
/// something was saved.
Future<bool> showSnippetEditor(
  BuildContext context,
  WidgetRef ref, {
  SnippetView? snippet,
}) => showSidePanel(context, (_) => _SnippetEditor(snippet: snippet));

/// A text field that marks the `{{variables}}` as they are typed.
class _ScriptController extends TextEditingController {
  _ScriptController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (value.composing.isValid && withComposing) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return highlightVariables(context, text, style ?? const TextStyle());
  }
}

class _SnippetEditor extends ConsumerStatefulWidget {
  const _SnippetEditor({this.snippet});

  final SnippetView? snippet;

  @override
  ConsumerState<_SnippetEditor> createState() => _SnippetEditorState();
}

class _SnippetEditorState extends ConsumerState<_SnippetEditor> {
  late final SnippetSpec? _old = widget.snippet?.spec;
  late final _label = TextEditingController(text: _old?.label ?? '');
  late final _script = _ScriptController(text: _old?.script ?? '');
  late final Map<String, TextEditingController> _defaults = {
    for (final d in _old?.defaults ?? const <SnippetValue>[])
      d.name: TextEditingController(text: d.value),
  };
  // The default is chosen once. Existing snippets keep their stored mode.
  bool? _mode;
  bool get _enter => _mode!;
  set _enter(bool value) => _mode = value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mode ??= !(_old?.typeOnly ?? Vigia.of(context));
  }

  late SnippetVariables _vars = snippetVariables(script: _script.text);
  String? _error;
  Object? _cause;

  String _snapshot() => [
    _label.text,
    _script.text,
    _enter,
    for (final MapEntry(:key, :value) in _defaults.entries)
      if (value.text.isNotEmpty) '$key=${value.text}',
  ].join('\u0000');

  @override
  void dispose() {
    for (final c in [_label, _script, ..._defaults.values]) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _default(String name) =>
      _defaults.putIfAbsent(name, TextEditingController.new);

  SnippetSpec _spec() => SnippetSpec(
    label: _label.text.trim(),
    script: _script.text,
    defaults: [
      for (final name in _vars.asked)
        if (_default(name).text.isNotEmpty)
          SnippetValue(name: name, value: _default(name).text),
    ],
    typeOnly: !_enter,
  );

  Future<void> _save() async {
    final l = context.l10n;
    _cause = null;
    if (_label.text.trim().isEmpty) {
      return setState(() => _error = l.snippetNeedsName);
    }
    if (_script.text.trim().isEmpty) {
      return setState(() => _error = l.snippetNeedsCommand);
    }
    final snippets = ref.read(snippetsRepositoryProvider);
    try {
      final old = widget.snippet;
      if (old == null) {
        await snippets.create(_spec());
      } else {
        await snippets.update(old, _spec());
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return showLateError(saveErrorText(l, e), e);
      setState(() {
        _error = saveErrorText(l, e);
        _cause = e;
      });
    }
  }

  /// Deletes it at once; the notice that says so can bring it back. Asks
  /// first if hosts run it on connecting: they would stop without a word.
  Future<void> _delete() async {
    final old = widget.snippet;
    if (old == null) return;
    final l = context.l10n;
    final snippets = ref.read(snippetsRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    final users = ref
        .read(libraryProvider)
        .hosts
        .where((h) => h.startupSnippet == old.id && !startsAtLogin(h))
        .length;
    if (users > 0 &&
        !await confirmDestructive(
          context,
          title: l.deleteSnippetTitle(visibleName(old.spec.label)),
          body: l.deleteSnippetInUse(users),
          action: l.delete,
          actionKey: const ValueKey('snippet.delete.confirm'),
        )) {
      return;
    }
    if (!mounted) return;
    try {
      await snippets.delete(old.id);
    } catch (e) {
      final text = l.deleteFailed(errorReason(l, e));
      if (!mounted) return showLateError(text, e);
      return setState(() {
        _error = text;
        _cause = e;
      });
    }
    if (mounted) Navigator.pop(context, true);
    showUndoNotice(
      messenger,
      l.snippetDeleted(visibleName(old.spec.label)),
      () => snippets.undoDelete(old.id),
      // The core forgets what was deleted.
      untilLock: true,
    );
  }

  Widget _modePicker(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final state = ref.watch(tabsProvider);
    final library = ref.watch(libraryProvider);
    final here = ProviderScope.containerOf(context, listen: false);
    final targets = snippetTargetsNow(context, here, snippetTargets(here));
    final color = _enter ? c.warn : c.textMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.vigiaSnippetMode, style: TextStyle(color: c.textMuted)),
        const SizedBox(height: OwSpace.s4),
        VigiaChoices<bool>(
          key: const ValueKey('snippet.enter'),
          name: 'vigia.enter',
          choices: [
            (false, l.vigiaSnippetReview),
            (true, l.vigiaSnippetExecute),
          ],
          value: _enter,
          onChanged: (on) => setState(() => _enter = on),
        ),
        const SizedBox(height: OwSpace.s4),
        Semantics(
          liveRegion: true,
          child: Text(
            _enter ? l.vigiaSnippetExecuteNote : l.vigiaSnippetReviewNote,
            style: TextStyle(fontSize: OwText.small, color: color),
          ),
        ),
        const SizedBox(height: OwSpace.s5),
        if (state.currentSession == null || targets.isEmpty)
          Text(
            l.vigiaSnippetNoTargets,
            style: TextStyle(color: c.textMuted, fontSize: OwText.small),
          )
        else ...[
          Text(
            l.vigiaSnippetPreview(targets.length),
            style: TextStyle(
              color: targets.length > 1 ? c.warn : c.text,
              fontWeight: OwWeight.strong,
            ),
          ),
          for (final target in targets)
            Text(
              visibleName(
                '${target.name} · ${liveDestination(l, target.terminal, target.terminal.hostId == null ? null : library.host(target.terminal.hostId!))}',
              ),
              style: monoStyle(context, color: c.textMuted, size: OwText.small),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final desktop = Vigia.of(context);
    final mono = monoStyle(context, size: 13, color: c.text);
    Widget labelled(String text, Widget field, {String? hint}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (desktop)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: TextStyle(color: c.textMuted)),
              if (hint != null)
                Text(
                  hint,
                  style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
                ),
            ],
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(text, style: TextStyle(color: c.textMuted)),
              if (hint != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hint,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textSubtle,
                    ),
                  ),
                ),
              ],
            ],
          ),
        const SizedBox(height: 6),
        field,
      ],
    );
    return EditorFrame(
      icon: Glyph.squareTerminal,
      title: widget.snippet == null ? l.newSnippet : l.editSnippet,
      subtitle: desktop ? l.vigiaSnippetEditor : l.snippetEditorHint,
      error: _error,
      errorCause: _cause,
      onSave: _save,
      onDelete: widget.snippet == null ? null : _delete,
      snapshot: _snapshot,
      children: [
        labelled(
          l.name,
          TextField(
            key: const ValueKey('snippet.label'),
            controller: _label,
            autofocus: widget.snippet == null,
          ),
        ),
        const SizedBox(height: 16),
        labelled(
          l.command,
          hint: desktop
              ? l.vigiaSnippetVariables('{{${l.bracesWord}}}')
              : l.commandHint('{{', r'\{{'),
          TextField(
            key: const ValueKey('snippet.script'),
            controller: _script,
            minLines: 4,
            maxLines: 12,
            style: mono.copyWith(height: 1.5),
            onChanged: (text) =>
                setState(() => _vars = snippetVariables(script: text)),
            decoration: InputDecoration(
              hintText: desktop
                  ? l.vigiaCommandExample
                  : l.snippetScriptExample('{{', '}}'),
              hintStyle: monoStyle(context, size: 13, color: c.textSubtle),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (desktop) ...[
          _modePicker(context),
          const SizedBox(height: OwSpace.s8),
        ],
        if (!desktop || _vars.asked.isNotEmpty)
          labelled(
            l.askedWhenRun,
            hint: l.askedWhenRunHint,
            Container(
              padding: const EdgeInsets.all(OwSpace.s6),
              decoration: BoxDecoration(
                color: c.sunken,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(ow.shape.radius),
              ),
              child: _vars.asked.isEmpty
                  ? Text(
                      l.asksNothing('{{${l.exampleVariable}}}'),
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: c.textMuted,
                      ),
                    )
                  : Column(
                      children: [
                        for (final name in _vars.asked)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: OwSpace.s2,
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 120,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Pill(name, tone: PillTone.warm),
                                  ),
                                ),
                                Expanded(
                                  child: TextField(
                                    key: ValueKey('snippet.default.$name'),
                                    controller: _default(name),
                                    style: mono,
                                    decoration: InputDecoration(
                                      isDense: OwSize.dense,
                                      hintText: l.defaultValueOptional,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              desktop ? l.vigiaBuiltins : l.filledInEachPane,
              style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
            ),
            for (final b in const ['host', 'address', 'user', 'port'])
              Pill(b, tone: PillTone.neutral),
          ],
        ),
        const SizedBox(height: 16),
        if (!desktop)
          Material(
            color: c.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.border),
              borderRadius: BorderRadius.circular(ow.shape.radius),
            ),
            child: SwitchListTile(
              key: const ValueKey('snippet.enter'),
              value: _enter,
              onChanged: (v) => setState(() => _enter = v),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l.pressEnterAtTheEnd),
              subtitle: Text(
                l.pressEnterAtTheEndNote,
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
                  desktop ? l.vigiaSnippetSecrets : l.snippetNoSecrets,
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
