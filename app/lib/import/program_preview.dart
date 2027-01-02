import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../core/visible_text.dart';
import '../hosts/editors.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/programs.dart';
import '../ui/notices.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import 'preview_tree.dart';
import 'programs.dart';

/// What importing would bring, as a tree to pick from, with the keys and
/// where everything goes. The choice, or null if the user left.
///
/// `onImport` brings it in with the preview still open: if it fails, the
/// preview says why and keeps what was picked, to try again.
Future<ProgramChoice?> showProgramPreview(
  BuildContext context,
  ProgramPreview preview, {
  Future<void> Function(ProgramChoice)? onImport,
}) async {
  ProgramChoice? choice;
  await showSidePanel(
    context,
    (_) => _Preview(
      preview: preview,
      onImport: (c) async {
        await onImport?.call(c);
        choice = c;
      },
    ),
    width: 680,
  );
  return choice;
}

/// The warnings on show before asking for all of them.
const _firstChanges = 5;

class _Preview extends StatefulWidget {
  const _Preview({required this.preview, required this.onImport});

  final ProgramPreview preview;
  final Future<void> Function(ProgramChoice) onImport;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late final TextEditingController _group = TextEditingController(
    text: programName(widget.preview.program),
  );
  late final PreviewTree _tree = PreviewTree(_p.items, _p.warnings);

  /// Some of it is here from before.
  late final bool _again = _p.items.any((i) => i.existing);

  /// It has tunnels, by what is picked at first: all that can come. With
  /// none left it still says so, and the rows stay where they are.
  late final bool _brings = _tree.tunnels > 0;

  /// The rows on show, by position in the tree.
  late List<int> _visible = _tree.visible(_closed);
  final Set<String> _saveKeys = {};
  final Set<String> _knownHosts = {};
  final Set<String> _closed = {};

  /// Every warning, and not just the first ones.
  bool _allChanges = false;

  /// The first of those that were not on show, for the keyboard: what
  /// asked for them is gone.
  final _firstMore = FocusNode(debugLabel: 'changes', skipTraversal: true);
  bool _importing = false;
  String? _error;
  Object? _cause;

  ProgramPreview get _p => widget.preview;

  @override
  void dispose() {
    _group.dispose();
    _firstMore.dispose();
    super.dispose();
  }

  void _pick(ProgramItem host, bool on) => setState(() => _tree.pick(host, on));

  /// All that is under a group's row, or all there is: picked, unless it
  /// was already.
  void _pickUnder(int? group) => setState(() {
    final state = group == null ? _tree.state : _tree.stateOf(group);
    _tree.pickUnder(group, state != true);
  });

  void _toggle(String group) => setState(() {
    if (!_closed.remove(group)) _closed.add(group);
    _visible = _tree.visible(_closed);
  });

  void _showChanges() {
    setState(() => _allChanges = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _firstMore.context;
      if (at == null || !at.mounted) return;
      // As Tab would: it is in the list, and goes out of view with it.
      FocusTraversalGroup.of(at).requestFocusCallback(
        _firstMore,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  Future<void> _import() async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    // Still here, and not on its way out: closed while it was coming in.
    bool open() => mounted && (route?.isActive ?? true);
    setState(() {
      _importing = true;
      _error = null;
      _cause = null;
    });
    try {
      await widget.onImport(
        ProgramChoice(
          hosts: _tree.picked.toList(),
          groupName: _group.text.trim().isEmpty
              ? programName(_p.program)
              : _group.text.trim(),
          saveKeys: _saveKeys.toList(),
          knownHosts: _knownHosts.toList(),
        ),
      );
    } catch (e) {
      final text = importErrorText(l, e);
      if (!mounted || !open()) return showErrorNotice(messenger, text, e);
      setState(() {
        _importing = false;
        _error = text;
        _cause = e;
      });
      return;
    }
    if (open()) navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final PreviewTree(:hosts, :groups, :freshPicked, :tunnels) = _tree;
    const gap = SliverToBoxAdapter(child: SizedBox(height: 16));
    // Snippets always come, and a key can be saved for what came without
    // it; an identity alone, only with who uses it.
    final canImport =
        _tree.picked.isNotEmpty ||
        _saveKeys.isNotEmpty ||
        _p.newSnippets > 0 ||
        _knownHosts.isNotEmpty;
    return EditorFrame(
      title: l.previewTitle(programName(_p.program)),
      icon: Glyph.fileUp,
      subtitle: l.previewSubtitle(hosts, groups),
      error: _error,
      errorCause: _cause,
      onSave: _import,
      saveLabel: _importing ? l.importingNow : l.importN(freshPicked),
      saveEnabled: canImport && !_importing,
      working: _importing,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(l.previewIntoGroup, style: TextStyle(color: c.text)),
                  const SizedBox(width: 10),
                  if (_p.group != null)
                    Expanded(
                      child: Text(
                        l.previewIntoExisting(_p.group!),
                        style: TextStyle(color: c.textMuted),
                      ),
                    )
                  else
                    // Less than that on a phone.
                    Flexible(
                      child: SizedBox(
                        width: 200,
                        child: TextField(
                          controller: _group,
                          style: fieldTextStyle(context),
                          decoration: InputDecoration(
                            isDense: OwSize.dense,
                            labelText: l.previewIntoGroup,
                            floatingLabelBehavior: FloatingLabelBehavior.never,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Pill(
                    Vigia.of(context)
                        ? l.vigiaPreviewPick(freshPicked, _tree.fresh)
                        : l.previewHostsOf(freshPicked, _tree.fresh),
                  ),
                  if (_p.identities > 0)
                    Pill(
                      l.previewIdentities(_p.identities),
                      tone: PillTone.neutral,
                    ),
                  if (_brings)
                    Pill(l.previewTunnels(tunnels), tone: PillTone.neutral),
                  if (_p.newSnippets > 0)
                    Pill(
                      l.previewSnippets(_p.newSnippets),
                      tone: PillTone.neutral,
                    ),
                  if (_p.newKnownHosts > 0)
                    Pill(
                      l.previewKnownHosts(_p.newKnownHosts),
                      tone: PillTone.neutral,
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
        ..._changes(context),
        _box(context, _visible.length + 1, (context, n) {
          if (n > 0) return _item(context, _visible[n - 1]);
          return _row(
            context,
            depth: 0,
            header: true,
            value: _tree.state,
            onChanged: _tree.pickable == 0 ? null : (_) => _pickUnder(null),
            title: l.selectAll,
            trailing: l.previewSubtitle(hosts, groups),
          );
        }),
        if (_p.keys.isNotEmpty) ...[
          gap,
          _box(
            context,
            _p.keys.length + 1,
            (context, n) => n > 0
                ? _key(context, _p.keys[n - 1])
                : Container(
                    decoration: _boxTop(context),
                    padding: const EdgeInsets.fromLTRB(
                      OwSpace.s6,
                      OwSpace.s4,
                      OwSpace.s6,
                      OwSpace.s4,
                    ),
                    child: SectionLabel(l.previewKeys),
                  ),
          ),
        ],
        if (_p.knownHosts.isNotEmpty) ...[
          gap,
          _box(
            context,
            _p.knownHosts.length + 1,
            (context, n) => n > 0
                ? _known(context, _p.knownHosts[n - 1])
                : Padding(
                    padding: const EdgeInsets.all(OwSpace.s6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SectionLabel(l.previewTrustTitle),
                        const SizedBox(height: 8),
                        Text(l.previewTrustHelp),
                      ],
                    ),
                  ),
          ),
        ],
        if (_p.passwords + _p.passphrases > 0) ...[
          gap,
          SliverToBoxAdapter(
            child: Callout(
              tone: Tone.info,
              padding: const EdgeInsets.all(OwSpace.s6),
              child: Text(l.previewNoPasswords(_p.passwords + _p.passphrases)),
            ),
          ),
        ],
      ],
    );
  }

  /// A bordered box, with its rows built as they come into view.
  Widget _box(BuildContext context, int rows, IndexedWidgetBuilder row) {
    final ow = context.ow;
    return DecoratedSliver(
      // Over the rows, whose own lines and colors reach the edge.
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(color: ow.colors.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      sliver: SliverList.builder(itemCount: rows, itemBuilder: row),
    );
  }

  /// The first row of a box: nothing clips it to the box's corners.
  BoxDecoration _boxTop(BuildContext context) {
    final ow = context.ow;
    return BoxDecoration(
      color: ow.colors.sunken,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(ow.shape.radiusLarge),
      ),
    );
  }

  /// What does not come as the other program had it: up here, since nobody
  /// reads what is under two thousand hosts. What is not about what is
  /// picked is struck and not taken away, that would move the rows under
  /// the pointer.
  List<Widget> _changes(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final all = _tree.warnings.length;
    if (all == 0) return const [];
    final shown = _allChanges || all <= _firstChanges ? all : _firstChanges;
    return [
      DecoratedSliver(
        key: const ValueKey('import.changes'),
        decoration: BoxDecoration(
          color: c.warnSoft,
          border: Border.all(color: c.warnLine),
          borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        ),
        sliver: SliverPadding(
          padding: const EdgeInsets.all(OwSpace.s6),
          sliver: SliverList.builder(
            itemCount: shown + (shown < all ? 2 : 1),
            itemBuilder: (context, n) {
              if (n == 0) {
                return SectionLabel(
                  l.previewChanges,
                  trailing: '${_tree.warningsNow.length}',
                );
              }
              if (n > shown) {
                return Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const ValueKey('import.changes.all'),
                    onPressed: _showChanges,
                    child: Text(l.previewShowAll(all)),
                  ),
                );
              }
              final line = _change(context, n - 1);
              return Padding(
                padding: const EdgeInsets.only(top: OwSpace.s2),
                child: n == _firstChanges + 1
                    ? FocusOutline(
                        child: Focus(focusNode: _firstMore, child: line),
                      )
                    : line,
              );
            },
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 12)),
    ];
  }

  Widget _change(BuildContext context, int n) {
    final l = context.l10n;
    final c = context.ow.colors;
    final on = _tree.appliesNow(n);
    final style = TextStyle(
      fontSize: OwText.small,
      color: on ? c.text : c.textMuted,
      decoration: on ? null : TextDecoration.lineThrough,
    );
    // It quotes the other program's file.
    final said = visibleText(
      warningText(l, _tree.warnings[n]),
      style: style,
      mark: style.copyWith(color: c.warn),
      lines: false,
    );
    return Text.rich(
      TextSpan(text: '• ', style: style, children: [said]),
      semanticsLabel: on ? null : l.previewChangeOff(said.toPlainText()),
    );
  }

  Widget _known(BuildContext context, ProgramKnownHost k) {
    final c = context.ow.colors;
    return CheckboxListTile(
      key: ValueKey('import.known.${k.id}'),
      value: _knownHosts.contains(k.id),
      controlAffinity: ListTileControlAffinity.leading,
      onChanged: (on) => setState(() {
        if (on == true) {
          _knownHosts.add(k.id);
        } else {
          _knownHosts.remove(k.id);
        }
      }),
      title: Text.rich(
        visibleText(
          k.line,
          style: monoStyle(context, size: 12, color: c.text),
          mark: monoStyle(context, size: 12, color: c.warn),
          lines: false,
        ),
      ),
      subtitle: Text(k.fingerprint),
    );
  }

  /// A row of the tree, by its position in it.
  Widget _item(BuildContext context, int n) {
    final l = context.l10n;
    final row = _tree.rows[n];
    final i = row.item;
    if (i.isGroup) {
      return _row(
        context,
        key: ValueKey('import.group.${i.id}'),
        depth: row.depth,
        value: _tree.stateOf(n),
        onChanged: row.pickable == 0 ? null : (_) => _pickUnder(n),
        title: i.label,
        group: true,
        open: !_closed.contains(i.id),
        onToggle: () => _toggle(i.id),
        trailing: '${row.hosts}',
        badges: [if (i.existing) l.alreadyImported],
        warnings: _tree.warningsOf(n),
      );
    }
    return _row(
      context,
      key: ValueKey('import.host.${i.id}'),
      depth: row.depth,
      value: _tree.stateOf(n),
      onChanged: row.pickable == 0 ? null : (v) => _pick(i, v ?? false),
      title: i.label,
      subtitle: i.unsupported == null
          ? i.address
          : i.unsupported == noAddress
          ? l.previewNoAddress
          : l.previewCannotImport(protocolName(i.unsupported!)),
      mono: i.unsupported == null,
      badges: [
        if (i.existing) l.alreadyImported,
        if (i.completes) l.previewCompletes,
        if (i.incomplete && i.unsupported == null) l.previewIncomplete,
        if (!i.existing && i.jumps.isNotEmpty) l.jumpsVia(i.jumps.join(' → ')),
        if (i.tunnels > 0) l.bringsTunnels(i.tunnels),
        for (final t in i.tags) t,
      ],
      warnings: _tree.warningsOf(n),
    );
  }

  Widget _row(
    BuildContext context, {
    Key? key,
    required int depth,
    required bool? value,
    required ValueChanged<bool?>? onChanged,
    required String title,
    String? subtitle,
    bool mono = false,
    bool header = false,
    bool group = false,
    bool open = true,
    VoidCallback? onToggle,
    String? trailing,
    List<String> badges = const [],
    int warnings = 0,
  }) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final enabled = onChanged != null;
    return Container(
      key: key,
      decoration: header
          ? _boxTop(context)
          : BoxDecoration(
              border: Border(top: BorderSide(color: c.border)),
            ),
      padding: EdgeInsets.only(left: 4.0 + depth * 22, right: OwSpace.s6),
      constraints: BoxConstraints(minHeight: OwSize.control(36)),
      child: Row(
        children: [
          if (group)
            IconButton(
              tooltip: open ? l.collapse : l.expand,
              visualDensity: OwSize.density,
              iconSize: 16,
              icon: Icon(open ? Icons.expand_more : Icons.chevron_right),
              onPressed: onToggle,
            )
          else
            const SizedBox(width: 8),
          Checkbox(
            tristate: header || group,
            value: value,
            onChanged: onChanged,
            semanticLabel: title,
          ),
          if (group)
            Padding(
              padding: const EdgeInsets.only(right: OwSpace.s3),
              child: Icon(Icons.folder_outlined, size: 15, color: c.textSubtle),
            ),
          Expanded(
            // On a phone what is said of it goes under it: cut, a warning
            // would not be seen.
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: OwSpace.s1),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: OwSpace.s3,
                runSpacing: OwSpace.s1,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: header || group
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: enabled || header ? c.text : c.textMuted,
                          ),
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: mono
                                ? monoStyle(context, size: 12)
                                : TextStyle(
                                    fontSize: OwText.small,
                                    color: c.textSubtle,
                                  ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (warnings > 0 || badges.isNotEmpty)
                    Wrap(
                      spacing: OwSpace.s3,
                      runSpacing: OwSpace.s1,
                      children: [
                        if (warnings > 0)
                          Pill(
                            l.previewWarnings(warnings),
                            tone: PillTone.warm,
                          ),
                        for (final b in badges) Pill(b, tone: PillTone.neutral),
                      ],
                    ),
                ],
              ),
            ),
          ),
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(left: OwSpace.s4),
              child: Text(trailing, style: monoStyle(context, size: 12)),
            ),
        ],
      ),
    );
  }

  Widget _key(BuildContext context, ProgramKey k) {
    final l = context.l10n;
    final c = context.ow.colors;
    final kind = [k.algorithm, k.fingerprint].whereType<String>().join(' · ');
    final found = k.found;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s6,
        OwSpace.s5,
        OwSpace.s6,
        OwSpace.s5,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: OwSpace.s1),
            child: Icon(
              found != null ? Icons.check : Icons.warning_amber_rounded,
              size: 15,
              color: found != null ? c.accentText : c.warn,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: k.label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (kind.isNotEmpty)
                        TextSpan(
                          text: '  $kind',
                          style: monoStyle(context, size: 12),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  found != null
                      ? l.previewKeyFound(found)
                      : l.previewKeyMissing(k.usedBy),
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                if (found == null && _again)
                  Text(
                    l.previewKeyReaches,
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                if (found == null)
                  Padding(
                    padding: const EdgeInsets.only(top: OwSpace.s2),
                    child: CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _saveKeys.contains(k.id),
                      onChanged: (v) => setState(
                        () => v == true
                            ? _saveKeys.add(k.id)
                            : _saveKeys.remove(k.id),
                      ),
                      title: Text(
                        l.previewSaveKey(k.saveAs),
                        style: const TextStyle(fontSize: OwText.small),
                      ),
                      subtitle: k.encrypted
                          ? null
                          : Text(
                              l.previewKeyUnencrypted,
                              style: TextStyle(
                                fontSize: OwText.small,
                                color: c.warn,
                              ),
                            ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
