// Standalone integration check. Run with bash tool/check-vigia-macos.sh.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/core/keys.dart' as keys;
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/ui/vigia.dart';
import 'package:vaelik/welcome/whats_new.dart';

import '../test/vigia_fixtures.dart' show vigiaKey, loadVigiaFonts;
import 'vigia_account_preview.dart';
import 'vigia_examples.dart';

void main() {
  final root = Platform.environment['VAELIK_REVIEW_ROOT']!;
  const gallery = String.fromEnvironment('VAELIK_GALLERY');
  final initial = Directory.current;
  late final VigiaLab lab;
  late Vaelik backend;
  late Directory data;
  final home = Platform.environment['HOME']!;
  setUpAll(() async {
    if (!root.startsWith('/') ||
        !RegExp(r'/Vaelik-Vigia-[0-9A-F-]{36}$').hasMatch(root) ||
        home != '$root/home' ||
        Platform.environment['SSH_AUTH_SOCK'] != '$root/no-agent' ||
        Platform.environment['TMPDIR'] != '$root/tmp/' ||
        Directory('$home/.ssh').existsSync() ||
        Directory('$root/profile').existsSync()) {
      fail('Use bash tool/check-vigia-macos.sh with a new isolated profile');
    }
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(
        Platform.environment['VIGIA_TEST_LIB']!,
      ),
    );
    await loadVigiaFonts();
    Directory.current = home;
    data = Directory('$root/profile')..createSync();
    backend = await Vaelik.open(dataDir: data.path);
    await backend.continueWithoutEncryption();
    lab = await VigiaLab.start(
      backend,
      root: root,
      executable: Platform.environment['VIGIA_TEST_EXAMPLE']!,
    );
    final saved = backend.hosts();
    expect(saved, hasLength(5));
    expect(saved.map((h) => h.address).toSet(), {'127.0.0.1'});
    expect(saved.map((h) => h.user).toSet().length, 5);
  });
  tearDownAll(() async {
    await lab.stop();
    backend.dispose();
    Directory.current = initial;
    expect(
      Directory('$root/tmp')
          .listSync()
          .where((f) => f.uri.pathSegments.last.startsWith('vigia-')),
      isEmpty,
    );
  });
  testWidgets('authenticated loopback terminal and real SFTP transfer', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 800);
    addTearDown(t.view.reset);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    final key = GlobalKey();
    final settings = File('${data.path}/settings.json');
    settings.writeAsStringSync(
      '{"language":"es","welcomed":true,"seen_news":"$newsVersion"}',
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ProviderScope(
          overrides: [
            vaelikProvider.overrideWithValue(backend),
            settingsFileProvider.overrideWithValue(settings),
            sshConfigFileProvider.overrideWithValue('$home/no-config'),
          ],
          child: const Vigia(
            accountPreview: accountPreview,
            child: VaelikApp(),
          ),
        ),
      ),
    );
    final ref = ProviderScope.containerOf(t.element(find.byType(VaelikApp)));
    Future<void> frame() async {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 35));
    }

    Future<void> waitFor(String what, bool Function() ready) async {
      for (int i = 0; i < 195; i++) {
        await frame();
        if (ready()) return;
      }
      fail('Timeout: $what');
    }

    Future<void> shot(String name) async {
      if (gallery.isEmpty) return;
      for (int i = 0; i < 12; i++) {
        await frame();
      }
      final b =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final im = await b.toImage();
        final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
        im.dispose();
        Directory(gallery).createSync(recursive: true);
        File('$gallery/$name.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    Future<void> tap(Finder finder) async {
      await t.ensureVisible(finder);
      await t.pump();
      await t.tap(finder);
      await frame();
    }

    await waitFor('Start', () => t.any(vigiaKey('vigia.continue')));
    await tap(vigiaKey('vigia.continue'));
    await waitFor(
      'authenticated terminal',
      () => ref.read(tabsProvider).currentSession?.phase == Phase.connected,
    );
    final term = ref.read(tabsProvider).currentSession;
    expect(term!.connected!.trust, TrustKind.known);
    expect(term.connected!.user, 'deploy');
    expect(term.connected!.host, '127.0.0.1');
    expect(term.label, 'Atlas');
    expect(term.connected!.fingerprint, startsWith('SHA256:'));
    await waitFor('quick insert', () => t.any(find.text('Estado del sistema')));
    await tap(find.text('Estado del sistema'));
    await waitFor(
      'snippet in prompt',
      () => term.session.screenText().contains('uptime'),
    );
    for (int i = 0; i < 9; i++) {
      await frame();
    }
    expect(term.session.screenText(), isNot(contains('load average: 0.21')));
    await shot('laboratorio-insercion');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitFor(
      'SYNTHETIC uptime response after Enter',
      () => term.session.screenText().contains('load average: 0.21'),
    );
    await shot('laboratorio-ssh');
    final pane = find.byType(TerminalPane);
    final grid = t.getRect(pane);
    expect(keys.macShortcuts, isTrue);
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await waitFor('Cmd+F', () => t.any(vigiaKey('find.text')));
    await t.enterText(vigiaKey('find.text'), 'average');
    await waitFor('search match', () => term.findTotal == 1);
    expect(t.getRect(pane), grid);
    expect(find.bySemanticsLabel('1 de 1'), findsOneWidget);
    await shot('laboratorio-buscar');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await waitFor('Esc', () => !term.findOpen);
    expect(t.getRect(pane), grid);
    await tap(vigiaKey('vigia.session.files'));
    await waitFor(
      'remote listing',
      () => t.any(vigiaKey('remote.row.readme.txt')),
    );
    final browser = (ref.read(tabsProvider).current! as SftpTab).controller;
    expect(
      Directory(browser.local.path).resolveSymbolicLinksSync(),
      Directory(home).resolveSymbolicLinksSync(),
    );
    expect(browser.remote.path, '/srv/vaelik');
    await shot('laboratorio-sftp');
    await tap(vigiaKey('remote.row.readme.txt'));
    await tap(vigiaKey('remote.copy'));
    final file = File('$home/readme.txt');
    const contents =
        'Vaelik · Vigía\nArchivo de muestra. Solo existe en este laboratorio local.\n';
    await waitFor(
      'download',
      () =>
          file.existsSync() &&
          file.lengthSync() == utf8.encode(contents).length,
    );
    expect(file.readAsStringSync(), contents);
    await shot('laboratorio-descarga');
    await tap(vigiaKey('remote.row.reports'));
    await t.pump(const Duration(milliseconds: 70));
    await tap(vigiaKey('remote.row.reports'));
    await waitFor('subfolder', () => t.any(vigiaKey('remote.row.summary.txt')));
    await shot('laboratorio-directorio');
    ref.read(tabsProvider.notifier).select(0);
    await frame();
    expect(ref.read(tabsProvider).currentSession, same(term));
    expect(term.phase, Phase.connected);
    ref.read(tabsProvider.notifier).select(1);
    await frame();
    expect(browser.remote.path, '/srv/vaelik/reports');
    ref.read(tabsProvider.notifier)
      ..close(1)
      ..close(0);
    for (int i = 0; i < 5; i++) {
      await frame();
    }
    ref
        .read(tabsProvider.notifier)
        .openHost(backend.hosts().firstWhere((h) => h.label == 'Brisa'));
    await waitFor(
      'second authenticated terminal',
      () => ref.read(tabsProvider).currentSession?.phase == Phase.connected,
    );
    final second = ref.read(tabsProvider).currentSession!;
    expect(second.connected!.user, 'ops');
    await waitFor(
      'second distinct prompt',
      () => second.session.screenText().contains('ops@brisa'),
    );
    expect(second.session.screenText(), isNot(contains('deploy@atlas')));
    // No line from the previous server remains inserted or pending.
    expect(second.session.screenText(), isNot(contains('load average: 0.21')));
    ref.read(tabsProvider.notifier).close(0);
    for (int i = 0; i < 4; i++) {
      await frame();
    }
    // Reproduce Settings → preview → register → close → Hosts through
    // semantic actions. The native accessibility bridge must also be
    // checked independently with the OS reader on the release build.
    final semantics = t.ensureSemantics();
    try {
      Future<void> activate(String name) async {
        final button = vigiaKey(name);
        final node = t.getSemantics(button);
        expect(
          node.getSemanticsData().hasAction(ui.SemanticsAction.tap),
          isTrue,
          reason: name,
        );
        node.owner!.performAction(node.id, ui.SemanticsAction.tap);
        await t.pumpAndSettle();
      }

      final tabs = ref.read(tabsProvider.notifier);
      tabs.openPage(PageKind.settings);
      await t.pumpAndSettle();
      final entry = find.semantics.byLabel('Cuenta y Sync · Demo');
      final demo = find.semantics.byLabel(RegExp('Demo de cuenta'));
      final sample = find.semantics.byLabel(RegExp('alex@example[.]com'));
      expect(entry, findsOne);
      await activate('settings.account');
      expect(demo, findsOne);
      await activate('account.create');
      expect(sample, findsOne);
      await activate('account.close');
      expect(demo, findsNothing);
      expect(sample, findsNothing);
      expect(entry, findsOne);
      // The keyed navigation tile includes a tooltip. Activate the inner
      // accessible button with the server count, not its layout wrapper.
      final hosts = find.semantics.byLabel(RegExp(r'^Hosts\s+5$'));
      expect(hosts, findsOne);
      t.semantics.tap(hosts);
      await t.pumpAndSettle();
      expect(entry, findsNothing);
      expect(demo, findsNothing);
      expect(sample, findsNothing);
      expect(find.semantics.byLabel(RegExp('Atlas')), findsAtLeast(1));
      expect(vigiaKey('hosts.row.Atlas'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
