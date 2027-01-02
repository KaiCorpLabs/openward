// The tunnel editor over a core that is not there: which address each edit
// saves, what the list says about who a tunnel lets in, and what it says of
// a port that could not be used (UI-161).

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/src/rust/api/tunnels.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tunnels/tunnel_editor.dart';
import 'package:vaelik/ui/themes.dart';

import 'fakes.dart';

class _Core extends FakeVaelik {
  _Core(this.saved);

  TunnelView saved;

  @override
  List<TunnelView> tunnels() => [if (!gone) saved];

  bool gone = false;

  @override
  Future<void> delete({required String id}) async {
    calls.add('delete $id');
    gone = true;
    tellChange();
  }

  @override
  Future<void> undoDelete({required String id}) async {
    calls.add('undo delete $id');
    gone = false;
    tellChange();
  }

  @override
  Stream<bool> watchTunnels() => const Stream.empty();

  @override
  int? freePortNear({String? listenAddress, required int port}) => port + 1;

  /// What was asked of each port, and the answers that are still to come.
  final looked = <(String?, int)>[];
  final answers = <int, Completer<TunnelErrorView?>>{};

  /// What keeps a port from being used, but for those in [answers].
  Map<int, TunnelErrorKind> problems = {};

  @override
  Future<TunnelErrorView?> listenProblem({
    String? listenAddress,
    required int port,
  }) async {
    looked.add((listenAddress, port));
    if (answers[port] case final answer?) return answer.future;
    return switch (problems[port]) {
      final kind? => problem(kind, port),
      null => null,
    };
  }

  /// What the last save wrote, and what it said it had read.
  TunnelSpec? written;
  TunnelSpec? read;

  @override
  Future<BigInt> updateTunnel({
    required String id,
    required BigInt rev,
    required TunnelSpec spec,
    TunnelSpec? base,
  }) async {
    written = spec;
    read = base;
    tellChange();
    return rev + BigInt.one;
  }
}

TunnelErrorView problem(TunnelErrorKind kind, int port) =>
    TunnelErrorView(kind: kind, port: port, remote: false, message: 'm');

TunnelView _tunnel(
  String? listenAddress,
  TunnelScope scope, {
  TunnelKind kind = TunnelKind.local,
  TunnelStateKind state = TunnelStateKind.closed,
}) => TunnelView(
  id: 't',
  rev: BigInt.one,
  spec: TunnelSpec(
    label: 'Postgres',
    hostId: 'h',
    kind: kind,
    listenPort: 5433,
    listenAddress: listenAddress,
    destHost: 'db',
    destPort: 5432,
    autostart: false,
  ),
  scope: scope,
  hostLabel: 'bastion',
  imported: true,
  state: state,
  port: state == TunnelStateKind.open ? 5433 : 0,
  connections: 0,
  outOfFiles: false,
  onConnect: false,
);

const _host = HostView(
  id: 'h',
  label: 'bastion',
  address: 'bastion.example.com',
  tags: [],
  user: 'deploy',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

Widget _app(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: materialTheme(OwThemes.grafito),
        locale: const Locale('es'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // The test font is about twice as wide as a real one.
        builder: (context, body) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(0.5)),
          child: body!,
        ),
        home: Scaffold(body: child),
      ),
    );

/// Opens the editor of a tunnel that listens at `address`, which the core
/// reads as `scope`.
Future<_Core> _edit(
  WidgetTester tester,
  String? address,
  TunnelScope scope, {
  TunnelView? tunnel,
  bool create = false,
  void Function(_Core)? before,
}) async {
  tester.view.physicalSize = const Size(1000, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final core = _Core(tunnel ?? _tunnel(address, scope))..hostList = [_host];
  before?.call(core);
  await tester.pumpWidget(
    _app(
      fakeContainer(core),
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showTunnelEditor(
            context,
            ref,
            tunnel: create ? null : core.saved,
          ),
          child: const Text('edit'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('edit'));
  await tester.pumpAndSettle();
  return core;
}

Future<void> _rename(WidgetTester tester) => tester.enterText(
  find.byKey(const ValueKey('tunnel.label')),
  'Postgres de pruebas',
);

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
  await tester.pumpAndSettle();
}

Set<TunnelScope> _selected(WidgetTester tester) => tester
    .widget<SegmentedButton<TunnelScope>>(
      find.byKey(const ValueKey('tunnel.scope')),
    )
    .selected;

Future<void> _pick(WidgetTester tester, String scope) async {
  await tester.tap(find.text(scope));
  await tester.pumpAndSettle();
}

void main() {
  final es = lookupAppLocalizations(const Locale('es'));

  testWidgets('a new tunnel is saved to open it; one there was, only saved', (
    tester,
  ) async {
    await _edit(tester, null, TunnelScope.loopback, create: true);
    expect(find.widgetWithText(FilledButton, es.saveAndOpen), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, es.save), findsOneWidget);
    expect(find.text(es.delete), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await _edit(tester, null, TunnelScope.loopback);
    expect(find.widgetWithText(FilledButton, es.save), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, es.saveAndOpen), findsOneWidget);
    expect(find.text(es.delete), findsOneWidget);
  });

  testWidgets('one deleted comes back the same', (tester) async {
    final core = await _edit(tester, null, TunnelScope.loopback);
    await tester.tap(find.text(es.delete));
    await tester.pumpAndSettle();
    expect(core.calls, ['delete t']);
    expect(find.text(es.tunnelDeleted('Postgres')), findsOneWidget);
    await tester.tap(find.text(es.undo));
    await tester.pumpAndSettle();
    expect(core.calls, ['delete t', 'undo delete t']);
    expect(find.text(es.tunnelDeleted('Postgres')), findsNothing);
  });

  testWidgets('its host is chosen among those that go by SSH', (tester) async {
    HostView host(String id, String label, ProtocolKind protocol) => HostView(
      id: id,
      label: label,
      address: '$label.example.com',
      tags: const [],
      user: '',
      port: protocol == ProtocolKind.telnet ? 23 : 22,
      protocol: protocol,
      terminalScheme: '',
      startupSnippet: '',
    );
    final core = await _edit(
      tester,
      null,
      TunnelScope.loopback,
      before: (core) => core.hostList = [
        // The one it has is there whatever it goes by.
        host('h', 'bastion', ProtocolKind.telnet),
        host('sw', 'switch', ProtocolKind.telnet),
        host('w', 'web', ProtocolKind.ssh),
      ],
    );
    final field = find.byKey(const ValueKey('tunnel.host'));
    Finder shown(String name) =>
        find.descendant(of: field, matching: find.text(name));
    Finder row(String name) => find.byKey(ValueKey('picker.row.$name'));
    expect(shown('bastion'), findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(row('bastion'), findsOneWidget);
    expect(row('switch'), findsNothing);
    // Cancelled, it has the same one.
    await tester.tap(find.byKey(const ValueKey('picker.cancel')));
    await tester.pumpAndSettle();
    expect(shown('bastion'), findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(row('web'));
    await tester.pumpAndSettle();
    expect(shown('web'), findsOneWidget);
    expect(find.text(es.openOnConnect('web')), findsOneWidget);
    await _save(tester);
    expect(core.written!.hostId, 'w');
  });

  testWidgets('saved over a change of meanwhile, it says what it read', (
    tester,
  ) async {
    final core = await _edit(tester, null, TunnelScope.loopback);
    final opened = core.saved.spec;
    core
      ..saved = _tunnel('0.0.0.0', TunnelScope.network)
      ..tellChange();
    await tester.pumpAndSettle();
    await _rename(tester);
    await _save(tester);
    expect(core.written!.label, 'Postgres de pruebas');
    expect(core.read, same(opened));
  });

  /// SG-101: whatever address it came with, a new name saves the same one.
  for (final (address, scope) in [
    (null, TunnelScope.loopback),
    ('', TunnelScope.loopback),
    ('127.0.0.1', TunnelScope.loopback),
    ('localhost', TunnelScope.loopback),
    ('::1', TunnelScope.loopback),
    ('*', TunnelScope.network),
    ('0.0.0.0', TunnelScope.network),
    ('192.168.1.20', TunnelScope.address),
  ]) {
    testWidgets('a new name keeps listening at «$address»', (tester) async {
      final core = await _edit(tester, address, scope);
      expect(_selected(tester), {scope});
      // What it lets in is said for those that let someone in, only.
      expect(
        find.text(es.lanLocalNote),
        scope == TunnelScope.loopback ? findsNothing : findsOneWidget,
      );
      await _rename(tester);
      await _save(tester);
      expect(core.written!.label, 'Postgres de pruebas');
      expect(core.written!.listenAddress, address);
    });
  }

  testWidgets('opened to the network, it is because it was asked', (
    tester,
  ) async {
    final core = await _edit(tester, '127.0.0.1', TunnelScope.loopback);
    await _pick(tester, es.theLocalNetwork);
    expect(find.text(es.lanLocalNote), findsOneWidget);
    await _save(tester);
    expect(core.written!.listenAddress, '0.0.0.0');
  });

  testWidgets('back to this computer, one open to the network closes', (
    tester,
  ) async {
    final core = await _edit(tester, '0.0.0.0', TunnelScope.network);
    await _pick(tester, es.onlyThisComputer);
    await _save(tester);
    expect(core.written!.listenAddress, isNull);
  });

  testWidgets('trying another scope and coming back keeps the address', (
    tester,
  ) async {
    final core = await _edit(tester, '192.168.1.20', TunnelScope.address);
    // There, `localhost` would not answer.
    expect(find.text('192.168.1.20:5433'), findsOneWidget);
    await _pick(tester, es.theLocalNetwork);
    expect(find.text('localhost:5433'), findsOneWidget);
    await _pick(tester, '192.168.1.20');
    await _save(tester);
    expect(core.written!.listenAddress, '192.168.1.20');
  });

  group('UI-161: the port it would listen on', () {
    Future<void> type(WidgetTester tester, String port) =>
        tester.enterText(find.byKey(const ValueKey('tunnel.listen')), port);
    Future<void> wait(WidgetTester tester, int ms) async {
      await tester.pump(Duration(milliseconds: ms));
      await tester.pump();
    }

    testWidgets('says that it is taken, or that it may not be used', (
      tester,
    ) async {
      final core = await _edit(
        tester,
        null,
        TunnelScope.loopback,
        before: (core) => core.problems = {
          5433: TunnelErrorKind.portInUse,
          443: TunnelErrorKind.portNotAllowed,
          50100: TunnelErrorKind.portNotAllowed,
        },
      );
      expect(core.looked, [(null, 5433)]);
      expect(find.text(es.portBusyNow(5433)), findsOneWidget);
      await type(tester, '443');
      await wait(tester, 300);
      final admin = Platform.isWindows
          ? es.portNotAllowedNow(443)
          : es.portNeedsAdminNow(443);
      expect(find.text(admin), findsOneWidget);
      expect(find.text(es.portBusyNow(5433)), findsNothing);
      await type(tester, '50100');
      await wait(tester, 300);
      expect(find.text(es.portNotAllowedNow(50100)), findsOneWidget);
      await type(tester, '8080');
      await wait(tester, 300);
      expect(core.looked.last, (null, 8080));
      expect(find.text(es.portNotAllowedNow(50100)), findsNothing);
      // Only told: it is saved all the same.
      await type(tester, '443');
      await wait(tester, 300);
      await _save(tester);
      expect(core.written!.listenPort, 443);
    });

    testWidgets('is looked at once it is typed, and not for anything else', (
      tester,
    ) async {
      final core = await _edit(tester, null, TunnelScope.loopback);
      core.looked.clear();
      for (final port in ['8', '80', '808', '8080']) {
        await type(tester, port);
        await wait(tester, 100);
      }
      expect(core.looked, isEmpty);
      await wait(tester, 200);
      expect(core.looked, [(null, 8080)]);
      await _rename(tester);
      await tester.enterText(
        find.byKey(const ValueKey('tunnel.dest')),
        'db.internal',
      );
      await wait(tester, 300);
      expect(core.looked, hasLength(1));
      // Of an empty one there is nothing to say.
      await type(tester, '');
      await wait(tester, 300);
      expect(core.looked, hasLength(1));
    });

    testWidgets('an answer that comes late is of another port', (tester) async {
      final core = await _edit(
        tester,
        null,
        TunnelScope.loopback,
        before: (core) => core.answers[8080] = Completer(),
      );
      await type(tester, '8080');
      await wait(tester, 300);
      await type(tester, '8081');
      await wait(tester, 300);
      core.answers[8080]!.complete(problem(TunnelErrorKind.portInUse, 8080));
      await wait(tester, 0);
      expect(core.looked.last, (null, 8081));
      expect(find.text(es.portBusyNow(8080)), findsNothing);
    });

    testWidgets('is looked at where the tunnel will listen', (tester) async {
      final core = await _edit(tester, null, TunnelScope.loopback);
      await _pick(tester, es.theLocalNetwork);
      expect(core.looked.last, ('0.0.0.0', 5433));
      // On the server, this computer's ports say nothing.
      final looked = core.looked.length;
      core.problems = {5433: TunnelErrorKind.portInUse};
      await tester.tap(find.text(es.kindRemote));
      await tester.pumpAndSettle();
      expect(core.looked, hasLength(looked));
      expect(find.text(es.portBusyNow(5433)), findsNothing);
      await tester.tap(find.text(es.kindDynamic));
      await tester.pumpAndSettle();
      expect(core.looked, hasLength(looked + 1));
      expect(find.text(es.portBusyNow(5433)), findsOneWidget);
    });

    testWidgets('its own, while it is open, is not somebody else\'s', (
      tester,
    ) async {
      final core = await _edit(
        tester,
        null,
        TunnelScope.loopback,
        tunnel: _tunnel(
          null,
          TunnelScope.loopback,
          state: TunnelStateKind.open,
        ),
        before: (core) => core.problems = {
          5433: TunnelErrorKind.portInUse,
          5434: TunnelErrorKind.portInUse,
        },
      );
      expect(core.looked, isEmpty);
      expect(find.text(es.portBusyNow(5433)), findsNothing);
      await type(tester, '5434');
      await wait(tester, 300);
      expect(core.looked, [(null, 5434)]);
      expect(find.text(es.portBusyNow(5434)), findsOneWidget);
    });

    testWidgets('the one it has on the server is not of this computer', (
      tester,
    ) async {
      final core = await _edit(
        tester,
        null,
        TunnelScope.loopback,
        tunnel: _tunnel(
          null,
          TunnelScope.loopback,
          kind: TunnelKind.remote,
          state: TunnelStateKind.open,
        ),
        before: (core) => core.problems = {5433: TunnelErrorKind.portInUse},
      );
      expect(core.looked, isEmpty);
      await tester.tap(find.text(es.kindLocal));
      await tester.pumpAndSettle();
      expect(core.looked, [(null, 5433)]);
      expect(find.text(es.portBusyNow(5433)), findsOneWidget);
    });

    testWidgets('closing the editor leaves nothing behind', (tester) async {
      final core = await _edit(
        tester,
        null,
        TunnelScope.loopback,
        before: (core) => core.answers[8080] = Completer(),
      );
      await type(tester, '8080');
      await wait(tester, 300);
      await tester.pumpWidget(const SizedBox());
      core.answers[8080]!.complete(problem(TunnelErrorKind.portInUse, 8080));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // And with the wait for the typing still going.
      final other = await _edit(tester, null, TunnelScope.loopback);
      await type(tester, '8081');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(other.looked, hasLength(1));
    });
  });
}
