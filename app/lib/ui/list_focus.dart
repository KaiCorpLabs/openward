// The keyboard in a list that builds only what is in view.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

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
  /// keyboard stays when its row is out of view and gone. What had it before
  /// would get it otherwise, and a text field takes the view with it.
  final _edge = FocusNode(debugLabel: 'ListFocus', skipTraversal: true);
  FocusNode? _list;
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
    final list = _list!;
    if (node == list || node.ancestors.contains(list)) return 0;
    return node.rect.center.dy < list.rect.center.dy ? -1 : 1;
  }

  /// How far what is built reaches: the view and some more on both sides.
  Rect get _built =>
      _list!.rect.inflate(RenderAbstractViewport.defaultCacheExtent);

  void _go(
    FocusNode to, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    if (_looking) return;
    final back =
        alignmentPolicy == ScrollPositionAlignmentPolicy.keepVisibleAtStart;
    final from = primaryFocus;
    if (_list != null && from != null && (from.context?.mounted ?? false)) {
      final (was, will) = (_side(from), _side(to));
      // What is not a row of a lazy part is there however far, and above
      // the first of them: over all the rows that are not built.
      final over = will < 0 || will == 0 && to.rect.bottom < _built.top;
      if (back ? was >= 0 && over : was <= 0 && will > 0) {
        unawaited(_look(to, back: back, inside: was == 0));
        return;
      }
    }
    _focus(to, back: back);
  }

  void _focus(FocusNode to, {required bool back}) {
    // Next in line, before it: see [_edge].
    if (_list != null && _side(to) == 0) _edge.requestFocus();
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      to,
      alignmentPolicy: back
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  /// Moves the list on for what comes before `past`.
  Future<void> _look(
    FocusNode past, {
    required bool back,
    required bool inside,
  }) async {
    _looking = true;
    try {
      if (inside) _edge.requestFocus();
      var found = await _next(past, back: back);
      var up = back;
      if (found == null && !inside) {
        // Into it, with nothing from there on: what is behind is not to be
        // left out.
        found = await _next(past, back: !back);
        if (found != null) up = !back;
      }
      final to = found ?? past;
      if (to.context?.mounted ?? false) _focus(to, back: up);
    } finally {
      _looking = false;
    }
  }

  /// What takes the keyboard next in the list, beyond what is built now and
  /// up to `past`; null at its end.
  Future<FocusNode?> _next(FocusNode past, {required bool back}) async {
    final list = _list!;
    final had = list.traversalDescendants.toSet()..remove(past);
    while (true) {
      // Closed meanwhile.
      final edge = _edge.context;
      if (edge == null || !edge.mounted) return null;
      final at = Scrollable.of(edge).position;
      final page = at.viewportDimension;
      final to = (at.pixels + (back ? -page : page)).clamp(
        at.minScrollExtent,
        at.maxScrollExtent,
      );
      if (to == at.pixels) return null;
      at.jumpTo(to);
      await WidgetsBinding.instance.endOfFrame;
      final built = _built;
      final more = ReadingOrderTraversalPolicy.sort([
        for (final n in list.traversalDescendants)
          if (!had.contains(n) && built.overlaps(n.rect)) n,
      ]);
      if (more.isNotEmpty) return back ? more.last : more.first;
    }
  }
}
