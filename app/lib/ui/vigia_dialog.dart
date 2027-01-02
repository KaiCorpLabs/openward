import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'tokens.dart';
import 'vigia_controls.dart';

/// The body owns scrolling. Keep the destination and the action in sight
/// even on a short desktop or with a large system text size.
class VigiaDialog extends StatelessWidget {
  const VigiaDialog({
    super.key,
    required this.title,
    required this.icon,
    required this.body,
    required this.actions,
    this.width = 560,
    this.height,
    this.showClose = true,
    this.trailing,
  });

  final String title;
  final Glyph icon;
  final Widget body;
  final List<Widget> actions;
  final double width;

  /// Reserve space for results that can arrive after opening. The native
  /// window still limits this height and the body owns its scrolling.
  final double? height;
  final bool showClose;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final small = MediaQuery.sizeOf(context).height < 600;
    final pad = small ? OwSpace.s6 : OwSpace.s10;
    final size = small ? OwText.lead : OwText.section;
    final scaled = MediaQuery.textScalerOf(context).scale(size);
    // Reserve both lines across steps if a translated title might wrap.
    final reserve = trailing != null && scaled > size * 1.4;
    return Dialog(
      insetPadding: EdgeInsets.all(small ? OwSpace.s6 : OwSpace.s12),
      clipBehavior: Clip.antiAlias,
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        side: BorderSide(color: c.outline),
      ),
      child: SizedBox(
        width: width,
        height: height,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                pad,
                pad,
                pad,
                small ? OwSpace.s4 : OwSpace.s8,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: reserve ? 2 * (1.25 * scaled).ceilToDouble() : 0,
                ),
                child: Row(
                  children: [
                    VigiaIcon(icon, color: c.accentText, size: OwSpace.s10),
                    const SizedBox(width: OwSpace.s6),
                    Expanded(
                      child: Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: OwWeight.strong,
                            fontSize: size,
                            height: reserve ? 1.25 : null,
                          ),
                        ),
                      ),
                    ),
                    if (trailing case final widget?) ...[
                      const SizedBox(width: OwSpace.s5),
                      widget,
                    ],
                    if (showClose) ...[
                      const SizedBox(width: OwSpace.s4),
                      VigiaAction(
                        Glyph.x,
                        context.l10n.close,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(color: c.border),
            Flexible(
              fit: height == null ? FlexFit.loose : FlexFit.tight,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: body,
              ),
            ),
            Divider(color: c.border),
            Padding(
              padding: EdgeInsets.all(pad),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: OwSpace.s4,
                overflowSpacing: OwSpace.s3,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
