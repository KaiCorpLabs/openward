// What an SFTP tab says of what goes on: the tasks over a list, the files
// being edited here and the connection.

import '../ui/vigia.dart';
import '../tabs/session_navigation.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../core/errors.dart';
import '../core/platform.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/session.dart' show FailureKind;
import '../tabs/connection_motion.dart' show StalledText;
import '../tabs/connection_panels.dart';
import '../tabs/messages.dart';
import '../ui/announce.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../window/shortcuts.dart';
import 'remote_edit.dart';
import 'sftp_controller.dart';
import 'unsaved_edits.dart' show editStatus;

/// Shows `child` once it has been here a moment: what ends soon does not
/// flash.
class Lasting extends StatefulWidget {
  const Lasting({
    super.key,
    required this.child,
    this.meanwhile = const SizedBox.shrink(),
    this.onShown,
  });

  final Widget child;
  final Widget meanwhile;
  final VoidCallback? onShown;

  @override
  State<Lasting> createState() => _LastingState();
}

class _LastingState extends State<Lasting> {
  bool _shown = false;
  late final Timer _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 250), () {
      setState(() => _shown = true);
      widget.onShown?.call();
    });
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? widget.child : widget.meanwhile;
}

/// What a task is called while it goes on, with how far it is.
String _taskText(AppLocalizations l, FileTask task) => switch (task.kind) {
  FileTaskKind.checking => l.checkingCopy(task.count),
  FileTaskKind.deleting when task.found == 0 => l.deletingPlain,
  FileTaskKind.deleting => l.deletingProgress(task.done, task.found),
  FileTaskKind.permissions => l.permProgress(task.done, task.found),
};

/// What is being asked of many files, over the list, and the way to stop it.
/// The bar does not say how much is left: each folder opened adds to it.
class TaskStrip extends StatelessWidget {
  const TaskStrip(this.task, {super.key});

  final FileTask task;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: task,
      builder: (context, _) => task.ended
          ? const SizedBox.shrink()
          : Lasting(
              // Once: read each time it counts, there would be no end to it.
              onShown: () {
                task.told = true;
                announce(context, _taskText(l, task));
              },
              child: _strip(context),
            ),
    );
  }

  Widget _strip(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s6,
            OwSpace.s2,
            OwSpace.s2,
            OwSpace.s2,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _taskText(l, task),
                  key: ValueKey('task.${task.kind.name}'),
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
              ),
              if (task.canCancel)
                TextButton(
                  key: ValueKey('task.${task.kind.name}.cancel'),
                  onPressed: task.cancel,
                  child: Text(l.cancel),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How the connection is doing. A phone on its side leaves its height for
/// the files, unless something is wrong that nothing else tells.
class SftpStatusBar extends ConsumerWidget {
  const SftpStatusBar({super.key, required this.controller});

  final SftpController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final ow = context.ow;
        final c = ow.colors;
        final l = context.l10n;
        final s = controller;
        final stalled = s.stalledSince != null && s.phase == Phase.connected;
        final k = s.phase == Phase.connected && !stalled ? s.connected : null;
        final pq = k?.postQuantum ?? false;
        final failure = s.phase == Phase.closed ? s.closed?.failure : null;
        final cancelled = Vigia.of(context) && connectionCancelled(s);
        final failed = failure != null && !cancelled;
        // One that had connected before has no card to say it.
        if (shortLayout(context) && !stalled && !(failed && s.everConnected)) {
          return const SizedBox.shrink();
        }
        final review = failure?.kind == FailureKind.hostKeyChanged;
        final hint = TextStyle(fontSize: OwText.small, color: c.textSubtle);
        return Container(
          // For a finger, its button's height and the border.
          height: heightForText(context, review ? OwSize.control(29) + 1 : 30),
          padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
          decoration: BoxDecoration(
            color: c.sunken,
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                Icon(
                  k != null
                      ? (pq ? Icons.verified_user_outlined : Icons.lock_outline)
                      : stalled
                      ? Icons.wifi_tethering_error
                      : failed
                      ? Icons.error_outline
                      : cancelled
                      ? Icons.stop_circle_outlined
                      : Icons.hourglass_empty,
                  size: 14,
                  color: k != null && pq
                      ? c.accent
                      : stalled
                      ? c.warn
                      : failed
                      ? c.danger
                      : c.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: stalled
                      ? StalledText(controller: s)
                      : Text(
                          k != null
                              ? [
                                  l.sftpConnected(s.label),
                                  ?viaText(l, s),
                                  k.cipher,
                                ].join(' · ')
                              : cancelled
                              ? l.vigiaCancelled
                              : statusText(l, s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: failed ? c.danger : c.textMuted,
                          ),
                        ),
                ),
                if (review)
                  TextButton(
                    onPressed: () => showHostKeyChanged(context, ref, s),
                    child: Text(l.reviewKey),
                  )
                // Keys a phone does not have. The state goes first.
                else if (!compactLayout(context) &&
                    box.maxWidth >= heightForText(context, 760))
                  Text(keysFor(l.sftpKeysApple, l.sftpKeysOther), style: hint),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The remote files opened here, that go back up as they are saved.
class EditsBar extends StatelessWidget {
  const EditsBar({super.key, required this.edits});

  final RemoteEdits edits;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: edits,
    builder: (context, _) {
      if (edits.edits.isEmpty) return const SizedBox.shrink();
      final l = context.l10n;
      final c = context.ow.colors;
      return Container(
        key: const ValueKey('sftp.edits'),
        padding: const EdgeInsets.symmetric(
          horizontal: OwSpace.s5,
          vertical: OwSpace.s2,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Wrap(
          spacing: OwSpace.s5,
          runSpacing: OwSpace.s1,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.edit_note, size: 16, color: c.accentText),
            for (final e in edits.edits)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      editStatus(l, e),
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: e.failure != null
                            ? c.danger
                            : e.conflict
                            ? c.warn
                            : c.textMuted,
                      ),
                    ),
                  ),
                  if (!e.busy && (e.failure != null || e.conflict))
                    TextButton(
                      style: compactButtonStyle(context, quiet: true),
                      // A failure may hide a conflict: that asks again.
                      onPressed: () => edits.upload(e, over: e.failure == null),
                      child: Text(
                        e.failure != null ? l.retry : l.remoteChangedUpload,
                      ),
                    ),
                  if (e.failure case final why? when !e.busy && hasDetails(why))
                    DetailsButton(why),
                  IconButton(
                    tooltip: l.remoteEditStop,
                    iconSize: 14,
                    visualDensity: OwSize.density,
                    icon: const Icon(Icons.close),
                    onPressed: () => edits.stop(e),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}
