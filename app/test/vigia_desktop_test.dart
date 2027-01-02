import 'package:vaelik/core/vault_changes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/vigia.dart';
import 'package:vaelik/ui/vigia_art.dart';
import 'package:vaelik/ui/vigia_icon.dart';
import 'package:vaelik/ui/vigia_destination.dart';

import 'package:vaelik/history/history.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/terminal/terminal_pane.dart';
import 'package:vaelik/terminal/frame.dart' as frame;
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/l10n/l10n.dart';

import 'vigia_fixtures.dart';

void main() {
  setUpAll(() async {
    RustLib.initMock(api: VigiaApi());
    await loadVigiaFonts();
  });

  testWidgets('desktop identity, library and resuming the original pane', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester, connected: true);
    final original = ref.read(tabsProvider).sessions.single;
    expect(find.byType(VigiaPanorama), findsOneWidget);
    expect(find.text('Brisa'), findsWidgets);
    expect(find.text('ops@brisa.example.com:22'), findsOneWidget);
    await captureVigia(tester, 'inicio');
    await tester.tap(vigiaKey('vigia.nav.sessions'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).current, isA<PageTab>());
    await captureVigia(tester, 'sesiones');
    await tester.tap(vigiaKey('vigia.startTab'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).current, isNull);
    await tester.tap(vigiaKey('vigia.continue'));
    await tester.pump();
    expect(ref.read(tabsProvider).currentSession, same(original));
    expect(ref.read(tabsProvider).sessions, hasLength(1));
    await finishVigia(tester, ref);
  });

  testWidgets('desktop quick action respects the explicit keyboard selection', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester);
    ref
        .read(recentProvider.notifier)
        .add('address:demo@example.org:49342', 'demo');
    await tester.enterText(vigiaKey('quick.address'), 'demo@example.org:4934');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await captureVigia(tester, 'conexion');
    await tester.tap(vigiaKey('quick.connect'));
    await tester.pump();
    expect(ref.read(tabsProvider).sessions.single.target!.port, 49342);
    await finishVigia(tester, ref);
  });

  testWidgets(
    'small desktop keeps the portrait, endpoint and session across resizes',
    (tester) async {
      final ref = await vigiaDesktop(
        tester,
        connected: true,
        language: Language.en,
        size: const Size(760, 480),
      );
      final session = ref.read(tabsProvider).sessions.single;
      final platform = Theme.of(tester.element(vigiaKey('vigia.cover')))
          .platform;
      final mac = platform == TargetPlatform.macOS;
      // Flutter's target and the key profile can be simulated. AppKit, the
      // native window buttons and the IME still belong to the test host.
      ref
          .read(settingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              shortcutProfile: mac ? ShortcutProfile.mac : ShortcutProfile.pc,
            ),
          );
      await tester.pumpAndSettle();
      final addr = find.text('ops@brisa.example.com:22');
      expect(addr, findsOneWidget);
      final portrait = find.byType(VigiaPortrait);
      expect(portrait, findsOneWidget);
      expect(
        tester.getRect(addr).right,
        lessThan(tester.getRect(portrait).left),
      );
      await captureVigia(tester, 'compact-${platform.name}');
      await tester.tap(vigiaKey('vigia.continue'));
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).currentSession, same(session));
      final modifiers = mac
          ? [LogicalKeyboardKey.metaLeft]
          : [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft];
      for (final key in modifiers) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      for (final key in modifiers.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
      expect(session.findOpen, isTrue);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(session.findOpen, isTrue);
      expect(vigiaKey('vigia.tools'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(session.findOpen, isFalse);
      tester.view.physicalSize = const Size(760, 480);
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).currentSession, same(session));
      await tester.tap(vigiaKey('vigia.startTab'));
      await tester.pumpAndSettle();
      expect(addr, findsOneWidget);
      expect(portrait, findsOneWidget);
      await finishVigia(tester, ref);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('the compact portrait yields to a longer endpoint', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester, size: const Size(800, 600));
    const address = 'operaciones@amsterdam-04.servicios.example.net:2222';
    ref.read(recentProvider.notifier).add('address:$address', address);
    await tester.pumpAndSettle();
    final cover = vigiaKey('vigia.cover');
    final label = find.descendant(of: cover, matching: find.text(address));
    expect(label, findsOneWidget);
    expect(find.text('amsterdam-04.servicios.example.net'), findsOneWidget);
    expect(find.byType(VigiaPortrait), findsNothing);
    final endpoint = find.descendant(
      of: cover,
      matching: find.byType(VigiaDestination),
    );
    expect(
      find.descendant(of: endpoint, matching: find.text(address)),
      findsOneWidget,
    );
    await captureVigia(tester, 'inicio-direccion');
    await finishVigia(tester, ref);
  });

  testWidgets('all vector paths paint in each pose and with motion disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Wrap(
              children: [
                for (final pose in VigiaPose.values)
                  VigiaPortrait(height: 118, pose: pose, compass: true),
                for (final glyph in Glyph.values) VigiaIcon(glyph),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide tablet cannot opt in to the desktop preview', (
    tester,
  ) async {
    Device.debugMobile = true;
    addTearDown(() => Device.debugMobile = null);
    await tester.pumpWidget(
      Vigia(
        accountPreview: (_) => const SizedBox(),
        child: Builder(
          builder: (context) {
            expect(Vigia.of(context), isFalse);
            expect(Vigia.accountOf(context), isNull);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  });

  testWidgets(
    'hosts select without connecting and keep their environment while filtering',
    (tester) async {
      final ref = await vigiaDesktop(tester, connected: true);
      await tester.tap(vigiaKey('vigia.nav.hosts'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.inspector.atlas'), findsOneWidget);
      await captureVigia(tester, 'hosts');
      await tester.tap(vigiaKey('hosts.row.Norte'));
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).sessions, hasLength(1));
      expect(vigiaKey('vigia.inspector.norte'), findsOneWidget);
      await tester.tap(vigiaKey('vigia.inspector.art'));
      await tester.pumpAndSettle();
      await captureVigia(tester, 'paisajes');
      await tester.tap(vigiaKey('vigia.landscape.ice'));
      await tester.pumpAndSettle();
      final images = tester.widgetList<LandscapeImage>(
        find.descendant(
          of: vigiaKey('hosts.row.Norte'),
          matching: find.byType(LandscapeImage),
        ),
      );
      expect(images.single.scene, Landscape.ice);
      await tester.tap(vigiaKey('vigia.filter.sessions'));
      await tester.pumpAndSettle();
      expect(vigiaKey('hosts.row.Brisa'), findsOneWidget);
      expect(vigiaKey('hosts.row.Norte'), findsNothing);
      await tester.tap(vigiaKey('hosts.filter.all'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.filters'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('hosts.filter.env.Producción'));
      await tester.pumpAndSettle();
      expect(vigiaKey('hosts.row.Atlas'), findsOneWidget);
      expect(vigiaKey('hosts.row.Norte'), findsNothing);
      await tester.tap(vigiaKey('vigia.inspector.close'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.inspector'), findsNothing);
      await tester.tap(vigiaKey('vigia.showInspector'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.inspector.atlas'), findsOneWidget);
      await finishVigia(tester, ref);
    },
  );

  testWidgets('cards, sorting, and the command palette share host identity', (
    tester,
  ) async {
    final ref = await vigiaDesktop(tester);
    await tester.tap(vigiaKey('vigia.nav.hosts'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.hostOrder'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.order.name'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('hosts.view.cards'));
    await tester.pumpAndSettle();
    expect(vigiaKey('hosts.card.Atlas'), findsOneWidget);
    await captureVigia(tester, 'tarjetas');
    await tester.tap(vigiaKey('hosts.view.list'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Atlas');
    await tester.pumpAndSettle();
    final choice = vigiaKey('palette.host.Atlas');
    expect(
      find.descendant(of: choice, matching: find.text('Producción')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: choice,
        matching: find.text('deploy@atlas.example.com:22'),
      ),
      findsOneWidget,
    );
    await captureVigia(tester, 'paleta');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await finishVigia(tester, ref);
  });

  for (final (w, h, scale) in [
    (800.0, 600.0, 1.0),
    (1024.0, 680.0, 1.5),
    (880.0, 640.0, 2.0),
  ]) {
    testWidgets('adaptive home and hosts at $w x $h and $scale', (
      tester,
    ) async {
      final ref = await vigiaDesktop(tester, size: Size(w, h), scale: scale);
      expect(tester.takeException(), isNull);
      expect(
        find.byType(VigiaPortrait),
        scale <= 1.5 ? findsOneWidget : findsNothing,
      );
      expect(find.text('deploy@atlas.example.com:22'), findsWidgets);
      await captureVigia(tester, 'inicio-${w.toInt()}');
      await tester.tap(vigiaKey('vigia.nav.hosts'));
      await tester.pumpAndSettle();
      final row = vigiaKey('hosts.row.Atlas');
      expect(
        find.descendant(
          of: row,
          matching: find.text('deploy@atlas.example.com:22'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Producción')),
        findsOneWidget,
      );
      await captureVigia(tester, 'hosts-${w.toInt()}');
      await tester.tap(vigiaKey('hosts.details.Atlas'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.inspector.atlas'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(vigiaKey('vigia.inspector.close'));
      await tester.pumpAndSettle();
      await finishVigia(tester, ref);
    });
  }

  testWidgets(
    'terminal tools paste into the bound shell, preserve focus mode and splits',
    (tester) async {
      final data = VigiaCore();
      final ref = await vigiaDesktop(tester, data: data, connected: true);
      final c = ref.read(tabsProvider).sessions.single;
      final session = data.sessions.single;
      final sidebar = ref.read(settingsProvider).sidebar;
      await tester.tap(vigiaKey('vigia.continue'));
      await tester.pumpAndSettle();
      expect(find.byType(TerminalPane), findsOneWidget);
      expect(vigiaKey('vigia.tools'), findsOneWidget);
      for (final key in [
        'vigia.find',
        'vigia.split',
        'vigia.focus',
        'vigia.toggleTools',
        'tabs.new',
      ]) {
        expect(
          tester.getSemantics(vigiaKey(key)).label,
          isNotEmpty,
          reason: key,
        );
      }
      expect(
        tester
            .getSemantics(
              find.descendant(
                of: vigiaKey('vigia.globalMenu'),
                matching: find.byType(IconButton),
              ),
            )
            .label,
        'Más acciones',
      );
      // Feed the approved sample output to the actual glyph renderer. No
      // input is sent to a shell or injected by the application.
      final renderer = c.currentRenderer!;
      renderer.apply(_exampleFrame());
      await tester.pumpAndSettle();
      expect(renderer.rowText(1), contains('ops@brisa ~ > uptime'));
      expect(renderer.rowText(11), contains('24ms'));
      expect(session.sentTexts, isEmpty);
      await captureVigia(tester, 'terminal');
      await tester.tap(vigiaKey('vigia.snippet.0'));
      await tester.pumpAndSettle();
      expect(session.sentTexts, isEmpty);
      expect(session.pastedTexts, ['uptime']);
      expect(ref.read(tabsProvider).currentSession, same(c));
      ref
          .read(historyProvider.notifier)
          .add('pwd', c, origin: CommandOrigin.own);
      await tester.tap(vigiaKey('vigia.tools.history'));
      await tester.pumpAndSettle();
      expect(find.text('pwd'), findsOneWidget);
      await tester.tap(vigiaKey('vigia.history.0'));
      await tester.pumpAndSettle();
      expect(session.pastedTexts, ['uptime', 'pwd']);
      expect(session.sentTexts, isEmpty);
      ref
          .read(historyProvider.notifier)
          .add('whoami', c, origin: CommandOrigin.unknown);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.history.0'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(session.pastedTexts, ['uptime', 'pwd']);
      expect(session.sentTexts, isEmpty);
      await tester.tap(vigiaKey('vigia.focus'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.nav.start'), findsNothing);
      expect(vigiaKey('vigia.tools'), findsNothing);
      expect(ref.read(settingsProvider).sidebar, sidebar);
      expect(ref.read(tabsProvider).currentSession, same(c));
      await tester.tap(vigiaKey('vigia.focus'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.toggleTools'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.tools'), findsNothing);
      await tester.tap(vigiaKey('vigia.find'));
      await tester.pumpAndSettle();
      expect(c.findOpen, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.split'));
      await tester.pumpAndSettle();
      expect(
        (ref.read(tabsProvider).current! as SessionTab).panes.isSplit,
        isTrue,
      );
      await captureVigia(tester, 'division');
      expect(tester.takeException(), isNull);
      await finishVigia(tester, ref);
    },
  );

  testWidgets('multiline insertion requires review, even in a single pane', (
    tester,
  ) async {
    final data = VigiaCore()
      ..snippetList = [
        SnippetView(
          id: 'two',
          rev: BigInt.one,
          spec: const SnippetSpec(label: 'Dos líneas', script: 'pwd\nuptime'),
          variables: const SnippetVariables(asked: [], builtins: []),
        ),
      ];
    final ref = await vigiaDesktop(tester, data: data, connected: true);
    await tester.tap(vigiaKey('vigia.continue'));
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('vigia.snippet.0'));
    await tester.pumpAndSettle();
    expect(vigiaKey('snippet.review.run'), findsOneWidget);
    expect(data.sessions.single.pastedTexts, isEmpty);
    expect(data.sessions.single.sentTexts, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(data.sessions.single.pastedTexts, isEmpty);
    await finishVigia(tester, ref);
  });

  testWidgets(
    'small windows use a detached tools panel and keep the terminal alive',
    (tester) async {
      final ref = await vigiaDesktop(
        tester,
        connected: true,
        size: const Size(800, 590),
      );
      await tester.tap(vigiaKey('vigia.continue'));
      await tester.pumpAndSettle();
      final pane = tester.state(find.byType(TerminalPane));
      expect(vigiaKey('vigia.tools'), findsNothing);
      await tester.tap(vigiaKey('vigia.toggleTools'));
      await tester.pumpAndSettle();
      expect(vigiaKey('vigia.tools'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(TerminalPane)), same(pane));
      await finishVigia(tester, ref);
    },
  );

  testWidgets(
    'the desktop editor keeps environment, host and unsaved changes distinct',
    (tester) async {
      final data = VigiaCore();
      final ref = await vigiaDesktop(tester, data: data);
      await tester.tap(vigiaKey('vigia.nav.hosts'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('hosts.row.Norte'));
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('vigia.inspector.edit'));
      await tester.pumpAndSettle();
      expect(vigiaKey('host.label'), findsOneWidget);
      expect(find.byKey(const ValueKey('env.pre')), findsOneWidget);
      await captureVigia(tester, 'editor-host');
      await tester.enterText(vigiaKey('host.label'), 'Revisión');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Revisión'), findsOneWidget);
      await tester.enterText(vigiaKey('host.label'), 'Norte');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(vigiaKey('host.label'), findsNothing);
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await finishVigia(tester, ref);
    },
  );

  testWidgets('a new host editor fits a short desktop at double scale', (
    tester,
  ) async {
    final ref = await vigiaDesktop(
      tester,
      size: const Size(760, 480),
      scale: 2,
    );
    ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('hosts.new'));
    await tester.pumpAndSettle();
    final env = vigiaKey('setting.environment');
    await tester.ensureVisible(env);
    await tester.pumpAndSettle();
    await tester.tap(env);
    await tester.pumpAndSettle();
    await tester.ensureVisible(vigiaKey('env.pre'));
    await tester.pumpAndSettle();
    await captureVigia(tester, 'editor-zoom');
    await finishVigia(tester, ref);
  });

  testWidgets(
    'the quick button names the highlighted action until Escape or a text change',
    (tester) async {
      final ref = await vigiaDesktop(tester);
      final address = vigiaKey('quick.address');
      final button = vigiaKey('quick.connect');
      Finder label(String name) =>
          find.descendant(of: button, matching: find.text(name));
      await tester.enterText(address, 'demo@staging.example.com:2200');
      await tester.pumpAndSettle();
      expect(label('Conectar'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(label('Guardar'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(label('Conectar'), findsOneWidget);
      await tester.enterText(address, 'demo@staging.example.com:2201');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(label('Guardar'), findsOneWidget);
      await tester.enterText(address, 'demo@staging.example.com:2202');
      await tester.pumpAndSettle();
      expect(label('Conectar'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await captureVigia(tester, 'guardar-destino');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(ref.read(tabsProvider).tabs, isEmpty);
      expect(find.text('2202'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await finishVigia(tester, ref);
    },
  );

  testWidgets(
    'Shift + 7 on ES reaches quick connect from window focus only on Start',
    (tester) async {
      final ref = await vigiaDesktop(tester);
      Future<void> slash() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit7, character: '/');
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
      }

      final field = vigiaKey('quick.address');
      await slash();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      await tester.enterText(field, 'ssh://demo');
      await slash();
      expect(tester.widget<TextField>(field).controller!.text, 'ssh://demo');
      ref.read(tabsProvider.notifier).openPage(PageKind.hosts);
      await tester.pumpAndSettle();
      await tester.tap(vigiaKey('hosts.search'));
      await tester.pumpAndSettle();
      final active = primaryFocus;
      await slash();
      expect(primaryFocus, same(active));
      expect(field, findsNothing);
      await finishVigia(tester, ref);
    },
  );

  testWidgets(
    'broadcast retains the recipient number, exit action and semantics while resizing',
    (tester) async {
      const title = 'Guardia · producción · europe-west · máquina de informes';
      final ref = await vigiaDesktop(tester, connected: true);
      await tester.tap(vigiaKey('vigia.continue'));
      await tester.pumpAndSettle();
      final tabs = ref.read(tabsProvider.notifier);
      final tab = ref.read(tabsProvider).current! as SessionTab;
      final first = tab.panes.active.controller!..customTitle = title;
      tabs.split(Axis.horizontal);
      tabs.fillSame(tab, tab.panes.leaves.last);
      final second = tab.panes.leaves.last.controller!
        ..customTitle = title
        ..phase = Phase.connected
        ..connected = first.connected;
      expect(first, isNot(same(second)));
      tab.panes.setBroadcast(true);
      await tester.pumpAndSettle();
      final exit = vigiaKey('broadcast.exit');
      final l = tester.element(exit).l10n;
      final both = l.broadcastBanner(2, 2, '$title 1, $title 2');
      final summary = vigiaKey('vigia.broadcast.summary');
      expect(tester.getSemantics(summary).label, both);
      await captureVigia(tester, 'difusion');
      tab.panes.setReceives(tab.panes.leaves.first, false);
      final one = l.broadcastBanner(1, 2, '$title 2');
      await tester.pumpAndSettle();
      expect(tester.getSemantics(summary).label, one);
      tabs.focusPaneOf(tab, tab.panes.leaves.first);
      tester.view.physicalSize = const Size(760, 480);
      ref
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(textScale: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(exit.hitTestable(), findsOneWidget);
      expect(tester.getSemantics(summary).label, one);
      await captureVigia(tester, 'difusion-zoom');
      expect(vigiaKey('vigia.pane.number'), findsNWidgets(4));
      await tester.tap(vigiaKey('vigia.broadcast.recipients'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(of: dialog, matching: find.text('$title 2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('$title 1')),
        findsNothing,
      );
      await captureVigia(tester, 'destinos-zoom');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(exit);
      await tester.pumpAndSettle();
      expect(tab.panes.broadcast, isFalse);
      expect(tab.panes.isSplit, isTrue);
      await finishVigia(tester, ref);
    },
  );

  testWidgets('folded window restores the correct split and a reordered tab', (
    tester,
  ) async {
    final data = VigiaCore();
    final ref = await vigiaDesktop(tester, data: data, connected: true);
    final tabs = ref.read(tabsProvider.notifier);
    await tester.tap(vigiaKey('sidebar.fold'));
    await tester.pumpAndSettle();
    expect(vigiaKey('rail.start'), findsOneWidget);
    await captureVigia(tester, 'rail');
    await tester.tap(vigiaKey('rail.sessions'));
    await tester.pumpAndSettle();
    expect((ref.read(tabsProvider).current as PageTab).page, PageKind.sessions);
    await tester.tap(vigiaKey('rail.start'));
    await tester.pumpAndSettle();
    tabs.select(0);
    final tab = ref.read(tabsProvider).current! as SessionTab;
    final brisa = tab.panes.active.controller!;
    tabs.split(Axis.horizontal);
    final pane = tab.panes.leaves.last;
    tabs.fillPane(tab, pane, host: data.hostList.first);
    final atlas = pane.controller!..phase = Phase.connected;
    tabs.focusPaneOf(tab, tab.panes.leaves.first);
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).currentSession, same(brisa));
    await tester.tap(vigiaKey('rail.favorite.Atlas'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).currentSession, same(atlas));
    expect(ref.read(tabsProvider).sessions, hasLength(2));
    tabs.showStart();
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('rail.open'));
    await tester.pumpAndSettle();
    tabs.move(0, 1);
    await tester.pumpAndSettle();
    await tester.tap(vigiaKey('rail.open.Brisa · Atlas'));
    await tester.pumpAndSettle();
    expect(ref.read(tabsProvider).current, same(tab));
    await tester.tap(vigiaKey('rail.expand'));
    await tester.pumpAndSettle();
    expect(vigiaKey('vigia.nav.hosts'), findsOneWidget);
    await finishVigia(tester, ref);
  });

  testWidgets('folded sidebar can reach library and settings with large text', (
    tester,
  ) async {
    final ref = await vigiaDesktop(
      tester,
      connected: true,
      size: const Size(760, 480),
      scale: 2,
    );
    await tester.tap(vigiaKey('sidebar.fold'));
    await tester.pumpAndSettle();
    expect(vigiaKey('rail.settings').hitTestable(), findsOneWidget);
    await tester.tap(vigiaKey('rail.library'));
    await tester.pumpAndSettle();
    final snippets = vigiaKey('rail.library.snippets');
    await tester.ensureVisible(snippets);
    await tester.pumpAndSettle();
    await tester.tap(snippets);
    await tester.pumpAndSettle();
    expect((ref.read(tabsProvider).current as PageTab).page, PageKind.snippets);
    await tester.tap(vigiaKey('rail.settings'));
    await tester.pumpAndSettle();
    expect((ref.read(tabsProvider).current as PageTab).page, PageKind.settings);
    await finishVigia(tester, ref);
  });

  testWidgets(
    'host checks clear both inline and announced errors after each correction',
    (tester) async {
      final ref = await vigiaDesktop(tester);
      await tester.tap(vigiaKey('start.newHost'));
      await tester.pumpAndSettle();
      final name = vigiaKey('host.label');
      final l = tester.element(name).l10n;
      final save = find.widgetWithText(OutlinedButton, l.save);
      final address = vigiaKey('host.address');
      expect(
        tester.getTopLeft(vigiaKey('setting.user')).dy,
        lessThan(tester.getTopLeft(vigiaKey('host.group')).dy),
      );
      expect(
        tester.getTopLeft(vigiaKey('setting.port')).dy,
        lessThan(tester.getTopLeft(vigiaKey('setting.environment')).dy),
      );
      expect(vigiaKey('setting.identity').hitTestable(), findsOneWidget);
      Future<void> wrong(
        Finder field,
        String message,
        String correction,
      ) async {
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
        final announcement = find.bySemanticsLabel(
          RegExp(RegExp.escape(message)),
        );
        expect(announcement, findsWidgets);
        await tester.enterText(field, correction);
        await tester.pumpAndSettle();
        expect(find.text(message), findsNothing);
        expect(announcement, findsNothing);
      }

      await wrong(name, l.hostNeedsName, 'Mar');
      await wrong(address, l.missingAddress, 'mar.example.com');
      await tester.tap(vigiaKey('setting.port'));
      await tester.pumpAndSettle();
      final port = vigiaKey('settings.port');
      await tester.enterText(port, '70000');
      await wrong(port, l.portRange, '2202');
      expect(ref.read(tabsProvider).sessions, isEmpty);
      await captureVigia(tester, 'editor-nuevo');
      await finishVigia(tester, ref);
    },
  );

  for (final (size, scale) in [
    (const Size(1280, 800), 1.0),
    (const Size(760, 480), 2.0),
  ]) {
    testWidgets(
      'finding in session leaves the whole cell grid uncovered at $scale',
      (tester) async {
        final ref = await vigiaDesktop(
          tester,
          connected: true,
          size: size,
          scale: scale,
        );
        await tester.tap(vigiaKey('vigia.continue'));
        await tester.pumpAndSettle();
        final c = ref.read(tabsProvider).currentSession!;
        final terminal = find.byType(TerminalPane);
        final area = tester.getRect(terminal);
        final focus = primaryFocus;
        c.currentRenderer!.apply(_exampleFrame());
        c.openFind();
        await tester.pumpAndSettle();
        final field = vigiaKey('find.text');
        expect(field.hitTestable(), findsOneWidget);
        await tester.enterText(field, 'status');
        await tester.pump(const Duration(milliseconds: 160));
        c
          ..findTotal = 1
          ..findSelected = 1
          ..notify();
        await tester.pumpAndSettle();
        expect(tester.getRect(terminal), area);
        expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(area.top));
        expect(c.findText, 'status');
        final l = tester.element(field).l10n;
        expect(find.bySemanticsLabel(l.findClose), findsOneWidget);
        expect(find.bySemanticsLabel(l.findCount(1, 1)), findsOneWidget);
        if (size.width >= 1200) {
          expect(find.bySemanticsLabel(l.findOlder), findsOneWidget);
          expect(find.bySemanticsLabel(l.findNewer), findsOneWidget);
        }
        await captureVigia(tester, 'buscar-${size.width.toInt()}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(c.findOpen, isFalse);
        expect(tester.getRect(terminal), area);
        expect(primaryFocus, same(focus));
        await finishVigia(tester, ref);
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'split repeats its source ahead of other tabs and hosts at $scale',
      (tester) async {
        final ref = await vigiaDesktop(
          tester,
          connected: true,
          scale: scale,
          size: scale == 2 ? const Size(760, 480) : const Size(1280, 800),
        );
        final tabs = ref.read(tabsProvider.notifier);
        tabs.openLocal();
        await tester.pumpAndSettle();
        final tab = ref.read(tabsProvider).current! as SessionTab;
        tabs.split(Axis.horizontal);
        await tester.pumpAndSettle();
        final field = vigiaKey('pane.search');
        final dy = tester.getTopLeft(field).dy;
        await captureVigia(tester, 'dividir-local-${scale.toInt()}');
        for (final text in ['Atlas', 'ZZZ', '']) {
          await tester.enterText(field, text);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(field).dy, closeTo(dy, 1));
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tab.panes.leaves.last.controller?.isLocal, isTrue);
        expect(ref.read(tabsProvider).tabs, hasLength(2));
        tabs.select(0);
        final remote = ref.read(tabsProvider).current! as SessionTab;
        tabs.split(Axis.horizontal);
        await tester.pumpAndSettle();
        await captureVigia(tester, 'dividir-ssh-${scale.toInt()}');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(remote.panes.leaves.last.controller?.hostId, 'brisa');
        expect(ref.read(tabsProvider).tabs, hasLength(2));
        expect(tester.takeException(), isNull);
        await finishVigia(tester, ref);
      },
    );
  }

  testWidgets(
    'a removed source stays disabled and Enter never starts a shell',
    (tester) async {
      final data = VigiaCore();
      final ref = await vigiaDesktop(tester, data: data, connected: true);
      final tabs = ref.read(tabsProvider.notifier);
      tabs.select(0);
      final remote = ref.read(tabsProvider).current! as SessionTab;
      tabs.split(Axis.horizontal);
      await tester.pumpAndSettle();
      data.hostList = data.hostList.where((h) => h.id != 'brisa').toList();
      ref.read(vaultChangesProvider.notifier).opened();
      await tester.pumpAndSettle();
      final field = vigiaKey('pane.search');
      expect(find.text(tester.element(field).l10n.deletedHost), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(remote.panes.leaves.last.controller, isNull);
      expect(ref.read(tabsProvider).sessions, hasLength(1));
      await tester.enterText(field, 'Atlas');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(remote.panes.leaves.last.controller?.hostId, 'atlas');
      await finishVigia(tester, ref);
    },
  );

  // The prototype's combined view lays out the Mac at 1238 x 730 before
  // scaling it down. Capture those exact logical dimensions, then a monitor.
  testWidgets(
    'match the desktop reference and resize without losing the destination',
    (tester) async {
      final ref = await vigiaDesktop(
        tester,
        connected: true,
        size: const Size(1238, 730),
      );
      final session = ref.read(tabsProvider).sessions.single;
      for (final (size, tag) in [
        (const Size(1238, 730), 'referencia'),
        (const Size(1920, 1080), 'amplio'),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.continue').hitTestable(), findsOneWidget);
        expect(find.text('ops@brisa.example.com:22'), findsOneWidget);
        await captureVigia(tester, 'inicio-$tag');
        await tester.tap(vigiaKey('vigia.nav.hosts'));
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.inspector.atlas'), findsOneWidget);
        await captureVigia(tester, 'hosts-$tag');
        await tester.tap(vigiaKey('vigia.startTab'));
        await tester.pumpAndSettle();
        await tester.tap(vigiaKey('vigia.continue'));
        await tester.pumpAndSettle();
        expect(ref.read(tabsProvider).currentSession, same(session));
        session.currentRenderer!.apply(_exampleFrame());
        await tester.pumpAndSettle();
        expect(vigiaKey('vigia.tools'), findsOneWidget);
        await captureVigia(tester, 'terminal-$tag');
        await tester.tap(vigiaKey('vigia.startTab'));
        await tester.pumpAndSettle();
      }
      await finishVigia(tester, ref);
    },
  );
}

/// Test data in the same cell format as a decoded terminal frame.
frame.TermFrame _exampleFrame() {
  const plain = 0;
  const mint = 0x01000006;
  const gold = 0x01000003;
  const blue = 0x01000004;
  const prompt = ('ops@brisa ~ > ', mint);
  frame.RowUpdate row(int index, List<(String, int)> pieces) {
    var start = 0;
    final spans = <frame.Span>[];
    for (final (text, fg) in pieces) {
      spans.add(
        frame.Span(
          col: start,
          width: text.length,
          fg: fg,
          bg: 0,
          attrs: 0,
          text: text,
        ),
      );
      start += text.length;
    }
    return frame.RowUpdate(index, spans);
  }

  return frame.TermFrame(
    full: true,
    cols: 90,
    rows: 30,
    cursor: const frame.TermCursor(
      row: 14,
      col: 14,
      shape: frame.CursorShape.hollowBlock,
      visible: true,
    ),
    displayOffset: 0,
    lines: [
      row(1, [prompt, ('uptime', plain)]),
      row(2, [('09:41:06  up 12 days,  4:31,  1 user', plain)]),
      row(3, [('load average: 0.21, 0.18, 0.14', mint)]),
      row(5, [prompt, ('ls', plain)]),
      row(6, [
        ('configs/   logs/   ', blue),
        ('README.md   ', plain),
        ('status.json', gold),
      ]),
      row(8, [prompt, ('cat status.json', plain)]),
      row(9, [('{', plain)]),
      row(10, [
        ('  "status"', blue),
        (': ', plain),
        ('"ok"', mint),
        (',', plain),
      ]),
      row(11, [('  "latency"', blue), (': ', plain), ('"24ms"', mint)]),
      row(12, [('}', plain)]),
      row(14, [prompt]),
    ],
  );
}
