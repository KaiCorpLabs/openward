// Where the window says what went wrong, and what the person asked for went
// well. The words for it come from `core/errors.dart`.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../core/recent_errors.dart';
import '../l10n/l10n.dart';
import 'tokens.dart';
import 'widgets.dart' show monoStyle;

/// The core's text, to read or copy.
Future<void> showErrorDetails(BuildContext context, Object e) {
  final l = context.l10n;
  final details = errorDetails(e);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l.errorDetailsTitle),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.errorDetailsHint,
              style: TextStyle(
                fontSize: OwText.small,
                color: context.ow.colors.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(OwSpace.s5),
              decoration: BoxDecoration(
                color: context.ow.colors.sunken,
                borderRadius: BorderRadius.circular(context.ow.shape.radius),
              ),
              child: SelectableText(details, style: monoStyle(context)),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: details)),
          child: Text(l.copy),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(l.close),
        ),
      ],
    ),
  );
}

/// «Detalles»: the core's words for `error`, to read or copy.
class DetailsButton extends StatelessWidget {
  const DetailsButton(this.error, {super.key});

  final Object error;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => showErrorDetails(context, error),
    child: Text(context.l10n.details),
  );
}

/// A notice that something failed: `text` in words, «Detalles» with the
/// core's. It stays until it is closed. Shown on `messenger`, which outlives
/// a panel that closed; the details open on `navigator`, the app's by
/// default. `same` is what makes two of them the same trouble; the words and
/// the details, unless told.
void showErrorNotice(
  ScaffoldMessengerState messenger,
  String text,
  Object e, {
  NavigatorState? navigator,
  Object? same,
}) => _showUntilClosed(
  messenger,
  same ?? (text, errorDetails(e)),
  text,
  action: SnackBarAction(
    label: messenger.context.l10n.details,
    onPressed: () {
      final dialogs = (navigator ?? appNavigator.currentState)?.overlay;
      if (dialogs != null && dialogs.mounted) {
        unawaited(showErrorDetails(dialogs.context, e));
      }
    },
  ),
);

/// The same for what has no more to tell than `text`, or whose way out is
/// `action` rather than «Detalles». `key` is what makes two of them the same
/// trouble; the words, unless told.
void showPlainErrorNotice(
  ScaffoldMessengerState messenger,
  String text, {
  Object? key,
  SnackBarAction? action,
}) => _showUntilClosed(messenger, key ?? text, text, action: action);

/// Says how what the person just did went («Informe copiado»), and goes away
/// by itself. An error still up does not keep it waiting: it was there
/// before, and would be read as the answer.
void showAnswerNotice(
  ScaffoldMessengerState messenger,
  String text, {
  Duration? duration,
}) {
  if (!messenger.mounted) return;
  _takeAwayError(messenger);
  final content = Text(text);
  messenger.showSnackBar(
    duration == null
        ? SnackBar(content: content)
        : SnackBar(content: content, duration: duration),
  );
}

/// The notice of an error that is up or waiting.
class _Standing {
  _Standing(this.messenger, this.same);

  final ScaffoldMessengerState messenger;

  /// What tells it apart.
  final Object same;

  /// In how many places it is on screen; waiting, in none.
  int views = 0;
}

final _standing = <_Standing>[];

/// Knows when its notice is on screen: the messenger does not tell which of
/// its notices is up.
class _OnView extends StatefulWidget {
  const _OnView(this.notice, {required this.child});

  final _Standing notice;
  final Widget child;

  @override
  State<_OnView> createState() => _OnViewState();
}

class _OnViewState extends State<_OnView> {
  late final _Standing _notice = widget.notice;

  @override
  void initState() {
    super.initState();
    _notice.views++;
  }

  @override
  void dispose() {
    _notice.views--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Takes away the notice on screen if it is that of an error, which nothing
/// else would do: what comes now would wait for someone to close it.
void _takeAwayError(ScaffoldMessengerState messenger) {
  for (final up in _standing) {
    if (up.messenger != messenger || up.views == 0) continue;
    _standing.remove(up);
    return messenger.removeCurrentSnackBar();
  }
}

/// As these stay, what fails again and again would pile them up: while one
/// has not been closed, no other like it is queued, and a different one
/// takes its place.
void _showUntilClosed(
  ScaffoldMessengerState messenger,
  Object same,
  String text, {
  SnackBarAction? action,
}) {
  if (!messenger.mounted) return;
  _standing.removeWhere((up) => !up.messenger.mounted);
  if (_standing.any((up) => up.messenger == messenger && up.same == same)) {
    return;
  }
  _takeAwayError(messenger);
  final notice = _Standing(messenger, same);
  final shown = messenger.showSnackBar(
    SnackBar(
      content: _OnView(notice, child: Text(text)),
      persist: true,
      showCloseIcon: true,
      action: action,
    ),
  );
  _standing.add(notice);
  unawaited(shown.closed.then((_) => _standing.remove(notice)));
}

/// Takes away the notice that is up, at once, and those waiting. Use it in
/// place of `clearSnackBars`, after which the ones that waited never say
/// that they are gone.
void clearNotices(ScaffoldMessengerState messenger) {
  _standing.removeWhere((up) => up.messenger == messenger);
  messenger
    ..clearSnackBars()
    // Without its way out: the next one is then the first.
    ..removeCurrentSnackBar();
}

/// Something that failed once its dialog or page was gone (the vault locked
/// itself, Esc): with nowhere left to say it, the window does.
void showLateError(String text, Object e) {
  final messenger = appMessenger.currentState;
  if (messenger != null) showErrorNotice(messenger, text, e);
}

/// The settings could not be written. False before there is a window to say
/// it in.
bool tellSettingsNotSaved(Object e) {
  final l = appMessenger.currentContext?.l10n;
  if (l == null) return false;
  showLateError(l.settingsNotSaved, e);
  return true;
}

/// The app's own messenger: notices with nowhere else to go (an error
/// nobody caught) show there.
final appMessenger = GlobalKey<ScaffoldMessengerState>();

/// The app's navigator, for the details of a notice: the messenger sits
/// above it.
final appNavigator = GlobalKey<NavigatorState>();

/// Runs a change that may fail (a star, a switch, a delete) and, if it
/// does, says so in words, with «Detalles». False if it failed. `failed`
/// words it; a failed save by default.
Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  String Function(AppLocalizations l, Object e)? failed,
}) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.maybeOf(context, rootNavigator: true);
  try {
    await action();
    return true;
  } catch (e) {
    final m = messenger ?? appMessenger.currentState;
    if (m != null) {
      showErrorNotice(
        m,
        (failed ?? saveErrorText)(l, e),
        e,
        navigator: navigator,
      );
    }
    return false;
  }
}

/// An asynchronous error nobody caught: said, not lost. The framework's
/// own come through `reportFrameworkError`.
bool reportUncaught(Object error, StackTrace stack) {
  debugPrint('uncaught: $error\n$stack');
  if (recentErrors.add(error, stack) case final news?) {
    tellUncaught(error, news);
  }
  return true;
}

/// The notice of an error nobody caught, with «Detalles». `kept` is what
/// [recentErrors] has of it: one notice for each at a time.
void tellUncaught(Object error, RecentError kept) {
  final m = appMessenger.currentState;
  if (m != null && m.mounted) {
    showErrorNotice(m, m.context.l10n.errInternal, error, same: kept);
  }
}
