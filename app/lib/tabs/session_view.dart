import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/platform.dart';

import '../l10n/l10n.dart';
import '../terminal/controller.dart';
import '../terminal/terminal_pane.dart';
import '../tunnels/tunnels_page.dart';
import '../ui/environment.dart';
import '../ui/tokens.dart';
import '../ui/vigia.dart';
import '../ui/vigia_controls.dart';
import 'vigia_pane.dart';
import 'vigia_terminal.dart';
import '../ui/widgets.dart';
import '../window/shortcut_table.dart';
import 'close_guard.dart' as guard;
import 'connection_motion.dart';
import 'connection_panels.dart';
import 'find_bar.dart';
import 'drag.dart';
import 'prompt_card.dart';
import 'tab_strip.dart' show menuHint, menuItem;
import 'tabs.dart';
import 'pane_header.dart';
import 'status_bar.dart';

/// A session tab: its panes (or the one maximized), a banner while
/// broadcasting, and the status line of the active pane.
class TabView extends ConsumerWidget {
  const TabView({super.key, required this.tab});

  final SessionTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListenableBuilder(
      listenable: tab.panes,
      builder: (context, _) {
        final ow = context.ow;
        final panes = tab.panes;
        final alone = panes.maximized ?? (panes.isSplit ? null : panes.root);
        final active = panes.active.controller;
        return ColoredBox(
          color: ow.shape.insetTerminal || panes.isSplit
              ? ow.colors.window
              : ow.colors.surface,
          child: LayoutBuilder(
            builder: (context, room) {
              // Typing on a phone on its side: the terminal needs it all.
              final tight = shortLayout(context) && room.maxHeight < 160;
              final body = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (panes.broadcast) _BroadcastBanner(tab: tab),
                  if (active?.hostId case final host?)
                    TunnelNotices(hostId: host),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: alone is Pane && !panes.isSplit
                              ? _Single(tab: tab, pane: alone, tight: tight)
                              : Padding(
                                  padding: const EdgeInsets.all(OwSpace.s3),
                                  child: alone is Pane
                                      ? _PaneFrame(tab: tab, pane: alone)
                                      : _Layout(tab: tab, node: panes.root),
                                ),
                        ),
                        if (active != null && tight)
                          Positioned(
                            top: OwSpace.s3,
                            left: OwSpace.s3,
                            right: OwSpace.s3,
                            child: _StalledChip(controller: active),
                          ),
                      ],
                    ),
                  ),
                  if (active != null && !tight)
                    ListenableBuilder(
                      listenable: active,
                      builder: (context, _) =>
                          StatusBar(controller: active, panes: panes),
                    ),
                ],
              );
              return Vigia.of(context)
                  ? VigiaTerminal(tab: tab, child: body)
                  : body;
            },
          ),
        );
      },
    );
  }
}

/// That the server does not answer, where there is no room for the status
/// line that says it. The terminal under it goes on taking the touches.
class _StalledChip extends StatelessWidget {
  const _StalledChip({required this.controller});

  final TerminalController controller;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) =>
          controller.stalledSince == null || controller.phase != Phase.connected
          ? const SizedBox.shrink()
          : IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: OwSpace.s5,
                    vertical: OwSpace.s2,
                  ),
                  decoration: BoxDecoration(
                    color: ow.colors.surface,
                    border: Border.all(color: ow.colors.warnLine),
                    borderRadius: BorderRadius.circular(ow.shape.round),
                  ),
                  child: StalledText(controller: controller),
                ),
              ),
            ),
    );
  }
}

/// A tab with one pane: the terminal fills it, as before panes existed.
class _Single extends StatelessWidget {
  const _Single({required this.tab, required this.pane, required this.tight});

  final SessionTab tab;
  final Pane pane;

  /// No room to spare: see [PaneContent.tight].
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final c = pane.controller;
    return PaneDropTarget(
      tab: tab,
      pane: pane,
      child: c == null
          ? PanePicker(tab: tab, pane: pane)
          : PaneContent(
              controller: c,
              active: true,
              inset: true,
              tight: tight,
              menu: (context) => paneMenu(context, tab, pane),
            ),
    );
  }
}

/// What a terminal's right-click menu adds for its pane: split it,
/// maximize it, close it, and that tabs and hosts can be dropped on it.
List<PopupMenuEntry<VoidCallback>> paneMenu(
  BuildContext context,
  SessionTab tab,
  Pane pane,
) {
  final l = context.l10n;
  final app = ProviderScope.containerOf(context);
  final tabs = app.read(tabsProvider.notifier);
  // Not `context`, the terminal's: it is another once a pane beside it
  // closes, which may be with the menu open.
  final window = Navigator.of(context).context;
  // What these do is to the pane in front: nothing if this one went, its
  // shell ended, with the menu open.
  void here(void Function() f) {
    if (!identical(app.read(tabsProvider).current, tab) ||
        !tab.panes.leaves.contains(pane)) {
      return;
    }
    tab.panes.focus(pane);
    f();
  }

  final split = tab.panes.isSplit;
  final partner = tab.panes.swapPartner(pane);
  final names = paneNames(tab.panes, (p) => paneTitle(context, p));
  return [
    const PopupMenuDivider(),
    if (split) ...[
      menuItem(context, l.moveToNewTab, '', () => tabs.moveToNewTab(tab, pane)),
      if (partner != null)
        menuItem(
          context,
          l.swapWith(names[partner] ?? ''),
          '',
          () => tabs.swapPane(tab, pane),
        ),
    ],
    if (pane.controller != null)
      menuItem(
        context,
        l.openOtherHere,
        '',
        () => tabs.openOtherHere(tab, pane),
      ),
    const PopupMenuDivider(),
    menuItem(context, l.splitRight, AppShortcut.splitRight.label(l), () {
      here(() => tabs.split(Axis.horizontal));
    }),
    menuItem(context, l.splitDown, AppShortcut.splitDown.label(l), () {
      here(() => tabs.split(Axis.vertical));
    }),
    if (split) ...[
      menuItem(
        context,
        l.equalizePanes,
        AppShortcut.equalizePanes.label(l),
        () => here(tab.panes.equalize),
      ),
      menuItem(
        context,
        tab.panes.maximized == null ? l.maximizePane : l.restorePanes,
        AppShortcut.maximizePane.label(l),
        () => here(tabs.toggleMaximize),
      ),
    ],
    const PopupMenuDivider(),
    menuItem(
      context,
      tab.panes.isSplit ? l.closePane : l.closeTab,
      AppShortcut.closeTab.label(l),
      () => guard.closePane(window, tab, pane),
    ),
    menuHint(context, l.terminalMenuHint),
  ];
}

/// A split: two parts and the handle between them, which drags.
class _Layout extends ConsumerWidget {
  const _Layout({required this.tab, required this.node});

  final SessionTab tab;
  final PaneNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = node;
    if (n is Pane) return _PaneFrame(tab: tab, pane: n);
    final split = n as PaneSplit;
    final across = split.axis == Axis.horizontal;
    // Made again when the share changes: the same widget would not be.
    Widget layout() => LayoutBuilder(
      builder: (context, box) {
        final extent = across ? box.maxWidth : box.maxHeight;
        final gap = math.min(Panes.gap, extent);
        final total = extent - gap;
        final a = Panes.minExtent(split.first, split.axis);
        final b = Panes.minExtent(split.second, split.axis);
        // No pane is left too small to use; without room for that, each
        // part gets what it would need, scaled down.
        final (least, most) = total >= a + b
            ? (a / total, math.max(a / total, 1 - b / total))
            : (a / (a + b), a / (a + b));
        split
          ..least = least
          ..most = most;
        // On a whole pixel, so that the borders of both parts are sharp.
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final first = ((total * split.share * dpr).roundToDouble() / dpr).clamp(
          0.0,
          total,
        );
        return Flex(
          direction: split.axis,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: across ? first : null,
              height: across ? null : first,
              child: _Layout(tab: tab, node: split.first),
            ),
            _Divider(
              panes: tab.panes,
              split: split,
              total: total,
              thickness: gap,
            ),
            Expanded(
              child: _Layout(tab: tab, node: split.second),
            ),
          ],
        );
      },
    );
    return ListenableBuilder(
      listenable: tab.panes.sizes,
      builder: (context, _) => layout(),
    );
  }
}

/// The border between two parts: it lights up under the pointer, drags
/// to share the room, and a double click shares it evenly. A screen reader
/// moves it as a slider.
class _Divider extends StatefulWidget {
  const _Divider({
    required this.panes,
    required this.split,
    required this.total,
    required this.thickness,
  });

  final Panes panes;
  final PaneSplit split;
  final double total;
  final double thickness;

  @override
  State<_Divider> createState() => _DividerState();
}

class _DividerState extends State<_Divider> {
  bool _hover = false;

  /// From what is drawn, not from what was asked for: otherwise the first
  /// pixels of a drag would do nothing.
  void _drag(double delta) {
    final split = widget.split;
    if (split.least >= split.most) return;
    widget.panes.resize(
      split,
      (split.share + delta / widget.total).clamp(split.least, split.most),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final more = widget.split.step(0.05);
    final less = widget.split.step(-0.05);
    String percent(double share) => l.percent((share * 100).round());
    return Semantics(
      container: true,
      slider: true,
      label: l.dividerLabel,
      value: percent(widget.split.share),
      increasedValue: more == null ? null : percent(more),
      decreasedValue: less == null ? null : percent(less),
      onIncrease: more == null
          ? null
          : () => widget.panes.resize(widget.split, more),
      onDecrease: less == null
          ? null
          : () => widget.panes.resize(widget.split, less),
      child: _handle(context),
    );
  }

  Widget _handle(BuildContext context) {
    final c = context.ow.colors;
    final across = widget.split.axis == Axis.horizontal;
    // While one is dragged, no other that the pointer crosses.
    final lit = widget.panes.resizing
        ? identical(widget.panes.resizingSplit, widget.split)
        : _hover;
    return Tooltip(
      message: context.l10n.dividerHint,
      child: MouseRegion(
        cursor: across
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          key: ValueKey('pane.divider.${identityHashCode(widget.split)}'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onPanStart: (_) => widget.panes.setResizing(widget.split),
          onPanEnd: (_) => widget.panes.setResizing(null),
          onPanCancel: () => widget.panes.setResizing(null),
          onPanUpdate: (d) => _drag(across ? d.delta.dx : d.delta.dy),
          onDoubleTap: () => widget.panes.equalizeSplit(widget.split),
          child: SizedBox(
            width: across ? widget.thickness : null,
            height: across ? null : widget.thickness,
            child: lit
                ? Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: across ? 2 : null,
                        height: across ? null : 2,
                        decoration: BoxDecoration(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(
                            context.ow.shape.radiusSmall,
                          ),
                        ),
                      ),
                      Container(
                        width: across ? widget.thickness : 34,
                        height: across ? 34 : widget.thickness,
                        decoration: BoxDecoration(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(
                            context.ow.shape.radiusSmall,
                          ),
                        ),
                      ),
                    ],
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// While a divider is dragged: a pane's size, in columns and rows.
class _GridSize extends StatelessWidget {
  const _GridSize({required this.controller});

  final TerminalController controller;

  @override
  Widget build(BuildContext context) {
    final ow = context.ow;
    final c = ow.colors;
    return IgnorePointer(
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: controller.grid,
          builder: (context, grid, _) => Container(
            padding: const EdgeInsets.symmetric(
              horizontal: OwSpace.s5,
              vertical: OwSpace.s1,
            ),
            decoration: BoxDecoration(
              color: c.raised,
              border: Border.all(color: c.outline),
              borderRadius: BorderRadius.circular(context.ow.shape.round),
            ),
            child: Text(
              '${grid.$1} × ${grid.$2}',
              style: monoStyle(context, size: 12, color: c.text),
            ),
          ),
        ),
      ),
    );
  }
}

/// One pane among several: a header saying which host it is, and its
/// terminal. The active one has an accent outline; those that receive a
/// broadcast, a warning one.
class _PaneFrame extends ConsumerWidget {
  const _PaneFrame({required this.tab, required this.pane});

  final SessionTab tab;
  final Pane pane;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final panes = tab.panes;
    final active = identical(panes.active, pane);
    final receives = panes.receives(pane);
    final controller = pane.controller;
    final frame = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: ow.terminal.background,
        borderRadius: BorderRadius.circular(ow.shape.radius),
        border: Border.all(
          color: receives
              ? c.warn
              : active
              ? c.accent
              : c.border,
          width: receives ? 2 : (active ? 1.5 : 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The header drags the pane: to another half, tab or the bar.
          ListenableBuilder(
            listenable: paneTitles(panes),
            builder: (context, header) => WindowDraggable(
              data: PaneDrag(
                tab,
                pane,
                paneNames(panes, (p) => paneTitle(context, p))[pane] ??
                    paneTitle(context, pane),
              ),
              child: header!,
            ),
            child: PaneHeader(tab: tab, pane: pane, active: active),
          ),
          Expanded(
            // A click in the terminal gives it the keyboard; the header's
            // controls do not take it from the pane being typed in.
            child: Listener(
              onPointerDown: (_) =>
                  ref.read(tabsProvider.notifier).focusPaneOf(tab, pane),
              child: controller == null
                  ? PanePicker(tab: tab, pane: pane)
                  : Stack(
                      children: [
                        Positioned.fill(
                          child: PaneContent(
                            controller: controller,
                            active: active,
                            mirrors: () => panes.mirrorsOf(controller),
                            menu: (context) => paneMenu(context, tab, pane),
                            inSplit: () => panes.isSplit,
                          ),
                        ),
                        if (panes.resizing)
                          Positioned.fill(
                            child: _GridSize(controller: controller),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
    return PaneDropTarget(tab: tab, pane: pane, child: frame);
  }
}

/// Across the top of a tab that broadcasts: where typing goes, and the way
/// out. Always visible while it is on.
class _BroadcastBanner extends ConsumerWidget {
  const _BroadcastBanner({required this.tab});

  final SessionTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final panes = tab.panes;
    String says() {
      final names = paneNames(panes, (p) => paneTitle(context, p));
      final receiving = [
        for (final p in panes.leaves)
          if (panes.receives(p)) names[p]!,
      ];
      return l.broadcastBanner(
        receiving.length,
        panes.leaves.length,
        receiving.join(', '),
      );
    }

    final ink = c.onWarn;
    final vigia = Vigia.of(context);
    final compactExit =
        vigia &&
        MediaQuery.sizeOf(context).width /
                MediaQuery.textScalerOf(context).scale(1) <
            640;
    final exitLabel = l.broadcastExit(AppShortcut.broadcast.label(l));
    return Container(
      margin: const EdgeInsets.fromLTRB(OwSpace.s3, OwSpace.s3, OwSpace.s3, 0),
      padding: const EdgeInsets.fromLTRB(
        OwSpace.s6,
        OwSpace.s3,
        OwSpace.s3,
        OwSpace.s3,
      ),
      decoration: BoxDecoration(
        color: c.warn,
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: Row(
        children: [
          Icon(Icons.podcasts, size: OwIcon.normal, color: ink),
          const SizedBox(width: OwSpace.s5),
          Expanded(
            // Read aloud when the panes change, not at each title that a
            // shell sets.
            child: Semantics(
              container: true,
              key: vigia ? const ValueKey('vigia.broadcast.summary') : null,
              liveRegion: true,
              label: says(),
              child: ExcludeSemantics(
                child: ListenableBuilder(
                  listenable: paneTitles(panes),
                  builder: (context, _) => vigia
                      ? VigiaBroadcastLabel(
                          panes: panes,
                          full: says(),
                          color: ink,
                        )
                      : Text(
                          says(),
                          style: TextStyle(
                            color: ink,
                            fontWeight: OwWeight.strong,
                          ),
                        ),
                ),
              ),
            ),
          ),
          if (vigia) ...[
            VigiaAction(
              Glyph.list,
              l.vigiaRecipients,
              key: const ValueKey('vigia.broadcast.recipients'),
              color: ink,
              onPressed: () => showVigiaRecipients(context, tab),
            ),
            const SizedBox(width: OwSpace.s3),
          ],
          TextButton(
            key: const ValueKey('broadcast.exit'),
            onPressed: ref.read(tabsProvider.notifier).toggleBroadcast,
            style: TextButton.styleFrom(
              backgroundColor: ink,
              foregroundColor: c.warn,
            ),
            child: compactExit
                ? Tooltip(
                    message: exitLabel,
                    child: Text(l.vigiaLeaveBroadcast),
                  )
                : Text(exitLabel),
          ),
        ],
      ),
    );
  }
}

/// One session's terminal and whatever its connection needs to say over
/// it (a question, progress, a failure, a reconnection).
class PaneContent extends ConsumerWidget {
  const PaneContent({
    super.key,
    required this.controller,
    required this.active,
    this.inset = false,
    this.tight = false,
    this.mirrors,
    this.menu,
    this.inSplit,
  });

  final TerminalController controller;

  /// What the terminal's right-click menu adds for its pane.
  final List<PopupMenuEntry<VoidCallback>> Function(BuildContext)? menu;

  /// Has the keyboard.
  final bool active;

  /// Alone in its tab: with the theme's terminal card, when it has one.
  final bool inset;

  /// A few lines of height: the card gives them its margins.
  final bool tight;

  /// Other panes that get what is typed here (broadcast).
  final List<TerminalController> Function()? mirrors;

  /// It shares its tab with others; null, it is alone.
  final bool Function()? inSplit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final hostId = controller.hostId;
    // Its group's mark (or its own): a line across the top and its name
    // in the corner, so as not to type into the wrong server.
    final env = hostId == null
        ? null
        : ref.watch(
            libraryProvider.select((lib) => lib.host(hostId)?.environment),
          );
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final prompt = c.prompts.isEmpty ? null : c.prompts.first;
        final failed =
            c.phase == Phase.closed &&
            (c.closed?.failure != null ||
                Vigia.of(context) && (c.cancelled || c.error != null));
        final lost = prompt == null && c.phase == Phase.reconnecting;
        // Folded to read the terminal under it. A question unfolds it.
        final folded = lost && c.cutFolded;
        // Over a terminal that has nothing to show yet, or whose connection
        // is coming back.
        final Widget? card = prompt != null
            ? PromptCard(
                key: ObjectKey(prompt),
                controller: c,
                prompt: prompt,
                active: active,
              )
            : folded
            ? null
            : lost
            ? ReconnectCard(
                controller: c,
                logId: c.logGoesOn ? c.logId : null,
                onFold: () => c.foldCut(true),
              )
            : c.everConnected
            ? null
            : c.phase == Phase.connecting && !c.isLocal
            ? ConnectingCard(controller: c, wolf: inset)
            : failed
            ? FailureCard(controller: c)
            : null;
        final stalled =
            c.stalledSince != null &&
            card == null &&
            (c.phase == Phase.connected || c.phase == Phase.running);
        // The desktop header holds the mark clear of the terminal cells.
        final chip =
            env != null && card == null && !c.findOpen && !Vigia.of(context);
        // What goes in the top right corner goes under the mark.
        final overlayFind = c.findOpen && !Vigia.of(context);
        final corner = (overlayFind ? 56.0 : 12.0) + (chip ? 30 : 0);
        Widget terminal = Stack(
          children: [
            Positioned.fill(
              child: TerminalPane(
                // One pane per session: its focus and input method stay
                // with it.
                key: ObjectKey(c),
                controller: c,
                // On a phone, folding is to read: its keyboard would
                // cover what there is.
                autofocus:
                    active &&
                    card == null &&
                    !c.findOpen &&
                    !(folded && touchFirst),
                mirrors: mirrors,
                paneMenu: menu,
                inSplit: inSplit,
              ),
            ),
            Positioned.fill(child: BellFlash(controller: c)),
            InputLostNotice(controller: c),
            if (env != null && !(Vigia.of(context) && inset))
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 2,
                child: ColoredBox(color: envColors(ow.colors, env.color).fg),
              ),
            if (chip)
              Positioned(
                key: const ValueKey('pane.environment'),
                top: 8,
                right: 12,
                child: IgnorePointer(child: EnvChip(env, big: true)),
              ),
            if (overlayFind && card == null)
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                // Only the bar takes the pointer, not the room beside it.
                child: Align(
                  alignment: Alignment.topRight,
                  child: FindBar(controller: c),
                ),
              ),
            // The words are in the status line, or in the pane's header.
            if (stalled)
              const Positioned(top: 0, left: 0, right: 0, child: StalledBar()),
            if (card == null && !folded)
              Positioned(
                top: corner,
                left: 14,
                right: 14,
                child: Align(
                  alignment: Alignment.topRight,
                  child: BackToast(controller: c),
                ),
              ),
            if (folded)
              Positioned(
                top: corner,
                left: 14,
                right: 14,
                // Only the pill takes the pointer, not the room beside it.
                child: Align(
                  alignment: Alignment.topRight,
                  child: ReconnectPill(
                    controller: c,
                    onUnfold: () => c.foldCut(false),
                  ),
                ),
              ),
            if (card != null)
              Positioned.fill(
                // A quick connection (a few ms on a local network) never
                // shows its card: only past 400 ms.
                child: Delayed(
                  // By value: the record is another one in each build, and
                  // with it the card would lose what is typed in it.
                  key: ValueKey((c, card.runtimeType)),
                  delay: card is ConnectingCard
                      ? OwMotion.showAfter
                      : Duration.zero,
                  child: OverPane(child: card),
                ),
              ),
          ],
        );
        if (inset && ow.shape.insetTerminal) {
          // A card on the page, with room around the text.
          terminal = Container(
            // Zero, not null: without them the terminal would be another
            // one, and the keyboard would go.
            margin: tight
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(
                    OwSpace.s2,
                    OwSpace.s3,
                    OwSpace.s6,
                    0,
                  ),
            padding: tight
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(
                    OwSpace.s6,
                    OwSpace.s5,
                    OwSpace.s3,
                    OwSpace.s3,
                  ),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: ow.terminal.background,
              borderRadius: tight
                  ? null
                  : BorderRadius.circular(ow.shape.radiusLarge),
              border: tight ? null : Border.all(color: ow.colors.border),
              boxShadow: tight ? null : OwElevation.card(ow.colors),
            ),
            child: terminal,
          );
        }
        // Tab goes from the terminal to its own card or pill first.
        return FocusTraversalGroup(child: terminal);
      },
    );
  }
}
