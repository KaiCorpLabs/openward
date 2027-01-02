import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'tokens.dart';
import 'vigia_controls.dart';

/// A palette can shrink with its results. Anchor the field to the top of
/// the reserved space so a filter never moves it out from under the pointer.
class VigiaPaletteFrame extends StatelessWidget {
  const VigiaPaletteFrame({
    super.key,
    required this.field,
    required this.body,
    required this.footer,
    this.destination,
  });

  final Widget field;
  final Widget body;
  final Widget? destination;
  final Widget Function(double room) footer;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Padding(
      padding:
          MediaQuery.viewInsetsOf(context) + const EdgeInsets.all(OwSpace.s8),
      child: LayoutBuilder(
        builder: (context, box) {
          final height = box.maxHeight.clamp(0.0, 540 * scale);
          return Align(
            alignment: const Alignment(0, -.48),
            child: SizedBox(
              width: 680 * scale,
              height: height,
              child: Align(
                alignment: Alignment.topCenter,
                child: Material(
                  color: c.raised,
                  elevation: 8,
                  shadowColor: c.scrim,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: c.outline),
                    borderRadius: BorderRadius.circular(ow.shape.panel),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          OwSpace.s4,
                          OwSpace.s3,
                          OwSpace.s6,
                          OwSpace.s3,
                        ),
                        child: Row(
                          children: [
                            Expanded(child: field),
                            VigiaAction(
                              Glyph.x,
                              context.l10n.close,
                              onPressed: () => Navigator.maybePop(context),
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: c.control),
                      ?destination,
                      Flexible(child: body),
                      if (height / scale > 155) ...[
                        Divider(height: 1, color: c.border),
                        footer(box.maxWidth / scale),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
