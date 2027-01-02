import 'dart:async';

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/backups.dart';
import 'package:vaelik/security/boundary.dart';
import 'package:vaelik/security/settings.dart';
import 'package:vaelik/security/onboarding.dart';
import 'package:vaelik/security/start_over.dart';
import 'package:vaelik/security/credentials.dart';
import 'package:vaelik/src/rust/api/credentials.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/ui/vaelik_mark.dart';
import 'package:vaelik/ui/widgets.dart';
import 'package:vaelik/ui/wolf.dart';
import 'package:vaelik/window/chrome.dart';

import 'fakes.dart';

class Core extends FakeVaelik {
  /// What the core says to a password or a kit that is not the right one.
  static const wrongCredential = VaultError(
    kind: VaultErrorKind.credential,
    message: 'the password or recovery kit is wrong',
  );

  /// Something else that keeps the vault from opening.
  VaultError? failure;

  /// The kits it was given.
  final kits = <String>[];
  @override
  Future<void> recoverVault({required String kit}) async {
    kits.add(kit);
    throw failure ?? wrongCredential;
  }

  bool rejectDevice = false;

  /// The system does not give its key, or the user said no.
  static const noKey = VaultError(
    kind: VaultErrorKind.systemKey,
    message: 'the system did not provide the vault key',
  );
  int deferred = 0;
  bool rejectPlaintext = false;
  @override
  Future<void> continueWithoutEncryption() async {
    if (rejectPlaintext) {
      throw const VaultError(kind: VaultErrorKind.storage, message: 'full');
    }
    onboardingRequired = false;
    phase(VaultPhase.legacy);
  }

  @override
  Future<void> deferVaultSetup({required bool linuxAck}) async {
    deferred++;
    if (rejectDevice) throw noKey;
    needsPassword = true;
    onboardingRequired = false;
    phase(VaultPhase.unlocked);
  }

  @override
  Future<void> unlockDeviceVault() async {
    if (rejectDevice) throw noKey;
    phase(VaultPhase.unlocked);
  }

  int resumed = 0;
  @override
  Future<void> resumeLegacyVault() async {
    resumed++;
    phase(VaultPhase.legacy);
  }

  Completer<void>? native;
  Completer<void>? passwordWait;
  Completer<String>? preparation;
  int cancelledSetup = 0;
  @override
  Future<void> cancelVaultSetup() async {
    cancelledSetup++;
  }

  @override
  Future<String> prepareVault({required String password}) =>
      preparation!.future;
  Core() {
    security = view(VaultPhase.locked);
  }
  SecurityView view(VaultPhase phase) => SecurityView(
    phase: phase,
    onboardingRequired: onboardingRequired,
    autoLockSeconds: BigInt.from(900),
    nativeEnabled: true,
    recoveryAvailable: true,
  );
  void phase(VaultPhase phase) {
    security = view(phase);
    securityEvents.add(security);
  }

  @override
  Future<void> unlockVault({required String password}) async {
    if (failure case final e?) throw e;
    if (password != 'test password') throw wrongCredential;
    phase(VaultPhase.unlocked);
    if (passwordWait != null) await passwordWait!.future;
  }

  @override
  Future<void> unlockNative() async {
    if (native != null) await native!.future;
    throw noKey;
  }
}

class LinuxCore extends Core {
  /// Off, as it comes.
  @override
  SecurityView view(VaultPhase phase) => SecurityView(
    phase: phase,
    onboardingRequired: onboardingRequired,
    autoLockSeconds: BigInt.from(900),
    nativeEnabled: false,
    recoveryAvailable: true,
  );
  @override
  NativeProtection nativeProtection() => NativeProtection.sessionKeyring;
}

class PrivateView extends StatefulWidget {
  const PrivateView({super.key});
  @override
  State<PrivateView> createState() => _PrivateViewState();
}

class _PrivateViewState extends State<PrivateView> {
  int count = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(
      onPressed: () => setState(() => count++),
      child: Text('private-content $count'),
    ),
  );
}

Widget harness(Core core, {Widget home = const PrivateView()}) => ProviderScope(
  overrides: [vaelikProvider.overrideWithValue(core)],
  child: MaterialApp(
    theme: materialTheme(OwThemes.grafito),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    builder: (context, child) => VaultBoundary(child: child!),
    home: home,
  ),
);
void main() {
  testWidgets(
    'Linux security tiles paint above a page background with saved credentials',
    (tester) async {
      final core = LinuxCore();
      core.phase(VaultPhase.unlocked);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaelikProvider.overrideWithValue(core),
            savedCredentialsProvider.overrideWith(
              (ref) async => [
                const SavedCredential(
                  id: 'fixture',
                  label: 'D8 saved credential',
                  kind: CredentialKind.password,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            theme: materialTheme(OwThemes.papel),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: ColoredBox(color: Colors.white, child: VaultSettings()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('D8 saved credential'), findsOneWidget);
      // The switch waits for who turns it on to say they know.
      final native = find.byKey(const ValueKey('settings.vaultNative'));
      expect(tester.widget<Switch>(native).onChanged, isNull);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(native).onChanged, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets('plaintext opens Home without a keyring or recovery setup', (
    tester,
  ) async {
    final core = LinuxCore()
      ..onboardingRequired = true
      ..rejectDevice = true
      ..rejectPlaintext = true;
    core.phase(VaultPhase.legacy);
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final plain = find.text('Continue without encryption');
    await tester.ensureVisible(plain);
    await tester.tap(plain);
    await tester.pumpAndSettle();
    expect(find.text('private-content 0'), findsNothing);
    expect(find.textContaining('the disk did not take it'), findsOneWidget);
    core.rejectPlaintext = false;
    await tester.tap(plain);
    await tester.pumpAndSettle();
    expect(find.text('private-content 0'), findsOneWidget);
    expect(core.deferred, 0);
    expect(core.needsPassword, isFalse);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets(
    'Linux later requires explicit session protection acknowledgement',
    (tester) async {
      final core = LinuxCore()..onboardingRequired = true;
      core.phase(VaultPhase.legacy);
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      final later = find.byKey(const ValueKey('vault.onboarding.later'));
      expect(tester.widget<OutlinedButton>(later).onPressed, isNull);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(later).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'reminder and onboarding fit a narrow window at large text scale',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = Core()..onboardingRequired = true;
      core.phase(VaultPhase.legacy);
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaelikProvider.overrideWithValue(core)],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            theme: materialTheme(OwThemes.grafito),
            builder: (_, child) => MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
              child: child!,
            ),
            home: const Scaffold(
              body: SingleChildScrollView(child: VaultReminder()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Password and recovery kit pending'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'mandatory onboarding hides legacy content and keyring failure stays gated',
    (tester) async {
      final core = Core()
        ..onboardingRequired = true
        ..rejectDevice = true;
      core.phase(VaultPhase.legacy);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      expect(find.text('Protect your vault'), findsOneWidget);
      expect(find.text('private-content 0'), findsNothing);
      expect(find.bySemanticsLabel('private-content 0'), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('vault.onboarding.later')),
      );
      await tester.tap(find.byKey(const ValueKey('vault.onboarding.later')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Device key unavailable.'), findsOneWidget);
      expect(find.text('private-content 0'), findsNothing);
      core.rejectDevice = false;
      await tester.tap(find.byKey(const ValueKey('vault.onboarding.later')));
      await tester.pumpAndSettle();
      expect(core.needsPassword, isTrue);
      expect(core.deferred, 2);
      expect(find.text('private-content 0'), findsOneWidget);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets('device-only locked vault offers its actual unlock method', (
    tester,
  ) async {
    final core = Core()
      ..needsPassword = true
      ..rejectDevice = true;
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vault.password')), findsNothing);
    await tester.tap(find.text('Unlock with this OS account'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Device key unavailable.'), findsOneWidget);
    expect(find.text('private-content 0'), findsNothing);
    core.rejectDevice = false;
    await tester.tap(find.text('Unlock with this OS account'));
    await tester.pumpAndSettle();
    expect(find.text('private-content 0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets(
    'locked content has no paint, focus or semantics; unlocking preserves its state',
    (tester) async {
      final core = Core();
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      expect(find.text('private-content 0'), findsNothing);
      expect(find.text('Vault locked'), findsOneWidget);
      expect(find.bySemanticsLabel('private-content 0'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('vault.password')),
        'test password',
      );
      await tester.tap(find.byKey(const ValueKey('vault.unlock')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('private-content 0'));
      await tester.pump();
      expect(find.text('private-content 1'), findsOneWidget);
      await core.lockVault();
      await tester.pumpAndSettle();
      expect(find.text('private-content 1'), findsNothing);
      expect(find.bySemanticsLabel('private-content 1'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('vault.password')),
        'test password',
      );
      await tester.tap(find.byKey(const ValueKey('vault.unlock')));
      await tester.pumpAndSettle();
      expect(find.text('private-content 1'), findsOneWidget);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'password completion after unlock screen disposal touches no old controller',
    (tester) async {
      final core = Core();
      core.passwordWait = Completer<void>();
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('vault.password')),
        'test password',
      );
      await tester.tap(find.byKey(const ValueKey('vault.unlock')));
      await tester.pumpAndSettle();
      expect(find.text('private-content 0'), findsOneWidget);
      core.passwordWait!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'closed setup clears preparation even when the worker finishes later',
    (tester) async {
      final core = Core();
      core.preparation = Completer<String>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaelikProvider.overrideWithValue(core)],
          child: MaterialApp(
            theme: materialTheme(OwThemes.grafito),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const Scaffold(body: VaultSetup()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'strong public test password');
      await tester.enterText(fields.at(1), 'strong public test password');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, 'Encrypt this vault'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      core.preparation!.complete('public test kit');
      await tester.pumpAndSettle();
      expect(core.cancelledSetup, greaterThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'wrong password and native cancellation retain the fallback without erasing the vault',
    (tester) async {
      final core = Core();
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('vault.password')),
        'wrong',
      );
      await tester.tap(find.byKey(const ValueKey('vault.unlock')));
      await tester.pumpAndSettle();
      expect(core.security.phase, VaultPhase.locked);
      // It is the password, not the disk, and there is another way in.
      expect(
        find.textContaining('That is not the right password.'),
        findsOneWidget,
      );
      expect(find.textContaining('use the recovery kit'), findsOneWidget);
      expect(find.textContaining('Local data protection'), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('vault.password')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.text('Touch ID'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('System protection is unavailable'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('vault.unlock')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets('a wrong password is said aloud and leaves the keyboard in its '
      'field (DS-111)', (tester) async {
    final core = Core();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('vault.password'));
    TextField shown() => tester.widget<TextField>(field);
    expect(shown().focusNode!.hasFocus, isTrue);
    for (final enter in [true, false]) {
      await tester.enterText(field, 'wrong');
      if (enter) {
        // As Enter does, which lets the keyboard go.
        await tester.testTextInput.receiveAction(TextInputAction.done);
      } else {
        // As a click elsewhere on a desktop does.
        shown().focusNode!.unfocus();
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('vault.unlock')));
      }
      await tester.pumpAndSettle();
      expect(
        shown().decoration!.errorText,
        contains('That is not the right password.'),
      );
      expect(shown().focusNode!.hasFocus, isTrue);
      expect(shown().controller!.text, isEmpty);
      expect(tester.takeAnnouncements().map((a) => a.message), [
        contains('That is not the right password.'),
      ]);
    }
    // The next letters are another try.
    tester.testTextInput.enterText('test password');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('private-content 0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('while it opens, the field keeps the keyboard (DS-111)', (
    tester,
  ) async {
    final core = Core()..native = Completer<void>();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Touch ID'));
    await tester.pump();
    final field = find.byKey(const ValueKey('vault.password'));
    expect(tester.widget<TextField>(field).readOnly, isTrue);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    final wheel = find.descendant(
      of: find.byKey(const ValueKey('vault.unlock')),
      matching: find.byType(OwSpinner),
    );
    expect(wheel, findsOneWidget);
    core.native!.complete();
    await tester.pumpAndSettle();
    expect(wheel, findsNothing);
    expect(tester.widget<TextField>(field).readOnly, isFalse);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('what is none of a password or a key says what it is', (
    tester,
  ) async {
    final core = Core()
      ..failure = const VaultError(
        kind: VaultErrorKind.openElsewhere,
        message: 'another process holds the vault',
      );
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('vault.password')),
      'test password',
    );
    await tester.tap(find.byKey(const ValueKey('vault.unlock')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('another Vaelik has this data open'),
      findsOneWidget,
    );
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('another process holds the vault'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Close'));
    await tester.pumpAndSettle();
    // It goes with what it was about.
    await tester.tap(find.text('Use recovery kit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('another Vaelik'), findsNothing);
    expect(find.text('Details'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('the three ways to keep a new vault are of a kind (DS-132)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = LinuxCore()..onboardingRequired = true;
    core.phase(VaultPhase.legacy);
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    double top(Finder f) => tester.getTopLeft(f).dy;
    double bottom(Finder f) => tester.getBottomLeft(f).dy;
    final buttons = [
      for (final way in ['setup', 'later', 'plaintext'])
        find.byKey(ValueKey('vault.onboarding.$way')),
    ];
    final titles = [
      'With a password and a recovery kit',
      'With this computer’s account',
      'Not encrypted',
    ].map(find.text).toList();
    // Each title over its own button and under the one before.
    for (var i = 0; i < 3; i++) {
      expect(top(titles[i]), lessThan(top(buttons[i])));
      if (i > 0) expect(top(titles[i]), greaterThan(bottom(buttons[i - 1])));
    }
    // What the keyring of Linux asks is in the keyring's.
    final asked = find.byType(CheckboxListTile);
    expect(top(asked), greaterThan(top(titles[1])));
    expect(bottom(asked), lessThanOrEqualTo(top(buttons[1])));
    expect(find.text('Recommended'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('a paused setup can only be gone back to', (tester) async {
    final core = Core()..phase(VaultPhase.legacyPaused);
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    expect(find.text('private-content 0'), findsNothing);
    expect(find.textContaining('remains unencrypted'), findsOneWidget);
    // There is no vault yet for a password, a kit or the system to open.
    expect(find.byType(TextField), findsNothing);
    expect(find.byWidgetPredicate((w) => w is ButtonStyleButton), findsOne);
    await tester.tap(find.text('Return to setup'));
    await tester.pumpAndSettle();
    expect(core.resumed, 1);
    expect(find.text('private-content 0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('what was typed as a password is not left as the kit', (
    tester,
  ) async {
    final core = Core();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('vault.password'));
    String typed() => tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, 'half a password');
    await tester.tap(find.text('Use recovery kit'));
    await tester.pumpAndSettle();
    expect(typed(), isEmpty);
    await tester.enterText(field, 'the kit');
    await tester.tap(find.byKey(const ValueKey('vault.unlock')));
    await tester.pumpAndSettle();
    expect(core.kits, ['the kit']);

    await tester.enterText(field, 'half a kit');
    final back = find.widgetWithText(TextButton, 'Master password');
    await tester.ensureVisible(back);
    await tester.pumpAndSettle();
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(typed(), isEmpty);
    // What was wrong with the kit is not said of the password.
    expect(find.textContaining('not the right recovery kit'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('a wrong kit and damaged data are told apart', (tester) async {
    final core = Core();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use recovery kit'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('vault.password'));
    await tester.enterText(field, 'not the kit');
    await tester.tap(find.byKey(const ValueKey('vault.unlock')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('That is not the right recovery kit'),
      findsOneWidget,
    );
    core.failure = const VaultError(
      kind: VaultErrorKind.storage,
      message: 'authentication failed',
    );
    await tester.enterText(field, 'the kit');
    await tester.tap(find.byKey(const ValueKey('vault.unlock')));
    await tester.pumpAndSettle();
    expect(find.textContaining('not the right recovery kit'), findsNothing);
    expect(find.textContaining('Local data protection'), findsOneWidget);
    expect(core.security.phase, VaultPhase.locked);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('manual lock shortcut hides an active view', (tester) async {
    final core = Core();
    core.phase(VaultPhase.unlocked);
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(core.security.phase, VaultPhase.locked);
    expect(find.text('private-content 0'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('it locks with Shift too, and never with AltGr, which types', (
    tester,
  ) async {
    final core = Core();
    core.phase(VaultPhase.unlocked);
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    Future<void> press(List<LogicalKeyboardKey> held) async {
      for (final key in held) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      for (final key in held.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
    }

    // As Windows says AltGr.
    await press([LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altRight]);
    expect(core.security.phase, VaultPhase.unlocked);
    expect(find.text('private-content 0'), findsOneWidget);
    await press([
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
    ]);
    expect(core.security.phase, VaultPhase.locked);
    expect(find.text('private-content 0'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets('native sleep locks and hides the previous content', (
    tester,
  ) async {
    final core = Core();
    core.phase(VaultPhase.unlocked);
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final codec = const StandardMethodCodec();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'vaelik/security',
      codec.encodeMethodCall(const MethodCall('suspend')),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(core.security.phase, VaultPhase.locked);
    expect(find.text('private-content 0'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await core.securityEvents.close();
  });
  testWidgets(
    'VaultReminder uses OwTheme warning colors, clears macOS buttons, and toggles chrome space',
    (tester) async {
      final core = Core()..needsPassword = true;
      core.security = SecurityView(
        phase: VaultPhase.unlocked,
        onboardingRequired: false,
        autoLockSeconds: BigInt.from(900),
        nativeEnabled: false,
        recoveryAvailable: false,
      );
      late bool chromeButtons;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaelikProvider.overrideWithValue(core)],
          child: MaterialApp(
            theme: materialTheme(OwThemes.papel),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Scaffold(
              body: Column(
                children: [
                  const VaultReminder(),
                  Consumer(
                    builder: (context, ref, _) {
                      chromeButtons = showWindowButtonsInChrome(ref);
                      return const WindowButtonsSpace();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reminderMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(VaultReminder),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(reminderMaterial.color, OwThemes.papel.colors.warnSoft);
      expect(chromeButtons, isFalse);
      if (Platform.isMacOS) {
        final textBox = tester.getRect(
          find.textContaining('Password and recovery kit pending'),
        );
        expect(textBox.left, greaterThanOrEqualTo(windowButtonsWidth));
      }
      core.needsPassword = false;
      core.phase(VaultPhase.unlocked);
      await tester.pumpAndSettle();
      expect(chromeButtons, Platform.isMacOS);
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets(
    'onboarding has the mark and the lock its wolf, asleep; the password can be seen',
    (tester) async {
      final core = Core()..onboardingRequired = true;
      core.phase(VaultPhase.legacy);
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();
      expect(find.byType(VaelikMark), findsOneWidget);

      core.onboardingRequired = false;
      core.phase(VaultPhase.locked);
      await tester.pumpAndSettle();
      expect(find.byType(VaelikMark), findsNothing);
      expect(find.text('Vaelik'), findsOneWidget);
      expect(tester.widget<Wolf>(find.byType(Wolf)).pose, WolfPose.locked);

      final fieldFinder = find.byKey(const ValueKey('vault.password'));
      final toggleFinder = find.byKey(
        const ValueKey('vault.password.visibility'),
      );
      expect(tester.widget<TextField>(fieldFinder).obscureText, isTrue);
      final toggleSize = tester.getSize(toggleFinder);
      expect(toggleSize.width, greaterThanOrEqualTo(28));
      expect(toggleSize.height, greaterThanOrEqualTo(28));
      expect(find.byTooltip('Show password'), findsOneWidget);

      await tester.tap(toggleFinder);
      await tester.pump();
      expect(tester.widget<TextField>(fieldFinder).obscureText, isFalse);
      expect(find.byTooltip('Hide password'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
  testWidgets('a copy chosen before the vault is protected waits for it', (
    tester,
  ) async {
    for (final finishes in [false, true]) {
      // With data, so what opens is the way to a new vault: no file picker.
      final core = Core()
        ..onboardingRequired = true
        ..takesARestore = false;
      core.phase(VaultPhase.legacy);
      await tester.pumpWidget(
        harness(core, home: const RestoreWhenReady(child: PrivateView())),
      );
      await tester.pumpAndSettle();
      final restore = find.byKey(const ValueKey('vault.onboarding.restore'));
      await tester.ensureVisible(restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(find.byType(VaultSetup), findsOneWidget);
      if (!finishes) {
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      core.onboardingRequired = false;
      if (finishes) {
        core.phase(VaultPhase.changing);
        // It does not settle: the wheel of what covers the app turns.
        await tester.pump();
        await tester.pump();
      }
      core.phase(VaultPhase.unlocked);
      await tester.pumpAndSettle();
      expect(find.byType(VaultSetup), findsNothing);
      // Setting a password for its own sake restores nothing.
      expect(
        find.byType(StartOverDialog),
        finishes ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    }
  });
  testWidgets(
    'VaultSettings hides redundant heading and pre-encryption notice, formats durations, and shows empty credentials',
    (tester) async {
      final core = Core();
      core.phase(VaultPhase.unlocked);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaelikProvider.overrideWithValue(core),
            savedCredentialsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            theme: materialTheme(OwThemes.grafito),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const Scaffold(
              body: SingleChildScrollView(child: VaultSettings()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Security'), findsNothing);
      expect(
        find.text('Close open sessions before activating encryption.'),
        findsNothing,
      );
      expect(find.text('No saved credentials yet.'), findsOneWidget);
      expect(find.text('Lock now'), findsOneWidget);
      // Which kit it is, to tell its sheet from others; none is made up for
      // a vault that did not keep it (SG-109).
      expect(
        find.textContaining('Fingerprint of the current kit'),
        findsNothing,
      );
      // Another kit changes nothing else of the vault: it is read again.
      await tester.tap(find.byKey(const ValueKey('settings.vaultKit')));
      await tester.pumpAndSettle();
      core.kitFingerprint = '1AE1-2194';
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1AE1-2194'), findsOneWidget);
      expect(find.textContaining('Ctrl+Alt+L'), findsNothing);
      expect(find.text('15 min'), findsOneWidget);
      expect(find.text('900 s'), findsNothing);

      core.phase(VaultPhase.legacy);
      await tester.pumpAndSettle();
      expect(
        find.text('Close open sessions before activating encryption.'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
      await core.securityEvents.close();
    },
  );
}
