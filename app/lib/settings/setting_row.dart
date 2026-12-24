import 'package:flutter/material.dart';

import '../ui/tokens.dart';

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
