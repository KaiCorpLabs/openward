import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/tabs/panes.dart';

void main() {
  test('splits, moves between panes and closes back to one', () {
    final panes = Panes(null);
    final a = panes.active;
    // a | b, then b over c.
    final b = panes.split(Axis.horizontal);
    expect(panes.active, same(b));
    final c = panes.split(Axis.vertical);
    expect(panes.leaves, [a, b, c]);

    final rects = panes.layout();
    expect(rects[a], const Rect.fromLTWH(0, 0, 0.5, 1));
    expect(rects[c], const Rect.fromLTWH(0.5, 0.5, 0.5, 0.5));

    expect(panes.neighbor(AxisDirection.up), same(b));
    expect(panes.neighbor(AxisDirection.left), same(a));
    expect(panes.neighbor(AxisDirection.right), isNull);
    panes.focus(a);
    // Both b and c touch a's right side: the higher one wins on a tie.
    expect(panes.neighbor(AxisDirection.right), same(b));

    // Closing b lets c take the whole right half.
    expect(panes.remove(b), isTrue);
    expect(panes.leaves, [a, c]);
    expect(panes.layout()[c], const Rect.fromLTWH(0.5, 0, 0.5, 1));
    expect(panes.remove(c), isTrue);
    expect(panes.isSplit, isFalse);
    expect(panes.remove(a), isFalse, reason: 'the last pane closes the tab');
  });

  test('a pane swaps with its neighbour, each keeping its place', () {
    final panes = Panes(null);
    final a = panes.active;
    // a | (b over c)
    final b = panes.split(Axis.horizontal);
    final c = panes.split(Axis.vertical);
    // a's neighbour is the nearest pane of the other half; c's, b.
    expect(panes.swapPartner(a), same(b));
    expect(panes.swapPartner(c), same(b));
    expect(panes.swapPartner(b), same(c));
    panes.swap(a, b);
    expect(panes.leaves, [b, a, c]);
    panes.swap(a, c);
    expect(panes.leaves, [b, c, a]);
    // The two of one split, whichever of them it is asked from.
    panes.swap(a, c);
    expect(panes.leaves, [b, a, c]);
    panes.swap(a, c);
    expect(panes.leaves, [b, c, a]);
    expect(Panes(null).swapPartner(Panes(null).active), isNull);
  });

  test('equal sizes share the room by the panes on each side', () {
    final panes = Panes(null);
    final a = panes.active;
    // a | b | c in a row, the last two split from b.
    panes.split(Axis.horizontal);
    panes.split(Axis.horizontal);
    final root = panes.root as PaneSplit;
    final inner = root.second as PaneSplit;
    panes.resize(root, 0.8);
    panes.equalize();
    expect(root.ratio, closeTo(1 / 3, 1e-9));
    expect(inner.ratio, 0.5);
    final rects = panes.layout();
    expect(rects[a]!.width, closeTo(1 / 3, 1e-9));
    // One split alone, from its divider.
    panes.resize(inner, 0.2);
    panes.equalizeSplit(inner);
    expect(inner.ratio, 0.5);
  });

  test('a pane that asks takes the panes of another tab', () {
    final panes = Panes(null);
    final a = panes.active;
    final fresh = panes.split(Axis.horizontal);
    final other = Panes(null);
    final x = other.active;
    final y = other.split(Axis.vertical);
    panes.replace(fresh, other.root, focus: y);
    expect(panes.leaves, [a, x, y]);
    expect(panes.active, same(y));
  });

  test('panes alike are numbered in their tab', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    final c = panes.split(Axis.vertical);
    final titles = {a: 'Local', b: 'web-1', c: 'Local'};
    expect(paneNames(panes, (p) => titles[p]!).values, [
      'Local 1',
      'web-1',
      'Local 2',
    ]);
  });

  test('closing the active pane gives the keyboard to its neighbour', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    expect(panes.remove(b), isTrue);
    expect(panes.active, same(a));
  });

  test('a pane maximized fills the tab until restored or closed', () {
    final panes = Panes(null);
    panes.toggleMaximize();
    expect(panes.maximized, isNull, reason: 'one pane is already all');
    final b = panes.split(Axis.horizontal);
    panes.toggleMaximize();
    expect(panes.maximized, same(b));
    panes.remove(b);
    expect(panes.maximized, isNull);
  });

  test('resizing keeps both parts visible', () {
    final panes = Panes(null);
    panes.split(Axis.horizontal);
    final split = panes.root as PaneSplit;
    panes.resize(split, 0.99);
    expect(split.ratio, 0.85);
    panes.resize(split, 0);
    expect(split.ratio, 0.15);
  });

  test('broadcast needs two panes and is off again with one', () {
    final panes = Panes(null);
    panes.setBroadcast(true);
    expect(panes.broadcast, isFalse);
    final b = panes.split(Axis.horizontal);
    panes.setBroadcast(true);
    expect(panes.broadcast, isTrue);
    panes.remove(b);
    expect(panes.broadcast, isFalse);
  });

  test('dragging a divider tells only the layout', () {
    final panes = Panes(null)..split(Axis.horizontal);
    var everyone = 0, layout = 0;
    panes.addListener(() => everyone++);
    panes.sizes.addListener(() => layout++);
    panes.resize(panes.root as PaneSplit, 0.7);
    panes.resize(panes.root as PaneSplit, 0.99);
    expect((everyone, layout), (0, 2));
    expect((panes.root as PaneSplit).ratio, 0.85, reason: 'kept in bounds');
  });

  test('with one maximized, the pane that gets the keyboard is the one '
      'shown', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    panes.focus(a);
    expect(panes.maximized, isNull, reason: 'none was');
    panes.toggleMaximize();
    panes.focus(b);
    expect(panes.active, same(b));
    expect(panes.maximized, same(b));
    panes.toggleMaximize();
    expect(panes.maximized, isNull);
  });

  test('the last pane left is not a maximized one', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    final c = panes.split(Axis.horizontal);
    panes.toggleMaximize();
    panes.remove(a);
    expect(panes.maximized, same(c), reason: 'there are two yet');
    panes.remove(b);
    expect(panes.maximized, isNull);
  });

  test('a pane that comes in is seen: none stays maximized', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    panes.toggleMaximize();
    final c = panes.split(Axis.vertical);
    expect(panes.maximized, isNull);

    panes.toggleMaximize();
    final d = Pane();
    panes.insertBeside(a, d, DropSide.left);
    expect(panes.maximized, isNull);
    expect(panes.leaves, [d, a, b, c]);

    panes.toggleMaximize();
    final e = Pane();
    panes.replace(c, e);
    expect(panes.maximized, isNull);
    expect(panes.leaves, [d, a, b, e]);
  });

  test('only the divider that is dragged is marked, until it is let go', () {
    final panes = Panes(null);
    final a = panes.active;
    panes
      ..split(Axis.horizontal)
      ..split(Axis.horizontal);
    final root = panes.root as PaneSplit;
    final inner = root.second as PaneSplit;
    var told = 0;
    panes.addListener(() => told++);
    panes.setResizing(inner);
    panes.setResizing(inner);
    expect(told, 1);
    expect(panes.resizing, isTrue);
    expect(panes.resizingSplit, same(inner));
    panes.setResizing(null);
    expect(told, 2);
    expect(panes.resizing, isFalse);

    // Its divider goes while it is dragged.
    panes.setResizing(root);
    panes.remove(a);
    expect(panes.resizing, isFalse);
  });

  test('the active pane grows at the expense of the other half of its '
      'split', () {
    final panes = Panes(null);
    final a = panes.active;
    panes.grow(0.1);
    expect(panes.isSplit, isFalse, reason: 'alone, it has all the room');

    // a | (b over c)
    final b = panes.split(Axis.horizontal);
    final c = panes.split(Axis.vertical);
    final root = panes.root as PaneSplit;
    final inner = root.second as PaneSplit;
    panes.grow(0.1);
    expect(inner.ratio, closeTo(0.4, 1e-9), reason: 'c is the second');
    expect(root.ratio, 0.5);
    panes.focus(b);
    panes.grow(0.2);
    expect(inner.ratio, closeTo(0.6, 1e-9));
    panes.grow(-0.1);
    expect(inner.ratio, closeTo(0.5, 1e-9));
    panes.focus(a);
    panes.grow(0.1);
    expect(root.ratio, closeTo(0.6, 1e-9));

    panes.grow(1);
    expect(root.ratio, 0.85);
    panes.grow(-1);
    expect(root.ratio, 0.15);

    panes.focus(c);
    panes.toggleMaximize();
    panes.grow(0.1);
    expect(inner.ratio, closeTo(0.5, 1e-9), reason: 'it would not be seen');
  });

  test('a layout needs the room of its panes and of what is between them', () {
    final panes = Panes(null);
    double wide() => Panes.minExtent(panes.root, Axis.horizontal);
    double high() => Panes.minExtent(panes.root, Axis.vertical);
    expect((wide(), high()), (160, 80));
    panes.split(Axis.horizontal);
    expect((wide(), high()), (160 + 8 + 160, 80));
    // Across the split, what the larger part needs.
    panes.split(Axis.vertical);
    expect((wide(), high()), (160 + 8 + 160, 80 + 8 + 80));
    panes.split(Axis.horizontal);
    expect((wide(), high()), (160 * 3 + 8 * 2, 80 + 8 + 80));
  });

  test('a pane emptied tells it, also when it had the keyboard already', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    var told = 0;
    panes.addListener(() => told++);
    panes.empty(b);
    expect(told, 1);
    expect(panes.active, same(b));
    panes.toggleMaximize();
    panes.empty(a);
    expect(panes.active, same(a));
    expect(panes.maximized, same(a));
  });

  test('a pane that is gone neither takes the keyboard nor is emptied', () {
    final panes = Panes(null);
    final a = panes.active;
    final b = panes.split(Axis.horizontal);
    panes.remove(a);
    var told = 0;
    panes
      ..addListener(() => told++)
      ..focus(a)
      ..empty(a);
    expect(panes.active, same(b));
    expect(told, 0);
  });

  test('a pane moves beside another of its tab', () {
    final panes = Panes(null);
    final a = panes.active;
    // a | (b over c)
    final b = panes.split(Axis.horizontal);
    final c = panes.split(Axis.vertical);
    panes.toggleMaximize();
    var told = 0;
    panes.addListener(() => told++);
    panes.move(a, c, DropSide.right);
    expect(told, 1);
    expect(panes.leaves, [b, c, a]);
    final root = panes.root as PaneSplit;
    expect(root.axis, Axis.vertical);
    expect(root.first, same(b));
    expect((root.second as PaneSplit).axis, Axis.horizontal);
    expect(panes.active, same(a));
    expect(panes.maximized, isNull);

    // Beside the one it shares its split with.
    panes.move(a, c, DropSide.top);
    expect(panes.leaves, [b, a, c]);
    expect((root.second as PaneSplit).axis, Axis.vertical);

    panes
      ..move(a, a, DropSide.left)
      ..move(Pane(), a, DropSide.left)
      ..move(a, Pane(), DropSide.left);
    expect(panes.leaves, [b, a, c]);
    expect(told, 2);
  });

  test('a pane grows only as far as there is room, and back at once', () {
    final panes = Panes(null);
    final a = panes.active;
    panes.split(Axis.horizontal);
    panes.focus(a);
    final root = panes.root as PaneSplit
      ..least = 0.2
      ..most = 0.6;
    for (var i = 0; i < 5; i++) {
      panes.grow(0.05);
    }
    expect(root.ratio, closeTo(0.6, 1e-9));
    panes.grow(-0.05);
    expect(root.ratio, closeTo(0.55, 1e-9));

    // Shared out when there was more room: from where it is drawn.
    root.ratio = 0.85;
    panes.grow(0.05);
    expect(root.ratio, 0.85, reason: 'it is at its end');
    panes.grow(-0.05);
    expect(root.ratio, closeTo(0.55, 1e-9));

    // No room to share out another way.
    root
      ..least = 0.5
      ..most = 0.5;
    panes
      ..grow(0.05)
      ..grow(-0.05);
    expect(root.ratio, closeTo(0.55, 1e-9));
  });
}
