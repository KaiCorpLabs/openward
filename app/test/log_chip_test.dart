// RG-103: a pane says that its log stopped on its own, why, and what is
// missing; RG-107: with several panes typed in at once, each one's log has
// the command.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openward/history/history.dart';
import 'package:openward/l10n/app_localizations_es.dart';
import 'package:openward/logs/log_chip.dart';
import 'package:openward/src/rust/api/logs.dart';
import 'package:openward/src/rust/api/session.dart';
import 'package:openward/src/rust/frb_generated.dart';
import 'package:openward/terminal/controller.dart';
import 'package:openward/terminal/keys.dart';
import 'package:openward/terminal/terminal_pane.dart';

import 'fakes.dart';
import 'lock_fakes.dart';
import 'phone.dart';

/// A shell that shows what is typed at its prompt.
class _Shell extends QuietSession {
  String line = '';
  final commands = <String>[];

  @override
  void text({required String text}) => line += text;
  @override
  bool key({
    required int hidUsage,
    required KeyKind kind,
    required int mods,
    required String text,
    required int unshifted,
  }) {
    if (hidUsage == Hid.enter && kind == KeyKind.down) line = '';
    return true;
  }

  @override
  bool pauseLog({required bool paused}) => true;
  @override
  CellPos cursorCell() => CellPos(row: 0, col: 2 + line.length);
  @override
  TypedLine typedSince({required CellPos start}) =>
      TypedLine(text: '\$ $line'.trimRight(), after: '');
  @override
  void logCommand({required String command}) => commands.add(command);
}

class _Shells extends LockCore {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) => _Shell();
}

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  final l = AppLocalizationsEs();
  final chip = find.byKey(const ValueKey('log.chip'));
  Finder item(String name) => find.byKey(ValueKey('log.$name'));

  late LockCore core;
  late ProviderContainer ref;
  late TerminalController c;
  var done = 0;

  Future<void> show(WidgetTester tester) async {
    core = LockCore()..logList = [logEntry('log', end: LogEnd.open)];
    ref = phoneContainer(core);
    final session = PhoneSession();
    c = TerminalController.playback(app: core, label: 'web-1', session: session)
      ..phase = Phase.connected;
    addTearDown(c.dispose);
    done = 0;
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: Scaffold(
        body: Center(
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => LogChip(controller: c, onDone: () => done++),
          ),
        ),
      ),
    );
  }

  /// As the core has it now.
  Future<void> state(WidgetTester tester, LogStateView? log) async {
    (c.session as PhoneSession).log = log;
    c.readLog();
    await tester.pump();
  }

  LogStateView recording({
    LogStop? stopped,
    String? stopReason,
    bool paused = false,
    bool omitted = false,
  }) => LogStateView(
    id: 'log',
    recording: true,
    paused: paused,
    stopped: stopped,
    stopReason: stopReason,
    omitted: omitted,
  );

  String tooltip(WidgetTester tester) =>
      tester.widget<PopupMenuButton<VoidCallback>>(chip).tooltip!;

  testWidgets('one that stops says so, and why, also once it is over', (
    tester,
  ) async {
    await show(tester);
    expect(chip, findsNothing);
    await state(tester, recording());
    expect(find.text(l.logTab), findsOneWidget);
    await state(
      tester,
      recording(stopped: LogStop.failed, stopReason: 'No space left'),
    );
    expect(find.text(l.logChipStopped), findsOneWidget);
    expect(tooltip(tester), contains(l.logStopFailedText));
    await tester.tap(chip);
    await tester.pumpAndSettle();
    // Nothing goes on that could be paused; what there is can be opened.
    expect(find.text(l.logStopFailed), findsOneWidget);
    expect(item('pause'), findsNothing);
    expect(item('openThis'), findsOneWidget);
    await tester.tap(item('stopReason'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No space left'), findsOneWidget);
    // The terminal takes the keyboard back from it once it closes.
    expect(done, 0);
    await tester.tap(find.text(l.close));
    await tester.pumpAndSettle();
    expect(done, 1);

    c.phase = Phase.closed;
    await state(tester, null);
    expect(find.text(l.logChipStopped), findsOneWidget);
    // Another connection in the same tab, with its own.
    c.phase = Phase.connected;
    await state(tester, recording());
    expect(find.text(l.logTab), findsOneWidget);
    await endPhone(tester);
  });

  testWidgets('one that could not begin has a chip with nothing to open', (
    tester,
  ) async {
    await show(tester);
    await state(
      tester,
      const LogStateView(
        recording: false,
        paused: false,
        stopped: LogStop.notStarted,
        omitted: false,
      ),
    );
    expect(find.text(l.logChipStopped), findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text(l.logStopNotStarted), findsOneWidget);
    expect(item('openThis'), findsNothing);
    expect(find.byType(PopupMenuDivider), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await endPhone(tester);
  });

  testWidgets('one that met the vault being encrypted says so', (tester) async {
    await show(tester);
    await state(
      tester,
      const LogStateView(
        recording: false,
        paused: false,
        stopped: LogStop.encrypting,
        omitted: false,
      ),
    );
    expect(tooltip(tester), contains(l.logStopNotStarted));
    expect(tooltip(tester), contains(l.logStopEncryptingText));
    await endPhone(tester);
  });

  testWidgets('a gap is told, and a deleted one has no chip', (tester) async {
    await show(tester);
    await state(tester, recording(omitted: true));
    expect(find.text(l.logTab), findsOneWidget);
    expect(tooltip(tester), contains(l.logOmitted));
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.tap(item('pause'));
    await tester.pumpAndSettle();
    expect(done, 1);
    await state(
      tester,
      const LogStateView(
        id: 'log',
        recording: false,
        paused: false,
        omitted: false,
      ),
    );
    expect(chip, findsNothing);
    await endPhone(tester);
  });

  testWidgets('a pause goes on through a lock', (tester) async {
    await show(tester);
    await state(tester, recording(paused: true));
    final since = c.logPausedAt = DateTime.now();
    // Locked, nothing is told of it.
    await state(tester, null);
    await state(tester, recording(paused: true));
    expect(c.logPausedAt, since);
    await state(tester, recording());
    expect(c.logPausedAt, isNull);
    await endPhone(tester);
  });

  testWidgets('a command typed with its log paused is not in it, though '
      'it goes on before Enter', (tester) async {
    final core = _Shells();
    final ref = fakeContainer(core);
    final c = TerminalController(app: core, label: 'web-1');
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: Scaffold(body: TerminalPane(controller: c)),
    );
    final pane = tester.state<TerminalPaneState>(find.byType(TerminalPane));
    Future<void> type(String text) async {
      final all = '${pane.currentTextEditingValue!.text}$text';
      pane.updateEditingValue(
        TextEditingValue(
          text: all,
          selection: TextSelection.collapsed(offset: all.length),
        ),
      );
      await tester.pump();
    }

    Future<void> enter() async {
      pane.performAction(TextInputAction.newline);
      await tester.pump();
    }

    final commands = (c.session as _Shell).commands;
    c.pauseLog(true);
    await type('cat .env');
    c.pauseLog(false);
    await enter();
    expect(commands, isEmpty);
    // The history has nothing to do with the log.
    expect(ref.read(historyProvider).single.command, 'cat .env');
    await type('uptime');
    await enter();
    expect(commands, ['uptime']);
    // Begun after the pause.
    c.pauseLog(true);
    c.pauseLog(false);
    await type('ls');
    await enter();
    expect(commands, ['uptime', 'ls']);
    await endPhone(tester);
    c.dispose();
  });

  testWidgets('RG-107: a command typed in several panes is in the log of '
      'each', (tester) async {
    final core = _Shells();
    final ref = fakeContainer(core);
    final panes = [
      for (final name in ['web-1', 'web-2', 'web-3'])
        TerminalController(app: core, label: name),
    ];
    await startPhone(
      tester,
      ref,
      size: tablet,
      home: Scaffold(
        body: TerminalPane(
          controller: panes.first,
          mirrors: () => panes.skip(1).toList(),
        ),
      ),
    );
    final pane = tester.state<TerminalPaneState>(find.byType(TerminalPane));
    pane.updateEditingValue(
      const TextEditingValue(
        text: 'uptime',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    await tester.pump();
    pane.performAction(TextInputAction.newline);
    await tester.pump();
    for (final c in panes) {
      expect((c.session as _Shell).commands, ['uptime'], reason: c.label);
    }
    // Once in the history, whatever the panes.
    expect(ref.read(historyProvider).single.count, 1);
    await endPhone(tester);
    for (final c in panes) {
      c.dispose();
    }
  });
}
