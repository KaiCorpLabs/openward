// The start page in the windows it is really seen in, what its field offers
// and what a click does.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/home/recent.dart';
import 'package:vaelik/home/start_page.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/logs.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/tabs/tabs.dart';

import 'fakes.dart' show FakeVaelik;
import 'lock_fakes.dart' show LockApi, LockCore, logEntry, pumpApp;
import 'phone.dart';

/// Keeps the log of a connection to `web`, and says which were asked for.
class _LoggedCore extends PhoneCore {
  final asked = <String>[];

  @override
  List<LogEntry> logs() => [logEntry('last')];
  @override
  LogEntry? log({required String id}) {
    asked.add(id);
    return null;
  }
}

HostView _host(
  String id, {
  String? address,
  int? favorite,
  EnvironmentView? environment,
}) => HostView(
  id: id,
  label: id,
  address: address ?? '$id.lan',
  tags: const [],
  user: 'root',
  port: 22,
  favorite: favorite,
  environment: environment,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));

  for (final shortcuts in [ShortcutProfile.mac, ShortcutProfile.pc]) {
    // A PC's, «Ctrl+Mayús+T», take far more than a Mac's «⌘T»: on Windows
    // and Linux the line ran off a small window with big text. The font of
    // the tests is about as wide as the real one at twice its size.
    testWidgets('its shortcuts fit in a small window, ${shortcuts.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpApp(tester, LockCore(), shortcuts: shortcuts);
      expect(tester.takeException(), isNull);
      final all = find.byKey(const ValueKey('start.shortcuts'));
      expect(all, findsOneWidget);
      expect(tester.getRect(all).right, lessThanOrEqualTo(800));
    });
  }

  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String name) => find.byKey(ValueKey(name));

  /// The start page alone, with these hosts and these places used before,
  /// the last one first. What it opens does not take its place.
  Future<ProviderContainer> show(
    WidgetTester tester, {
    List<HostView> hosts = const [],
    List<String> recent = const [],
    Size size = const Size(1200, 800),
    bool mobile = false,
    FakeVaelik? core,
  }) async {
    Device.debugMobile = mobile;
    addTearDown(() => Device.debugMobile = null);
    final ref = phoneContainer((core ?? PhoneCore())..hostList = hosts);
    for (final where in recent.reversed) {
      ref.read(recentProvider.notifier).add(where, where);
    }
    await startPhone(
      tester,
      ref,
      size: size,
      home: const Scaffold(body: StartPage()),
    );
    return ref;
  }

  /// Where the open tabs go, in order.
  List<String> opened(ProviderContainer ref) => [
    for (final s in ref.read(tabsProvider).sessions)
      s.hostId ?? s.target!.label,
  ];

  Future<void> end(WidgetTester tester, ProviderContainer ref) async {
    while (ref.read(tabsProvider).tabs.isNotEmpty) {
      ref.read(tabsProvider.notifier).close(0);
    }
    await endPhone(tester);
  }

  testWidgets('a low window keeps only the way to all the shortcuts', (
    tester,
  ) async {
    final ref = await show(tester, size: const Size(800, 700));
    expect(find.text(es.startShortcutLocal), findsOneWidget);
    await turnPhone(tester, const Size(800, 560));
    expect(find.text(es.startShortcutLocal), findsNothing);
    expect(find.text(es.shortcutAll), findsOneWidget);
    expect(tester.takeException(), isNull);
    await end(tester, ref);
  });

  testWidgets('a favorite with an environment is as high as one without', (
    tester,
  ) async {
    final ref = await show(
      tester,
      hosts: [
        _host(
          'marked',
          favorite: 0,
          environment: const EnvironmentView(
            name: 'Producción',
            short: 'prod',
            color: 'red',
          ),
        ),
        _host('plain', favorite: 1),
      ],
    );
    expect(find.text('prod'), findsOneWidget);
    expect(
      tester.getSize(key('start.favorite.plain')),
      tester.getSize(key('start.favorite.marked')),
    );
    await end(tester, ref);
  });

  for (final (name, where) in [
    ('start.favorite.web', 'web'),
    ('recent.host:web', 'web'),
    ('recent.address:ops@10.0.0.9', 'ops@10.0.0.9'),
  ]) {
    testWidgets('a click chooses $name, and Enter or two open it', (
      tester,
    ) async {
      final ref = await show(
        tester,
        hosts: [_host('web', favorite: 0)],
        recent: ['host:web', 'address:ops@10.0.0.9'],
      );
      expect(tester.getSemantics(key(name)), isSemantics(isSelected: false));
      await tester.tap(key(name));
      await tester.pump();
      expect(
        tester.getSemantics(key(name)),
        isSemantics(isSelected: true),
        reason: 'at once, though it may be the first click of two',
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(opened(ref), isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opened(ref), [where]);

      await tester.tap(key(name));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(key(name));
      await tester.pump(const Duration(milliseconds: 400));
      expect(opened(ref), [where, where]);

      // A screen reader has no second click.
      final node = tester.getSemantics(key(name));
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();
      expect(opened(ref), [where, where, where]);
      await end(tester, ref);
    });

    testWidgets('a tap opens $name on a phone', (tester) async {
      final ref = await show(
        tester,
        hosts: [_host('web', favorite: 0)],
        recent: ['host:web', 'address:ops@10.0.0.9'],
        size: portrait,
        mobile: true,
      );
      await tester.tap(key(name));
      await tester.pump();
      expect(opened(ref), [where]);
      await end(tester, ref);
    });
  }

  testWidgets('a click on the log of a recent one is not for its row', (
    tester,
  ) async {
    final core = _LoggedCore();
    final ref = await show(
      tester,
      hosts: [_host('web')],
      recent: ['host:web'],
      core: core,
    );
    await tester.tap(key('recent.log.host:web'));
    await tester.pump();
    expect(core.asked, ['last'], reason: 'at once');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(key('recent.log.host:web'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(opened(ref), isEmpty);
    await end(tester, ref);
  });

  /// What the field offers for `text`, in order: the kind and its title.
  Future<List<String>> offered(WidgetTester tester, String text) async {
    await tester.enterText(key('quick.address'), text);
    await tester.pumpAndSettle();
    final option = RegExp(r'^quick\.((host|used|typed|save)\..*)$');
    return [
      for (final row in tester.widgetList<InkWell>(
        find.byType(InkWell, skipOffstage: false),
      ))
        if (row.key case ValueKey<String>(:final value))
          if (option.firstMatch(value) case final found?) found[1]!,
    ];
  }

  Future<void> enter(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
  }

  final save = 'save.${es.saveAsHost}';
  String typed(String address) => 'typed.${es.connectToAddress(address)}';

  testWidgets('a whole address goes before the hosts that start like it', (
    tester,
  ) async {
    final ref = await show(
      tester,
      hosts: [_host('bd-prod', address: '10.0.0.50')],
    );
    // A part of one is a search.
    expect(await offered(tester, '10.0.0'), [
      'host.bd-prod',
      typed('10.0.0'),
      save,
    ]);
    // The one of a host is the host.
    expect(await offered(tester, '10.0.0.50'), [
      'host.bd-prod',
      typed('10.0.0.50'),
      save,
    ]);
    expect(await offered(tester, '10.0.0.5'), [
      typed('10.0.0.5'),
      'host.bd-prod',
      save,
    ]);
    await enter(tester);
    expect(opened(ref), ['10.0.0.5']);
    await end(tester, ref);
  });

  testWidgets('typing on goes back to the first, whatever the arrows chose', (
    tester,
  ) async {
    final ref = await show(
      tester,
      hosts: [_host('bd-prod', address: '10.0.0.50')],
    );
    expect(await offered(tester, '10.0.0'), [
      'host.bd-prod',
      typed('10.0.0'),
      save,
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    // The host is now where the address was.
    expect(await offered(tester, '10.0.0.5'), [
      typed('10.0.0.5'),
      'host.bd-prod',
      save,
    ]);
    await enter(tester);
    expect(opened(ref), ['10.0.0.5']);
    await end(tester, ref);
  });

  testWidgets('Enter connects with the suggestions put away', (tester) async {
    final ref = await show(tester);
    expect(await offered(tester, '10.0.0.5'), [typed('10.0.0.5'), save]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(key('quick.$save'), findsNothing);
    await enter(tester);
    expect(opened(ref), ['10.0.0.5']);
    await end(tester, ref);
  });

  testWidgets('the arrows keep the suggestion in view', (tester) async {
    final ref = await show(
      tester,
      hosts: [for (var i = 1; i <= 6; i++) _host('web.$i')],
      recent: [for (var i = 1; i <= 3; i++) 'address:ops@web.$i'],
      size: const Size(1200, 440),
    );
    final options = await offered(tester, 'web.');
    expect(options, hasLength(11));

    Future<void> press(LogicalKeyboardKey arrow) async {
      for (var i = 1; i < options.length; i++) {
        await tester.sendKeyEvent(arrow);
        await tester.pump();
      }
      await tester.pump();
    }

    void inView(String option) {
      final row = key('quick.$option');
      final list = tester.getRect(
        find.ancestor(of: row, matching: find.byType(Scrollable)).first,
      );
      final at = tester.getRect(row);
      expect(at.top, greaterThanOrEqualTo(list.top - 0.01));
      expect(at.bottom, lessThanOrEqualTo(list.bottom + 0.01));
    }

    await press(LogicalKeyboardKey.arrowDown);
    inView(options.last);
    await press(LogicalKeyboardKey.arrowUp);
    inView(options.first);
    await end(tester, ref);
  });

  testWidgets('an address can be saved after cancelling it once', (
    tester,
  ) async {
    final ref = await show(tester, core: LockCore());
    expect(await offered(tester, 'ops@nas:2222'), [
      typed('ops@nas:2222'),
      save,
    ]);
    for (final time in ['first', 'second']) {
      await tester.tap(key('quick.$save'));
      await tester.pumpAndSettle();
      expect(key('host.label'), findsOneWidget, reason: time);
      await tester.tap(find.widgetWithText(OutlinedButton, es.cancel));
      await tester.pumpAndSettle();
      expect(key('host.label'), findsNothing);
      await tester.tap(key('quick.address'));
      await tester.pumpAndSettle();
    }
    await end(tester, ref);
  });

  testWidgets('an address used before keeps a colon in its user', (
    tester,
  ) async {
    const gateway = 'admin:web@warpgate';
    final ref = await show(tester, recent: ['address:$gateway']);
    expect(key('recent.address:$gateway'), findsOneWidget);
    expect(await offered(tester, 'warpgate'), ['used.$gateway']);
    await enter(tester);
    expect(opened(ref), [gateway]);
    await end(tester, ref);
  });

  testWidgets('an address used before is offered once, and the first', (
    tester,
  ) async {
    final ref = await show(
      tester,
      hosts: [_host('bd-prod', address: '10.0.0.50')],
      recent: [
        for (final last in [51, 52, 53, 5]) 'address:10.0.0.$last',
      ],
    );
    expect(await offered(tester, '10.0.0.5'), [
      'used.10.0.0.5',
      'host.bd-prod',
      'used.10.0.0.51',
      'used.10.0.0.52',
      save,
    ]);
    await end(tester, ref);
  });

  testWidgets('the best match goes first, then the last one used', (
    tester,
  ) async {
    final ref = await show(
      tester,
      hosts: [
        for (var i = 1; i <= 8; i++) _host('web-$i'),
        _host('old-web'),
        _host('web'),
      ],
      recent: ['host:old-web', 'host:web-3', 'host:web-7'],
    );
    final options = await offered(tester, 'web');
    expect(options.take(3), ['host.web', 'host.web-3', 'host.web-7']);
    // No more than these, and a word that finds hosts is not an address.
    expect(options, hasLength(6));
    expect(options, everyElement(startsWith('host.web')));
    await end(tester, ref);
  });

  testWidgets('a name that finds nothing can be connected to', (tester) async {
    final ref = await show(tester, hosts: [_host('web')]);
    expect(await offered(tester, 'nas'), [typed('nas'), save]);
    await enter(tester);
    expect(opened(ref), ['nas']);
    await end(tester, ref);
  });

  testWidgets('what is not an address says why, and opens nothing', (
    tester,
  ) async {
    final ref = await show(tester);
    for (final (text, why) in [
      ('user:secret@host', es.addressWithPassword),
      ('host:65536', es.portRange),
      ('a b', es.quickConnectInvalid),
    ]) {
      expect(await offered(tester, text), isEmpty);
      await enter(tester);
      await tester.pumpAndSettle();
      expect(find.text(why), findsOneWidget, reason: text);
    }
    expect(opened(ref), isEmpty);
    await end(tester, ref);
  });
}
