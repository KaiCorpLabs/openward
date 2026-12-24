import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../ui/tokens.dart';
import 'unlock.dart' show owOf;

/// What went wrong in a dialog of the vault: said aloud, in sight however
/// far down it is and, where the words leave something out, with the
/// core's in «Detalles».
class VaultFailure extends StatefulWidget {
  const VaultFailure(this.text, {this.cause, super.key});

  final String text;

  /// What the core said, if `text` does not say all of it.
  final Object? cause;

  @override
  State<VaultFailure> createState() => _VaultFailureState();
}

class _VaultFailureState extends State<VaultFailure> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: OwSpace.s6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            widget.text,
            style: TextStyle(color: owOf(context).colors.danger),
          ),
        ),
        if (widget.cause case final cause?) DetailsButton(cause),
      ],
    ),
  );
}
