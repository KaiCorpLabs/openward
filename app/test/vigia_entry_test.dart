import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/onboarding.dart';
import 'package:vaelik/security/unlock.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/startup.dart';
import 'package:vaelik/startup_error.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/vaelik_signature.dart';
import 'package:vaelik/ui/vigia.dart';
import 'package:vaelik/ui/vigia_art.dart';
import 'package:vaelik/welcome/first_run.dart';

import 'vigia_fixtures.dart';

class _Fresh extends VigiaCore {
  _Fresh({this.linux = false}) {
    hostList = [];
    groupList = [];
    workspaceList = [];
    snippetList = [];
    onboardingRequired = true;
    security = SecurityView(
      onboardingRequired: true,
      phase: VaultPhase.locked,
      autoLockSeconds: BigInt.from(900),
      nativeEnabled: false,
      recoveryAvailable: false,
    );
  }
  final bool linux;
  int scans = 0;
  int plain = 0;
  int device = 0;
  @override
  NativeProtection nativeProtection() =>
      linux ? NativeProtection.sessionKeyring : NativeProtection.touchId;
  @override
  Future<List<ImportPreview>> previewSshConfig({String? file}) async {
    scans++;
    return const [];
  }

  @override
  Future<void> continueWithoutEncryption() async {
    plain++;
    onboardingRequired = false;
    phase(VaultPhase.legacy);
  }

  @override
  Future<void> deferVaultSetup({required bool linuxAck}) async {
    if (linux) expect(linuxAck, isTrue);
    device++;
    onboardingRequired = false;
    needsPassword = true;
    phase(VaultPhase.unlocked);
  }
}

Future<void> press(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });
  for (final (size, scale, language) in [
    (const Size(1280, 800), 1.0, Language.es),
    (const Size(760, 480), 2.0, Language.es),
    (const Size(1024, 680), 1.5, Language.en),
  ]) {
    testWidgets(
      'first use, protection and guide at $size × $scale / $language',
      (tester) async {
        final core = _Fresh();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          size: size,
          scale: scale,
          language: language,
          welcomed: false,
        );
        expect(find.byType(VaultOnboarding), findsOneWidget);
        if (scale == 1) await captureVigia(tester, 'proteger');
        await press(tester, vigiaKey('vault.onboarding.setup'));
        expect(vigiaKey('vault.setup.next'), findsOneWidget);
        if (scale == 1) await captureVigia(tester, 'crear-vault');
        await press(
          tester,
          find.text(
            tester.element(vigiaKey('vault.setup.next')).l10n.vaultCancel,
          ),
        );
        await tester.pumpAndSettle();
        await press(tester, vigiaKey('vigia.protection.plaintext'));
        expect(core.plain, 0);
        await press(tester, vigiaKey('vault.onboarding.plaintext'));
        expect(vigiaKey('vigia.confirmPlain'), findsOneWidget);
        if (scale == 1) await captureVigia(tester, 'confirmar-sin-cifrado');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(core.plain, 0);
        expect(vigiaKey('vigia.confirmPlain'), findsNothing);
        await press(tester, vigiaKey('vault.onboarding.plaintext'));
        await press(tester, vigiaKey('vigia.confirmPlain'));
        expect(core.plain, 1);
        expect(core.device, 0);
        expect(find.byType(FirstRun), findsOneWidget);
        final next = vigiaKey('vigia.guide.next');
        final skip = vigiaKey('vigia.guide.skip');
        final forward = tester.getBottomRight(next);
        final leave = tester.getTopRight(skip);
        expect(core.scans, 0);
        if (scale == 1) await captureVigia(tester, 'primer-inicio');
        await press(tester, vigiaKey('vigia.guide.next'));
        expect(tester.getBottomRight(next), forward);
        expect(tester.getTopRight(skip), leave);
        if (scale == 1) await captureVigia(tester, 'primer-aspecto');
        await press(tester, vigiaKey('vigia.guide.prev'));
        expect(vigiaKey('firstRun.restore'), findsOneWidget);
        await press(tester, vigiaKey('vigia.guide.next'));
        await press(tester, vigiaKey('vigia.guide.next'));
        expect(tester.getBottomRight(next), forward);
        expect(tester.getTopRight(skip), leave);
        if (scale == 1) await captureVigia(tester, 'primer-atajos');
        await press(tester, vigiaKey('vigia.guide.next'));
        expect(find.byType(FirstRun), findsNothing);
        expect(ref.read(settingsProvider).welcomed, isTrue);
        expect(ref.read(tabsProvider).tabs, isEmpty);
        if (scale == 1) await captureVigia(tester, 'inicio-vacio');
        await finishVigia(tester, ref);
      },
    );

    testWidgets(
      'the lock protects the current session across resize at $size × $scale',
      (tester) async {
        final core = VigiaCore();
        final ref = await vigiaDesktop(
          tester,
          data: core,
          connected: true,
          size: size,
          scale: scale,
          language: language,
        );
        final tab = ref.read(tabsProvider).tabs.first;
        await press(tester, vigiaKey('vigia.lock'));
        final l = tester.element(find.byType(VaultUnlock)).l10n;
        expect(find.text('Brisa'), findsNothing);
        if (scale == 1) {
          await captureVigia(tester, 'bloqueo');
          expect(
            tester.widget<VigiaPortrait>(find.byType(VigiaPortrait)).pose,
            VigiaPose.asleep,
          );
        }
        final field = vigiaKey('vault.password');
        await tester.enterText(field, 'example');
        tester.view.physicalSize = const Size(788, 590);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, 'example');
        expect(tester.widget<TextField>(field).obscureText, isTrue);
        await press(tester, find.text(l.vaultRecovery));
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        if (scale == 1) await captureVigia(tester, 'recuperar');
        await press(tester, find.text(l.vaultPassword));
        await tester.enterText(field, 'example');
        await press(tester, vigiaKey('vault.unlock'));
        expect(ref.read(tabsProvider).tabs.first, same(tab));
        expect(find.byType(VaultUnlock), findsNothing);
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets(
    'Linux requires the keyring acknowledgement before using the device',
    (tester) async {
      final core = _Fresh(linux: true);
      final ref = await vigiaDesktop(tester, data: core);
      await press(tester, vigiaKey('vigia.protection.device'));
      final apply = vigiaKey('vault.onboarding.later');
      await press(tester, apply);
      expect(core.device, 0);
      await press(tester, find.byType(Checkbox));
      await press(tester, apply);
      expect(core.device, 1);
      expect(core.plain, 0);
      await finishVigia(tester, ref);
    },
  );

  testWidgets(
    'the opening cover and the real protection screen share one layout',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('vaelik-landing-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(
        '${dir.path}/settings.json',
      ).writeAsStringSync('{"language":"es","theme":"dark","motion":"reduce"}');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final core = Completer<VigiaCore>();
      await tester.pumpWidget(
        Vigia(
          child: Startup(
            dataDir: () async => dir.path,
            open: (_) => core.future,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      final portrait = find.byType(VigiaPortrait);
      final before = tester.getRect(portrait);
      final surface = tester
          .widget<ColoredBox>(vigiaKey('startup.background'))
          .color;
      expect(find.byType(VaelikSignature), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 325));
      expect(tester.getRect(portrait), before);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        1,
      );
      expect(find.byType(VaelikSignature), findsOneWidget);
      core.complete(_Fresh());
      await tester.pumpAndSettle();
      expect(find.byType(VaultOnboarding), findsOneWidget);
      expect(tester.getRect(portrait), before);
      expect(tester.element(portrait).ow.colors.surface, surface);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 2));
    },
  );

  testWidgets(
    'opening errors keep Spanish and 200% text and never show a mascot',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('vaelik-opening-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/settings.json').writeAsStringSync(
        '{"language":"es","theme":"dark","motion":"reduce","text_scale":2,"welcomed":true}',
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(760, 480);
      addTearDown(tester.view.reset);
      final open = Completer<VigiaCore>();
      await tester.pumpWidget(
        Vigia(
          child: Startup(
            dataDir: () async => dir.path,
            open: (_) => open.future,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(VigiaPortrait), findsNothing);
      final surface = tester
          .widget<ColoredBox>(vigiaKey('startup.background'))
          .color;
      open.completeError(StateError('Read-only folder'));
      await tester.pumpAndSettle();
      expect(find.byType(StartupErrorApp), findsOneWidget);
      expect(find.byType(VigiaPortrait), findsNothing);
      final context = tester.element(find.byType(VaelikSignature));
      expect(context.ow.colors.surface, surface);
      expect(Localizations.localeOf(context).languageCode, 'es');
      expect(MediaQuery.textScalerOf(context).scale(10), 20);
      expect(find.text(context.l10n.startupErrorTitle), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.ensureVisible(find.text(context.l10n.startupShowFolder));
      await tester.pumpAndSettle();
      expect(
        find.text(context.l10n.startupShowFolder).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opening a profile fails safely with a long path', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: vigiaCanvas,
        child: Vigia(
          child: StartupErrorApp(
            settings: const Settings(
              theme: ThemeChoice.dark,
              language: Language.es,
            ),
            error: const FileSystemException('Read-only file system'),
            dataDir: '/Volumes/Ejemplo/Equipos/Estaciones/Terminal/Vaelik',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VigiaPortrait), findsNothing);
    await captureVigia(tester, 'error-de-apertura');
  });

  testWidgets(
    'the waiting portrait sleeps between blinks and cancels its timer',
    (tester) async {
      Future<void> draw({
        bool visible = true,
        bool reduce = false,
        bool waiting = true,
      }) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: TickerMode(
              enabled: visible,
              child: Center(
                child: VigiaPortrait(height: 140, waiting: waiting),
              ),
            ),
          ),
        );
      }

      await draw();
      await tester.pump(OwMotion.pulse);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(OwMotion.breath - OwMotion.pulse);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      // The first frame sets the ticker clock. Allow one further frame
      // for completion after the nominal duration.
      await tester.pump();
      await tester.pump(OwMotion.normal + const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, 0);
      await draw(visible: false);
      await tester.pump(OwMotion.breath);
      expect(tester.binding.transientCallbackCount, 0);
      await draw(reduce: true);
      await tester.pump(OwMotion.breath);
      expect(tester.binding.transientCallbackCount, 0);
      await draw();
      await draw(waiting: false);
      await tester.pump(OwMotion.breath);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('first connection goes directly to an empty field at $scale', (
      tester,
    ) async {
      final core = _Fresh();
      final ref = await vigiaDesktop(
        tester,
        data: core,
        welcomed: false,
        scale: scale,
        size: const Size(760, 480),
      );
      await press(tester, vigiaKey('vigia.protection.plaintext'));
      await press(tester, vigiaKey('vault.onboarding.plaintext'));
      await press(tester, vigiaKey('vigia.confirmPlain'));
      expect(core.scans, 0, reason: 'imports must be opt-in');
      await press(tester, vigiaKey('vigia.guide.import'));
      expect(core.scans, 1);
      await press(tester, vigiaKey('vigia.import.close'));
      expect(find.byType(FirstRun), findsOneWidget);
      await press(tester, vigiaKey('vigia.guide.quick'));
      expect(find.byType(FirstRun), findsNothing);
      final input = tester.widget<TextField>(vigiaKey('quick.address'));
      expect(input.focusNode!.hasFocus, isTrue);
      expect(input.controller!.text, isEmpty);
      expect(ref.read(tabsProvider).tabs, isEmpty);
      expect(vigiaKey('quick.address').hitTestable(), findsOneWidget);
      await finishVigia(tester, ref);
    });
  }
}
