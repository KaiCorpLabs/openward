import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerScrollEvent,
        PointerSignalEvent,
        kMiddleMouseButton,
        kPrimaryMouseButton,
        kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/address.dart' show hostAndPort;
import '../core/library.dart';
import '../hosts/status.dart' show hostStatusText, tabStatus;
import '../l10n/l10n.dart';
import '../logs/log_viewer.dart';
import '../sftp/queue_view.dart';
import '../terminal/controller.dart';
import '../src/rust/api/vault.dart' show EnvironmentView;
import '../ui/confirm.dart';
import '../ui/double_click.dart';
import '../ui/environment.dart';
import '../ui/tokens.dart';
import '../core/visible_text.dart';
import '../ui/vigia.dart';
import 'session_navigation.dart' show desktopStatus, connectionStateLabel;
import '../ui/vigia_controls.dart';
import '../window/vigia_chrome.dart';
import '../ui/widgets.dart';
import '../window/chrome.dart';
import '../window/shortcut_table.dart';
import '../window/shortcuts.dart' show withKeys;
import '../workspaces/workspaces_page.dart';
import 'close_guard.dart' as guard;
import 'drag.dart';
import 'messages.dart' show viaText;
import 'tabs.dart';
import 'titles.dart';

/// The row of tabs at the top of the window: click to bring to front, drag
/// to reorder (or onto a terminal, to split it), double-click to rename,
/// right-click for a menu, middle-click or × to close; the wheel goes
/// through those that do not fit. Panes and hosts dropped on it get a tab of
/// their own. Its empty part moves the window, as a title bar does.
class TabStrip extends ConsumerWidget {
  const TabStrip({super.key, this.leading});

  /// Before the tabs: room for the window buttons and a button that opens
  /// the sidebar, when the sidebar does not hold them.
  final Widget? leading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tabsProvider);
    final tabs = ref.read(tabsProvider.notifier);
    final ow = context.ow;
    final l = context.l10n;
    final style = ow.shape.tabs;
    final vigia = Vigia.of(context);
    // Folder tabs sit on the line under the bar; blocks fill the bar; pills
    // and segments float in the middle of it.
    final (
      double height,
      double gap,
      CrossAxisAlignment align,
    ) = switch (style) {
      TabStyle.folder => (33, 2, CrossAxisAlignment.end),
      TabStyle.pill => (30, 6, CrossAxisAlignment.center),
      TabStyle.block => (topBarHeight - 1, 0, CrossAxisAlignment.start),
      TabStyle.segment => (vigia ? 32 : 28, 4, CrossAxisAlignment.center),
    };
    // The bar keeps its height (the window's buttons sit in it on macOS):
    // its text grows only so far.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Container(
        height: topBarHeight,
        decoration: BoxDecoration(
          color: ow.colors.window,
          border: style == TabStyle.pill
              ? null
              : Border(bottom: BorderSide(color: ow.colors.border)),
        ),
        padding: EdgeInsets.only(
          left: style == TabStyle.block ? 0 : OwSpace.s3,
        ),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final compact = bounds.maxWidth < 760;
            final index = vigia && state.tabs.length >= (compact ? 2 : 4);
            return Row(
              crossAxisAlignment: vigia ? CrossAxisAlignment.center : align,
              children: [
                ?leading,
                if (vigia && bounds.maxWidth >= 265)
                  VigiaStartTab(
                    compact: compact,
                    active: state.current == null,
                  ),
                // The tabs take what they need (scrolling past that); all the
                // rest of the bar is empty, after the + button.
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => Row(
                      crossAxisAlignment: align,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(
                              0,
                              box.maxWidth -
                                  (vigia && compact
                                      ? (index ? 100 : 70)
                                      : _emptyAtLeast),
                            ),
                          ),
                          child: SizedBox(
                            height: height,
                            child: _TabRow(state: state, gap: gap),
                          ),
                        ),
                        // Somewhere to go: the hosts, where the local terminal
                        // is too.
                        Padding(
                          padding: EdgeInsets.only(
                            left: OwSpace.s1,
                            bottom: style == TabStyle.folder ? OwSpace.s1 : 0,
                            top: style == TabStyle.block ? OwSpace.s2 : 0,
                          ),
                          child: IconButton(
                            key: const ValueKey('tabs.new'),
                            tooltip: withKeys(
                              l.openHosts,
                              AppShortcut.hosts.label(l),
                            ),
                            icon: vigia
                                ? VigiaIcon(
                                    Glyph.plus,
                                    semanticLabel: l.openHosts,
                                  )
                                : const Icon(Icons.add, size: 16),
                            onPressed: () => tabs.openPage(PageKind.hosts),
                          ),
                        ),
                        if (index && box.maxWidth >= 100)
                          VigiaMenu<OpenTab>(
                            key: const ValueKey('vigia.tabList'),
                            icon: Glyph.chevronDown,
                            size: OwSpace.s16,
                            tooltip: l.paneOpenTabs,
                            outlined: false,
                            items: (context) => [
                              for (final (position, tab) in state.tabs.indexed)
                                PopupMenuItem(
                                  key: ValueKey('vigia.tabChoice.$position'),
                                  value: tab,
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: OwSpace.s14,
                                        child: Text(
                                          '${position + 1}',
                                          style: monoStyle(
                                            context,
                                            color: ow.colors.textSubtle,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(tabTitle(context, tab)),
                                      ),
                                      if (identical(tab, state.current))
                                        VigiaIcon(
                                          Glyph.check,
                                          color: ow.colors.accentText,
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                            onSelected: (target) {
                              // The order may change while the popup is open.
                              final live = ref
                                  .read(tabsProvider)
                                  .tabs
                                  .indexOf(target);
                              if (live != -1) tabs.select(live);
                            },
                          ),
                        // Empty, it moves the window; while something is
                        // dragged, it takes it as a tab of its own.
                        const Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _NewTabDrop(child: WindowDragArea()),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TransferIndicator(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (vigia && bounds.maxWidth >= 220)
                  VigiaWindowActions(compact: compact),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Asks for a name for the tab at `index`. It is that of its active pane's
/// session: a page has none, nor a pane that still asks what to open.
Future<void> renameTab(BuildContext context, int index) async {
  final app = ProviderScope.containerOf(context, listen: false);
  final tab = app.read(tabsProvider).tabs.elementAtOrNull(index);
  final c = tab is SessionTab ? tab.controller : null;
  if (c == null) return;
  final l = context.l10n;
  final name = await askText(
    context,
    title: l.renameTabTitle,
    action: l.rename,
    initial: c.displayTitle,
    help: l.renameTabHelp,
  );
  if (name == null) return;
  // For the session it was asked about: another pane may be active by now.
  app.read(tabsProvider.notifier).renameSession(c, name);
}

/// The tabs, each draggable, and where something dragged over them would
/// land: a line in the gap.
class _TabRow extends ConsumerStatefulWidget {
  const _TabRow({required this.state, required this.gap});

  final TabsState state;
  final double gap;

  @override
  ConsumerState<_TabRow> createState() => _TabRowState();
}

class _TabRowState extends ConsumerState<_TabRow> {
  final Map<OpenTab, GlobalKey> _keys = {};
  final GlobalKey _row = GlobalKey();

  /// The gap something dragged would land in: 0 is before the first tab.
  int? _over;

  /// The tab in front before a press brought another: while that one is
  /// dragged, this one stays in view, to drop it on.
  OpenTab? _before;

  final _scroll = ScrollController();

  /// Whether there are more tabs out of view, before and after.
  final _more = ValueNotifier((false, false));

  /// The width of the view, the last time it was laid out.
  double? _width;

  /// The tab that a press brought to the front.
  OpenTab? _pressed;

  /// The one that a drag brought back to the front: the bar stays as it is
  /// under what is dragged.
  OpenTab? _kept;

  /// The tab in front has yet to come into view: a press brought it, and it
  /// waits for a second one.
  bool _waiting = false;
  Timer? _soon;

  /// A button, or a finger, is down on the bar.
  bool _held = false;

  @override
  void didUpdateWidget(_TabRow old) {
    super.didUpdateWidget(old);
    final pressed = _pressed;
    final kept = _kept;
    _pressed = _kept = null;
    final now = widget.state.current;
    if (identical(now, old.state.current)) {
      // One before it that goes takes it along: if it was in view, it stays.
      // What is laid out is still as it was before.
      if (!_waiting &&
          !identical(widget.state.tabs, old.state.tabs) &&
          _inView(now)) {
        _revealNext();
      }
      return;
    }
    _stopWaiting();
    if (now == null || identical(now, kept)) return;
    if (identical(now, pressed)) {
      // Not under the pointer: the second click of a double one would fall
      // on its ×.
      _waiting = true;
      _wait();
    } else {
      _revealNext();
    }
  }

  /// Brings the tab in front into view once there is no time left for a
  /// second click, which counts from letting go of the first.
  void _wait() {
    _soon?.cancel();
    if (!_waiting || _held) return;
    _soon = Timer(DoubleClicks.time, () {
      _waiting = false;
      _reveal();
    });
  }

  void _stopWaiting() {
    _waiting = false;
    _soon?.cancel();
  }

  void _down(PointerDownEvent _) {
    _held = true;
    _soon?.cancel();
  }

  void _up(PointerEvent _) {
    // For a later press on a ×, which brings no tab.
    _before = null;
    _held = false;
    _wait();
  }

  /// Once it is laid out: it may be new, or elsewhere.
  void _revealNext() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());

  @override
  void dispose() {
    // What was pressed may be let go later.
    _stopWaiting();
    _scroll.dispose();
    _more.dispose();
    super.dispose();
  }

  /// Whether any of `t` is in view, as last laid out.
  bool _inView(OpenTab? t) {
    final tab = _keys[t]?.currentContext?.findRenderObject();
    if (tab == null) return false;
    final view = RenderAbstractViewport.of(tab);
    final at = _scroll.position;
    final width = at.viewportDimension;
    return view.getOffsetToReveal(tab, 0).offset < at.pixels + width &&
        view.getOffsetToReveal(tab, 1).offset + width > at.pixels;
  }

  /// Brings the tab in front into view, as little as it takes, clear of
  /// where the bar fades out.
  void _reveal() {
    if (!mounted) return;
    final tab = _keys[widget.state.current]?.currentContext?.findRenderObject();
    if (tab == null) return;
    final view = RenderAbstractViewport.of(tab);
    final most = view.getOffsetToReveal(tab, 0).offset - _fade;
    final least = view.getOffsetToReveal(tab, 1).offset + _fade;
    final at = _scroll.position;
    // With no room for all of it, its start.
    final to = (least < most ? at.pixels.clamp(least, most) : most).clamp(
      at.minScrollExtent,
      at.maxScrollExtent,
    );
    if (to != at.pixels) at.jumpTo(to);
  }

  bool _onScroll(Notification n) {
    final ScrollMetrics at;
    switch (n) {
      case ScrollMetricsNotification(:final metrics):
        at = metrics;
      case ScrollUpdateNotification(:final metrics):
        at = metrics;
        // The user is already moving it.
        _stopWaiting();
      default:
        return false;
    }
    _more.value = (at.extentBefore > 0.5, at.extentAfter > 0.5);
    // Also the first time, and when the window or the sidebar change.
    if (at.viewportDimension != _width) {
      _width = at.viewportDimension;
      _reveal();
    }
    return false;
  }

  /// A mouse's wheel only goes up and down.
  void _onWheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final by = e.scrollDelta;
    if (by.dx != 0 || by.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(
      e,
      (_) => _scroll.position.pointerScroll(by.dy),
    );
  }

  /// Runs `f` with where `t` is now, if it is still open: others may have
  /// closed or moved since it was drawn.
  void _at(OpenTab t, void Function(int index) f) {
    final index = ref.read(tabsProvider).tabs.indexOf(t);
    if (index >= 0) f(index);
  }

  void _press(OpenTab t) {
    _before = ref.read(tabsProvider).current;
    _pressed = t;
    _at(t, ref.read(tabsProvider.notifier).select);
  }

  void _dragged(OpenTab t) {
    _stopWaiting();
    final before = _before;
    if (before == null || identical(before, t)) return;
    _at(before, (i) {
      _kept = before;
      ref.read(tabsProvider.notifier).select(i);
    });
  }

  GlobalKey _key(OpenTab t) => _keys.putIfAbsent(t, GlobalKey.new);

  /// The gap nearest to a point of the screen.
  int _gapAt(Offset global) {
    final tabs = widget.state.tabs;
    for (var i = 0; i < tabs.length; i++) {
      final box = _keys[tabs[i]]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final center = box.localToGlobal(box.size.center(Offset.zero));
      if (global.dx < center.dx) return i;
    }
    return tabs.length;
  }

  /// Where the line of a gap goes, from the left of the row.
  double? _lineAt(int gap) {
    final tabs = widget.state.tabs;
    final row = _row.currentContext?.findRenderObject();
    if (row is! RenderBox || tabs.isEmpty) return null;
    final at = gap < tabs.length ? tabs[gap] : tabs.last;
    final box = _keys[at]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final edge = gap < tabs.length
        ? Offset.zero
        : Offset(box.size.width - widget.gap, 0);
    // That of a tab half out of view, at the edge.
    final x = row.globalToLocal(box.localToGlobal(edge)).dx;
    return x.clamp(0.0, row.size.width);
  }

  void _drop(WindowDrag d) {
    final gap = _over;
    setState(() => _over = null);
    if (gap == null || dragCancelled.value) return;
    final tabs = ref.read(tabsProvider.notifier);
    switch (d) {
      case TabDrag(:final tab):
        final from = widget.state.tabs.indexOf(tab);
        if (from >= 0) tabs.moveToGap(from, gap);
        // Reordered, it comes to the front, as in a browser.
        final now = ref.read(tabsProvider).tabs.indexOf(tab);
        if (now >= 0) tabs.select(now);
      case PaneDrag(:final tab, :final pane):
        tabs.detachPane(tab, pane, gap);
      case HostDrag(:final host):
        tabs.openHostAt(host, gap);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final c = context.ow.colors;
    _keys.removeWhere((t, _) => !state.tabs.contains(t));
    return DragTarget<WindowDrag>(
      onMove: (d) {
        final gap = _gapAt(d.offset);
        if (gap != _over) setState(() => _over = gap);
      },
      onLeave: (_) => setState(() => _over = null),
      onAcceptWithDetails: (d) => _drop(d.data),
      builder: (context, candidates, _) {
        final line = _over == null || candidates.isEmpty
            ? null
            : _lineAt(_over!);
        return Stack(
          key: _row,
          clipBehavior: Clip.none,
          children: [
            NotificationListener<Notification>(
              onNotification: _onScroll,
              child: Listener(
                onPointerSignal: _onWheel,
                onPointerDown: _down,
                onPointerUp: _up,
                onPointerCancel: _up,
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, t) in state.tabs.indexed)
                        WindowDraggable(
                          key: ObjectKey(t),
                          data: TabDrag(t, tabTitle(context, t)),
                          onStarted: () => _dragged(t),
                          child: Padding(
                            key: _key(t),
                            padding: EdgeInsets.only(right: widget.gap),
                            child: _Tab(
                              tab: t,
                              active: i == state.active,
                              onSelect: () => _press(t),
                              onActivate: () => _at(
                                t,
                                ref.read(tabsProvider.notifier).select,
                              ),
                              onClose: () => guard.closeTabs(context, [t]),
                              onRename: () =>
                                  _at(t, (i) => renameTab(context, i)),
                              onMenu: (at) => _menu(context, t, at),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            for (final after in const [false, true])
              _MoreTabs(more: _more, after: after),
            if (line != null)
              ValueListenableBuilder(
                valueListenable: dragCancelled,
                builder: (context, cancelled, _) => cancelled
                    ? const SizedBox.shrink()
                    : Positioned(
                        left: line - 2,
                        top: 4,
                        bottom: 4,
                        child: IgnorePointer(
                          child: Container(
                            width: 3,
                            decoration: BoxDecoration(
                              color: c.accent,
                              borderRadius: BorderRadius.circular(
                                context.ow.shape.radiusSmall,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
          ],
        );
      },
    );
  }

  /// Right-click on a tab: what can be done with it, and that it drags.
  Future<void> _menu(BuildContext context, OpenTab tab, Offset at) async {
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    // What is picked is for this tab, wherever it is by then.
    VoidCallback here(void Function(int index) f) =>
        () => _at(tab, f);
    void split(int index, Axis axis) {
      tabs.select(index);
      tabs.split(axis);
    }

    final several = tab is SessionTab && tab.panes.isSplit;
    final vigia = Vigia.of(context);
    final current = identical(widget.state.current, tab);
    final focus = several ? tab.panes.active : null;
    final many = widget.state.tabs.length > 1;
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        if (tab is SessionTab) ...[
          if (tab.controller != null)
            menuItem(
              context,
              l.renameTab,
              '',
              here((i) => renameTab(context, i)),
            ),
          menuItem(context, l.duplicateTab, '', here(tabs.duplicate)),
          const PopupMenuDivider(),
          menuItem(
            context,
            l.splitRight,
            AppShortcut.splitRight.label(l),
            here((i) => split(i, Axis.horizontal)),
          ),
          menuItem(
            context,
            l.splitDown,
            AppShortcut.splitDown.label(l),
            here((i) => split(i, Axis.vertical)),
          ),
          if (several)
            menuItem(context, l.separatePanes, '', here(tabs.separate)),
          const PopupMenuDivider(),
        ],
        if (vigia && several)
          menuItem(
            context,
            l.closePane,
            current ? AppShortcut.closeTab.label(l) : '',
            here((_) => guard.closePane(context, tab, focus!)),
          ),
        menuItem(
          context,
          vigia && several
              ? l.vigiaCloseGroup(tab.panes.leaves.length)
              : l.closeTab,
          vigia && (several || !current) ? '' : AppShortcut.closeTab.label(l),
          here((i) => guard.closeTab(context, i)),
        ),
        if (many)
          menuItem(
            context,
            l.closeOtherTabs,
            '',
            here((i) => guard.closeOtherTabs(context, i)),
          ),
        if (tabs.canReopen)
          menuItem(
            context,
            vigia ? l.vigiaReopenLayout : l.reopenTab,
            AppShortcut.reopenTab.label(l),
            tabs.reopen,
          ),
        const PopupMenuDivider(),
        menuItem(
          context,
          l.saveOpenTabs,
          '',
          () => saveWorkspaceDialog(context, ref),
        ),
        menuHint(context, l.tabMenuHint),
      ],
    );
    if (mounted) action?.call();
  }
}

/// How wide the end of the bar that fades out is.
const double _fade = OwSpace.s8;

/// The bar fades out where there are more tabs than it shows.
class _MoreTabs extends StatelessWidget {
  const _MoreTabs({required this.more, required this.after});

  /// Before and after what is in view.
  final ValueNotifier<(bool, bool)> more;
  final bool after;

  @override
  Widget build(BuildContext context) {
    final bar = context.ow.colors.window;
    return Positioned(
      left: after ? null : 0,
      right: after ? 0 : null,
      top: 0,
      bottom: 0,
      width: Vigia.of(context) ? OwSpace.s14 : _fade,
      child: IgnorePointer(
        child: ValueListenableBuilder(
          valueListenable: more,
          builder: (context, more, _) => (after ? more.$2 : more.$1)
              ? DecoratedBox(
                  key: ValueKey(after ? 'tabs.moreAfter' : 'tabs.moreBefore'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: after
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      end: after ? Alignment.centerLeft : Alignment.centerRight,
                      colors: [bar, bar.withValues(alpha: 0)],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// Room the bar keeps after the tabs: the + button and somewhere empty to
/// move the window from, or to drop on.
const double _emptyAtLeast = 140;

/// The bar's empty part, while something is dragged: dropped there, it
/// becomes a tab of its own, at the end.
class _NewTabDrop extends ConsumerWidget {
  const _NewTabDrop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    return DragTarget<WindowDrag>(
      onWillAcceptWithDetails: (d) => switch (d.data) {
        PaneDrag() || HostDrag() => true,
        TabDrag(:final tab) => !identical(
          ref.read(tabsProvider).tabs.lastOrNull,
          tab,
        ),
      },
      onAcceptWithDetails: (d) {
        if (dragCancelled.value) return;
        final end = ref.read(tabsProvider).tabs.length;
        switch (d.data) {
          case PaneDrag(:final tab, :final pane):
            tabs.detachPane(tab, pane, end);
          case HostDrag(:final host):
            tabs.openHost(host);
          case TabDrag(:final tab):
            final from = ref.read(tabsProvider).tabs.indexOf(tab);
            if (from >= 0) tabs.moveToGap(from, end);
        }
      },
      builder: (context, candidates, _) {
        final over = candidates.whereType<WindowDrag>().firstOrNull;
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            if (over != null)
              ValueListenableBuilder(
                valueListenable: dragCancelled,
                builder: (context, cancelled, _) => cancelled
                    ? const SizedBox.shrink()
                    : IgnorePointer(
                        child: Container(
                          key: const ValueKey('tabs.newTabDrop'),
                          margin: const EdgeInsets.fromLTRB(
                            OwSpace.s3,
                            OwSpace.s2,
                            OwSpace.s3,
                            OwSpace.s2,
                          ),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(
                            horizontal: OwSpace.s4,
                          ),
                          decoration: BoxDecoration(
                            color: c.accentSoft.withValues(alpha: 0.6),
                            border: Border.all(color: c.accent, width: 1.5),
                            borderRadius: BorderRadius.circular(
                              ow.shape.radius,
                            ),
                          ),
                          child: Text(
                            switch (over) {
                              PaneDrag() => l.dropNewTab(over.label),
                              HostDrag() => l.dropHostNewTab(over.label),
                              TabDrag() => l.dropTabLast(over.label),
                            },
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.accentText,
                              fontSize: OwText.small,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
              ),
          ],
        );
      },
    );
  }
}

/// A row of a context menu: what it does, and its shortcut.
PopupMenuItem<VoidCallback> menuItem(
  BuildContext context,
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

/// The last line of a menu: a note, not an action.
PopupMenuItem<VoidCallback> menuHint(BuildContext context, String text) {
  final c = context.ow.colors;
  return PopupMenuItem(
    enabled: false,
    height: 40,
    child: SizedBox(
      width: 260,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: OwSpace.hair),
            child: Icon(Icons.open_with, size: 13, color: c.textSubtle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: OwText.small,
                color: c.textSubtle,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Tab extends ConsumerWidget {
  const _Tab({
    required this.tab,
    required this.active,
    required this.onSelect,
    required this.onActivate,
    required this.onClose,
    required this.onRename,
    required this.onMenu,
  });

  final OpenTab tab;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onActivate;
  final VoidCallback onClose;
  final VoidCallback onRename;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Of the hosts, only how those of its panes are marked: one that
    // changes elsewhere is nothing to it.
    ref.watch(
      libraryProvider.select(
        (l) => Object.hashAll([
          for (final id in _hostIds) l.host(id)?.environment,
        ]),
      ),
    );
    // Its title is the recording's.
    if (tab case PageTab(page: PageKind.log)) ref.watch(logViewerProvider);
    // Read as it is drawn: another pane comes to the front without this
    // being built again.
    EnvironmentView? env(String? hostId) => hostId == null
        ? null
        : ref.read(libraryProvider).host(hostId)?.environment;
    return switch (tab) {
      SessionTab(:final panes) => ListenableBuilder(
        listenable: Listenable.merge([panes, ...panes.controllers]),
        builder: (context, _) {
          final all = panes.controllers.toList();
          // The active pane's session; the first while it asks what to open.
          final shown = panes.active.controller ?? all.firstOrNull;
          final c = context.ow.colors;
          final style = context.ow.shape.tabs;
          final ink = active ? _activeInk(c, style) : null;
          final desktop = Vigia.of(context);
          final status = shown == null
              ? null
              : desktop
              ? desktopStatus(shown)
              : tabStatus(shown);
          final label = status == null
              ? null
              : desktop
              ? connectionStateLabel(context.l10n, shown!)
              : hostStatusText(context.l10n, status);
          return _frame(
            context,
            hint: shown == null ? null : _hint(context, shown),
            status: label,
            leading: panes.broadcast
                ? Icon(Icons.podcasts, size: OwIcon.small, color: ink ?? c.warn)
                : status == null
                ? const SizedBox(width: OwSpace.s4)
                // Split: the panes' glyph, in the colour of how it is doing.
                : panes.isSplit
                ? _said(
                    label!,
                    Icon(
                      Icons.vertical_split_outlined,
                      size: OwIcon.small,
                      color: ink ?? _statusInk(c, status),
                    ),
                  )
                : _said(
                    label!,
                    StatusDot(
                      status,
                      size: 7,
                      // On an accent block or inverted pill, accent would not
                      // show.
                      onAccent: ink,
                    ),
                  ),
            title: tabTitle(context, tab),
            env: env(shown?.hostId),
            waiting: all.any((s) => s.prompts.isNotEmpty),
            bell: all.any((s) => s.bellUnseen),
            onRename: onRename,
          );
        },
      ),
      SftpTab(:final controller) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = context.ow.colors;
          final desktop = Vigia.of(context);
          final status = desktop
              ? desktopStatus(controller)
              : tabStatus(controller);
          final label = desktop
              ? connectionStateLabel(context.l10n, controller)
              : hostStatusText(context.l10n, status);
          return _frame(
            context,
            status: label,
            leading: _said(
              label,
              Icon(
                Icons.folder_outlined,
                size: OwIcon.small,
                color:
                    (active ? _activeInk(c, context.ow.shape.tabs) : null) ??
                    _statusInk(c, status),
              ),
            ),
            title: context.l10n.sftpTabTitle(controller.label),
            env: env(controller.hostId),
            waiting: controller.prompts.isNotEmpty,
          );
        },
      ),
      PageTab(:final page) => _frame(
        context,
        leading: Icon(pageIcon(page), size: 14),
        title: tabTitle(context, tab),
      ),
    };
  }

  /// How what a tab's mark is of is doing, in its colour.
  static Color _statusInk(OwColors c, Status status) => switch (status) {
    Status.connected => c.accent,
    Status.connecting || Status.warning => c.warn,
    Status.failed => c.danger,
    Status.idle => c.textMuted,
  };

  /// A tab's mark, with its words under the pointer: its label says them to
  /// a screen reader.
  static Widget _said(String label, Widget mark) =>
      Tooltip(message: label, excludeFromSemantics: true, child: mark);

  /// The saved hosts it goes to, as it is now.
  Iterable<String> get _hostIds => switch (tab) {
    SessionTab(:final panes) => panes.controllers.map((c) => c.hostId).nonNulls,
    SftpTab(:final controller) => [?controller.hostId],
    PageTab() => const [],
  };

  /// What the tab's hover says about a session: where it goes and how
  /// fast it answers.
  static String? _hint(BuildContext context, TerminalController c) {
    final l = context.l10n;
    final k = c.connected;
    if (k == null || c.phase != Phase.connected) return null;
    final rtt = c.rttMs;
    final usual = c.usualRttMs;
    return [
      c.displayTitle,
      [hostAndPort(k.host, k.port), ?viaText(l, c)].join(' · '),
      if (c.stalledSince != null)
        l.statusNotAnswering
      else if (rtt != null)
        c.rttHigh && usual != null && usual > 0
            ? l.latencyHigh(rtt, (rtt / usual).round())
            : l.milliseconds(rtt),
    ].join('\n');
  }

  Widget _frame(
    BuildContext context, {
    required Widget leading,
    required String title,
    EnvironmentView? env,
    String? hint,
    String? status,
    bool waiting = false,
    bool bell = false,
    VoidCallback? onRename,
  }) {
    final ow = context.ow;
    final c = ow.colors;
    final l = context.l10n;
    final style = ow.shape.tabs;
    final ink = active ? _activeInk(c, style) : null;
    final fg = ink ?? (active || style == TabStyle.pill ? c.text : c.textMuted);
    final vigia = Vigia.of(context);
    final decoration = switch (style) {
      TabStyle.pill => BoxDecoration(
        color: active ? c.primary : c.raised,
        borderRadius: BorderRadius.circular(context.ow.shape.round),
        border: active ? null : Border.all(color: c.border),
      ),
      TabStyle.block => BoxDecoration(
        color: active ? c.accent : Colors.transparent,
        border: Border(right: BorderSide(color: c.border)),
      ),
      TabStyle.segment => BoxDecoration(
        color: active ? (vigia ? c.raised : c.selected) : Colors.transparent,
        border: vigia && active ? Border.all(color: c.outline) : null,
        borderRadius: BorderRadius.circular(ow.shape.radius),
      ),
      TabStyle.folder => BoxDecoration(
        color: active ? c.surface : Colors.transparent,
        borderRadius: BorderRadius.vertical(top: Radius.circular(ow.shape.tab)),
        border: active
            ? Border(
                top: BorderSide(color: c.border),
                left: BorderSide(color: c.border),
                right: BorderSide(color: c.border),
              )
            : null,
      ),
    };
    final closeLabel = !vigia
        ? l.closeTab
        : switch (this.tab) {
            SessionTab(:final panes) when panes.isSplit => l.vigiaWholeTabNamed(
              visibleName(title),
              panes.leaves.length,
            ),
            _ => l.vigiaCloseTabNamed(visibleName(title)),
          };
    // A press on the × only closes: this hears of it before the tab does.
    var onCross = false;
    Widget tab = _Hover(
      builder: (hovered) => Semantics(
        selected: active,
        button: true,
        label: [
          title,
          if (env != null) shownEnv(l, env).name,
          ?status,
        ].join(', '),
        // The pointer goes by press, not tap: say what a tap does.
        onTap: onActivate,
        child: Listener(
          // At once on press, without waiting to tell a click from a double
          // click; middle click closes, as in browsers.
          onPointerDown: (e) {
            final cross = onCross;
            onCross = false;
            if (e.buttons == kPrimaryMouseButton && !cross) onSelect();
            if (e.buttons == kMiddleMouseButton) onClose();
            if (e.buttons == kSecondaryMouseButton) onMenu(e.position);
          },
          child: Container(
            constraints: const BoxConstraints(minWidth: 96, maxWidth: 220),
            padding: const EdgeInsets.only(right: OwSpace.s1),
            decoration: decoration,
            child: IconTheme.merge(
              data: IconThemeData(color: fg),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Without the ×: waiting for a second click, it would be
                  // slow to close, and two quick ones would rename.
                  Flexible(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: onRename,
                      child: Padding(
                        padding: const EdgeInsets.only(left: OwSpace.s6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            leading,
                            const SizedBox(width: 8),
                            if (bell)
                              Padding(
                                padding: const EdgeInsets.only(
                                  right: OwSpace.s2,
                                ),
                                child: Tooltip(
                                  message: l.bellRang,
                                  child: Icon(
                                    Icons.notifications_active_outlined,
                                    size: OwIcon.small,
                                    color: ink ?? c.warn,
                                  ),
                                ),
                              ),
                            if (waiting)
                              Padding(
                                padding: const EdgeInsets.only(
                                  right: OwSpace.s2,
                                ),
                                child: Tooltip(
                                  message: l.waitingForYou,
                                  child: Icon(
                                    Icons.help_outline,
                                    size: OwIcon.small,
                                    color: ink ?? c.warn,
                                  ),
                                ),
                              ),
                            Flexible(
                              child: ExcludeSemantics(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: OwText.body,
                                    color: fg,
                                    fontWeight: active
                                        ? FontWeight.w500
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                            ),
                            if (env != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: OwSpace.s3,
                                ),
                                child: ExcludeSemantics(
                                  child: vigia
                                      ? EnvironmentName(
                                          env,
                                          plain: true,
                                          compact: true,
                                          background: decoration.color?.a == 1
                                              ? decoration.color
                                              : c.window,
                                        )
                                      : EnvChip(env),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // On the active tab, and on the others under the pointer;
                  // its room always kept, so the tabs do not move.
                  Center(
                    widthFactor: 1,
                    child: Visibility(
                      visible: vigia || active || hovered,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      // Inside: while it is not seen, a press there is on
                      // the tab.
                      child: Listener(
                        onPointerDown: (_) => onCross = true,
                        child: IconButton(
                          key: vigia
                              ? ValueKey(('vigia.closeTab', this.tab))
                              : null,
                          tooltip: closeLabel,
                          visualDensity: OwSize.density,
                          iconSize: 14,
                          color: fg,
                          icon: vigia
                              ? VigiaIcon(
                                  Glyph.x,
                                  size: OwIcon.small,
                                  semanticLabel: closeLabel,
                                )
                              : const Icon(Icons.close),
                          onPressed: onClose,
                        ),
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
    if (vigia) {
      final visual = tab;
      tab = FocusOutline(
        radius: ow.shape.tab,
        child: Builder(
          builder: (context) {
            void menu() {
              final box = context.findRenderObject() as RenderBox?;
              if (box != null) {
                onMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
              }
            }

            return CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.f10,
                  shift: true,
                  includeRepeats: false,
                ): menu,
                const SingleActivator(
                  LogicalKeyboardKey.contextMenu,
                  includeRepeats: false,
                ): menu,
              },
              child: FocusableActionDetector(
                actions: {
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) {
                      onActivate();
                      return null;
                    },
                  ),
                },
                child: visual,
              ),
            );
          },
        ),
      );
    }
    // The mark's line across the top, but on pills, which have no top.
    if (!vigia && env != null && style != TabStyle.pill) {
      tab = Stack(
        children: [
          tab,
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 2,
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(
                  style == TabStyle.folder ? ow.shape.tab : 0,
                ),
              ),
              child: ColoredBox(color: envColors(c, env.color).fg),
            ),
          ),
        ],
      );
    }
    if (hint == null) return tab;
    return Tooltip(message: hint, child: tab);
  }
}

/// What is drawn on the active tab where it is filled: ink pills, accent
/// blocks. Null where it is not.
Color? _activeInk(OwColors c, TabStyle style) => switch (style) {
  TabStyle.pill => c.onPrimary,
  TabStyle.block => c.onAccent,
  TabStyle.folder || TabStyle.segment => null,
};

/// Tells its builder whether the pointer is over it.
class _Hover extends StatefulWidget {
  const _Hover({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_Hover> createState() => _HoverState();
}

class _HoverState extends State<_Hover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: widget.builder(_hovered),
  );
}
