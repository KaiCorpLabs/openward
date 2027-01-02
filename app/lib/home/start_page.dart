import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart';
import '../core/format.dart';
import '../core/keys.dart';
import '../core/library.dart';
import '../core/connection.dart' show Phase;
import '../core/match.dart';
import '../core/platform.dart';
import '../hosts/editors.dart';
import '../hosts/host_actions.dart' show hostAddress, HostActions, overSsh;
import '../ui/vigia_host.dart';
import '../hosts/serial_dialog.dart';
import '../hosts/status.dart' show HostStatusDot;
import '../import/import_dialog.dart';
import '../l10n/l10n.dart';
import '../logs/log_viewer.dart' show openLogById;
import '../logs/logs.dart' show latestLogProvider;
import '../palette/command_palette.dart';
import '../src/rust/api/tunnels.dart' show TunnelStateKind;
import '../src/rust/api/vault.dart';
import '../tabs/tabs.dart';
import '../tabs/session_navigation.dart';
import '../terminal/controller.dart' show TerminalController;
import '../tunnels/format.dart';
import '../core/visible_text.dart';
import '../tunnels/tunnels.dart';
import '../ui/double_click.dart';
import '../ui/environment.dart';
import '../ui/list_focus.dart';
import '../ui/notices.dart';
import '../ui/page.dart';
import '../ui/row_keys.dart';
import '../ui/tokens.dart';
import '../ui/vaelik_mark.dart';
import '../ui/vigia.dart';
import '../ui/vigia_art.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_destination.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart';
import '../workspaces/workspaces.dart';
import '../workspaces/vigia_workspace.dart';
import 'recent.dart';

part 'vigia_start.dart';

/// What the window shows with no tab open: a quick connection that
/// completes with hosts and addresses used before, the recent connections
/// and the open tunnels. The first day, the usual ways to start.
class StartPage extends ConsumerStatefulWidget {
  const StartPage({super.key});

  @override
  ConsumerState<StartPage> createState() => StartPageState();
}

/// What the quick connection offers for what was typed.
sealed class _Suggestion {
  const _Suggestion();
}

final class _Host extends _Suggestion {
  const _Host(this.host);
  final HostView host;
}

/// An address connected to before without saving it.
final class _Used extends _Suggestion {
  const _Used(this.target, this.at);
  final QuickTarget target;
  final int at;
}

/// What was typed, as an address.
final class _Typed extends _Suggestion {
  const _Typed(this.target);
  final QuickTarget target;
}

/// Save what was typed as a host.
final class _Save extends _Suggestion {
  const _Save(this.target);
  final QuickTarget target;
}

class StartPageState extends ConsumerState<StartPage> {
  final _address = TextEditingController();
  final _focus = FocusNode(debugLabel: 'quick connection');
  String? _error;

  /// The card (`favorite:<id>`) or the recent row (its place) chosen.
  String? _selected;

  void _select(String what) => setState(() => _selected = what);

  /// Of both, by the same names: the second click connects.
  final _clicks = DoubleClicks();

  /// A suggestion ran since this was last put back.
  bool _ran = false;
  final _autocomplete = GlobalKey();
  final _saveHighlighted = ValueNotifier(false);

  /// Reach the field even when focus is still in the window's toolbar.
  void focusQuickConnection() {
    _focus.requestFocus();
    if (_focus.context case final field?) {
      unawaited(
        Scrollable.ensureVisible(
          field,
          alignment: .4,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : OwMotion.normal,
        ),
      );
    }
  }

  void _updateAction(bool save) {
    if (mounted) _saveHighlighted.value = save;
  }

  void _resetQuick(String _) {
    _updateAction(false);
    if (_focus.context case final field?) {
      Actions.maybeInvoke(field, const AutocompleteFirstOptionIntent());
    }
    if (_error != null) setState(() => _error = null);
  }

  /// The button asks RawAutocomplete for the same highlighted object as
  /// Enter. The tap region lets it do so before the overlay loses focus.
  void _submitQuick() {
    _ran = false;
    RawAutocomplete.onFieldSubmitted<_Suggestion>(_autocomplete);
    if (_ran) return;
    final options = _suggest(_address.text);
    options.isEmpty ? _connectTyped() : _run(options.first);
  }

  @override
  void dispose() {
    _clicks.dispose();
    _saveHighlighted.dispose();
    _address.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Connects to what was typed, as an address.
  void _connectTyped() {
    final target = QuickTarget.parse(_address.text);
    if (target == null) {
      final l = context.l10n;
      setState(
        () => _error = switch (QuickTarget.problemOf(_address.text)) {
          TargetProblem.password => l.addressWithPassword,
          TargetProblem.port => l.portRange,
          _ => l.quickConnectInvalid,
        },
      );
      return;
    }
    ref.read(tabsProvider.notifier).openAddress(target);
  }

  Future<void> _save(QuickTarget t) async {
    await showHostEditor(context, ref, draft: draftFromTarget(t));
    if (!mounted) return;
    // The list stays as it was, and it does nothing with the suggestion it
    // ran last: the same text again makes another list.
    final typed = _address.value;
    _address.clear();
    _address.value = typed;
  }

  void _run(_Suggestion s) {
    _ran = true;
    final tabs = ref.read(tabsProvider.notifier);
    switch (s) {
      case _Host(:final host):
        tabs.openHost(host);
      case _Used(:final target) || _Typed(:final target):
        tabs.openAddress(target);
      case _Save(:final target):
        unawaited(_save(target));
    }
  }

  /// Saved hosts first (best match, then the most recent), the addresses
  /// used before, then what was typed as it is and saving it. What can only
  /// be an address goes before the hosts that are not it ([typedFirst]).
  List<_Suggestion> _suggest(String text) {
    final q = text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final recent = ref.read(recentProvider).connections;
    final rank = {
      for (final (i, r) in recent.indexed)
        if (r.hostId != null) r.hostId!: i,
    };
    final matcher = HostMatcher(q, ref.read(libraryProvider));
    final hosts = <(HostView, int)>[
      for (final h in matcher.library.hosts)
        if (matcher.score(h) case final s?) (h, s),
    ];
    hosts.sort((a, b) {
      final s = a.$2 - b.$2;
      if (s != 0) return s;
      return (rank[a.$1.id] ?? 999) - (rank[b.$1.id] ?? 999);
    });
    final used = [
      for (final r in recent)
        if (r.address case final a? when matchScore(a, q) != null)
          if (QuickTarget.parseStored(a) case final t?) _Used(t, r.at),
    ];
    final typed = QuickTarget.parse(text);
    // A word that finds something is a search; alone, it can be a name.
    final address =
        typed != null &&
        ((hosts.isEmpty && used.isEmpty) || RegExp(r'[@.:]').hasMatch(text));
    // The one typed, if it was used before: said once, and the first.
    final same = used.where((u) => u.target.label == typed?.label).firstOrNull;
    final asTyped = same ?? (address ? _Typed(typed) : null);
    final first = typedFirst(typed, hosts.map((h) => h.$1), matcher);
    final others = used.where((u) => u != same).take(same == null ? 3 : 2);
    return [
      if (first) ?asTyped,
      for (final (h, _) in hosts.take(6)) _Host(h),
      if (!first) ?same,
      ...others,
      if (!first && same == null) ?asTyped,
      if (address) _Save(typed),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    final recent = ref.watch(recentProvider).connections;
    final library = ref.watch(libraryProvider);
    if (Vigia.of(context)) {
      return _VigiaStart(
        quick: _quick(context),
        library: library,
        recent: recent,
        favorites: _favorites(),
        clicks: _clicks,
        selected: _selected,
        onSelect: _select,
      );
    }
    final firstDay = recent.isEmpty;
    // Favorites once there are hosts to choose; on the first day, only when
    // some are already starred (the sidebar already explains how to star).
    final favorites = firstDay
        ? library.favorites.isNotEmpty
        : library.hosts.isNotEmpty;
    // As the Hosts page: the whole window, and the shortcuts at its foot.
    return ColoredBox(
      color: c.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          OwSpace.s14,
          OwSpace.s11,
          OwSpace.s14,
          OwSpace.s6,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, firstDay),
            const SizedBox(height: 14),
            _quick(context),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(
                  top: OwSpace.s12,
                  bottom: OwSpace.s8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (firstDay) ...[
                      _firstDay(context),
                      if (favorites) ...[
                        const SizedBox(height: 28),
                        _favorites(),
                      ],
                    ] else ...[
                      if (favorites) ...[
                        _favorites(),
                        const SizedBox(height: 28),
                      ],
                      _recents(context, recent, library),
                    ],
                    const _OpenTunnels(),
                  ],
                ),
              ),
            ),
            // Shortcuts are a keyboard's: a phone has none to show.
            if (!touchFirst) ...[
              Divider(height: 1, color: c.border),
              const SizedBox(height: 10),
              _shortcuts(context),
            ],
          ],
        ),
      ),
    );
  }

  Widget _favorites() =>
      _Favorites(selected: _selected, onSelect: _select, clicks: _clicks);

  /// The title, and on its right what is opened from here most: a local
  /// terminal, a serial port and a new host.
  Widget _header(BuildContext context, bool firstDay) {
    final l = context.l10n;
    final title = firstDay ? l.startHere : l.startTitle;
    final titleStyle = Theme.of(context).textTheme.titleLarge;
    final labels = [
      if (Device.localTerminal) l.localTerminal,
      if (Device.serialPorts) l.protocolSerial,
      l.newHost,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        // Narrow: the buttons keep only their icon. What they take with
        // their words, as measured at this text size: an outlined button
        // is its icon, a gap and its padding besides.
        final buttonStyle = Theme.of(context).textTheme.labelLarge;
        final wide =
            30 +
            12 +
            textWidth(context, title, titleStyle ?? const TextStyle()) +
            OwSpace.s12 +
            [
              for (final t in labels)
                textWidth(context, t, buttonStyle ?? const TextStyle()) +
                    OwSpace.s16 +
                    OwSpace.s14 +
                    OwSpace.s4,
            ].fold<double>(0, (a, b) => a + b) +
            2 * 8;
        final narrow = box.maxWidth < wide;
        Widget button(String key, IconData icon, String text, VoidCallback f) =>
            narrow
            ? IconButton(
                key: ValueKey(key),
                tooltip: text,
                onPressed: f,
                icon: Icon(icon, size: 18),
              )
            : OutlinedButton.icon(
                key: ValueKey(key),
                onPressed: f,
                icon: Icon(icon, size: 16),
                label: Text(text),
              );
        return Row(
          children: [
            const VaelikMark(size: 30),
            const SizedBox(width: 12),
            Semantics(header: true, child: Text(title, style: titleStyle)),
            const Spacer(),
            if (Device.localTerminal) ...[
              button(
                'start.local',
                Icons.terminal,
                l.localTerminal,
                ref.read(tabsProvider.notifier).openLocal,
              ),
              const SizedBox(width: 8),
            ],
            if (Device.serialPorts) ...[
              button(
                'start.serial',
                Icons.cable,
                l.protocolSerial,
                () => showSerialOpen(context, ref),
              ),
              const SizedBox(width: 8),
            ],
            button(
              'start.newHost',
              Icons.add,
              l.newHost,
              () => showHostEditor(context, ref),
            ),
          ],
        );
      },
    );
  }

  /// The recent connections, in the columns of the Hosts page.
  Widget _recents(
    BuildContext context,
    List<RecentConnection> recent,
    Library library,
  ) {
    final l = context.l10n;
    final c = context.ow.colors;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: c.textSubtle,
      fontSize: OwText.small,
      letterSpacing: 0.6,
    );
    Text t(String s) => Text(s.toUpperCase(), style: style, maxLines: 1);
    final shown = recent.take(12).toList();
    final logs = [for (final r in shown) ref.watch(latestLogProvider(r.where))];
    return LayoutBuilder(
      builder: (context, box) {
        final cols = _Columns(
          box.maxWidth,
          MediaQuery.textScalerOf(context),
          log: logs.any((log) => log != null),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Heading(l.paletteRecent),
            const SizedBox(height: 10),
            ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.fromLTRB(
                  OwSpace.s6,
                  0,
                  OwSpace.s6,
                  OwSpace.s3,
                ),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.border)),
                ),
                child: _cells(
                  cols,
                  badge: const SizedBox.shrink(),
                  name: t(l.hostsColName),
                  address: t(l.hostsColAddress),
                  length: t(l.startColDuration),
                  when: Align(
                    alignment: Alignment.centerRight,
                    child: t(l.hostsColLast),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            for (final (i, r) in shown.indexed)
              ?_recentRow(context, r, library, cols, logs[i]),
          ],
        );
      },
    );
  }

  Widget _quick(BuildContext context) {
    if (Vigia.of(context)) return _desktopQuick();
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(ow.shape.control),
          borderSide: BorderSide(color: color, width: width),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          // The suggestions as wide as the field.
          child: LayoutBuilder(
            builder: (context, field) => RawAutocomplete<_Suggestion>(
              key: _autocomplete,
              textEditingController: _address,
              focusNode: _focus,
              displayStringForOption: (_) => _address.text,
              optionsBuilder: (value) => _suggest(value.text),
              onSelected: _run,
              fieldViewBuilder: (context, controller, focus, submit) =>
                  CallbackShortcuts(
                    bindings: {
                      const SingleActivator(
                        LogicalKeyboardKey.enter,
                        alt: true,
                      ): _connectTyped,
                    },
                    child: TextField(
                      key: const ValueKey('quick.address'),
                      controller: controller,
                      focusNode: focus,
                      style: monoStyle(context, size: 13, color: c.text),
                      decoration: InputDecoration(
                        hintText: l.quickConnectHint,
                        errorText: _error,
                        errorMaxLines: 3,
                        border: border(c.control),
                        enabledBorder: border(c.control),
                        focusedBorder: border(c.accent, 1.5),
                        errorBorder: border(c.danger),
                        focusedErrorBorder: border(c.danger, 1.5),
                        prefixIcon: const Icon(Icons.terminal, size: 16),
                        prefixIconConstraints: BoxConstraints(
                          minWidth: ow.shape.pills ? 42 : 36,
                        ),
                        contentPadding: EdgeInsets.fromLTRB(
                          OwSpace.s6,
                          OwSpace.s6,
                          ow.shape.pills ? OwSpace.s8 : OwSpace.s6,
                          OwSpace.s6,
                        ),
                      ),
                      onChanged: (_) {
                        // What the arrows chose was of another list: its
                        // place in the new one can be another host's.
                        if (focus.context case final field?) {
                          Actions.maybeInvoke(
                            field,
                            const AutocompleteFirstOptionIntent(),
                          );
                        }
                        if (_error != null) setState(() => _error = null);
                      },
                      // A suggestion if there is one; else, as typed.
                      onSubmitted: (text) {
                        final options = _suggest(text);
                        if (options.isEmpty) return _connectTyped();
                        _ran = false;
                        submit();
                        // Nothing with the list put away (Esc): the first,
                        // as the button.
                        if (!_ran) _run(options.first);
                      },
                    ),
                  ),
              optionsViewBuilder: (context, select, options) => Align(
                alignment: Alignment.topLeft,
                child: _Suggestions(
                  width: field.maxWidth,
                  options: options.toList(),
                  onSelect: select,
                  hostAddress: hostAddress,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        TextFieldTapRegion(
          child: FilledButton(
            key: const ValueKey('quick.connect'),
            // As tall as the field; wider when its label needs it (the theme's
            // font, a bigger text size or another language), never wrapped.
            style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
            onPressed: _submitQuick,
            child: Text(l.connect),
          ),
        ),
      ],
    );
  }

  Widget? _recentRow(
    BuildContext context,
    RecentConnection r,
    Library library,
    _Columns cols,

    /// Its last recording, by id.
    String? log,
  ) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final hostId = r.hostId;
    final host = hostId == null ? null : library.host(hostId);
    final target = r.address == null
        ? null
        : QuickTarget.parseStored(r.address!);
    if (host == null && target == null) return null;
    final tabs = ref.read(tabsProvider.notifier);
    final env = host?.environment;
    final length = r.length;
    final muted = TextStyle(fontSize: OwText.small, color: c.textMuted);
    final selected = _selected == r.where;
    void connect() =>
        host != null ? tabs.openHost(host) : tabs.openAddress(target!);
    Widget ink(FocusNode node) => _launcher(
      context,
      selected: selected,
      connect: connect,
      child: InkWell(
        key: ValueKey('recent.${r.where}'),
        focusNode: node,
        borderRadius: BorderRadius.circular(ow.shape.row),
        excludeFromSemantics: true,
        onTapDown: (_) => _clicks.down(r.where),
        onTapCancel: _clicks.cancel,
        onTap: touchFirst
            ? connect
            : () {
                if (_clicks.second(r.where)) return connect();
                node.requestFocus();
                _select(r.where);
              },
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: OwSpace.s6),
            child: _cells(
              cols,
              // An address not saved has no system to tell.
              badge: SystemBadge(
                code: host == null ? '?' : host.system?.code,
                env: env,
              ),
              name: Row(
                children: [
                  Flexible(
                    child: Text(
                      host?.label ?? target!.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (env != null) ...[const SizedBox(width: 8), EnvChip(env)],
                ],
              ),
              address: host != null
                  ? Text(
                      hostAddress(host),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(context, size: 12),
                    )
                  : Text(
                      l.notSaved,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted.copyWith(color: c.textSubtle),
                    ),
              length: Text(
                length == null
                    ? '—'
                    : [durationText(l, length), if (r.tmux) 'tmux'].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle(context, size: 12, color: c.textMuted),
              ),
              when: Text(
                agoText(
                  l,
                  DateTime.now().difference(
                    DateTime.fromMillisecondsSinceEpoch(r.at),
                  ),
                ),
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ),
          ),
        ),
      ),
    );
    return RowKeys(
      key: ValueKey(('recent', r.where)),
      bindings: _connectKeys(connect),
      builder: (context, node) => FocusOutline(
        radius: ow.shape.row,
        child: Material(
          color: selected ? c.selected : Colors.transparent,
          borderRadius: BorderRadius.circular(ow.shape.row),
          child: Stack(
            children: [
              ink(node),
              // Over the row and not in it: two clicks on it are not the
              // row's, and one does not wait for the second.
              if (log != null)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: OwSpace.s6,
                  width: _Columns.logWidth,
                  child: Center(
                    child: IconButton(
                      key: ValueKey('recent.log.${r.where}'),
                      tooltip: l.logSeeIt,
                      visualDensity: OwSize.density,
                      onPressed: () => openLogById(context, ref, log),
                      icon: Icon(Icons.subject, size: 16, color: c.textMuted),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _firstDay(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    Widget action(IconData icon, String text, String? keys, VoidCallback f) =>
        InkWell(
          onTap: f,
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: OwSpace.s7),
            child: Row(
              children: [
                Icon(icon, size: 16, color: c.textMuted),
                const SizedBox(width: 12),
                Expanded(child: Text(text)),
                if (keys != null) KeyCap(keys),
              ],
            ),
          ),
        );
    final actions = [
      if (Device.localTerminal)
        action(
          Icons.terminal,
          l.openLocal,
          AppShortcut.openLocal.label(l),
          ref.read(tabsProvider.notifier).openLocal,
        ),
      action(
        Icons.add,
        l.newHost,
        AppShortcut.newHost.label(l),
        () => showHostEditor(context, ref),
      ),
      action(
        Icons.download_outlined,
        Device.installedPrograms ? l.importAnything : l.importFromFile,
        null,
        () => showImport(context, ref),
      ),
      action(
        Icons.keyboard_command_key,
        l.commandPalette,
        AppShortcut.palette.label(l),
        () => showCommandPalette(context, ref),
      ),
    ];
    final start = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(l.toStart),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
          ),
          child: Material(
            color: Colors.transparent,
            child: Column(
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: c.border),
                  actions[i],
                ],
              ],
            ),
          ),
        ),
      ],
    );
    final empty = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(l.paletteRecent),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(OwSpace.s8),
          decoration: BoxDecoration(
            border: Border.all(color: c.outline),
            borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.schedule, size: 20, color: c.textMuted),
              const SizedBox(height: 8),
              Text(
                l.recentEmptyTitle,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 4),
              Text(
                l.recentEmptyBody,
                style: TextStyle(color: c.textMuted, height: 1.45),
              ),
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 620
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [start, const SizedBox(height: 20), empty],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: start),
                const SizedBox(width: 24),
                Expanded(child: empty),
              ],
            ),
    );
  }

  Widget _shortcuts(BuildContext context) {
    final l = context.l10n;
    final c = context.ow.colors;
    Widget item(String keys, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyCap(keys),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: TextStyle(fontSize: OwText.small, color: c.textMuted),
          ),
        ),
      ],
    );
    // A low window keeps its height for what is above: all of them are on
    // the sheet.
    final low = MediaQuery.sizeOf(context).height < 640;
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        width: box.maxWidth,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 6,
          children: [
            if (!low)
              Wrap(
                spacing: 16,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  item(AppShortcut.openLocal.label(l), l.startShortcutLocal),
                  item(AppShortcut.newHost.label(l), l.startShortcutNewHost),
                  item(AppShortcut.palette.label(l), l.startShortcutSearch),
                  // A small window keeps the first three: the rest are on the
                  // sheet.
                  if (box.maxWidth >= 900) ...[
                    item(AppShortcut.hosts.label(l), l.startShortcutHosts),
                    item(AppShortcut.toggleSidebar.label(l), l.shortcutSidebar),
                  ],
                ],
              ),
            // The rest, on the sheet, at the end of the line; on one of its
            // own when it does not fit: «Ctrl+Mayús+» takes far more than
            // «⌘», and more yet with big text.
            InkWell(
              key: const ValueKey('start.shortcuts'),
              borderRadius: BorderRadius.circular(context.ow.shape.radius),
              onTap: () => showShortcuts(context),
              child: Container(
                constraints: BoxConstraints(minHeight: OwSize.control(28)),
                padding: const EdgeInsets.symmetric(
                  horizontal: OwSpace.s1,
                  vertical: OwSpace.s1,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: item(AppShortcut.shortcuts.label(l), l.shortcutAll),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Enter connects with the row or the card that has the keyboard.
Map<ShortcutActivator, VoidCallback> _connectKeys(VoidCallback connect) => {
  const SingleActivator(LogicalKeyboardKey.enter): connect,
  const SingleActivator(LogicalKeyboardKey.numpadEnter): connect,
};

/// What a screen reader has of a favorite or a recent connection, whose
/// InkWell tells it nothing: its tap connects, where a click only selects.
Widget _launcher(
  BuildContext context, {
  required bool selected,
  required VoidCallback connect,
  VoidCallback? onEarlier,
  VoidCallback? onLater,
  required Widget child,
}) {
  final l = context.l10n;
  return MergeSemantics(
    child: Semantics(
      button: true,
      selected: selected,
      onTap: connect,
      customSemanticsActions: {
        CustomSemanticsAction(label: l.connect): connect,
        CustomSemanticsAction(label: l.moveEarlier): ?onEarlier,
        CustomSemanticsAction(label: l.moveLater): ?onLater,
      },
      child: child,
    ),
  );
}

/// Which columns the recent connections have room for, and how wide the
/// fixed ones are: wider with a bigger text size.
class _Columns {
  _Columns(double width, TextScaler text, {required this.log})
    : address = width >= 620,
      length = width >= 760,
      lengthWidth = text.scale(130),
      whenWidth = text.scale(150);

  final bool address;
  final bool length;

  /// Some row has a log to open.
  final bool log;
  static const logWidth = 36.0;
  final double lengthWidth;
  final double whenWidth;
}

/// A recent connection's cells, in the columns there is room for.
Widget _cells(
  _Columns cols, {
  required Widget badge,
  required Widget name,
  required Widget address,
  required Widget length,
  required Widget when,
}) => Row(
  children: [
    SizedBox(width: 32, child: badge),
    const SizedBox(width: 12),
    Expanded(flex: 12, child: name),
    if (cols.address) ...[
      const SizedBox(width: 12),
      Expanded(flex: 15, child: address),
    ],
    if (cols.length) ...[
      const SizedBox(width: 12),
      SizedBox(width: cols.lengthWidth, child: length),
    ],
    const SizedBox(width: 12),
    SizedBox(width: cols.whenWidth, child: when),
    // Room for the log's button, if a row has one: the columns stay in line.
    if (cols.log) const SizedBox(width: 4 + _Columns.logWidth),
  ],
);

/// The favorites as cards, in their order: a drag puts one before
/// another (and so do the actions of a screen reader).
class _Favorites extends ConsumerWidget {
  const _Favorites({
    required this.selected,
    required this.onSelect,
    required this.clicks,
  });

  /// As the page keeps it: `favorite:<id>`, if it is one of these.
  final String? selected;
  final ValueChanged<String> onSelect;
  final DoubleClicks clicks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    final favorites = ref.watch(libraryProvider).favorites;
    final sessions = ref.watch(tabsProvider).sessions;
    Future<void> move(String id, int to) async {
      final ids = [for (final h in favorites) h.id];
      final from = ids.indexOf(id);
      if (from < 0 || to < 0 || to >= ids.length || from == to) return;
      ids.insert(to, ids.removeAt(from));
      final hosts = ref.read(hostsRepositoryProvider);
      await runAction(context, () => hosts.orderFavorites(ids));
    }

    if (Vigia.of(context)) {
      return _VigiaFavorites(
        hosts: favorites,
        selected: selected,
        clicks: clicks,
        onSelect: onSelect,
        move: move,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _Heading(l.favorites)),
            if (favorites.length > 1)
              Text(
                l.dragToOrder,
                style: TextStyle(fontSize: OwText.small, color: c.textSubtle),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (favorites.isEmpty)
          Container(
            key: const ValueKey('start.favorites.empty'),
            padding: const EdgeInsets.all(OwSpace.s7),
            decoration: BoxDecoration(
              border: Border.all(color: c.outline),
              borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.star_outline_rounded, size: 18, color: c.warn),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l.favoritesEmpty,
                    style: TextStyle(color: c.textMuted, height: 1.4),
                  ),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              // As many as fit at about 200 px each: 2 to 6.
              final columns = ((box.maxWidth + 8) / 208).floor().clamp(2, 6);
              final w = (box.maxWidth - 8 * (columns - 1)) / columns;
              final marks = favorites.any((h) => h.environment != null);
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, h) in favorites.indexed)
                    SizedBox(
                      key: ValueKey(('favorite', h.id)),
                      width: w,
                      child: _FavoriteCard(
                        host: h,
                        marks: marks,
                        selected: selected == 'favorite:${h.id}',
                        onSelect: () => onSelect('favorite:${h.id}'),
                        clicks: clicks,
                        sessions: [
                          for (final s in sessions)
                            if (s.hostId == h.id) s,
                        ],
                        width: w,
                        onOpen: () =>
                            ref.read(tabsProvider.notifier).openHost(h),
                        onDropped: (id) => move(id, i),
                        onEarlier: i == 0 ? null : () => move(h.id, i - 1),
                        onLater: i == favorites.length - 1
                            ? null
                            : () => move(h.id, i + 1),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _FavoriteCard extends StatelessWidget {
  const _FavoriteCard({
    required this.host,
    required this.marks,
    required this.selected,
    required this.onSelect,
    required this.clicks,
    required this.sessions,
    required this.width,
    required this.onOpen,
    required this.onDropped,
    required this.onEarlier,
    required this.onLater,
  });

  final HostView host;

  /// Some favorite has an environment: every card keeps its line, so that
  /// all are as high.
  final bool marks;
  final bool selected;
  final VoidCallback onSelect;

  /// The page's: a second click on it connects.
  final DoubleClicks clicks;

  /// Its open sessions, to say how it is doing.
  final List<TerminalController> sessions;
  final double width;
  final VoidCallback onOpen;

  /// Another favorite dropped here: it takes this one's place.
  final ValueChanged<String> onDropped;
  final VoidCallback? onEarlier;
  final VoidCallback? onLater;

  /// Without `node`, a picture of it: what is dragged.
  Widget _card(BuildContext context, {FocusNode? node, bool over = false}) {
    final ow = context.ow;
    final c = ow.colors;
    final h = host;
    final env = h.environment;
    final address = hostAddress(h);
    return Material(
      color: selected ? c.selected : c.raised,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: over ? c.accent : c.outline),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: InkWell(
        key: ValueKey('start.favorite.${h.label}'),
        focusNode: node,
        excludeFromSemantics: true,
        onTapDown: (_) => clicks.down(host.id),
        onTapCancel: clicks.cancel,
        onTap: touchFirst
            ? onOpen
            : () {
                if (clicks.second(host.id)) return onOpen();
                node?.requestFocus();
                onSelect();
              },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 2,
              color: env == null ? c.border : envColors(c, env.color).fg,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                OwSpace.s6,
                OwSpace.s5,
                OwSpace.s6,
                OwSpace.s6,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SystemBadge(code: h.system?.code, env: env, size: 28),
                      const Spacer(),
                      if (sessions.isNotEmpty) HostStatusDot(sessions),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    h.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    address,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monoStyle(context, size: 12),
                  ),
                  if (marks) ...[
                    const SizedBox(height: 8),
                    Visibility(
                      visible: env != null,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: EnvChip(
                        env ??
                            const EnvironmentView(
                              name: '',
                              short: ' ',
                              color: '',
                            ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return _launcher(
      context,
      selected: selected,
      connect: onOpen,
      onEarlier: onEarlier,
      onLater: onLater,
      child: RowKeys(
        bindings: _connectKeys(onOpen),
        builder: (context, node) => DragTarget<String>(
          onWillAcceptWithDetails: (d) => d.data != host.id,
          onAcceptWithDetails: (d) => onDropped(d.data),
          builder: (context, over, _) => Draggable<String>(
            data: host.id,
            feedback: Material(
              color: Colors.transparent,
              elevation: 8,
              borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
              child: SizedBox(width: width, child: _card(context)),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: _card(context)),
            child: FocusOutline(
              radius: ow.shape.radiusLarge,
              child: _card(context, node: node, over: over.isNotEmpty),
            ),
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SectionLabel(text);
}

/// A row of the start page's open tunnels: an icon, a name and an
/// address, and what goes on the right.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return FocusOutline(
      radius: ow.shape.row,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(ow.shape.row),
        child: InkWell(
          borderRadius: BorderRadius.circular(ow.shape.row),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: OwSpace.s5,
              vertical: OwSpace.s4,
            ),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle(context, size: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The quick connection's suggestions, under the field.
class _Suggestions extends StatefulWidget {
  const _Suggestions({
    required this.width,
    required this.options,
    required this.onSelect,
    required this.hostAddress,
    this.onSaveHighlighted,
  });

  final double width;
  final List<_Suggestion> options;
  final ValueChanged<_Suggestion> onSelect;
  final String Function(HostView) hostAddress;
  final ValueChanged<bool>? onSaveHighlighted;

  @override
  State<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<_Suggestions> {
  /// Moved by the arrows, which scroll nothing themselves.
  int _highlighted = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _highlighted = AutocompleteHighlightedOption.of(context);
    _reveal();
  }

  @override
  void didUpdateWidget(_Suggestions old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.options, widget.options)) _reveal();
  }

  @override
  void dispose() {
    // Escape dismisses the overlay without changing the text or focus.
    final changed = widget.onSaveHighlighted;
    if (changed != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => changed(false));
    }
    super.dispose();
  }

  /// Keeps the highlighted row in view, once it is laid out.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _highlighted >= widget.options.length) return;
    widget.onSaveHighlighted?.call(widget.options[_highlighted] is _Save);
    final row = GlobalObjectKey(widget.options[_highlighted]).currentContext;
    if (row != null) revealRow(row);
  });

  @override
  Widget build(BuildContext context) {
    final _Suggestions(:width, :options, :onSelect, :hostAddress) = widget;
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final ifDesktop = Vigia.of(context);
    Widget row(int i, _Suggestion s) {
      Widget icon(IconData i) =>
          SizedBox(width: 32, child: Icon(i, size: 16, color: c.textMuted));
      final (lead, title, subtitle, keys) = switch (s) {
        _Host(:final host) => (
          ifDesktop
              ? HostPortrait(host, size: 32)
              : SystemBadge(
                  code: host.system?.code,
                  env: host.environment,
                  size: 24,
                ),
          host.label,
          hostAddress(host),
          null,
        ),
        _Used(:final target, :final at) => (
          icon(Icons.history),
          target.label,
          l.usedNotSaved(
            agoText(
              l,
              DateTime.now().difference(
                DateTime.fromMillisecondsSinceEpoch(at),
              ),
            ),
          ),
          null,
        ),
        _Typed(:final target) => (
          icon(Icons.terminal),
          l.connectToAddress(target.label),
          l.asTyped,
          isApple ? '⌥↩' : 'Alt+↩',
        ),
        _Save(:final target) => (
          icon(Icons.bookmark_add_outlined),
          l.saveAsHost,
          target.label,
          null,
        ),
      };
      final kind = switch (s) {
        _Host() => 'host',
        _Used() => 'used',
        _Typed() => 'typed',
        _Save() => 'save',
      };
      return Material(
        key: GlobalObjectKey(s),
        color: i == _highlighted ? c.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(ow.shape.radius),
        child: InkWell(
          key: ValueKey('quick.$kind.$title'),
          borderRadius: BorderRadius.circular(ow.shape.radius),
          onTap: () => onSelect(s),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: OwSpace.s5,
              vertical: OwSpace.s3,
            ),
            child: Row(
              children: [
                lead,
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: ifDesktop && (s is _Typed || s is _Used)
                                ? VigiaDestination(
                                    title,
                                    style: const TextStyle(),
                                  )
                                : Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                          ),
                          if (s case _Host(:final host)
                              when host.environment != null) ...[
                            const SizedBox(width: 8),
                            if (ifDesktop)
                              Flexible(
                                child: EnvironmentName(host.environment!),
                              )
                            else
                              EnvChip(host.environment!),
                          ],
                        ],
                      ),
                      if (ifDesktop && (s is _Host || s is _Save))
                        VigiaDestination(
                          subtitle,
                          style: monoStyle(context, size: OwText.small),
                        )
                      else
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle(context, size: 12),
                        ),
                    ],
                  ),
                ),
                if (keys != null) KeyCap(keys),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: ifDesktop
          ? const EdgeInsets.symmetric(vertical: OwSpace.s3)
          : const EdgeInsets.only(top: OwSpace.s3),
      child: Material(
        color: c.raised,
        elevation: ifDesktop ? 3 : 12,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.outline),
          borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
        ),
        child: SizedBox(
          width: width,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            // All the rows built: one that is not cannot be brought into
            // view.
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(OwSpace.s3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final (i, s) in options.indexed) row(i, s)],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The tunnels open now, with «Stop».
class _OpenTunnels extends ConsumerWidget {
  const _OpenTunnels();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(tunnelBoardProvider);
    final l = context.l10n;
    final c = context.ow.colors;
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final open = [
          for (final t in board.tunnels)
            if (t.state == TunnelStateKind.open) t,
        ];
        if (open.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: OwSpace.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Heading(l.openTunnels),
              const SizedBox(height: 6),
              for (final t in open)
                _Row(
                  key: ValueKey('start.tunnel.${t.spec.label}'),
                  leading: SizedBox(
                    width: 32,
                    child: Icon(Icons.swap_horiz, size: 18, color: c.textMuted),
                  ),
                  title: t.spec.label,
                  subtitle: '${forwardText(t)} · ${l.tunnelVia(t.hostLabel)}',
                  trailing: OutlinedButton(
                    key: ValueKey('start.tunnel.stop.${t.spec.label}'),
                    onPressed: () => board.close(t.id),
                    style: compactButtonStyle(context),
                    child: Text(l.stopAction),
                  ),
                  onTap: () => ref
                      .read(tabsProvider.notifier)
                      .openPage(PageKind.tunnels),
                ),
            ],
          ),
        );
      },
    );
  }
}
