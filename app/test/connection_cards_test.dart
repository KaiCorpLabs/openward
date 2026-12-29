// The cards over a terminal: what is typed in one outlives the redraws of
// its pane (UI-125), and the one of a lost connection folds to read what
// is under it (DS-117).
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/core/address.dart';
import 'package:openward/core/platform.dart';
import 'package:openward/core/settings.dart';
import 'package:openward/l10n/app_localizations.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/tabs/connection_motion.dart';
import 'package:openward/tabs/connection_panels.dart';
import 'package:openward/tabs/find_bar.dart';
import 'package:openward/tabs/prompt_card.dart';
import 'package:openward/tabs/session_view.dart';
import 'package:openward/tabs/tabs.dart';
import 'package:openward/terminal/controller.dart';
import 'package:openward/terminal/terminal_pane.dart';

import 'fakes.dart';
import 'phone.dart';
import 'sftp_fakes.dart' show sftpConnected, sftpCut;

/// A session with something selected, that keeps what the mouse does.
class _Session extends PhoneSession {
  int presses = 0;
  int scrolled = 0;

  @override
  void selectPress({required double x, required double y}) => presses++;

  @override
  String? selectionText() => 'the output';

  @override
  void scrollHistory({required int lines}) => scrolled += lines;
}

class _Core extends PhoneCore {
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

SessionEvent _cut(int attempt) => event(
  SessionEventKind.reconnecting,
  reconnecting: ReconnectingView(
    attempt: attempt,
    delayMs: BigInt.from(30000),
    reason: sftpCut.reconnecting!.reason,
    awaitingUnlock: false,
  ),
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
  Future<void> show(WidgetTester tester, {SessionTab? tab}) async {
    c.start();
    await startPhone(
      tester,
      ref,
      size: const Size(1200, 800),
      home: Scaffold(body: TabView(tab: tab ?? SessionTab(c))),
    );
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 2));
  }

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
    await end(tester);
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
      await send(tester, banner);
      expect(find.text('«web-1» dice:'), findsOneWidget);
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
}
