import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../hosts/editors.dart';
import '../hosts/sidebar.dart' show hostStatus, hostStatusText, tabConnections;
import '../l10n/l10n.dart';
import '../snippets/palette.dart';
import '../tabs/close_guard.dart' as guard;
import '../tabs/tab_strip.dart' show pageIcon, tabTitle;
import '../tabs/background_work.dart';
import '../tabs/tabs.dart';
import '../ui/tokens.dart';

/// The phone's top bar, in place of the tab strip: the drawer with the
/// hosts, the tab in front (a tap lists them all), search and its actions.
class MobileTopBar extends ConsumerWidget {
  const MobileTopBar({required this.onMenu, required this.onSearch, super.key});

  final VoidCallback onMenu;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ow = context.ow;
    final tabs = ref.watch(tabsProvider);
    final current = tabs.current;
    final title = current == null ? l.startTitle : tabTitle(context, current);
    return DecoratedBox(
      key: const ValueKey('mobile.topBar'),
      decoration: BoxDecoration(
        color: ow.colors.window,
        border: Border(bottom: BorderSide(color: ow.colors.border)),
      ),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            IconButton(
              key: const ValueKey('mobile.menu'),
              tooltip: l.mobileHostsMenu,
              icon: const Icon(Icons.menu),
              onPressed: onMenu,
            ),
            Expanded(
              child: InkWell(
                key: const ValueKey('mobile.title'),
                borderRadius: BorderRadius.circular(ow.shape.radius),
                onTap: () => showTabSwitcher(context),
                child: Container(
                  height: OwSize.touch,
                  padding: const EdgeInsets.symmetric(horizontal: OwSpace.s2),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 20),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('mobile.search'),
              tooltip: l.search,
              icon: const Icon(Icons.search),
              onPressed: onSearch,
            ),
            _TabCount(
              count: tabs.tabs.length,
              onTap: () => showTabSwitcher(context),
            ),
            _Actions(current: current),
          ],
        ),
      ),
    );
  }
}

/// How many tabs are open, as mobile browsers show it.
class _TabCount extends StatelessWidget {
  const _TabCount({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ow.colors;
    return IconButton(
      key: const ValueKey('mobile.tabs'),
      tooltip: context.l10n.mobileTabs(count),
      onPressed: onTap,
      // A rounded square with the count, as mobile browsers show it.
      icon: SizedBox(
        height: 22,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: c.text, width: 1.6),
            borderRadius: BorderRadius.circular(context.ow.shape.radius),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 22),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: OwSpace.s2),
              child: Center(
                widthFactor: 1,
                child: Text(
                  count > 99 ? ':D' : '$count',
                  style: TextStyle(
                    fontSize: OwText.small,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: c.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the tab strip's menus and the window's shortcuts do, for the tab
/// in front.
class _Actions extends ConsumerWidget {
  const _Actions({required this.current});

  final OpenTab? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final tabs = ref.read(tabsProvider.notifier);
    final session = switch (current) {
      SessionTab(:final controller) => controller,
      _ => null,
    };
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('mobile.actions'),
      tooltip: l.moreActions,
      icon: const Icon(Icons.more_vert),
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: () => unawaited(showHostEditor(context, ref)),
          child: Text(l.newHost),
        ),
        if (session != null) ...[
          PopupMenuItem(
            value: tabs.openSftpHere,
            child: Text(l.mobileSftpHere),
          ),
          PopupMenuItem(value: session.openFind, child: Text(l.findEllipsis)),
          PopupMenuItem(
            value: () => showSnippetPalette(context),
            child: Text(l.snippetsEllipsis),
          ),
          PopupMenuItem(
            value: () => session.zoomBy(1),
            child: Text(l.mobileBiggerText),
          ),
          PopupMenuItem(
            value: () => session.zoomBy(-1),
            child: Text(l.mobileSmallerText),
          ),
        ],
        if (tabs.canReopen)
          PopupMenuItem(value: tabs.reopen, child: Text(l.reopenTab)),
        if (current != null)
          PopupMenuItem(
            value: () => unawaited(guard.closeCurrent(context)),
            child: Text(l.closeTab),
          ),
      ],
    );
  }
}

/// Every open tab, and the start page: the phone's tab strip.
Future<void> showTabSwitcher(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => const _TabSwitcher(),
    );

class _TabSwitcher extends ConsumerWidget {
  const _TabSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(tabsProvider);
    final tabs = ref.read(tabsProvider.notifier);
    void go(VoidCallback action) {
      action();
      Navigator.of(context).pop();
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: ListView(
        key: const ValueKey('mobile.switcher'),
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: OwSpace.s6),
        children: [
          ListTile(
            leading: const Icon(Icons.home_outlined),
            title: Text(l.startTitle),
            selected: s.active == -1,
            onTap: () => go(tabs.showStart),
          ),
          const Divider(height: 1),
          for (final (i, tab) in s.tabs.indexed)
            ListenableBuilder(
              listenable: Listenable.merge([
                if (tab case SessionTab(:final panes)) panes,
                ...tabConnections(tab),
              ]),
              builder: (context, _) {
                final connections = tabConnections(tab);
                return ListTile(
                  key: ValueKey('mobile.switcher.$i'),
                  leading: Icon(switch (tab) {
                    SessionTab() => Icons.terminal,
                    SftpTab() => Icons.folder_outlined,
                    PageTab(:final page) => pageIcon(page),
                  }),
                  title: Text(
                    tabTitle(context, tab),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: connections.isEmpty
                      ? null
                      : Text(hostStatusText(l, hostStatus(connections))),
                  selected: i == s.active,
                  onTap: () => go(() => tabs.select(i)),
                  trailing: IconButton(
                    tooltip: l.closeTab,
                    icon: const Icon(Icons.close),
                    onPressed: () => guard.closeTab(context, i),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

const _system = MethodChannel('vaelik/sessions');

Future<void> _tellSystem(String method, [Object? arguments]) async {
  try {
    await _system.invokeMethod<void>(method, arguments);
  } on MissingPluginException {
    /* The desktop, and the tests. */
  }
}

/// Tells the system what is going on ([BackgroundWork]): Android keeps it alive
/// in the background with a notification that says it, iOS gives it the
/// time it gives (ARCHITECTURE §3.7). `MainActivity.kt` and
/// `AppDelegate.swift` answer. Around every layout, so that turning the
/// phone does not start it again.
///
/// Android's Back on the window with work going on sends the app behind,
/// as the home button does: up to Android 11 it would end the activity,
/// and every session with it.
class SessionKeeper extends ConsumerStatefulWidget {
  const SessionKeeper({required this.scaffold, required this.child, super.key});

  /// The phone's: Back closes its drawer first.
  final GlobalKey<ScaffoldState> scaffold;
  final Widget child;

  @override
  ConsumerState<SessionKeeper> createState() => _SessionKeeperState();
}

class _SessionKeeperState extends ConsumerState<SessionKeeper> {
  /// Nothing yet: the first goes whatever it is. With no work, it stops a
  /// notification left from before.
  (int, String)? _told;

  @override
  void initState() {
    super.initState();
    ref.listenManual(backgroundWorkProvider, (_, _) => _tell());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Now, and in another language when it changes.
    _tell();
  }

  void _tell() {
    final work = ref.read(backgroundWorkProvider);
    final now = (work.count, work.text(context.l10n));
    if (now == _told) return;
    _told = now;
    unawaited(_tellSystem('count', {'count': now.$1, 'text': now.$2}));
  }

  void _back() {
    // The window keeps Back for itself: the drawer does not hear it.
    final scaffold = widget.scaffold.currentState;
    if (scaffold?.isDrawerOpen ?? false) return scaffold!.closeDrawer();
    unawaited(_tellSystem('background'));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !ref.watch(backgroundWorkProvider.select((w) => w.any)),
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _back();
    },
    child: widget.child,
  );
}
