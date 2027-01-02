// The side panel every editor sits in, and the host's own blocks: the
// favorite and the system.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../src/rust/api/vault.dart';
import '../../ui/confirm.dart';
import '../../ui/environment.dart';
import '../../ui/keep_focus.dart';
import '../../ui/list_focus.dart';
import '../../ui/notices.dart';
import '../../ui/page.dart';
import '../../ui/tokens.dart';
import '../../ui/vigia.dart';
import '../../ui/vigia_controls.dart';
import '../../ui/widgets.dart';

import 'rows.dart';

/// The panel: title, the form, and the buttons that close it.
/// An editor in a side panel: a title, what it edits, and save.
class EditorFrame extends StatefulWidget {
  const EditorFrame({
    super.key,
    required this.title,
    this.icon = Glyph.pencil,
    required this.subtitle,
    required this.error,
    required this.onSave,
    this.children = const [],
    this.slivers,
    this.onSaveAndConnect,
    this.saveAndConnectLabel,
    this.connectIsMain = false,
    this.onDelete,
    this.saveLabel,
    this.saveEnabled = true,
    this.working = false,
    this.snapshot,
    this.errorCause,
  }) : assert(slivers == null || identical(children, const <Widget>[]));

  final Glyph icon;
  final String title;
  final String? subtitle;
  final String? error;
  final VoidCallback onSave;
  final VoidCallback? onSaveAndConnect;

  /// The second way to save; "save and connect" by default.
  final String? saveAndConnectLabel;

  /// The second way to save is the main button, as for what is new: one
  /// makes a host to connect to it. Ctrl or ⌘ and Enter only save, always.
  final bool connectIsMain;
  final VoidCallback? onDelete;

  /// The form, all of it built at once.
  final List<Widget> children;

  /// Instead of [children], for lists of any length: what is not in view is
  /// not built.
  final List<Widget>? slivers;

  /// The saving button's text; "Save" by default.
  final String? saveLabel;
  final bool saveEnabled;

  /// What saving started is still going: its button, when it is the main
  /// one, says so with [saveLabel], and none can start it again. Leaving is
  /// always possible.
  final bool working;

  /// What the form says now. Closing without saving after it changed asks
  /// first: Esc, Cancel, the close button or a click outside the panel.
  final String Function()? snapshot;

  /// What [error] came from, when it came from the core: «Detalles»
  /// shows its own words.
  final Object? errorCause;

  @override
  State<EditorFrame> createState() => _EditorFrameState();
}

class _EditorFrameState extends State<EditorFrame> {
  /// The form as it opened.
  String? _opened;

  /// The keyboard with [EditorFrame.slivers].
  final _keyboard = ListFocus();

  @override
  void initState() {
    super.initState();
    _opened = widget.snapshot?.call();
  }

  @override
  void dispose() {
    _keyboard.dispose();
    super.dispose();
  }

  void save() {
    if (widget.saveEnabled && !widget.working) widget.onSave();
  }

  /// Closes without saving: at once if nothing changed, else if the user
  /// says to discard the changes.
  Future<void> _leave() async {
    final changed = widget.snapshot != null && widget.snapshot!() != _opened;
    if (changed) {
      final l = context.l10n;
      final discard = await confirmAction(
        context,
        title: l.discardChangesTitle,
        body: l.discardChangesBody,
        action: l.discardChanges,
        danger: true,
      );
      if (!discard) return;
    }
    if (mounted) Navigator.pop(context, false);
  }

  /// What closes the panel: «Delete» alone on the left and the rest on the
  /// right, the main one last. They take more lines where they do not fit.
  Widget _foot(BuildContext context) {
    final l = context.l10n;
    final EditorFrame(
      :onSave,
      :onSaveAndConnect,
      :onDelete,
      :saveEnabled,
      :working,
    ) = widget;
    final ready = saveEnabled && !working;
    final saveLabel = widget.saveLabel ?? l.save;
    final connectLabel = widget.saveAndConnectLabel ?? l.saveAndConnect;
    final connectIsMain = widget.connectIsMain && onSaveAndConnect != null;
    final saves = connectIsMain
        ? [
            OutlinedButton(
              onPressed: ready ? onSave : null,
              child: Text(saveLabel),
            ),
            FilledButton(
              onPressed: ready ? onSaveAndConnect : null,
              child: Text(connectLabel),
            ),
          ]
        : [
            if (onSaveAndConnect != null)
              OutlinedButton(
                onPressed: ready ? onSaveAndConnect : null,
                child: Text(connectLabel),
              ),
            OwBusyButton(
              busy: working,
              onPressed: ready ? onSave : null,
              label: saveLabel,
            ),
          ];
    final right = Wrap(
      alignment: WrapAlignment.end,
      spacing: OwSpace.s4,
      runSpacing: OwSpace.s4,
      children: [
        OutlinedButton(onPressed: _leave, child: Text(l.cancel)),
        ...saves,
      ],
    );
    if (onDelete == null) {
      return SizedBox(width: double.infinity, child: right);
    }
    final delete = TextButton(
      onPressed: onDelete,
      style: TextButton.styleFrom(foregroundColor: context.ow.colors.danger),
      child: Text(l.delete),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final text =
            MediaQuery.textScalerOf(context).scale(OwText.body) / OwText.body;
        // Narrow, or with large text, it has a line of its own: beside it,
        // the others would be left with no room.
        if (box.maxWidth < 400 * text) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: delete),
              const SizedBox(height: OwSpace.s4),
              right,
            ],
          );
        }
        return Row(
          children: [
            delete,
            const SizedBox(width: OwSpace.s4),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final theme = Theme.of(context);
    final desktop = Vigia.of(context);
    final tight = desktop && MediaQuery.sizeOf(context).height < 600;
    final EditorFrame(:title, :subtitle, :error, :children, :slivers) = widget;
    // On short screens let the help scroll with the form and leave the
    // fixed space for the title, the active field and its actions.
    final scrollHelp =
        desktop &&
        subtitle != null &&
        (tight || MediaQuery.textScalerOf(context).scale(1) > 1.4);
    final help = !scrollHelp
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: OwSpace.s6),
            child: Text(
              subtitle,
              style: TextStyle(color: c.textMuted, fontSize: OwText.small),
            ),
          );
    const padding = EdgeInsets.fromLTRB(
      OwSpace.s12,
      OwSpace.s8,
      OwSpace.s8,
      OwSpace.s8,
    );
    // Every way out but saving comes here (a click outside the panel
    // too): saving pops the route itself.
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      // A focused field that goes away (a setting back to inheriting)
      // would leave Esc and ⌘↩ hearing nothing.
      child: KeepFocus(
        debugLabel: 'EditorFrame',
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, meta: true): save,
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                save,
            // Also with the cursor in a field, which would keep Esc otherwise.
            const SingleActivator(LogicalKeyboardKey.escape): _leave,
          },
          child: FocusTraversalGroup(
            policy: slivers == null ? null : _keyboard.policy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: tight
                      ? const EdgeInsets.symmetric(
                          horizontal: OwSpace.s8,
                          vertical: OwSpace.s4,
                        )
                      : const EdgeInsets.fromLTRB(
                          OwSpace.s12,
                          OwSpace.s9,
                          OwSpace.s8,
                          OwSpace.s8,
                        ),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.border)),
                  ),
                  child: Row(
                    children: [
                      if (desktop) ...[
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(ow.shape.row),
                          ),
                          child: VigiaIcon(
                            widget.icon,
                            size: OwSpace.s10,
                            color: c.accentText,
                          ),
                        ),
                        const SizedBox(width: OwSpace.s7),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: desktop && !tight
                                      ? OwText.display
                                      : OwText.heading,
                                  fontWeight: desktop
                                      ? OwWeight.strong
                                      : theme.textTheme.titleMedium?.fontWeight,
                                ),
                              ),
                            ),
                            if (!scrollHelp && subtitle != null)
                              Padding(
                                padding: const EdgeInsets.only(top: OwSpace.s1),
                                child: Text(
                                  subtitle,
                                  maxLines: desktop ? (tight ? 1 : 2) : null,
                                  overflow: desktop
                                      ? TextOverflow.ellipsis
                                      : null,
                                  style: TextStyle(
                                    fontSize: OwText.small,
                                    color: c.textMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (desktop)
                        VigiaAction(Glyph.x, l.close, onPressed: _leave)
                      else
                        IconButton(
                          tooltip: l.close,
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: _leave,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: slivers == null
                      ? SingleChildScrollView(
                          padding: padding,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [?help, ...children],
                          ),
                        )
                      // A group of its own: the rows ready below what is in
                      // view are where the buttons are, and Tab would go
                      // from ones to others.
                      : _keyboard.list(
                          slivers: [
                            SliverPadding(
                              padding: padding,
                              sliver: SliverMainAxisGroup(
                                slivers: [
                                  if (help != null)
                                    SliverToBoxAdapter(child: help),
                                  ...slivers,
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      OwSpace.s12,
                      0,
                      OwSpace.s8,
                      OwSpace.s4,
                    ),
                    child: Row(
                      children: [
                        // Said as it appears, also where the field is.
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              error,
                              style: TextStyle(color: c.danger),
                            ),
                          ),
                        ),
                        if (widget.errorCause case final cause?)
                          TextButton(
                            key: const ValueKey('editor.errorDetails'),
                            onPressed: () => showErrorDetails(context, cause),
                            child: Text(l.details),
                          ),
                      ],
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.fromLTRB(
                    OwSpace.s8,
                    OwSpace.s6,
                    OwSpace.s12,
                    OwSpace.s6,
                  ),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.border)),
                  ),
                  child: desktop
                      ? Theme(
                          data: theme.copyWith(
                            filledButtonTheme: FilledButtonThemeData(
                              style: theme.filledButtonTheme.style?.copyWith(
                                minimumSize: WidgetStatePropertyAll(
                                  Size(40, tight ? 36 : 44),
                                ),
                              ),
                            ),
                            outlinedButtonTheme: OutlinedButtonThemeData(
                              style: theme.outlinedButtonTheme.style?.copyWith(
                                minimumSize: WidgetStatePropertyAll(
                                  Size(40, tight ? 36 : 44),
                                ),
                              ),
                            ),
                          ),
                          child: _foot(context),
                        )
                      : _foot(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «Favorito»: up in the sidebar, in the rail and on the start page.
class FavoriteRow extends StatelessWidget {
  const FavoriteRow({
    super.key,
    required this.favorite,
    required this.onChanged,
  });

  final bool favorite;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    return Padding(
      padding: const EdgeInsets.only(
        left: editorLabelWidth,
        right: editorResetWidth,
      ),
      child: MergeSemantics(
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: c.border),
            borderRadius: BorderRadius.circular(ow.shape.radius),
          ),
          child: InkWell(
            key: const ValueKey('host.favorite'),
            borderRadius: BorderRadius.circular(ow.shape.radius),
            onTap: () => onChanged(!favorite),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: OwSpace.s5,
                vertical: OwSpace.s3,
              ),
              child: Row(
                children: [
                  Icon(
                    favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 18,
                    color: favorite ? c.warn : c.textSubtle,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: l.favorite,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          TextSpan(
                            text:
                                ' · ${Vigia.of(context) ? l.vigiaFavoriteNote : l.favoriteNote}',
                            style: TextStyle(color: c.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Checkbox(
                    value: favorite,
                    onChanged: (v) => onChanged(v ?? false),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the server runs: its logo, what told it, and the systems to choose
/// one by hand.
class SystemBlock extends StatelessWidget {
  const SystemBlock({
    super.key,
    required this.told,
    required this.chosen,
    required this.env,
    required this.onChanged,
  });

  /// What connecting told, or what was chosen before.
  final SystemView? told;

  /// Chosen by hand in this editor (or before); null: what connecting tells.
  final String? chosen;
  final EnvironmentView? env;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final t = told;
    final detected = t != null && t.kind != SystemKind.manual ? t : null;
    final code = chosen ?? detected?.code;
    final name = chosen != null
        ? systemName(l, chosen!)
        : detected == null
        ? null
        : detected.name.isEmpty
        ? systemName(l, detected.code)
        : detected.name;
    final how = chosen != null
        ? Text(
            l.systemManual,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          )
        : detected == null
        ? Text(
            l.systemNotYet,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          )
        : Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: detected.kind == SystemKind.osRelease
                      ? l.systemByOsRelease
                      : l.systemByBanner,
                ),
                const TextSpan(text: ' '),
                TextSpan(
                  text: detected.evidence,
                  style: monoStyle(context, size: 12, color: c.text),
                ),
              ],
            ),
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          );
    return Padding(
      padding: const EdgeInsets.only(right: editorResetWidth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: editorLabelWidth,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SystemBadge(code: code, env: env, size: 38),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name ?? l.systemUnknownYet,
                      key: const ValueKey('system.name'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    how,
                    if (chosen != null)
                      TextButton(
                        key: const ValueKey('system.detect'),
                        style: compactButtonStyle(context, quiet: true)
                            .copyWith(
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.zero,
                              ),
                            ),
                        onPressed: () => onChanged(null),
                        child: Text(l.systemDetectAgain),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(left: editorLabelWidth),
            child: Semantics(
              label: l.systemIcon,
              container: true,
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final s in systemCodes)
                    Tooltip(
                      message: systemName(l, s),
                      child: Semantics(
                        button: true,
                        selected: s == code,
                        label: systemName(l, s),
                        onTap: () => onChanged(s),
                        excludeSemantics: true,
                        child: InkWell(
                          key: ValueKey('system.$s'),
                          borderRadius: BorderRadius.circular(
                            context.ow.shape.radius,
                          ),
                          onTap: () => onChanged(s),
                          child: Container(
                            padding: const EdgeInsets.all(OwSpace.s1),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: s == code
                                    ? c.accent
                                    : Colors.transparent,
                              ),
                              borderRadius: BorderRadius.circular(
                                context.ow.shape.radius,
                              ),
                            ),
                            child: SystemBadge(
                              code: s,
                              env: s == code ? env : null,
                              size: 24,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
