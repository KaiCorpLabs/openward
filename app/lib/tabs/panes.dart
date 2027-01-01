import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../terminal/controller.dart';

/// A node of a tab's layout: one pane, or two parts side by side.
sealed class PaneNode {}

/// One terminal, or, right after a split, none yet: the pane asks what to
/// open in it.
final class Pane extends PaneNode {
  Pane([this.controller, this.from]);

  TerminalController? controller;

  /// Set by the picker while the pane asks what to open: gives its search
  /// the keyboard.
  VoidCallback? focusPicker;

  /// The pane it was split from, for "the same host".
  final TerminalController? from;
}

/// Two parts: side by side ([Axis.horizontal]) or one above the other.
final class PaneSplit extends PaneNode {
  PaneSplit(this.axis, this.first, this.second, [this.ratio = 0.5]);

  final Axis axis;
  PaneNode first;
  PaneNode second;

  /// The first part's share of the space, as it was asked for.
  double ratio;

  /// Between which shares the room there is lets it move, as last laid out;
  /// the same one twice where there is no room to.
  double least = 0.15;
  double most = 0.85;

  /// The first part's share as it is drawn.
  double get share => ratio.clamp(least, most);

  /// The share after moving `by` from what is drawn, where it would stop
  /// included; null if it does not move that way.
  double? step(double by) {
    final to = (share + by).clamp(0.15, 0.85).clamp(least, most);
    return (to - share) * by > 1e-9 ? to : null;
  }
}

/// Where something dropped on a pane goes: the half of it that it takes.
enum DropSide {
  left,
  right,
  top,
  bottom;

  Axis get axis =>
      this == left || this == right ? Axis.horizontal : Axis.vertical;

  /// What is dropped comes first (left of, or above, the pane).
  bool get before => this == left || this == top;
}

/// A tab's panes: how they are laid out, which one has the keyboard, and
/// whether what is typed goes to several (broadcast). Broadcast lives with
/// the tab only and is never saved.
class Panes extends ChangeNotifier {
  /// With one pane; its session may come later (tests leave it out).
  Panes(TerminalController? first) : root = Pane(first) {
    active = root as Pane;
  }

  /// Panes laid out already: one taken from another tab, or all of them.
  Panes.of(this.root, {Pane? active}) {
    this.active = active ?? _leaves(root).first;
  }

  PaneNode root;

  /// Told when a split's share of the room changes (a divider dragged),
  /// instead of everyone that shows the panes: only the layout redraws,
  /// pixel by pixel, not the headers, the status bar or the banner.
  final sizes = ValueNotifier<int>(0);
  late Pane active;

  /// Shown alone, filling the tab.
  Pane? maximized;

  bool broadcast = false;
  final Set<Pane> _left = {};

  /// The split whose divider is being dragged, null for none.
  PaneSplit? resizingSplit;

  /// A divider is being dragged: the panes show their size.
  bool get resizing => resizingSplit != null;

  /// Every pane, left to right and top to bottom.
  List<Pane> get leaves => [..._leaves(root)];

  Iterable<Pane> _leaves(PaneNode n) sync* {
    switch (n) {
      case Pane():
        yield n;
      case PaneSplit(:final first, :final second):
        yield* _leaves(first);
        yield* _leaves(second);
    }
  }

  Iterable<TerminalController> get controllers =>
      leaves.map((p) => p.controller).nonNulls;

  bool get isSplit => root is PaneSplit;

  /// A new pane next to the active one (right of it, or below), which
  /// becomes active and asks what to open.
  Pane split(Axis axis) {
    final fresh = Pane(null, active.controller);
    _replace(active, PaneSplit(axis, active, fresh));
    active = fresh;
    maximized = null;
    notifyListeners();
    return fresh;
  }

  void _replace(PaneNode old, PaneNode next) {
    if (identical(root, old)) {
      root = next;
      return;
    }
    final parent = _parent(old)!;
    if (identical(parent.first, old)) {
      parent.first = next;
    } else {
      parent.second = next;
    }
  }

  PaneSplit? _parent(PaneNode child, [PaneNode? from]) {
    final n = from ?? root;
    if (n is! PaneSplit) return null;
    if (identical(n.first, child) || identical(n.second, child)) return n;
    return _parent(child, n.first) ?? _parent(child, n.second);
  }

  /// Takes a pane out; its neighbour fills the space. False if it is the
  /// only one (the tab closes instead).
  bool remove(Pane pane) {
    final parent = _parent(pane);
    if (parent == null) return false;
    final sibling = identical(parent.first, pane)
        ? parent.second
        : parent.first;
    _replace(parent, sibling);
    _left.remove(pane);
    if (identical(active, pane)) active = _leaves(sibling).first;
    // The last one left fills the tab as it is: there is nothing to restore.
    if (identical(maximized, pane) || !isSplit) maximized = null;
    // A divider that goes while it is dragged never says that it was let go.
    resizingSplit = null;
    if (leaves.length < 2) broadcast = false;
    notifyListeners();
    return true;
  }

  /// Puts `node` (a pane, or another tab's panes) in the `side` half of
  /// `at`; `focus` (or the first of them) gets the keyboard. While
  /// broadcasting, what comes in does not receive until it is let in.
  void insertBeside(Pane at, PaneNode node, DropSide side, {Pane? focus}) {
    _putBeside(at, node, side);
    if (broadcast) _left.addAll(_leaves(node));
    active = focus ?? _leaves(node).first;
    maximized = null;
    notifyListeners();
  }

  void _putBeside(Pane at, PaneNode node, DropSide side) => _replace(
    at,
    side.before
        ? PaneSplit(side.axis, node, at)
        : PaneSplit(side.axis, at, node),
  );

  /// Moves `pane` to the `side` half of `at`, another of these. It never
  /// leaves the tab: a broadcast goes on, and it receives it or not as before.
  void move(Pane pane, Pane at, DropSide side) {
    final from = _parent(pane);
    if (from == null || identical(pane, at) || _parent(at) == null) return;
    _replace(from, identical(from.first, pane) ? from.second : from.first);
    _putBeside(at, pane, side);
    active = pane;
    maximized = null;
    resizingSplit = null;
    notifyListeners();
  }

  /// Puts `node` (another tab's panes) where `pane` was: a new pane that
  /// asked what to open takes a tab already open.
  void replace(Pane pane, PaneNode node, {Pane? focus}) {
    _replace(pane, node);
    _left.remove(pane);
    if (broadcast) _left.addAll(_leaves(node));
    active = focus ?? _leaves(node).first;
    maximized = null;
    notifyListeners();
  }

  /// The pane `pane` swaps places with: the other half of its split, or
  /// the nearest pane of that half.
  Pane? swapPartner(Pane pane) {
    final parent = _parent(pane);
    if (parent == null) return null;
    final first = identical(parent.first, pane);
    final other = [..._leaves(first ? parent.second : parent.first)];
    return first ? other.first : other.last;
  }

  /// Swaps the places of two panes; each keeps its session.
  void swap(Pane a, Pane b) {
    if (identical(a, b)) return;
    final pa = _parent(a), pb = _parent(b);
    if (pa == null || pb == null) return;
    final aFirst = identical(pa.first, a), bFirst = identical(pb.first, b);
    if (identical(pa, pb)) {
      pa.first = aFirst ? b : a;
      pa.second = aFirst ? a : b;
    } else {
      aFirst ? pa.first = b : pa.second = b;
      bFirst ? pb.first = a : pb.second = a;
    }
    notifyListeners();
  }

  /// How many panes sit side by side in `node` along `axis`.
  static int _across(PaneNode node, Axis axis) => switch (node) {
    Pane() => 1,
    PaneSplit(axis: final a, :final first, :final second) =>
      a == axis
          ? _across(first, axis) + _across(second, axis)
          : [
              _across(first, axis),
              _across(second, axis),
            ].reduce((x, y) => x > y ? x : y),
  };

  /// The same room for each pane of `split` along its axis.
  void equalizeSplit(PaneSplit split, {bool notify = true}) {
    final a = _across(split.first, split.axis);
    final b = _across(split.second, split.axis);
    split.ratio = a / (a + b);
    if (notify) notifyListeners();
  }

  /// The same room for every pane: in each split, by the panes on each
  /// side.
  void equalize() {
    void walk(PaneNode n) {
      if (n is! PaneSplit) return;
      equalizeSplit(n, notify: false);
      walk(n.first);
      walk(n.second);
    }

    walk(root);
    notifyListeners();
  }

  /// The divider of `split` starts being dragged; null, it was let go.
  void setResizing(PaneSplit? split) {
    if (identical(resizingSplit, split)) return;
    resizingSplit = split;
    notifyListeners();
  }

  /// Gives `pane` the keyboard. While one is shown alone, this one is now:
  /// what is typed never goes to a pane that is not seen. Nothing if it is
  /// gone.
  void focus(Pane pane) {
    if (identical(active, pane) || !leaves.contains(pane)) return;
    active = pane;
    if (maximized != null) maximized = pane;
    notifyListeners();
  }

  /// `pane` has no session any more and asks what to open, with the
  /// keyboard. Nothing if it is gone.
  void empty(Pane pane) {
    if (!leaves.contains(pane)) return;
    pane.controller = null;
    active = pane;
    if (maximized != null) maximized = pane;
    notifyListeners();
  }

  void fill(Pane pane, TerminalController controller) {
    pane.controller = controller;
    notifyListeners();
  }

  void toggleMaximize() {
    maximized = maximized == null && isSplit ? active : null;
    resizingSplit = null;
    notifyListeners();
  }

  void resize(PaneSplit split, double ratio) {
    split.ratio = ratio.clamp(0.15, 0.85);
    sizes.value++;
  }

  /// Gives the active pane `by` more of the room that it shares with the
  /// other half of its split, or less if negative, as far as it is seen to
  /// move: past that, the way back would do nothing at first. Nothing while
  /// one is shown alone.
  void grow(double by) {
    final split = _parent(active);
    if (split == null || maximized != null) return;
    final to = split.step(identical(split.first, active) ? by : -by);
    if (to != null) resize(split, to);
  }

  /// The room between the two parts of a split, where its divider is.
  static const gap = 8.0;

  /// The least that `node` needs along `axis` for each of its panes to be
  /// of use.
  static double minExtent(PaneNode node, Axis axis) => switch (node) {
    Pane() => axis == Axis.horizontal ? 160 : 80,
    PaneSplit(axis: final a, :final first, :final second) =>
      a == axis
          ? minExtent(first, axis) + gap + minExtent(second, axis)
          : math.max(minExtent(first, axis), minExtent(second, axis)),
  };

  /// Turns broadcast on (every pane receives) or off. Needs two panes.
  void setBroadcast(bool on) {
    broadcast = on && leaves.length > 1;
    _left.clear();
    notifyListeners();
  }

  bool receives(Pane pane) =>
      broadcast && pane.controller != null && !_left.contains(pane);

  void setReceives(Pane pane, bool on) {
    on ? _left.remove(pane) : _left.add(pane);
    notifyListeners();
  }

  int get receiving => leaves.where(receives).length;

  /// Where typing in `pane` also goes: the other receiving panes, while
  /// broadcasting and if `pane` receives too.
  List<TerminalController> mirrorsOf(TerminalController from) {
    final pane = leaves.where((p) => p.controller == from).firstOrNull;
    if (pane == null || !receives(pane)) return const [];
    return [
      for (final p in leaves)
        if (!identical(p, pane) && receives(p)) p.controller!,
    ];
  }

  /// Where each pane sits in the unit square.
  Map<Pane, Rect> layout() {
    final out = <Pane, Rect>{};
    void walk(PaneNode n, Rect r) {
      switch (n) {
        case Pane():
          out[n] = r;
        case PaneSplit(:final axis, :final first, :final second, :final ratio):
          if (axis == Axis.horizontal) {
            final x = r.left + r.width * ratio;
            walk(first, Rect.fromLTRB(r.left, r.top, x, r.bottom));
            walk(second, Rect.fromLTRB(x, r.top, r.right, r.bottom));
          } else {
            final y = r.top + r.height * ratio;
            walk(first, Rect.fromLTRB(r.left, r.top, r.right, y));
            walk(second, Rect.fromLTRB(r.left, y, r.right, r.bottom));
          }
      }
    }

    walk(root, const Rect.fromLTWH(0, 0, 1, 1));
    return out;
  }

  /// The pane next to the active one in `direction`: the nearest that
  /// touches its side, preferring the one most in line with it.
  Pane? neighbor(AxisDirection direction) {
    final rects = layout();
    final from = rects[active]!;
    const eps = 1e-6;
    Pane? best;
    var bestScore = double.infinity;
    for (final MapEntry(key: pane, value: r) in rects.entries) {
      if (identical(pane, active)) continue;
      final (double gap, double overlap) = switch (direction) {
        AxisDirection.right => (
          r.left - from.right,
          _overlap(r.top, r.bottom, from.top, from.bottom),
        ),
        AxisDirection.left => (
          from.left - r.right,
          _overlap(r.top, r.bottom, from.top, from.bottom),
        ),
        AxisDirection.down => (
          r.top - from.bottom,
          _overlap(r.left, r.right, from.left, from.right),
        ),
        AxisDirection.up => (
          from.top - r.bottom,
          _overlap(r.left, r.right, from.left, from.right),
        ),
      };
      if (gap < -eps || overlap <= eps) continue;
      final score = gap * 10 - overlap;
      if (score < bestScore) {
        bestScore = score;
        best = pane;
      }
    }
    return best;
  }

  static double _overlap(double a0, double a1, double b0, double b1) =>
      (a1 < b1 ? a1 : b1) - (a0 > b0 ? a0 : b0);
}

/// What each pane is called in its tab: its `title`, numbered where two
/// are alike («Local 1», «Local 2»), left to right and top to bottom.
Map<Pane, String> paneNames(Panes panes, String Function(Pane) title) {
  final leaves = panes.leaves;
  final base = {for (final p in leaves) p: title(p)};
  final counts = <String, int>{};
  for (final b in base.values) {
    counts[b] = (counts[b] ?? 0) + 1;
  }
  final seen = <String, int>{};
  return {
    for (final p in leaves)
      p: counts[base[p]]! > 1
          ? '${base[p]} ${seen[base[p]!] = (seen[base[p]] ?? 0) + 1}'
          : base[p]!,
  };
}
