// Before a tab with remote files opened here closes, or the app quits: the
// copies go with it, so changes that never reached the server are asked
// about first.

import 'dart:async';

import 'package:file_selector/file_selector.dart' show getDirectoryPath;
import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../l10n/l10n.dart';
import '../security/lock_routes.dart' show ClosesOnLock;
import '../terminal/visible_text.dart' show visibleName;
import '../ui/confirm.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'remote_edit.dart';

/// The system's folder picker; null if cancelled.
@visibleForTesting
Future<String?> Function() pickFolder = getDirectoryPath;

/// How long a save made a moment ago may take to go up before asking.
const _grace = Duration(seconds: 2);

/// Whether the copies of `tabs` can go: nothing in them is missing from the
/// server, or the user has uploaded it, kept it elsewhere or let it go.
/// Asked over the whole app: what asked to close may be gone by then.
/// `quitting`, the question goes if the vault locks, and the quitting with
/// it; closing a tab waits behind the lock.
Future<bool> settleEdits(
  List<RemoteEdits> tabs, {
  bool quitting = false,
}) async {
  bool settled() => tabs.every((t) => t.unsaved.isEmpty);
  if (settled()) return true;
  // Saved and closed at once: it goes up, and there is nothing to ask.
  await Future.wait([for (final t in tabs) t.flush()])
      .timeout(_grace, onTimeout: () => const []);
  if (settled()) return true;
  final context = appNavigator.currentContext;
  if (context == null || !context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => quitting
            ? ClosesOnLock(child: _UnsavedEdits(tabs))
            : _UnsavedEdits(tabs),
      ) ??
      false;
}

/// An edit's name and how its changes stand, in a line.
String editStatus(AppLocalizations l, RemoteEdit e) {
  final name = visibleName(e.name);
  if (e.busy) return l.remoteEditUploading(name);
  if (e.failure case final why?) {
    return l.remoteEditFailed(name, errorReason(l, why));
  }
  if (e.conflict) return l.remoteEditConflict(name);
  if (e.unsaved) return l.remoteEditNotUploaded(name);
  if (e.uploaded case final t?) {
    String two(int n) => n.toString().padLeft(2, '0');
    return l.remoteEditUploaded(name, '${two(t.hour)}:${two(t.minute)}');
  }
  return l.remoteEditWatching(name);
}

class _UnsavedEdits extends StatefulWidget {
  const _UnsavedEdits(this.tabs);

  final List<RemoteEdits> tabs;

  @override
  State<_UnsavedEdits> createState() => _UnsavedEditsState();
}

class _UnsavedEditsState extends State<_UnsavedEdits> {
  late final Listenable _news = Listenable.merge(widget.tabs);
  bool _uploading = false, _keeping = false;

  /// Why they could not be kept in the folder chosen.
  String? _error;

  List<(RemoteEdits, RemoteEdit)> get _unsaved => [
    for (final t in widget.tabs)
      for (final e in t.unsaved) (t, e),
  ];

  @override
  void initState() {
    super.initState();
    _news.addListener(_onNews);
  }

  @override
  void dispose() {
    _news.removeListener(_onNews);
    super.dispose();
  }

  void _onNews() {
    if (!mounted) return;
    setState(() {});
    _doneIfSettled();
  }

  /// Nothing left to lose: what was asked for goes on. Not while a question
  /// about one of them is in front.
  void _doneIfSettled() {
    if (mounted &&
        _unsaved.isEmpty &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context, true);
    }
  }

  /// Uploads them one by one; what the server changed is asked about.
  Future<void> _upload() async {
    setState(() {
      _uploading = true;
      _error = null;
    });
    for (final (tab, e) in _unsaved) {
      await tab.upload(e);
    }
    if (!mounted) return;
    setState(() => _uploading = false);
    _doneIfSettled();
  }

  Future<void> _keep() async {
    setState(() => _keeping = true);
    String? error;
    var kept = false;
    try {
      final dir = await pickFolder();
      if (dir != null) {
        for (final (_, e) in _unsaved) {
          await keepCopy(e, dir);
        }
        kept = true;
      }
    } on Exception catch (e) {
      if (mounted) error = context.l10n.unsavedEditsKeepFailed('$e');
    }
    if (!mounted) return;
    if (kept) return Navigator.pop(context, true);
    setState(() {
      _keeping = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    final unsaved = _unsaved;
    final busy = _uploading || _keeping;
    return AlertDialog(
      key: const ValueKey('sftp.unsaved'),
      title: OwDialogTitle(
        l.unsavedEditsTitle(unsaved.length),
        icon: Icons.edit_note,
        color: c.danger,
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.unsavedEditsBody, style: const TextStyle(height: 1.45)),
              const SizedBox(height: OwSpace.s5),
              for (final (_, e) in unsaved)
                Padding(
                  padding: const EdgeInsets.only(bottom: OwSpace.s2),
                  child: Text(
                    editStatus(l, e),
                    style: TextStyle(
                      color: e.failure != null ? c.danger : c.textMuted,
                    ),
                  ),
                ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: OwSpace.s3),
                  child: Text(error, style: TextStyle(color: c.danger)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        // Enter and Esc lose nothing.
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l.cancel),
        ),
        OutlinedButton(
          key: const ValueKey('sftp.unsaved.discard'),
          style: OutlinedButton.styleFrom(foregroundColor: c.danger),
          onPressed: () => Navigator.pop(context, true),
          child: Text(l.discardChanges),
        ),
        OutlinedButton.icon(
          key: const ValueKey('sftp.unsaved.keep'),
          onPressed: busy ? null : _keep,
          icon: _keeping
              ? ExcludeSemantics(child: OwSpinner(color: c.onDisabled))
              : null,
          // The text says it, and not the wheel.
          label: Semantics(
            liveRegion: _keeping,
            child: Text(l.unsavedEditsKeep),
          ),
        ),
        OwBusyButton(
          key: const ValueKey('sftp.unsaved.upload'),
          busy: _uploading,
          onPressed: busy ? null : _upload,
          label: l.unsavedEditsUpload,
        ),
      ],
    );
  }
}
