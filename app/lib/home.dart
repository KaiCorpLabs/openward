import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'announcer.dart';
import 'core/connection.dart' show systemsNotTold;
import 'core/library.dart';
import 'core/platform.dart';
import 'core/providers.dart';
import 'core/settings.dart';
import 'core/vault_state.dart';
import 'history/history.dart';
import 'home/start_page.dart';
import 'hosts/editors.dart';
import 'hosts/host_actions.dart';
import 'hosts/hosts_page.dart';
import 'hosts/rail.dart';
import 'hosts/sidebar.dart';
import 'settings/settings_page.dart';
import 'sftp/sftp_view.dart';
import 'tabs/close_guard.dart' as guard;
import 'tabs/session_view.dart';
import 'tabs/vigia_terminal.dart';
import 'tabs/tab_strip.dart';
import 'tabs/tabs.dart';
import 'terminal/controller.dart';
import 'terminal/key_bar.dart';
import 'core/keys.dart';
import 'identities/identities_page.dart';
import 'keys/keys_page.dart';
import 'known_hosts/known_hosts_page.dart';
import 'logs/log_viewer.dart';
import 'logs/logs_page.dart';
import 'palette/command_palette.dart';
import 'snippets/palette.dart';
import 'snippets/snippets_page.dart';
import 'tunnels/tunnels_page.dart';
import 'ui/vigia.dart';
import 'window/vigia_sidebar.dart';
import 'tabs/sessions_page.dart';
import 'tabs/session_navigation.dart';
import 'ui/keep_focus.dart';
import 'ui/undo.dart' show undoTimeAccessible;
import 'welcome/whats_new.dart';
import 'workspaces/workspaces_page.dart';
import 'ui/tokens.dart';
import 'l10n/l10n.dart';
import 'window/chrome.dart';
import 'window/menu_bar.dart';
import 'window/mobile_shell.dart';
import 'window/shortcut_table.dart';
import 'window/shortcuts.dart';
import 'window/sidebar_state.dart';
import 'welcome/first_run.dart';

/// The main window: hosts on the left; tabs on the right, with the front
/// one below them. On the first run with nothing saved, the guide instead.
class Home extends ConsumerStatefulWidget {
  const Home({super.key});

  @override
  ConsumerState<Home> createState() => _HomeState();
}

/// Match the character (Shift + 7 on a Spanish keyboard), falling back to
/// the key only if the OS did not supply a character. Leave fields alone.
class _QuickKey extends CharacterActivator {
  const _QuickKey() : super('/', includeRepeats: false);

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      !typingInField() &&
      (event.character?.isNotEmpty == true
          ? super.accepts(event, state)
          : const SingleActivator(
              LogicalKeyboardKey.slash,
              includeRepeats: false,
            ).accepts(event, state));
}

class _HomeState extends ConsumerState<Home> {
  bool _newsShown = false;

  /// The first-run guide was shown: it stays until it is done, even once
  /// an import there has filled the library.
  bool _guide = false;

  final _start = GlobalKey<StartPageState>();
  final FocusNode _search = FocusNode(debugLabel: 'host search');

  /// The phone's layout: its drawer opens and closes from here.
  final GlobalKey<ScaffoldState> _scaffold = GlobalKey();

  /// ⌘Q and closing the window ask first when that cuts something off.
  late final AppLifecycleListener _exit;

  @override
  void initState() {
    super.initState();
    ref.listenManual(securityProvider, (_, next) {
      if (vaultVisible(next)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            final tabs = ref.read(tabsProvider.notifier);
            tabs.restoreSshSessions();
            unawaited(tabs.restoreLocalSessions());
          }
        });
      }
    }, fireImmediately: true);
    _exit = AppLifecycleListener(
      onExitRequested: () async {
        if (!mounted) return AppExitResponse.exit;
        final tabs = ref.read(tabsProvider.notifier);
        final history = ref.read(historyProvider.notifier);
        // Already answered, and on its way: asked again, it is not a question.
        if (!tabs.leaving && !await guard.confirmQuit(context)) {
          return AppExitResponse.cancel;
        }
        unawaited(tellWindowLeaving());
        // Now or never: once this says so, the process just ends.
        history.flush();
        await tabs.leaveApp();
        return AppExitResponse.exit;
      },
    );
    // A host renamed, here or by the core, names its tabs.
    ref.listenManual(
      libraryProvider,
      (_, library) => ref.read(tabsProvider.notifier).relabel(library),
    );
    // This device's choice reaches the core now and on every change.
    ref.listenManual(
      settingsProvider.select((s) => s.readOsRelease),
      (_, enabled) =>
          ref.read(vaelikProvider).setReadOsReleaseEverywhere(enabled: enabled),
      fireImmediately: true,
    );
    ref.listenManual(
      settingsProvider.select((s) => s.sessionLog),
      (_, enabled) =>
          ref.read(vaelikProvider).setSessionLogEverywhere(enabled: enabled),
      fireImmediately: true,
    );
    systemsNotTold.addListener(_offerOsRelease);
  }

  @override
  void dispose() {
    _exit.dispose();
    systemsNotTold.removeListener(_offerOsRelease);
    _search.dispose();
    super.dispose();
  }

  /// A connection found a host that does not tell its system: one click
  /// reads its /etc/os-release, now and from then on.
  void _offerOsRelease() {
    final ids = systemsNotTold.value;
    // The same opt-in action lives with the host and the session on
    // desktop. A global notification can cover a file transfer button
    // in another tab even after the originating session is gone.
    if (ids.isEmpty || !mounted || Vigia.of(context)) return;
    // The target (jumps come first), when neither tells.
    final h = ref.read(libraryProvider).host(ids.last);
    if (h == null) return;
    final l = context.l10n;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        key: const ValueKey('system.offer'),
        content: Text(l.systemNotTold(h.label)),
        duration: MediaQuery.accessibleNavigationOf(context)
            ? undoTimeAccessible
            : const Duration(seconds: 8),
        // With an action it would stay until pressed, and hold back the
        // notices behind it.
        persist: false,
        action: SnackBarAction(
          label: l.readOsRelease,
          onPressed: () => HostActions(context, ref).findOutSystem(h),
        ),
      ),
    );
  }

  void _toggleSidebar() {
    if (Vigia.of(context) && ref.read(concentrationProvider)) {
      ref.read(concentrationProvider.notifier).toggle();
      return;
    }
    ref.read(sidebarProvider.notifier).toggle();
  }

  void _palette() => showCommandPalette(context, ref);

  /// Before the tabs when the sidebar is folded: the room the window
  /// buttons need (the rail takes part of it) and, with it hidden, a
  /// button that opens it.
  Widget? _leading(SidebarMode mode) {
    if (mode == SidebarMode.open) return null;
    final l = context.l10n;
    final buttons = showWindowButtonsInChrome(ref);
    final room = mode == SidebarMode.hidden
        ? windowButtonsWidth
        : windowButtonsWidth - railWidth;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (buttons)
          SizedBox(
            width: room,
            height: topBarHeight,
            child: const WindowDragArea(),
          )
        else if (mode == SidebarMode.hidden)
          const SizedBox(width: 6),
        if (mode == SidebarMode.hidden)
          Padding(
            padding: const EdgeInsets.only(right: OwSpace.s2),
            child: IconButton(
              key: const ValueKey('tabs.showSidebar'),
              tooltip: withKeys(
                l.showSidebar,
                AppShortcut.toggleSidebar.label(l),
              ),
              icon: const Icon(Icons.view_sidebar_outlined, size: 18),
              onPressed: _toggleSidebar,
            ),
          ),
      ],
    );
  }

  Future<void> _newHost() => showHostEditor(context, ref);

  /// The front tab has several panes.
  bool _split() => switch (ref.read(tabsProvider).current) {
    SessionTab(:final panes) => panes.isSplit,
    _ => false,
  };

  /// The arrows go to another pane. With a PC's keys they also select the
  /// words of a text field, which comes first.
  bool _movesPane() => _split() && (macShortcuts || !typingInField());

  /// What leaves its keys to others while it is not so; null for none.
  bool Function()? _when(AppShortcut shortcut) => switch (shortcut) {
    AppShortcut.focusLeft ||
    AppShortcut.focusRight ||
    AppShortcut.focusUp ||
    AppShortcut.focusDown => _movesPane,
    _ => shortcut.split ? _split : null,
  };

  /// What each shortcut does; null for those that others bind.
  VoidCallback? _action(AppShortcut shortcut) {
    final tabs = ref.read(tabsProvider.notifier);
    TerminalController? session() => ref.read(tabsProvider).currentSession;
    return switch (shortcut) {
      AppShortcut.palette => _palette,
      AppShortcut.openLocal => tabs.openLocal,
      AppShortcut.newHost => _newHost,
      AppShortcut.hosts => () => tabs.openPage(PageKind.hosts),
      AppShortcut.logs => () => tabs.openPage(PageKind.logs),
      AppShortcut.closeTab => () => guard.closeCurrent(context),
      AppShortcut.reopenTab => tabs.reopen,
      AppShortcut.toggleSidebar => _toggleSidebar,
      AppShortcut.settings => () => tabs.openPage(PageKind.settings),
      AppShortcut.shortcuts => () => showShortcuts(context),
      AppShortcut.nextTab => () => tabs.cycle(1),
      AppShortcut.previousTab => () => tabs.cycle(-1),
      AppShortcut.lastTab => () => tabs.select(
        ref.read(tabsProvider).tabs.length - 1,
      ),
      AppShortcut.splitRight => () => tabs.split(Axis.horizontal),
      AppShortcut.splitDown => () => tabs.split(Axis.vertical),
      AppShortcut.maximizePane => tabs.toggleMaximize,
      AppShortcut.equalizePanes => tabs.equalize,
      AppShortcut.growPane => () => tabs.growPane(paneStep),
      AppShortcut.shrinkPane => () => tabs.growPane(-paneStep),
      AppShortcut.focusLeft => () => tabs.focusPane(AxisDirection.left),
      AppShortcut.focusRight => () => tabs.focusPane(AxisDirection.right),
      AppShortcut.focusUp => () => tabs.focusPane(AxisDirection.up),
      AppShortcut.focusDown => () => tabs.focusPane(AxisDirection.down),
      AppShortcut.broadcast => tabs.toggleBroadcast,
      AppShortcut.find => () => session()?.openFind(),
      AppShortcut.findOlder => () => session()?.findStep(older: true),
      AppShortcut.findNewer => () => session()?.findStep(older: false),
      AppShortcut.snippets => () => showSnippetPalette(context),
      AppShortcut.openSftp => tabs.openSftpHere,
      AppShortcut.textBigger => () => session()?.zoomBy(1),
      AppShortcut.textSmaller => () => session()?.zoomBy(-1),
      AppShortcut.textReset => () => session()?.resetZoom(),
      // One for each digit, in [_shortcuts].
      AppShortcut.goToTab => null,
      // Over the whole app (`VaultBoundary`).
      AppShortcut.lockVault => null,
      // The terminal's, and those of each text field.
      AppShortcut.copy || AppShortcut.paste || AppShortcut.selectAll => null,
    };
  }

  /// Window shortcuts. Terminal panes let these through (`isAppShortcut`).
  Map<ShortcutActivator, VoidCallback> _shortcuts() {
    final tabs = ref.read(tabsProvider.notifier);
    return {
      if (Vigia.of(context) && ref.read(tabsProvider).current == null)
        const _QuickKey(): () => _start.currentState?.focusQuickConnection(),
      for (final s in AppShortcut.values)
        if (s != AppShortcut.goToTab)
          AppActivator(s, when: _when(s)): ?_action(s),
      for (var i = 1; i <= 8; i++)
        AppActivator.tab(i): () => tabs.select(i - 1),
    };
  }

  @override
  Widget build(BuildContext context) {
    final welcomed = ref.watch(settingsProvider.select((s) => s.welcomed));
    // The window's shortcuts are made again with another profile.
    ref.watch(settingsProvider.select((s) => s.shortcutProfile));
    final empty = ref.watch(
      libraryProvider.select((l) => l.hosts.isEmpty && l.groups.isEmpty),
    );
    final firstRun = !welcomed && (empty || _guide);
    if (firstRun) _guide = true;
    final window = OwMenuBar(
      enabled: !firstRun,
      child: firstRun
          // On a phone, clear of the status bar and the home indicator.
          ? (Device.mobile
                ? ColoredBox(
                    color: context.ow.colors.window,
                    child: const SafeArea(child: FirstRun()),
                  )
                : FirstRun(
                    onQuick: () {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          _start.currentState?.focusQuickConnection();
                        }
                      });
                    },
                  ))
          : _home(context),
    );
    // Over both layouts: a phone on its side and a tablet have the window's,
    // and its sessions need keeping just the same.
    return Device.mobile
        ? SessionKeeper(scaffold: _scaffold, child: window)
        : window;
  }

  Widget _home(BuildContext context) {
    // Once per release, for who used an earlier one.
    if (!_newsShown && shouldShowNews(ref.read(settingsProvider))) {
      _newsShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(showWhatsNew(context, ref, afterUpdate: true));
      });
    }
    if (Vigia.of(context)) ref.watch(lastDestinationProvider.notifier);
    final current = ref.watch(tabsProvider.select((s) => s.current));
    final focus = Vigia.of(context) && ref.watch(concentrationProvider);
    final mode = focus ? SidebarMode.hidden : ref.watch(sidebarModeProvider);
    final width = openSidebarSize(context, ref).width;
    final peek = ref.watch(sidebarProvider.select((s) => s.peek));
    // A session that opened the sidebar with ⌘B leaves the front: sessions
    // fold it again; anything new in front closes it if it was peeking.
    ref.listen(tabsProvider.select(sessionInFront), (before, now) {
      if (before == true && !now) {
        ref.read(sidebarProvider.notifier).sessionLeft();
      }
    });
    ref.listen(tabsProvider.select((s) => s.current), (_, _) {
      ref.read(sidebarProvider.notifier).setPeek(false);
      // A host opened from the drawer: what it opened in front.
      _scaffold.currentState?.closeDrawer();
    });
    if (compactLayout(context)) return _compact(current);
    final ow = context.ow;
    return CallbackShortcuts(
      bindings: _shortcuts(),
      // Shortcuts only hear keys from below them. With no field focused (at
      // start, or once the focused terminal or page is gone), the focus would
      // fall back to a scope above this widget; this one keeps it here, so
      // the window's shortcuts work with nothing focused too.
      child: KeepFocus(
        debugLabel: 'window',
        autofocus: true,
        child: Announcer(
          child: Scaffold(
            backgroundColor: ow.colors.window,
            // A tablet's own bars; a computer has none.
            body: SafeArea(
              top: Device.mobile,
              bottom: Device.mobile,
              left: Device.mobile,
              right: Device.mobile,
              child: Stack(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Tab goes through the sidebar, then the tabs and what they show.
                      if (mode == SidebarMode.open) ...[
                        SizedBox(
                          width: width,
                          child: FocusTraversalGroup(
                            child: Vigia.of(context)
                                ? const VigiaSidebar()
                                : Sidebar(searchFocus: _search),
                          ),
                        ),
                        _SidebarEdge(line: !ow.shape.pills),
                      ] else if (mode == SidebarMode.rail) ...[
                        SizedBox(
                          width: railWidth,
                          child: FocusTraversalGroup(
                            child: SidebarRail(onSearch: _palette),
                          ),
                        ),
                        if (!ow.shape.pills)
                          VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: ow.colors.border,
                          ),
                      ],
                      Expanded(
                        child: FocusTraversalGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TabStrip(leading: _leading(mode)),
                              Expanded(child: _content(current)),
                              // A tablet's keyboard lacks them too.
                              ?_keyBar(current),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!focus && mode == SidebarMode.hidden && !peek)
                    const Positioned(
                      left: 0,
                      top: topBarHeight,
                      bottom: 0,
                      width: 5,
                      child: _PeekEdge(),
                    ),
                  if (!focus && peek && mode != SidebarMode.open)
                    Positioned(
                      left: 0,
                      top: topBarHeight,
                      bottom: 0,
                      width: width,
                      child: _Peek(
                        child: FocusTraversalGroup(
                          child: Vigia.of(context)
                              ? const VigiaSidebar(overWindow: true)
                              : Sidebar(searchFocus: _search, overWindow: true),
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

  /// What the tab in front shows; with none, the start page.
  Widget _content(OpenTab? current) => switch (current) {
    final SessionTab tab => TabView(key: ObjectKey(tab), tab: tab),
    final SftpTab tab => SftpView(
      key: ObjectKey(tab),
      controller: tab.controller,
    ),
    PageTab(page: PageKind.hosts) => const HostsPage(),
    PageTab(page: PageKind.sessions) =>
      Vigia.of(context) ? const SessionsPage() : const StartPage(),
    PageTab(page: PageKind.settings) => const SettingsPage(),
    PageTab(page: PageKind.tunnels) => const TunnelsPage(),
    PageTab(page: PageKind.identities) => const IdentitiesPage(),
    PageTab(page: PageKind.keys) => const KeysPage(),
    PageTab(page: PageKind.snippets) => const SnippetsPage(),
    PageTab(page: PageKind.workspaces) => const WorkspacesPage(),
    PageTab(page: PageKind.knownHosts) => const KnownHostsPage(),
    PageTab(page: PageKind.logs) => const LogsPage(),
    PageTab(page: PageKind.log) => const LogViewPage(),
    null => Vigia.of(context) ? StartPage(key: _start) : const StartPage(),
  };

  /// The system's keyboard takes part of the window. Asked here: under the
  /// Scaffold, which makes room for it, nothing is told. Called while
  /// building.
  bool get _keyboardUp => MediaQuery.viewInsetsOf(context).bottom > 0;

  /// Under a session, the keys that the keyboard of a phone or a tablet
  /// lacks. Called while building.
  Widget? _keyBar(OpenTab? current) {
    if (!Device.mobile || current is! SessionTab) return null;
    final session = ref.watch(tabsProvider.select((s) => s.currentSession));
    if (session == null) return null;
    return KeyBar(controller: session, keyboard: _keyboardUp);
  }

  /// The phone's: the hosts in a drawer, the tabs behind the title, and
  /// under a session the keys its keyboard lacks.
  Widget _compact(OpenTab? current) {
    final ow = context.ow;
    return CallbackShortcuts(
      bindings: _shortcuts(),
      child: KeepFocus(
        debugLabel: 'window',
        autofocus: true,
        child: Announcer(
          child: Scaffold(
            key: _scaffold,
            backgroundColor: ow.colors.window,
            drawer: Drawer(
              key: const ValueKey('mobile.drawer'),
              backgroundColor: ow.colors.window,
              width: math.min(340, MediaQuery.sizeOf(context).width * 0.88),
              child: SafeArea(
                right: false,
                child: Sidebar(searchFocus: _search, inDrawer: true),
              ),
            ),
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Typing on a phone on its side: the keyboard leaves some
                  // 150 of its 360, all of it for the terminal and its keys.
                  if (!(current is SessionTab &&
                      _keyboardUp &&
                      shortLayout(context)))
                    MobileTopBar(
                      onMenu: () => _scaffold.currentState?.openDrawer(),
                      onSearch: _palette,
                    ),
                  Expanded(
                    key: const ValueKey('mobile.content'),
                    child: _content(current),
                  ),
                  ?_keyBar(current),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The open sidebar's right edge: dragging it changes the width (between
/// 220 and 420 px), a double click puts it back.
class _SidebarEdge extends ConsumerWidget {
  const _SidebarEdge({required this.line});

  /// Draw the hairline (themes with pills have none).
  final bool line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final sidebar = ref.read(sidebarProvider.notifier);
    final (:width, :limit) = openSidebarSize(context, ref);
    final narrower = width > Settings.minSidebarWidth;
    final wider = width < limit;
    return Semantics(
      container: true,
      slider: true,
      label: l.sidebarWidth,
      value: l.pixels(width.round()),
      decreasedValue: narrower ? sidebarAfter(l, width, -1) : null,
      increasedValue: wider ? sidebarAfter(l, width, 1, limit: limit) : null,
      onDecrease: narrower
          ? () => sidebar.resizeBy(-sidebarStep, from: width)
          : null,
      onIncrease: wider
          ? () => sidebar.resizeBy(sidebarStep, from: width, limit: limit)
          : null,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) =>
              sidebar.drag(math.min(limit, d.globalPosition.dx)),
          onHorizontalDragEnd: (_) => sidebar.endDrag(),
          onDoubleTap: sidebar.resetWidth,
          child: SizedBox(
            width: 5,
            child: Center(
              child: line
                  ? VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: context.ow.colors.border,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
  }
}

/// The left edge while the sidebar is hidden: resting the pointer there a
/// moment shows it over the window.
class _PeekEdge extends ConsumerStatefulWidget {
  const _PeekEdge();

  @override
  ConsumerState<_PeekEdge> createState() => _PeekEdgeState();
}

class _PeekEdgeState extends ConsumerState<_PeekEdge> {
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _wait = Timer(
      OwMotion.hoverIntent,
      () => ref.read(sidebarProvider.notifier).setPeek(true),
    ),
    onExit: (_) => _wait?.cancel(),
    child: const SizedBox.expand(),
  );
}

/// The sidebar shown over the window: it goes when the pointer leaves it,
/// or when a tab comes to the front.
class _Peek extends ConsumerStatefulWidget {
  const _Peek({required this.child});

  final Widget child;

  @override
  ConsumerState<_Peek> createState() => _PeekState();
}

class _PeekState extends ConsumerState<_Peek> {
  Timer? _leave;

  @override
  void dispose() {
    _leave?.cancel();
    super.dispose();
  }

  void _leaveSoon() {
    _leave?.cancel();
    _leave = Timer(OwMotion.hoverLeave, () {
      // A menu of one of its rows, or what it opened: that is over it, and
      // needs it until it closes.
      if (ModalRoute.of(context)?.isCurrent == false) return _leaveSoon();
      ref.read(sidebarProvider.notifier).setPeek(false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return MouseRegion(
      onEnter: (_) => _leave?.cancel(),
      onExit: (_) => _leaveSoon(),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              ref.read(sidebarProvider.notifier).setPeek(false),
        },
        child: Material(
          key: const ValueKey('sidebar.peek'),
          color: c.window,
          elevation: 12,
          shadowColor: Colors.black54,
          shape: Border(right: BorderSide(color: c.outline)),
          child: widget.child,
        ),
      ),
    );
  }
}
