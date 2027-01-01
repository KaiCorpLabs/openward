// What happens to what was going on when the vault locks, and once it is
// open again.

import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/home.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/import/programs.dart';
import 'package:vaelik/keys/key_dialogs.dart';
import 'package:vaelik/keys/keys.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/logs/logs.dart';
import 'package:vaelik/logs/logs_page.dart';
import 'package:vaelik/security/backups.dart';
import 'package:vaelik/security/recovery.dart';
import 'package:vaelik/security/settings.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/src/rust/api/backups.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/prompt_card.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/welcome/first_run.dart';

import 'fakes.dart';
import 'lock_fakes.dart';
import 'measure.dart';
import 'sftp_fakes.dart' show sftpCut;

/// A passphrase asked for.
PromptView question() => PromptView(
  id: BigInt.one,
  kind: PromptKind.passphrase,
  label: 'web-1',
  host: 'web-1.example.com',
  port: 22,
  user: 'deploy',
  algorithm: '',
  fingerprint: '',
  key: '~/.ssh/id_ed25519',
  name: '',
  instructions: '',
  questions: const [],
  retry: false,
  knownTypes: const [],
  inDoubt: null,
);

SshKey sshKey(String name) => SshKey(
  path: '~/.ssh/$name',
  name: name,
  encrypted: false,
  securityKey: false,
  hasPublic: true,
  certificate: false,
  usedBy: const [],
  damaged: false,
);

/// A session whose recording is paused.
class _PausedSession extends QuietSession {
  /// Times that its pane looked for something new.
  int looks = 0;
  @override
  TermFrame? poll() {
    looks++;
    return null;
  }

  @override
  LogStateView? logState() => const LogStateView(
    id: 'log',
    recording: true,
    paused: true,
    omitted: false,
  );
}

class _PausedCore extends LockCore {
  @override
  TerminalSession terminal({
    required int cols,
    required int rows,
    required int scrollback,
  }) {
    final s = _PausedSession();
    sessions.add(s);
    return s;
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  final l = AppLocalizationsEs();
  final password = find.byKey(const ValueKey('vault.password'));

  void window(WidgetTester tester, [Size size = const Size(1400, 900)]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> lock(WidgetTester tester, LockCore core) async {
    core.phase(VaultPhase.locked);
    await tester.pumpAndSettle();
    expect(password, findsOneWidget);
  }

  /// Something under the app's navigator, to open things from.
  (BuildContext, WidgetRef) here(WidgetTester tester) {
    final home = tester.state<ConsumerState>(find.byType(Home));
    return (home.context, home.ref);
  }

  Finder field(String key) => find.byKey(ValueKey(key), skipOffstage: false);
  String typed(WidgetTester tester, String key) =>
      tester.widget<TextField>(field(key)).controller!.text;

  group('UI-107: what was being edited', () {
    testWidgets('is there after the vault locks itself and opens again', (
      tester,
    ) async {
      window(tester);
      final core = LockCore();
      final container = await pumpApp(tester, core);
      final (context, ref) = here(tester);
      var closed = false;
      unawaited(
        showHostEditor(
          context,
          ref,
          id: 'web',
        ).whenComplete(() => closed = true),
      );
      await tester.pumpAndSettle();
      await tester.enterText(field('host.label'), 'web-1 (nuevo)');
      await tester.enterText(field('host.address'), 'nuevo.example.com');
      await tester.pump();

      await lock(tester, core);
      expect(closed, isFalse);
      expect(find.text('web-1 (nuevo)'), findsNothing);
      // Nothing of it moves behind: the window, the theme and, on a phone,
      // the keyboard of the password change meanwhile.
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = FakeViewPadding.zero;

      await unlock(tester);
      expect(tester.takeException(), isNull);
      expect(typed(tester, 'host.label'), 'web-1 (nuevo)');
      expect(typed(tester, 'host.address'), 'nuevo.example.com');
      expect(find.text('Producción'), findsWidgets);
      // The cursor is where it was.
      expect(
        tester.widget<TextField>(field('host.address')).focusNode!.hasFocus,
        isTrue,
      );
      // And it saves.
      await tester.tap(find.widgetWithText(FilledButton, l.save));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(core.saved, 1);
      expect(
        container.read(libraryProvider).host('web')!.label,
        'web-1 (nuevo)',
      );
    });

    testWidgets('leaves an address half typed as it was', (tester) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      final (context, ref) = here(tester);
      unawaited(showHostEditor(context, ref, id: 'web'));
      await tester.pumpAndSettle();
      await tester.enterText(field('host.address'), 'web:2');
      await tester.pump();
      await lock(tester, core);
      expect(typed(tester, 'host.address'), 'web:2');
      await unlock(tester);
      expect(typed(tester, 'host.address'), 'web:2');
      expect(field('settings.port'), findsNothing);
    });

    testWidgets('has the list of keys as it was, read again once open', (
      tester,
    ) async {
      window(tester);
      final core = LockCore()..keyList = [sshKey('deploy')];
      final container = await pumpApp(tester, core);
      container.read(tabsProvider.notifier).openPage(PageKind.keys);
      await tester.pumpAndSettle();
      List<String> names() => [
        for (final k in container.read(keysProvider).value!) k.name,
      ];
      expect(names(), ['deploy']);
      await lock(tester, core);
      // As a key that was being made when it locked does once it ends.
      container.read(keysProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(names(), ['deploy']);
      core.keyList = [sshKey('deploy'), sshKey('staging')];
      await unlock(tester);
      expect(names(), ['deploy', 'staging']);
    });

    testWidgets('still asks before it is thrown away', (tester) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      final (context, ref) = here(tester);
      unawaited(showHostEditor(context, ref, id: 'web'));
      await tester.pumpAndSettle();
      await tester.enterText(field('host.label'), 'otro');
      await lock(tester, core);
      await unlock(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text(l.discardChangesTitle), findsOneWidget);
    });

    testWidgets('a save that the lock cut off can be tried again', (
      tester,
    ) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      final (context, ref) = here(tester);
      unawaited(showHostEditor(context, ref, id: 'web'));
      await tester.pumpAndSettle();
      await tester.enterText(field('host.label'), 'otro');
      // Locked, but not told yet: the save fails behind the lock, and what
      // it says is drawn there.
      core.security = securityView(VaultPhase.locked);
      await tester.tap(find.widgetWithText(FilledButton, l.save));
      core.phase(VaultPhase.locked);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await unlock(tester);
      expect(typed(tester, 'host.label'), 'otro');
      expect(find.textContaining(l.vaultLocked), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, l.save));
      await tester.pumpAndSettle();
      expect(core.saved, 1);
    });

    testWidgets('goes on when the system locks the screen', (tester) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      final (context, ref) = here(tester);
      unawaited(showHostEditor(context, ref, id: 'web'));
      await tester.pumpAndSettle();
      await tester.enterText(field('host.label'), 'otro');
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'vaelik/security',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('suspend'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(password, findsOneWidget);
      await unlock(tester);
      expect(typed(tester, 'host.label'), 'otro');
      expect(
        tester.widget<TextField>(field('host.label')).focusNode!.hasFocus,
        isTrue,
      );
    });
  });

  group('UI-107: what holds a secret is closed', () {
    for (final (name, build) in <(String, Widget Function())>[
      ('the recovery kit', () => const VaultSetup(regenerate: true)),
      ('changing the password', () => const VaultPasswordChange()),
      (
        'exporting a copy',
        () => const VaultBackupDialog(
          path: '/tmp/x',
          format: BackupFormat.encrypted,
        ),
      ),
      (
        'a password asked for',
        () => const Dialog(child: TextField(obscureText: true)),
      ),
    ]) {
      testWidgets(name, (tester) async {
        window(tester);
        final core = LockCore();
        await pumpApp(tester, core);
        final (context, ref) = here(tester);
        unawaited(showHostEditor(context, ref, id: 'web'));
        await tester.pumpAndSettle();
        await tester.enterText(field('host.label'), 'otro');
        final dialog = build();
        var closed = false;
        unawaited(
          showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => dialog,
          ).whenComplete(() => closed = true),
        );
        await tester.pumpAndSettle();
        // What it asked is over with it.
        final question = showDialog<bool>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('¿Seguro?')),
        );
        await tester.pumpAndSettle();

        await lock(tester, core);
        expect(closed, isTrue);
        expect(await question, isNull);
        expect(
          find.byWidget(dialog, skipOffstage: false),
          findsNothing,
          reason: 'nothing of it stays behind the lock',
        );
        await unlock(tester);
        expect(find.byWidget(dialog), findsNothing);
        expect(find.text('¿Seguro?'), findsNothing);
        // What was under it is not, and has the keyboard.
        expect(typed(tester, 'host.label'), 'otro');
        expect(
          tester.widget<TextField>(field('host.label')).focusNode!.hasFocus,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a private key pasted in plain sight', (tester) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      unawaited(showImportKeyDialog(here(tester).$1));
      await tester.pumpAndSettle();
      await tester.enterText(field('importKey.text'), 'PRIVATE KEY');
      await lock(tester, core);
      expect(field('importKey.text'), findsNothing);
      await unlock(tester);
      expect(field('importKey.text'), findsNothing);
    });

    testWidgets('also one that opens once it is locked', (tester) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      final (context, _) = here(tester);
      await lock(tester, core);
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const VaultPasswordChange(),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(VaultPasswordChange, skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('a question of a connection, in its tab', (tester) async {
      window(tester);
      final core = LockCore();
      final container = await pumpApp(tester, core);
      container
          .read(tabsProvider.notifier)
          .openHost(container.read(libraryProvider).host('web')!);
      await tester.pump();
      container.read(tabsProvider).sessions.single
        ..prompts.add(question())
        ..notify();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PromptCard), findsOneWidget);
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PromptCard, skipOffstage: false), findsNothing);
      core.phase(VaultPhase.unlocked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PromptCard, skipOffstage: false), findsNothing);
    });

    testWidgets('a question of a connection, in a dialog', (tester) async {
      window(tester);
      final core = LockCore();
      final container = await pumpApp(tester, core);
      container
          .read(tabsProvider.notifier)
          .openHost(container.read(libraryProvider).host('web')!);
      await tester.pump();
      final c = container.read(tabsProvider).sessions.single;
      unawaited(
        showDialog<void>(
          context: here(tester).$1,
          builder: (_) => Dialog(
            child: PromptCard(controller: c, prompt: question()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PromptCard), findsOneWidget);
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PromptCard, skipOffstage: false), findsNothing);
    });
  });

  testWidgets('UI-165: what is hidden does not work for nothing', (
    tester,
  ) async {
    window(tester);
    final core = _PausedCore();
    final container = await pumpApp(tester, core);
    container
        .read(tabsProvider.notifier)
        .openHost(container.read(libraryProvider).host('web')!);
    await tester.pump();
    // It counts down to its next try, over a drawing that moves, and how
    // long its recording has been paused.
    core.lastEvents.add(sftpCut);
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(find.byKey(const ValueKey('pane.reconnect')), findsOneWidget);
    expect(find.byKey(const ValueKey('log.chip')), findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    core.phase(VaultPhase.locked);
    await settle();
    expect(password, findsOneWidget);
    final builds = countBuilds(under: Home);
    var moving = 0;
    const seconds = 10;
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
      moving += tester.binding.transientCallbackCount;
    }
    final built = builds.values.fold(0, (a, b) => a + b);
    measured('UI-165', 'builds in $seconds s locked', built);
    measured('UI-165', 'animations in $seconds frames locked', moving);
    expect(builds, isEmpty);
    expect(moving, 0);

    // The core has something to show: it waits for the vault, and all of it
    // goes on then.
    final session = core.sessions.last as _PausedSession;
    container.read(tabsProvider).sessions.single.wakePane!();
    await tester.pump();
    final looks = session.looks;
    core.phase(VaultPhase.unlocked);
    await settle();
    expect(session.looks, greaterThan(looks));
    expect(find.byKey(const ValueKey('pane.reconnect')), findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    builds.clear();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(builds.keys, containsAll(['ReconnectCard', 'LogChip']));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('a shell that ends with the vault locked goes when it opens', (
    tester,
  ) async {
    window(tester);
    final core = LockCore();
    final container = await pumpApp(tester, core);
    container
        .read(tabsProvider.notifier)
        .openHost(container.read(libraryProvider).host('web')!);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final pane = find.byType(TerminalPane, skipOffstage: false);
    expect(pane, findsOneWidget);

    await lock(tester, core);
    core.lastEvents.add(
      event(SessionEventKind.closed, closed: const ClosedView(exitCode: 0)),
    );
    for (var i = 0; i < 4; i++) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(container.read(tabsProvider).tabs, isEmpty);
    // The window goes to a screen with twice the pixels: the pane, still
    // there, is built over a session that is gone.
    tester.view.physicalSize = const Size(2800, 1800);
    tester.view.devicePixelRatio = 2;
    await tester.pump();
    expect(tester.takeException(), isNull);

    core.phase(VaultPhase.unlocked);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(pane, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('what is hidden is neither seen, nor read out, nor reached', (
    tester,
  ) async {
    window(tester);
    final handle = tester.ensureSemantics();
    final core = LockCore();
    await pumpApp(tester, core);
    expect(find.text('db-1'), findsWidgets);
    await lock(tester, core);
    expect(find.text('db-1'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('db-1')), findsNothing);
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      final at = FocusManager.instance.primaryFocus!.context!;
      expect(at.findAncestorWidgetOfExactType<Home>(), isNull);
    }
    await unlock(tester);
    expect(find.text('db-1'), findsWidgets);
    handle.dispose();
  });

  testWidgets('that it locked is said aloud, once each time, and nothing of '
      'what it hides', (tester) async {
    window(tester);
    final core = LockCore();
    final container = await pumpApp(tester, core);
    List<String> said() => [
      for (final a in tester.takeAnnouncements()) a.message,
    ];
    container
        .read(tabsProvider.notifier)
        .openHost(container.read(libraryProvider).host('web')!);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    said();
    Future<void> lock() async {
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await lock();
    expect(said(), [l.vaultLocked]);
    core.lastEvents.add(
      event(SessionEventKind.closed, closed: const ClosedView(exitCode: 1)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(said(), isEmpty);
    core.phase(VaultPhase.unlocked);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    said();
    await lock();
    expect(said(), [l.vaultLocked]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('locking does not bring the welcome guide back', (tester) async {
    window(tester);
    final core = LockCore();
    await pumpApp(tester, core, welcomed: false);
    expect(find.byType(FirstRun), findsNothing);
    await lock(tester, core);
    await unlock(tester);
    expect(find.byType(FirstRun), findsNothing);
    expect(find.text('db-1'), findsWidgets);
  });

  testWidgets('a change of the vault told as it locks empties nothing', (
    tester,
  ) async {
    window(tester);
    final core = LockCore();
    await pumpApp(tester, core);
    core.vaultEvents.add(true);
    await tester.pump();
    core.phase(VaultPhase.locked);
    // The burst is read 30 ms later, with the vault closed.
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pumpAndSettle();
    await unlock(tester);
    expect(find.text('db-1'), findsWidgets);
  });

  testWidgets('a change of the vault reads the keys again', (tester) async {
    window(tester);
    final core = LockCore();
    final container = await pumpApp(tester, core);
    final keys = container.listen(keysProvider, (_, _) {});
    addTearDown(keys.close);
    await tester.pumpAndSettle();
    expect(keys.read().value, isEmpty);
    core
      ..keyList = [sshKey('deploy')]
      ..vaultEvents.add(true);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pumpAndSettle();
    expect(keys.read().value!.single.name, 'deploy');
  });

  testWidgets('macOS: the menu does nothing to what is hidden', (tester) async {
    window(tester);
    final core = LockCore();
    await pumpApp(tester, core);
    PlatformMenuItem item(String label) {
      Iterable<PlatformMenuItem> all(List<PlatformMenuItem> items) sync* {
        for (final i in items) {
          yield i;
          if (i is PlatformMenu) yield* all(i.menus);
          if (i is PlatformMenuItemGroup) yield* all(i.members);
        }
      }

      final bar = tester.widget<PlatformMenuBar>(
        find.byType(PlatformMenuBar, skipOffstage: false),
      );
      return all(bar.menus).firstWhere((i) => i.label == label);
    }

    expect(item(l.newHost).onSelected, isNotNull);
    await lock(tester, core);
    expect(item(l.newHost).onSelected, isNull);
    await unlock(tester);
    expect(item(l.newHost).onSelected, isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('UI-106: reading another program\'s file', () {
    testWidgets('across a lock leaves the window as it was', (tester) async {
      window(tester);
      final core = LockCore();
      final container = await pumpApp(tester, core);
      final reading = importFromProgram(
        here(tester).$1,
        container,
        path: '/tmp/a.xml',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l.readingFile), findsOneWidget);
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      core.reading!.completeError(lockedError);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Home, skipOffstage: false), findsOneWidget);
      await unlock(tester);
      await reading;
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(Home), findsOneWidget);
      expect(find.text(l.readingFile), findsNothing);
      expect(find.textContaining(l.vaultLocked), findsOneWidget);
    });

    testWidgets('with something else in front closes only its own', (
      tester,
    ) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      final (context, _) = here(tester);
      final work = Completer<int>();
      final result = withProgress(context, 'Leyendo', work.future);
      await tester.pump(const Duration(milliseconds: 300));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('Encima')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      work.complete(7);
      await tester.pumpAndSettle();
      expect(await result, 7);
      expect(find.text('Leyendo'), findsNothing);
      expect(find.text('Encima'), findsOneWidget);
    });
  });

  group('UI-127: quitting with the vault locked', () {
    Future<LockCore> connected(WidgetTester tester) async {
      window(tester);
      final core = LockCore();
      final container = await pumpApp(tester, core);
      container
          .read(tabsProvider.notifier)
          .openHost(container.read(libraryProvider).host('web')!);
      await tester.pump();
      container.read(tabsProvider).sessions.single.phase = Phase.connected;
      return core;
    }

    Future<List<AppExitResponse>> ask(WidgetTester tester, int times) async {
      final answers = <AppExitResponse>[];
      for (var i = 0; i < times; i++) {
        unawaited(tester.binding.handleRequestAppExit().then(answers.add));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));
      return answers;
    }

    testWidgets('asks on the lock screen, once, without names', (tester) async {
      final core = await connected(tester);
      core.openTunnels = 2;
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final answers = await ask(tester, 3);
      expect(find.text(l.quitTitle), findsOneWidget);
      expect(find.textContaining(l.quitSessions(1)), findsOneWidget);
      expect(find.textContaining(l.quitTunnels(2)), findsOneWidget);
      expect(find.textContaining('web'), findsNothing);
      expect(answers, isEmpty);
      await tester.tap(find.widgetWithText(OutlinedButton, l.cancel));
      await tester.pump(const Duration(milliseconds: 300));
      expect(answers, everyElement(AppExitResponse.cancel));
      expect(answers, hasLength(3));
      // And again, to go.
      final last = await ask(tester, 1);
      await tester.tap(find.widgetWithText(FilledButton, l.quit));
      await tester.pump(const Duration(milliseconds: 300));
      expect(last, [AppExitResponse.exit]);
    });

    testWidgets('one left behind the lock is asked again in front of it', (
      tester,
    ) async {
      final core = await connected(tester);
      final before = await ask(tester, 1);
      expect(find.text(l.quitTitle), findsOneWidget);
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(before, [AppExitResponse.cancel]);
      expect(find.text(l.quitTitle, skipOffstage: false), findsNothing);
      final after = await ask(tester, 1);
      expect(find.text(l.quitTitle), findsOneWidget);
      // Unlocked (Touch ID) with the question still there: it is not kept.
      core.phase(VaultPhase.unlocked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(after, [AppExitResponse.cancel]);
      expect(find.text(l.quitTitle), findsNothing);
      await ask(tester, 1);
      expect(find.text(l.quitTitle), findsOneWidget);
    });

    testWidgets('with nothing to lose, it goes', (tester) async {
      window(tester);
      final core = LockCore();
      await pumpApp(tester, core);
      await lock(tester, core);
      expect(await ask(tester, 1), [AppExitResponse.exit]);
    });
  });

  group('the session logs', () {
    testWidgets('UI-150: their settings go on drawing', (tester) async {
      window(tester);
      final core = LockCore()..logList = [logEntry('a')];
      final container = await pumpApp(tester, core);
      openSettings(here(tester).$2, SettingsSection.logs);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings.logUsage')), findsOneWidget);
      core.phase(VaultPhase.locked);
      await tester.pump();
      container.read(libraryProvider.notifier).refresh();
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await unlock(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('settings.logUsage')), findsOneWidget);
    });

    testWidgets('RG-104: are all there once it opens', (tester) async {
      window(tester, const Size(960, 900));
      final core = LockCore()..logList = [logEntry('a')];
      final container = await pumpApp(tester, core);
      container.read(tabsProvider.notifier).openPage(PageKind.logs);
      await tester.pumpAndSettle();
      expect(container.read(logsProvider), hasLength(1));
      await lock(tester, core);
      // One that ended meanwhile says so while there is nothing to read.
      core.logList = [logEntry('b', label: 'db-1'), logEntry('a')];
      core.logEvents
        ..add('b')
        ..add(null);
      await tester.pump(const Duration(milliseconds: 60));
      expect(container.read(logsProvider), isEmpty);
      await unlock(tester);
      expect(container.read(logsProvider), hasLength(2));
      expect(find.byKey(const ValueKey('logs.row.b')), findsOneWidget);
    });

    testWidgets('RG-119: nothing read of them stays while it is locked', (
      tester,
    ) async {
      window(tester, const Size(960, 900));
      final core = LockCore()..logList = [logEntry('a')];
      final container = await pumpApp(tester, core);
      container.read(tabsProvider.notifier).openPage(PageKind.logs);
      await tester.pumpAndSettle();
      await tester.enterText(field('logs.search'), 'secreto');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final page = find.byType(LogsPage, skipOffstage: false);
      Finder said(String text) => find.descendant(
        of: page,
        matching: find.textContaining(text, skipOffstage: false),
        skipOffstage: false,
      );
      expect(said('found secreto here'), findsWidgets);
      await lock(tester, core);
      expect(said('found secreto here'), findsNothing);
      expect(said('web-1'), findsNothing);
      await unlock(tester);
      expect(typed(tester, 'logs.search'), isEmpty);
      expect(said('found secreto here'), findsNothing);
      expect(find.byKey(const ValueKey('logs.row.a')), findsOneWidget);
    });

    testWidgets('RG-119: a recording being watched is let go, and is back '
        'where it was', (tester) async {
      window(tester);
      final core = LockCore()..logList = [logEntry('a')];
      final container = await pumpApp(tester, core);
      await container
          .read(logViewerProvider.notifier)
          .open(core.logList.single, at: 42);
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(logViewerProvider)!.position, 42);
      core.phase(VaultPhase.locked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(logViewerProvider), isNull);
      expect(core.players.single.disposed, isTrue);
      expect(core.players.single.terminal.isDisposed, isTrue);

      core.phase(VaultPhase.unlocked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.players, hasLength(2));
      expect(container.read(logViewerProvider)!.position, 42);
      expect(tester.takeException(), isNull);

      // Its tab closed: it does not come back.
      final tabs = container.read(tabsProvider.notifier);
      core.phase(VaultPhase.locked);
      await tester.pump();
      tabs.close(container.read(tabsProvider).active);
      core.phase(VaultPhase.unlocked);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.players, hasLength(2));
    });
  });

  testWidgets('MV-103: a phone\'s keyboard, which is over the cover, does not '
      'keep what was being typed', (tester) async {
    window(tester);
    final core = LockCore();
    await pumpApp(tester, core);
    Future<void> tell(String method) async {
      unawaited(
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'vaelik/security',
          const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
          (_) {},
        ),
      );
      // No frame is drawn in the background.
      await tester.idle();
    }

    final (context, ref) = here(tester);
    unawaited(showHostEditor(context, ref, id: 'web'));
    await tester.pumpAndSettle();
    await tester.enterText(field('host.label'), 'halfway');
    expect(tester.testTextInput.isVisible, isTrue);
    await tell('background');
    expect(tester.testTextInput.isVisible, isFalse);
    // Back in time: it is where it was.
    await tell('resume');
    await tester.pumpAndSettle();
    expect(password, findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
    // And back too late, once it opens.
    await tell('background');
    core.idle = true;
    await tell('resume');
    await tester.pumpAndSettle();
    expect(password, findsOneWidget);
    core.idle = false;
    await unlock(tester);
    expect(
      tester.widget<TextField>(field('host.label')).focusNode!.hasFocus,
      isTrue,
    );
    expect(find.text('halfway'), findsOneWidget);
  });

  testWidgets('MV-103: back in front, a phone asks whether its time is up '
      'before it shows anything', (tester) async {
    window(tester);
    final core = LockCore();
    await pumpApp(tester, core);
    Future<bool> resume() async {
      var answered = false;
      unawaited(
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'vaelik/security',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('resume'),
          ),
          (reply) {
            const StandardMethodCodec().decodeEnvelope(reply!);
            answered = true;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      return answered;
    }

    expect(await resume(), isTrue);
    expect(core.calls, contains('idle?'));
    expect(find.text('db-1'), findsWidgets);
    core.idle = true;
    expect(await resume(), isTrue);
    expect(password, findsOneWidget);
    expect(find.text('db-1'), findsNothing);
  });

  testWidgets('MV-103: locked on its own just before it is asked, it answers '
      'once the lock is on the screen', (tester) async {
    window(tester);
    final core = LockCore();
    await pumpApp(tester, core);
    // The core's own timer was first: told, but not drawn yet.
    core.phase(VaultPhase.locked);
    await tester.idle();
    var answered = false;
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'vaelik/security',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('resume'),
        ),
        (_) => answered = true,
      ),
    );
    await tester.idle();
    expect(answered, isFalse);
    // Built, it is still on its way to the screen.
    await tester.pump();
    expect(password, findsOneWidget);
    expect(find.text('db-1'), findsNothing);
    expect(answered, isFalse);
    // Nor in the next: what the GPU says is what counts.
    await tester.pumpAndSettle();
    expect(answered, isFalse);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(answered, isTrue);
  });

  test('the fake answers as the core does', () {
    final core = LockCore();
    expect(core.hosts(), hasLength(2));
    core.security = securityView(VaultPhase.locked);
    expect(core.hosts(), isEmpty);
    expect(core.transfersSince(revision: BigInt.zero), isNull);
    expect(FakeVaelik().transfersSince(revision: BigInt.zero)!.jobs, isEmpty);
    expect(appNavigator, isNotNull);
  });
}
