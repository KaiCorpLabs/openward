// The review gallery: the main screens with each theme, light and dark,
// to look at without installing on every system. They go to
// $TMPDIR/vaelik-shots/gallery, and are also reported to
// test_driver/integration_test.dart when run with `flutter drive` (the
// CI, which keeps them as an artifact).
//
//   fvm flutter test integration_test/gallery_test.dart -d macos

@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/rust_init.dart';
import 'package:vaelik/core/errors.dart';
import 'package:vaelik/settings/settings_page.dart';
import 'package:vaelik/security/credentials.dart';
import 'package:vaelik/security/state.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/hosts/sidebar.dart';
import 'package:vaelik/import/program_preview.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/ui/tokens.dart' show OwMotion;
import 'package:vaelik/ui/wolf.dart';
import 'package:vaelik/welcome/whats_new.dart';
import 'package:vaelik/window/sidebar_state.dart';

import '../test/core_folder.dart';

final _frame = GlobalKey();

/// The repository, found up from the test app's executable.
String get _repo {
  var dir = File(Platform.resolvedExecutable).parent;
  while (!Directory('${dir.path}/core/crates/vaelik-import').existsSync()) {
    if (dir.parent.path == dir.path) fail('repository not found');
    dir = dir.parent;
  }
  return dir.path;
}

/// Where screenshots go: `--dart-define=VAELIK_SHOTS=…` (the CI), or the
/// temporary folder. A define, because the test app does not see the
/// environment of `flutter test`.
String get _shotsPath {
  const defined = String.fromEnvironment('VAELIK_SHOTS');
  return defined.isNotEmpty
      ? defined
      : '${Directory.systemTemp.path}/vaelik-shots';
}

/// Every theme in the gallery: (family, light?).
const _themes = [
  ('grafito', false),
  ('papel', true),
  ('fosforo', false),
  ('nativo', true),
  ('nativo', false),
  ('contraste', true),
  ('contraste', false),
  ('monitor', false),
  ('berenjena', true),
  ('berenjena', false),
  ('bunker', false),
  ('marino', false),
  ('catppuccin', true),
  ('catppuccin', false),
  ('dracula', true),
  ('dracula', false),
  ('tokyo-night', true),
  ('tokyo-night', false),
];

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initRustLib);

  testWidgets('the main screens with every theme, light and dark', (
    tester,
  ) async {
    final dir = await Directory.systemTemp.createTemp('vaelik-gallery-');
    addTearDown(() => deleteCoreFolder(dir));
    final ssh = Directory('${dir.path}/ssh')..createSync();
    final app = await Vaelik.openWithSshDir(
      dataDir: '${dir.path}/data',
      sshDir: ssh.path,
    );
    addTearDown(() {
      if (!app.isDisposed) app.dispose();
    });
    // Marked as production: its hosts' tabs and terminals say so.
    final prod = await app.createGroup(
      spec: const GroupSpec(
        name: 'prod',
        settings: SettingsSpec(
          environment: EnvironmentKind.mark,
          environmentName: 'Producción',
          environmentShort: 'prod',
          environmentColor: 'red',
        ),
      ),
    );
    final web = await app.createHost(
      spec: HostSpec(
        label: 'web-1',
        address: 'web-1.example.com',
        groupId: prod,
        tags: const ['nginx'],
        settings: const SettingsSpec(user: 'deploy'),
      ),
    );
    await app.createHost(
      spec: HostSpec(
        label: 'db-primary',
        address: '10.0.4.21',
        groupId: prod,
        settings: const SettingsSpec(user: 'admin'),
        favorite: true,
        systemCode: 'deb',
      ),
    );
    await app.createHost(
      spec: const HostSpec(
        label: 'bastion',
        address: 'bastion.example.com',
        systemCode: 'alp',
      ),
    );
    await app.createTunnel(
      spec: TunnelSpec(
        label: 'Postgres',
        hostId: web,
        kind: TunnelKind.local,
        listenPort: 15432,
        destHost: '10.0.4.21',
        destPort: 5432,
        autostart: true,
      ),
    );
    // The local terminal recorded: its chip, its page and its viewer.
    app.setLogsConfig(
      config: LogsConfig(
        recordLocal: true,
        keepDays: 30,
        maxBytes: BigInt.from(1 << 30),
      ),
    );
    // What importing the made-up Termius data would bring.
    final termius = await app.readProgramWithKey(
      path: '$_repo/core/crates/vaelik-import/tests/fixtures/termius/Termius',
      termiusKey: List.filled(32, 0x42),
      termiusConfirmed: true,
    );
    final importPreview = await app.previewProgram(data: termius.data!);
    final settings = File('${dir.path}/data/settings.json')
      ..writeAsStringSync(
        '{"language": "es", "welcomed": true, "seen_news": "$newsVersion"}',
      );

    tester.view.physicalSize = const Size(1280, 800) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _frame,
        child: ProviderScope(
          overrides: [
            vaelikProvider.overrideWithValue(app),
            settingsFileProvider.overrideWithValue(settings),
            sshConfigFileProvider.overrideWithValue('${dir.path}/no-config'),
          ],
          child: const VaelikApp(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(VaelikApp)),
    );
    final tabs = container.read(tabsProvider.notifier);
    final out = Directory('$_shotsPath/gallery')..createSync(recursive: true);
    final reported = <String, String>{};

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 400));
      final boundary =
          _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final bytes = png!.buffer.asUint8List();
      File('${out.path}/$name.png').writeAsBytesSync(bytes);
      reported['gallery/$name'] = base64Encode(bytes);
    }

    // A terminal to show, with something in it.
    tabs.openLocal();
    final term = container.read(tabsProvider).currentSession!;
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (term.phase != Phase.running && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Each command marked, as the terminal does on Intro.
    for (final command in [
      r'printf "\033[32mok\033[0m %s\n" galería',
      'seq 1 3',
      // Highlighting, in each theme's colors.
      "echo 'ERROR: 10.0.9.14 refused · warning: retry · ok · 52:54:00:12:34:56'",
    ]) {
      term.session.logCommand(command: command);
      term.session.text(text: '$command\n');
      await tester.pump(const Duration(milliseconds: 300));
    }

    for (final (family, light) in _themes) {
      final name = '$family-${light ? 'claro' : 'oscuro'}';
      container
          .read(settingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              theme: light ? ThemeChoice.light : ThemeChoice.dark,
              lightTheme: light ? family : null,
              darkTheme: light ? null : family,
            ),
          );
      await tester.pump(const Duration(milliseconds: 300));

      tabs.select(0);
      await shot('$name-1-terminal');

      // The editor of a new host in prod: what it inherits, and where from.
      await tester.tap(find.text('Nuevo host'));
      await tester.pump(const Duration(milliseconds: 500));
      await shot('$name-2-host-editor');
      await tester.tap(find.text('Cancelar'));
      await tester.pump(const Duration(milliseconds: 400));

      tabs.openPage(PageKind.hosts);
      await tester.pump(const Duration(milliseconds: 300));
      await shot('$name-2b-hosts');

      tabs.openPage(PageKind.tunnels);
      await shot('$name-3-tunnels');

      tabs.openPage(PageKind.settings);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Apariencia').first);
      await shot('$name-4-appearance');
      // The terminal's: highlighting with its rules in the theme's colors.
      await tester.tap(find.text('Terminal').first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(const ValueKey('highlight.add')));
      await tester.pump(const Duration(milliseconds: 200));
      await shot('$name-9-terminal-settings');

      unawaited(
        showProgramPreview(tester.element(find.byType(Sidebar)), importPreview),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await shot('$name-5-import');
      await tester.tap(find.text('Cancelar'));
      await tester.pump(const Duration(milliseconds: 400));

      // The terminal's log: on its page, and in the viewer.
      tabs.openPage(PageKind.logs);
      await tester.pump(const Duration(milliseconds: 500));
      await shot('$name-7-logs');
      await tester.tap(find.byKey(const ValueKey('logs.open')));
      for (var i = 0; container.read(logViewerProvider) == null; i++) {
        if (i == 100) fail('the viewer never opened');
        await tester.pump(const Duration(milliseconds: 50));
      }
      await shot('$name-8-log-viewer');
      // Back to the terminal alone.
      while (container.read(tabsProvider).tabs.length > 1) {
        tabs.select(1);
        tabs.closeCurrent();
      }
      await tester.pump(const Duration(milliseconds: 200));

      // The sidebar folded to a rail, with the terminal's tab in it.
      final sidebar = container.read(sidebarProvider.notifier);
      sidebar.chose(SidebarMode.rail);
      await tester.pump(const Duration(milliseconds: 300));
      await shot('$name-6-rail');
      sidebar.chose(SidebarMode.open);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(
      out.listSync().where((f) => f.path.endsWith('.png')).length,
      greaterThanOrEqualTo(_themes.length * 8),
    );
    tabs.closeCurrent();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    final beta = await Vaelik.openWithHome(
      dataDir: '${dir.path}/beta',
      home: '${dir.path}/beta-home',
      requireOnboarding: true,
    );
    addTearDown(() {
      if (!beta.isDisposed) beta.dispose();
    });
    final betaSettings = File('${dir.path}/beta/settings.json')
      ..writeAsStringSync(
        '{"language":"es","welcomed":true,"seen_news":"$newsVersion"}',
      );
    await tester.pumpWidget(
      RepaintBoundary(
        key: _frame,
        child: ProviderScope(
          overrides: [
            vaelikProvider.overrideWithValue(beta),
            settingsFileProvider.overrideWithValue(betaSettings),
            sshConfigFileProvider.overrideWithValue('${dir.path}/no-config'),
          ],
          child: const VaelikApp(),
        ),
      ),
    );
    await shot('d8-1-onboarding');
    const password = 'Gallery-D8-Marzipan-Conductor-Fjord-87!';
    final kit = await beta.prepareVault(password: password);
    final groups = kit.split('-');
    await beta.completeVaultSetup(group3: groups[3], group12: groups[12]);
    await tester.pumpAndSettle();
    await beta.lockVault();
    await tester.pumpAndSettle();
    await shot('d8-2-locked');
    await beta.unlockVault(password: password);
    await tester.pumpAndSettle();
    final betaContainer = ProviderScope.containerOf(
      tester.element(find.byType(VaelikApp)),
    );

    // The wolf's three screens, dark and light: no hosts yet, connecting (to
    // a server that never says a word) and the vault locked.
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    // Kept: Dart closes a socket that nobody holds when it collects, and the
    // card would be the one of a connection cut.
    final held = <Socket>[];
    silent.listen(held.add);
    addTearDown(() async {
      for (final socket in held) {
        socket.destroy();
      }
      await silent.close();
    });
    final betaTabs = betaContainer.read(tabsProvider.notifier);
    for (final light in [false, true]) {
      final name = light ? 'claro' : 'oscuro';
      betaContainer
          .read(settingsProvider.notifier)
          .update(
            (s) =>
                s.copyWith(theme: light ? ThemeChoice.light : ThemeChoice.dark),
          );
      betaTabs.openPage(PageKind.hosts);
      await tester.pump(const Duration(milliseconds: 300));
      await shot('d9-1-no-hosts-$name');
      betaTabs.openAddress(
        QuickTarget(address: '127.0.0.1', port: silent.port, user: 'ana'),
      );
      // Its card waits a little, from the first frame of its tab.
      await tester.pump();
      await tester.pump(OwMotion.showAfter * 2);
      final going = betaContainer.read(tabsProvider).currentSession!;
      expect(
        find.byType(Wolf),
        findsOneWidget,
        reason: '${going.phase}, ${going.error ?? going.closed?.failure}',
      );
      await shot('d9-2-connecting-$name');
      betaTabs.closeCurrent();
      await beta.lockVault();
      await tester.pumpAndSettle();
      await shot('d9-3-locked-$name');
      await beta.unlockVault(password: password);
      await tester.pumpAndSettle();
      betaTabs.closeCurrent();
      await tester.pumpAndSettle();
    }

    betaContainer
        .read(settingsSectionProvider.notifier)
        .show(SettingsSection.security);
    await betaContainer.read(savedCredentialsProvider.future);
    unawaited(
      appNavigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Material(child: SettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await shot('d8-3-security');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      RepaintBoundary(
        key: _frame,
        child: ProviderScope(
          key: const ValueKey('d8-reminder-scope'),
          overrides: [
            vaelikProvider.overrideWithValue(beta),
            settingsFileProvider.overrideWithValue(betaSettings),
            sshConfigFileProvider.overrideWithValue('${dir.path}/no-config'),
            vaultNeedsPasswordProvider.overrideWithValue(true),
          ],
          child: const VaelikApp(key: ValueKey('d8-reminder')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await shot('d8-1b-reminder');
    binding.reportData = {'screenshots': reported};
    await tester.pumpWidget(const SizedBox());
    beta.dispose();
    // Cleanup failures must happen inside the test body: some desktop
    // integration bindings do not include tearDown failures in driver results.
    await deleteCoreFolder(dir);
  });
}
