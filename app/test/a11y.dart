// The accessibility guidelines of the app, and a walk with Tab: what both
// audits go by, the one in a window (integration_test/a11y_test.dart) and
// the one without (a11y_test.dart).

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What is wrong on the screen there is now, a line for each thing: in which
/// look, on which screen, against which rule, and what.
Future<List<String>> a11yProblems(
  WidgetTester tester, {
  required String look,
  required String screen,
}) async {
  final problems = <String>[];
  for (final rule in const [
    TargetsNamed(),
    TargetSize(),
    ButtonsAct(),
    TextContrast(),
    TextSize(),
  ]) {
    final e = await rule.evaluate(tester);
    if (e.passed) continue;
    for (final line in (e.reason ?? '').split('\n')) {
      problems.add('$look · $screen · ${rule.description}: $line');
    }
  }
  return problems;
}

/// What a node says and where it is in the window. One that says nothing is
/// told by what it is in.
String describeNode(SemanticsNode node) {
  String said(SemanticsNode n) {
    final d = n.getSemanticsData();
    return [
      d.label,
      d.tooltip,
      d.value,
      d.hint,
    ].where((s) => s.isNotEmpty).join(' / ').replaceAll('\n', ' ');
  }

  var rect = node.rect;
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    if (n.transform case final t?) rect = MatrixUtils.transformRect(t, rect);
  }
  final at =
      'at ${rect.left.round()},${rect.top.round()} '
      '(${rect.width.round()}×${rect.height.round()})';
  final name = said(node);
  if (name.isNotEmpty) return '«$name» $at';
  for (var n = node.parent; n != null; n = n.parent) {
    final around = said(n);
    if (around.isNotEmpty) return 'no name, in «$around», $at';
  }
  return 'no name, $at';
}

/// Every node under [node], and itself.
Iterable<SemanticsNode> _nodes(SemanticsNode node) sync* {
  yield node;
  final children = <SemanticsNode>[];
  node.visitChildren((child) {
    children.add(child);
    return true;
  });
  for (final child in children) {
    yield* _nodes(child);
  }
}

Iterable<SemanticsNode> _allNodes(WidgetTester tester) => [
  for (final view in tester.binding.renderViews)
    ..._nodes(view.owner!.semanticsOwner!.rootSemanticsNode!),
];

/// Flutter's `labeledTapTargetGuideline`, that says which one it is.
class TargetsNamed extends AccessibilityGuideline {
  const TargetsNamed();

  @override
  String get description => 'Every control has a name';

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) {
    final nameless = _allNodes(tester).where((n) {
      if (n.isMergedIntoParent ||
          n.isInvisible ||
          n.flagsCollection.isHidden ||
          n.flagsCollection.isTextField) {
        return false;
      }
      final d = n.getSemanticsData();
      return (d.hasAction(SemanticsAction.tap) ||
              d.hasAction(SemanticsAction.longPress)) &&
          d.label.isEmpty &&
          d.tooltip.isEmpty;
    });
    return nameless.isEmpty
        ? const Evaluation.pass()
        : Evaluation.fail(nameless.map(describeNode).join('\n'));
  }
}

/// 28×28: the least the app gives a control in a line of text (32 apart),
/// WCAG 2.2's target size and some. A control partly scrolled out of view
/// is not measured: its rect is what shows of it.
class TargetSize extends AccessibilityGuideline {
  const TargetSize();

  static const least = 28.0;

  @override
  String get description => 'Every control is at least 28×28';

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) {
    final small = find.semantics.byPredicate((n) {
      final d = n.getSemanticsData();
      if (!d.hasAction(SemanticsAction.tap)) return false;
      if (n.isMergedIntoParent || n.isInvisible) return false;
      final r = n.rect;
      final clip = n.parentPaintClipRect;
      if (clip != null &&
          (r.top <= clip.top + 0.5 ||
              r.bottom >= clip.bottom - 0.5 ||
              r.left <= clip.left + 0.5 ||
              r.right >= clip.right - 0.5)) {
        return false;
      }
      return r.width < least - 0.01 || r.height < least - 0.01;
    }).evaluate();
    return small.isEmpty
        ? const Evaluation.pass()
        : Evaluation.fail(
            small
                .map(
                  (n) =>
                      '${n.rect.size.width.toStringAsFixed(1)}×'
                      '${n.rect.size.height.toStringAsFixed(1)} '
                      '${describeNode(n)}',
                )
                .join('\n'),
          );
  }
}

/// Every button a screen reader finds can be pressed from it: a button
/// node without a tap action is one VoiceOver names and cannot use.
class ButtonsAct extends AccessibilityGuideline {
  const ButtonsAct();

  @override
  String get description => 'Every button node has a tap action';

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) {
    final mute = find.semantics.byPredicate((n) {
      final f = n.flagsCollection;
      if (!f.isButton) return false;
      if (f.isEnabled == ui.Tristate.isFalse) return false;
      return !n.getSemanticsData().hasAction(SemanticsAction.tap);
    }).evaluate();
    return mute.isEmpty
        ? const Evaluation.pass()
        : Evaluation.fail(mute.map(describeNode).join('\n'));
  }
}

/// Text reads on what it sits on: 4.5:1, 3:1 when large (WCAG 1.4.3). Its
/// colors from the tree, as drawn (the guideline that reads pixels takes a
/// button's outline for its text); what is under it, the nearest colored
/// ancestors, blended until one is opaque. Disabled controls are exempt.
class TextContrast extends AccessibilityGuideline {
  const TextContrast();

  @override
  String get description => 'Text reads at 4.5:1 on its background';

  static double _lum(Color c) {
    double ch(double v) =>
        v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) * 1.0;
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  static double ratio(Color a, Color b) {
    final (x, y) = (_lum(a), _lum(b));
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  /// What paints under `e`, and how much its opacity lets through; null
  /// when it sits in a disabled control or nothing opaque is found.
  static (Color, double)? _under(Element e) {
    final layers = <Color>[];
    var opacity = 1.0;
    var disabled = false;
    Color? opaque;
    e.visitAncestorElements((a) {
      final w = a.widget;
      if (w is ButtonStyleButton && !w.enabled) disabled = true;
      // A theme's terminal palette as it is: the page says its contrast.
      if (w.key == const ValueKey('appearance.terminalSample')) {
        disabled = true;
      }
      return !disabled;
    });
    if (disabled) return null;
    e.visitAncestorElements((a) {
      final w = a.widget;
      if (w is Opacity) opacity *= w.opacity;
      final color = switch (w) {
        ColoredBox(:final color) => color,
        DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
        Material(:final color?, :final type)
            when type != MaterialType.transparency =>
          color,
        _ => null,
      };
      if (color == null || color.a == 0) return true;
      if (color.a >= 1) {
        opaque = color;
        return false;
      }
      layers.add(color);
      return true;
    });
    if (disabled || opaque == null) return null;
    var bg = opaque!;
    for (final c in layers.reversed) {
      bg = Color.alphaBlend(c, bg);
    }
    return (bg, opacity);
  }

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) {
    final low = <String>{};
    for (final e in find.byType(RichText).evaluate()) {
      final box = e.renderObject;
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final under = _under(e);
      if (under == null) continue;
      final (bg, opacity) = under;
      final base = DefaultTextStyle.of(e).style;
      void visit(InlineSpan span, TextStyle style) {
        final here = style.merge(span.style);
        if (span is! TextSpan) return;
        final text = (span.text ?? '')
            .replaceAll(RegExp('[\u200b-\u200f\u2060\ufeff\ue000-\uf8ff]'), '')
            .trim();
        final color = here.color;
        if (text.isNotEmpty && color != null && color.a * opacity > 0.05) {
          final fg = Color.alphaBlend(
            color.withValues(alpha: color.a * opacity),
            bg,
          );
          final size = here.fontSize ?? 14;
          final bold = (here.fontWeight?.value ?? 400) >= 700;
          final large = size >= 18 || (bold && size >= 14);
          final r = ratio(fg, bg);
          if (r < (large ? 3 : 4.5)) {
            low.add(
              '${r.toStringAsFixed(2)}:1 «${text.length > 40 ? '${text.substring(0, 40)}…' : text}»',
            );
          }
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, here);
        }
      }

      visit((e.widget as RichText).text, base);
    }
    return low.isEmpty
        ? const Evaluation.pass()
        : Evaluation.fail(low.join('\n'));
  }
}

/// No text on screen under 12 px (before the user's own text size).
class TextSize extends AccessibilityGuideline {
  const TextSize();

  static const minimum = 12.0;

  @override
  String get description => 'Text is at least $minimum px';

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) {
    final small = <String>{};
    void visit(InlineSpan span, double size) {
      final here = span.style?.fontSize ?? size;
      if (span is TextSpan) {
        // Without the invisible characters some widgets lay out with, nor
        // icons, which are glyphs of a font in Unicode's private use area.
        final text = (span.text ?? '')
            .replaceAll(RegExp('[\u200b-\u200f\u2060\ufeff\ue000-\uf8ff]'), '')
            .trim();
        if (text.isNotEmpty && here < minimum) {
          small.add(
            '${here.toStringAsFixed(1)} px: «${text.length > 40 ? '${text.substring(0, 40)}…' : text}»',
          );
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, here);
        }
      }
    }

    for (final w in tester.widgetList<RichText>(find.byType(RichText))) {
      visit(w.text, 14);
    }
    return small.isEmpty
        ? const Evaluation.pass()
        : Evaluation.fail(small.join('\n'));
  }
}

/// What can be pressed in [inside], as a screen reader has it.
Set<SemanticsNode> pressable(WidgetTester tester, Finder inside) {
  final targets = <SemanticsNode>{};
  void gather(RenderObject object) {
    final node = object.debugSemantics;
    if (node != null && node.attached) {
      targets.addAll(_nodes(node));
    } else {
      object.visitChildren(gather);
    }
  }

  gather(tester.renderObject(inside));
  return targets..removeWhere((n) {
    final d = n.getSemanticsData();
    return n.isMergedIntoParent ||
        n.isInvisible ||
        !d.hasAction(SemanticsAction.tap) ||
        d.flagsCollection.isEnabled == ui.Tristate.isFalse ||
        // Text to select, which does nothing.
        (d.flagsCollection.isTextField && d.flagsCollection.isReadOnly);
  });
}

/// Goes through [inside] with Tab, and back with Shift+Tab, and says what
/// can be pressed there and never had the keyboard, and where the keyboard
/// went that is not of the same route: a dialog keeps it.
///
/// From wherever the keyboard gets to, in whatever way, Tab goes on: a key of
/// the screen's own may be the only way into a part of it. A stop that Tab or
/// Shift+Tab does not leave is told: whoever has no mouse stays there. A list
/// may keep the keyboard for all its rows, which are then reached with it; a
/// button, never. With [leap], a key that takes the keyboard to another part
/// of the screen, it is pressed from each stop too. [path] gets all it went
/// through, in order.
Future<List<String>> tabWalk(
  WidgetTester tester, {
  required String look,
  required String screen,
  required Finder inside,
  LogicalKeyboardKey? leap,
  List<String>? path,
}) async {
  final problems = <String>{};
  void add(String what) => problems.add('$look · $screen · With Tab: $what');

  final route = ModalRoute.of(tester.element(inside));
  final stops = <FocusNode>{};

  /// Those Tab was pressed from.
  final left = <FocusNode>{};
  final focused = <int>{};

  Future<FocusNode?> settle() async {
    await tester.pump();
    // What is out of view scrolls into it.
    await tester.pump(const Duration(milliseconds: 150));
    for (final n in _allNodes(tester)) {
      if (n.flagsCollection.isFocused != ui.Tristate.isTrue) continue;
      var whole = n;
      while (whole.isMergedIntoParent && whole.parent != null) {
        whole = whole.parent!;
      }
      focused.add(whole.id);
      path?.add(describeNode(whole));
    }
    final now = FocusManager.instance.primaryFocus;
    return now == null || now is FocusScopeNode ? null : now;
  }

  String name(FocusNode node) =>
      node.debugLabel ?? '${node.context?.widget.toStringShort()}';

  /// Notes a stop; false if it is none.
  bool stop(FocusNode? node) {
    final context = node?.context;
    if (node == null || context == null) return false;
    if (stops.contains(node)) return true;
    if (ModalRoute.of(context) != route) {
      add('the keyboard leaves for ${name(node)} of another route');
      return false;
    }
    return stops.add(node);
  }

  Future<FocusNode?> press({required bool back}) async {
    if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    return settle();
  }

  /// From [from], or from nowhere, until it comes to a stop it has gone on
  /// from.
  Future<void> walk(FocusNode? from, {bool back = false}) async {
    final gone = back ? <FocusNode>{} : left;
    var at = from;
    var blanks = 0;
    for (var i = 0; i < 200; i++) {
      if (at != null && !gone.add(at)) return;
      final next = await press(back: back);
      if (next == null) {
        // Past the last one the keyboard may be nowhere for a key or two.
        if (++blanks == 4) return;
      } else if (!stop(next)) {
        return;
      } else if (next == at) {
        // The only one there is has nowhere to go.
        final there = next.nearestScope?.traversalDescendants.length ?? 0;
        if (there > 1) {
          add(
            '${back ? 'Shift+Tab' : 'Tab'} does not take the keyboard out of '
            '${name(next)}',
          );
        }
        return;
      }
      at = next;
    }
    add('it never comes round');
  }

  /// Puts the keyboard back on a stop, if it is still there.
  Future<bool> goTo(FocusNode node) async {
    if (!(node.context?.mounted ?? false)) return false;
    node.requestFocus();
    return await settle() == node;
  }

  final first = await settle();
  await walk(stop(first) ? first : null);
  final start = stops.firstOrNull;
  if (start != null && await goTo(start)) await walk(start, back: true);
  for (final from in [...stops]) {
    if (!left.contains(from) && await goTo(from)) await walk(from);
  }
  if (leap != null) {
    for (final from in [...stops]) {
      if (!await goTo(from)) continue;
      await tester.sendKeyEvent(leap);
      final at = await settle();
      if (stop(at)) await walk(at);
    }
  }

  final targets = pressable(tester, inside);
  // Else there would be nothing to miss, and the walk would always pass.
  if (targets.isEmpty) add('there is nothing to press');
  for (final n in targets) {
    if (focused.contains(n.id)) continue;
    final flags = n.getSemanticsData().flagsCollection;
    final own =
        flags.isButton ||
        flags.isTextField ||
        flags.isFocused != ui.Tristate.none;
    if (!own) {
      var kept = false;
      for (var up = n.parent; up != null && !kept; up = up.parent) {
        kept = focused.contains(up.id) && !up.flagsCollection.isTextField;
      }
      if (kept) continue;
    }
    add('never reached ${describeNode(n)}');
  }
  return [...problems];
}
