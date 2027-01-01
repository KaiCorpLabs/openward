import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/vault.dart' show ProtocolKind;
import 'package:vaelik/tabs/messages.dart';
import 'package:vaelik/terminal/controller.dart';

import 'fakes.dart';

ConnectedView _up({required bool mosh}) => ConnectedView(
  protocol: ProtocolKind.ssh,
  mosh: mosh,
  host: 'web-1.example.com',
  port: 22,
  kex: 'mlkem768x25519-sha256',
  postQuantum: true,
  cipher: 'chacha20-poly1305',
  hostKeyAlgorithm: 'ssh-ed25519',
  fingerprint: 'SHA256:abc',
  trust: TrustKind.known,
  ca: '',
  hops: 1,
  connectMs: 42,
);

final _connected = _up(mosh: false);
final _overMosh = _up(mosh: true);

PromptView _prompt(int id) => PromptView(
  id: BigInt.from(id),
  kind: PromptKind.password,
  label: 'web-1',
  host: 'web-1.example.com',
  port: 22,
  user: 'deploy',
  algorithm: '',
  fingerprint: '',
  key: '',
  name: '',
  instructions: '',
  questions: const [],
  retry: false,
  knownTypes: const [],
  inDoubt: null,
);

const _lost = FailureView(
  kind: FailureKind.network,
  message: 'no answer for 20 s',
  label: 'web-1',
  host: 'web-1.example.com',
  port: 22,
  user: 'deploy',
  algorithm: '',
  fingerprint: '',
  key: '',
  methods: [],
  reason: '',
  previous: [],
  seconds: 20,
  expiredCertificate: '',
);

HealthView _rtt(int ms) =>
    HealthView(stalled: false, silentMs: BigInt.zero, rttMs: ms);

void main() {
  late FakeVaelik app;
  late TerminalController c;

  setUp(() {
    app = FakeVaelik();
    c = TerminalController(app: app, label: 'web-1', hostId: 'h1');
    addTearDown(c.dispose);
  });

  Future<void> send(SessionEvent e) async {
    app.lastEvents.add(e);
    await pumpEventQueue();
  }

  test('from connecting to a running shell, a question on the way', () async {
    var told = 0;
    c.addListener(() => told++);
    c.start();
    expect(app.calls, ['connect h1']);
    expect(c.phase, Phase.connecting);

    await send(event(SessionEventKind.route, route: ['bastion', 'web-1']));
    expect(c.route, ['bastion', 'web-1']);
    await send(
      event(
        SessionEventKind.stage,
        stage: const StageView(
          hop: 1,
          hops: 2,
          label: 'web-1',
          stage: StageKind.authenticating,
        ),
      ),
    );
    expect(c.stage?.stage, StageKind.authenticating);

    await send(event(SessionEventKind.prompt, prompt: _prompt(7)));
    expect(c.prompts.single.id, BigInt.from(7));
    c.answer(
      c.prompts.single,
      const PromptAnswer(kind: AnswerKind.cancel, texts: []),
    );
    expect(c.prompts, isEmpty);
    expect(app.calls.last, 'answer 7');

    await send(event(SessionEventKind.connected, connected: _connected));
    expect(c.phase, Phase.connected);
    expect(c.stage, isNull);
    expect(c.everConnected, isTrue);
    await send(event(SessionEventKind.started));
    expect(c.phase, Phase.running);
    expect(told, greaterThanOrEqualTo(6));
  });

  test('a question that another session of the host answered goes', () async {
    c.start();
    expect(c.together, 1);
    await send(event(SessionEventKind.together, together: 3));
    expect(c.together, 3);
    await send(event(SessionEventKind.prompt, prompt: _prompt(7)));
    await send(event(SessionEventKind.promptGone, promptGone: BigInt.from(6)));
    expect(c.prompts, hasLength(1), reason: 'that was another');
    await send(event(SessionEventKind.promptGone, promptGone: BigInt.from(7)));
    expect(c.prompts, isEmpty);
    expect(app.calls, isNot(contains('answer 7')));
    await send(event(SessionEventKind.connected, connected: _connected));
    expect(c.together, 1);
  });

  test(
    'round trips: the last thirty kept, and one well above the usual',
    () async {
      c.start();
      for (var i = 0; i < 40; i++) {
        await send(event(SessionEventKind.health, health: _rtt(20)));
      }
      expect(c.rttHistory, hasLength(ConnectionController.rttKept));
      expect(c.usualRttMs, 20);
      expect(c.rttHigh, isFalse);
      await send(event(SessionEventKind.health, health: _rtt(150)));
      expect(c.rttMs, 150);
      expect(c.rttHigh, isTrue);
    },
  );

  test(
    'the last round trip is of this connection, not of the one before',
    () async {
      c.start();
      await send(event(SessionEventKind.connected, connected: _connected));
      await send(event(SessionEventKind.health, health: _rtt(20)));
      expect(c.rttMs, 20);
      await send(event(SessionEventKind.connected, connected: _overMosh));
      expect(c.rttMs, isNull);
      expect(c.rttHistory, [20], reason: 'the usual one is still of use');
    },
  );

  test('stalled, lost and back: the time away is told, from when it '
      'stopped answering', () async {
    c.comebackLine = (at, away) => 'back after ${away.inSeconds} s';
    c.start();
    await send(event(SessionEventKind.connected, connected: _connected));
    await send(event(SessionEventKind.started));

    await send(
      event(
        SessionEventKind.health,
        health: HealthView(stalled: true, silentMs: BigInt.from(5000)),
      ),
    );
    final stalled = c.stalledSince!;
    expect(
      DateTime.now().difference(stalled).inSeconds,
      inInclusiveRange(4, 6),
    );

    await send(
      event(
        SessionEventKind.reconnecting,
        reconnecting: ReconnectingView(
          attempt: 1,
          delayMs: BigInt.from(1000),
          reason: _lost,
          awaitingUnlock: false,
        ),
      ),
    );
    expect(c.phase, Phase.reconnecting);
    expect(c.stalledSince, isNull);
    expect(c.reconnectingSince, stalled);
    expect(c.reconnectAt, isNotNull);

    // A new shell after the cut: a line on the screen says so. Only one,
    // though the first connection lets no more shells in.
    await send(event(SessionEventKind.route, route: ['web-1']));
    for (var i = 0; i < 2; i++) {
      await send(
        event(
          SessionEventKind.stage,
          stage: const StageView(
            hop: 0,
            hops: 1,
            label: 'web-1',
            stage: StageKind.openingShell,
          ),
        ),
      );
    }
    expect(app.sessions.single.notes.single, contains('back after 5 s'));

    await send(event(SessionEventKind.connected, connected: _connected));
    expect(c.phase, Phase.connected);
    expect(c.lastOutage!.inSeconds, inInclusiveRange(4, 6));
    expect(c.reconnectingSince, isNull);
  });

  /// With the vault locked nothing is tried, so there is no countdown; once
  /// it is unlocked the session comes back as from any other cut.
  test('lost with the vault locked: waits for it, then comes back', () async {
    final l = AppLocalizationsEs();
    c.start();
    await send(event(SessionEventKind.connected, connected: _connected));
    await send(event(SessionEventKind.started));
    await send(
      event(
        SessionEventKind.reconnecting,
        reconnecting: ReconnectingView(
          attempt: 0,
          delayMs: BigInt.zero,
          reason: _lost,
          awaitingUnlock: true,
        ),
      ),
    );
    expect(c.phase, Phase.reconnecting);
    expect(c.awaitingUnlock, isTrue);
    expect(c.reconnectAt, isNull, reason: 'nothing to count down to');
    expect(statusText(l, c), l.awaitingUnlock);

    await send(
      event(
        SessionEventKind.stage,
        stage: const StageView(
          hop: 0,
          hops: 1,
          label: 'web-1',
          stage: StageKind.connecting,
        ),
      ),
    );
    expect(c.awaitingUnlock, isFalse);
    expect(statusText(l, c), isNot(l.awaitingUnlock));
    await send(event(SessionEventKind.connected, connected: _connected));
    expect(c.phase, Phase.connected);
  });

  test('closed: questions go, and giving up stops the session', () async {
    c.start();
    await send(event(SessionEventKind.prompt, prompt: _prompt(1)));
    await send(
      event(SessionEventKind.closed, closed: const ClosedView(failure: _lost)),
    );
    expect(c.phase, Phase.closed);
    expect(c.prompts, isEmpty);
    expect(c.closed?.failure?.message, 'no answer for 20 s');

    c.start();
    expect(c.phase, Phase.connecting, reason: 'never connected');
    c.cancel();
    expect(c.cancelled, isTrue);
    expect(c.phase, Phase.closed);
    expect(app.sessions.single.closed, isTrue);
  });

  test('an error before the session starts is kept to be told', () async {
    c.start();
    app.lastEvents.addError(StateError('a loop of jumps'));
    await pumpEventQueue();
    expect(c.phase, Phase.closed);
    expect(c.error, contains('a loop of jumps'));
    expect(c.errorCause, isA<StateError>());
  });

  test(
    'pending startup consent holds both startup and queued commands',
    () async {
      final decision = Completer<StartupCommand?>();
      c.startup = () => decision.future;
      c.sendWhenUp = (text: 'reviewed multi-host command', enter: true);
      c.start();
      await send(event(SessionEventKind.connected, connected: _connected));
      expect(app.sessions.single.sentTexts, isEmpty);
      decision.complete((text: 'reviewed startup', cancelled: false));
      await pumpEventQueue();
      expect(app.sessions.single.sentTexts, [
        'reviewed startup\n',
        'reviewed multi-host command\n',
      ]);
      expect(c.sentFromOutside, 2);
    },
  );

  test('denied startup consent drops queued execution as well', () async {
    final decision = Completer<StartupCommand?>();
    var lost = 0;
    c.onQueuedLost = () => lost++;
    c.startup = () => decision.future;
    c.sendWhenUp = (text: 'queued command', enter: true);
    c.start();
    await send(event(SessionEventKind.connected, connected: _connected));
    expect(lost, 0);
    decision.complete((text: null, cancelled: true));
    await pumpEventQueue();
    expect(lost, 1);
    expect(app.sessions.single.sentTexts, isEmpty);
    expect(app.sessions.single.pastedTexts, isEmpty);
  });

  test(
    'approval for a closed shell cannot execute after reconnecting',
    () async {
      final old = Completer<StartupCommand?>();
      final next = Completer<StartupCommand?>();
      var lost = 0;
      c.onQueuedLost = () => lost++;
      c.startup = () => old.future;
      c.sendWhenUp = (text: 'old queued command', enter: true);
      c.start();
      await send(event(SessionEventKind.connected, connected: _connected));
      await send(event(SessionEventKind.closed, closed: const ClosedView()));
      c.startup = () => next.future;
      c.start();
      await send(event(SessionEventKind.connected, connected: _connected));
      old.complete((text: 'old approval', cancelled: false));
      await pumpEventQueue();
      expect(lost, 1);
      expect(app.sessions.single.sentTexts, isEmpty);
      next.complete((text: 'new approval', cancelled: false));
      await pumpEventQueue();
      expect(app.sessions.single.sentTexts, ['new approval\n']);
      expect(lost, 1, reason: 'nothing waited for this one');
    },
  );

  test('what was approved for a connection that failed is not sent when it '
      'is tried again', () async {
    c.sendWhenUp = (text: 'uptime', enter: true);
    c.start();
    await send(
      event(SessionEventKind.closed, closed: const ClosedView(failure: _lost)),
    );
    expect(c.sendWhenUp, isNotNull, reason: 'its card still tells of it');
    c.start();
    expect(c.sendWhenUp, isNull);
    await send(event(SessionEventKind.connected, connected: _connected));
    expect(app.sessions.single.sentTexts, isEmpty);
  });

  test('locked, what waited for the connection goes, from its card too', () {
    c.sendWhenUp = (text: 'uptime', enter: true);
    c.start();
    var told = 0;
    c.addListener(() => told++);
    c.redact();
    expect(c.sendWhenUp, isNull);
    expect(told, 1);
  });

  /// ROW-1, ROW-2: `mosh-client` runs, which is not that its server is there.
  group('over Mosh', () {
    late int asked, lost;

    setUp(() async {
      asked = lost = 0;
      c.onQueuedLost = () => lost++;
      c.startup = () {
        asked++;
        return (text: 'startup', cancelled: false);
      };
      c.sendWhenUp = (text: 'uptime', enter: true);
      c.start();
      await send(event(SessionEventKind.connected, connected: _overMosh));
      expect(asked, 0);
      expect(c.shellReady, isFalse);
      expect(app.sessions.single.sentTexts, isEmpty);
    });

    test(
      'what waits for the shell is typed once its server is there',
      () async {
        for (var i = 0; i < 2; i++) {
          await send(event(SessionEventKind.moshUp));
          expect(asked, 1);
          expect(c.shellReady, isTrue);
          expect(app.sessions.single.sentTexts, ['startup\n', 'uptime\n']);
        }
      },
    );

    test('without UDP, it is typed once in the shell over SSH', () async {
      await send(event(SessionEventKind.moshFallback));
      expect(app.sessions.single.sentTexts, isEmpty);
      await send(event(SessionEventKind.connected, connected: _connected));
      expect(asked, 1);
      expect(lost, 0);
      expect(app.sessions.single.sentTexts, ['startup\n', 'uptime\n']);
    });

    test('left on the line, it is pasted once', () async {
      c.sendWhenUp = (text: 'uptime', enter: false);
      await send(event(SessionEventKind.moshFallback));
      await send(event(SessionEventKind.connected, connected: _connected));
      expect(app.sessions.single.sentTexts, ['startup\n']);
      expect(app.sessions.single.pastedTexts, ['uptime']);
    });

    test('closed before that, it does not wait for another shell', () async {
      await send(event(SessionEventKind.closed, closed: const ClosedView()));
      expect(lost, 1);
      c.start();
      await send(event(SessionEventKind.connected, connected: _connected));
      expect(app.sessions.single.sentTexts, ['startup\n']);
    });

    test('given up before that, neither', () async {
      c.cancel();
      c.start();
      await send(event(SessionEventKind.connected, connected: _connected));
      expect(app.sessions.single.sentTexts, ['startup\n']);
    });
  });

  test('back over Mosh after a cut, the shell is not in the tmux of the one '
      'before', () async {
    c.startup = () => (text: 'startup', cancelled: false);
    c.start();
    Future<void> tmux(PersistenceKind state) => send(
      event(
        SessionEventKind.persistent,
        persistent: PersistentView(session: 'vk-1', state: state),
      ),
    );
    await tmux(PersistenceKind.resumed);
    await send(event(SessionEventKind.connected, connected: _connected));
    expect(app.sessions.single.sentTexts, isEmpty);
    await send(
      event(
        SessionEventKind.reconnecting,
        reconnecting: ReconnectingView(
          attempt: 1,
          delayMs: BigInt.from(1000),
          reason: _lost,
          awaitingUnlock: false,
        ),
      ),
    );
    expect(c.persistent?.inTmux, isTrue, reason: 'it says the work is kept');
    await send(event(SessionEventKind.connected, connected: _overMosh));
    expect(c.persistent, isNull);
    expect(c.leftTmux, 'vk-1');
    await send(event(SessionEventKind.moshUp));
    expect(app.sessions.single.sentTexts, ['startup\n']);

    // Mosh gave way after all, and the session was found again.
    await tmux(PersistenceKind.resumed);
    expect(c.leftTmux, isNull);
  });

  test('a session that a signal ended says which', () async {
    final l = AppLocalizationsEs();
    c.start();
    await send(event(SessionEventKind.connected, connected: _connected));
    await send(
      event(SessionEventKind.closed, closed: const ClosedView(signal: 'KILL')),
    );
    expect(statusText(l, c), l.sessionClosedSignal('KILL'));
    expect(statusText(l, c), contains('KILL'));
  });
}
