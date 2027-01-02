// The cards over a terminal: what is typed in one outlives the redraws of
// its pane (UI-125), the one of a lost connection folds to read what is
// under it (DS-117), the route is drawn whole (DS-137), a key that changed
// is told once (DS-149) and so is a server that does not answer (DS-150).
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/tabs/connection_motion.dart';
import 'package:vaelik/tabs/connection_panels.dart';
import 'package:vaelik/tabs/drag.dart';
import 'package:vaelik/tabs/find_bar.dart';
import 'package:vaelik/tabs/pane_header.dart';
import 'package:vaelik/tabs/prompt_card.dart';
import 'package:vaelik/tabs/session_view.dart';
import 'package:vaelik/tabs/status_bar.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/ui/confirm.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/wolf.dart';

import 'fakes.dart';
import 'phone.dart';
import 'sftp_fakes.dart' show sftpConnected, sftpCut;

/// A session with something selected, that keeps what the mouse does.
class _Session extends PhoneSession {
  int presses = 0;
  int scrolled = 0;
  int selectedAll = 0;

  @override
  void selectAll() => selectedAll++;

  @override
  void selectPress({required double x, required double y}) => presses++;

  @override
  bool hasSelection() => true;

  @override
  String? selectionText() => 'the output';

  @override
  void scrollHistory({required int lines}) => scrolled += lines;
}

class _Core extends PhoneCore {
  /// Where a new key was trusted.
  final trusted = <String>[];

  @override
  Future<void> trustHostKey({
    required String host,
    required int port,
    required String key,
    List<String>? previousKeys,
  }) async {
    trusted.add('$host:$port');
    tellChange();
  }

  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = _Session();
    sessions.add(s);
    return s;
  }
}

PromptView _password(int id) => PromptView(
  id: BigInt.from(id),
  kind: PromptKind.password,
  label: 'web-1',
  host: '10.0.0.1',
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

SessionEvent _cut(int attempt, {FailureView? reason}) => event(
  SessionEventKind.reconnecting,
  reconnecting: ReconnectingView(
    attempt: attempt,
    delayMs: BigInt.from(30000),
    reason: reason ?? sftpCut.reconnecting!.reason,
    awaitingUnlock: false,
  ),
);

/// What the core says when it could not read what is known of the host.
final _unread = _failure(
  FailureKind.network,
  net: NetKind.knownHosts,
  message: 'web-1: /home/ana/.ssh/known_hosts: Too many open files',
);

FailureView _failure(
  FailureKind kind, {
  NetKind? net,
  required String message,
}) => FailureView(
  kind: kind,
  net: net,
  message: message,
  label: 'web-1',
  host: '',
  port: 0,
  user: '',
  algorithm: '',
  fingerprint: '',
  key: '',
  methods: const [],
  reason: '',
  previous: const [],
  seconds: 0,
  expiredCertificate: '',
);

final _stage = event(
  SessionEventKind.stage,
  stage: const StageView(
    hop: 0,
    hops: 1,
    label: 'web-1',
    stage: StageKind.connecting,
  ),
);

void main() {
  setUpAll(initPhone);

  late _Core core;
  late ProviderContainer ref;
  late TerminalController c;
  late _Session session;
  setUp(() {
    Device.debugMobile = false;
    ref = phoneContainer(core = _Core());
    c = TerminalController(
      app: core,
      label: 'web-1',
      target: const QuickTarget(address: '10.0.0.1'),
    );
    session = c.session as _Session;
  });
  tearDown(() => Device.debugMobile = null);

  Finder key(String k) => find.byKey(ValueKey(k));
  final card = key('pane.reconnect');
  final pill = key('pane.reconnect.pill');

  Future<void> send(
    WidgetTester tester,
    SessionEvent e, {
    TerminalController? to,
  }) async {
    core.events[(to ?? c).session as _Session]!.add(e);
    await tester.pump();
    await tester.pump();
  }

  /// The tab with [c], started, on a desktop's window.
  Future<void> show(
    WidgetTester tester, {
    SessionTab? tab,
    Size size = const Size(1200, 800),
  }) async {
    c.start();
    await startPhone(
      tester,
      ref,
      size: size,
      home: Scaffold(body: TabView(tab: tab ?? SessionTab(c))),
    );
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  }

  testWidgets('what floats has the soft edge, not the one of a control', (
    tester,
  ) async {
    final colors = OwThemes.grafito.colors;
    await startPhone(
      tester,
      ref,
      home: const Scaffold(body: OverlayPanel(width: 300, child: Text('said'))),
    );
    final box =
        tester
                .widgetList<Container>(
                  find.ancestor(
                    of: find.text('said'),
                    matching: find.byType(Container),
                  ),
                )
                .first
                .decoration!
            as BoxDecoration;
    expect(box.border, Border.all(color: colors.outline));
    await end(tester);
  });

  testWidgets('the broadcast band is written in the ink of its warning', (
    tester,
  ) async {
    final other = TerminalController(app: core, label: 'local');
    final tab = SessionTab.withPanes(
      Panes.of(PaneSplit(Axis.horizontal, Pane(c), Pane(other))),
    );
    tab.panes.setBroadcast(true);
    await show(tester, tab: tab);
    final exit = tester.widget<TextButton>(key('broadcast.exit'));
    expect(
      exit.style!.backgroundColor!.resolve({}),
      OwThemes.grafito.colors.onWarn,
    );
    await tester.pumpWidget(const SizedBox());
    other.dispose();
    await end(tester);
  });

  testWidgets('a password half typed outlives the redraws of its pane', (
    tester,
  ) async {
    final other = TerminalController(app: core, label: 'local');
    final second = Pane(other);
    final tab = SessionTab.withPanes(
      Panes.of(PaneSplit(Axis.horizontal, Pane(c), second)),
    );
    await show(tester, tab: tab);
    await send(tester, event(SessionEventKind.prompt, prompt: _password(7)));
    await tester.enterText(find.byType(TextField), 'half-typ');

    c.notify();
    await tester.pump();
    expect(find.text('half-typ'), findsOneWidget);
    tab.panes.focus(second);
    await tester.pump();
    await tester.pump();
    expect(find.text('half-typ'), findsOneWidget);

    // Another question starts with nothing typed.
    await send(tester, event(SessionEventKind.prompt, prompt: _password(8)));
    expect(find.text('half-typ'), findsOneWidget);
    c.answer(
      c.prompts.first,
      const PromptAnswer(kind: AnswerKind.cancel, texts: []),
    );
    await tester.pump();
    expect(find.byType(PromptCard), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    other.dispose();
    await end(tester);
  });

  testWidgets('a question that two panes show is typed in the active one', (
    tester,
  ) async {
    final es = lookupAppLocalizations(const Locale('es'));
    final other = TerminalController(
      app: core,
      label: 'web-1',
      target: const QuickTarget(address: '10.0.0.1'),
    );
    final first = Pane(c);
    final second = Pane(other);
    final tab = SessionTab.withPanes(
      Panes.of(PaneSplit(Axis.horizontal, first, second)),
    );
    tab.panes.focus(first);
    other.start();
    await show(tester, tab: tab);
    for (final (i, to) in [c, other].indexed) {
      await send(tester, event(SessionEventKind.together, together: 2), to: to);
      await send(
        tester,
        event(SessionEventKind.prompt, prompt: _password(7 + i)),
        to: to,
      );
    }
    expect(find.text(es.togetherAnswer(2)), findsNWidgets(2));
    List<String> typed() => [
      for (final field in tester.widgetList<TextField>(find.byType(TextField)))
        field.controller!.text,
    ];

    tester.testTextInput.enterText('one');
    await tester.pump();
    expect(typed(), ['one', '']);
    // As the shortcut for the next pane does.
    tab.panes.focus(second);
    ref.read(tabsProvider.notifier).focusActive(tab);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    tester.testTextInput.enterText('two');
    await tester.pump();
    expect(typed(), ['one', 'two']);

    // Answered in the second: the first has nothing to ask.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(core.calls.last, 'answer 8');
    await send(
      tester,
      event(SessionEventKind.promptGone, promptGone: BigInt.from(7)),
    );
    expect(find.byType(PromptCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
    other.dispose();
    await end(tester);
  });

  testWidgets('a question does not take the keyboard from an open drawer', (
    tester,
  ) async {
    c.start();
    final scaffold = GlobalKey<ScaffoldState>();
    await startPhone(
      tester,
      ref,
      size: const Size(1200, 800),
      home: Scaffold(
        key: scaffold,
        drawer: const Drawer(),
        body: TabView(tab: SessionTab(c)),
      ),
    );
    scaffold.currentState!.openDrawer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await send(tester, event(SessionEventKind.prompt, prompt: _password(7)));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isFalse);
    // It has it once the drawer is gone.
    scaffold.currentState!.closeDrawer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(field.focusNode!.hasFocus, isTrue);
    await end(tester);
  });

  testWidgets('«Conectando» shows at 400 ms though stages keep coming', (
    tester,
  ) async {
    await show(tester); // 100 ms
    await tester.pump(const Duration(milliseconds: 150));
    await send(tester, _stage);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ConnectingCard), findsNothing);
    await send(tester, _stage);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ConnectingCard), findsOneWidget);
    expect(tester.widget<Wolf>(find.byType(Wolf)).pose, WolfPose.connecting);
    await end(tester);
  });

  testWidgets('beside another terminal, «Conectando» has no wolf', (
    tester,
  ) async {
    final other = TerminalController(app: core, label: 'local');
    await show(
      tester,
      tab: SessionTab.withPanes(
        Panes.of(PaneSplit(Axis.horizontal, Pane(c), Pane(other))),
      ),
    );
    await send(tester, _stage);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ConnectingCard), findsOneWidget);
    expect(find.byType(Wolf), findsNothing);
    await end(tester);
    other.dispose();
  });

  testWidgets('in a low window, «Conectando» keeps its room for «Cancelar»', (
    tester,
  ) async {
    await show(tester, size: const Size(760, 480));
    await send(tester, _stage);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ConnectingCard), findsOneWidget);
    expect(find.byType(Wolf), findsNothing);
    final pane = tester.getRect(find.byType(OverPane));
    final cancel = tester.getRect(find.text('Cancelar'));
    expect(pane.expandToInclude(cancel), pane);
    await end(tester);
  });

  group('a command that waits for the connection', () {
    final es = lookupAppLocalizations(const Locale('es'));

    testWidgets('is on the card while it connects, to be dropped', (
      tester,
    ) async {
      c.sendWhenUp = (text: 'uptime', enter: true);
      await show(tester);
      await send(tester, _stage);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(es.commandWaiting), findsOneWidget);
      expect(find.text('uptime'), findsOneWidget);
      await tester.tap(key('connection.queued.drop'));
      await tester.pump();
      expect(c.sendWhenUp, isNull);
      expect(c.phase, Phase.connecting, reason: 'it goes on connecting');
      expect(key('connection.queued'), findsNothing);
      await end(tester);
    });

    testWidgets('is said not to have been sent once it fails', (tester) async {
      c.sendWhenUp = (text: 'uptime', enter: false);
      await show(tester);
      await send(tester, _stage);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(es.commandWaitingTyped), findsOneWidget);
      await send(
        tester,
        event(
          SessionEventKind.closed,
          closed: ClosedView(
            failure: _failure(
              FailureKind.network,
              net: NetKind.silent,
              message: 'no answer',
            ),
          ),
        ),
      );
      expect(find.text(es.commandNotSent), findsOneWidget);
      expect(find.text('uptime'), findsOneWidget);
      expect(key('connection.queued.drop'), findsNothing);
      await tester.tap(find.text(es.tryAgain));
      await send(tester, _stage);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ConnectingCard), findsOneWidget);
      expect(key('connection.queued'), findsNothing);
      await end(tester);
    });

    testWidgets('leaves «Cancelar» its room, however long it is', (
      tester,
    ) async {
      c.sendWhenUp = (text: 'echo line\n' * 40, enter: true);
      await show(tester, size: const Size(760, 560));
      await send(tester, _stage);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text(es.cancel).hitTestable(), findsOneWidget);
      await end(tester);
    });
  });

  testWidgets('the card of a lost connection folds to read the terminal', (
    tester,
  ) async {
    ref
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(copyOnSelect: true));
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await show(tester);
    await send(tester, sftpConnected);
    // As tmux or an editor: the mouse was the program's.
    c.mouseTracking = true;
    await send(tester, _cut(1));
    expect(card, findsOneWidget);
    expect(find.textContaining('Reintento 1 en'), findsOneWidget);
    expect(find.textContaining(RegExp(r'Reintento \d+ de')), findsNothing);

    await tester.tap(key('reconnect.fold'));
    await tester.pump();
    await tester.pump();
    expect(card, findsNothing);
    expect(pill, findsOneWidget);
    expect(find.textContaining('Reintento 1 en'), findsOneWidget);
    expect(key('reconnect.now'), findsOneWidget);

    // Nothing over the terminal: it selects, copies, scrolls and searches.
    final middle = tester.getCenter(find.byType(TerminalPane));
    final mouse = await tester.startGesture(
      middle,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(80, 0));
    await mouse.up();
    await tester.pump();
    expect(session.presses, 1);
    expect(copied, 'the output');
    await tester.sendEventToBinding(
      PointerScrollEvent(position: middle, scrollDelta: const Offset(0, -200)),
    );
    expect(session.scrolled, greaterThan(0));
    c.openFind();
    await tester.pump();
    expect(find.byType(FindBar), findsOneWidget);
    expect(pill, findsOneWidget);
    c.closeFind();
    await tester.pump();

    // Through the tries of the same cut, asked for or not.
    await send(tester, _stage);
    expect(pill, findsOneWidget);
    await send(tester, _cut(2));
    expect(pill, findsOneWidget);
    expect(find.textContaining('Reintento 2 en'), findsOneWidget);
    await tester.tap(key('reconnect.now'));
    await tester.pump();
    expect(pill, findsOneWidget);
    expect(card, findsNothing);
    // The connection that was waiting goes on; no other starts.
    expect(session.hurried, 1);
    expect(key('reconnect.now'), findsNothing);

    // A question is never folded.
    await send(tester, event(SessionEventKind.prompt, prompt: _password(7)));
    expect(find.byType(PromptCard), findsOneWidget);
    expect(pill, findsNothing);
    c.answer(
      c.prompts.first,
      const PromptAnswer(kind: AnswerKind.cancel, texts: []),
    );
    await tester.pump();
    expect(pill, findsOneWidget);

    // The next cut starts with its card.
    await send(tester, sftpConnected);
    expect(pill, findsNothing);
    await send(tester, _cut(1));
    expect(card, findsOneWidget);
    expect(pill, findsNothing);
    await end(tester);
  });

  testWidgets('known hosts that cannot be read are not a silent server', (
    tester,
  ) async {
    final es = lookupAppLocalizations(const Locale('es'));
    await show(tester);
    await send(tester, sftpConnected);
    Finder inCard(Finder what) => find.descendant(of: card, matching: what);
    final details = inCard(find.text(es.details));
    await send(tester, _cut(1));
    expect(inCard(find.text(es.noResponse)), findsOneWidget);
    expect(details, findsNothing);

    // It goes on trying, maybe for hours: which file it is can be seen.
    await send(tester, _cut(2, reason: _unread));
    expect(inCard(find.text(es.netKnownHosts)), findsOneWidget);
    expect(inCard(find.text(es.noResponse)), findsNothing);
    await tester.tap(details);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final path = find.textContaining('.ssh/known_hosts: Too many');
    expect(path, findsOneWidget);

    // It comes back under the dialog, which keeps the keyboard: its Enter is
    // not for the shell. The terminal has it once the dialog is gone.
    await send(tester, sftpConnected);
    await tester.pump();
    expect(card, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(path, findsNothing);
    expect(session.sent, isEmpty);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TerminalPane>(),
      isNotNull,
    );
    await end(tester);
  });

  testWidgets('a vault locked in the middle of a try says only that', (
    tester,
  ) async {
    final es = lookupAppLocalizations(const Locale('es'));
    await show(tester);
    await send(tester, sftpConnected);
    await send(
      tester,
      event(
        SessionEventKind.reconnecting,
        reconnecting: ReconnectingView(
          attempt: 1,
          delayMs: BigInt.zero,
          reason: _failure(FailureKind.other, message: 'the vault is locked'),
          awaitingUnlock: true,
        ),
      ),
    );
    // The status bar says it too, below the card.
    Finder inCard(Finder what) => find.descendant(of: card, matching: what);
    expect(card, findsOneWidget);
    expect(inCard(find.text(es.awaitingUnlock)), findsOneWidget);
    expect(inCard(find.textContaining(es.details)), findsNothing);
    await end(tester);
  });

  testWidgets('the banner of a cut leaves it to the Announcer to say it', (
    tester,
  ) async {
    final es = lookupAppLocalizations(const Locale('es'));
    final c = TerminalController(app: FakeVaelik(), label: 'web-1')
      ..phase = Phase.reconnecting
      ..reconnecting = _cut(1).reconnecting
      ..reconnectAt = DateTime.now().add(const Duration(seconds: 30));
    await tester.pumpWidget(
      MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: ReconnectBanner(controller: c)),
      ),
    );
    expect(find.textContaining(es.inputNotSent), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ReconnectBanner),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && (w.properties.liveRegion ?? false),
        ),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  test('how long it was away, in a few words', () {
    final l = lookupAppLocalizations(const Locale('es'));
    expect(awayText(l, const Duration(seconds: 40)), '40 s');
    expect(awayText(l, const Duration(seconds: 72)), '1 min 12 s');
    // A night: the seconds are nothing.
    expect(
      awayText(l, const Duration(hours: 9, minutes: 5, seconds: 12)),
      '9 h 5 min',
    );
  });

  testWidgets('the pill is reached with the keyboard', (tester) async {
    await show(tester);
    await send(tester, sftpConnected);
    await tester.pump();
    await send(tester, _cut(1));
    await tester.tap(key('reconnect.fold'));
    await tester.pump();
    await tester.pump();
    bool on(String k) {
      var found = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        found = e.widget.key == ValueKey(k);
        return !found;
      });
      return found;
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(on('reconnect.now'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(on('reconnect.unfold'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(card, findsOneWidget);
    expect(session.sent, isEmpty, reason: 'no key went to the program');
    await end(tester);
  });

  testWidgets('down for hours, it says how long and not how many tries', (
    tester,
  ) async {
    await show(tester);
    await send(tester, sftpConnected);
    await send(
      tester,
      event(
        SessionEventKind.health,
        health: HealthView(
          stalled: true,
          silentMs: BigInt.from(const Duration(hours: 3).inMilliseconds),
        ),
      ),
    );
    await send(tester, _cut(360));
    final text = find.textContaining('Sin conexión desde hace 3 h 0 min');
    expect(text, findsOneWidget);
    expect(find.textContaining('360'), findsNothing);
    await tester.tap(key('reconnect.fold'));
    await tester.pump();
    expect(text, findsOneWidget);
    expect(find.textContaining('360'), findsNothing);
    await end(tester);
  });

  testWidgets('with a mouse, what opens the pill is big enough to press', (
    tester,
  ) async {
    Device.debugMobile = false;
    c.start();
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => ReconnectPill(controller: c, onUnfold: () {}),
        ),
      ),
    );
    await send(tester, sftpConnected);
    await send(tester, _cut(1));
    // The button itself: a test's platform makes room for a finger around it.
    final button = find.descendant(
      of: key('reconnect.unfold'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(button), const Size.square(28));
    await end(tester);
  });

  testWidgets('the pill fits a narrow pane with large text', (tester) async {
    c.start();
    await startPhone(
      tester,
      ref,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            // The test font is twice as wide already.
            child: MediaQuery.withClampedTextScaling(
              minScaleFactor: 1,
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) =>
                    ReconnectPill(controller: c, onUnfold: () {}),
              ),
            ),
          ),
        ),
      ),
    );
    await send(tester, sftpConnected);
    await send(tester, _cut(1));
    expect(tester.takeException(), isNull);
    expect(key('reconnect.now').hitTestable(), findsOneWidget);
    expect(key('reconnect.unfold').hitTestable(), findsOneWidget);
    await end(tester);
  });

  // CX-130: under its host's name, as text, and only while it is of use.
  group('what the server says before it lets anyone in', () {
    const said = 'Closed until Monday.\nAsk at support.example.';
    final says = find.byType(ServerSays);
    final banner = event(
      SessionEventKind.banner,
      banner: const BannerView(label: 'web-1', text: said),
    );
    final refused = event(
      SessionEventKind.closed,
      closed: const ClosedView(
        failure: FailureView(
          kind: FailureKind.authFailed,
          message: '',
          label: 'web-1',
          host: '',
          port: 0,
          user: 'deploy',
          algorithm: '',
          fingerprint: '',
          key: '',
          methods: ['publickey'],
          reason: '',
          previous: [],
          seconds: 0,
          expiredCertificate: '',
        ),
      ),
    );

    testWidgets('is on the card while it connects, and once it fails', (
      tester,
    ) async {
      await show(tester);
      await send(tester, _stage);
      await tester.pump(const Duration(seconds: 1));
      expect(says, findsNothing);
      expect(find.byType(Wolf), findsOneWidget);
      await send(tester, banner);
      expect(find.text('«web-1» dice:'), findsOneWidget);
      expect(find.byType(Wolf), findsNothing, reason: 'its room is for this');
      expect(find.text(said), findsOneWidget);
      await send(tester, refused);
      expect(find.byType(FailureCard), findsOneWidget);
      expect(find.text(said), findsOneWidget);
      // Another try is another conversation.
      await tester.tap(find.text('Reintentar'));
      await send(tester, _stage);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ConnectingCard), findsOneWidget);
      expect(says, findsNothing);
      await end(tester);
    });

    testWidgets('goes with the password it asks for, not with a key\'s', (
      tester,
    ) async {
      await show(tester);
      await send(tester, banner);
      await send(tester, event(SessionEventKind.prompt, prompt: _password(1)));
      expect(says, findsOneWidget);
      c.dropPrompts();
      await send(
        tester,
        event(
          SessionEventKind.prompt,
          prompt: PromptView(
            id: BigInt.two,
            kind: PromptKind.passphrase,
            label: '',
            host: '',
            port: 0,
            user: '',
            algorithm: '',
            fingerprint: '',
            key: '~/.ssh/id_ed25519',
            name: '',
            instructions: '',
            questions: const [],
            retry: false,
            knownTypes: const [],
            inDoubt: null,
          ),
        ),
      );
      expect(find.byType(PromptCard), findsOneWidget);
      expect(says, findsNothing);
      await end(tester);
    });

    testWidgets('goes with the server that said it, and once it lets in', (
      tester,
    ) async {
      await show(tester);
      await send(tester, banner);
      expect(c.banner?.text, said);
      await send(tester, _stage);
      expect(c.banner, isNull, reason: 'it is at the next server');
      // Moved to another pane's login, which got further.
      await send(tester, banner);
      await send(
        tester,
        event(
          SessionEventKind.stage,
          stage: const StageView(
            hop: 1,
            hops: 2,
            label: 'db-1',
            stage: StageKind.authenticating,
          ),
        ),
      );
      expect(c.banner, isNull);
      await send(tester, banner);
      await send(tester, sftpConnected);
      expect(c.banner, isNull);
      await end(tester);
    });

    testWidgets('one that is long scrolls in its place', (tester) async {
      await show(tester);
      await send(tester, longBanner);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(says).height, lessThan(240));
      expect(find.text('Cancelar').hitTestable(), findsOneWidget);
      await end(tester);
    });
  });

  group('DS-137: the machines on the way', () {
    const names = ['Este equipo', 'bastion-de-produccion', 'web-1', 'db-1'];
    const longer = [...names, 'a', 'cache-de-respuestas.example.com'];

    /// So many machines, the last with a note, in `width`.
    Future<void> draw(
      WidgetTester tester,
      List<String> machines,
      double width,
      double text,
    ) => startPhone(
      tester,
      ref,
      size: const Size(800, 400),
      home: Center(
        child: SizedBox(
          width: width,
          child: Builder(
            builder: (context) => MediaQuery(
              // The test font is twice as wide as a real one.
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text / 2)),
              child: RouteGraphic(
                nodes: [
                  for (final (i, name) in machines.indexed)
                    RouteNode(
                      name,
                      server: i > 0,
                      sub: i == machines.length - 1 ? 'sin respuesta' : null,
                    ),
                ],
                links: List.filled(machines.length - 1, LinkState.broken),
              ),
            ),
          ),
        ),
      ),
    );

    for (final width in [454.0, 282.0, 246.0]) {
      for (final text in [1.0, 2.0]) {
        testWidgets('fit $width px, with text at $text', (tester) async {
          for (final count in [2, 3, 4, 6]) {
            await draw(tester, longer.sublist(0, count), width, text);
            expect(tester.takeException(), isNull, reason: '$count');
          }
        });
      }
    }

    testWidgets('what one says is read whole', (tester) async {
      await draw(tester, ['Este equipo', 'web-1'], 246, 1);
      for (final said in ['Este equipo', 'sin respuesta']) {
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(said), matching: find.byType(RichText)),
        );
        expect(text.didExceedMaxLines, isFalse, reason: said);
      }
      // Each name under its machine.
      for (final (name, icon) in [
        ('Este equipo', Icons.laptop_mac),
        ('web-1', Icons.dns_outlined),
      ]) {
        expect(
          tester.getCenter(find.text(name)).dx,
          closeTo(tester.getCenter(find.byIcon(icon)).dx, 1),
        );
      }
    });

    testWidgets('too many are left to the list', (tester) async {
      await draw(tester, longer, 282, 1);
      expect(find.byIcon(Icons.dns_outlined), findsNothing);
      await draw(tester, longer, 454, 1);
      expect(find.byIcon(Icons.dns_outlined), findsNWidgets(5));
    });
  });

  group('DS-149: a key that changed', () {
    final es = lookupAppLocalizations(const Locale('es'));
    final failure = find.byType(FailureCard);

    /// How much of it is seen.
    double shown(WidgetTester tester, Finder card) => tester
        .widget<Opacity>(
          find.descendant(of: card, matching: find.byType(Opacity)).first,
        )
        .opacity;

    testWidgets('has its fingerprints on the card, not in the status line', (
      tester,
    ) async {
      await show(tester);
      await send(tester, keyChanged());
      expect(failure, findsOneWidget);
      expect(
        find.descendant(
          of: failure,
          matching: find.textContaining('SHA256:', findRichText: true),
        ),
        findsNWidgets(2),
      );
      final bar = find.byType(StatusBar);
      expect(
        find.descendant(of: bar, matching: find.text(es.statusKeyChanged)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.textContaining('SHA256:')),
        findsNothing,
      );
      await end(tester);
    });

    for (final from in [es.reviewKey, es.trustNewKeyEllipsis]) {
      testWidgets('is reviewed with its card out of view, from «$from»', (
        tester,
      ) async {
        final other = TerminalController(
          app: core,
          label: 'web-1',
          target: const QuickTarget(address: '10.0.0.1'),
        )..start();
        final first = Pane(c);
        final tab = SessionTab.withPanes(
          Panes.of(PaneSplit(Axis.horizontal, first, Pane(other))),
        );
        tab.panes.focus(first);
        await show(tester, tab: tab);
        await send(tester, keyChanged());
        await send(tester, keyChanged(), to: other);
        expect(failure, findsNWidgets(2));
        final places = [
          for (final i in [0, 1]) tester.getRect(failure.at(i)),
        ];
        await tester.tap(find.text(from).first);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        // The warning goes beside the title, not over it.
        final title = tester.widget<OwDialogTitle>(find.byType(OwDialogTitle));
        expect(title.icon, Icons.gpp_maybe_outlined);
        expect(title.color, OwThemes.grafito.colors.danger);
        for (final i in [0, 1]) {
          expect(shown(tester, failure.at(i)), 0);
          expect(tester.getRect(failure.at(i)), places[i]);
        }
        await tester.tap(find.widgetWithText(OutlinedButton, es.cancel));
        await tester.pumpAndSettle();
        for (final i in [0, 1]) {
          expect(shown(tester, failure.at(i)), 1);
        }
        expect(reviewingHostKey.value, isFalse);
        await tester.pumpWidget(const SizedBox());
        other.dispose();
        await end(tester);
      });
    }

    testWidgets('trusted once its tab is gone starts nothing', (tester) async {
      await show(tester);
      await send(tester, keyChanged());
      await tester.tap(find.text(es.reviewKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text(es.checkedFingerprint));
      await tester.pump();
      c.dispose();
      await tester.tap(find.widgetWithText(FilledButton, es.trustNewKey));
      await tester.pumpAndSettle();
      expect(core.trusted, ['10.0.0.1:22'], reason: 'it was asked for');
      expect(core.calls, ['connect 10.0.0.1'], reason: 'the first time only');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    });
  });

  group('DS-150: a server that does not answer', () {
    final es = lookupAppLocalizations(const Locale('es'));
    SessionEvent health({required bool stalled}) => event(
      SessionEventKind.health,
      health: HealthView(
        stalled: stalled,
        silentMs: BigInt.from(stalled ? 5000 : 0),
      ),
    );

    testWidgets('is said in the status line, and nothing covers the terminal', (
      tester,
    ) async {
      await show(tester);
      await send(tester, sftpConnected);
      expect(find.byType(StalledBar), findsNothing);
      await send(tester, health(stalled: true));
      expect(find.byType(StalledBar), findsOneWidget);
      final said = find.textContaining(es.statusNotAnswering);
      expect(said, findsOneWidget);
      expect(
        find.descendant(of: find.byType(StatusBar), matching: said),
        findsOneWidget,
      );
      await send(tester, health(stalled: false));
      expect(find.byType(StalledBar), findsNothing);
      expect(said, findsNothing);
      await end(tester);
    });

    testWidgets('on a phone on its side, typing, over the terminal', (
      tester,
    ) async {
      Device.debugMobile = true;
      c.start();
      await startPhone(
        tester,
        ref,
        size: landscape,
        home: Scaffold(body: TabView(tab: SessionTab(c))),
      );
      await raiseKeyboard(tester, 210);
      await send(tester, sftpConnected);
      expect(find.byType(StatusBar), findsNothing);
      final said = find.textContaining(es.statusNotAnswering);
      expect(said, findsNothing);
      await send(tester, health(stalled: true));
      expect(said, findsOneWidget);
      expect(said.hitTestable(), findsNothing, reason: 'the terminal is');
      // With the keyboard away, the status line says it.
      await raiseKeyboard(tester, 0);
      expect(find.byType(StatusBar), findsOneWidget);
      expect(said, findsOneWidget);
      await send(tester, health(stalled: false));
      expect(said, findsNothing);
      expect(tester.takeException(), isNull);
      await end(tester);
    });

    testWidgets('in a pane with no room, by its mark', (tester) async {
      final other = TerminalController(
        app: core,
        label: 'db-1',
        target: const QuickTarget(address: '10.0.0.2'),
      )..start();
      final first = Pane(c);
      final tab = SessionTab.withPanes(
        Panes.of(PaneSplit(Axis.horizontal, first, Pane(other), 0.85)),
      );
      tab.panes.focus(first);
      c.start();
      await startPhone(
        tester,
        ref,
        size: const Size(640, 480),
        home: Scaffold(body: TabView(tab: tab)),
      );
      await send(tester, sftpConnected, to: other);
      await send(tester, health(stalled: true), to: other);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      other.dispose();
      await end(tester);
    });

    testWidgets('in a split, by its own pane', (tester) async {
      final other = TerminalController(
        app: core,
        label: 'db-1',
        target: const QuickTarget(address: '10.0.0.2'),
      )..start();
      final first = Pane(c);
      final second = Pane(other);
      final tab = SessionTab.withPanes(
        Panes.of(PaneSplit(Axis.horizontal, first, second)),
      );
      tab.panes.focus(first);
      await show(tester, tab: tab);
      for (final to in [c, other]) {
        await send(tester, sftpConnected, to: to);
      }
      final header = key('pane.noResponse');
      // The active one, in the status line.
      await send(tester, health(stalled: true));
      expect(header, findsNothing);
      expect(find.textContaining(es.statusNotAnswering), findsOneWidget);
      await send(tester, health(stalled: false));
      // The other one, in its header.
      await send(tester, health(stalled: true), to: other);
      expect(header, findsOneWidget);
      expect(find.textContaining(es.statusNotAnswering), findsNothing);
      tab.panes.focus(second);
      await tester.pump();
      await tester.pump();
      expect(header, findsNothing);
      expect(find.textContaining(es.statusNotAnswering), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      other.dispose();
      await end(tester);
    });
  });

  group('several panes', () {
    final es = lookupAppLocalizations(const Locale('es'));
    Finder divider(PaneSplit split) =>
        key('pane.divider.${identityHashCode(split)}');
    Finder inHeader(String name) =>
        find.descendant(of: find.byType(PaneHeader), matching: find.text(name));

    final others = <TerminalController>[];

    /// A local terminal that does not start: it has no card.
    TerminalController local(String label) {
      final other = TerminalController(app: core, label: label);
      others.add(other);
      return other;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (final other in others) {
        other.dispose();
      }
      others.clear();
      await end(tester);
    }

    SessionTab tabOf(PaneSplit root) => SessionTab.withPanes(Panes.of(root));

    testWidgets('a split in a split in a small window has room for each', (
      tester,
    ) async {
      PaneNode node = Pane(local('last'));
      for (var i = 0; i < 4; i++) {
        final pane = Pane(i == 3 ? c : local('pane $i'));
        node = PaneSplit(Axis.horizontal, pane, node, 0.15);
      }
      final root = node as PaneSplit;
      await show(tester, tab: tabOf(root), size: const Size(540, 600));
      expect(tester.takeException(), isNull);
      final headers = find.byType(PaneHeader);
      expect(headers, findsNWidgets(5));
      for (var i = 0; i < 5; i++) {
        expect(tester.getSize(headers.at(i)).width, greaterThan(80));
      }
      // There is no room to share out another way.
      final mouse = await tester.startGesture(
        tester.getCenter(divider(root)),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(10, 0));
      await mouse.moveBy(const Offset(200, 0));
      await mouse.up();
      await tester.pump();
      expect(root.ratio, 0.15);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a divider is dragged from where it is drawn', (tester) async {
      final root = PaneSplit(
        Axis.horizontal,
        Pane(c),
        Pane(local('other')),
        0.15,
      );
      await show(tester, tab: tabOf(root), size: const Size(600, 600));
      double at() => tester.getTopLeft(divider(root)).dx;
      // 15 % would be 87: too little to use.
      final edge = at();
      expect(edge, moreOrLessEquals(166, epsilon: 1));
      final mouse = await tester.startGesture(
        tester.getCenter(divider(root)),
        kind: PointerDeviceKind.mouse,
      );
      // Enough to be a drag and not a click.
      await mouse.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(at(), edge);
      await mouse.moveBy(const Offset(100, 0));
      await tester.pump();
      expect(at(), moreOrLessEquals(edge + 100, epsilon: 1));
      // The other pane keeps what it needs too.
      await mouse.moveBy(const Offset(1000, 0));
      await tester.pump();
      expect(at(), moreOrLessEquals(426, epsilon: 1));
      await mouse.up();
      await tester.pump();
      await close(tester);
    });

    testWidgets('the keys stop where the divider does, and go back at once', (
      tester,
    ) async {
      final root = PaneSplit(
        Axis.horizontal,
        Pane(c),
        PaneSplit(Axis.horizontal, Pane(local('b')), Pane(local('c'))),
      );
      final tab = tabOf(root);
      await show(tester, tab: tab, size: const Size(840, 600));
      double at() => tester.getTopLeft(divider(root)).dx;
      for (var i = 0; i < 6; i++) {
        tab.panes.grow(0.05);
        await tester.pump();
      }
      // The other two need 328 of the 820 there are.
      expect(at(), moreOrLessEquals(6 + 492, epsilon: 1));
      tab.panes.grow(-0.05);
      await tester.pump();
      expect(at(), moreOrLessEquals(6 + 451, epsilon: 1));
      await close(tester);
    });

    testWidgets('only the divider being dragged lights up', (tester) async {
      final inner = PaneSplit(
        Axis.horizontal,
        Pane(local('b')),
        Pane(local('c')),
      );
      final root = PaneSplit(Axis.horizontal, Pane(c), inner);
      await show(tester, tab: tabOf(root));
      Finder bar(PaneSplit split) =>
          find.descendant(of: divider(split), matching: find.byType(Stack));
      expect(bar(root), findsNothing);
      final mouse = await tester.startGesture(
        tester.getCenter(divider(root)),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(bar(root), findsOneWidget);
      expect(bar(inner), findsNothing);
      await mouse.up();
      await tester.pump();
      await close(tester);
    });

    testWidgets('a screen reader moves a divider as a slider', (tester) async {
      final semantics = tester.ensureSemantics();
      final root = PaneSplit(Axis.horizontal, Pane(c), Pane(local('other')));
      final tab = tabOf(root);
      await show(tester, tab: tab);
      expect(
        tester.getSemantics(divider(root)),
        isSemantics(
          label: es.dividerLabel,
          isSlider: true,
          value: es.percent(50),
          increasedValue: es.percent(55),
          decreasedValue: es.percent(45),
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      tester.semantics.increase(find.semantics.byLabel(es.dividerLabel));
      await tester.pump();
      expect(root.ratio, moreOrLessEquals(0.55));
      tester.semantics.decrease(find.semantics.byLabel(es.dividerLabel));
      await tester.pump();
      expect(root.ratio, moreOrLessEquals(0.5));
      // At an end, it goes only the other way.
      tab.panes.resize(root, 0.85);
      await tester.pump();
      expect(
        tester.getSemantics(divider(root)),
        isSemantics(
          value: es.percent(85),
          hasIncreaseAction: false,
          hasDecreaseAction: true,
        ),
      );
      await close(tester);
      semantics.dispose();
    });

    testWidgets('two alike are numbered as soon as they are', (tester) async {
      final other = local('web');
      c.customTitle = 'db';
      await show(
        tester,
        tab: tabOf(PaneSplit(Axis.horizontal, Pane(c), Pane(other))),
      );
      expect(inHeader('db'), findsOneWidget);
      expect(inHeader('web'), findsOneWidget);
      c.customTitle = 'web';
      c.notify();
      await tester.pump();
      expect(inHeader('web 1'), findsOneWidget);
      expect(inHeader('web 2'), findsOneWidget);
      // So does what follows the pointer when one is dragged.
      expect(
        [
          for (final d in tester.widgetList<WindowDraggable>(
            find.byType(WindowDraggable),
          ))
            d.data.label,
        ],
        ['web 1', 'web 2'],
      );
      await close(tester);
    });

    testWidgets('the broadcast says which, and aloud only when it changes', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final tab = tabOf(
        PaneSplit(Axis.horizontal, Pane(c), Pane(local('web'))),
      );
      c.customTitle = 'web';
      tab.panes.setBroadcast(true);
      await show(tester, tab: tab);
      final both = es.broadcastBanner(2, 2, 'web 1, web 2');
      expect(find.text(both), findsOneWidget);

      c.customTitle = 'db';
      c.notify();
      await tester.pump();
      final now = find.text(es.broadcastBanner(2, 2, 'db, web'));
      expect(now, findsOneWidget);
      expect(
        tester.getSemantics(now),
        isSemantics(label: both, isLiveRegion: true),
      );
      tab.panes.setReceives(tab.panes.leaves.last, false);
      await tester.pump();
      final one = es.broadcastBanner(1, 2, 'db');
      expect(
        tester.getSemantics(find.text(one)),
        isSemantics(label: one, isLiveRegion: true),
      );
      await close(tester);
      semantics.dispose();
    });

    testWidgets('a terminal knows whether it shares its tab', (tester) async {
      List<bool> shares() => [
        for (final t in tester.widgetList<TerminalPane>(
          find.byType(TerminalPane),
        ))
          t.inSplit?.call() ?? false,
      ];
      final second = Pane(local('other'));
      final tab = tabOf(PaneSplit(Axis.horizontal, Pane(c), second));
      await show(tester, tab: tab);
      expect(shares(), [true, true]);
      tab.panes.remove(second);
      await tester.pump();
      expect(shares(), [false]);
      await close(tester);
    });
  });

  group('a pane that closes meanwhile', () {
    final es = lookupAppLocalizations(const Locale('es'));
    late TabsNotifier tabs;
    setUp(() => tabs = ref.read(tabsProvider.notifier));

    /// A tab in front with so many local terminals.
    SessionTab open(int panes) {
      tabs.openLocal();
      final tab = ref.read(tabsProvider).current! as SessionTab;
      for (var i = 1; i < panes; i++) {
        tabs.split(Axis.horizontal);
        tabs.fillPane(tab, tab.panes.active);
      }
      return tab;
    }

    /// The tab in front, as the window has it.
    Future<void> window(WidgetTester tester) => startPhone(
      tester,
      ref,
      size: const Size(1200, 800),
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) =>
              switch (ref.watch(tabsProvider).current) {
                final SessionTab tab => TabView(key: ObjectKey(tab), tab: tab),
                _ => const SizedBox(),
              },
        ),
      ),
    );

    /// The menu of the first terminal.
    Future<void> menu(WidgetTester tester) async {
      await tester.tapAt(
        tester.getCenter(find.byType(TerminalPane).first),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> choose(WidgetTester tester, String what) async {
      await tester.tap(find.text(what));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    Future<void> exit(WidgetTester tester, Pane pane) async {
      await send(
        tester,
        event(SessionEventKind.closed, closed: const ClosedView(exitCode: 0)),
        to: pane.controller,
      );
      await tester.pump();
      await tester.pump();
    }

    for (final (what, panes) in [
      (es.splitRight, 2),
      (es.openOtherHere, 2),
      (es.selectAllText, 2),
      (es.moveToNewTab, 3),
    ]) {
      testWidgets('with its menu open: «$what» does nothing', (tester) async {
        final tab = open(panes);
        final [first, ...left] = tab.panes.leaves;
        await window(tester);
        await menu(tester);
        await exit(tester, first);
        expect(tab.panes.leaves, left);
        await choose(tester, what);
        expect(ref.read(tabsProvider).tabs, [same(tab)]);
        expect(tab.panes.leaves, left);
        expect(left, contains(tab.panes.active));
        expect((first.controller!.session as _Session).selectedAll, 0);
        await end(tester);
      });
    }

    testWidgets('and its tab: the next one is not split', (tester) async {
      final next = open(1);
      final tab = open(1);
      await window(tester);
      await menu(tester);
      await exit(tester, tab.panes.active);
      expect(ref.read(tabsProvider).current, same(next));
      await choose(tester, es.splitRight);
      expect(next.panes.isSplit, isFalse);
      await end(tester);
    });

    testWidgets('beside the one with the menu: that one still closes', (
      tester,
    ) async {
      final tab = open(2);
      await window(tester);
      await menu(tester);
      await exit(tester, tab.panes.leaves.last);
      expect(tab.panes.isSplit, isFalse);
      await choose(tester, es.closePane);
      expect(ref.read(tabsProvider).tabs, isEmpty);
      await end(tester);
    });

    testWidgets('a drag whose header is gone ends as any other', (
      tester,
    ) async {
      final other = open(1);
      final tab = open(2);
      await window(tester);
      final mouse = await tester.startGesture(
        tester.getCenter(find.byType(PaneHeader).first),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, 20));
      await mouse.moveBy(const Offset(0, 100));
      await tester.pump();
      expect(find.byType(DragGhost), findsOneWidget);
      tabs.select(0);
      await tester.pump();
      await tester.pump();
      await mouse.moveTo(const Offset(300, 400));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      expect(other.panes.leaves, hasLength(2));
      expect(tab.panes.leaves, hasLength(1));
      // Esc is of the drag only while there is one.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(dragCancelled.value, isFalse);
      await end(tester);
    });
  });

  testWidgets('the search fits a narrow pane, and keeps its field', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    c.start();
    await startPhone(
      tester,
      ref,
      size: const Size(280, 400),
      home: Scaffold(
        body: SizedBox.expand(child: PaneContent(controller: c, active: true)),
      ),
    );
    await send(tester, sftpConnected);
    c.openFind();
    await tester.pump();
    await tester.pump();
    c
      ..findText = 'error'
      ..findTotal = 12
      ..findSelected = 3
      ..notify();
    await tester.pump();
    final bar = find.byType(FindBar);
    final field = key('find.text');
    final count = lookupAppLocalizations(const Locale('es')).findCount(3, 12);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(bar).left, 12);
    expect(tester.getRect(bar).right, 268);
    expect(tester.getSize(field).width, greaterThanOrEqualTo(60));
    // The count has no room, and is still told.
    expect(find.text(count), findsNothing);
    expect(
      tester.getSemantics(find.byIcon(Icons.search)),
      isSemantics(label: count, isLiveRegion: true),
    );

    // Narrower, the arrows go too: Enter does the same.
    await turnPhone(tester, const Size(170, 400));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(bar).left, 12);
    expect(tester.getSize(field).width, greaterThanOrEqualTo(60));
    expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
    expect(find.byIcon(Icons.close).hitTestable(), findsOneWidget);

    await turnPhone(tester, const Size(800, 400));
    expect(tester.getSize(bar).width, 380);
    expect(find.text(count), findsOneWidget);
    await end(tester);
    semantics.dispose();
  });
}
