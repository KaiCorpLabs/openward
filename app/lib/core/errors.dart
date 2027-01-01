// What went wrong, in the interface's language. The core says it in
// English for the logs; the app says it in its own words and keeps the
// core's text in «Detalles». Nothing decides by reading that text.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart'
    show AnyhowException;

import '../l10n/l10n.dart';
import '../sftp/dialogs.dart' show fileErrorText;
import '../sftp/remote_edit.dart' show EditFailure, EditFailureKind;
import '../src/rust/api/keychain.dart' show SshKeyFailure;
import '../src/rust/api/programs.dart' show ProgramImportError, ReadFailure;
import '../src/rust/api/session.dart' show FailureView;
import '../src/rust/api/sftp.dart' show FileError, FileErrorKind;
import '../src/rust/api/tunnels.dart' show TunnelErrorView;
import '../src/rust/api/vault.dart' show VaultError, VaultErrorKind;
import '../ui/tokens.dart';
import '../ui/widgets.dart' show monoStyle;
import 'recent_errors.dart';

/// Why it failed, short, to follow «No se ha podido guardar: …».
String errorReason(AppLocalizations l, Object e) => switch (e) {
  VaultError(:final kind) || ProgramImportError(:final kind) => switch (kind) {
    VaultErrorKind.locked => l.vaultLocked,
    VaultErrorKind.conflict => l.errConflict,
    VaultErrorKind.notFound => l.errNotFound,
    VaultErrorKind.damaged => l.errDamaged,
    VaultErrorKind.credential => l.errCredential,
    VaultErrorKind.inUse => l.errInUse,
    VaultErrorKind.cycle => l.errCycle,
    VaultErrorKind.invalid => l.errInvalid,
    VaultErrorKind.newerFormat => l.errNewerFormat,
    VaultErrorKind.beforeRename => l.errBeforeRename,
    VaultErrorKind.openElsewhere => l.errOpenElsewhere,
    VaultErrorKind.fileChanged => l.errFileChanged,
    VaultErrorKind.exists => l.errExists,
    VaultErrorKind.weakPassword => l.errWeakPassword,
    VaultErrorKind.kitGroups => l.errKitGroups,
    VaultErrorKind.setupExpired => l.errSetupExpired,
    VaultErrorKind.kitMissing => l.errKitMissing,
    VaultErrorKind.sessionsOpen => l.errSessionsOpen,
    VaultErrorKind.busy => l.errBusy,
    VaultErrorKind.systemKey => l.errSystemKey,
    VaultErrorKind.notABackup => l.errNotABackup,
    VaultErrorKind.backupChanged => l.errBackupChanged,
    VaultErrorKind.notEmpty => l.errNotEmpty,
    VaultErrorKind.storage => l.errStorage,
    VaultErrorKind.other => l.errInternal,
  },
  FileError(kind: FileErrorKind.elsewhere) => l.editElsewhere,
  FileError() => fileErrorText(l, e),
  EditFailure(:final kind, :final program) => switch (kind) {
    EditFailureKind.cancelled => l.editCancelled,
    EditFailureKind.noProgram => l.editNoProgram(program),
    EditFailureKind.noApp => l.editNoApp,
  },
  _ => l.errInternal,
};

/// Whether «Detalles» would say more of `e` than [errorReason] does.
bool hasDetails(Object e) => switch (e) {
  FileError(:final kind) => kind == FileErrorKind.other,
  EditFailure(:final detail) => detail.isNotEmpty,
  _ => true,
};

/// The core's own words, in English, for «Detalles».
String errorDetails(Object e) => switch (e) {
  VaultError(:final message) => message,
  ProgramImportError(:final message) => message,
  FileError(:final message) => message,
  FailureView(:final message) => message,
  TunnelErrorView(:final failure?) => failure.message,
  TunnelErrorView(:final message) => message,
  SshKeyFailure(:final message) => message,
  ReadFailure(:final message) => message,
  AnyhowException(:final message) => message,
  FlutterErrorDetails(:final exception, :final context, :final stack) => [
    errorDetails(exception),
    if (context != null) context.toDescription(),
    ...'${stack ?? ''}'.trim().split('\n').take(8),
  ].join('\n'),
  _ => '$e',
};

/// The vault said it changed meanwhile.
bool isConflict(Object e) =>
    e is VaultError && e.kind == VaultErrorKind.conflict;

/// The vault said it of `kind`.
bool isVaultError(Object e, VaultErrorKind kind) =>
    e is VaultError && e.kind == kind;

/// A save that failed, in words: a conflict says what to do.
String saveErrorText(AppLocalizations l, Object e) =>
    isConflict(e) ? l.changedMeanwhile : l.saveFailed(errorReason(l, e));

/// An import that did not come in, in words: at which item it stopped, if
/// it was one.
String importErrorText(AppLocalizations l, Object e) => switch (e) {
  ProgramImportError(:final item?) => l.importFailedItem(
    item,
    errorReason(l, e),
  ),
  _ => l.importFailed(errorReason(l, e)),
};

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

/// The same for what has no more to tell than `text`.
void showPlainErrorNotice(ScaffoldMessengerState messenger, String text) =>
    _showUntilClosed(messenger, text, text);

/// The notices of errors that are up or waiting, by what tells them apart.
final _standing =
    <
      Object,
      (
        ScaffoldMessengerState,
        ScaffoldFeatureController<SnackBar, SnackBarClosedReason>,
      )
    >{};

/// As these stay, what fails again and again would pile them up: while one
/// has not been closed, no other like it is queued.
void _showUntilClosed(
  ScaffoldMessengerState messenger,
  Object same,
  String text, {
  SnackBarAction? action,
}) {
  final up = _standing[same]?.$1;
  if (up == messenger && messenger.mounted) return;
  final notice = messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      persist: true,
      showCloseIcon: true,
      action: action,
    ),
  );
  _standing[same] = (messenger, notice);
  unawaited(
    notice.closed.then((_) {
      if (_standing[same]?.$2 == notice) _standing.remove(same);
    }),
  );
}

/// Takes away the notice that is up, at once, and those waiting. Use it in
/// place of `clearSnackBars`, after which the ones that waited never say
/// that they are gone.
void clearNotices(ScaffoldMessengerState messenger) {
  _standing.removeWhere((_, up) => up.$1 == messenger);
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
