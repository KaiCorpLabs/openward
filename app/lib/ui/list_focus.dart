// The keyboard in a list that builds only what is in view.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Brings a row into view, as little as it takes and whichever side it is
/// out by; nothing moves if it is in view already. For lists that move a
/// highlight while the focus stays in a search field: give the chosen row a
/// `GlobalKey` and call this once it is laid out (after the frame). The row
/// must be built: a lazy list that goes round from one end to the other has
/// none there yet.
void revealRow(BuildContext row) {
  for (final side in const [
    ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  ]) {
    unawaited(Scrollable.ensureVisible(row, alignmentPolicy: side));
  }
}

/// Tab, Shift+Tab and the arrows, in a list between other controls.
///
/// They go to what is built, which in a lazy list is the view and little
/// more. When all of that is past, and what is there takes no keyboard (a
/// row that cannot be picked, a paragraph), they would leave the list with
/// the rest of it never seen: here it moves on a page and looks again, and
/// they leave it only at its end.
class ListFocus {
  /// For the group of the whole window and for the list's own, so that the
  /// controls on both sides of it are asked too.
  late final FocusTraversalPolicy policy = ReadingOrderTraversalPolicy(
    requestFocusCallback: _go,
  );

  /// The list's top edge, wherever it is: no stop of its own, but where the
  /// keyboard stays when its row is out of view and gone, and while the next
  /// one is looked for. What had it before would get it otherwise, and a
  /// text field takes the view with it.
  final _edge = FocusNode(debugLabel: 'ListFocus', skipTraversal: true);
  late FocusNode _list;
  bool _looking = false;

  void dispose() => _edge.dispose();

  Widget list({required List<Widget> slivers}) => FocusTraversalGroup(
    policy: policy,
    onFocusNodeCreated: (node) => _list = node,
    child: CustomScrollView(
      slivers: [
        PinnedHeaderSliver(
          child: Focus(
            focusNode: _edge,
            includeSemantics: false,
            child: const SizedBox.shrink(),
          ),
        ),
        ...slivers,
      ],
    ),
  );

  /// Where it is: 0 in the list, -1 over it and 1 under it.
  int _side(FocusNode node) {
    if (node.ancestors.contains(_list)) return 0;
    return node.rect.center.dy < _list.rect.center.dy ? -1 : 1;
  }

  /// How far what is built reaches: the view and some more on both sides.
  Rect get _built =>
      _list.rect.inflate(RenderAbstractViewport.defaultCacheExtent);

  void _go(
    FocusNode to, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    final from = primaryFocus;
    // An arrow goes back to where the opposite one came from, and the edge
    // is no place to go to.
    if (from == _edge) policy.invalidateScopeData(_edge.nearestScope!);
    if (_looking) return;
    final back =
        alignmentPolicy == ScrollPositionAlignmentPolicy.keepVisibleAtStart;
    if (from != null && (from.context?.mounted ?? false)) {
      final (was, will) = (_side(from), _side(to));
      // What is not a row of a lazy part is there however far, and above
      // the first of them: over all the rows that are not built.
      final over = will < 0 || will == 0 && to.rect.bottom < _built.top;
      if (back ? was >= 0 && over : was <= 0 && will > 0) {
        // Into the list, with nothing from there on, what is behind is not
        // to be left out.
        unawaited(_look(to, [back, if (was != 0) !back]));
        return;
      }
    }
    unawaited(_focus(to));
  }

  /// The keyboard to it, and it into view.
  Future<void> _focus(FocusNode to) async {
    // Next in line, before it: see [_edge].
    if (_side(to) == 0) _edge.requestFocus();
    to.requestFocus();
    revealRow(to.context!);
    // Past rows that were not built, how far it was is a guess until now.
    await WidgetsBinding.instance.endOfFrame;
    if (to.hasPrimaryFocus) revealRow(to.context!);
  }

  /// Moves the list on, back or not, until there is something in it that
  /// takes the keyboard and was not built, up to `past`; or to its end, and
  /// then it is for `past`.
  Future<void> _look(FocusNode past, List<bool> ways) async {
    _looking = true;
    _edge.requestFocus();
    try {
      for (final back in ways) {
        final had = _list.traversalDescendants.toSet()..remove(past);
        while (_turn(back: back)) {
          await WidgetsBinding.instance.endOfFrame;
          // The list was closed, or the user went elsewhere.
          if (!_edge.hasPrimaryFocus) return;
          final built = _built;
          final more = ReadingOrderTraversalPolicy.sort([
            for (final n in _list.traversalDescendants)
              if (!had.contains(n) && built.overlaps(n.rect)) n,
          ]);
          if (more.isNotEmpty) {
            unawaited(_focus(back ? more.last : more.first));
            return;
          }
        }
      }
      if (past.context?.mounted ?? false) unawaited(_focus(past));
    } finally {
      _looking = false;
    }
  }

  /// Moves the list on a page; false if it was at its end.
  bool _turn({required bool back}) {
    final at = Scrollable.of(_edge.context!).position;
    final page = at.viewportDimension;
    final to = (at.pixels + (back ? -page : page)).clamp(
      at.minScrollExtent,
      at.maxScrollExtent,
    );
    if (to == at.pixels) return false;
    at.jumpTo(to);
    return true;
  }
}
