import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// Says `message` to screen readers, leaving the focus where it is.
void announce(BuildContext context, String message) {
  if (message.isEmpty) return;
  unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      Directionality.of(context),
    ),
  );
}
