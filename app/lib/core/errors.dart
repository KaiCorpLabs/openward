// What went wrong, in the interface's language. The core says it in
// English for the logs; the app says it in its own words and keeps the
// core's text in «Detalles». Nothing decides by reading that text.

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart'
    show AnyhowException;

import '../l10n/l10n.dart';
import '../src/rust/api/keychain.dart' show SshKeyFailure;
import '../src/rust/api/programs.dart' show ProgramImportError, ReadFailure;
import '../src/rust/api/session.dart' show FailureView;
import '../src/rust/api/sftp.dart' show FileError, FileErrorKind;
import '../src/rust/api/tunnels.dart' show TunnelErrorView;
import '../src/rust/api/vault.dart' show VaultError, VaultErrorKind;
import 'visible_text.dart' show visibleName;

enum EditFailureKind {
  /// Its copy was cancelled in the queue, or taken out of it.
  cancelled,

  /// The program asked for did not start.
  noProgram,

  /// No app of this computer opened it.
  noApp,
}

/// Why a remote file did not open here, or did not go up, when no file had
/// the fault ([FileError]).
class EditFailure implements Exception {
  const EditFailure(this.kind, {this.program = '', this.detail = ''});

  final EditFailureKind kind;

  /// The one asked for.
  final String program;

  /// The system's own words, for «Detalles».
  final String detail;

  @override
  String toString() => detail;
}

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

/// A file error in words.
String fileErrorText(AppLocalizations l, FileError e) {
  final path = visibleName(e.path);
  return switch (e.kind) {
    FileErrorKind.locked => l.vaultLocked,
    FileErrorKind.notFound => l.fileNotFound(path),
    FileErrorKind.denied => l.fileDenied(path),
    FileErrorKind.exists => l.fileExists(path),
    FileErrorKind.lost => l.fileLost,
    FileErrorKind.elsewhere => l.connectionElsewhere,
    FileErrorKind.changed => l.fileChanged(path),
    FileErrorKind.broken => l.fileBroken(path),
    FileErrorKind.outside => l.fileOutside(path),
    FileErrorKind.folderLink => l.fileFolderLink(path),
    FileErrorKind.special => l.fileSpecial(path),
    // What is not text comes with this in its place.
    FileErrorKind.badName when e.path.contains('\u{FFFD}') => l.fileNotText(
      path,
    ),
    FileErrorKind.badName => l.fileBadName(path),
    FileErrorKind.full => l.fileFull(path),
    FileErrorKind.readOnly => l.fileReadOnly(path),
    FileErrorKind.quota => l.fileQuota(path),
    FileErrorKind.cancelled => l.cancelled,
    // The core's words are in «Detalles».
    FileErrorKind.other => l.fileOther,
  };
}
