import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/connection.dart';
import 'package:vaelik/core/local_documents.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/history/history.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/hosts/editors.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/security/quarantine.dart';
import 'package:vaelik/src/rust/api/quarantine.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/api/session.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/notices.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

const _refused = VaultError(
  kind: VaultErrorKind.storage,
  message: 'history.json is set aside',
);

/// A core with things that did not open; `mended` ones do at the next try.
class Core extends FakeVaelik {
  Core() {
    damaged = [
      const QuarantineView(
        key: 'row:1',
        kind: QuarantineKind.record,
        damage: DamageKind.unauthenticated,
        name: '0198-row',
      ),
      const QuarantineView(
        key: 'document:history',
        kind: QuarantineKind.history,
        damage: DamageKind.malformed,
        name: 'history.json',
      ),
      const QuarantineView(
        key: 'recording:7',
        kind: QuarantineKind.recording,
        damage: DamageKind.missingKey,
        name: '7',
      ),
    ];
    security = _view(VaultPhase.unlocked);
  }

  /// What asking for a host says, when it does not open.
  Map<String, VaultError> hostErrors = {};

  @override
  HostDetail host({required String id}) {
    if (hostErrors[id] case final e?) throw e;
    const settings = SettingsSpec(persistentSession: true);
    return HostDetail(
      id: id,
      rev: BigInt.one,
      spec: const HostSpec(
        label: 'web-1',
        address: 'web-1',
        settings: settings,
      ),
      effective: settings,
      origins: const [],
    );
  }

  final documents = <LocalDocument, String>{};
  final mended = <String>{};
  final discarded = <String>[];
  Object? failure;

  static SecurityView _view(VaultPhase phase) => SecurityView(
    phase: phase,
    onboardingRequired: false,
    autoLockSeconds: BigInt.from(900),
    nativeEnabled: false,
    recoveryAvailable: true,
  );

  void phase(VaultPhase phase) {
    security = _view(phase);
    securityEvents.add(security);
  }

  @override
  Future<List<QuarantineView>> retryQuarantine() async {
    // ignore: only_throw_errors
    if (failure case final e?) throw e;
    damaged = [
      for (final i in damaged)
        if (!mended.contains(i.key)) i,
    ];
    if (mended.any((key) => key.startsWith('row:'))) tellChange();
    return damaged;
  }

  @override
  Future<List<QuarantineView>> discardQuarantine({
    required List<String> keys,
  }) async {
    // ignore: only_throw_errors
    if (failure case final e?) throw e;
    discarded.addAll(keys);
    if (keys.contains('document:history')) {
      documents.remove(LocalDocument.history);
    }
    damaged = [
      for (final i in damaged)
        if (!keys.contains(i.key)) i,
    ];
    if (keys.any((key) => key.startsWith('row:'))) tellChange();
    return damaged;
  }

  bool get _historyAside => damaged.any((i) => i.key == 'document:history');

  @override
  String? readLocalDocument({required LocalDocument kind}) {
    if (kind == LocalDocument.history && _historyAside) throw _refused;
    return documents[kind];
  }

  @override
  void writeLocalDocument({required LocalDocument kind, required String json}) {
    if (kind == LocalDocument.history && _historyAside) throw _refused;
    documents[kind] = json;
  }
}

const _web = HostView(
  id: 'web',
  label: 'web-1',
  address: 'web-1.example.com',
  tags: [],
  user: 'ops',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

class _Local extends Fake implements ConnectionController {
  @override
  String get label => 'Local';
  @override
  String? get hostId => null;
  @override
  QuickTarget? get target => null;
  @override
  ConnectedView? get connected => null;
}

void main() {
  late Directory dir;
  late Core core;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vk-quarantine');
    core = Core();
  });
  tearDown(() async {
    await core.securityEvents.close();
    dir.deleteSync(recursive: true);
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        vaelikProvider.overrideWithValue(core),
        settingsFileProvider.overrideWithValue(
          File('${dir.path}/settings.json'),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Widget app(Widget home) => ProviderScope(
    overrides: [
      vaelikProvider.overrideWithValue(core),
      settingsFileProvider.overrideWithValue(File('${dir.path}/settings.json')),
    ],
    child: MaterialApp(
      navigatorKey: appNavigator,
      theme: materialTheme(OwThemes.grafito),
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: home),
    ),
  );

  /// The notice as the app shows it: while there are any and it was not
  /// closed.
  Widget notice() => Consumer(
    builder: (context, ref, _) =>
        ref.watch(quarantineProvider).isNotEmpty &&
            !ref.watch(quarantineSeenProvider)
        ? const QuarantineNotice()
        : const SizedBox.shrink(),
  );

  testWidgets('says how many did not open, and which', (tester) async {
    await tester.pumpWidget(app(notice()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('3 elementos están dañados y se han apartado'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('quarantine.review')));
    await tester.pumpAndSettle();
    expect(find.text('3 elementos dañados'), findsOneWidget);
    expect(find.text('Registro del vault'), findsOneWidget);
    expect(find.text('Historial de comandos'), findsOneWidget);
    expect(find.text('Registro de una sesión'), findsOneWidget);
    expect(find.text('Falta su clave · 7'), findsOneWidget);
    // A record may be a host's key: said, as it changes what is asked.
    expect(
      find.textContaining('podría ser la clave de un host'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('quarantine.folder')),
      Device.runsPrograms ? findsOneWidget : findsNothing,
    );
    await tester.tap(find.text('Cerrar').last);
    await tester.pumpAndSettle();

    // Closed until the next unlock.
    await tester.tap(find.byKey(const ValueKey('quarantine.dismiss')));
    await tester.pumpAndSettle();
    expect(find.byType(QuarantineNotice), findsNothing);
    core.phase(VaultPhase.locked);
    await tester.pumpAndSettle();
    expect(find.byType(QuarantineNotice), findsNothing);
    core.phase(VaultPhase.unlocked);
    await tester.pumpAndSettle();
    expect(find.byType(QuarantineNotice), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('trying again says what is left, and why it failed', (
    tester,
  ) async {
    await tester.pumpWidget(app(const QuarantineDialog()));
    await tester.pumpAndSettle();
    final retry = find.byKey(const ValueKey('quarantine.retry'));
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('Siguen sin abrirse.'), findsOneWidget);
    core.failure = _refused;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(
      find.text('No se ha podido terminar: el disco no lo ha aceptado.'),
      findsOneWidget,
    );
    core
      ..failure = null
      ..mended.addAll(['row:1', 'document:history', 'recording:7']);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('No hay elementos dañados'), findsOneWidget);
    expect(retry, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('discarding asks first, and warns about the hosts\' keys', (
    tester,
  ) async {
    await tester.pumpWidget(app(const QuarantineDialog()));
    await tester.pumpAndSettle();
    // Only a recording: nothing about hosts.
    final one = find.descendant(
      of: find.byKey(const ValueKey('quarantine.recording:7')),
      matching: find.text('Descartar…'),
    );
    await tester.ensureVisible(one);
    await tester.pumpAndSettle();
    await tester.tap(one);
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar este elemento?'), findsOneWidget);
    expect(find.textContaining('tratará ese host como nuevo'), findsNothing);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(core.discarded, isEmpty);

    await tester.tap(find.byKey(const ValueKey('quarantine.discardAll')));
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar 3 elementos?'), findsOneWidget);
    expect(find.textContaining('tratará ese host como nuevo'), findsOneWidget);
    await tester.tap(find.text('Descartar'));
    await tester.pumpAndSettle();
    expect(core.discarded, ['row:1', 'document:history', 'recording:7']);
    expect(find.text('No hay elementos dañados'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  /// A history that opens again is not written over with what this run had.
  test('a document that opens again keeps what it had', () async {
    core.documents
      ..[LocalDocument.history] =
          '{"commands":[{"command":"uptime","where":"local","label":"Local","at":1},'
          '{"command":"ls","where":"local","label":"Local","at":1}]}'
      ..[LocalDocument.recent] =
          '{"connections":[{"where":"host:1","label":"web-1","at":1}],'
          '"actions":{"new":3}}';
    final c = container();
    c.listen(quarantineProvider, (_, _) {});
    c.listen(historyProvider, (_, _) {});
    c.listen(recentProvider, (_, _) {});
    await pumpEventQueue();
    // In memory while it is set aside; nothing is thrown or written.
    expect(c.read(historyProvider), isEmpty);
    c.read(historyProvider.notifier)
      ..add('ls', _Local())
      ..flush();
    expect(core.documents[LocalDocument.history], contains('uptime'));

    core.mended.add('document:history');
    await c.read(quarantineProvider.notifier).retry();
    expect(c.read(quarantineProvider), hasLength(2));
    expect(c.read(historyProvider).map((e) => e.command), ['ls', 'uptime']);
    expect(core.documents[LocalDocument.history], contains('uptime'));
    // One that was sound stays as it was.
    expect(c.read(recentProvider).connections.single.label, 'web-1');
    expect(c.read(recentProvider).actions, {'new': 3});
  });

  test('a history discarded starts again with what this run has', () async {
    core.documents[LocalDocument.history] = 'not a document';
    final c = container();
    c.listen(quarantineProvider, (_, _) {});
    c.listen(historyProvider, (_, _) {});
    await pumpEventQueue();
    c.read(historyProvider.notifier)
      ..add('ls', _Local())
      ..flush();
    expect(core.documents[LocalDocument.history], 'not a document');
    await c.read(quarantineProvider.notifier).discard([core.damaged[1]]);
    expect(core.documents[LocalDocument.history], contains('"ls"'));
  });

  /// A host set aside is not a host deleted: its session waits for it.
  test('a saved session of a damaged host is not forgotten', () async {
    core
      ..damaged = [core.damaged.first]
      ..hostErrors = {
        'gone': const VaultError(
          kind: VaultErrorKind.notFound,
          message: 'item gone not found',
        ),
        'web': const VaultError(
          kind: VaultErrorKind.damaged,
          message: 'item web is set aside',
        ),
      }
      ..documents[LocalDocument.sshSessions] =
          '{"vaelik-1":"gone","vaelik-2":"web"}';
    final c = container();
    c.listen(tabsProvider, (_, _) {});
    c.read(tabsProvider.notifier).restoreSshSessions();
    expect(c.read(tabsProvider).sessions, isEmpty);
    expect(core.documents[LocalDocument.sshSessions], '{"vaelik-2":"web"}');

    // It opens at another try: so does its session.
    core
      ..hostErrors = {}
      ..mended.add('row:1')
      ..hostList = const [_web];
    await c.read(quarantineProvider.notifier).retry();
    expect(c.read(tabsProvider).sessions.map((s) => s.hostId), ['web']);
    expect(core.calls, ['resume web vaelik-2']);
  });

  testWidgets('a host that depends on a damaged record is not edited', (
    tester,
  ) async {
    core.hostErrors = {
      'web': const VaultError(
        kind: VaultErrorKind.damaged,
        message: 'item team is set aside',
      ),
    };
    bool? saved;
    await tester.pumpWidget(
      app(
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async =>
                saved = await showHostEditor(context, ref, id: 'web'),
            child: const Text('Editar'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(saved, isFalse);
    expect(
      find.textContaining('depende de un registro dañado del vault'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
