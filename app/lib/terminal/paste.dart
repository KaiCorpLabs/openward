// Asking before a paste: text that would run (more than one line), that
// hides characters, or that goes to every pane at once.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../ui/confirm.dart';
import '../ui/tokens.dart';
import 'visible_text.dart';

/// A text longer than this is laid out by blocks, as they are scrolled to:
/// whole, a long configuration would stop the window before asking.
const _whole = 16000;
const _block = 2000;

/// `text` in blocks of whole lines, and those of a longer line in pieces of
/// it that split no character; null for one short enough to lay out whole.
/// Only for showing it: what is pasted is the text.
@visibleForTesting
List<String>? pasteBlocks(String text) {
  if (text.length <= _whole) return null;
  final blocks = <String>[];
  var at = 0;
  while (text.length - at > _block) {
    final next = text.substring(at, at + _block);
    final line = next.lastIndexOf('\n');
    if (line >= 0) {
      blocks.add(next.substring(0, line));
      at += line + 1;
      continue;
    }
    // The last character may go on after it, unless it takes it all.
    var end = CharacterRange.at(next, _block - 1).stringBeforeLength;
    if (end == 0) {
      end = _block - 1;
      // Not between the two halves of a rune.
      if (next.codeUnitAt(end) & 0xFC00 == 0xDC00) end--;
    }
    blocks.add(next.substring(0, end));
    at += end;
  }
  return blocks..add(text.substring(at));
}

int _lines(String text) => '\n'.allMatches(text.trimRight()).length + 1;

/// Asks before pasting `text` into one terminal: true to paste. Enter
/// pastes: it was pasted on purpose. Not when it hides characters, which
/// whoever copied it could not know: then Enter cancels. `hides` says it
/// if it is known already.
Future<bool> confirmPaste(
  BuildContext context,
  String text, {
  bool? hides,
  String? fontFamily,
  String? destination,
}) async {
  final l = context.l10n;
  final ow = context.ow;
  final lines = _lines(text);
  final hidden = hides ?? hasHidden(text);
  final blocks = pasteBlocks(text);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      // On one line it asks only for what does not show.
      title: Text(
        lines > 1 || !hidden ? l.pasteMultiTitle : l.pasteHiddenTitle,
      ),
      content: _Review(
        height: 360,
        above: [
          if (destination != null)
            '${l.historyReviewTo} ${visibleName(destination)}',
          if (lines > 1 || !hidden) l.pasteMultiBody,
        ],
        preview: PastePreview(text, blocks: blocks, fontFamily: fontFamily),
        below: hidden ? _HiddenNote(color: ow.colors.warn) : null,
      ),
      actions: [
        OutlinedButton(
          autofocus: hidden,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          autofocus: !hidden,
          style: hidden ? warnButtonStyle(ow.colors) : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(l.paste),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// With broadcast, a paste always asks first: where it goes, and what.
/// Null to paste nothing, false only `here`, true in every pane of
/// `names`. Enter pastes only here, the safe one of the two; nowhere if it
/// hides characters, as in [confirmPaste].
Future<bool?> confirmBroadcastPaste(
  BuildContext context,
  String text, {
  required String here,
  required List<String> names,
  String? fontFamily,
}) {
  final l = context.l10n;
  final c = context.ow.colors;
  final lines = text.split('\n').where((x) => x.isNotEmpty).length;
  final hides = hasHidden(text);
  final blocks = pasteBlocks(text);
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: OwDialogTitle(
        l.broadcastPasteTitle(names.length),
        icon: Icons.podcasts,
        color: c.warn,
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.broadcastPasteBody(lines, names.join(', ')),
              style: const TextStyle(height: 1.45),
            ),
            const SizedBox(height: 12),
            _Review(
              height: 220,
              preview: PastePreview(
                text,
                blocks: blocks,
                fontFamily: fontFamily,
                fontSize: OwText.small,
              ),
            ),
            if (hides) _HiddenNote(color: c.warn),
            const SizedBox(height: 10),
            Text(
              l.broadcastPasteAlways,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          autofocus: hides,
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        OutlinedButton(
          autofocus: !hides,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.pasteOnlyHere(here)),
        ),
        FilledButton(
          style: warnButtonStyle(c),
          onPressed: () => Navigator.pop(context, true),
          child: Text(l.pasteInPanes(names.length)),
        ),
      ],
    ),
  );
}

/// The text to be pasted, with what is said over and under it, in one
/// scroll of at most `height`.
class _Review extends StatelessWidget {
  const _Review({
    required this.height,
    required this.preview,
    this.above = const [],
    this.below,
  });

  final double height;
  final PastePreview preview;
  final List<String> above;
  final Widget? below;

  /// How wide it would be without breaking a line, as a dialog asks of what
  /// is in it: what is laid out as it is scrolled to cannot say.
  double _width(BuildContext context, List<String> blocks) {
    double of(InlineSpan text) {
      final painter = TextPainter(
        text: TextSpan(
          style: DefaultTextStyle.of(context).style,
          children: [text],
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    // In the terminal's font, the one with most characters.
    var longest = '';
    for (final block in blocks) {
      for (final line in block.split('\n')) {
        if (line.length > longest.length) longest = line;
      }
    }
    return [
      for (final text in above) of(TextSpan(text: text)),
      of(preview._marked(context, longest)) + PastePreview._room.horizontal,
    ].reduce(math.max);
  }

  @override
  Widget build(BuildContext context) {
    final said = [
      for (final text in above) Text(text),
      if (above.isNotEmpty) const SizedBox(height: 12),
    ];
    final blocks = preview.blocks;
    if (blocks == null) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [...said, preview, ?below],
          ),
        ),
      );
    }
    return SizedBox(
      width: _width(context, blocks),
      height: height,
      child: CustomScrollView(
        slivers: [
          SliverList.list(children: said),
          preview,
          SliverToBoxAdapter(child: below),
        ],
      ),
    );
  }
}

/// What is pasted, in the terminal's font and colors, with what would
/// not show marked. With its `blocks` it is a sliver, which lays out those
/// that are scrolled to.
class PastePreview extends StatelessWidget {
  const PastePreview(
    this.text, {
    super.key,
    this.blocks,
    this.fontFamily,
    this.fontSize,
  });

  final String text;

  /// Those of [pasteBlocks], if it is long.
  final List<String>? blocks;
  final String? fontFamily;
  final double? fontSize;

  static const _padding = EdgeInsets.all(OwSpace.s5);

  /// What the text has around it: its padding and the border's pixel.
  static const _room = EdgeInsets.all(OwSpace.s5 + 1);

  TextSpan _marked(BuildContext context, String text) {
    final ow = context.ow;
    return visibleText(
      text,
      style: TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        color: ow.terminal.foreground,
      ),
      mark: TextStyle(color: ow.colors.warn, fontWeight: FontWeight.w700),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final box = BoxDecoration(
      color: ow.terminal.background,
      border: Border.all(color: ow.colors.border),
      borderRadius: BorderRadius.circular(ow.shape.radius),
    );
    final blocks = this.blocks;
    if (blocks == null) {
      return Container(
        width: double.infinity,
        padding: _padding,
        decoration: box,
        child: Text.rich(_marked(context, text)),
      );
    }
    return DecoratedSliver(
      decoration: box,
      sliver: SliverPadding(
        padding: _room,
        sliver: SliverList.builder(
          itemCount: blocks.length,
          // An empty one is an empty line, as high as the others.
          itemBuilder: (context, i) =>
              Text.rich(_marked(context, blocks[i].isEmpty ? ' ' : blocks[i])),
        ),
      ),
    );
  }
}

class _HiddenNote extends StatelessWidget {
  const _HiddenNote({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: OwSpace.s4),
    child: Text(
      context.l10n.pasteHasHidden,
      style: TextStyle(fontSize: OwText.small, color: color),
    ),
  );
}
