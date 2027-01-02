import 'package:flutter/material.dart';

import '../ui/tokens.dart';
import '../ui/vigia.dart';

/// A setting: its name and what it does on the left, the control on the
/// right.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.label,
    required this.control,
    this.help,
  });

  final String label;
  final Widget control;
  final String? help;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    if (Vigia.of(context)) {
      final name = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: OwText.lead,
              fontWeight: OwWeight.medium,
            ),
          ),
          if (help != null) ...[
            const SizedBox(height: OwSpace.s2),
            Text(
              help!,
              style: TextStyle(
                fontSize: OwText.body,
                color: c.textMuted,
                height: 1.45,
              ),
            ),
          ],
        ],
      );
      final picker = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        primary: false,
        child: control,
      );
      return MergeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: OwSpace.s8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final stacked =
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(560);
              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    name,
                    const SizedBox(height: OwSpace.s5),
                    picker,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: name),
                  const SizedBox(width: OwSpace.s12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .56),
                    child: picker,
                  ),
                ],
              );
            },
          ),
        ),
      );
    }
    // The switch or menu is named by the label and help next to it.
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: OwSpace.s5),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label),
                    if (help != null)
                      Padding(
                        padding: const EdgeInsets.only(top: OwSpace.s1),
                        child: Text(
                          help!,
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: c.textMuted,
                            height: 1.4,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.62),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: control,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
