import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/visible_text.dart';
import 'tokens.dart';
import 'widgets.dart';

/// A one-line, unambiguous endpoint. Keep the user and host prefix, but
/// spend a little more space on the domain/IPv6 suffix and the port.
/// The complete value remains available on hover and to screen readers.
class VigiaDestination extends StatelessWidget {
  const VigiaDestination(
    this.address, {
    super.key,
    required this.style,
    this.tooltip = true,
  });

  final String address;
  final TextStyle style;
  final bool tooltip;

  TextStyle _resolvedStyle(BuildContext context) =>
      MediaQuery.boldTextOf(context)
      ? style.copyWith(fontWeight: OwWeight.accessibility)
      : style;

  /// Reserve room for artwork only if it leaves the complete endpoint
  /// visible, including any expanded control characters and the port.
  double fullWidth(BuildContext context) =>
      textWidth(context, visibleName(address), _resolvedStyle(context));

  @override
  Widget build(BuildContext context) {
    final full = visibleName(address);
    final resolved = _resolvedStyle(context);
    return LayoutBuilder(
      builder: (context, box) {
        final shown = _fit(context, full, box.maxWidth, resolved);
        final line = Text(
          shown,
          style: style,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          semanticsLabel: shown == full ? null : full,
        );
        if (!tooltip || shown == full) return line;
        return Tooltip(message: full, excludeFromSemantics: true, child: line);
      },
    );
  }

  static String _fit(
    BuildContext context,
    String full,
    double width,
    TextStyle style,
  ) {
    if (!width.isFinite || full.isEmpty) return full;
    bool fits(String value) => textWidth(context, value, style) <= width;
    if (fits(full)) return full;

    // Slice at grapheme boundaries, including combining marks in usernames.
    // Only shape logarithmically many candidates. In particular, never walk
    // a pasted string one glyph at a time measuring each shorter substring.
    final chars = full.characters.toList(growable: false);
    final separator = full.lastIndexOf(':');
    final portLength =
        separator >= 0 &&
            full.length - separator <= 6 &&
            int.tryParse(full.substring(separator + 1)) != null
        ? full.length - separator
        : 0;
    var low = 0;
    var high = chars.length - 1;
    var result = '…';
    while (low < high) {
      final keep = (low + high + 1) ~/ 2;
      final right = math.min(keep, math.max(portLength, (keep * .6).round()));
      final candidate =
          '${chars.take(keep - right).join()}…'
          '${chars.skip(chars.length - right).join()}';
      if (fits(candidate)) {
        low = keep;
        result = candidate;
      } else {
        high = keep - 1;
      }
    }
    return result;
  }
}
