import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library.dart';
import '../core/platform.dart';
import '../core/providers.dart';
import '../core/settings.dart';
import '../core/vault_changes.dart';
import '../core/vault_state.dart';
import '../home.dart';
import '../history/history.dart';
import '../l10n/l10n.dart';
import '../sftp/transfers.dart';
import '../src/rust/api/security.dart';
import '../tabs/close_guard.dart' show quitQuestionProvider;
import '../tabs/tabs.dart';
import '../ui/announce.dart' show announce;
import '../ui/undo.dart' show dropUndoUntilLock;
import '../window/shortcut_table.dart';
import 'backups.dart';
import 'lock_routes.dart';
import 'quarantine.dart';
import 'state.dart';
import 'unlock.dart';
import 'onboarding.dart';
import 'views.dart';

/// Does not mount Home until its first permitted frame. Once mounted, sessions
/// and navigator state survive locking, outside focus, semantics and painting.
class VaultHome extends ConsumerStatefulWidget {
  const VaultHome({super.key});
  @override
  ConsumerState<VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends ConsumerState<VaultHome> {
  bool opened = false;
  @override
  Widget build(BuildContext context) {
    final view = ref.watch(securityProvider);
    opened |= vaultVisible(view);
    // On its side, a phone with its keyboard up has room for a few lines of
    // the session and no more: the notices wait for it to go.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final room =
        !Device.mobile ||
        keyboard == 0 ||
        MediaQuery.sizeOf(context).height - keyboard > 320;
    final reminder = room && ref.watch(vaultNeedsPasswordProvider);
    final damaged =
        room &&
        ref.watch(quarantineProvider).isNotEmpty &&
        !ref.watch(quarantineSeenProvider);
    return opened
        // Locked, nothing of it is seen: its animations and its seconds
        // stop, and go on where they would be. So does what it watches of
        // the providers: a tab closed meanwhile goes when the vault opens.
        // Not around the navigator: what the lock closes there has to
        // finish closing.
        ? TickerMode(
            enabled: vaultVisible(view),
            child: Column(
              children: [
                // Under a phone's status bar, not over it; the app below then
                // has no top inset of its own.
                if (reminder) const VaultReminder(),
                if (damaged) QuarantineNotice(top: !reminder),
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: reminder || damaged,
                    child: const RestoreWhenReady(child: Home()),
                  ),
                ),
              ],
            ),
          )
        : const SizedBox.shrink();
  }
}

class VaultBoundary extends ConsumerStatefulWidget {
  const VaultBoundary({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<VaultBoundary> createState() => _VaultBoundaryState();
}

class _VaultBoundaryState extends ConsumerState<VaultBoundary> {
  static const channel = MethodChannel('vaelik/security');
  bool nativeCovered = false;
  DateTime lastActivity = DateTime.fromMillisecondsSinceEpoch(0);

  /// Where the keyboard was when it was covered, to give it back.
  FocusNode? _focus;

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler(
      (call) => switch (call.method) {
        'suspend' => _suspend(),
        'background' => _background(),
        'resume' => _resume(),
        _ => Future.value(),
      },
    );
    unawaited(_ready());
  }

  /// The system locked its screen, or goes to sleep.
  Future<void> _suspend() async {
    _leaveFocus();
    setState(() => nativeCovered = true);
    try {
      final app = ref.read(vaelikProvider);
      if (app.securityState().phase != VaultPhase.legacy) {
        ref.read(historyProvider.notifier).flush();
        await app.lockVault();
      }
    } finally {
      if (mounted) _uncover();
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ack()));
    }
  }

  /// A phone takes the app away, under the system's cover. The keyboard is
  /// over that one, and its suggestions repeat the last word: it goes until
  /// the app is back.
  Future<void> _background() async {
    if (!vaultVisible(ref.read(securityProvider))) return;
    // The system may end it there without a word.
    ref.read(historyProvider.notifier).flush();
    _leaveFocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// A phone brings the app back, under the system's cover until this ends.
  /// While it was suspended nothing ran here, the timer included, nor did
  /// the system tell of its lock: if the time without use is up, it locks
  /// before anything is seen.
  Future<void> _resume() async {
    if (vaultVisible(ref.read(securityProvider))) {
      _leaveFocus();
      setState(() => nativeCovered = true);
      try {
        await ref.read(vaelikProvider).lockIfIdle();
      } finally {
        if (mounted) _uncover();
      }
    }
    // Locked already too: nothing was drawn in the background, and what is
    // under the cover is still what was there when it left.
    await _onScreen();
  }

  /// Completes once what there is now has been drawn. Two frames: with the
  /// second, the first was handed to the GPU. And what is asked of the GPU
  /// after that, here a picture of a single point, comes back once it is
  /// done with the frame. It needs a surface to draw on, so a runner asks
  /// once there is one.
  Future<void> _onScreen() async {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawPaint(Paint());
    final picture = recorder.endRecording();
    try {
      final point = await picture.toImage(1, 1);
      await point.toByteData();
      point.dispose();
    } on Object catch (e) {
      // It left again, and the GPU with it: it will ask when it is back.
      debugPrint('on screen: $e');
    } finally {
      picture.dispose();
    }
  }

  /// What is under the system's cover can be seen again: with the phase as
  /// it is now, not as it was last told.
  void _uncover() {
    ref.read(securityProvider.notifier).sync();
    setState(() => nativeCovered = false);
    if (vaultVisible(ref.read(securityProvider))) _returnFocus();
  }

  Future<void> _ready() async {
    try {
      await channel.invokeMethod<void>('ready');
    } on MissingPluginException {
      /* Headless tests. */
    }
  }

  Future<void> _ack() async {
    try {
      await channel.invokeMethod<void>('privacyReady');
    } on MissingPluginException {
      /* Headless tests. */
    }
  }

  void activity() {
    final now = DateTime.now();
    if (now.difference(lastActivity) < const Duration(seconds: 1)) return;
    lastActivity = now;
    ref.read(vaelikProvider).securityActivity();
  }

  Future<void> lock() async {
    final phase = ref.read(securityProvider).phase;
    if (phase != VaultPhase.unlocked && phase != VaultPhase.changing) return;
    ref.read(historyProvider.notifier).flush();
    await ref.read(vaelikProvider).lockVault();
  }

  /// Remembers where the keyboard is, once: covered, it is elsewhere.
  void _leaveFocus() {
    if (nativeCovered || !vaultVisible(ref.read(securityProvider))) return;
    _focus ??= FocusManager.instance.primaryFocus;
  }

  /// Gives the keyboard back, after the frame that shows the app again:
  /// what is covered cannot have it.
  void _returnFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || nativeCovered) return;
      if (!vaultVisible(ref.read(securityProvider))) return;
      final was = _focus;
      _focus = null;
      if (was?.context?.mounted ?? false) {
        was!.requestFocus();
      } else if (ref.read(lockRoutesProvider).front case ModalRoute(
        :final subtreeContext?,
      )) {
        // It went with what the lock closed: to what was under it.
        FocusScope.of(subtreeContext).requestFocus();
      }
    });
  }

  /// The vault locked: what is open stays, hidden, but for what it holds
  /// that must not (spec/vault-session-v1.md).
  void _onLocked() {
    _focus ??= FocusManager.instance.primaryFocus;
    ref.read(quitQuestionProvider).withdraw();
    ref.read(lockRoutesProvider).locked = true;
    dropUndoUntilLock();
    ref.read(searchProvider.notifier).set('');
    clearLogViews(ref);
    for (final tab in ref.read(tabsProvider).tabs) {
      switch (tab) {
        case SessionTab(:final panes):
          for (final session in panes.controllers) {
            session.redact();
          }
        case SftpTab(:final controller):
          controller.dropPrompts();
        case PageTab():
          break;
      }
    }
  }

  /// It is open again: everything is read as it is now.
  void _onOpened() {
    ref.read(quitQuestionProvider).withdraw();
    ref.read(lockRoutesProvider).locked = false;
    ref.read(vaultChangesProvider.notifier).opened();
    restoreLogViews(ref);
    ref.read(transferQueueProvider).poke();
    final settings = ref.read(settingsProvider);
    final app = ref.read(vaelikProvider);
    app.setReadOsReleaseEverywhere(enabled: settings.readOsRelease);
    app.setSessionLogEverywhere(enabled: settings.sessionLog);
    for (final session in ref.read(tabsProvider).sessions) {
      session.session.redraw();
      session.readLog();
    }
    _returnFocus();
  }

  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(securityProvider);
    final onboarding = view.onboardingRequired;
    final visible = vaultVisible(view) && !nativeCovered;
    ref.listen(securityProvider, (previous, next) {
      final open = vaultVisible(next);
      if (open == (previous != null && vaultVisible(previous))) return;
      open ? _onOpened() : _onLocked();
      // From here: what is under the lock no longer speaks.
      if (next.phase == VaultPhase.locked && !next.onboardingRequired) {
        announce(context, context.l10n.vaultLocked);
      }
    });
    return CallbackShortcuts(
      bindings: {
        const AppActivator(AppShortcut.lockVault): () => unawaited(lock()),
      },
      child: Listener(
        onPointerDown: (_) => activity(),
        onPointerSignal: (_) => activity(),
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) activity();
            return KeyEventResult.ignored;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(
                excluding: !visible,
                child: ExcludeFocus(
                  excluding: !visible,
                  child: IgnorePointer(
                    ignoring: !visible,
                    child: Offstage(offstage: !visible, child: widget.child),
                  ),
                ),
              ),
              if (!visible)
                Positioned.fill(
                  child: HeroControllerScope.none(
                    child: Navigator(
                      key: onboarding ? onboardingNavigator : lockNavigator,
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (_) => onboarding
                            ? const VaultOnboarding()
                            : const VaultUnlock(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
