import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'tokens.dart';

/// A filled button that deletes or loses something.
ButtonStyle dangerButtonStyle(OwColors c) => FilledButton.styleFrom(
  backgroundColor: c.danger,
  foregroundColor: c.onDanger,
);

/// A filled button that reaches more than it seems (several panes).
ButtonStyle warnButtonStyle(OwColors c) =>
    FilledButton.styleFrom(backgroundColor: c.warn, foregroundColor: c.onWarn);

/// A dialog's title: at the start, as its text, whether or not it has an
/// `icon`. The icon is for what needs care (danger, security), in `color`;
/// a routine dialog has none. It goes in `AlertDialog.title`: in
/// `AlertDialog.icon` it would center both.
class OwDialogTitle extends StatelessWidget {
  const OwDialogTitle(this.text, {super.key, this.icon, this.color});

  final String text;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (icon == null) return Text(text);
    return Row(
      // A long title goes on under its first line, and the icon stays by it.
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: OwSpace.s1),
          child: Icon(
            icon,
            size: OwIcon.large,
            color: color,
            applyTextScaling: true,
          ),
        ),
        const SizedBox(width: OwSpace.s5),
        Expanded(child: Text(text)),
      ],
    );
  }
}

/// Asks before doing something: true to go ahead. [action] names the
/// button that does it. Esc never does it. A [danger]ous one (it loses work
/// or cannot be undone) is in the danger color and Cancel has the focus,
/// so Enter keeps things as they are too; any other has the focus on its
/// action, so Enter does it. An `icon` is a warning: in the danger color or,
/// with nothing to lose, in the warning one.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  String? body,
  Widget? content,
  required String action,
  bool danger = false,
  IconData? icon,
  Key? actionKey,
}) async {
  final l = context.l10n;
  final c = context.ow.colors;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: OwDialogTitle(
        title,
        icon: icon,
        color: danger ? c.danger : c.warn,
      ),
      content:
          content ??
          (body == null
              ? null
              : SizedBox(
                  width: OwSize.dialog,
                  child: Text(body, style: const TextStyle(height: 1.45)),
                )),
      actions: [
        OutlinedButton(
          autofocus: danger,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: actionKey,
          autofocus: !danger,
          style: danger ? dangerButtonStyle(c) : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// [confirmAction] for something that deletes or cannot be undone.
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  String? body,
  Widget? content,
  required String action,
  IconData? icon,
  Key? actionKey,
}) => confirmAction(
  context,
  title: title,
  body: body,
  content: content,
  action: action,
  danger: true,
  icon: icon,
  actionKey: actionKey,
);

/// Asks for a line of text, starting from [initial]: what was written
/// when [action] (or Enter) is pressed, null if cancelled. The field's
/// controller belongs to the dialog, so it lives as long as the field.
///
/// `validate` says what is wrong with a text, shown under the field; '' when
/// it will not do but there is nothing to say (it is empty), null when it
/// will. Until then neither the button nor Enter does anything. Without it
/// any text is taken, also an empty one.
///
/// `selection` is what is selected at first, `label` names the field and
/// `fieldKey` is its key.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? hint,
  String? help,
  String? label,
  String? Function(String text)? validate,
  TextSelection? selection,
  Key? fieldKey,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(
    title: title,
    action: action,
    initial: initial,
    hint: hint,
    help: help,
    label: label,
    validate: validate,
    selection: selection,
    fieldKey: fieldKey,
  ),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.action,
    required this.initial,
    this.hint,
    this.help,
    this.label,
    this.validate,
    this.selection,
    this.fieldKey,
  });

  final String title;
  final String action;
  final String initial;
  final String? hint;
  final String? help;
  final String? label;
  final String? Function(String text)? validate;
  final TextSelection? selection;
  final Key? fieldKey;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initial,
      selection: widget.selection ?? const TextSelection.collapsed(offset: -1),
    ),
  );

  String? get _problem => widget.validate?.call(_text.text);

  void _done() {
    if (_problem == null) Navigator.pop(context, _text.text);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final problem = _problem;
    return AlertDialog(
      title: OwDialogTitle(widget.title),
      content: SizedBox(
        width: OwSize.dialog,
        child: TextField(
          key: widget.fieldKey,
          controller: _text,
          autofocus: true,
          // A desktop selects everything as the field gets the focus.
          selectAllOnFocus: widget.selection == null ? null : false,
          decoration: InputDecoration(
            hintText: widget.hint,
            helperText: widget.help,
            helperMaxLines: 3,
            labelText: widget.label,
            errorText: problem == null || problem.isEmpty ? null : problem,
          ),
          onChanged: (_) => setState(() {}),
          // Enter on a text that will not do leaves the focus here.
          onEditingComplete: _text.clearComposing,
          onSubmitted: (_) => _done(),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: problem == null ? _done : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
