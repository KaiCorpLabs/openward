import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../src/rust/api/app.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/security.dart';
import '../src/rust/api/vault.dart' show ProtocolKind;
import 'errors.dart';
import 'address.dart';

/// Rises when the core changed saved hosts by itself (a connection told a
/// host's system): the library reads them again.
final hostsChanged = ValueNotifier<int>(0);

/// Saved hosts a connection just found not to tell their system, which do
/// not read `/etc/os-release`: the window offers to.
final systemsNotTold = ValueNotifier<List<String>>(const []);

/// Where a connection stands.
enum Phase { connecting, connected, reconnecting, running, closed }

extension TmuxState on PersistentView {
  /// The shell is in tmux, and not an ordinary one for want of it.
  bool get inTmux => switch (state) {
    PersistenceKind.new_ || PersistenceKind.resumed => true,
    PersistenceKind.noTmux || PersistenceKind.unknown => false,
  };
}

/// What a connection to a host reports: its route, progress, questions,
/// how it went and whether it is coming back. Terminals and SFTP browsers
/// both have one, and the cards that show it take either.
abstract class ConnectionController extends ChangeNotifier {
  ConnectionController({
    required this.app,
    required this.label,
    this.hostId,
    this.target,
  });

  final OpenWard app;

  /// The saved host, if it is one.
  final String? hostId;

  /// An address that is not saved, if it is one.
  final QuickTarget? target;

  /// The host's label, or the shell's name. A saved host's follows it
  /// when it is renamed ([TabsNotifier.relabel]).
  String label;

  Phase phase = Phase.connecting;

  /// The hops of the connection, target last.
  List<String> route = const [];
  StageView? stage;

  /// What the server it is at says before it lets anyone in: until it does,
  /// or the try after it. Kept when it ends there.
  BannerView? banner;
  ConnectedView? connected;
  ClosedView? closed;

  /// While waiting to reconnect: why, and when the next try starts.
  ReconnectingView? reconnecting;
  DateTime? reconnectAt;

  /// It went away with the vault locked: it comes back by itself once
  /// that is unlocked, and nothing is tried until then.
  bool get awaitingUnlock =>
      phase == Phase.reconnecting &&
      stage == null &&
      (reconnecting?.awaitingUnlock ?? false);

  /// It got as far as working at least once: what it shows is worth
  /// keeping on view.
  bool everConnected = false;

  /// The user gave up on the connection.
  bool cancelled = false;

  /// An error before the session could start (a plan that cannot run),
  /// as the core says it; [errorCause] is the error itself, to say it in
  /// words.
  String? error;
  Object? errorCause;

  /// Since when the server has not answered, while it may still come back.
  DateTime? stalledSince;

  /// The last round trip to the server, in ms.
  int? rttMs;

  /// The last round trips, oldest first: one per check (every keepalive,
  /// 10 s by default), [rttKept] at most.
  final List<int> rttHistory = [];

  static const rttKept = 30;

  /// The last round trip to each jump host, in route order; null for one
  /// that did not answer in time. Empty without jump hosts.
  List<int?> hopRttMs = const [];

  /// The usual round trip: the median of [rttHistory], once there are a
  /// few.
  int? get usualRttMs {
    if (rttHistory.length < 5) return null;
    final sorted = [...rttHistory]..sort();
    return sorted[sorted.length ~/ 2];
  }

  /// The round trip is well above the usual: three times it, and over
  /// 100 ms, so a distant but steady server or a few ms on a local network
  /// are not marked.
  bool get rttHigh {
    final rtt = rttMs;
    final usual = usualRttMs;
    return rtt != null && usual != null && rtt >= usual * 3 && rtt > 100;
  }

  /// How the shell of a host with a persistent session started.
  PersistentView? persistent;

  /// When the connection that is coming back went down.
  DateTime? _downSince;

  /// While reconnecting: since when it has been down.
  DateTime? get reconnectingSince => _downSince;

  /// The last time it came back, and after how long away.
  DateTime? backAt;
  Duration? lastOutage;

  /// Questions from the session, oldest first.
  final Queue<PromptView> prompts = Queue();

  /// How many sessions of the host wait for the login that goes on, this one
  /// included: what is answered in one does for them all.
  int together = 1;

  /// Gives the keyboard to the question over its pane, while there is one.
  VoidCallback? focusPrompt;

  StreamSubscription<SessionEvent>? _events;
  bool _disposed = false;

  /// A shell on this machine: neither a saved host nor an address.
  bool get isLocal => hostId == null && target == null;

  /// Reached by SSH, as far as is known (what connecting said, or the
  /// address typed): what files, tunnels and the like need.
  bool get overSsh =>
      !isLocal &&
      (connected?.protocol ?? target?.protocol ?? ProtocolKind.ssh) ==
          ProtocolKind.ssh;

  bool get isDisposed => _disposed;

  /// Starts the session in Rust: its events.
  @protected
  Stream<SessionEvent> open();

  /// Ends the session in Rust.
  @protected
  void stop();

  /// Connects (or reconnects, keeping what is on view).
  void start() {
    phase = everConnected && !isLocal ? Phase.reconnecting : Phase.connecting;
    stage = null;
    banner = null;
    connected = null;
    // Its shell ended: what comes is another.
    if (closed != null && closed!.failure == null) persistent = null;
    closed = null;
    error = null;
    errorCause = null;
    reconnectAt = null;
    cancelled = false;
    together = 1;
    prompts.clear();
    unawaited(_events?.cancel());
    _events = open().listen(
      onEvent,
      onError: (Object e) {
        phase = Phase.closed;
        error = errorDetails(e);
        errorCause = e;
        notify();
      },
    );
    notify();
  }

  /// Tries again now. One that is waiting for its next try goes on being
  /// the same connection, which does not end if this one fails.
  void retryNow() {
    if (reconnectAt == null) return start();
    reconnectAt = null;
    hurry();
    notify();
  }

  /// Tells the core not to wait for the next try.
  @protected
  void hurry() => start();

  @protected
  @mustCallSuper
  void onEvent(SessionEvent e) {
    switch (e.kind) {
      case SessionEventKind.route:
        route = e.route;
      // The terminal types what was waiting for it, and says the other in a
      // line of its own (TerminalController).
      case SessionEventKind.moshUp:
      case SessionEventKind.moshFallback:
      // It reads its log again with each event.
      case SessionEventKind.log:
        break;
      case SessionEventKind.stage:
        // One that joins another's login may find it further on.
        if (e.stage?.stage == StageKind.connecting ||
            e.stage?.hop != stage?.hop) {
          banner = null;
        }
        stage = e.stage;
        reconnectAt = null;
      case SessionEventKind.banner:
        banner = e.banner;
      case SessionEventKind.prompt:
        if (app.securityState().phase
            case VaultPhase.legacy || VaultPhase.unlocked) {
          prompts.add(e.prompt!);
        }
      case SessionEventKind.promptGone:
        prompts.removeWhere((p) => p.id == e.promptGone);
      case SessionEventKind.together:
        together = e.together ?? 1;
      case SessionEventKind.connected:
        phase = Phase.connected;
        together = 1;
        connected = e.connected;
        // Until this one is asked, that was of the one before.
        rttMs = null;
        // Mosh's shell is in no tmux, whatever the one before the cut was in.
        if (e.connected?.mosh ?? false) persistent = null;
        stage = null;
        banner = null;
        reconnecting = null;
        reconnectAt = null;
        everConnected = true;
        stalledSince = null;
        final down = _downSince;
        if (down != null) {
          backAt = DateTime.now();
          lastOutage = backAt!.difference(down);
          _downSince = null;
        }
      case SessionEventKind.health:
        final h = e.health!;
        if (h.stalled) {
          stalledSince ??= DateTime.now().subtract(
            Duration(milliseconds: h.silentMs.toInt()),
          );
        } else {
          stalledSince = null;
          if (h.rttMs case final rtt?) {
            rttMs = rtt;
            rttHistory.add(rtt);
            if (rttHistory.length > rttKept) rttHistory.removeAt(0);
          }
        }
      case SessionEventKind.hops:
        hopRttMs = e.hopRttMs;
      case SessionEventKind.hostsChanged:
        hostsChanged.value++;
        if (e.unknownSystems.isNotEmpty) {
          systemsNotTold.value = e.unknownSystems;
        }
      case SessionEventKind.persistent:
        persistent = e.persistent;
      case SessionEventKind.reconnecting:
        final r = e.reconnecting!;
        // From when it stopped answering, if it did before it was lost.
        _downSince ??= stalledSince ?? DateTime.now();
        stalledSince = null;
        hopRttMs = const [];
        phase = Phase.reconnecting;
        together = 1;
        reconnecting = r;
        stage = null;
        banner = null;
        reconnectAt = r.awaitingUnlock
            ? null
            : DateTime.now().add(Duration(milliseconds: r.delayMs.toInt()));
      case SessionEventKind.started:
        phase = Phase.running;
        everConnected = true;
      case SessionEventKind.closed:
        phase = Phase.closed;
        together = 1;
        closed = e.closed;
        stalledSince = null;
        hopRttMs = const [];
        _downSince = null;
        stage = null;
        reconnecting = null;
        reconnectAt = null;
        // Questions of a session that is gone cannot be answered.
        prompts.clear();
    }
    notify();
  }

  /// The vault locked: the core let go of its questions, and what was being
  /// answered goes from the screen with them.
  void dropPrompts() {
    if (prompts.isEmpty) return;
    prompts.clear();
    notify();
  }

  /// Gives up on the connection (or its reconnection).
  void cancel() {
    unawaited(_events?.cancel());
    stop();
    phase = Phase.closed;
    cancelled = true;
    together = 1;
    stalledSince = null;
    _downSince = null;
    stage = null;
    banner = null;
    reconnecting = null;
    reconnectAt = null;
    prompts.clear();
    notify();
  }

  bool get canRememberSecrets => app.securityState().phase.name == 'unlocked';
  void answer(PromptView prompt, PromptAnswer answer, {bool remember = false}) {
    prompts.remove(prompt);
    if (remember) {
      app.answerRemember(promptId: prompt.id, answer: answer);
    } else {
      app.answer(promptId: prompt.id, answer: answer);
    }
    notify();
  }

  void notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_events?.cancel());
    super.dispose();
  }
}
