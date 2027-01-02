import 'package:flutter/material.dart';

import '../src/rust/api/vault.dart' show EnvironmentView;
import 'environment.dart';
import 'tokens.dart';
import 'widgets.dart';

/// A filter: on or off, with how many it lets through.
class FilterPill extends StatelessWidget {
  const FilterPill({
    super.key,
    required this.text,
    required this.count,
    required this.on,
    required this.onTap,
    this.env,
    this.star = false,
    this.system,
    this.semanticLabel,
  });

  final String text;

  /// Null for one that filters nothing by itself: it has more of them.
  final int? count;
  final bool on;
  final VoidCallback onTap;
  final EnvironmentView? env;
  final bool star;

  /// A system's code, for its logo before the name.
  final String? system;

  /// For a screen reader, when the text alone does not say what it does.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final tint = env == null ? null : envColors(c, env!.color);
    final (fg, bg, line) = on
        ? tint != null
              ? (tint.fg, tint.soft, tint.line)
              : (c.onPrimary, c.primary, c.primary)
        : (c.text, Colors.transparent, c.control);
    final style = TextStyle(fontSize: OwText.small, color: fg);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ow.shape.round),
    );
    return Semantics(
      button: true,
      selected: on,
      label: semanticLabel ?? (count == null ? text : '$text, $count'),
      onTap: onTap,
      excludeSemantics: true,
      child: FocusOutline(
        radius: ow.shape.round,
        child: Material(
          color: bg,
          shape: shape.copyWith(side: BorderSide(color: line)),
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: OwSize.control(0)),
              padding: const EdgeInsets.symmetric(
                horizontal: OwSpace.s5,
                vertical: OwSpace.s3,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (tint != null) ...[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: tint.fg,
                        borderRadius: BorderRadius.circular(
                          context.ow.shape.radiusSmall,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (star) ...[
                    Icon(Icons.star_rounded, size: 14, color: on ? fg : c.warn),
                    const SizedBox(width: 4),
                  ],
                  if (system case final code?) ...[
                    SystemGlyph(code: code, color: fg, size: 14),
                    const SizedBox(width: OwSpace.s2),
                  ],
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  if (count case final count?) ...[
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: monoStyle(
                        context,
                        size: 12,
                        color: fg.withValues(alpha: 0.75),
                      ),
                    ),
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
