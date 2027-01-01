import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../src/rust/api/session.dart';
import '../terminal/controller.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'connection_panels.dart' show ServerSays;
import 'session_view.dart' show PaneContent;

/// A question from the session (host key, passphrase, password, 2FA), over
/// its own tab: other tabs stay usable while it waits.
class PromptCard extends StatefulWidget {
  const PromptCard({
    super.key,
    required this.controller,
    required this.prompt,
    this.active,
  });

  final ConnectionController controller;
  final PromptView prompt;

  /// Over a pane: whether it is the one with the keyboard, which goes from
  /// its terminal to the card. The same question can be over several.
  final bool? active;

  @override
  State<PromptCard> createState() => _PromptCardState();
}

class _PromptCardState extends State<PromptCard> {
  bool _remember = false;
  late final List<TextEditingController> _fields = [
    for (var i = 0; i < _fieldCount; i++) TextEditingController(),
  ];

  final _card = FocusNode(skipTraversal: true);
  final _first = FocusNode();

  PromptView get _p => widget.prompt;

  @override
  void initState() {
    super.initState();
    if (widget.active != null) widget.controller.focusPrompt = _focus;
    if (widget.active ?? false) _takeKeyboard();
  }

  void _focus() => (_fields.isEmpty ? _card : _first).requestFocus();

  @override
  void didUpdateWidget(PromptCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.active ?? false) && !(oldWidget.active ?? false)) {
      _takeKeyboard();
    }
  }

  /// Takes the keyboard after this frame, if a terminal has it, or another of
  /// these cards, or nothing: what is typed goes to the one in sight. What is
  /// open over it (a drawer, a dialog) keeps it until it closes.
  void _takeKeyboard() {
    FocusManager.instance.removeListener(_takeKeyboard);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !(widget.active ?? false) || _card.hasFocus) return;
        final at = FocusManager.instance.primaryFocus;
        final scope = at is FocusScopeNode ? at : at?.enclosingScope;
        final covered = !(ModalRoute.of(context)?.isCurrent ?? true);
        final inPane =
            at?.context?.findAncestorWidgetOfExactType<PaneContent>() != null;
        final outside = scope != null && !_card.ancestors.contains(scope);
        if (covered || (outside && !inPane)) {
          FocusManager.instance.addListener(_takeKeyboard);
        } else if (inPane || at == null || at is FocusScopeNode) {
          _focus();
        }
      })
      ..ensureVisualUpdate();
  }

  int get _fieldCount => switch (_p.kind) {
    PromptKind.passphrase ||
    PromptKind.password ||
    PromptKind.securityKeyPin => 1,
    PromptKind.keyboardInteractive => _p.questions.length,
    // The user too, when the settings name none.
    PromptKind.proxyLogin => _p.user.isEmpty ? 2 : 1,
    _ => 0,
  };

  @override
  void dispose() {
    FocusManager.instance.removeListener(_takeKeyboard);
    // Dart cannot wipe strings; at least the fields let go of them now.
    for (final f in _fields) {
      f.clear();
      f.dispose();
    }
    if (widget.controller.focusPrompt == _focus) {
      widget.controller.focusPrompt = null;
    }
    _first.dispose();
    _card.dispose();
    super.dispose();
  }

  bool get _rememberable =>
      _p.kind == PromptKind.password ||
      _p.kind == PromptKind.passphrase ||
      (_p.kind == PromptKind.keyboardInteractive &&
          _p.questions.length == 1 &&
          !_p.questions.single.echo &&
          _p.questions.single.text
                  .trim()
                  .replaceFirst(RegExp(r':\s*$'), '')
                  .trim()
                  .toLowerCase() ==
              'password');
  void _answer(AnswerKind kind) {
    final texts = kind == AnswerKind.text
        ? [for (final f in _fields) f.text]
        : <String>[];
    widget.controller.answer(
      _p,
      PromptAnswer(kind: kind, texts: texts),
      remember:
          _remember && widget.controller.canRememberSecrets && _rememberable,
    );
  }

  /// A host known by keys of other types offers one that is not known.
  bool get _otherType =>
      _p.kind == PromptKind.hostKey && _p.knownTypes.isNotEmpty;

  String _title(AppLocalizations l) => switch (_p.kind) {
    PromptKind.hostKey when _otherType => l.hostKeyOtherTypeTitle(_p.label),
    PromptKind.hostKey when _p.inDoubt != null => l.hostKeyInDoubtTitle(
      _p.label,
    ),
    PromptKind.hostKey => l.firstConnectionTo(_p.label),
    PromptKind.passphrase => l.passphraseTitle,
    PromptKind.securityKeyPin => l.securityKeyPinTitle,
    PromptKind.password => l.passwordTitle,
    PromptKind.proxyLogin => l.proxyLoginTitle,
    PromptKind.keyboardInteractive =>
      _p.name.isNotEmpty
          ? _p.name
          // PAM asks for the password this way.
          : _p.questions.length == 1 &&
                _p.questions.single.text.toLowerCase().contains('password')
          ? l.passwordTitle
          : l.verificationTitle,
    null => '',
  };

  List<Widget> _body(BuildContext context, AppLocalizations l) {
    final ow = context.ow;
    switch (_p.kind) {
      case PromptKind.hostKey:
        final where = _p.port == 22 ? _p.host : '${_p.host}:${_p.port}';
        final doubt = switch (_p.inDoubt) {
          HostKeyDoubt.damage => l.hostKeyInDoubtBody(where),
          HostKeyDoubt.newerVersion => l.hostKeyInDoubtNewerBody(where),
          null => null,
        };
        return [
          Text(
            _otherType
                ? l.hostKeyOtherTypeBody(
                    where,
                    _p.knownTypes.join(', '),
                    _p.algorithm,
                  )
                : doubt ?? l.hostKeyUnknownBody(where),
            style: const TextStyle(height: 1.45),
          ),
          if (_otherType && doubt != null) ...[
            const SizedBox(height: 12),
            Text(doubt, style: const TextStyle(height: 1.45)),
          ],
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(OwSpace.s5),
            decoration: BoxDecoration(
              color: ow.colors.sunken,
              borderRadius: BorderRadius.circular(ow.shape.radius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _p.algorithm,
                  style: TextStyle(
                    fontSize: OwText.small,
                    color: ow.colors.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  _p.fingerprint,
                  style: monoStyle(context, color: ow.colors.text),
                ),
              ],
            ),
          ),
        ];
      case PromptKind.passphrase:
        return [
          Text(l.keyProtected(_p.key)),
          if (_p.retry) _retry(context, l.wrongPassphrase),
          const SizedBox(height: 12),
          _field(0, l.passphraseField, obscure: true),
        ];
      case PromptKind.securityKeyPin:
        return [
          Text(l.securityKeyPinBody(_p.key)),
          if (_p.retry) _retry(context, l.wrongPin),
          const SizedBox(height: 12),
          _field(0, l.pinField, obscure: true),
        ];
      case PromptKind.password:
        return [
          Text('${_p.user}@${_p.host}', style: monoStyle(context)),
          if (_p.oldRsa) _oldRsa(context, l),
          if (_p.retry) _retry(context, l.wrongPassword),
          const SizedBox(height: 12),
          _field(0, l.passwordTitle, obscure: true),
        ];
      case PromptKind.proxyLogin:
        return [
          Text(l.proxyLoginBody(_p.host), style: const TextStyle(height: 1.45)),
          if (_p.retry) _retry(context, l.wrongPassword),
          const SizedBox(height: 12),
          if (_p.user.isEmpty) ...[
            _field(0, l.proxyUser, obscure: false),
            const SizedBox(height: 12),
            _field(1, l.passwordTitle, obscure: true),
          ] else ...[
            Text(_p.user, style: monoStyle(context)),
            const SizedBox(height: 12),
            _field(0, l.passwordTitle, obscure: true),
          ],
        ];
      case PromptKind.keyboardInteractive:
        return [
          Text('${_p.user}@${_p.host}', style: monoStyle(context)),
          if (_p.oldRsa) _oldRsa(context, l),
          if (_p.instructions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_p.instructions),
          ],
          if (_p.retry) _retry(context, l.wrongAnswer),
          for (var i = 0; i < _p.questions.length; i++) ...[
            const SizedBox(height: 12),
            _field(
              i,
              _p.questions[i].text.trim(),
              obscure: !_p.questions[i].echo,
            ),
          ],
        ];
      case null:
        return const [];
    }
  }

  /// Why it asks, where a key was to do: said here, as whoever has the
  /// password never gets to the failure.
  Widget _oldRsa(BuildContext context, AppLocalizations l) => Padding(
    padding: const EdgeInsets.only(top: OwSpace.s4),
    child: Text(
      l.promptOldRsa(l.legacyHostKeys),
      key: const ValueKey('prompt.oldRsa'),
      style: TextStyle(
        fontSize: OwText.small,
        height: 1.45,
        color: context.ow.colors.textMuted,
      ),
    ),
  );

  Widget _retry(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: OwSpace.s4),
    child: Text(text, style: TextStyle(color: context.ow.colors.danger)),
  );

  Widget _field(int i, String label, {required bool obscure}) => TextField(
    controller: _fields[i],
    focusNode: i == 0 ? _first : null,
    autofocus: i == 0 && (widget.active ?? true),
    obscureText: obscure,
    enableSuggestions: !obscure,
    autocorrect: false,
    decoration: InputDecoration(labelText: label),
    onSubmitted: (_) {
      if (i == _fields.length - 1) _answer(AnswerKind.text);
    },
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ow = context.ow;
    final l = context.l10n;
    final hostKey = _p.kind == PromptKind.hostKey;
    final together = widget.controller.together;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _answer(AnswerKind.cancel),
      },
      child: Focus(
        focusNode: _card,
        autofocus: hostKey && (widget.active ?? true),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460),
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s11,
            OwSpace.s10,
            OwSpace.s11,
            OwSpace.s8,
          ),
          decoration: BoxDecoration(
            color: _otherType
                ? ow.colors.warnSoft
                : hostKey
                ? ow.colors.infoSoft
                : ow.colors.raised,
            borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
            border: Border.all(
              color: _otherType
                  ? ow.colors.warnLine
                  : hostKey
                  ? ow.colors.infoLine
                  : ow.colors.outline,
            ),
            boxShadow: OwElevation.overlay,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_title(l), style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              // With what the server itself asks for.
              if (widget.controller.banner case final said?
                  when _p.kind == PromptKind.password ||
                      _p.kind == PromptKind.keyboardInteractive) ...[
                ServerSays(said),
                const SizedBox(height: 12),
              ],
              ..._body(context, l),
              if (together > 1) ...[
                const SizedBox(height: 12),
                Text(
                  // Cancelling a passphrase goes on without that key.
                  hostKey || _p.kind == PromptKind.passphrase
                      ? l.togetherTrust(together)
                      : l.togetherAnswer(together),
                  key: const ValueKey('prompt.together'),
                  style: TextStyle(
                    fontSize: OwText.small,
                    height: 1.45,
                    color: ow.colors.textMuted,
                  ),
                ),
              ],
              if (widget.controller.canRememberSecrets && _rememberable)
                Material(
                  color: Colors.transparent,
                  child: CheckboxListTile(
                    key: const ValueKey('prompt.remember'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.vaultRememberCredential),
                    value: _remember,
                    onChanged: (v) => setState(() => _remember = v ?? false),
                  ),
                ),
              const SizedBox(height: 18),
              // With large text one goes under the other.
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: OwSpace.s4,
                  runSpacing: OwSpace.s4,
                  children: [
                    OutlinedButton(
                      onPressed: () => _answer(AnswerKind.cancel),
                      child: Text(hostKey ? l.dontTrust : l.cancel),
                    ),
                    FilledButton(
                      onPressed: () => _answer(
                        hostKey ? AnswerKind.accept : AnswerKind.text,
                      ),
                      child: Text(
                        hostKey ? l.trustAndConnect : l.continueLabel,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
