// A pane's header: what it shows and its menu; and the picker an empty
// pane asks with.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/match.dart';
import '../core/platform.dart';
import '../hosts/status.dart' show hostStatusText, tabStatus;
import '../l10n/l10n.dart';
import '../logs/log_chip.dart';
import '../src/rust/api/vault.dart' show EnvironmentView, HostView;
import '../terminal/controller.dart';
import '../ui/environment.dart';
import '../ui/list_focus.dart' show revealRow;
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import '../ui/vigia_destination.dart';
import '../core/visible_text.dart';
import 'session_navigation.dart';
import '../ui/vigia_host.dart';
import 'vigia_pane.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import 'close_guard.dart' as guard;
import 'drag.dart';
import 'tabs.dart';
import 'titles.dart';

part 'vigia_picker.dart';

/// Says when the title of any of them changes: where two are alike, one's
/// name depends on the others'.
Listenable paneTitles(Panes panes) => Listenable.merge([
  for (final c in panes.controllers)
    if (!c.isDisposed) c,
]);

class PaneHeader extends ConsumerWidget {
  const PaneHeader({
    super.key,
    required this.tab,
    required this.pane,
    required this.active,
  });

  final SessionTab tab;
  final Pane pane;
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final panes = tab.panes;
    final tabs = ref.read(tabsProvider.notifier);
    final receives = panes.receives(pane);
    final controller = pane.controller;
    final vigia = Vigia.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final id = controller?.hostId;
    final environment = !vigia || id == null
        ? null
        : ref.watch(libraryProvider.select((lib) => lib.host(id)?.environment));
    PopupMenuItem<VoidCallback> item(
      String text,
      String keys,
      VoidCallback f,
    ) => PopupMenuItem(
      value: f,
      height: OwSize.control(34),
      child: Row(
        children: [
          Expanded(child: Text(text)),
          const SizedBox(width: 16),
          Text(keys, style: monoStyle(context, size: 12)),
        ],
      ),
    );
    // Numbered where two are alike: «Local 1», «Local 2».
    Map<Pane, String> names() => paneNames(panes, (p) => paneTitle(context, p));
    Widget title(TerminalController? s) => LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          // The header drags the pane: the grip says so, where it leaves room
          // for the name.
          if (box.maxWidth >= 64) ...[
            Tooltip(
              message: l.dragPaneHint,
              child: Icon(Icons.drag_indicator, size: 14, color: c.textSubtle),
            ),
            const SizedBox(width: 4),
          ],
          if (s != null) ...[
            Tooltip(
              message: vigia
                  ? connectionStateLabel(l, s)
                  : hostStatusText(l, tabStatus(s)),
              child: StatusDot(
                vigia ? desktopStatus(s) : tabStatus(s),
                size: 7,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: NameWithMark(
              name: vigia
                  ? VigiaPaneName(
                      name: names()[pane] ?? l.newPane,
                      base: paneTitle(context, pane),
                      style: TextStyle(
                        fontSize: OwText.small,
                        height: 1.25,
                        fontWeight: OwWeight.medium,
                        color: active ? c.text : c.textMuted,
                      ),
                    )
                  : Text(
                      names()[pane] ?? l.newPane,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: OwText.small,
                        fontWeight: FontWeight.w500,
                        color: active ? c.text : c.textMuted,
                      ),
                    ),
              // The status line is only the active one's.
              mark: !active && s != null && tabStatus(s) == Status.warning
                  ? Text(
                      l.noResponse,
                      key: const ValueKey('pane.noResponse'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: OwText.small, color: c.warn),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
    // Keep server labels out of the terminal cell grid, including in a
    // split. On a narrow pane give the environment its own line.
    return LayoutBuilder(
      builder: (context, box) {
        final room = box.maxWidth / scale;
        final compact = vigia && room < 330;
        final stacked = compact && environment != null;
        final height = vigia
            ? ((stacked ? 30 : 16) * scale + OwSpace.s4).clamp(
                OwSpace.s18,
                76.0,
              )
            : OwSize.control(28);
        return Container(
          height: height + 1,
          padding: const EdgeInsets.only(left: OwSpace.s2, right: OwSpace.s1),
          decoration: BoxDecoration(
            color: receives
                ? c.warnSoft
                : active
                ? c.raised
                : c.sunken,
            border: Border(
              bottom: BorderSide(color: receives ? c.warnLine : c.border),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                // All of them: the title of another may be what numbers this one.
                child: ListenableBuilder(
                  listenable: paneTitles(panes),
                  builder: (context, _) {
                    if (environment == null) return title(controller);
                    final mark = EnvironmentName(
                      environment,
                      key: const ValueKey('pane.environment'),
                      plain: stacked,
                      background: receives
                          ? c.warnSoft
                          : active
                          ? c.raised
                          : c.sunken,
                      compact: !stacked && room < 460,
                    );
                    return stacked
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              title(controller),
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: OwSpace.s2,
                                ),
                                child: mark,
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(child: title(controller)),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: box.maxWidth * .30,
                                ),
                                child: mark,
                              ),
                              const SizedBox(width: OwSpace.s4),
                            ],
                          );
                  },
                ),
              ),
              // The box and its word, one target: a click on either.
              if (panes.broadcast && controller != null)
                MergeSemantics(
                  child: InkWell(
                    key: const ValueKey('pane.receives'),
                    borderRadius: BorderRadius.circular(
                      context.ow.shape.radius,
                    ),
                    onTap: () {
                      panes.setReceives(pane, !receives);
                      tabs.focusActive(tab);
                    },
                    child: SizedBox(
                      height: OwSize.control(28),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox.square(
                            dimension: OwSize.control(28),
                            child: Checkbox(
                              semanticLabel: compact ? l.receives : null,
                              value: receives,
                              visualDensity: OwSize.density,
                              onChanged: (v) {
                                panes.setReceives(pane, v ?? false);
                                tabs.focusActive(tab);
                              },
                            ),
                          ),
                          if (!compact) ...[
                            Text(
                              l.receives,
                              style: TextStyle(
                                fontSize: OwText.small,
                                color: receives ? c.warn : c.textMuted,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              if (controller != null)
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => Padding(
                    padding: const EdgeInsets.only(left: OwSpace.s3),
                    child: LogChip(
                      controller: controller,
                      onDone: () => tabs.focusActive(tab),
                    ),
                  ),
                ),
              PopupMenuButton<VoidCallback>(
                tooltip: l.paneOptions,
                iconSize: 16,
                padding: EdgeInsets.zero,
                icon: Icon(Icons.more_horiz, size: 16, color: c.textMuted),
                onSelected: (f) {
                  f();
                  tabs.focusActive(tab);
                },
                onCanceled: () => tabs.focusActive(tab),
                itemBuilder: (_) => [
                  if (panes.isSplit) ...[
                    item(
                      l.moveToNewTab,
                      '',
                      () => tabs.moveToNewTab(tab, pane),
                    ),
                    if (panes.swapPartner(pane) case final partner?)
                      item(
                        l.swapWith(names()[partner] ?? ''),
                        '',
                        () => tabs.swapPane(tab, pane),
                      ),
                  ],
                  if (controller != null)
                    item(
                      l.openOtherHere,
                      '',
                      () => tabs.openOtherHere(tab, pane),
                    ),
                  if (panes.isSplit || controller != null)
                    const PopupMenuDivider(),
                  item(l.splitRight, AppShortcut.splitRight.label(l), () {
                    panes.focus(pane);
                    tabs.split(Axis.horizontal);
                  }),
                  item(l.splitDown, AppShortcut.splitDown.label(l), () {
                    panes.focus(pane);
                    tabs.split(Axis.vertical);
                  }),
                  if (panes.isSplit) ...[
                    item(
                      l.equalizePanes,
                      AppShortcut.equalizePanes.label(l),
                      panes.equalize,
                    ),
                    item(
                      panes.maximized == null ? l.maximizePane : l.restorePanes,
                      AppShortcut.maximizePane.label(l),
                      () {
                        panes.focus(pane);
                        tabs.toggleMaximize();
                      },
                    ),
                  ],
                  const PopupMenuDivider(),
                  if (panes.isSplit)
                    item(
                      panes.broadcast ? l.broadcastOff : l.broadcastOn,
                      AppShortcut.broadcast.label(l),
                      tabs.toggleBroadcast,
                    ),
                  item(
                    l.closePane,
                    AppShortcut.closeTab.label(l),
                    () => guard.closePane(context, tab, pane),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One thing a new pane can open.
class _Choice {
  const _Choice({
    required this.section,
    required this.title,
    required this.lead,
    required this.open,
    this.detail,
    this.env,
  });

  final String section;
  final String title;
  final String? detail;
  final Widget lead;
  final EnvironmentView? env;
  final VoidCallback? open;
}

/// A new pane: what to open in it. Enter takes the highlighted choice,
/// the arrows move, Esc closes the pane.
class PanePicker extends ConsumerStatefulWidget {
  const PanePicker({super.key, required this.tab, required this.pane});

  final SessionTab tab;
  final Pane pane;

  @override
  ConsumerState<PanePicker> createState() => _PanePickerState();
}

class _PanePickerState extends ConsumerState<PanePicker> {
  final _query = TextEditingController();
  final _search = FocusNode(debugLabel: 'PanePicker');
  int _at = 0;

  /// The pane has the keyboard, as of the last build.
  late bool _active;

  /// One for each row in order, to bring the highlighted one into view.
  final _rows = <GlobalKey>[];

  @override
  void initState() {
    super.initState();
    _attach();
    // `autofocus` would leave it to the terminal that had it before.
    if (_active) _focusSoon();
  }

  @override
  void didUpdateWidget(PanePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final was = _active && identical(oldWidget.pane, widget.pane);
    if (!identical(oldWidget.pane, widget.pane)) _detach(oldWidget.pane);
    _attach();
    if (_active && !was) _focusSoon();
  }

  @override
  void dispose() {
    _detach(widget.pane);
    _search.dispose();
    _query.dispose();
    super.dispose();
  }

  void _attach() {
    widget.pane.focusPicker = _focusSearch;
    _active = identical(widget.tab.panes.active, widget.pane);
  }

  /// A split or move can mount the next one before this goes.
  void _detach(Pane pane) {
    if (pane.focusPicker == _focusSearch) pane.focusPicker = null;
  }

  void _focusSoon() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusSearch());

  /// Not from a dialog or a menu in front.
  void _focusSearch() {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _search.requestFocus();
  }

  void _highlight(int at) {
    setState(() => _at = at);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final row = _rows.elementAtOrNull(_at)?.currentContext;
      if (row != null) revealRow(row);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    final library = ref.watch(libraryProvider);
    final from = widget.pane.from;
    final q = _query.text.trim().toLowerCase();
    bool matches(String text) => q.isEmpty || text.toLowerCase().contains(q);
    final hosts = HostMatcher(q, library);
    final state = ref.watch(tabsProvider);
    HostView? hostOf(String? id) => id == null ? null : library.host(id);
    Widget badgeOf(HostView? h) => h == null
        ? SizedBox(
            width: 28,
            child: Icon(Icons.terminal, size: 15, color: c.textMuted),
          )
        : SystemBadge(code: h.system?.code, env: h.environment, size: 22);
    // Tabs already open first: they move into this pane.
    final open = [
      for (final t in state.tabs)
        if (t is SessionTab &&
            !identical(t, widget.tab) &&
            matches(tabTitle(context, t)))
          t,
    ];
    final fromHost = hostOf(from?.hostId);
    final fromIsLocal =
        from != null && from.hostId == null && from.target == null;
    final choices = Vigia.of(context)
        ? _desktopChoices(q, from, fromHost, open, hosts, library)
        : <_Choice>[
            for (final t in open)
              _Choice(
                section: l.paneOpenTabs,
                title: tabTitle(context, t),
                lead: badgeOf(hostOf(t.panes.active.controller?.hostId)),
                env: hostOf(t.panes.active.controller?.hostId)?.environment,
                open: () => tabs.bringTab(t, widget.tab, widget.pane),
              ),
            if (from != null && !fromIsLocal && q.isEmpty)
              _Choice(
                section: l.paletteHosts,
                title: from.label,
                detail: l.sameHost,
                lead: badgeOf(fromHost),
                env: fromHost?.environment,
                open: () => tabs.fillSame(widget.tab, widget.pane),
              ),
            // A part of a long list: typing finds the others.
            for (final h
                in (q.isEmpty ? library.hosts : hosts.filter(library.hosts))
                    .take(50))
              if (q.isNotEmpty || h.id != from?.hostId)
                _Choice(
                  section: l.paletteHosts,
                  title: h.label,
                  lead: badgeOf(h),
                  env: h.environment,
                  open: () => tabs.fillPane(widget.tab, widget.pane, host: h),
                ),
            if (Device.localTerminal && matches(l.localTerminal))
              _Choice(
                section: l.thisComputer,
                title: l.localTerminal,
                lead: badgeOf(null),
                open: () => tabs.fillPane(widget.tab, widget.pane),
              ),
          ];
    final at = choices.isEmpty ? 0 : _at.clamp(0, choices.length - 1);
    while (_rows.length < choices.length) {
      _rows.add(GlobalKey());
    }
    void take() {
      if (choices.isNotEmpty) choices[at].open?.call();
    }

    // Round from one end to the other.
    void move(int step) {
      if (choices.isEmpty) return;
      // From a row that Tab went to: the highlight leaves it.
      _search.requestFocus();
      _highlight((at + step) % choices.length);
    }

    if (Vigia.of(context)) {
      return _desktopPicker(choices, at, {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            tabs.closePane(widget.tab, widget.pane),
        const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            take,
        const SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          includeRepeats: false,
        ): take,
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(-1),
      });
    }
    Widget row(int i, _Choice choice, {required bool chosen}) => Material(
      color: chosen ? c.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(ow.shape.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(ow.shape.radius),
        key: ValueKey('pane.choice.${choice.title}'),
        onTap: choice.open,
        // Enter takes the highlighted one: with Tab, the one it is on.
        onFocusChange: (on) {
          if (on) _highlight(i);
        },
        child: Container(
          constraints: BoxConstraints(minHeight: OwSize.control(0)),
          padding: const EdgeInsets.symmetric(
            horizontal: OwSpace.s4,
            vertical: OwSpace.s3,
          ),
          child: Row(
            children: [
              choice.lead,
              const SizedBox(width: 10),
              // The name and its mark together; the key at the end.
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          text: choice.title,
                          children: [
                            if (choice.detail != null)
                              TextSpan(
                                text: ' · ${choice.detail}',
                                style: TextStyle(color: c.textMuted),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (choice.env case final env?) ...[
                      const SizedBox(width: 8),
                      EnvChip(env),
                    ],
                  ],
                ),
              ),
              if (chosen) const KeyCap('↩'),
            ],
          ),
        ),
      ),
    );
    return ColoredBox(
      color: c.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(OwSpace.s6),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  tabs.closePane(widget.tab, widget.pane),
              const SingleActivator(LogicalKeyboardKey.enter): take,
              const SingleActivator(LogicalKeyboardKey.numpadEnter): take,
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(-1),
            },
            child: Container(
              constraints: const BoxConstraints(maxWidth: 380),
              padding: const EdgeInsets.all(OwSpace.s6),
              decoration: BoxDecoration(
                color: c.raised,
                border: Border.all(color: c.outline),
                borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l.paneWhat,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('pane.search'),
                    controller: _query,
                    focusNode: _search,
                    autofocus: true,
                    style: fieldTextStyle(context),
                    decoration: InputDecoration(hintText: l.paneSearch),
                    onChanged: (_) => _highlight(0),
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < choices.length; i++) ...[
                            if (i == 0 ||
                                choices[i].section != choices[i - 1].section)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  OwSpace.s4,
                                  OwSpace.s5,
                                  OwSpace.s4,
                                  OwSpace.s2,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: SectionLabel(choices[i].section),
                                    ),
                                    if (choices[i].section == l.paneOpenTabs)
                                      Text(
                                        l.paneOpenTabsNote,
                                        style: TextStyle(
                                          fontSize: OwText.small,
                                          color: c.textSubtle,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            KeyedSubtree(
                              key: _rows[i],
                              child: row(i, choices[i], chosen: i == at),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
