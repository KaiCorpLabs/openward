// The browser's questions: what to do with files that exist, permissions,
// a name, and whether to delete.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/sftp.dart';
import '../terminal/visible_text.dart' show visibleName;
import '../ui/announcer.dart';
import '../ui/confirm.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'files.dart';
import 'format.dart';
import 'remote_edit.dart' show RemoteEdit;
import 'unsaved_edits.dart' show editStatus;

/// Asks what to do with each source whose name `dest` already has. `where`
/// names the other side (a host, or this computer). A source left out of
/// the answer is not copied; null cancels them all.
Future<Map<String, ConflictChoice>?> askConflicts(
  BuildContext context, {
  required List<ConflictView> conflicts,
  required int total,
  required String where,
  required String dest,
}) {
  return showDialog<Map<String, ConflictChoice>>(
    context: context,
    builder: (_) => _ConflictDialog(
      conflicts: conflicts,
      total: total,
      where: where,
      dest: dest,
    ),
  );
}

/// A folder where there is a file, or a file where there is a folder. The
/// core does not put one in the other's place: it is left out, or goes next
/// to it.
bool _mixed(ConflictView c) =>
    c.ours.isDir != c.theirs.isDir && !(c.ours.isDir && _blind(c.theirs));

/// A link in this computer: where it leads is not said, and if that is a
/// folder, another one can go into it.
bool _blind(FileEntry e) => e.kind == FileKind.link && !e.linkDir;

/// What can be done with a row. Only a folder has files newer and older.
List<ConflictChoice> _choicesOf(ConflictView c) => [
  if (!_mixed(c)) ConflictChoice.replace,
  ConflictChoice.skip,
  if (!_mixed(c) && c.ours.isDir) ConflictChoice.newer,
  ConflictChoice.keepBoth,
];

/// What a row suggests: replace what is older, leave the rest; two folders
/// merge, replacing only older files.
ConflictChoice suggestedChoice(ConflictView c) {
  if (c.ours.isDir && c.theirs.isDir) return ConflictChoice.newer;
  if (c.ours.isDir || c.theirs.isDir) return ConflictChoice.skip;
  final ours = c.ours.modified, theirs = c.theirs.modified;
  if (ours != null && theirs != null && ours > theirs) {
    return ConflictChoice.replace;
  }
  return ConflictChoice.skip;
}

/// What the question's button will do with these choices: how many it
/// copies, and how many it leaves, which may be all.
String conflictAction(AppLocalizations l, Iterable<ConflictChoice> choices) {
  final skip = choices.where((c) => c == ConflictChoice.skip).length;
  final go = choices.length - skip;
  if (go == 0) return l.conflictSkip(skip);
  final replaced = choices.where((c) => c == ConflictChoice.replace).length;
  final action = replaced == go ? l.conflictReplace(go) : l.conflictCopy(go);
  return skip == 0 ? action : l.conflictAndSkip(action, skip);
}

class _ConflictDialog extends StatefulWidget {
  const _ConflictDialog({
    required this.conflicts,
    required this.total,
    required this.where,
    required this.dest,
  });

  final List<ConflictView> conflicts;
  final int total;
  final String where;
  final String dest;

  @override
  State<_ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends State<_ConflictDialog> {
  late final Map<String, ConflictChoice> _choices = {
    for (final c in widget.conflicts) c.source: suggestedChoice(c),
  };

  /// The same for all; a row that does not have it goes by its dates, or is
  /// left out.
  void _all(ConflictChoice choice) => setState(() {
    for (final c in widget.conflicts) {
      _choices[c.source] = _choicesOf(c).contains(choice)
          ? choice
          : suggestedChoice(c);
    }
  });

  /// What there is for all: with none to replace, only what is left.
  Iterable<ConflictChoice> get _forAll => widget.conflicts.every(_mixed)
      ? _choicesOf(widget.conflicts.first)
      : ConflictChoice.values;

  String _label(AppLocalizations l, ConflictChoice c) => switch (c) {
    ConflictChoice.replace => l.choiceReplace,
    ConflictChoice.skip => l.choiceSkip,
    ConflictChoice.newer => l.choiceNewer,
    ConflictChoice.keepBoth => l.choiceKeepBoth,
  };

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final rest = widget.total - widget.conflicts.length;
    final small = TextStyle(fontSize: OwText.small, color: c.textMuted);
    String side(FileEntry e) => e.isDir
        ? l.conflictFolder
        : '${_blind(e) ? l.conflictLink : formatSize(l, e.size)}'
              ' · ${formatDate(l, e.modified)}';
    (String, Color) verdict(ConflictView v) {
      if (_mixed(v)) return (l.conflictMixed, c.textMuted);
      if (v.ours.isDir) {
        return (v.theirs.isDir ? l.conflictMerge : '', c.textMuted);
      }
      final ours = v.ours.modified, theirs = v.theirs.modified;
      if (ours == null || theirs == null) return ('', c.textMuted);
      if (ours > theirs) return (l.conflictYoursNewer, c.accentText);
      if (ours < theirs) return (l.conflictTheirsNewer(widget.where), c.warn);
      return v.ours.size == v.theirs.size
          ? (l.conflictSame, c.textMuted)
          : ('', c.textMuted);
    }

    Widget header(String text) => Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: OwText.small,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
        color: c.textSubtle,
      ),
    );
    return AlertDialog(
      title: Text(
        widget.total == 1
            ? l.conflictTitleOne(widget.where)
            : l.conflictTitle(
                widget.conflicts.length,
                widget.total,
                widget.where,
              ),
      ),
      content: SizedBox(
        width: 640,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: l.conflictIn),
                  TextSpan(
                    text: visibleName(widget.dest),
                    style: monoStyle(context, color: c.text),
                  ),
                  TextSpan(
                    text: rest > 0 ? l.conflictRest(rest) : l.conflictChoose,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(ow.shape.radius),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(1.1),
                  1: FlexColumnWidth(),
                  2: FlexColumnWidth(),
                  3: FixedColumnWidth(170),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: c.sunken),
                    children: [
                      for (final h in [
                        l.conflictFile,
                        l.conflictYours,
                        l.conflictTheirs(widget.where),
                        l.conflictWhat,
                      ])
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            OwSpace.s6,
                            OwSpace.s4,
                            OwSpace.s4,
                            OwSpace.s4,
                          ),
                          child: header(h),
                        ),
                    ],
                  ),
                  for (final v in widget.conflicts)
                    TableRow(
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: c.border)),
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            OwSpace.s6,
                            OwSpace.s4,
                            OwSpace.s4,
                            OwSpace.s4,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                v.ours.isDir
                                    ? Icons.folder_outlined
                                    : Icons.insert_drive_file_outlined,
                                size: 16,
                                color: c.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  v.ours.shownName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          side(v.ours),
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: c.text,
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              side(v.theirs),
                              style: TextStyle(
                                fontSize: OwText.small,
                                color: c.text,
                              ),
                            ),
                            if (verdict(v).$1.isNotEmpty)
                              Text(
                                verdict(v).$1,
                                style: TextStyle(
                                  fontSize: OwText.small,
                                  color: verdict(v).$2,
                                ),
                              ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.all(OwSpace.s3),
                          child: DropdownButtonFormField<ConflictChoice>(
                            key: ValueKey('conflict.${v.ours.name}'),
                            initialValue: _choices[v.source],
                            isDense: OwSize.dense,
                            isExpanded: true,
                            decoration: InputDecoration(
                              isDense: OwSize.dense,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: OwSpace.s5,
                                vertical: OwSpace.s4,
                              ),
                            ),
                            items: [
                              for (final choice in _choicesOf(v))
                                DropdownMenuItem(
                                  value: choice,
                                  child: Text(
                                    _label(l, choice),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: OwText.body,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (choice) =>
                                setState(() => _choices[v.source] = choice!),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(l.forAll, style: small),
                for (final choice in _forAll)
                  OutlinedButton(
                    onPressed: () => _all(choice),
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(0, OwSize.control(30)),
                      padding: const EdgeInsets.symmetric(
                        horizontal: OwSpace.s5,
                      ),
                    ),
                    child: Text(_label(l, choice)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Callout(
              tone: Tone.info,
              child: Text(
                l.partNote,
                style: const TextStyle(fontSize: OwText.small, height: 1.45),
              ),
            ),
          ],
        ),
      ),
      actions: [
        // With all of them skipped the other one does this already.
        if (_choices.values.any((c) => c != ConflictChoice.skip))
          OutlinedButton(
            // Only these are left out; the rest are copied.
            onPressed: () => Navigator.pop(context, <String, ConflictChoice>{}),
            child: Text(l.cancelThese(widget.conflicts.length)),
          ),
        FilledButton(
          key: const ValueKey('conflict.go'),
          onPressed: () => Navigator.pop(context, _choices),
          child: Text(conflictAction(l, _choices.values)),
        ),
      ],
    );
  }
}

/// The permission bits of `entry`, to change; for a folder, also of what
/// it holds. Returns how many entries changed, or null if nothing did.
Future<int?> showPermissions(
  BuildContext context, {
  required FileEntry entry,
  required String path,
  required FileSystem fs,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _PermissionsDialog(entry: entry, path: path, fs: fs),
  );
}

class _PermissionsDialog extends StatefulWidget {
  const _PermissionsDialog({
    required this.entry,
    required this.path,
    required this.fs,
  });

  final FileEntry entry;
  final String path;
  final FileSystem fs;

  @override
  State<_PermissionsDialog> createState() => _PermissionsDialogState();
}

class _PermissionsDialogState extends State<_PermissionsDialog> {
  int _mode = 0;
  final _octal = TextEditingController();
  FileEntry? _effective;
  bool _loading = true;
  bool _unavailable = false;
  bool _numericValid = true;
  bool _preserveSpecial = true;
  bool _recursive = false;

  /// The change being made, until it ends.
  FileTask? _task;
  bool get _busy => _task != null;
  String? _error;

  /// Behind [_error], for «Detalles» when the core's words say more.
  FileError? _cause;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final effective = await widget.fs.stat(widget.path);
      if (!mounted) return;
      if (effective == null) {
        // The core's own error type (generated), as `stat` throws it.
        // ignore: only_throw_errors
        throw FileError(
          kind: FileErrorKind.notFound,
          path: widget.path,
          message: '',
        );
      }
      setState(() {
        _effective = effective;
        _loading = false;
        _unavailable = effective.mode == null;
        if (effective.mode case final mode?) {
          _mode = mode & 0xfff;
          _octal.text = octal(_mode);
        }
      });
    } on FileError catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _cause = e;
        _error = fileErrorText(context.l10n, e);
      });
    }
  }

  void _set(int mode, {bool? preserveSpecial, bool rewrite = true}) =>
      setState(() {
        _mode = mode & 0xfff;
        _numericValid = true;
        _preserveSpecial = preserveSpecial ?? _preserveSpecial;
        if (!rewrite) return;
        final text = _preserveSpecial
            ? octal(_mode)
            : _mode.toRadixString(8).padLeft(4, '0');
        if (_octal.text != text) {
          _octal.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
        }
      });

  Future<void> _apply() async {
    if (_loading || _effective?.mode == null || !_numericValid || _busy) return;
    final task = FileTask(FileTaskKind.permissions, 1);
    setState(() {
      _task = task;
      _error = null;
      _cause = null;
    });
    try {
      final n = await widget.fs.chmod(
        widget.path,
        _mode,
        recursive: _recursive,
        preserveSpecial: _preserveSpecial,
        task: task,
      );
      if (mounted) Navigator.pop(context, n);
    } on FileError catch (e) {
      if (!mounted) return;
      // Whoever stopped it is told how many it had changed.
      if (e.kind == FileErrorKind.cancelled) {
        return Navigator.pop(context, task.done);
      }
      setState(() {
        _task = null;
        _error = fileErrorText(context.l10n, e);
        _cause = e;
      });
    } finally {
      task.end();
    }
  }

  /// Out of here: what is being changed stops first, if it can.
  void _cancel() {
    final task = _task;
    if (task == null || !task.canCancel) return Navigator.pop(context);
    task.cancel();
  }

  @override
  void dispose() {
    _task?.cancel();
    _octal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final e = _effective ?? widget.entry;
    final dir = e.isDir;
    final before = (e.mode ?? 0) & 0xfff;
    Widget bit(int mask) => Checkbox(
      value: _mode & mask != 0,
      onChanged: _busy
          ? null
          : (v) => _set(v == true ? _mode | mask : _mode & ~mask),
    );
    TableRow row(String who, String? name, int shift) => TableRow(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            OwSpace.s7,
            OwSpace.s3,
            OwSpace.s4,
            OwSpace.s3,
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: who,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                if (name != null) ...[
                  const TextSpan(text: '  '),
                  // The server says whose it is, too.
                  TextSpan(
                    text: visibleName(name),
                    style: monoStyle(context, size: 12),
                  ),
                ],
              ],
            ),
          ),
        ),
        Center(child: bit(4 << shift)),
        Center(child: bit(2 << shift)),
        Center(child: bit(1 << shift)),
      ],
    );
    final head = TextStyle(
      fontSize: OwText.small,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.5,
      color: c.textSubtle,
    );
    final dialog = AlertDialog(
      icon: Icon(
        dir ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
        color: c.textMuted,
      ),
      scrollable: true,
      title: Text(l.permissionsOf(e.shownName)),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_loading) const Center(child: CircularProgressIndicator()),
            if (_unavailable) Text(l.permUnavailable),
            if (!_loading && _effective?.mode != null) ...[
              if (widget.entry.kind == FileKind.link) ...[
                Text(l.permLinkTarget),
                const SizedBox(height: 12),
              ],
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: c.border),
                  borderRadius: BorderRadius.circular(ow.shape.radius),
                ),
                child: Table(
                  columnWidths: const {
                    0: FlexColumnWidth(),
                    1: FixedColumnWidth(76),
                    2: FixedColumnWidth(76),
                    3: FixedColumnWidth(76),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    TableRow(
                      decoration: BoxDecoration(color: c.sunken),
                      children: [
                        const SizedBox(),
                        for (final h in [
                          l.permRead,
                          l.permWrite,
                          dir ? l.permEnter : l.permExecute,
                        ])
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: OwSpace.s4,
                            ),
                            child: Text(
                              h.toUpperCase(),
                              textAlign: TextAlign.center,
                              style: head,
                            ),
                          ),
                      ],
                    ),
                    row(l.permOwner, e.owner, 6),
                    row(l.permGroup, e.group, 3),
                    row(l.permOthers, null, 0),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(l.permOctal, style: TextStyle(color: c.textMuted)),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 72,
                    child: TextField(
                      key: const ValueKey('perm.octal'),
                      controller: _octal,
                      enabled: !_busy,
                      style: monoStyle(context, size: 14, color: c.text),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp('[0-7]')),
                        LengthLimitingTextInputFormatter(4),
                      ],
                      decoration: InputDecoration(isDense: OwSize.dense),
                      onChanged: (v) {
                        if (v.length == 3 || v.length == 4) {
                          final keep = v.length == 3;
                          _set(
                            int.parse(v, radix: 8) | (keep ? _mode & 0xe00 : 0),
                            preserveSpecial: keep,
                            rewrite: false,
                          );
                        } else {
                          setState(() => _numericValid = false);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(formatMode(_mode), style: monoStyle(context, size: 12)),
                  const Spacer(),
                  if (e.mode != null)
                    Text(
                      l.permBefore(octal(before)),
                      style: TextStyle(
                        fontSize: OwText.small,
                        color: c.textSubtle,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                l.permSpecialNote,
                style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
              ),
              if (dir) ...[
                const SizedBox(height: 14),
                CheckboxListTile(
                  value: _recursive,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _recursive = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(l.permRecursive),
                  subtitle: Text(l.permRecursiveNote),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                l.permOwnerNote,
                style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
              ),
            ],
            if (_task case final task? when _recursive) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 6),
              ListenableBuilder(
                listenable: task,
                builder: (context, _) => Text(
                  task.found == 0 ? '' : l.permProgress(task.done, task.found),
                  key: const ValueKey('perm.progress'),
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: c.danger)),
              if (_cause case final e? when e.kind == FileErrorKind.other)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DetailsButton(e),
                ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(onPressed: _cancel, child: Text(l.cancel)),
        FilledButton(
          onPressed:
              _busy || _loading || _effective?.mode == null || !_numericValid
              ? null
              : _apply,
          child: Text(l.apply),
        ),
      ],
    );
    // Esc and a press outside are its Cancel.
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _cancel();
      },
      child: dialog,
    );
  }
}

/// A name for a new folder, or a new name for `initial`. Null if cancelled.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(title: title, action: action, initial: initial),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.action,
    required this.initial,
  });

  final String title;
  final String action;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      // Without the extension, as in the Finder.
      extentOffset: widget.initial.lastIndexOf('.') > 0
          ? widget.initial.lastIndexOf('.')
          : widget.initial.length,
    );

  String? get _problem {
    final name = _text.text.trim();
    if (name.isEmpty || name == '.' || name == '..') return '';
    if (name.contains('/')) return context.l10n.nameNoSlash;
    return null;
  }

  void _done() {
    if (_problem != null) return;
    Navigator.pop(context, _text.text.trim());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final problem = _problem;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 400,
        child: TextField(
          key: const ValueKey('name.field'),
          controller: _text,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _done(),
          decoration: InputDecoration(
            labelText: l.name,
            errorText: problem == null || problem.isEmpty ? null : problem,
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: problem == null ? _done : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}

/// Asks before deleting; `host` is null on this computer.
Future<bool> confirmDelete(
  BuildContext context, {
  required List<FileEntry> entries,
  String? host,
}) async {
  final l = context.l10n;
  return confirmDestructive(
    context,
    icon: Icons.delete_outline,
    title: entries.length == 1
        ? l.deleteOne(entries.first.shownName)
        : l.deleteMany(entries.length),
    body: host == null ? l.deleteLocalBody : l.deleteRemoteBody(host),
    action: l.delete,
  );
}

/// The server's copy of a file opened here changed since: upload over it?
/// Asked wherever the app is, as no view has to be there; false if there is
/// nowhere to ask, or if it goes unanswered (the vault locked meanwhile).
Future<bool> askChangedThere(RemoteEdit e) async {
  final context = appNavigator.currentContext;
  if (context == null || !context.mounted) return false;
  final l = context.l10n;
  // Cancel keeps the server's: nothing is lost by pressing Enter.
  return confirmAction(
    context,
    title: l.remoteChangedTitle(visibleName(e.name)),
    body: l.remoteChangedBody,
    action: l.remoteChangedUpload,
    danger: true,
  );
}

/// Says to screen readers that a save did not go up, and why: whoever
/// saved is in another program, or has another tab in front.
void sayUploadFailed(RemoteEdit e) {
  final context = appNavigator.currentContext;
  if (context == null || !context.mounted) return;
  announce(context, editStatus(context.l10n, e));
}

/// A file error in words.
String fileErrorText(AppLocalizations l, FileError e) {
  final path = visibleName(e.path);
  return switch (e.kind) {
    FileErrorKind.locked => l.vaultLocked,
    FileErrorKind.notFound => l.fileNotFound(path),
    FileErrorKind.denied => l.fileDenied(path),
    FileErrorKind.exists => l.fileExists(path),
    FileErrorKind.lost => l.fileLost,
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
