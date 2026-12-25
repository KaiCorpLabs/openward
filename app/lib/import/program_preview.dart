import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../hosts/editors.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/programs.dart';
import '../terminal/visible_text.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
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
  late final Set<String> _picked = {for (final h in _pickable) h.id};
  final Set<String> _saveKeys = {};
  final Set<String> _knownHosts = {};
  final Set<String> _closed = {};
  bool _importing = false;
  String? _error;
  Object? _cause;

  ProgramPreview get _p => widget.preview;

  /// As a tree: each group followed by what is in it (its groups first),
  /// then the hosts outside any group.
  late final List<ProgramItem> _tree = () {
    final groups = {for (final i in _p.items.where((i) => i.isGroup)) i.id};
    String? parentOf(ProgramItem i) =>
        groups.contains(i.parent) ? i.parent : null;
    final out = <ProgramItem>[];
    void add(String? parent) {
      for (final g in _p.items.where(
        (i) => i.isGroup && parentOf(i) == parent,
      )) {
        out.add(g);
        add(g.id);
      }
      out.addAll(_p.items.where((i) => !i.isGroup && parentOf(i) == parent));
    }

    add(null);
    return out;
  }();
  Iterable<ProgramItem> get _hosts => _p.items.where((i) => !i.isGroup);
  Iterable<ProgramItem> get _pickable => _hosts.where(_open);

  /// Something of it can come: it is new, or it was brought before and has
  /// more now.
  bool _open(ProgramItem h) =>
      h.unsupported == null && (!h.existing || h.completes || h.tunnels > 0);

  ProgramItem? _byLabel(String label) =>
      _hosts.where((h) => h.label == label).firstOrNull;

  @override
  void dispose() {
    _group.dispose();
    super.dispose();
  }

  /// The hosts under a group, all the way down.
  Iterable<ProgramItem> _under(String group) sync* {
    for (final i in _p.items) {
      if (i.parent != group) continue;
      if (i.isGroup) {
        yield* _under(i.id);
      } else {
        yield i;
      }
    }
  }

  void _pick(ProgramItem h, bool on) {
    setState(() {
      if (h.existing) {
        // It is here already, and so are its jumps: only what it brings
        // comes or not.
        if (on) {
          _picked.add(h.id);
        } else {
          _picked.remove(h.id);
        }
      } else if (on) {
        // And what it jumps through.
        final queue = [h];
        while (queue.isNotEmpty) {
          final next = queue.removeLast();
          if (next.existing || next.unsupported != null) continue;
          if (!_picked.add(next.id) && !identical(next, h)) continue;
          queue.addAll(next.jumps.map(_byLabel).whereType<ProgramItem>());
        }
      } else {
        // And whatever jumps through it.
        final queue = [h];
        while (queue.isNotEmpty) {
          final gone = queue.removeLast();
          _picked.remove(gone.id);
          queue.addAll(
            _hosts.where(
              (o) =>
                  !o.existing &&
                  _picked.contains(o.id) &&
                  o.jumps.contains(gone.label),
            ),
          );
        }
      }
    });
  }

  bool? _state(Iterable<ProgramItem> hosts) {
    final open = hosts.where(_open);
    if (open.isEmpty) return false;
    final n = open.where((h) => _picked.contains(h.id)).length;
    return n == 0
        ? false
        : n == open.length
        ? true
        : null;
  }

  void _pickAll(Iterable<ProgramItem> hosts, bool on) {
    for (final h in hosts.toList()) {
      if (_open(h)) _pick(h, on);
    }
  }

  int _depth(ProgramItem i) {
    var d = 0;
    var parent = i.parent;
    while (parent != null) {
      d++;
      parent = _p.items
          .where((g) => g.isGroup && g.id == parent)
          .firstOrNull
          ?.parent;
    }
    return d;
  }

  bool _hidden(ProgramItem i) {
    var parent = i.parent;
    while (parent != null) {
      if (_closed.contains(parent)) return true;
      parent = _p.items
          .where((g) => g.isGroup && g.id == parent)
          .firstOrNull
          ?.parent;
    }
    return false;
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
          hosts: _picked.toList(),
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
    final hosts = _hosts.length;
    final groups = _p.items.where((i) => i.isGroup).length;
    final picked = _hosts.where((h) => _picked.contains(h.id));
    final fresh = picked.where((h) => !h.existing).length;
    final tunnels = picked.fold(0, (sum, h) => sum + h.tunnels);
    // Snippets always come, and a key can be saved for what came without
    // it; an identity alone, only with who uses it.
    final canImport =
        _picked.isNotEmpty ||
        _saveKeys.isNotEmpty ||
        _p.newSnippets > 0 ||
        _knownHosts.isNotEmpty;
    return EditorFrame(
      title: l.previewTitle(programName(_p.program)),
      subtitle: l.previewSubtitle(hosts, groups),
      error: _error,
      errorCause: _cause,
      onSave: _import,
      saveLabel: l.importN(fresh),
      saveEnabled: canImport && !_importing,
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
              SizedBox(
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
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Pill(
              l.previewHostsOf(
                fresh,
                _pickable.where((h) => !h.existing).length,
              ),
            ),
            if (_p.identities > 0)
              Pill(l.previewIdentities(_p.identities), tone: PillTone.neutral),
            if (tunnels > 0)
              Pill(l.previewTunnels(tunnels), tone: PillTone.neutral),
            if (_p.newSnippets > 0)
              Pill(l.previewSnippets(_p.newSnippets), tone: PillTone.neutral),
            if (_p.newKnownHosts > 0)
              Pill(
                l.previewKnownHosts(_p.newKnownHosts),
                tone: PillTone.neutral,
              ),
          ],
        ),
        const SizedBox(height: 12),
        _box(context, [
          _row(
            context,
            depth: 0,
            header: true,
            value: _state(_hosts),
            onChanged: _pickable.isEmpty
                ? null
                : (_) => _pickAll(_hosts, _state(_hosts) != true),
            title: l.selectAll,
            trailing: l.previewSubtitle(hosts, groups),
          ),
          for (final i in _tree)
            if (!_hidden(i)) _item(context, i),
        ]),
        if (_p.keys.isNotEmpty) ...[
          const SizedBox(height: 16),
          _box(context, [
            Container(
              color: c.sunken,
              padding: const EdgeInsets.fromLTRB(
                OwSpace.s6,
                OwSpace.s4,
                OwSpace.s6,
                OwSpace.s4,
              ),
              child: SectionLabel(l.previewKeys),
            ),
            for (final k in _p.keys) _key(context, k),
          ]),
        ],
        if (_p.knownHosts.isNotEmpty) ...[
          const SizedBox(height: 16),
          _box(context, [
            Padding(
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
            for (final k in _p.knownHosts)
              CheckboxListTile(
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
              ),
          ]),
        ],
        if (_p.passwords + _p.passphrases > 0) ...[
          const SizedBox(height: 16),
          Callout(
            tone: Tone.info,
            padding: const EdgeInsets.all(OwSpace.s6),
            child: Text(l.previewNoPasswords(_p.passwords + _p.passphrases)),
          ),
        ],
      ],
    );
  }

  Widget _box(BuildContext context, List<Widget> children) {
    final ow = context.ow;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: ow.colors.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _item(BuildContext context, ProgramItem i) {
    final l = context.l10n;
    if (i.isGroup) {
      final under = _under(i.id).toList();
      final closed = _closed.contains(i.id);
      return _row(
        context,
        depth: _depth(i),
        value: _state(under),
        onChanged: under.any(_open)
            ? (_) => _pickAll(under, _state(under) != true)
            : null,
        title: i.label,
        group: true,
        open: !closed,
        onToggle: () =>
            setState(() => closed ? _closed.remove(i.id) : _closed.add(i.id)),
        trailing: '${under.length}',
        badges: [if (i.existing) l.alreadyImported],
      );
    }
    final open = _open(i);
    return _row(
      context,
      depth: _depth(i),
      value: open && _picked.contains(i.id),
      onChanged: open ? (v) => _pick(i, v ?? false) : null,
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
    );
  }

  Widget _row(
    BuildContext context, {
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
  }) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final enabled = onChanged != null;
    return Container(
      decoration: BoxDecoration(
        color: header ? c.sunken : null,
        border: header ? null : Border(top: BorderSide(color: c.border)),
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
          Flexible(
            flex: 0,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: header || group ? FontWeight.w600 : FontWeight.w500,
                color: enabled || header ? c.text : c.textMuted,
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mono
                    ? monoStyle(context, size: 12)
                    : TextStyle(fontSize: OwText.small, color: c.textSubtle),
              ),
            ),
          ] else
            const Spacer(),
          for (final b in badges)
            Padding(
              padding: const EdgeInsets.only(left: OwSpace.s3),
              child: Pill(b, tone: PillTone.neutral),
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
