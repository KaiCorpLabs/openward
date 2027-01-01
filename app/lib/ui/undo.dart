// The notice of something done that can be taken back.

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../l10n/l10n.dart';
import 'announcer.dart';

/// How long there is to take it back.
const undoTime = Duration(seconds: 10);

/// The same with a screen reader, which reads the notice first and then has
/// to find its button.
const undoTimeAccessible = Duration(minutes: 1);

/// Says what was done (`text`, «Host «web» eliminado») with «Deshacer»,
/// which runs `undo`. It takes the place of the notice that is up and of
/// those waiting, which would keep it from sight until it is too late, and
/// goes away by itself.
///
/// `untilLock`: what it does cannot be undone once the vault locks, and the
/// notice goes with [dropUndoUntilLock].
///
/// The page that did it may be gone by then: take the messenger before the
/// first `await`, and let `undo` use no `context` nor `ref` of the page.
/// When `undo` throws, the reason is shown in another notice, worded by
/// `failed` (a failed save by default); what it has to refresh even then
/// goes in a `finally` of its own.
void showUndoNotice(
  ScaffoldMessengerState messenger,
  String text,
  Future<void> Function() undo, {
  String Function(AppLocalizations l, Object e)? failed,
  bool untilLock = false,
}) {
  if (!messenger.mounted) return;
  final context = messenger.context;
  final l = context.l10n;
  messenger.clearSnackBars();
  // At once, without its way out: the new one is then the first.
  messenger.removeCurrentSnackBar();
  final notice = messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      duration: MediaQuery.accessibleNavigationOf(context)
          ? undoTimeAccessible
          : undoTime,
      // With an action it would stay until pressed, and hold back the
      // notices behind it.
      persist: false,
      action: SnackBarAction(
        label: l.undo,
        onPressed: () async {
          try {
            await undo();
          } catch (e) {
            final why = (failed ?? saveErrorText)(l, e);
            if (!messenger.mounted) return showLateError(why, e);
            showErrorNotice(messenger, why, e);
          }
        },
      ),
    ),
  );
  _untilLock = untilLock ? (messenger, notice) : null;
  unawaited(
    notice.closed.then((_) {
      if (_untilLock?.$2 == notice) _untilLock = null;
    }),
  );
  // A notice is a live region, which Flutter's Linux window does not tell
  // the screen reader about.
  if (defaultTargetPlatform == TargetPlatform.linux) announce(context, text);
}

/// The notice that is up, if its undo ends when the vault locks.
(
  ScaffoldMessengerState,
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>,
)?
_untilLock;

/// The vault locked: takes away the notice whose «Deshacer» can no longer
/// work, and no other.
void dropUndoUntilLock() {
  final messenger = _untilLock?.$1;
  _untilLock = null;
  // It is the one on screen: it was shown with none before it.
  if (messenger != null && messenger.mounted) messenger.removeCurrentSnackBar();
}
