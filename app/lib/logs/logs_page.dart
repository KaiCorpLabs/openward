// The «Registros» page: every session by day, with when, how long and how
// it ended, and what can be done with each; a search through what was seen
// in the recorded ones; filters; and, beside the list, the last that was
// seen of the one chosen.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/keys.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/vault_state.dart';
import '../l10n/formats.dart';
import '../l10n/l10n.dart';
import '../settings/open.dart';
import '../sftp/format.dart' show formatSize;
import '../src/rust/api/app.dart' show Vaelik;
import '../src/rust/api/logs.dart';
import '../src/rust/api/vault.dart' show EnvironmentView;
import '../tabs/tabs.dart' show tabsProvider, PageKind;
import '../ui/double_click.dart';
import '../ui/environment.dart';
import '../ui/filter_pill.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/widgets.dart';
import 'log_viewer.dart';
import 'logs.dart';

enum _Show { all, recorded, saved, local }

const _rowKey = 'logs.row.';

/// What the list shows, a [DateTime] for a day or a [LogEntry], where each
/// session is in it by its id, and what it was made of.
typedef _Rows = ({Object of, List<Object> rows, Map<String, int> at});

class LogsPage extends ConsumerStatefulWidget {
  const LogsPage({super.key});

  @override
  ConsumerState<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsPage> {
  final _query = TextEditingController();
  _Show _show = _Show.all;

  /// An environment, by its name.
  String? _env;
  String? _selected;

  /// The match chosen in a search, in [_selected].
  LogHit? _hit;

  Timer? _typing;
  StreamSubscription<LogFound>? _search;
  String _searched = '';
  List<LogFound> _found = const [];
  bool _searching = false;
  late final Vaelik _app = ref.read(vaelikProvider);

  /// The days, and the sessions of each, as the list has them.
  _Rows? _rows;

  @override
  void dispose() {
    _typing?.cancel();
    _stopSearch();
    _query.dispose();
    super.dispose();
  }

  /// Each change searches again once the typing pauses.
  void _onQuery(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 250), _runSearch);
    setState(() {});
  }

  /// The core goes on with it otherwise, recording after recording.
  void _stopSearch() {
    if (_searching) _app.beginLogSearch();
    unawaited(_search?.cancel());
  }

  void _runSearch() {
    final q = _query.text.trim();
    if (q == _searched) return;
    _stopSearch();
    _searched = q;
    _hit = null;
    if (q.isEmpty) {
      setState(() {
        _found = const [];
        _searching = false;
      });
      return;
    }
    setState(() {
      _found = [];
      _searching = true;
    });
    _search = _app
        .searchLogs(number: _app.beginLogSearch(), query: q)
        .listen(
          (f) => setState(() => _found = [..._found, f]),
          onDone: () {
            if (mounted) setState(() => _searching = false);
          },
        );
  }

  /// The vault locked: neither what was looked for nor what was found
  /// stays behind it.
  void _forget() {
    _typing?.cancel();
    _stopSearch();
    setState(() {
      _query.clear();
      _searched = '';
      _found = const [];
      _searching = false;
      _rows = null;
      _selected = null;
      _hit = null;
    });
  }

  bool _keep(LogEntry e) =>
      switch (_show) {
        _Show.all => true,
        _Show.recorded => e.recorded,
        _Show.saved => e.saved,
        _Show.local => e.place == LogPlace.local,
      } &&
      (_env == null || e.marking?.name == _env);

  /// Opens a recording: at what was last seen in it, or a moment past a
  /// match, so that the whole line it began is on screen.
  void _open(LogEntry e, {double? at}) {
    if (!e.recorded) return;
    unawaited(
      runAction(
        context,
        () => ref
            .read(logViewerProvider.notifier)
            .open(e, at: at == null ? null : at + 0.5),
      ),
    );
  }

  void _select(LogEntry e, [LogHit? hit]) => setState(() {
    _selected = e.id;
    _hit = hit;
  });

  /// What can be done with a session, at `at` in global coordinates.
  Future<void> _menu(LogEntry e, Offset at) async {
    _select(e, e.id == _selected ? _hit : null);
    final l = context.l10n;
    PopupMenuItem<VoidCallback> item(
      String key,
      String text,
      VoidCallback? action,
    ) => PopupMenuItem(
      key: ValueKey('logs.menu.$key'),
      value: action,
      enabled: action != null,
      height: OwSize.control(36),
      child: Text(text),
    );
    void export(LogFormat format) =>
        unawaited(exportLog(context, ref, e, format));
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        if (e.recorded)
          item(
            'open',
            Vigia.of(context) ? l.vigiaLogsPlay : l.logsOpen,
            () => _open(e),
          ),
        if (e.place != LogPlace.local)
          item('connect', l.logsConnectAgain, () => connectAgain(ref, e)),
        const PopupMenuDivider(),
        item(
          'save',
          e.saved ? l.logEditNote : l.logSaveWithNote,
          () => unawaited(editNote(context, ref, e)),
        ),
        if (e.saved)
          item(
            'unsave',
            l.logUnsave,
            () => unawaited(unsaveLog(context, ref, e)),
          ),
        if (e.recorded) ...[
          item(
            'export.cast',
            l.logExportCastNamed,
            () => export(LogFormat.cast),
          ),
          item(
            'export.text',
            l.logExportTextNamed,
            // In full screen, as in tmux, there is none.
            e.fullScreen ?? false ? null : () => export(LogFormat.text),
          ),
        ],
        const PopupMenuDivider(),
        item(
          'delete',
          e.recorded ? l.logDelete : l.logDeleteEntry,
          () => unawaited(deleteLog(context, ref, e)),
        ),
      ],
    );
    if (mounted) action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    ref.listen(securityProvider.select(vaultVisible), (_, open) {
      if (!open) _forget();
    });
    final entries = ref.watch(logsProvider);
    final searching = _query.text.trim().isNotEmpty;
    // What was found, as it is now: one may have been deleted since, or
    // have got a note.
    final now = {
      if (_found.isNotEmpty)
        for (final e in entries) e.id: e,
    };
    final found = [
      for (final f in _found)
        if (now.containsKey(f.entry.id)) f,
    ];
    final shown = searching
        ? [for (final f in found) now[f.entry.id]!].where(_keep).toList()
        : entries.where(_keep).toList();
    final hits = {for (final f in found) f.entry.id: f};
    final selected =
        shown.where((e) => e.id == _selected).firstOrNull ?? shown.firstOrNull;
    // The one chosen may not be there any more: its match goes with it.
    final hit = selected?.id == _selected ? _hit : null;
    final desktop = Vigia.of(context);
    final top = [
      _header(context, entries),
      const SizedBox(height: OwSpace.s7),
      if (entries.isNotEmpty) ...[
        if (!desktop || searching || entries.any((e) => e.recorded))
          _searchField(context, found)
        else
          Text(
            context.l10n.vigiaLogsRecords,
            key: const ValueKey('logs.metadata'),
            style: TextStyle(color: c.textMuted, fontSize: OwText.body),
          ),
        const SizedBox(height: OwSpace.s6),
        _filters(context, searching ? shown : entries),
        const SizedBox(height: OwSpace.s6),
      ],
    ];
    // A phone on its side has no height for them and the logs: they scroll
    // away with the list.
    final scale = MediaQuery.textScalerOf(context);
    final short =
        shortLayout(context) ||
        (desktop && MediaQuery.sizeOf(context).height < scale.scale(450));
    return ColoredBox(
      color: c.surface,
      child: Padding(
        padding: desktop
            ? libraryPadding(context).copyWith(bottom: OwSpace.s6)
            : const EdgeInsets.fromLTRB(
                OwSpace.s14,
                OwSpace.s11,
                OwSpace.s14,
                OwSpace.s6,
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!short) ...top,
            if (entries.isEmpty)
              Expanded(
                child: short
                    ? ListView(children: [...top, _empty(context)])
                    : _empty(context),
              )
            else ...[
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final narrow =
                        short ||
                        (desktop
                            ? box.maxWidth < scale.scale(800) ||
                                  box.maxHeight < scale.scale(375)
                            : box.maxWidth < 760);
                    final list = RowsFocus(
                      child: _list(
                        context,
                        shown,
                        hits,
                        selected,
                        hit,
                        narrow: narrow,
                        top: short ? top : const [],
                      ),
                    );
                    if (narrow) return list;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: list),
                        const SizedBox(width: OwSpace.s8),
                        SizedBox(
                          width: desktop ? scale.scale(354) : 360,
                          child: selected == null
                              ? const SizedBox()
                              : _Preview(
                                  key: ValueKey((selected.id, hit?.at)),
                                  entry: selected,
                                  hit: hit,
                                  onOpen: (at) => _open(selected, at: at),
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, List<LogEntry> entries) {
    final l = context.l10n;
    final c = context.ow.colors;
    final app = ref.read(vaelikProvider);
    final usage = app.logsUsage();
    final config = ref.watch(logsConfigProvider);
    final size = formatSize(l, usage.bytes.toInt());
    // All of them, whatever is filtered below: as the size is.
    final desktop = Vigia.of(context);
    final summary = Text(
      [
        desktop ? sessionCounts(l, usage) : l.logsCount(entries.length),
        config.maxBytes > BigInt.zero
            ? l.logsBytesOf(size, formatSize(l, config.maxBytes.toInt()))
            : size,
        if (config.keepDays > 0) l.logsKeptFor(config.keepDays),
      ].join(' · '),
      key: const ValueKey('logs.summary'),
      maxLines: desktop ? null : 2,
      overflow: desktop ? TextOverflow.visible : TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: desktop ? OwText.lead : OwText.small,
        color: c.textMuted,
      ),
    );
    final title = Semantics(
      header: true,
      child: Text(l.logs, style: Theme.of(context).textTheme.titleLarge),
    );
    void settings() => openSettings(ref, SettingsSection.logs);
    return LayoutBuilder(
      builder: (context, box) {
        // On a phone, or in a narrow window, there is no line for the three.
        final narrow =
            box.maxWidth < 620 * MediaQuery.textScalerOf(context).scale(1);
        if (desktop) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: VigiaHeading(l.logs)),
                  if (narrow)
                    VigiaAction(
                      Glyph.settings2,
                      l.logsSettings,
                      key: const ValueKey('logs.settings'),
                      onPressed: settings,
                      outlined: true,
                    )
                  else
                    VigiaButton(
                      l.logsSettings,
                      key: const ValueKey('logs.settings'),
                      onPressed: settings,
                      icon: Glyph.settings2,
                    ),
                ],
              ),
              const SizedBox(height: OwSpace.s5),
              summary,
              const SizedBox(height: OwSpace.s4),
            ],
          );
        }
        final button = narrow
            ? IconButton(
                key: const ValueKey('logs.settings'),
                tooltip: l.logsSettings,
                onPressed: settings,
                icon: const Icon(Icons.settings_outlined, size: 18),
              )
            : OutlinedButton.icon(
                key: const ValueKey('logs.settings'),
                onPressed: settings,
                icon: const Icon(Icons.settings_outlined, size: 16),
                label: Text(l.logsSettings),
              );
        return Row(
          children: [
            if (narrow)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, summary],
                ),
              )
            else ...[
              title,
              const SizedBox(width: OwSpace.s5),
              Expanded(child: summary),
              const SizedBox(width: OwSpace.s5),
            ],
            button,
          ],
        );
      },
    );
  }

  Widget _empty(BuildContext context) {
    final l = context.l10n;
    final desktop = Vigia.of(context);
    return Center(
      child: SingleChildScrollView(
        child: OwEmptyState(
          icon: Icons.history,
          title: l.logsEmptyTitle,
          body: desktop ? l.vigiaLogsRecords : l.logsEmptyBody,
          action: desktop
              ? VigiaButton(
                  l.vigiaViewHosts,
                  icon: Glyph.server,
                  key: const ValueKey('vigia.logs.hosts'),
                  onPressed: () =>
                      ref.read(tabsProvider.notifier).openPage(PageKind.hosts),
                )
              : null,
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context, List<LogFound> found) {
    final l = context.l10n;
    final c = context.ow.colors;
    final q = _query.text.trim();
    final total = found.fold(0, (n, f) => n + f.total);
    final status = q.isEmpty
        ? null
        : _searching && found.isEmpty
        ? l.logsSearching
        : found.isEmpty
        ? l.logsSearchNone
        : l.logsHitsInLogs(total, found.length);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          _query.clear();
          _onQuery('');
          _runSearch();
        },
      },
      child: Vigia.of(context)
          ? OwFilterField(
              bar: true,
              fieldKey: const ValueKey('logs.search'),
              controller: _query,
              hint: l.vigiaLogsSearch,
              autofocus: !touchFirst,
              onChanged: _onQuery,
              onSubmitted: (_) => _runSearch(),
              suffix: status == null
                  ? null
                  : Semantics(
                      liveRegion: true,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(context).width * .28,
                        ),
                        child: Text(
                          status,
                          key: const ValueKey('logs.search.status'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.textMuted,
                            fontSize: OwText.small,
                          ),
                        ),
                      ),
                    ),
            )
          : TextField(
              key: const ValueKey('logs.search'),
              controller: _query,
              // A finger comes to tap a log; the keyboard would cover them.
              autofocus: !touchFirst,
              onChanged: _onQuery,
              onSubmitted: (_) => _runSearch(),
              style: const TextStyle(fontSize: OwText.body),
              decoration: InputDecoration(
                isDense: OwSize.dense,
                hintText: l.logsSearchHint,
                prefixIcon: Icon(Icons.search, size: 16, color: c.textSubtle),
                prefixIconConstraints: const BoxConstraints(minWidth: 36),
                suffixIcon: status == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(right: OwSpace.s5),
                        child: Text(
                          status,
                          key: const ValueKey('logs.search.status'),
                          style: TextStyle(
                            fontSize: OwText.small,
                            color: c.textMuted,
                          ),
                        ),
                      ),
                suffixIconConstraints: const BoxConstraints(minHeight: 0),
                contentPadding: const EdgeInsets.symmetric(
                  vertical: OwSpace.s5,
                ),
              ),
            ),
    );
  }

  Widget _filters(BuildContext context, List<LogEntry> entries) {
    final l = context.l10n;
    final envs = <String, (EnvironmentView, int)>{};
    for (final e in entries) {
      if (logEnv(e) case final env?) {
        envs[env.name] = (env, (envs[env.name]?.$2 ?? 0) + 1);
      }
    }
    int count(_Show s) => s == _Show.all
        ? entries.length
        : entries
              .where(
                (e) => switch (s) {
                  _Show.recorded => e.recorded,
                  _Show.saved => e.saved,
                  _Show.local => e.place == LogPlace.local,
                  _Show.all => true,
                },
              )
              .length;
    FilterPill pill(_Show s, String text, {bool star = false}) => FilterPill(
      key: ValueKey('logs.filter.${s.name}'),
      text: text,
      count: count(s),
      star: star,
      on: _show == s && (s != _Show.all || _env == null),
      onTap: () => setState(() {
        _show = s;
        if (s == _Show.all) _env = null;
      }),
    );
    return Semantics(
      container: true,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          pill(_Show.all, l.logsAll),
          if (count(_Show.recorded) > 0)
            pill(
              _Show.recorded,
              Vigia.of(context) ? l.vigiaWithRecording : l.logsRecorded,
            ),
          if (count(_Show.saved) > 0)
            pill(_Show.saved, l.logsSaved, star: true),
          for (final (env, n)
              in (envs.values.toList()..sort((a, b) => b.$2 - a.$2)))
            FilterPill(
              key: ValueKey('logs.filter.env.${env.name}'),
              text: shownEnv(l, env).name,
              count: n,
              env: env,
              on: _env == env.name,
              onTap: () =>
                  setState(() => _env = _env == env.name ? null : env.name),
            ),
          if (count(_Show.local) > 0) pill(_Show.local, l.logsLocal),
        ],
      ),
    );
  }

  /// The rows for [shown], made again only when what it comes from changes:
  /// not each time one is chosen.
  _Rows _rowsFor(List<LogEntry> shown) {
    final of = (ref.read(logsProvider), _show, _env, _found, _query.text);
    if (_rows case final rows? when rows.of == of) return rows;
    final rows = <Object>[
      for (final (day, entries) in byDay(shown)) ...[day, ...entries],
    ];
    return _rows = (
      of: of,
      rows: rows,
      at: {
        for (final (i, row) in rows.indexed)
          if (row is LogEntry) row.id: i,
      },
    );
  }

  Widget _list(
    BuildContext context,
    List<LogEntry> shown,
    Map<String, LogFound> hits,
    LogEntry? selected,
    LogHit? hit, {
    required bool narrow,
    required List<Widget> top,
  }) {
    final l = context.l10n;
    final c = context.ow.colors;
    final searching = _query.text.trim().isNotEmpty;
    if (shown.isEmpty) {
      final nothing = Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.all(OwSpace.s6),
          child: Text(
            searching
                ? (_searching ? l.logsSearching : l.logsSearchNone)
                : l.logsNothing,
            style: TextStyle(color: c.textMuted),
          ),
        ),
      );
      final note = searching && !_searching;
      return top.isEmpty && !note
          ? nothing
          : ListView(children: [...top, nothing, if (note) _searchNote()]);
    }
    Widget day(DateTime day) => Padding(
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s6,
        OwSpace.s6,
        OwSpace.s6,
        OwSpace.s2,
      ),
      child: SectionLabel(dayTitle(l, day)),
    );
    Widget row(LogEntry e) => _Row(
      key: ValueKey('$_rowKey${e.id}'),
      entry: e,
      selected: e.id == selected?.id,
      found: hits[e.id],
      chosenHit: e.id == selected?.id ? hit : null,
      // Narrow, without the preview, a row opens its log, or says
      // what there is to do with it.
      onTap: !narrow
          ? () => _select(e)
          : e.recorded
          ? () => _open(e)
          : null,
      onHit: narrow ? (h) => _open(e, at: h.at) : (h) => _select(e, h),
      onOpen: narrow || !e.recorded
          ? null
          : () => _open(e, at: e.id == selected?.id ? hit?.at : null),
      onMenu: (at) => unawaited(_menu(e, at)),
      onDelete: () {
        // The keyboard may be on another than the one chosen.
        _select(e, e.id == _selected ? _hit : null);
        unawaited(deleteLog(context, ref, e));
      },
    );
    final (of: _, :rows, :at) = _rowsFor(shown);
    return ListView.builder(
      itemCount: top.length + rows.length + (searching ? 1 : 0),
      // A session that begins moves the others: each keeps what it had, the
      // keyboard too.
      findChildIndexCallback: (key) => switch (key) {
        ValueKey(:final String value) when value.startsWith(_rowKey) =>
          switch (at[value.substring(_rowKey.length)]) {
            final i? => top.length + i,
            null => null,
          },
        _ => null,
      },
      itemBuilder: (context, i) {
        if (i < top.length) return top[i];
        if (i == top.length + rows.length) return _searchNote();
        return switch (rows[i - top.length]) {
          final LogEntry e => row(e),
          final row => day(row as DateTime),
        };
      },
    );
  }

  /// What a search does not look in, under what it found or did not find.
  Widget _searchNote() => Padding(
    padding: const EdgeInsets.all(OwSpace.s6),
    child: Text(
      Vigia.of(context)
          ? context.l10n.vigiaLogsSearchNote
          : context.l10n.logsSearchNote,
      style: TextStyle(
        fontSize: OwText.small,
        color: context.ow.colors.textMuted,
      ),
    ),
  );
}

/// A session of the list. A right click, its button or a long press have
/// what can be done with it, and Supr deletes it.
class _Row extends StatefulWidget {
  const _Row({
    super.key,
    required this.entry,
    required this.selected,
    required this.onTap,
    required this.onOpen,
    required this.onHit,
    required this.onMenu,
    required this.onDelete,
    this.found,
    this.chosenHit,
  });

  final LogEntry entry;
  final bool selected;
  final LogFound? found;
  final LogHit? chosenHit;

  /// Null for its menu.
  final VoidCallback? onTap;

  /// A double click's; null if one click opens it already, or there is
  /// nothing to open.
  final VoidCallback? onOpen;
  final ValueChanged<LogHit> onHit;

  /// Its menu, at a point of the screen.
  final ValueChanged<Offset> onMenu;
  final VoidCallback onDelete;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  final _focus = FocusNode(debugLabel: 'log');
  final _clicks = DoubleClicks();

  /// Those on the lines found in it: a press on one is also told to the row.
  final _hitClicks = DoubleClicks();

  @override
  void dispose() {
    _focus.dispose();
    _clicks.dispose();
    _hitClicks.dispose();
    super.dispose();
  }

  /// A click leaves the keyboard on it, for Supr.
  void _tap() {
    if (!touchFirst) _focus.requestFocus();
    final open = widget.onOpen;
    if (_clicks.second(widget.entry.id) && open != null) return open();
    final tap = widget.onTap;
    tap == null ? _menuUnder(context) : tap();
  }

  /// The menu under `context`, when it was not asked for with a pointer.
  void _menuUnder(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    widget.onMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapDown: (d) => widget.onMenu(d.globalPosition),
      // A touch screen's right click.
      onLongPressStart: touchFirst
          ? (d) => widget.onMenu(d.globalPosition)
          : null,
      child: RowKeys(
        focusNode: _focus,
        onMenu: widget.onMenu,
        bindings: {
          const SingleActivator(
            LogicalKeyboardKey.delete,
            includeRepeats: false,
          ): widget.onDelete,
          if (macShortcuts)
            const SingleActivator(
              LogicalKeyboardKey.backspace,
              meta: true,
              includeRepeats: false,
            ): widget.onDelete,
        },
        builder: (context, _) => _row(
          context,
          // On a phone, or with no room for it, the long press has the menu.
          more:
              !compactLayout(context) &&
              box.maxWidth >= MediaQuery.textScalerOf(context).scale(420),
          width: box.maxWidth,
        ),
      ),
    ),
  );

  Widget _row(
    BuildContext context, {
    required bool more,
    required double width,
  }) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final e = widget.entry;
    final selected = widget.selected;
    final desktop = Vigia.of(context);
    final env = logEnv(e);
    final open = e.end == LogEnd.open;
    // In full screen, as in tmux: no text, and no commands to count.
    final noText = e.fullScreen ?? false;
    final stopText = switch (e.stopped) {
      null => null,
      LogStop.notStarted || LogStop.encrypting => l.logsNotStarted,
      LogStop.failed || LogStop.full => l.logsIncomplete,
    };
    final live = open && e.recorded && stopText == null;
    final (stateText, stateColor, stateIcon) = switch (e.end) {
      LogEnd.open || LogEnd.closed when stopText != null => (
        stopText,
        c.warn,
        Icons.warning_amber_rounded,
      ),
      LogEnd.open when e.recorded => (l.logsLive, c.accentText, null),
      LogEnd.open => (l.logsOpenEntry, c.textMuted, null),
      LogEnd.lost => (l.logsCut, c.warn, Icons.warning_amber_rounded),
      LogEnd.appQuit => (l.logsAppQuit, c.warn, Icons.warning_amber_rounded),
      LogEnd.closed when !e.recorded => (
        desktop ? l.vigiaLogsOff : l.logsNotRecorded,
        c.textMuted,
        null,
      ),
      LogEnd.closed when noText => (l.logsNoText, c.textMuted, null),
      LogEnd.closed => (l.logsCommands(e.commands), c.textMuted, null),
    };
    final second = e.saved && e.note.isNotEmpty ? '«${e.note}»' : e.address;
    // What the state of a sudden end leaves unsaid.
    final also = [
      if (e.end != LogEnd.closed && noText) l.logsNoText,
      if (e.end == LogEnd.lost || e.end == LogEnd.appQuit) ?stopText,
    ];
    final hits = widget.found;
    return Semantics(
      selected: selected,
      customSemanticsActions: {
        if (!more)
          CustomSemanticsAction(label: l.logMoreActions): () =>
              _menuUnder(context),
      },
      child: Material(
        color: selected
            ? desktop
                  ? c.accentSoft
                  : c.selected
            : Colors.transparent,
        borderRadius: BorderRadius.circular(ow.shape.radius),
        // The button beside what opens it, not in it: with the pointer on
        // one, the other does not light.
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(ow.shape.radius),
                focusNode: _focus,
                onTapDown: (_) => _clicks.down(e.id),
                onTapCancel: _clicks.cancel,
                onTap: _tap,
                child: Opacity(
                  opacity: desktop || e.recorded || open ? 1 : 0.8,
                  child: Container(
                    constraints: BoxConstraints(minHeight: OwSize.control(0)),
                    padding: EdgeInsets.fromLTRB(
                      OwSpace.s6,
                      desktop ? OwSpace.s6 : OwSpace.s4,
                      more ? OwSpace.s2 : OwSpace.s6,
                      desktop ? OwSpace.s6 : OwSpace.s4,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SystemBadge(
                          code: logSystem(e),
                          env: env,
                          size: desktop ? OwSpace.s16 : 22,
                        ),
                        const SizedBox(width: OwSpace.s6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (desktop)
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: OwSpace.s4,
                                  runSpacing: OwSpace.s2,
                                  children: [
                                    Text(
                                      logLabel(l, e),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: OwWeight.strong,
                                        fontSize: OwText.title,
                                      ),
                                    ),
                                    if (env != null) EnvironmentName(env),
                                    if (e.saved)
                                      VigiaIcon(
                                        Glyph.star,
                                        filled: true,
                                        color: c.warn,
                                        semanticLabel: l.logSaved,
                                        size: OwIcon.small,
                                      ),
                                    if (e.tmux)
                                      Pill('tmux', tone: PillTone.warm),
                                  ],
                                )
                              else
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        logLabel(l, e),
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    if (env != null) ...[
                                      const SizedBox(width: OwSpace.s4),
                                      EnvChip(env),
                                    ],
                                    if (e.saved) ...[
                                      const SizedBox(width: OwSpace.s3),
                                      Icon(
                                        Icons.star,
                                        size: 14,
                                        color: c.warn,
                                        semanticLabel: l.logSaved,
                                      ),
                                    ],
                                    if (e.tmux) ...[
                                      const SizedBox(width: OwSpace.s3),
                                      Pill('tmux', tone: PillTone.warm),
                                    ],
                                  ],
                                ),
                              Text(
                                second,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: e.saved && e.note.isNotEmpty
                                    ? TextStyle(
                                        fontSize: OwText.small,
                                        color: c.textMuted,
                                      )
                                    : monoStyle(
                                        context,
                                        size: OwText.small,
                                        color: c.textMuted,
                                      ),
                              ),
                              if (hits != null) ...[
                                const SizedBox(height: OwSpace.s2),
                                for (final h in hits.hits.take(3))
                                  _HitLine(
                                    hit: h,
                                    chosen: widget.chosenHit == h,
                                    onTapDown: () => _hitClicks.down(h),
                                    onTapCancel: _hitClicks.cancel,
                                    onTap: () {
                                      widget.onHit(h);
                                      if (_hitClicks.second(h)) {
                                        widget.onOpen?.call();
                                      }
                                    },
                                  ),
                                if (hits.total > 3)
                                  Text(
                                    l.logsMoreHits(hits.total - 3),
                                    style: TextStyle(
                                      fontSize: OwText.small,
                                      color: c.textMuted,
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: OwSpace.s6),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // With AM and PM and large text it goes on to
                            // a second line, and the name keeps its room.
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: width / 2),
                              child: Text(
                                timeRange(l, e),
                                textAlign: TextAlign.end,
                                style: monoStyle(
                                  context,
                                  size: OwText.small,
                                  color: e.recorded ? c.text : c.textMuted,
                                ),
                              ),
                            ),
                            Text(
                              [
                                lengthText(l, e),
                                if (e.recorded && !open)
                                  formatSize(l, e.bytes.toInt()),
                              ].join(' · '),
                              style: TextStyle(
                                fontSize: OwText.small,
                                color: c.textMuted,
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (stateIcon != null) ...[
                                  Icon(stateIcon, size: 13, color: stateColor),
                                  const SizedBox(width: OwSpace.s1),
                                ],
                                if (live) ...[
                                  const StatusDot(Status.connected, size: 7),
                                  const SizedBox(width: OwSpace.s2),
                                ],
                                Text(
                                  stateText,
                                  style: TextStyle(
                                    fontSize: OwText.small,
                                    color: stateColor,
                                  ),
                                ),
                              ],
                            ),
                            for (final text in also)
                              Text(
                                text,
                                style: TextStyle(
                                  fontSize: OwText.small,
                                  color: c.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (more)
              Builder(
                builder: (context) => IconButton(
                  key: ValueKey('logs.more.${e.id}'),
                  tooltip: l.logMoreActions,
                  iconSize: 16,
                  icon: Icon(Icons.more_horiz, color: c.textMuted),
                  onPressed: () => _menuUnder(context),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HitLine extends StatelessWidget {
  const _HitLine({
    required this.hit,
    required this.chosen,
    required this.onTapDown,
    required this.onTapCancel,
    required this.onTap,
  });

  final LogHit hit;
  final bool chosen;
  final VoidCallback onTapDown;
  final VoidCallback onTapCancel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return InkWell(
      onTapDown: (_) => onTapDown(),
      onTapCancel: onTapCancel,
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: OwSize.control(0)),
        padding: const EdgeInsets.symmetric(vertical: OwSpace.hair),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                clockText(hit.at),
                textAlign: TextAlign.right,
                style: monoStyle(
                  context,
                  size: OwText.small,
                  color: chosen ? c.accentText : c.textMuted,
                ),
              ),
            ),
            const SizedBox(width: OwSpace.s4),
            Expanded(
              child: Text(
                hit.line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle(context, size: OwText.small, color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the chosen session shows beside the list: when and how it went,
/// its last lines (or those around a match) and last commands.
class _Preview extends ConsumerStatefulWidget {
  const _Preview({
    super.key,
    required this.entry,
    required this.onOpen,
    this.hit,
  });

  final LogEntry entry;
  final LogHit? hit;
  final ValueChanged<double?> onOpen;

  @override
  ConsumerState<_Preview> createState() => _PreviewState();
}

class _PreviewState extends ConsumerState<_Preview> {
  final _hScroll = ScrollController();
  Future<LogPreview?>? _preview;
  Future<List<LogLine>>? _around;

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final app = ref.read(vaelikProvider);
    final e = widget.entry;
    if (!e.recorded) return;
    // One of the two: each goes over the whole recording.
    if (widget.hit case final hit?) {
      _around = app
          .logLinesAround(id: e.id, at: hit.at, before: 2, after: 5)
          .catchError((_) => <LogLine>[]);
    } else {
      _preview = app
          .logPreview(id: e.id, lines: 10)
          .then<LogPreview?>((p) => p)
          .catchError((_) => null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final e = widget.entry;
    final env = logEnv(e);
    final hit = widget.hit;
    final hm = timeFormat(l);
    final end = ended(e);
    return Container(
      key: const ValueKey('logs.preview'),
      padding: const EdgeInsets.all(OwSpace.s8),
      decoration: BoxDecoration(
        color: c.raised,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SystemBadge(
                code: logSystem(e),
                env: env,
                size: Vigia.of(context) ? OwSpace.s18 : 24,
              ),
              const SizedBox(width: OwSpace.s5),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            logLabel(l, e),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: OwText.title,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (env != null) ...[
                          const SizedBox(width: OwSpace.s4),
                          EnvChip(env),
                        ],
                      ],
                    ),
                    Text(
                      e.address,
                      style: monoStyle(
                        context,
                        size: OwText.small,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: OwSpace.s5),
          Text(
            [
              '${whenText(l, e)} – ${end == null ? l.logsNow : hm.format(end)}',
              lengthText(l, e),
              // None, when it is not known whether it could have any.
              if (e.recorded && !(e.fullScreen ?? e.commands == 0))
                l.logsCommands(e.commands),
              if (e.recorded && end != null) formatSize(l, e.bytes.toInt()),
            ].join(' · '),
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
          const SizedBox(height: OwSpace.s5),
          if (e.end == LogEnd.lost || e.end == LogEnd.appQuit) ...[
            Container(
              padding: const EdgeInsets.all(OwSpace.s5),
              decoration: BoxDecoration(
                color: c.warnSoft,
                border: Border.all(color: c.warnLine),
                borderRadius: BorderRadius.circular(ow.shape.radius),
              ),
              child: Text(
                e.end == LogEnd.lost
                    ? l.logsCutAt(end == null ? '' : hm.format(end))
                    : l.logsAppQuitAt(end == null ? '' : hm.format(end)),
                style: TextStyle(fontSize: OwText.small, color: c.text),
              ),
            ),
            const SizedBox(height: OwSpace.s5),
          ],
          if (e.stopped case final stop?) ...[
            Container(
              key: const ValueKey('logs.preview.stopped'),
              padding: const EdgeInsets.all(OwSpace.s5),
              decoration: BoxDecoration(
                color: c.warnSoft,
                border: Border.all(color: c.warnLine),
                borderRadius: BorderRadius.circular(ow.shape.radius),
              ),
              child: Text(
                '${logStopTitle(l, stop)}. ${logStopText(l, stop)}',
                style: TextStyle(fontSize: OwText.small, color: c.text),
              ),
            ),
            const SizedBox(height: OwSpace.s5),
          ],
          if (!e.recorded)
            Text(
              Vigia.of(context) ? l.vigiaLogsNoRecording : l.logsNoRecording,
              style: TextStyle(fontSize: OwText.small, color: c.textMuted),
            )
          else
            Expanded(child: _content(context, hit)),
          if (e.recorded || e.place != LogPlace.local) ...[
            const SizedBox(height: OwSpace.s6),
            // With large text they do not fit side by side.
            Wrap(
              spacing: OwSpace.s4,
              runSpacing: OwSpace.s4,
              children: [
                if (e.recorded && Vigia.of(context))
                  VigiaButton(
                    hit == null ? l.vigiaLogsPlay : l.vigiaLogsHere,
                    key: const ValueKey('logs.open'),
                    onPressed: () => widget.onOpen(hit?.at),
                    icon: Glyph.play,
                    tone: VigiaTone.primary,
                  )
                else if (e.recorded)
                  FilledButton.icon(
                    key: const ValueKey('logs.open'),
                    onPressed: () => widget.onOpen(hit?.at),
                    icon: const Icon(Icons.subject, size: 16),
                    label: Text(hit == null ? l.logsOpen : l.logsOpenHere),
                  ),
                if (e.place != LogPlace.local && Vigia.of(context))
                  VigiaButton(
                    l.logsConnectAgain,
                    key: const ValueKey('logs.connect'),
                    onPressed: () => connectAgain(ref, e),
                    icon: Glyph.rotateCcw,
                  )
                else if (e.place != LogPlace.local)
                  OutlinedButton.icon(
                    key: const ValueKey('logs.connect'),
                    onPressed: () => connectAgain(ref, e),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(l.logsConnectAgain),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _content(BuildContext context, LogHit? hit) {
    final l = context.l10n;
    final c = context.ow.colors;
    Widget box(List<LogLine> lines) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(OwSpace.s5),
      decoration: BoxDecoration(
        color: c.sunken,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(context.ow.shape.radius),
      ),
      child: Scrollbar(
        controller: _hScroll,
        notificationPredicate: (n) => n.depth == 0,
        child: SingleChildScrollView(
          controller: _hScroll,
          scrollDirection: Axis.horizontal,
          child: Text(
            lines.map((x) => x.text).join('\n'),
            key: const ValueKey('logs.preview.lines'),
            maxLines: 12,
            softWrap: false,
            style: monoStyle(context, size: OwText.small, color: c.text),
          ),
        ),
      ),
    );
    if (hit != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.logsHitAt(clockText(hit.at)),
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
          const SizedBox(height: OwSpace.s3),
          FutureBuilder(
            future: _around,
            builder: (context, s) => box(s.data ?? const []),
          ),
        ],
      );
    }
    return FutureBuilder(
      future: _preview,
      builder: (context, s) {
        final p = s.data;
        if (p == null) return const SizedBox();
        final commands = [
          for (final m in p.markers)
            if (m.kind == LogMarkerKind.command) m,
        ];
        final last = commands.reversed.take(3).toList().reversed;
        return ListView(
          children: [
            if (p.fullScreen)
              Text(
                l.logNoText,
                key: const ValueKey('logs.preview.noText'),
                style: TextStyle(fontSize: OwText.small, color: c.textMuted),
              )
            else if (p.lines.isNotEmpty)
              box(p.lines),
            if (last.isNotEmpty) ...[
              const SizedBox(height: OwSpace.s6),
              SectionLabel(l.logsLastCommands),
              const SizedBox(height: OwSpace.s2),
              for (final m in last)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: OwSpace.hair),
                  child: Text(
                    '${clockText(m.at).padLeft(6)}  ${m.command}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monoStyle(
                      context,
                      size: OwText.small,
                      color: c.text,
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}
