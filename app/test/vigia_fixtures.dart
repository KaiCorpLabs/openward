// An independent desktop running on in-memory controllers. No socket,
// credential store, real settings, or installed version is involved.
import 'package:vaelik/l10n/l10n.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/app.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/src/rust/api/snippets.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/api/workspaces.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/vigia.dart';
import 'package:vaelik/ui/vigia_art.dart';

import 'a11y.dart';
import 'lock_fakes.dart';
import 'phone.dart';

Finder vigiaKey(String id) => find.byKey(ValueKey(id));

Future<void> loadVigiaFonts() async {
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  for (final (family, file) in [
    ('Instrument Sans', 'instrument/InstrumentSans-Variable.ttf'),
    ('JetBrains Mono', 'jetbrains-mono/JetBrainsMono-Regular.ttf'),
    ('IBM Plex Sans', 'ibm-plex/IBMPlexSans-Regular.ttf'),
  ]) {
    final data = await File('assets/fonts/$file').readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(data)))).load();
  }
}

List<HostView> vigiaHosts() => [
  for (final (id, name, user, env, short, color, favorite) in [
    ('atlas', 'Atlas', 'deploy', 'Producción', 'prod', 'red', 0),
    ('norte', 'Norte', 'ana', 'Preproducción', 'pre', 'orange', 1),
    ('lumen', 'Lumen', 'dev', 'Desarrollo', 'dev', 'violet', 2),
    ('brisa', 'Brisa', 'ops', 'Pruebas', 'pruebas', 'blue', null),
    ('archivo', 'Archivo', 'demo', 'Personal', 'casa', 'violet', null),
  ])
    HostView(
      id: id,
      label: name,
      address: id == 'archivo' ? '192.0.2.15' : '$id.example.com',
      tags: const [],
      user: user,
      port: id == 'norte' ? 2222 : 22,
      protocol: ProtocolKind.ssh,
      favorite: favorite,
      environment: EnvironmentView(name: env, short: short, color: color),
      terminalScheme: '',
      startupSnippet: '',
    ),
];

class VigiaApi extends LockApi {
  @override
  String crateApiSnippetsRenderSnippet({
    required String script,
    required List<SnippetValue> values,
  }) => script;
}

class VigiaCore extends LockCore {
  @override
  LogsUsage logsUsage() {
    final entries = logs();
    final recorded = entries.where((e) => e.recorded);
    return LogsUsage(
      entries: entries.length,
      recorded: recorded.length,
      saved: entries.where((e) => e.saved).length,
      bytes: recorded.fold(BigInt.zero, (n, e) => n + e.bytes),
    );
  }

  @override
  Future<String> createWorkspace({required WorkspaceSpec spec}) async {
    final id = 'space-${workspaceList.length}';
    workspaceList = [
      ...workspaceList,
      WorkspaceView(
        id: id,
        rev: BigInt.one,
        sessions: spec.tabs.length,
        spec: spec,
      ),
    ];
    tellChange();
    return id;
  }

  @override
  HostDetail host({required String id}) {
    final base = super.host(id: id);
    final view = hostList.firstWhere((h) => h.id == id);
    final env = view.environment;
    final settings = SettingsSpec(
      user: view.user,
      port: view.port,
      environment: env == null ? null : EnvironmentKind.mark,
      environmentName: env?.name ?? '',
      environmentShort: env?.short ?? '',
      environmentColor: env?.color ?? '',
    );
    return HostDetail(
      id: id,
      rev: base.rev,
      spec: HostSpec(
        label: view.label,
        address: view.address,
        groupId: view.groupId,
        favorite: view.favorite != null,
        settings: settings,
      ),
      effective: settings,
      origins: base.origins,
    );
  }

  VigiaCore() {
    hostList = vigiaHosts();
    groupList = [];
    workspaceList = [
      for (final (name, a, b) in [
        ('Desarrollo web', 'brisa', 'lumen'),
        ('Guardia de producción', 'atlas', 'norte'),
      ])
        WorkspaceView(
          id: a,
          rev: BigInt.one,
          sessions: 2,
          spec: WorkspaceSpec(
            name: name,
            active: 0,
            tabs: [
              for (final id in [a, b])
                WorkspaceTabSpec(
                  panes: [
                    WorkspacePane(
                      target: WorkspaceTarget(hostId: id),
                      active: true,
                    ),
                  ],
                ),
            ],
          ),
        ),
    ];
    snippetList = [
      for (final (name, cmd) in [
        ('Estado del sistema', 'uptime'),
        ('Espacio en disco', 'df -h'),
        ('Ver archivos', 'ls -la'),
      ])
        SnippetView(
          id: name,
          rev: BigInt.one,
          spec: SnippetSpec(
            label: name,
            script: cmd,
            typeOnly: name != 'Ver archivos',
          ),
          variables: const SnippetVariables(asked: [], builtins: []),
        ),
    ];
  }
}

const vigiaCanvas = ValueKey('test.vigia.canvas');

Future<ProviderContainer> vigiaDesktop(
  WidgetTester tester, {
  VigiaCore? data,
  Size size = const Size(1280, 800),
  bool connected = false,
  bool welcomed = true,
  WidgetBuilder? accountPreview,
  double scale = 1,
  ThemeChoice theme = ThemeChoice.dark,
  String dark = 'grafito',
  Language language = Language.es,
}) async {
  final core = data ?? VigiaCore();
  final ref = phoneContainer(core);
  ref
      .read(settingsProvider.notifier)
      .update(
        (s) => s.copyWith(
          theme: theme,
          darkTheme: dark,
          language: language,
          textScale: scale,
          welcomed: welcomed,
        ),
      );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  if (connected) {
    final tabs = ref.read(tabsProvider.notifier);
    tabs.openHost(core.hostList.firstWhere((h) => h.id == 'brisa'));
    ref.read(tabsProvider).currentSession!
      ..phase = Phase.connected
      ..connected = const ConnectedView(
        user: 'ops',
        protocol: ProtocolKind.ssh,
        mosh: false,
        host: 'brisa.example.com',
        port: 22,
        kex: 'test',
        postQuantum: false,
        cipher: 'aes256-gcm@openssh.com',
        hostKeyAlgorithm: 'ssh-ed25519',
        fingerprint: 'SHA256:synthetic',
        trust: TrustKind.known,
        ca: '',
        hops: 1,
        connectMs: 40,
      );
    tabs.showStart();
    ref.read(recentProvider.notifier).add('host:atlas', 'Atlas');
  }
  await tester.pumpWidget(
    RepaintBoundary(
      key: vigiaCanvas,
      child: UncontrolledProviderScope(
        container: ref,
        child: Vigia(accountPreview: accountPreview, child: const VaelikApp()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ref;
}

Future<void> captureVigia(WidgetTester tester, String name) async {
  final semantics = tester.ensureSemantics();
  try {
    final findings = await a11yProblems(tester, look: 'Vigía', screen: name);
    expect(findings, isEmpty, reason: name);
  } finally {
    semantics.dispose();
  }
  const path = String.fromEnvironment('VAELIK_GALLERY');
  if (path.isEmpty) return;
  final context = tester.element(find.byType(Navigator).first);
  await tester.runAsync(() async {
    for (final asset in [VigiaArt.atlas, VigiaArt.fjord, VigiaArt.aurora]) {
      if (context.mounted) await precacheImage(AssetImage(asset), context);
    }
  });
  await tester.pumpAndSettle();
  final scene = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(vigiaCanvas),
  );
  await tester.runAsync(() async {
    final image = await scene.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final folder = await Directory(path).create(recursive: true);
    await File('${folder.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> finishVigia(WidgetTester tester, ProviderContainer ref) async {
  await tester.pumpWidget(const SizedBox.shrink());
  while (ref.read(tabsProvider).tabs.isNotEmpty) {
    ref.read(tabsProvider.notifier).close(0);
  }
  await tester.pump(const Duration(seconds: 2));
}

/// Desktop pins are also draggable. Use the mouse wheel in the page margin
/// to reach a lazy section without starting a reorder gesture.
Future<void> scrollVigiaStart(WidgetTester tester, Finder target) async {
  final view = vigiaKey('start.scroll');
  final bounds = tester.getRect(view);
  for (var i = 0; i < 18 && !tester.any(target.hitTestable()); i++) {
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: Offset(bounds.left + 8, bounds.center.dy),
        scrollDelta: Offset(0, bounds.height * .60),
      ),
    );
    await tester.pumpAndSettle();
  }
  expect(
    target.hitTestable(),
    findsOneWidget,
    reason: 'The target should be reachable by mouse wheel',
  );
}
