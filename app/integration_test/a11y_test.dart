// Every screen and editor against the accessibility guidelines (those of
// ../test/a11y.dart), in four looks (two themes and a high-contrast one, two
// languages, three text sizes, a large window and the smallest): whatever can
// be pressed has a name, an action a screen reader can use, and is at least
// 28×28; text reads on what it sits on (4.5:1) and is never under 12 px; and
// the terminal reads its lines to a screen reader.
//
//   fvm flutter test integration_test/a11y_test.dart -d macos

@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kPrimaryButton, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/library.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/rust_init.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/settings/open.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/hosts/editor/pickers.dart';
import 'package:vaelik/hosts/sidebar.dart';
import 'package:vaelik/import/program_preview.dart';
import 'package:vaelik/import/termius_consent.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/logs/log_viewer.dart';
import 'package:vaelik/src/rust/api/app.dart';
import 'package:vaelik/src/rust/api/identities.dart';
import 'package:vaelik/src/rust/api/keychain.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/terminal/controller.dart';
import 'package:vaelik/core/keys.dart';
import 'package:vaelik/ui/search_picker.dart';
import 'package:vaelik/window/sidebar_state.dart';

import '../test/a11y.dart';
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

/// A screenshot, next to those of the window tests.
Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary =
      _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.5);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final dir = Directory(_shotsPath)..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
}

/// One way of seeing the app: a theme, a language, a text size and a
/// window.
class _Look {
  const _Look(
    this.name, {
    required this.language,
    required this.brightness,
    this.darkTheme,
    this.textScale = 1,
    this.size = const Size(1280, 800),
  });

  final String name;
  final String language;
  final Brightness brightness;
  final String? darkTheme;
  final double textScale;
  final Size size;
}

const _looks = [
  _Look('Grafito, es, 100 %', language: 'es', brightness: Brightness.dark),
  _Look(
    'Papel, en, 150 %',
    language: 'en',
    brightness: Brightness.light,
    textScale: 1.5,
  ),
  _Look(
    'Alto contraste, es, 760×480',
    language: 'es',
    brightness: Brightness.dark,
    darkTheme: 'contraste',
    size: Size(760, 480),
  ),
  // As large as the app lets the text be.
  _Look(
    'Grafito, es, 200 %',
    language: 'es',
    brightness: Brightness.dark,
    textScale: 2,
  ),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initRustLib);

  for (final look in _looks) {
    testWidgets(
      'every screen and editor, ${look.name}: named, usable by a screen '
      'reader, big enough to press and readable',
      (tester) => _walk(tester, look),
    );
  }
}

Future<void> _walk(WidgetTester tester, _Look look) async {
  final l = lookupAppLocalizations(Locale(look.language));
  {
    final dir = await Directory.systemTemp.createTemp('vaelik-a11y-');
    final ssh = Directory('${dir.path}/ssh')..createSync();
    const key =
        'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILg+ccEU+buKk8f5ORMPyzCAzWM04Omv+MOaI8CvGd7f';
    File('${ssh.path}/known_hosts').writeAsStringSync('10.0.4.21 $key\n');
    final app = await Vaelik.openWithSshDir(
      dataDir: '${dir.path}/data',
      sshDir: ssh.path,
    );
    addTearDown(() => deleteCoreFolder(dir, core: app));
    final group = await app.createGroup(spec: const GroupSpec(name: 'prod'));
    final web = await app.createHost(
      spec: HostSpec(label: 'web', address: 'web.example.com', groupId: group),
    );
    await app.createHost(
      spec: const HostSpec(label: 'db', address: '10.0.4.21'),
    );
    await app.generateKey(
      name: 'id_ed25519',
      kind: SshKeyType.ed25519,
      comment: 'ana@portatil',
    );
    await app.createWorkspace(
      spec: WorkspaceSpec(
        name: 'Producción',
        tabs: [
          WorkspaceTabSpec(
            panes: [
              const WorkspacePane(
                split: WorkspaceSplit(vertical: false, ratio: 0.5),
                active: false,
              ),
              WorkspacePane(target: WorkspaceTarget(hostId: web), active: true),
              const WorkspacePane(target: WorkspaceTarget(), active: false),
            ],
          ),
        ],
        active: 0,
      ),
    );
    await app.createTunnel(
      spec: TunnelSpec(
        label: 'Postgres',
        hostId: web,
        kind: TunnelKind.local,
        listenPort: 15432,
        destHost: 'localhost',
        destPort: 5432,
        autostart: false,
      ),
    );
    await app.createIdentity(
      spec: const IdentitySpec(label: 'deploy', user: 'deploy'),
    );
    await app.createSnippet(
      spec: const SnippetSpec(label: 'Logs', script: 'journalctl -n {{n}}'),
    );
    await app.trustHostKey(host: 'web.example.com', port: 22, key: key);
    // The local terminal recorded: its log's chip, page and viewer.
    app.setLogsConfig(
      config: LogsConfig(
        recordLocal: true,
        keepDays: 30,
        maxBytes: BigInt.from(1 << 30),
      ),
    );
    final settings = File('${dir.path}/data/settings.json')
      ..writeAsStringSync(
        jsonEncode({
          'language': look.language,
          'welcomed': true,
          'text_scale': look.textScale,
          'dark_theme': ?look.darkTheme,
        }),
      );

    tester.view.physicalSize = look.size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = look.brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final semantics = tester.ensureSemantics();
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

    final problems = <String>[];
    // Content that does not fit (a small window, large text) is a problem
    // like the rest, said with where it happened, not a crash at the end.
    var step = 'start';
    final reported = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('overflowed')) {
        problems.add(
          '== ${look.name}: after $step\n'
          '${d.toString().split('\n').where((l) => l.trim().isNotEmpty).take(40).join('\n')}',
        );
        return;
      }
      reported?.call(d);
    };
    // Put back before the test ends: the binding checks it then.
    WidgetController.hitTestWarningShouldBeFatal = true;
    try {
      Future<void> audit(String where) async {
        step = where;
        await tester.pump(const Duration(milliseconds: 400));
        problems.addAll(
          await a11yProblems(tester, look: look.name, screen: where),
        );
      }

      // Into view first: in a small window or with large text, what comes
      // next may be below the fold.
      // Pressed only once it can be: a closing dialog still holds the
      // pointer for its animation. A press that misses would audit the
      // wrong screen, so it fails the test.
      Future<void> tapOn(Finder f, {bool secondary = false}) async {
        await tester.ensureVisible(f);
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          // What loads above it can push it out of view again.
          await tester.ensureVisible(f.first);
          final target = tester.renderObject(f.first);
          final at = tester.getCenter(f.first, warnIfMissed: false);
          if (tester.hitTestOnBinding(at).path.any((e) => e.target == target)) {
            break;
          }
        }
        await tester.tap(
          f.first,
          buttons: secondary ? kSecondaryButton : kPrimaryButton,
        );
      }

      Future<void> tapText(String text, {bool secondary = false}) async {
        await tapOn(find.text(text).first, secondary: secondary);
        await tester.pump(const Duration(milliseconds: 400));
      }

      // On macOS a text field leaves Escape to the system, which answers
      // by cancelling. A key sent from here never gets to the system, so
      // its answer is given instead: a dialog left open covers what the
      // walk opens next.
      Future<void> close() async {
        final editing = primaryFocus?.context
            ?.findAncestorStateOfType<EditableTextState>();
        final handled = await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        if (!handled && defaultTargetPlatform == TargetPlatform.macOS) {
          editing?.performSelector('cancelOperation:');
        }
        await tester.pump(const Duration(milliseconds: 400));
      }

      // Who updated sees the news once.
      expect(find.text(l.whatsNew), findsOneWidget);
      await audit("what's new");
      await _shot(tester, '37-whats-new');
      await tapOn(find.byKey(const ValueKey('news.start')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('start');
      // Every host on their page; a host's and a group's editors from there.
      tabs.openPage(PageKind.hosts);
      await audit('hosts page');
      await tapText('web', secondary: true);
      await tapText(l.editEllipsis);
      await audit('host editor');
      // Its group, from a list with a search: all of them, and none found.
      await tapOn(find.byKey(const ValueKey('host.group')));
      await tester.pump(const Duration(milliseconds: 400));
      final pickerQuery = find.byKey(const ValueKey('picker.query'));
      expect(pickerQuery, findsOneWidget);
      await audit('a group to choose');
      await tester.enterText(pickerQuery, 'zzzz');
      await tester.pump();
      expect(find.text(l.noGroupMatches), findsOneWidget);
      await audit('a group to choose: none found');
      await close();
      await tapOn(find.byKey(const ValueKey('settings.advanced')));
      await audit('host editor: advanced');
      await close();
      // The group's name, upper-cased or not by the theme.
      await tapOn(
        find.textContaining(RegExp(r'^prod$', caseSensitive: false)).first,
        secondary: true,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tapText(l.editGroup);
      await audit('group editor');
      // Its environment: the marks to choose from, and one of its own.
      await tapOn(find.byKey(const ValueKey('setting.environment')));
      await tester.pump(const Duration(milliseconds: 300));
      await tapOn(find.byKey(const ValueKey('env.prod')));
      await audit('group editor: environment');
      await tapOn(find.byKey(const ValueKey('env.other')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(
        find.byKey(const ValueKey('envDialog.name')),
        'Cliente',
      );
      await audit('another environment');
      await close();
      // The mark chosen is a change: leaving asks first.
      await close();
      expect(find.text(l.discardChangesTitle), findsOneWidget);
      await audit('discard changes');
      await tapText(l.discardChanges);
      // Back to the start page.
      tabs.closeCurrent();
      await tester.pump(const Duration(milliseconds: 400));

      // With connections behind: the recent ones, what the quick connection
      // suggests, and every shortcut.
      final recent = container.read(recentProvider.notifier);
      recent.add(
        'host:$web',
        'web',
        now: DateTime.now().subtract(const Duration(hours: 1)),
      );
      recent.end('host:$web', tmux: true);
      recent.add('address:ops@10.0.0.9', 'ops@10.0.0.9');
      // And a favorite, in the sidebar and on the start page.
      await app.setFavorite(id: web, favorite: true);
      // The window hears of it from the core.
      await tester.pump(const Duration(milliseconds: 100));
      await audit('start: recent connections');
      await _shot(tester, '39-start-recent');
      final quick = find.byKey(const ValueKey('quick.address'));
      await tester.enterText(quick, 'w');
      await audit('start: suggestions');
      await tester.enterText(quick, '');
      await tapOn(find.byKey(const ValueKey('start.shortcuts')));
      await audit('shortcuts');
      await close();

      tabs.openPage(PageKind.settings);
      await audit('settings: general');
      await tapOn(find.byKey(const ValueKey('about.report')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('report a problem');
      await _shot(tester, '38-report');
      await close();
      await tapText(l.settingsAppearance);
      await audit('settings: appearance');
      await tapText(l.settingsTerminal);
      await audit('settings: terminal');
      await tapOn(find.byKey(const ValueKey('highlight.add')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('a highlighting rule');
      await close();
      await tapOn(find.byKey(const ValueKey('settings.section.logs')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('settings: logs');
      await tapOn(find.byKey(const ValueKey('settings.section.security')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('settings: security');

      tabs.openPage(PageKind.tunnels);
      await audit('tunnels');
      await tapText('Postgres');
      await audit('tunnel editor');
      await close();

      tabs.openPage(PageKind.identities);
      await audit('identities');
      await tapText('deploy');
      await audit('identity editor');
      await close();
      await tapText(l.useOn);
      await audit('use an identity');
      await close();

      tabs.openPage(PageKind.snippets);
      await audit('snippets');
      await tapOn(find.byKey(const ValueKey('snippet.run.Logs')));
      await tester.pump(const Duration(milliseconds: 400));
      await tapText(l.runOnHostsMenu);
      await audit('a snippet on several hosts');
      await tapOn(find.byKey(const ValueKey('runOnHosts.all')));
      await tester.pump(const Duration(milliseconds: 300));
      await tapOn(find.byKey(const ValueKey('runOnHosts.review')));
      await audit('a snippet on several hosts: what each gets');
      await close();
      await tapText('Logs');
      await audit('snippet editor');
      await close();

      // Importing from another program: where from, Termius's warning, and
      // what would come (the made-up Termius data).
      await tapOn(find.byTooltip(l.moreActions));
      await tester.pump(const Duration(milliseconds: 400));
      await tapText(l.importEllipsis);
      await audit('import: where from');
      await close();
      final sidebar = tester.element(find.byType(Sidebar));
      unawaited(confirmTermius(sidebar));
      await audit("import: Termius's warning");
      await close();
      final termius = await app.readProgramWithKey(
        path: '$_repo/core/crates/vaelik-import/tests/fixtures/termius/Termius',
        termiusKey: List.filled(32, 0x42),
        termiusConfirmed: true,
      );
      final preview = await app.previewProgram(data: termius.data!);
      unawaited(showProgramPreview(sidebar, preview));
      await audit('import: what comes');
      await close();

      // The same list with an address in each row, and to tick several.
      final library = container.read(libraryProvider);
      unawaited(
        pickHost(sidebar, library, hosts: library.hosts, title: l.addSavedHost),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(pickerQuery, findsWidgets);
      await audit('a host to choose');
      await close();
      unawaited(
        pickSeveral<String>(
          sidebar,
          title: l.hostsPickTags,
          hint: l.hostsFindTag,
          nothing: l.hostsNoTagMatches,
          items: const [
            PickerItem(value: 'nginx', title: 'nginx', trailing: '12'),
            PickerItem(value: 'postgres', title: 'postgres', trailing: '3'),
          ],
          chosen: const {'nginx'},
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('picker.done')), findsOneWidget);
      await audit('tags to choose');
      await close();

      tabs.openPage(PageKind.knownHosts);
      // Its rows come from the core off the UI thread.
      for (var i = 0; find.byTooltip(l.forgetAction).evaluate().isEmpty; i++) {
        if (i == 100) fail('the known hosts never showed');
        await tester.pump(const Duration(milliseconds: 50));
      }
      await audit('known hosts');
      await tapOn(find.byTooltip(l.forgetAction).first);
      await tester.pump(const Duration(milliseconds: 400));
      await audit('forget a key');
      await close();

      tabs.openPage(PageKind.keys);
      await audit('keys');
      await tapOn(find.byKey(const ValueKey('keys.new')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('new key');
      await tapOn(find.byKey(const ValueKey('newKey.onKey')));
      await tester.pump(const Duration(milliseconds: 300));
      await audit('new key on a security key');
      await close();
      await tapOn(find.byKey(const ValueKey('keys.import')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('import a key');
      await close();

      tabs.openPage(PageKind.workspaces);
      await audit('workspaces');

      tabs.openPage(PageKind.hosts);
      await audit('hosts page, with a favorite and a recent one');
      await tapOn(find.byKey(const ValueKey('hosts.view.cards')));
      await audit('hosts page, cards');
      await tapOn(find.byKey(const ValueKey('hosts.view.list')));
      await tester.pump(const Duration(milliseconds: 300));

      tabs.openLocal();
      final term = container.read(tabsProvider).currentSession!;
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (term.phase != Phase.running && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await audit('terminal');
      // A screen reader hears what the shell said, line by line.
      term.session.text(text: 'echo a11y-\$((6*7))\n');
      for (
        var i = 0;
        find.semantics.byLabel(RegExp(r'^a11y-42$')).evaluate().isEmpty;
        i++
      ) {
        if (i == 200) fail('the terminal did not read its line');
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Its log: the chip and its menu, paused; the page and the viewer.
      for (var i = 0; term.logId == null; i++) {
        if (i == 100) fail('the terminal was not recorded');
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tapOn(find.byKey(const ValueKey('log.chip')));
      await audit('log menu');
      await tapOn(find.byKey(const ValueKey('log.pause')));
      await audit('log paused');
      await tapOn(find.byKey(const ValueKey('log.chip')));
      await audit('log menu, paused');
      await tapOn(find.byKey(const ValueKey('log.resume')));
      await tester.pump(const Duration(milliseconds: 400));
      tabs.openPage(PageKind.logs);
      for (
        var i = 0;
        find.byKey(ValueKey('logs.row.${term.logId}')).evaluate().isEmpty;
        i++
      ) {
        if (i == 100) fail('the log never showed on its page');
        await tester.pump(const Duration(milliseconds: 50));
      }
      await audit('logs page');
      // Narrow, without the preview, its row opens it.
      final open = find.byKey(const ValueKey('logs.open'));
      await tapOn(
        open.evaluate().isNotEmpty
            ? open
            : find.byKey(ValueKey('logs.row.${term.logId}')),
      );
      for (var i = 0; container.read(logViewerProvider) == null; i++) {
        if (i == 100) fail('the viewer never opened');
        await tester.pump(const Duration(milliseconds: 50));
      }
      await audit('log viewer');
      tabs.select(
        container
            .read(tabsProvider)
            .tabs
            .indexWhere((t) => t is SessionTab && t.controller == term),
      );
      // The sidebar as a rail, and shown over the window.
      final sidebarState = container.read(sidebarProvider.notifier);
      sidebarState.chose(SidebarMode.rail);
      await audit('rail');
      await tapOn(find.byKey(const ValueKey('rail.open')));
      await audit('rail: the open tabs');
      await close();
      sidebarState.setPeek(true);
      await audit('sidebar over the window');
      sidebarState.setPeek(false);
      sidebarState.chose(SidebarMode.open);
      for (final k in [
        isApple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ]) {
        await tester.sendKeyDownEvent(k);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(
        isApple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft,
      );
      await audit('snippet palette');
      await close();
      for (final k in [
        isApple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ]) {
        await tester.sendKeyDownEvent(k);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(
        isApple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft,
      );
      await audit('command palette');
      await close();
      // Panes: what a new one opens, and a pane's menu.
      tabs.split(Axis.horizontal);
      await audit('new pane');
      await tapOn(find.byKey(ValueKey('pane.choice.${l.localTerminal}')));
      await tester.pump(const Duration(milliseconds: 400));
      await tapOn(find.byTooltip(l.paneOptions).first);
      await audit('pane menu');
      await close();
      tabs.openPage(PageKind.workspaces);
      await tester.pump(const Duration(milliseconds: 400));
      await tapOn(find.byKey(const ValueKey('workspaces.save')));
      await tester.pump(const Duration(milliseconds: 400));
      await audit('save a workspace');
      await close();

      // Protected: what the setup says of a password, the kit and its
      // groups, wrong ones too; then the lock screen, after a wrong
      // password. With no session being recorded, which the core asks for.
      while (container.read(tabsProvider).tabs.isNotEmpty) {
        tabs.closeCurrent();
        await tester.pump(const Duration(milliseconds: 300));
      }
      tabs.openPage(PageKind.settings);
      container
          .read(settingsSectionProvider.notifier)
          .show(SettingsSection.security);
      await tester.pump(const Duration(milliseconds: 400));
      Finder named(String key) => find.byKey(ValueKey(key));
      Future<void> until(Finder f) async {
        for (var i = 0; f.evaluate().isEmpty; i++) {
          if (i == 600) fail('never shown: $f');
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      const password = 'Marzipan-Conductor-Fjord-87!';
      await tapOn(named('settings.vaultSetup'));
      await until(named('vault.newPassword'));
      await tester.enterText(named('vault.newPassword'), 'corta');
      await tester.pump(const Duration(milliseconds: 400));
      await audit('protect the vault: a short password');
      await tester.enterText(named('vault.newPassword'), password);
      await tester.enterText(named('vault.confirmPassword'), password);
      // The strength, asked a moment later, moves the fields; a small
      // window scrolls to the one in use, and nothing is pressed meanwhile.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      await audit('protect the vault: a good one');
      await tapOn(named('vault.setup.next'));
      await until(named('vault.kitSaved'));
      await audit('protect the vault: the kit');
      final kit = tester.widget<Text>(named('vault.kitText')).data!.split('-');
      await tapOn(named('vault.kitSaved'));
      await tapOn(named('vault.setup.next'));
      await until(named('vault.group3'));
      await tester.enterText(named('vault.group3'), '0000');
      await tester.enterText(named('vault.group12'), '0000');
      await tester.pump();
      await tapOn(named('vault.setup.next'));
      await until(find.text(l.vaultKitGroupsWrong));
      await audit('protect the vault: other groups');
      await tester.enterText(named('vault.group3'), kit[3]);
      await tester.enterText(named('vault.group12'), kit[12]);
      await tester.pump();
      await tapOn(named('vault.setup.next'));
      await until(named('settings.vaultKit'));
      await audit('settings: security, protected');
      await app.lockVault();
      await until(named('vault.password'));
      await tester.enterText(named('vault.password'), 'not this one');
      await tapOn(named('vault.unlock'));
      await until(find.textContaining(l.vaultWrongPassword));
      await audit('locked, after a wrong password');
      await _shot(tester, '39-locked');

      final report = problems.join('\n');
      // Also in a file, to read the whole list when it fails.
      File(
        '${Directory.systemTemp.path}/vaelik-a11y-${_looks.indexOf(look)}.txt',
      ).writeAsStringSync(report);
      semantics.dispose();
      expect(problems, isEmpty, reason: report);
    } finally {
      FlutterError.onError = reported;
      WidgetController.hitTestWarningShouldBeFatal = false;
    }
  }
}
