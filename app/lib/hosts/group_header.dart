// The titles that fold what is under them: a section of the sidebar, and a
// group of the «Hosts» page, where a host can be dropped.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../core/platform.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/vault.dart';
import '../tabs/drag.dart';
import '../ui/environment.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';

/// A section's title: it folds and opens its rows.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.label,
    required this.shown,
    required this.onToggle,
    this.trailing,
    this.hint,
    this.lead,
    this.top = OwSpace.s6,
  });

  final String label;
  final bool shown;
  final VoidCallback onToggle;

  /// How many there are in it, or what is going on in it, and `hint` in
  /// more words.
  final String? trailing;
  final String? hint;
  final Widget? lead;

  /// The room over it, after another section's rows.
  final double top;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final title = Container(
      constraints: BoxConstraints(minHeight: OwSize.control(0)),
      padding: EdgeInsets.fromLTRB(OwSpace.s4, top, OwSpace.s4, OwSpace.s3),
      child: Row(
        children: [
          if (lead != null) ...[lead!, const SizedBox(width: 6)],
          Expanded(child: SectionLabel(label, trailing: trailing)),
          const SizedBox(width: 4),
          Icon(
            shown ? Icons.expand_more : Icons.chevron_right,
            size: 14,
            color: ow.colors.textSubtle,
          ),
        ],
      ),
    );
    return FocusOutline(
      radius: ow.shape.radius,
      child: Semantics(
        expanded: shown,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(ow.shape.radius),
          onTap: onToggle,
          // Inside, for the keyboard to stay on the title as it folds.
          child: hint == null ? title : Tooltip(message: hint, child: title),
        ),
      ),
    );
  }
}

/// Where a dragged host can be dropped to go into a group: outlined while
/// one is over it, if it is not there already.
class GroupDrop extends StatelessWidget {
  const GroupDrop({
    super.key,
    required this.groupId,
    required this.onDrop,
    required this.child,
  });

  final String? groupId;
  final void Function(HostView host) onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return DragTarget<WindowDrag>(
      onWillAcceptWithDetails: (d) =>
          d.data is HostDrag && (d.data as HostDrag).host.groupId != groupId,
      onAcceptWithDetails: (d) => onDrop((d.data as HostDrag).host),
      builder: (context, over, _) => over.isEmpty
          ? child
          : Tooltip(
              message: context.l10n.dropHereToMove,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  color: ow.colors.accentSoft.withValues(alpha: 0.35),
                  border: Border.all(color: ow.colors.accent, width: 2),
                  borderRadius: BorderRadius.circular(ow.shape.radius),
                ),
                child: child,
              ),
            ),
    );
  }
}

/// A group's title: it folds, opens its editor on a double click, and has
/// its menu on a right click.
class GroupHeader extends StatelessWidget {
  const GroupHeader({
    super.key,
    required this.title,
    required this.env,
    required this.count,
    required this.depth,
    required this.open,
    required this.node,
    required this.onToggle,
    required this.onEdit,
    required this.onMenu,
  });

  final String title;
  final EnvironmentView? env;
  final int count;
  final int depth;
  final bool open;

  /// What takes the keyboard; null where there is nothing to do with it.
  final FocusNode? node;
  final VoidCallback? onToggle;
  final VoidCallback? onEdit;
  final ValueChanged<Offset>? onMenu;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final row = Container(
      constraints: BoxConstraints(minHeight: OwSize.control(0)),
      padding: EdgeInsets.fromLTRB(
        8.0 + depth * 16,
        OwSpace.s7,
        OwSpace.s4,
        OwSpace.s3,
      ),
      child: Row(
        children: [
          Icon(
            open ? Icons.expand_more : Icons.chevron_right,
            size: 16,
            color: onToggle == null ? Colors.transparent : c.textSubtle,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, color: c.text),
            ),
          ),
          if (env case final env?) ...[
            const SizedBox(width: 8),
            Semantics(label: shownEnv(l, env).name, child: EnvChip(env)),
          ],
          const SizedBox(width: 8),
          Text('$count', style: monoStyle(context, size: 12)),
        ],
      ),
    );
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapDown: onMenu == null
          ? null
          : (d) => onMenu!(d.globalPosition),
      // A touch screen's right click.
      onLongPressStart: touchFirst
          ? (onMenu == null ? null : (d) => onMenu!(d.globalPosition))
          : null,
      child: RowKeys(
        focusNode: node,
        onMenu: onMenu,
        bindings: {
          if (onToggle != null && open)
            const SingleActivator(LogicalKeyboardKey.arrowLeft): onToggle!,
          if (onToggle != null && !open)
            const SingleActivator(LogicalKeyboardKey.arrowRight): onToggle!,
        },
        builder: (context, node) => FocusOutline(
          radius: ow.shape.radius,
          child: MergeSemantics(
            child: Semantics(
              header: true,
              expanded: onToggle == null ? null : open,
              button: onToggle != null,
              customSemanticsActions: {
                CustomSemanticsAction(label: l.editGroup): ?onEdit,
              },
              child: InkWell(
                borderRadius: BorderRadius.circular(ow.shape.radius),
                focusNode: node,
                // While filtering it does not fold, but has its menu.
                canRequestFocus: onToggle != null || onMenu != null,
                onTap: onToggle == null
                    ? null
                    : () {
                        if (!touchFirst) node.requestFocus();
                        onToggle!();
                      },
                onDoubleTap: onEdit,
                child: row,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
