// The «Hosts conocidos» page: the host keys Vaelik trusts and those of
// ~/.ssh/known_hosts, to look up and forget.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/platform.dart' show touchFirst;
import '../core/providers.dart';
import '../core/vault_changes.dart';
import '../identities/identities.dart';
import '../l10n/formats.dart';
import '../l10n/l10n.dart';
import '../src/rust/api/known_hosts.dart';
import '../tabs/tabs.dart' show tabsProvider, PageKind;
import '../ui/confirm.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_credential.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import 'known_hosts.dart';
import '../src/rust/api/vault.dart' show VaultErrorKind;

enum _Show { all, vaelik, file }

class KnownHostsPage extends ConsumerStatefulWidget {
  const KnownHostsPage({super.key});

  @override
  ConsumerState<KnownHostsPage> createState() => _KnownHostsPageState();
}

class _KnownHostsPageState extends ConsumerState<KnownHostsPage> {
  final _query = TextEditingController();
  _Show _show = _Show.all;
  String? _error;

  /// What the core found for the query; null until it answers. It reads
  /// the file and matches hashed names, so off the UI thread, and a moment
  /// after the typing stops.
  List<KnownHostRow>? _rows;
  Timer? _search;

  /// Answers to older queries are dropped.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final asked = ++_asked;
    final rows = await ref
        .read(vaelikProvider)
        .knownHostRows(query: _query.text.trim());
    if (mounted && asked == _asked) setState(() => _rows = rows);
  }

  void _typed(String _) {
    _search?.cancel();
    _search = Timer(const Duration(milliseconds: 150), _load);
  }

  String get _file => tildePath(ref.read(vaelikProvider).knownHostsFile());

  /// The `14 oct` of when it was trusted, from a date in ms.
  String _date(AppLocalizations l, int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return shortDate(l, d, year: d.year != DateTime.now().year);
  }

  Future<void> _forget(KnownHostRow r) async {
    final l = context.l10n;
    final c = context.ow.colors;
    final file = r.source == KnownSourceKind.file;
    final name = r.saved.firstOrNull ?? r.hosts ?? r.revealed ?? l.hashedName;
    final sure = await confirmDestructive(
      context,
      title: file ? l.forgetFileKeyTitle(name, _file) : l.forgetKeyTitle(name),
      action: file ? l.removeTheLine : l.forgetAction,
      actionKey: const ValueKey('known.forget.confirm'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(OwSpace.s5),
              decoration: BoxDecoration(
                color: c.sunken,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(context.ow.shape.radius),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      if (file) l.lineNumber(r.line),
                      r.hosts ?? l.hashedName,
                      if (r.hosts == null && r.revealed != null)
                        l.matchesHost(r.revealed!),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${r.algorithm} · ${r.fingerprint}',
                    style: monoStyle(context, size: 12, color: c.text),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(file ? l.forgetFileKeyBody : l.forgetKeyBody),
            const SizedBox(height: 8),
            Text(
              l.forgetKeyThen,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            ),
          ],
        ),
      ),
    );
    if (!sure || !mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await ref
          .read(vaultChangesProvider.notifier)
          .write((app) => app.forgetKnownHost(row: r));
      if (file && container.read(knownHostCountProvider.exists)) {
        container.read(knownHostCountProvider.notifier).readFiles();
      }
      if (!mounted) return;
      await _load();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      final stale = isVaultError(e, VaultErrorKind.fileChanged);
      final text = stale ? l.knownHostsFileChanged : saveErrorText(l, e);
      if (!mounted) return showLateError(text, e);
      setState(() => _error = text);
      // It asks to look again: at the file as it is now, or the same line
      // would be refused each time.
      if (stale) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final l = context.l10n;
    final query = _query.text.trim();
    final file = _file;
    final rows = _rows ?? const <KnownHostRow>[];
    final empty =
        Vigia.of(context) && _rows != null && rows.isEmpty && query.isEmpty;
    final ours = rows.where((r) => r.source == KnownSourceKind.vaelik);
    final theirs = rows.where((r) => r.source == KnownSourceKind.file);
    final shown = switch (_show) {
      _Show.all => rows,
      _Show.vaelik => ours.toList(),
      _Show.file => theirs.toList(),
    };
    return ColoredBox(
      color: c.surface,
      child: ListView(
        padding: libraryPadding(context),
        children: [
          OwPageHeader(title: l.knownHosts, intro: l.knownHostsIntro(file)),
          const SizedBox(height: 16),
          if (!empty)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OwFilterField(
                  key: const ValueKey('known.query'),
                  controller: _query,
                  hint: l.searchKnownHosts,
                  onChanged: _typed,
                  style: monoStyle(context, size: 12, color: c.text),
                ),
                SegmentedButton<_Show>(
                  showSelectedIcon: false,
                  style: ButtonStyle(visualDensity: OwSize.density),
                  segments: [
                    ButtonSegment(
                      value: _Show.all,
                      label: Text(l.allCount(rows.length)),
                    ),
                    ButtonSegment(
                      value: _Show.vaelik,
                      label: Text('Vaelik · ${ours.length}'),
                    ),
                    ButtonSegment(
                      value: _Show.file,
                      // Its name alone: every segment is as wide as the widest.
                      tooltip: file,
                      label: Text('${baseName(file)} · ${theirs.length}'),
                    ),
                  ],
                  selected: {_show},
                  onSelectionChanged: (s) => setState(() => _show = s.first),
                ),
                if (query.isNotEmpty)
                  Text(
                    l.matchCount(rows.length),
                    style: TextStyle(
                      fontSize: OwText.small,
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: OwSpace.s5),
              child: Text(_error!, style: TextStyle(color: c.danger)),
            ),
          const SizedBox(height: 12),
          if (shown.isNotEmpty)
            if (Vigia.of(context))
              for (final r in shown) _row(context, r)
            else
              OwDataTable(
                widths: _widths,
                headings: [l.host, l.keyColumn, l.whereItIs, l.savedHost, ''],
                hideBelow: const [null, null, 680, 580, null],
                rows: [for (final r in shown) _row(context, r)],
              )
          else if (query.isNotEmpty)
            OwEmptyState.noMatch(
              filter: query,
              onClear: () {
                setState(_query.clear);
                _typed('');
              },
            )
          else
            OwEmptyState(
              icon: Icons.verified_user_outlined,
              title: l.noKnownHosts,
              body: l.noKnownHostsBody,
              action: empty
                  ? VigiaButton(
                      l.vigiaViewHosts,
                      key: const ValueKey('vigia.known.hosts'),
                      icon: Glyph.server,
                      onPressed: () => ref
                          .read(tabsProvider.notifier)
                          .openPage(PageKind.hosts),
                    )
                  : null,
            ),
        ],
      ),
    );
  }

  List<double> get _widths => [1.5, 1.7, 1.45, 0.8, touchFirst ? 0.9 : 0.5];

  Widget _row(BuildContext context, KnownHostRow r) {
    final c = context.ow.colors;
    final l = context.l10n;
    final ours = r.source == KnownSourceKind.vaelik;
    final (marker, tone) = switch (r.marker) {
      KnownMarkerKind.certAuthority => (l.markerCertAuthority, c.accentText),
      KnownMarkerKind.revoked => (l.markerRevoked, c.danger),
      null => (null, c.text),
    };
    final desktop = Vigia.of(context);
    final cells = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (r.hosts != null)
            Text(r.hosts!, style: monoStyle(context, size: 12, color: c.text))
          else
            Row(
              children: [
                Icon(Icons.lock_outline, size: 12, color: c.textMuted),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    l.hashedName,
                    style: TextStyle(color: c.textMuted),
                  ),
                ),
              ],
            ),
          if (r.hosts == null && r.revealed != null)
            Text(
              l.matchesHost(r.revealed!),
              style: TextStyle(fontSize: OwText.small, color: c.accentText),
            ),
          if (marker != null)
            Text(
              marker,
              style: TextStyle(fontSize: OwText.small, color: tone),
            ),
          if (r.comment != null)
            Text(
              r.comment!,
              style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
            ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r.algorithm),
          Text(
            r.fingerprint,
            overflow: desktop ? TextOverflow.visible : TextOverflow.ellipsis,
            style: monoStyle(context, size: 12, color: c.textSubtle),
          ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ours
                    ? Icons.verified_user_outlined
                    : Icons.description_outlined,
                size: 13,
                color: c.textMuted,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  ours ? 'Vaelik' : _file,
                  overflow: desktop
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text(
            ours
                ? (r.addedMs == null ? '' : l.trustedOn(_date(l, r.addedMs!)))
                : l.lineNumber(r.line),
            style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
          ),
        ],
      ),
      Text(
        r.saved.isEmpty ? '—' : r.saved.join(', '),
        style: TextStyle(color: r.saved.isEmpty ? c.textSubtle : c.text),
      ),
      // Narrow, the buttons go on to a second line.
      Wrap(
        alignment: WrapAlignment.end,
        children: [
          IconButton(
            tooltip: l.copyFingerprint,
            iconSize: 15,
            visualDensity: OwSize.density,
            icon: desktop
                ? VigiaIcon(Glyph.copy, semanticLabel: l.copyFingerprint)
                : const Icon(Icons.copy_outlined),
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: r.fingerprint)),
          ),
          IconButton(
            key: ValueKey('known.forget.${ours ? r.id : 'line${r.line}'}'),
            tooltip: ours ? l.forgetAction : l.removeTheLine,
            iconSize: 15,
            visualDensity: OwSize.density,
            icon: Icon(
              Icons.delete_outline,
              semanticLabel: desktop
                  ? (ours ? l.forgetAction : l.removeTheLine)
                  : null,
            ),
            onPressed: () => _forget(r),
          ),
        ],
      ),
    ];
    if (desktop) {
      return VigiaCredential(
        key: ValueKey('known.${ours ? r.id : 'line${r.line}'}'),
        icon: Glyph.fingerprintPattern,
        title: cells.first,
        actions: cells.last,
        facts: [
          (l.keyColumn, cells[1], 6),
          (l.whereItIs, cells[2], 3),
          (l.savedHost, cells[3], 3),
        ],
      );
    }
    return OwTableRow(
      key: ValueKey('known.${ours ? r.id : 'line${r.line}'}'),
      widths: _widths,
      cells: cells,
    );
  }
}
