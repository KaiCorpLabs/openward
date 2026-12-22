// What the app does with the errors nothing caught. Without this, a
// release build leaves a grey hole where a widget failed, and says nothing.

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../ui/tokens.dart';
import 'errors.dart';
import 'recent_errors.dart';
import 'settings.dart' show Language;

/// Every error nothing caught gets said: the asynchronous ones, those of
/// the framework (building, layout, painting, gestures) and, where a widget
/// failed to build, a panel in its place.
void installErrorHandlers() {
  PlatformDispatcher.instance.onError = reportUncaught;
  FlutterError.onError = reportFrameworkError;
  ErrorWidget.builder = BrokenPanel.new;
}

/// An error the framework caught: its own report in the console and a
/// notice. It can come in the middle of a frame, when nothing may ask for
/// another build, so the notice waits for the end of it.
void reportFrameworkError(FlutterErrorDetails details) {
  FlutterError.presentError(details);
  if (details.silent) return;
  if (!recentErrors.add(details.exception, details.stack)) return;
  WidgetsBinding.instance
    ..addPostFrameCallback((_) => tellUncaught(details))
    ..ensureVisualUpdate();
}

/// Where a widget failed to build. It may stand anywhere, down to a cell
/// of a table or in place of the whole app, so it counts on nothing above
/// it: neither theme, nor texts, nor navigator, nor room.
class BrokenPanel extends StatelessWidget {
  const BrokenPanel(this.details, {super.key});

  final FlutterErrorDetails details;

  @override
  Widget build(BuildContext context) {
    // One inside another: this panel is what failed.
    if (context.findAncestorWidgetOfExactType<BrokenPanel>() != null) {
      return ErrorWidget(details.exception);
    }
    final l =
        Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        stringsFor(Language.system);
    final theme = Theme.of(context);
    final text = theme.extension<OwTheme>()?.colors.textMuted;
    final dialogs = Navigator.maybeOf(context, rootNavigator: true);
    TextStyle style(double size) => TextStyle(
      inherit: false,
      fontFamily: theme.textTheme.bodyMedium?.fontFamily,
      fontSize: size,
      color: text ?? theme.colorScheme.onSurface,
    );
    return Directionality(
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      child: ColoredBox(
        color: theme.colorScheme.surface,
        child: Center(
          // Shrunk where it does not fit, rather than one more error.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(OwSpace.s6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: OwSpace.s4),
                      Text(l.brokenPanel, style: style(OwText.body)),
                      if (dialogs != null)
                        TextButton(
                          onPressed: () => unawaited(
                            showErrorDetails(dialogs.context, details),
                          ),
                          child: Text(l.details),
                        ),
                    ],
                  ),
                  // The whole window failed: no dialog to open them in.
                  if (dialogs == null)
                    Text(errorDetails(details), style: style(OwText.small)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
