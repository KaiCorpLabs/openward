// The pieces every page of the Library is made of: its header, what it
// says when it has nothing to show, its filter, its table and the small
// buttons in a row. One place, so the pages look and read alike.

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'focus_ring.dart';
import 'tokens.dart';
import 'vigia.dart';
import 'vigia_controls.dart';
import 'widgets.dart' show FocusOutline, smallButtonText;

/// Pages of the Library: the room around them.
const pagePadding = EdgeInsets.symmetric(
  horizontal: OwSpace.s14,
  vertical: OwSpace.s12,
);

EdgeInsets libraryPadding(BuildContext context) => Vigia.of(context)
    ? vigiaPagePadding(MediaQuery.sizeOf(context).width * .8)
    : pagePadding;

/// A page's top: its title, a header for screen readers; what it is for;
/// and its main action, on the right.
class OwPageHeader extends StatelessWidget {
  const OwPageHeader({super.key, required this.title, this.intro, this.action});

  final String title;
  final String? intro;
  final Widget? action;

  /// The intro's measure: lines a reader can follow.
  static const introWidth = 680.0;

  /// Where the title and the action no longer fit side by side.
  static const _narrow = 480.0;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final action = this.action;
    if (Vigia.of(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            spacing: OwSpace.s10,
            overflowSpacing: OwSpace.s6,
            children: [VigiaHeading(title), ?action],
          ),
          if (intro case final intro?) ...[
            const SizedBox(height: OwSpace.s5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: introWidth),
              child: Text(
                intro,
                style: TextStyle(
                  fontSize: OwText.lead,
                  height: 1.5,
                  color: c.textMuted,
                ),
              ),
            ),
          ],
          const SizedBox(height: OwSpace.s5),
        ],
      );
    }
    final heading = Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: introWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
            if (intro case final intro?) ...[
              const SizedBox(height: OwSpace.s2),
              Text(intro, style: TextStyle(color: c.textMuted)),
            ],
          ],
        ),
      ),
    );
    if (action == null) return heading;
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < _narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: OwSpace.s4),
                action,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                const SizedBox(width: OwSpace.s8),
                action,
              ],
            ),
    );
  }
}

/// What a page or a list says with nothing to show: why, and what to do.
class OwEmptyState extends StatelessWidget {
  const OwEmptyState({
    super.key,
    required IconData this.icon,
    required String this.title,
    this.body,
    this.action,
    this.compact = false,
  }) : filter = null,
       onClear = null;

  /// A filter that leaves nothing: says so, with a way back to everything.
  const OwEmptyState.noMatch({
    super.key,
    required String this.filter,
    required VoidCallback this.onClear,
  }) : icon = null,
       title = null,
       body = null,
       action = null,
       compact = false;

  final IconData? icon;
  final String? title;
  final String? body;
  final Widget? action;
  final String? filter;
  final VoidCallback? onClear;

  /// For a narrow place (the sidebar): smaller, and with its own margin at
  /// the sides too.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final none = filter != null;
    final desktop = Vigia.of(context) && !compact;
    final iconSize = switch ((none, compact)) {
      (true, _) => 28.0,
      (_, true) => 30.0,
      _ => 36.0,
    };
    return Padding(
      padding: compact
          ? const EdgeInsets.all(OwSpace.s12)
          : EdgeInsets.symmetric(vertical: none ? OwSpace.s16 : OwSpace.s24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (desktop)
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(
                    context.ow.shape.radiusLarge,
                  ),
                ),
                alignment: Alignment.center,
                child: VigiaIcon(
                  none
                      ? Glyph.search
                      : switch (icon) {
                          Icons.dashboard_outlined => Glyph.layoutGrid,
                          Icons.swap_horiz => Glyph.waypoints,
                          Icons.text_snippet_outlined => Glyph.squareTerminal,
                          Icons.badge_outlined => Glyph.userRound,
                          Icons.key ||
                          Icons.key_outlined ||
                          Icons.vpn_key_outlined => Glyph.keyRound,
                          Icons.history ||
                          Icons.article_outlined => Glyph.history,
                          _ => Glyph.shieldCheck,
                        },
                  color: c.accentText,
                  size: OwSpace.s14,
                ),
              )
            else
              Icon(
                none ? Icons.search_off : icon,
                size: iconSize,
                color: c.textSubtle,
              ),
            SizedBox(height: compact ? OwSpace.s5 : OwSpace.s6),
            Semantics(
              liveRegion: none,
              child: Text(
                none ? l.noMatches(filter!) : title!,
                textAlign: TextAlign.center,
                style: desktop
                    ? const TextStyle(
                        fontWeight: OwWeight.strong,
                        fontSize: OwText.section,
                      )
                    : compact
                    ? Theme.of(context).textTheme.titleSmall
                    : const TextStyle(fontWeight: OwWeight.strong),
              ),
            ),
            if (body case final body?) ...[
              const SizedBox(height: OwSpace.s3),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Text(
                  body,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.textMuted,
                    fontSize: desktop ? OwText.lead : null,
                    height: desktop ? 1.5 : null,
                  ),
                ),
              ),
            ],
            if (none) ...[
              const SizedBox(height: OwSpace.s4),
              TextButton(onPressed: onClear, child: Text(l.clearFilter)),
            ] else if (action case final action?) ...[
              SizedBox(height: compact ? OwSpace.s7 : OwSpace.s8),
              action,
            ],
          ],
        ),
      ),
    );
  }
}

/// The filter above a list. With `bar`, the one of a bar: as wide as its
/// place and lower, with the corners of the theme's buttons.
class OwFilterField extends StatelessWidget {
  const OwFilterField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.width = 360,
    this.style,
    this.count,
    this.bar = false,
    this.fieldKey,
    this.focusNode,
    this.textInputAction,
    this.onEditingComplete,
    this.onSubmitted,
    this.autofocus = false,
    this.suffix,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// The most it takes; a `bar` takes all there is.
  final double width;
  final bool bar;
  final bool autofocus;
  final Widget? suffix;

  /// As the [TextField]'s own.
  final Key? fieldKey;
  final FocusNode? focusNode;
  final TextInputAction? textInputAction;
  final VoidCallback? onEditingComplete;
  final ValueChanged<String>? onSubmitted;

  /// What is typed, when it is not words (addresses, in the mono font).
  final TextStyle? style;

  /// How many there are, after it; both give way in a narrow window.
  final String? count;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final desktop = Vigia.of(context);
    OutlineInputBorder? edge(Color color, [double width = 1]) => bar || desktop
        ? OutlineInputBorder(
            borderRadius: BorderRadius.circular(context.ow.shape.control),
            borderSide: BorderSide(color: color, width: width),
          )
        : null;
    final field = TextField(
      key: fieldKey,
      autofocus: autofocus,
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      textInputAction: textInputAction,
      onEditingComplete: onEditingComplete,
      onSubmitted: onSubmitted,
      style: style ?? const TextStyle(fontSize: OwText.body),
      decoration: InputDecoration(
        isDense: OwSize.dense,
        hintText: hint,
        suffix: suffix,
        hintStyle: TextStyle(fontSize: OwText.body, color: c.textSubtle),
        prefixIcon: desktop
            ? Center(
                widthFactor: 1,
                heightFactor: 1,
                child: VigiaIcon(Glyph.search, color: c.textMuted),
              )
            : Icon(Icons.search, size: OwIcon.normal, color: c.textSubtle),
        prefixIconConstraints: desktop
            ? const BoxConstraints(minWidth: 42, minHeight: 42)
            : bar
            ? const BoxConstraints(minWidth: 34)
            : null,
        contentPadding: desktop
            ? const EdgeInsets.symmetric(
                vertical: OwSpace.s6,
                horizontal: OwSpace.s6,
              )
            : bar
            ? const EdgeInsets.symmetric(vertical: OwSpace.s4)
            : null,
        enabledBorder: edge(c.control),
        fillColor: desktop ? c.sunken : null,
        suffixIcon: desktop && controller.text.isNotEmpty
            ? VigiaAction(
                Glyph.x,
                context.l10n.clearFilter,
                onPressed: () {
                  controller.clear();
                  onChanged('');
                  focusNode?.requestFocus();
                },
              )
            : null,
        suffixIconConstraints: desktop
            ? const BoxConstraints(minWidth: 40, minHeight: 40)
            : null,
        focusedBorder: edge(c.accent, 1.5),
      ),
    );
    final width = bar ? double.infinity : this.width;
    final count = this.count;
    if (count == null) return SizedBox(width: width, child: field);
    return Row(
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: field,
          ),
        ),
        const SizedBox(width: OwSpace.s6),
        Flexible(
          child: Text(
            count,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
        ),
      ],
    );
  }
}

/// A table of the Library: its headings in small capitals on the sunken
/// color, then its rows, each with a hairline above. `widths` are the
/// columns' shares.
class OwDataTable extends StatelessWidget {
  const OwDataTable({
    super.key,
    required this.widths,
    required this.headings,
    required this.rows,
    this.hideBelow,
  });

  final List<double> widths;
  final List<String> headings;
  final List<Widget> rows;

  /// For each column, the table's width under which it goes: the less
  /// needed ones first, in a small window. Null keeps it always.
  final List<double?>? hideBelow;

  /// A row's cells, in the table's columns (those that fit).
  static Widget cells(List<double> widths, List<Widget> cells) =>
      _Cells(widths, cells);

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final desktop = Vigia.of(context);
    final head = TextStyle(
      fontSize: OwText.small,
      fontWeight: OwWeight.strong,
      letterSpacing: 0.6,
      color: c.textSubtle,
    );
    return LayoutBuilder(
      builder: (context, box) => _Columns(
        shown: [
          for (var i = 0; i < widths.length; i++)
            switch (hideBelow?.elementAtOrNull(i)) {
              final below? =>
                box.maxWidth >=
                    (desktop
                        ? MediaQuery.textScalerOf(context).scale(below)
                        : below),
              null => true,
            },
        ],
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: desktop ? c.raised : null,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
          ),
          child: Column(
            children: [
              Container(
                color: c.sunken,
                padding: const EdgeInsets.symmetric(
                  horizontal: OwSpace.s8,
                  vertical: OwSpace.s5,
                ),
                child: cells(widths, [
                  for (final h in headings) Text(h.toUpperCase(), style: head),
                ]),
              ),
              ...rows,
            ],
          ),
        ),
      ),
    );
  }
}

/// Which columns of the table around fit.
class _Columns extends InheritedWidget {
  const _Columns({required this.shown, required super.child});

  final List<bool> shown;

  static List<bool>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Columns>()?.shown;

  @override
  bool updateShouldNotify(_Columns old) => !listEquals(old.shown, shown);
}

class _Cells extends StatelessWidget {
  const _Cells(this.widths, this.cells);

  final List<double> widths;
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) {
    final shown = _Columns.of(context);
    final kept = [
      for (var i = 0; i < cells.length; i++)
        if (shown == null || i >= shown.length || shown[i]) i,
    ];
    return Row(
      children: [
        for (final i in kept)
          Expanded(
            flex: (widths[i] * 100).round(),
            child: Padding(
              padding: EdgeInsets.only(right: i == kept.last ? 0 : OwSpace.s6),
              child: cells[i],
            ),
          ),
      ],
    );
  }
}

/// A row of an [OwDataTable], pressed to open what it is.
class OwTableRow extends StatelessWidget {
  const OwTableRow({
    super.key,
    required this.widths,
    required this.cells,
    this.onTap,
    this.inkKey,
    this.color,
  });

  final List<double> widths;
  final List<Widget> cells;
  final VoidCallback? onTap;

  /// Behind the row: one just added, say.
  final Color? color;

  /// For the tests, on what is pressed.
  final Key? inkKey;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final row = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: OwSpace.s8,
        vertical: OwSpace.s6,
      ),
      decoration: BoxDecoration(
        color: color,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: OwDataTable.cells(widths, cells),
    );
    if (onTap == null) return row;
    return FocusOutline(
      radius: 0,
      child: InkWell(key: inkKey, onTap: onTap, child: row),
    );
  }
}

/// The picture of a card to choose, with a tick on the chosen one: the color
/// of its border alone does not tell it from the others in every theme. On
/// the picture, so that the name keeps its whole width: on a phone with
/// large text it has none to spare.
class OwCardPicture extends StatelessWidget {
  const OwCardPicture({super.key, required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        if (selected)
          PositionedDirectional(
            end: OwSpace.s2,
            bottom: OwSpace.s2,
            child: Container(
              padding: const EdgeInsets.all(OwSpace.s1),
              decoration: BoxDecoration(
                color: ow.colors.accent,
                borderRadius: BorderRadius.circular(ow.shape.round),
              ),
              child: Icon(
                Icons.check,
                size: OwIcon.small,
                color: ow.colors.onAccent,
              ),
            ),
          ),
      ],
    );
  }
}

/// The small buttons of a row or a notice: 28 px high, their text 12 px,
/// with the focus ring. For any of Material's buttons. `line` is their
/// border; `filled` is for the main one of its row and `quiet` for one with
/// no border, in a bar or within a line.
ButtonStyle compactButtonStyle(
  BuildContext context, {
  Color? foreground,
  Color? background,
  Color? line,
  bool filled = false,
  bool quiet = false,
}) {
  final c = context.ow.colors;
  final text = smallButtonText(context);
  final fill = background ?? (filled ? c.primary : null);
  final borderless = line == null && (filled || quiet);
  // None, and not null, which leaves the button the theme's own.
  final side = borderless
      ? BorderSide.none
      : BorderSide(color: line ?? c.control);
  return OutlinedButton.styleFrom(
    minimumSize: Size(0, OwSize.control(28)),
    visualDensity: VisualDensity.standard,
    padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
    textStyle: filled ? text.copyWith(fontWeight: OwWeight.strong) : text,
    // Off limits, the text has the theme's color. The fill is said here, or
    // an outlined button would keep the one it has when it can be pressed.
    foregroundColor: foreground ?? (filled ? c.onPrimary : null),
    backgroundColor: fill,
    disabledBackgroundColor: fill == null ? null : c.disabledFill,
  ).copyWith(
    side: ringedSide(
      c,
      side: side,
      fill: fill,
      disabled: borderless ? side : BorderSide(color: c.disabledLine),
    ),
    // With no border, what the theme's text buttons have to be told from
    // the text around: a style given here replaces theirs whole.
    textStyle: quiet
        ? WidgetStateProperty.resolveWith(
            (states) => text.copyWith(
              fontWeight: OwWeight.medium,
              decoration: states.contains(WidgetState.hovered)
                  ? TextDecoration.underline
                  : TextDecoration.none,
            ),
          )
        : null,
  );
}
