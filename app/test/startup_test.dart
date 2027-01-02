// The window while the core opens the data, and what comes after it
// (UI-133): before, there was none until the core had opened.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/startup.dart';
import 'package:vaelik/startup_error.dart';
import 'package:vaelik/ui/notices.dart' show tellSettingsNotSaved;
import 'package:vaelik/ui/themes.dart';
import 'package:vaelik/welcome/whats_new.dart';

import 'lock_fakes.dart';
import 'measure.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vaelik-start-'));
  tearDown(() => dir.deleteSync(recursive: true));

  void settings(String json) =>
      File('${dir.path}/settings.json').writeAsStringSync(json);

  /// The window, up to where it waits for `open`.
  Future<void> start(
    WidgetTester tester,
    Future<Vaelik> Function(String dir) open,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(Startup(dataDir: () async => dir.path, open: open));
    await tester.pump();
    await tester.pump();
  }

  /// Takes the window away and lets its timers end.
  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  final background = find.byType(ColoredBox);
  final name = find.text('Vaelik');
  final line = find.byType(LinearProgressIndicator);

  testWidgets('UI-133: the background at once, the name if it takes a while', (
    tester,
  ) async {
    settings('{"theme": "dark"}');
    final opened = <String>[];
    var painted = 0;
    await start(tester, (dir) {
      opened.add(dir);
      if (tester.binding.sendFramesToEngine) {
        painted = background.evaluate().length;
      }
      return Completer<Vaelik>().future;
    });
    measured('UI-133', 'on screen as the core starts to open', painted);
    expect(painted, 1);
    expect(opened, [dir.path]);
    // The chosen theme's, though the system is in light.
    expect(
      tester.widget<ColoredBox>(background).color,
      resolveTheme(const Settings(), Brightness.dark).colors.surface,
    );
    await tester.pump(const Duration(milliseconds: 290));
    expect(name, findsNothing);
    expect(line, findsNothing);
    await tester.pump(const Duration(milliseconds: 20));
    expect(name, findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(line).value, isNull);
  });

  testWidgets('with motion reduced the line is still', (tester) async {
    settings('{"motion": "reduce"}');
    await start(tester, (_) => Completer<Vaelik>().future);
    await tester.pump(const Duration(milliseconds: 310));
    expect(tester.widget<LinearProgressIndicator>(line).value, 1);
  });

  testWidgets('nothing is drawn until the settings say its color', (
    tester,
  ) async {
    final folder = Completer<String>();
    await tester.pumpWidget(
      Startup(
        dataDir: () => folder.future,
        open: (_) => Completer<Vaelik>().future,
      ),
    );
    await tester.pump();
    expect(tester.binding.sendFramesToEngine, isFalse);
    folder.complete(dir.path);
    await tester.pump();
    await tester.pump();
    expect(tester.binding.sendFramesToEngine, isTrue);
    expect(background, findsOneWidget);
  });

  testWidgets('a core that opens soon goes straight to the app', (
    tester,
  ) async {
    settings('{"welcomed": true, "seen_news": "$newsVersion"}');
    // No time passes: neither the name nor the line had theirs.
    await start(tester, (_) async => LockCore());
    expect(find.byType(VaelikApp), findsOneWidget);
    // Left out, settings that cannot be saved would go unsaid.
    final app = ProviderScope.containerOf(
      tester.element(find.byType(VaelikApp)),
    );
    expect(app.read(tellNotSavedProvider), tellSettingsNotSaved);
    await tester.pumpAndSettle();
    await end(tester);
  });

  testWidgets('with its window hidden the app starts all the same', (
    tester,
  ) async {
    settings('{"welcomed": true, "seen_news": "$newsVersion"}');
    const security = MethodChannel('vaelik/security');
    final messenger = tester.binding.defaultBinaryMessenger;
    final told = <String>[];
    messenger.setMockMethodCallHandler(security, (call) async {
      told.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(security, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final opening = Completer<Vaelik>();
    var opened = false;
    await start(tester, (_) {
      opened = true;
      return opening.future;
    });
    expect(opened, isTrue, reason: 'it waited for a frame');
    // Pumping draws nothing: there is no frame but the app's own.
    expect(tester.binding.framesEnabled, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    opening.complete(LockCore());
    await tester.pump();
    expect(find.byType(VaelikApp), findsOneWidget);
    expect(told, contains('ready'));
    // And it draws as any other once it is shown.
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(VaelikApp), findsOneWidget);
    await end(tester);
  });

  testWidgets('a system lock from while it opened locks what opens', (
    tester,
  ) async {
    settings(
      '{"welcomed": true, "seen_news": "$newsVersion", "language": "es"}',
    );
    const security = MethodChannel('vaelik/security');
    final messenger = tester.binding.defaultBinaryMessenger;
    final told = <String>[];
    // As the runners do: it is kept until the app says it is ready.
    messenger.setMockMethodCallHandler(security, (call) async {
      told.add(call.method);
      if (call.method != 'ready') return null;
      await Future<void>.value();
      unawaited(
        messenger.handlePlatformMessage(
          security.name,
          security.codec.encodeMethodCall(const MethodCall('suspend')),
          (_) {},
        ),
      );
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(security, null));
    final core = LockCore();
    final opening = Completer<Vaelik>();
    await start(tester, (_) => opening.future);
    await tester.pump(const Duration(seconds: 1));
    expect(told, isEmpty, reason: 'there is nothing to lock yet');
    opening.complete(core);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(told, ['ready', 'privacyReady']);
    expect(core.security.phase, VaultPhase.locked);
    expect(find.byKey(const ValueKey('vault.password')), findsOneWidget);
    await end(tester);
  });

  group('what went wrong is said', () {
    setUp(() {
      final platform = TestWidgetsFlutterBinding.instance.platformDispatcher;
      platform.localesTestValue = const [Locale('es')];
      addTearDown(platform.clearLocalesTestValue);
    });
    final folder = find.text('Mostrar la carpeta de datos');

    testWidgets('UI-133: without a data folder too', (tester) async {
      var opened = false;
      await tester.pumpWidget(
        Startup(
          dataDir: () async => throw const FileSystemException('no home'),
          open: (_) {
            opened = true;
            return Completer<Vaelik>().future;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.sendFramesToEngine, isTrue);
      expect(find.text('Vaelik no ha podido abrir sus datos'), findsOneWidget);
      expect(
        find.textContaining('encontrar ni crear la carpeta'),
        findsOneWidget,
      );
      expect(find.textContaining('no home'), findsOneWidget);
      expect(folder, findsNothing);
      expect(opened, isFalse);
    });

    testWidgets('and with a vault that does not open', (tester) async {
      await start(
        tester,
        (_) async => throw const VaultError(
          kind: VaultErrorKind.newerFormat,
          message: 'format 9',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(StartupErrorApp), findsOneWidget);
      expect(find.textContaining(dir.path), findsOneWidget);
      expect(find.text('format 9'), findsOneWidget);
      expect(folder, findsOneWidget);
    });
  });
}
