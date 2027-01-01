// The screens that a window without Rust's core can show, against the
// guidelines of a11y.dart: those of the first minutes (the guide, a new
// vault), the lock, SFTP with its questions and the cards of a connection.
// The rest, with the real core: integration_test/a11y_test.dart.
//
// Each screen in each look is a test, which tells all that is wrong in it
// at once. With the themes' own fonts: the one of the tests is twice as wide.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/onboarding.dart';
import 'package:vaelik/security/unlock.dart';
import 'package:vaelik/sftp/dialogs.dart';
import 'package:vaelik/sftp/sftp_controller.dart';
import 'package:vaelik/sftp/sftp_view.dart';
import 'package:vaelik/src/rust/api/programs.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/sftp.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/connection_motion.dart';
import 'package:vaelik/tabs/connection_panels.dart';
import 'package:vaelik/tabs/prompt_card.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/welcome/first_run.dart';
import 'package:vaelik/welcome/whats_new.dart' show newsVersion;

import 'a11y.dart';
import 'fakes.dart';
import 'lock_fakes.dart';
import 'sftp_fakes.dart';

class _Api extends LocalSideApi {
  @override
  String crateApiAppCoreVersion() => '0.1.0-test';
}

class _Core extends LockCore {
  final files = SftpVaelik();

  @override
  SftpBrowser sftp() => files.sftp();
  @override
  Stream<SessionEvent> connectSftp({
    required SftpBrowser browser,
    required String hostId,
  }) => files.connectSftp(browser: browser, hostId: hostId);

  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async =>
      const [];
  @override
  Future<List<FoundProgram>> installedPrograms() async => const [
    FoundProgram(program: ProgramKind.termius, path: '/home/me/Termius'),
  ];

  @override
  Future<String> prepareVault({required String password}) async =>
      'VKRK1-0001-0002-0003-0004-0005-0006-0007-0008-0009-000A-000B-000C-000D-000E-000F-0010-12345678';
  @override
  Future<Uint8List> preparedRecoveryQr() async =>
      Uint8List.fromList([1, 0, 1, 0, 1, 0, 1, 0, 1]);

  /// Nothing typed here is right.
  @override
  Future<void> completeVaultSetup({
    required String group3,
    required String group12,
  }) async =>
      throw const VaultError(kind: VaultErrorKind.kitGroups, message: '');
  @override
  Future<void> unlockVault({required String password}) async =>
      throw const VaultError(kind: VaultErrorKind.credential, message: '');
  @override
  Future<void> recoverVault({required String kit}) async =>
      throw const VaultError(kind: VaultErrorKind.credential, message: '');
}

/// One way of seeing the app.
class _Look {
  const _Look(
    this.name, {
    required this.language,
    required this.theme,
    this.light = false,
    this.textScale = 1,
    this.size = const Size(1280, 800),
    this.walk = false,
  });

  final String name;
  final String language;
  final String theme;
  final bool light;
  final double textScale;
  final Size size;

  /// Also with Tab: where it goes depends on the window, and not on the
  /// colors or the language.
  final bool walk;
}

const _looks = [
  _Look('Grafito, es, 100 %', language: 'es', theme: 'grafito', walk: true),
  _Look('Grafito, es, 200 %', language: 'es', theme: 'grafito', textScale: 2),
  _Look(
    'Papel, en, 200 %',
    language: 'en',
    theme: 'papel',
    light: true,
    textScale: 2,
  ),
  _Look(
    'Alto contraste, es, 760×480',
    language: 'es',
    theme: 'contraste',
    size: Size(760, 480),
    walk: true,
  ),
];

/// The app on view, and what a screen is opened with.
class _Stage {
  _Stage(this.tester, this.ref, this.core, this.l);

  final WidgetTester tester;
  final ProviderContainer ref;
  final _Core core;
  final AppLocalizations l;

  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    // What was read meanwhile changes a button's color little by little.
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> press(Finder what) async {
    await tester.ensureVisible(what);
    await tester.pump();
    await tester.tap(what);
    await settle();
  }

  Future<void> type(String key, String text) async {
    await tester.enterText(_key(key), text);
    await settle();
  }

  /// A tab to a saved host, which has said [events].
  Future<void> session(List<SessionEvent> events) async {
    ref.read(tabsProvider.notifier).openHost(hostView('web', groupId: 'prod'));
    await settle();
    for (final e in events) {
      core.lastEvents.add(e);
      await settle();
    }
  }

  /// Files on both sides, one of the server's selected.
  Future<SftpController> sftp() async {
    core.files.server
      ..write('/home/demo/notas.txt', 'x')
      ..write('/home/demo/copia-de-la-base-de-datos-2027-01-01.sql.gz', 'x')
      ..folders.add('/home/demo/site')
      ..modes['/home/demo/site'] = 0x1ed;
    final c = openSftpTab(ref);
    await settle();
    core.files.sftpEvents.add(sftpConnected);
    await settle();
    c.pane(Side.remote).click('notas.txt');
    await settle();
    return c;
  }

  BuildContext get files => tester.element(find.byType(SftpView));

  /// From the first page of a new vault to its kit.
  Future<void> kit() async {
    await press(_key('vault.onboarding.setup'));
    await type('vault.newPassword', _password);
    await type('vault.confirmPassword', _password);
    await press(_key('vault.setup.next'));
    expect(_key('vault.kitText'), findsOneWidget);
  }
}

const _password = 'Marzipan-Conductor-Fjord-87!';

Finder _key(String key) => find.byKey(ValueKey(key));

/// A screen: how the core is before the app starts, how to get there, and
/// what of it is gone through with Tab.
class _Screen {
  const _Screen(
    this.name, {
    required this.inside,
    required this.open,
    this.before,
    this.welcomed = true,
    this.leap,
  });

  final String name;
  final Type inside;
  final Future<void> Function(_Stage s) open;
  final void Function(_Core core)? before;
  final bool welcomed;

  /// The key that goes to where Tab does not lead: see [tabWalk].
  final LogicalKeyboardKey? leap;
}

void _nothingSaved(_Core core) => core
  ..hostList = []
  ..groupList = [];

void _newVault(_Core core) => core.security = SecurityView(
  onboardingRequired: true,
  phase: VaultPhase.legacy,
  autoLockSeconds: BigInt.from(900),
  nativeEnabled: false,
  recoveryAvailable: false,
);

/// With every way in.
void _locked(_Core core) => core.security = SecurityView(
  onboardingRequired: false,
  phase: VaultPhase.locked,
  autoLockSeconds: BigInt.from(900),
  nativeEnabled: true,
  recoveryAvailable: true,
);

/// The next try far enough not to come while it is looked at.
final _cut = event(
  SessionEventKind.reconnecting,
  reconnecting: ReconnectingView(
    attempt: 1,
    delayMs: BigInt.from(60000),
    reason: sftpCut.reconnecting!.reason,
    awaitingUnlock: false,
  ),
);

final _newKey = PromptView(
  id: BigInt.two,
  kind: PromptKind.hostKey,
  label: 'web-1',
  host: 'web.example.com',
  port: 2222,
  user: 'deploy',
  algorithm: 'ssh-ed25519',
  fingerprint: 'SHA256:x1Yc9nQk0m3vT7bZ5sR2dW8eF4gH6jK1lP0oI9uY7tA',
  key: 'ssh-ed25519 AAAA',
  name: '',
  instructions: '',
  questions: const [],
  retry: false,
  knownTypes: const [],
  inDoubt: null,
);

final _screens = <_Screen>[
  _Screen(
    'the first run',
    inside: FirstRun,
    before: _nothingSaved,
    welcomed: false,
    open: (_) async {},
  ),
  _Screen(
    'the first run, its second step',
    inside: FirstRun,
    before: _nothingSaved,
    welcomed: false,
    open: (s) => s.press(find.text(s.l.next)),
  ),
  _Screen(
    'the first run, its last step',
    inside: FirstRun,
    before: _nothingSaved,
    welcomed: false,
    open: (s) async {
      await s.press(find.text(s.l.next));
      await s.press(find.text(s.l.next));
      expect(find.text(s.l.readyTitle), findsOneWidget);
    },
  ),
  _Screen(
    'a new vault',
    inside: VaultOnboarding,
    before: _newVault,
    open: (_) async {},
  ),
  _Screen(
    'a new vault: its password',
    inside: AlertDialog,
    before: _newVault,
    open: (s) async {
      await s.press(_key('vault.onboarding.setup'));
      await s.type('vault.newPassword', _password);
      await s.type('vault.confirmPassword', _password);
    },
  ),
  _Screen(
    'a new vault: its kit',
    inside: AlertDialog,
    before: _newVault,
    open: (s) async {
      await s.kit();
      await s.press(_key('vault.kitSaved'));
    },
  ),
  _Screen(
    'a new vault: other groups of the kit',
    inside: AlertDialog,
    before: _newVault,
    open: (s) async {
      await s.kit();
      await s.press(_key('vault.kitSaved'));
      await s.press(_key('vault.setup.next'));
      await s.type('vault.group3', '0000');
      await s.type('vault.group12', '0000');
      await s.press(_key('vault.setup.next'));
      expect(find.text(s.l.vaultKitGroupsWrong), findsOneWidget);
    },
  ),
  _Screen('the lock', inside: VaultUnlock, before: _locked, open: (_) async {}),
  _Screen(
    'the lock, after a wrong password',
    inside: VaultUnlock,
    before: _locked,
    open: (s) async {
      await s.type('vault.password', 'not this one');
      await s.press(_key('vault.unlock'));
      expect(find.textContaining(s.l.vaultWrongPassword), findsOneWidget);
    },
  ),
  _Screen(
    'the recovery with the kit',
    inside: VaultUnlock,
    before: _locked,
    open: (s) async {
      await s.press(find.text(s.l.vaultRecovery));
      await s.type('vault.password', 'VKRK1');
      await s.press(_key('vault.unlock'));
      expect(find.text(s.l.vaultWrongKit), findsOneWidget);
    },
  ),
  // From the files Tab changes sides; Shift+Tab and F6 go to what is around
  // them, and there Tab goes on.
  _Screen(
    'SFTP',
    inside: SftpView,
    leap: LogicalKeyboardKey.f6,
    open: (s) async => s.sftp(),
  ),
  _Screen(
    'SFTP, its connection lost',
    inside: SftpView,
    leap: LogicalKeyboardKey.f6,
    open: (s) async {
      await s.sftp();
      s.core.files.sftpEvents.add(_cut);
      await s.settle();
      expect(find.byType(ReconnectBanner), findsOneWidget);
    },
  ),
  _Screen(
    'SFTP, files that are there already',
    inside: AlertDialog,
    open: (s) async {
      await s.sftp();
      unawaited(
        askConflicts(
          s.files,
          conflicts: [
            ConflictView(
              source: '/home/me/notas.txt',
              ours: fileEntry('notas.txt', size: 2048, modified: 1700000100),
              theirs: fileEntry('notas.txt', size: 1024, modified: 1700000000),
            ),
            ConflictView(
              source: '/home/me/site',
              ours: fileEntry('site', kind: FileKind.dir),
              theirs: fileEntry('site', kind: FileKind.dir),
            ),
          ],
          total: 3,
          where: 'web-1',
          dest: '/home/demo',
        ),
      );
      await s.settle();
    },
  ),
  _Screen(
    'SFTP, another name',
    inside: AlertDialog,
    open: (s) async {
      await s.sftp();
      unawaited(
        askName(
          s.files,
          title: s.l.renameTitle('notas.txt'),
          action: s.l.rename,
          initial: 'notas.txt',
        ),
      );
      await s.settle();
    },
  ),
  _Screen(
    'SFTP, permissions',
    inside: AlertDialog,
    open: (s) async {
      final pane = (await s.sftp()).pane(Side.remote);
      unawaited(
        showPermissions(
          s.files,
          entry: pane.entries.firstWhere((e) => e.name == 'site'),
          path: '/home/demo/site',
          fs: pane.folder.fs,
        ),
      );
      await s.settle();
      expect(find.byType(Checkbox), findsNWidgets(10));
    },
  ),
  _Screen(
    'SFTP, deleting',
    inside: AlertDialog,
    open: (s) async {
      await s.sftp();
      unawaited(
        confirmDelete(
          s.files,
          entries: [fileEntry('notas.txt')],
          host: 'web-1',
        ),
      );
      await s.settle();
    },
  ),
  _Screen(
    'the card of a password',
    inside: PromptCard,
    open: (s) => s.session([
      event(
        SessionEventKind.banner,
        banner: const BannerView(
          label: 'web-1',
          text: 'Authorized access only.',
        ),
      ),
      event(SessionEventKind.prompt, prompt: passwordPrompt),
    ]),
  ),
  _Screen(
    'the card of a new key',
    inside: PromptCard,
    open: (s) => s.session([event(SessionEventKind.prompt, prompt: _newKey)]),
  ),
  _Screen(
    'the card of a key that changed',
    inside: FailureCard,
    open: (s) => s.session([keyChanged()]),
  ),
  _Screen(
    'a key that changed, looked at',
    inside: AlertDialog,
    open: (s) async {
      await s.session([keyChanged()]);
      await s.press(find.text(s.l.trustNewKeyEllipsis));
      await s.press(find.byType(CheckboxListTile));
    },
  ),
  _Screen(
    'the card of a connection on its way',
    inside: ConnectingCard,
    open: (s) => s.session([
      event(
        SessionEventKind.stage,
        stage: const StageView(
          hop: 0,
          hops: 1,
          label: 'web-1',
          stage: StageKind.touchKey,
        ),
      ),
    ]),
  ),
  _Screen(
    'the card of a connection lost',
    inside: ReconnectCard,
    open: (s) => s.session([sftpConnected, _cut]),
  ),
  _Screen(
    'the card of a connection that failed',
    inside: FailureCard,
    open: (s) => s.session([
      event(
        SessionEventKind.closed,
        closed: ClosedView(failure: sftpCut.reconnecting!.reason),
      ),
    ]),
  ),
];

/// The fonts of the themes, as the app's manifest names them.
Future<void> _loadFonts() async {
  final family = RegExp(r'^\s+- family: (.+)$');
  final asset = RegExp(r'^\s+- asset: (.+\.ttf)$');
  FontLoader? font;
  for (final line in File('pubspec.yaml').readAsLinesSync()) {
    if (family.firstMatch(line) case final m?) {
      await font?.load();
      font = FontLoader(m.group(1)!);
    } else if (asset.firstMatch(line) case final m?) {
      final bytes = File(m.group(1)!).readAsBytesSync();
      font!.addFont(Future.value(ByteData.sublistView(bytes)));
    }
  }
  await font?.load();
}

Future<void> _audit(WidgetTester tester, _Screen screen, _Look look) async {
  Device.debugMobile = false;
  addTearDown(() => Device.debugMobile = null);
  // A test is Android's unless told, where Material makes room for a finger
  // around what is smaller. The three desktops are alike in this.
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = look.size;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync('vaelik-a11y-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final core = _Core();
  screen.before?.call(core);
  // A dialog that went with the window of the screen before left it on, and
  // the card would be there and not be seen.
  reviewingHostKey.value = false;
  final ref = ProviderContainer(
    overrides: [
      vaelikProvider.overrideWithValue(core),
      settingsFileProvider.overrideWithValue(
        File('${dir.path}/settings.json')..writeAsStringSync(
          jsonEncode({
            'welcomed': screen.welcomed,
            'seen_news': newsVersion,
            'language': look.language,
            'theme': look.light ? 'light' : 'dark',
            look.light ? 'light_theme' : 'dark_theme': look.theme,
            'text_scale': look.textScale,
            // This theme has the system's font, which a test does not.
            'overrides': {
              'contraste-oscuro': {'ui_font': 'IBM Plex Sans'},
            },
          }),
        ),
      ),
    ],
  );
  addTearDown(ref.dispose);

  final problems = <String>{};
  final path = <String>[];
  final semantics = tester.ensureSemantics();
  // What does not fit is a problem like the rest, and not the end.
  final reported = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!d.exceptionAsString().contains('overflowed')) {
      return reported?.call(d);
    }
    // Which one it is: the line of the code that made it.
    final where = d
        .toString()
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.contains('.dart:'), orElse: () => '');
    problems.add(
      '${look.name} · ${screen.name} · Everything fits: '
      '${d.exceptionAsString().split('\n').first} $where',
    );
  };
  // A press that misses would audit another screen.
  WidgetController.hitTestWarningShouldBeFatal = true;
  try {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: ref, child: const VaelikApp()),
    );
    final stage = _Stage(
      tester,
      ref,
      core,
      lookupAppLocalizations(Locale(look.language)),
    );
    await stage.settle();
    await screen.open(stage);
    final inside = find.byType(screen.inside);
    expect(inside, findsOneWidget);
    problems.addAll(
      await a11yProblems(tester, look: look.name, screen: screen.name),
    );
    if (look.walk) {
      problems.addAll(
        await tabWalk(
          tester,
          look: look.name,
          screen: screen.name,
          inside: inside,
          leap: screen.leap,
          path: path,
        ),
      );
    } else if (pressable(tester, inside).isEmpty) {
      problems.add('${look.name} · ${screen.name}: there is nothing to press');
    }
    // Away with it, and with what its timers wait for.
    await tester.pumpWidget(const SizedBox());
    ref.dispose();
    await tester.pump(const Duration(minutes: 2));
  } finally {
    // Before the test ends: the binding looks at both then.
    FlutterError.onError = reported;
    debugDefaultTargetPlatformOverride = null;
    WidgetController.hitTestWarningShouldBeFatal = false;
    semantics.dispose();
  }
  expect(
    problems,
    isEmpty,
    reason: [
      ...problems,
      if (path.isNotEmpty) 'Tab went through:',
      ...path,
    ].join('\n'),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    RustLib.initMock(api: _Api());
    await _loadFonts();
  });

  group('what the audit goes by', () {
    testWidgets('a control with no name, a small one and a text that cannot '
        'be read are told, each with its screen', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            color: const Color(0xFFFFFFFF),
            // Away from the edges, where a target may be cut and is not
            // measured.
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    container: true,
                    child: GestureDetector(
                      onTap: () {},
                      behavior: HitTestBehavior.opaque,
                      child: const SizedBox(width: 20, height: 20),
                    ),
                  ),
                  Semantics(
                    container: true,
                    child: const Text(
                      'faint',
                      style: TextStyle(fontSize: 8, color: Color(0xFFDDDDDD)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final problems = await a11yProblems(tester, look: 'a', screen: 'b');
      for (final rule in const [
        TargetsNamed(),
        TargetSize(),
        TextContrast(),
        TextSize(),
      ]) {
        expect(
          problems.where((p) => p.startsWith('a · b · ${rule.description}: ')),
          hasLength(1),
          reason: '$problems',
        );
      }
      semantics.dispose();
    });

    testWidgets('a button that Tab does not get to is told', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(onPressed: () {}, child: const Text('first')),
                ExcludeFocus(
                  child: TextButton(
                    onPressed: () {},
                    child: const Text('left out'),
                  ),
                ),
                const TextButton(onPressed: null, child: Text('off')),
                TextButton(onPressed: () {}, child: const Text('last')),
              ],
            ),
          ),
        ),
      );
      final problems = await tabWalk(
        tester,
        look: 'a',
        screen: 'b',
        inside: find.byType(Column),
      );
      expect(problems, hasLength(1));
      expect(
        problems.single,
        startsWith('a · b · With Tab: never reached «left out»'),
      );
      semantics.dispose();
    });

    /// A place that has Tab for itself, and takes the keyboard to [onward],
    /// or [back] with Shift, if anywhere.
    Widget keeper(
      String label, {
      FocusNode? node,
      FocusNode? onward,
      FocusNode? back,
    }) => Focus(
      focusNode: node,
      debugLabel: label,
      onKeyEvent: (_, event) {
        if (event.logicalKey != LogicalKeyboardKey.tab) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent) {
          final shift = HardwareKeyboard.instance.isShiftPressed;
          (shift ? back : onward)?.requestFocus();
        }
        return KeyEventResult.handled;
      },
      child: const SizedBox(width: 40, height: 40),
    );

    testWidgets('a place that Tab does not leave is told', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(onPressed: () {}, child: const Text('first')),
                keeper('the trap'),
                TextButton(onPressed: () {}, child: const Text('last')),
              ],
            ),
          ),
        ),
      );
      final problems = await tabWalk(
        tester,
        look: 'a',
        screen: 'b',
        inside: find.byType(Column),
      );
      // The buttons around it are reached from the two ends.
      expect(problems, [
        'a · b · With Tab: Tab does not take the keyboard out of the trap',
        'a · b · With Tab: Shift+Tab does not take the keyboard out of the '
            'trap',
      ]);
      semantics.dispose();
    });

    testWidgets('the only control of a screen is not', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(onPressed: () {}, child: const Text('only')),
              ],
            ),
          ),
        ),
      );
      expect(
        await tabWalk(
          tester,
          look: 'a',
          screen: 'b',
          inside: find.byType(Column),
        ),
        isEmpty,
      );
      semantics.dispose();
    });

    testWidgets('what only Shift+Tab gets to is gone through from there', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final one = FocusNode(debugLabel: 'one');
      final two = FocusNode(debugLabel: 'two');
      final a = FocusNode(debugLabel: 'a');
      addTearDown(a.dispose);
      addTearDown(one.dispose);
      addTearDown(two.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                keeper('one', node: one, onward: two, back: two),
                TextButton(
                  focusNode: a,
                  onPressed: () {},
                  child: const Text('a'),
                ),
                TextButton(onPressed: () {}, child: const Text('b')),
                TextButton(onPressed: () {}, child: const Text('c')),
                keeper('two', node: two, onward: one, back: a),
              ],
            ),
          ),
        ),
      );
      two.requestFocus();
      await tester.pump();
      expect(
        await tabWalk(
          tester,
          look: 'a',
          screen: 'b',
          inside: find.byType(Column),
        ),
        isEmpty,
      );
      semantics.dispose();
    });
  });

  for (final look in _looks) {
    group(look.name, () {
      for (final screen in _screens) {
        testWidgets(
          '${screen.name}: named, reached, big enough and readable',
          (tester) => _audit(tester, screen, look),
        );
      }
    });
  }
}
