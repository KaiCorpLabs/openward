// What a preview shows as a tree, apart from how it is drawn: an inventory
// may have thousands of hosts, and it is laid out once instead of with
// every click.

import '../src/rust/api/programs.dart';

/// One row of the preview, in the order it is shown.
class PreviewRow {
  PreviewRow._(this.item, this.depth, this.parent);

  final ProgramItem item;
  final int depth;

  /// Its group's row, or -1 at the top.
  final int parent;

  /// The rows under it, all the way down: they are the ones that follow.
  int get below => _below;
  int _below = 0;

  /// The hosts among them, and those that can come.
  int get hosts => _hosts;
  int _hosts = 0;
  int get pickable => _pickable;
  int _pickable = 0;

  /// Of those, the ones picked, and whether any of them goes in here now.
  int _picked = 0;
  bool _filled = false;
}

/// The preview's groups and hosts as a tree, and what is picked in it.
class PreviewTree {
  PreviewTree(
    List<ProgramItem> items, [
    List<ProgramWarning> warnings = const [],
  ]) {
    _layOut(items);
    for (final h in items) {
      if (h.isGroup) continue;
      _targets.putIfAbsent(h.id, () => h);
      if (canCome(h)) picked.add(h.id);
    }
    for (final h in items) {
      for (final through in _jumpsOf(h)) {
        (_jumpers[through.id] ??= []).add(h);
      }
    }
    final ids = {for (final r in rows) r.item.id};
    for (final w in warnings) {
      // Of a host that is here there is nothing to pick for a tunnel that
      // was left out: it lacks it whatever comes.
      final lacking =
          w.kind == ProgramWarningKind.brokenTunnel &&
          (_targets[w.item]?.existing ?? false);
      final item = ids.contains(w.item) && !lacking ? w.item : null;
      if (item != null) (_about[item] ??= []).add(w);
      _warnings.add((item, w));
    }
    _count();
    // With all of it picked, what is not about any of it never will be.
    _warnings = [
      for (final (n, w) in _warnings.indexed)
        if (_applies[n]) w,
    ];
    _applies = List.filled(_warnings.length, true);
  }

  /// Each group followed by what is in it (its groups first), then the
  /// hosts outside any group.
  final List<PreviewRow> rows = [];

  /// How many hosts and groups there are, and how many hosts can come.
  int hosts = 0;
  int groups = 0;
  int pickable = 0;

  /// The hosts that can come and are not here yet.
  int fresh = 0;

  /// The hosts picked, by id: at first, all that can come.
  final Set<String> picked = {};

  /// Of those, the ones that are not here yet, and the tunnels all bring.
  int freshPicked = 0;
  int tunnels = 0;

  /// What there is to know of all that can come, and of the whole file: the
  /// same whatever is picked, in the file's order.
  late final List<ProgramWarning> warnings = [
    for (final (_, w) in _warnings) w,
  ];

  /// Whether the one at `n` is about what is picked, or about the whole
  /// file.
  bool appliesNow(int n) => _applies[n];
  List<bool> _applies = const [];

  /// Those that do, as the report will say them.
  List<ProgramWarning> get warningsNow => [
    for (final (n, w) in warnings.indexed)
      if (_applies[n]) w,
  ];

  /// The hosts, by id: what a jump goes to. Never by its label, that two
  /// hosts can have.
  final Map<String, ProgramItem> _targets = {};

  /// The hosts that jump through one, by its id.
  final Map<String, List<ProgramItem>> _jumpers = {};

  /// The warnings about each item, by its id; and all of them in the file's
  /// order, with the item or none if it is not here to say it.
  final Map<String, List<ProgramWarning>> _about = {};
  List<(String?, ProgramWarning)> _warnings = [];

  /// Something of it can come: it is new, or it was brought before and has
  /// more now.
  static bool canCome(ProgramItem h) =>
      h.unsupported == null && (!h.existing || h.completes || h.tunnels > 0);

  /// The hosts in the list that `h` jumps through.
  Iterable<ProgramItem> _jumpsOf(ProgramItem h) =>
      h.jumpIds.map((j) => _targets[j]).nonNulls;

  void _layOut(List<ProgramItem> items) {
    final ids = {
      for (final i in items)
        if (i.isGroup) i.id,
    };
    // A parent that is not here counts as none.
    final groupsIn = <String?, List<ProgramItem>>{};
    final hostsIn = <String?, List<ProgramItem>>{};
    for (final i in items) {
      final parent = i.parent;
      final into = i.isGroup ? groupsIn : hostsIn;
      (into[ids.contains(parent) ? parent : null] ??= []).add(i);
    }
    // With a stack of its own: a file may nest as deep as it likes.
    final placed = Set<ProgramItem>.identity();
    final stack = <(ProgramItem, int, int)>[];
    void enter(String? group, int depth, int row) {
      for (final i in [...?groupsIn[group], ...?hostsIn[group]].reversed) {
        stack.add((i, depth, row));
      }
    }

    void walk() {
      while (stack.isNotEmpty) {
        final (item, depth, parent) = stack.removeLast();
        if (!placed.add(item)) continue;
        rows.add(PreviewRow._(item, depth, parent));
        if (item.isGroup) enter(item.id, depth + 1, rows.length - 1);
      }
    }

    enter(null, 0, -1);
    walk();
    // Groups that are inside each other hang from nowhere: what is counted
    // is also what is shown.
    for (final i in items) {
      if (placed.contains(i)) continue;
      stack.add((i, 0, -1));
      walk();
    }
    for (final row in rows.reversed) {
      final PreviewRow(:item, :parent) = row;
      if (item.isGroup) {
        groups++;
      } else {
        hosts++;
        row._hosts = 1;
        if (canCome(item)) {
          pickable++;
          row._pickable = 1;
          if (!item.existing) fresh++;
        }
      }
      if (parent < 0) continue;
      rows[parent]
        .._below += row._below + 1
        .._hosts += row._hosts
        .._pickable += row._pickable;
    }
  }

  /// The rows to show with those groups closed, by position.
  List<int> visible(Set<String> closed) {
    final out = <int>[];
    for (var i = 0; i < rows.length; i++) {
      out.add(i);
      final PreviewRow(:item, :below) = rows[i];
      if (item.isGroup && closed.contains(item.id)) i += below;
    }
    return out;
  }

  /// Whether what is under a row (or it, a host) is picked: all, nothing,
  /// or null for some.
  bool? stateOf(int row) => _state(rows[row]._picked, rows[row]._pickable);

  /// The same, of everything.
  bool? get state => _state(picked.length, pickable);

  static bool? _state(int picked, int of) => picked == 0
      ? false
      : picked == of
      ? true
      : null;

  /// How many things there are to know of a row's item if it comes.
  int warningsOf(int row) {
    final item = rows[row].item;
    return item.isGroup || canCome(item) ? _about[item.id]?.length ?? 0 : 0;
  }

  /// Picks a host, or leaves it out, with what has to go with it.
  void pick(ProgramItem host, bool on) {
    _pick(host, on);
    _count();
  }

  /// The same with all the hosts under a group's row, or with all there
  /// are.
  void pickUnder(int? group, bool on) {
    final first = group == null ? 0 : group + 1;
    final last = group == null ? rows.length : first + rows[group]._below;
    for (var i = first; i < last; i++) {
      final item = rows[i].item;
      if (!item.isGroup && canCome(item)) _pick(item, on);
    }
    _count();
  }

  void _pick(ProgramItem h, bool on) {
    if (h.existing) {
      // It is here already, and so are its jumps: only what it brings
      // comes or not.
      on ? picked.add(h.id) : picked.remove(h.id);
    } else if (on) {
      // And what it jumps through.
      picked.add(h.id);
      final queue = [h];
      while (queue.isNotEmpty) {
        for (final next in _jumpsOf(queue.removeLast())) {
          if (next.existing || next.unsupported != null) continue;
          if (picked.add(next.id)) queue.add(next);
        }
      }
    } else {
      // And whatever jumps through it.
      picked.remove(h.id);
      final queue = [h];
      while (queue.isNotEmpty) {
        for (final o
            in _jumpers[queue.removeLast().id] ?? const <ProgramItem>[]) {
          if (!o.existing && picked.remove(o.id)) queue.add(o);
        }
      }
    }
  }

  /// What is said of the choice, once for each change of it.
  void _count() {
    freshPicked = 0;
    tunnels = 0;
    for (final r in rows) {
      r
        .._picked = 0
        .._filled = false;
    }
    final coming = <String>{};
    for (final row in rows.reversed) {
      final PreviewRow(:item, :parent) = row;
      if (!item.isGroup && picked.contains(item.id)) {
        row._picked = 1;
        tunnels += item.tunnels;
        if (!item.existing) freshPicked++;
        // One that only brings tunnels stays where it is.
        row._filled = !item.existing || item.completes;
        coming.add(item.id);
      } else if (row._filled) {
        coming.add(item.id);
      }
      if (parent < 0) continue;
      final group = rows[parent];
      group
        .._picked += row._picked
        .._filled |= row._filled;
    }
    _applies = [
      for (final (item, _) in _warnings) item == null || coming.contains(item),
    ];
  }
}
