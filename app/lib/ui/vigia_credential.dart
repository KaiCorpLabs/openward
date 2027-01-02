import 'package:flutter/material.dart';

import 'tokens.dart';
import 'vigia_controls.dart';

/// A key, identity, or trusted host. The identity and its actions always
/// share a line when possible. Details break onto new lines before hiding
/// a fingerprint, the protection state, or which hosts trust the key.
class VigiaCredential extends StatelessWidget {
  const VigiaCredential({
    super.key,
    required this.icon,
    required this.title,
    required this.actions,
    required this.facts,
    this.notices = const [],
    this.highlight = false,
    this.onTap,
  });

  final Glyph icon;
  final Widget title;
  final Widget actions;
  final List<(String, Widget, int)> facts;
  final List<Widget> notices;
  final bool highlight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final scaler = MediaQuery.textScalerOf(context);
    final name = Row(
      children: [
        Container(
          width: OwSpace.s18,
          height: OwSpace.s18,
          decoration: BoxDecoration(
            color: c.accentSoft,
            borderRadius: BorderRadius.circular(ow.shape.control),
          ),
          alignment: Alignment.center,
          child: VigiaIcon(icon, color: c.accentText),
        ),
        const SizedBox(width: OwSpace.s6),
        Expanded(
          child: DefaultTextStyle.merge(
            style: const TextStyle(
              fontSize: OwText.label,
              fontWeight: OwWeight.strong,
            ),
            child: title,
          ),
        ),
      ],
    );
    Widget field(String heading, Widget value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          heading.toUpperCase(),
          style: TextStyle(
            fontSize: OwText.small,
            letterSpacing: .6,
            color: c.textSubtle,
            fontWeight: OwWeight.medium,
          ),
        ),
        const SizedBox(height: OwSpace.s2),
        value,
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: OwSpace.s5),
      child: VigiaTile(
        color: c.raised,
        border: highlight ? c.accent : c.border,
        radius: ow.shape.radiusLarge,
        onTap: onTap,
        padding: const EdgeInsets.all(OwSpace.s8),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= scaler.scale(840);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (box.maxWidth >= scaler.scale(364))
                  Row(
                    children: [
                      Expanded(child: name),
                      const SizedBox(width: OwSpace.s6),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: box.maxWidth * .42,
                        ),
                        child: actions,
                      ),
                    ],
                  )
                else ...[
                  name,
                  const SizedBox(height: OwSpace.s3),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
                const SizedBox(height: OwSpace.s7),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, (heading, value, width))
                          in facts.indexed) ...[
                        if (i > 0) const SizedBox(width: OwSpace.s10),
                        Expanded(flex: width, child: field(heading, value)),
                      ],
                    ],
                  )
                else
                  Wrap(
                    spacing: OwSpace.s10,
                    runSpacing: OwSpace.s6,
                    children: [
                      for (final (heading, value, width) in facts)
                        SizedBox(
                          width: width > 3 || box.maxWidth < scaler.scale(388)
                              ? box.maxWidth
                              : (box.maxWidth - OwSpace.s10) / 2,
                          child: field(heading, value),
                        ),
                    ],
                  ),
                ...notices,
              ],
            );
          },
        ),
      ),
    );
  }
}
