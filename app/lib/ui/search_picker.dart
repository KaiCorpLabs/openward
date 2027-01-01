// Choosing from a long list (hosts, groups, tags): a dialog with a search
// field and only the rows in view.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/match.dart';
import '../core/platform.dart';
import '../l10n/l10n.dart';
import 'announcer.dart' show announce;
import 'tokens.dart';
import 'widgets.dart';

/// A row of [pickOne] or [pickSeveral].
@immutable
class PickerItem<T> {
  const PickerItem({
    required this.value,
    required this.title,
    this.detail,
    this.trailing,
    this.leading,
  });

  /// What is chosen with it; null is a value too («Sin grupo»).
  final T value;
  final String title;

  /// Under the title, in the mono font: an address. Every row is as high as
  /// one with it if any of the list has it.
  final String? detail;

  /// At the end of the row: how many there are.
  final String? trailing;

  /// Before the title: an icon or a badge, no higher than 26. It says
  /// nothing to a screen reader.
  final Widget? leading;
}

/// Asks for one of `items`: a tap, or Enter on the highlighted row, chooses
/// it. Null if cancelled; the record tells that from a null `value`.
///
/// `title` names the dialog, `hint` what to type («Buscar grupos») and
/// `nothing` what is said when no row matches. The rows of `chosen` carry a
/// mark, and the highlight starts on the first of them.
///
/// `find` has the rows for what is typed, the best first; by default, those
/// whose title or detail match it as [matchScore] says. Hosts give theirs,
/// with `HostMatcher`. With nothing typed, `items` are shown as they come.
Future<({T value})?> pickOne<T>(
  BuildContext context, {
  required String title,
  required String hint,
  required String nothing,
  required List<PickerItem<T>> items,
  List<PickerItem<T>> Function(String query)? find,
  Set<T> chosen = const {},
}) => showDialog<({T value})>(
  context: context,
  builder: (context) => _SearchPicker<T>(
    title: title,
    hint: hint,
    nothing: nothing,
    items: items,
    find: find,
    chosen: chosen,
    onOne: (value) => Navigator.pop(context, (value: value)),
  ),
);

/// Asks for any number of `items`, as [pickOne] does for one: a tap or
/// Enter ticks a row or clears it, and the button `action` («Aplicar» by
/// default) ends. What is ticked then, or null if cancelled. What is in
/// `chosen` and not among `items` stays in the answer.
Future<Set<T>?> pickSeveral<T>(
  BuildContext context, {
  required String title,
  required String hint,
  required String nothing,
  required List<PickerItem<T>> items,
  List<PickerItem<T>> Function(String query)? find,
  Set<T> chosen = const {},
  String? action,
}) => showDialog<Set<T>>(
  context: context,
  builder: (context) => _SearchPicker<T>(
    title: title,
    hint: hint,
    nothing: nothing,
    items: items,
    find: find,
    chosen: chosen,
    action: action ?? context.l10n.apply,
    onSeveral: (values) => Navigator.pop(context, values),
  ),
);

class _SearchPicker<T> extends StatefulWidget {
  const _SearchPicker({
    required this.title,
    required this.hint,
    required this.nothing,
    required this.items,
    required this.find,
    required this.chosen,
    this.action = '',
    this.onOne,
    this.onSeveral,
  });

  final String title;
  final String hint;
  final String nothing;
  final List<PickerItem<T>> items;
  final List<PickerItem<T>> Function(String query)? find;
  final Set<T> chosen;
  final String action;

  /// One of the two: what it is for.
  final ValueChanged<T>? onOne;
  final ValueChanged<Set<T>>? onSeveral;

  @override
  State<_SearchPicker<T>> createState() => _SearchPickerState<T>();
}

class _SearchPickerState<T> extends State<_SearchPicker<T>> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  late final _ticked = {...widget.chosen};
  late final _tall = widget.items.any((i) => i.detail != null);
  late List<PickerItem<T>> _shown = widget.items;
  late int _at = math.max(
    0,
    widget.items.indexWhere((i) => widget.chosen.contains(i.value)),
  );

  /// What was typed when [_shown] was found.
  String _found = '';

  /// The highlighted row was the last thing tapped.
  bool _tapped = false;

  /// The highlight moved with an arrow held down: it is said once let go.
  bool _unsaid = false;

  bool get _several => widget.onSeveral != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reveal();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onQuery(String text) {
    final q = text.trim();
    if (q == _found) return;
    _found = q;
    _tapped = false;
    setState(() {
      _shown = q.isEmpty ? widget.items : (widget.find ?? _match)(q);
      _at = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    // Enter takes the first: it is to be known which.
    _shown.isEmpty ? _say(widget.nothing) : _sayRow();
  }

  List<PickerItem<T>> _match(String query) {
    final q = query.toLowerCase();
    final found = <(PickerItem<T>, int, int)>[];
    for (final (i, item) in widget.items.indexed) {
      final title = matchScore(item.title, q);
      final detail = matchScore(item.detail ?? '', q);
      final score = [
        ?title,
        // Its letters scattered in an address mean nothing.
        if (detail != null && detail < 3) detail + 1,
      ];
      if (score.isNotEmpty) found.add((item, score.reduce(math.min), i));
    }
    // As they come within a score: the sort alone does not keep that.
    found.sort((a, b) => a.$2 != b.$2 ? a.$2 - b.$2 : a.$3 - b.$3);
    return [for (final (item, _, _) in found) item];
  }

  void _say(String text) {
    if (WidgetsBinding.instance.semanticsEnabled) announce(context, text);
  }

  /// Says the highlighted row: the focus is in the field, and stays there.
  void _sayRow({String? also}) {
    _unsaid = false;
    if (_shown.isEmpty) return;
    final item = _shown[_at];
    _say([item.title, ?item.detail, ?item.trailing, ?also].join(', '));
  }

  void _move(int step) {
    if (_shown.isEmpty) return;
    _tapped = false;
    setState(() => _at = (_at + step) % _shown.length);
    _reveal();
  }

  /// The rows are all as high, so that the highlighted one is found without
  /// being built: going round, it is at the other end.
  void _reveal() {
    if (!_scroll.hasClients || _shown.isEmpty) return;
    final view = _scroll.position;
    final height = _rowHeight(context);
    final top = _at * height;
    final to = math.min(
      top,
      math.max(view.pixels, top + height - view.viewportDimension),
    );
    if (to != view.pixels) view.jumpTo(to);
  }

  void _pick(int i) {
    if (i >= _shown.length) return;
    final value = _shown[i].value;
    if (widget.onOne case final onOne?) return onOne(value);
    setState(() {
      _at = i;
      if (!_ticked.remove(value)) _ticked.add(value);
    });
    _sayRow(also: context.l10n.selectedCountOnly(_ticked.length));
  }

  /// The Enter of a phone's keyboard, or its «Done».
  void _onSubmitted() {
    // After a tap it is to put the keyboard away: that row is ticked as the
    // user wants it.
    if (_several && touchFirst && _tapped) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    _pick(_at);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final k = event.logicalKey;
    final arrow =
        k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp;
    if (event is KeyUpEvent) {
      if (arrow && _unsaid) _sayRow();
      return KeyEventResult.ignored;
    }
    // An input method picks its words with these keys. Android's marks every
    // word being written, and gets the keys of a keyboard first.
    if (_query.value.composing.isValid &&
        defaultTargetPlatform != TargetPlatform.android) {
      return KeyEventResult.ignored;
    }
    if (arrow) {
      _move(k == LogicalKeyboardKey.arrowDown ? 1 : -1);
      event is KeyRepeatEvent ? _unsaid = true : _sayRow();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      // Not the Enter still held down that opened the dialog.
      if (event is KeyDownEvent) _pick(_at);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Also from the field, which would keep it.
  KeyEventResult _onEscape(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _query.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    _cancel();
    return KeyEventResult.handled;
  }

  void _cancel() => Navigator.pop(context);

  void _done() => widget.onSeveral!({..._ticked});

  /// How much bigger the text is than usual, from 1.
  static double _grown(BuildContext context) => math.max(
    1,
    MediaQuery.textScalerOf(context).scale(OwText.body) / OwText.body,
  );

  double _rowHeight(BuildContext context) =>
      OwSize.control((_tall ? 48 : 34) * _grown(context));

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: compactLayout(context)
        ? const EdgeInsets.all(OwSpace.s4)
        : null,
    child: Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      namesRoute: true,
      label: widget.title,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _onEscape,
        child: SizedBox(
          width: 480,
          child: LayoutBuilder(
            builder: (context, box) => _content(
              context,
              // A phone on its side with its keyboard up: the field, its
              // buttons beside it, and what is left for the rows.
              tight: box.maxHeight < 200 + 90 * _grown(context),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _content(BuildContext context, {required bool tight}) {
    final l = context.l10n;
    final height = _rowHeight(context);
    return Padding(
      padding: EdgeInsets.all(tight ? OwSpace.s4 : OwSpace.s8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!tight)
            Padding(
              padding: const EdgeInsets.only(bottom: OwSpace.s6),
              // The dialog's name already says it.
              child: ExcludeSemantics(
                child: Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
          // Known by their keys: the field keeps its text and the phone's
          // keyboard when what is around them goes.
          Row(
            key: const ValueKey('picker.head'),
            children: [
              Expanded(child: _field(context)),
              if (tight) ...[
                const SizedBox(width: OwSpace.s2),
                IconButton(
                  key: const ValueKey('picker.cancel'),
                  tooltip: l.cancel,
                  onPressed: _cancel,
                  icon: const Icon(Icons.close, size: OwIcon.large),
                ),
                if (_several)
                  IconButton(
                    key: const ValueKey('picker.done'),
                    tooltip: widget.action,
                    onPressed: _done,
                    icon: Icon(
                      Icons.check,
                      size: OwIcon.large,
                      color: context.ow.colors.accentText,
                    ),
                  ),
              ],
            ],
          ),
          const SizedBox(height: OwSpace.s4),
          Flexible(
            key: const ValueKey('picker.list'),
            // As high with few found as with all: it would jump at each
            // letter.
            child: SizedBox(
              height: height * widget.items.length.clamp(2, 8),
              child: _shown.isEmpty ? _nothing(context) : _list(height),
            ),
          ),
          if (!tight) ...[
            const SizedBox(height: OwSpace.s6),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: OwSpace.s4,
              overflowSpacing: OwSpace.s4,
              children: [
                OutlinedButton(
                  key: const ValueKey('picker.cancel'),
                  onPressed: _cancel,
                  child: Text(l.cancel),
                ),
                if (_several)
                  FilledButton(
                    key: const ValueKey('picker.done'),
                    onPressed: _done,
                    child: Text(widget.action),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: _onKey,
    child: TextField(
      key: const ValueKey('picker.query'),
      controller: _query,
      autofocus: true,
      textInputAction: TextInputAction.done,
      onChanged: _onQuery,
      // A phone's keyboard sends no key for its Enter. The field keeps the
      // focus: there may be more to tick.
      onEditingComplete: () {},
      onSubmitted: (_) => _onSubmitted(),
      // Nor does a click on a row take it, and with it the arrows.
      onTapOutside: (_) {},
      decoration: InputDecoration(
        isDense: OwSize.dense,
        hintText: widget.hint,
        prefixIcon: Icon(
          Icons.search,
          size: OwIcon.normal,
          color: context.ow.colors.textSubtle,
        ),
      ),
    ),
  );

  Widget _nothing(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(OwSpace.s5),
    child: Text(
      widget.nothing,
      style: TextStyle(color: context.ow.colors.textMuted),
    ),
  );

  Widget _list(double height) => ListView.builder(
    controller: _scroll,
    padding: EdgeInsets.zero,
    itemExtent: height,
    itemCount: _shown.length,
    // The keyboard gives its room back to the rows.
    keyboardDismissBehavior: touchFirst
        ? ScrollViewKeyboardDismissBehavior.onDrag
        : ScrollViewKeyboardDismissBehavior.manual,
    itemBuilder: _row,
  );

  Widget _row(BuildContext context, int i) {
    final ow = context.ow;
    final c = ow.colors;
    final item = _shown[i];
    final on = _ticked.contains(item.value);
    final radius = BorderRadius.circular(ow.shape.radius);
    return MergeSemantics(
      child: Semantics(
        button: !_several,
        checked: _several ? on : null,
        selected: _several ? null : on,
        child: Material(
          color: i == _at ? c.selected : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            key: ValueKey('picker.row.${item.title}'),
            borderRadius: radius,
            // The arrows reach it from the field; Tab goes on to the
            // buttons, and not through every row.
            canRequestFocus: false,
            onTap: () {
              _tapped = true;
              _pick(i);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: OwSpace.s5),
              child: Row(
                children: [
                  if (_several) ...[
                    Icon(
                      on ? Icons.check_box : Icons.check_box_outline_blank,
                      size: OwIcon.large,
                      color: on ? c.accentText : c.textMuted,
                    ),
                    const SizedBox(width: OwSpace.s4),
                  ],
                  if (item.leading case final leading?) ...[
                    ExcludeSemantics(child: leading),
                    const SizedBox(width: OwSpace.s4),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (item.detail case final detail?)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: monoStyle(context, color: c.textMuted),
                          ),
                      ],
                    ),
                  ),
                  if (item.trailing case final trailing?) ...[
                    const SizedBox(width: OwSpace.s4),
                    Text(
                      trailing,
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                  if (!_several && on) ...[
                    const SizedBox(width: OwSpace.s4),
                    Icon(Icons.check, size: OwIcon.normal, color: c.accentText),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
