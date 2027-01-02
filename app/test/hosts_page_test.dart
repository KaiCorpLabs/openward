// What the «Hosts» page does by itself: its filters, which columns it has,
// and the keyboard in its search, its rows and its groups.

import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/address.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/core/settings.dart';
import 'package:vaelik/hosts/hosts_page.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/focus_ring.dart';
import 'package:vaelik/ui/themes.dart';

import 'lock_fakes.dart';
import 'measure.dart';
import 'phone.dart';

/// Keeps what was asked of it with the hosts, in order.
class _Core extends LockCore {
  final done = <String>[];

  @override
  Future<void> setFavorite({required String id, required bool favorite}) async {
    done.add(favorite ? 'star $id' : 'unstar $id');
    hostList = [
      for (final h in hostList)
        if (h.id != id)
          h
        else
          _host(
            id,
            group: h.groupId,
            tags: h.tags,
            favorite: favorite ? 0 : null,
          ),
    ];
    tellChange();
  }

  /// The editor reads it first; like this, it does not open.
  @override
  HostDetail host({required String id}) {
    done.add('edit $id');
    throw const VaultError(kind: VaultErrorKind.damaged, message: 'damaged');
  }
}

/// Opens nothing: it says so.
class _Tabs extends TabsNotifier {
  _Tabs(this.done);

  final List<String> done;

  @override
  void openHost(HostView host) => done.add('connect ${host.id}');

  @override
  void openSftp({String? hostId, QuickTarget? target, required String label}) =>
      done.add('files $hostId');
}

HostView _host(
  String id, {
  String? group,
  List<String> tags = const [],
  int? favorite,
  EnvironmentView? env,
  SystemView? system,
}) => HostView(
  id: id,
  label: id,
  address: '10.0.0.1',
  groupId: group,
  tags: tags,
  user: 'deploy',
  port: 22,
  environment: env,
  system: system,
  favorite: favorite,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
);

const _live = EnvironmentView(name: 'live', short: 'live', color: 'red');
const _debian = SystemView(
  code: 'deb',
  name: 'Debian 12',
  kind: SystemKind.osRelease,
  evidence: '',
);

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String k) => find.byKey(ValueKey(k));

  late _Core core;
  late ProviderContainer ref;
  setUp(() {
    Device.debugMobile = false;
    core = _Core()
      ..groupList = const [GroupView(id: 'prod', name: 'prod')]
      ..hostList = [
        _host('web', group: 'prod', tags: ['api'], env: _live, system: _debian),
        _host('db', group: 'prod', tags: ['pg'], favorite: 0),
        _host('lab', tags: ['api']),
      ];
    final dir = Directory.systemTemp.createTempSync('vaelik-hosts-');
    addTearDown(() => dir.deleteSync(recursive: true));
    ref = ProviderContainer(
      overrides: [
        vaelikProvider.overrideWithValue(core),
        settingsFileProvider.overrideWithValue(
          File('${dir.path}/settings.json'),
        ),
        tabsProvider.overrideWith(() => _Tabs(core.done)),
      ],
    );
    addTearDown(ref.dispose);
  });
  tearDown(() => KeyboardMode.active.value = false);

  Future<void> show(WidgetTester tester, {Size size = const Size(1170, 780)}) =>
      startPhone(
        tester,
        ref,
        size: size,
        home: const Scaffold(body: HostsPage()),
      );

  /// The hosts in the list, in order.
  List<String> rows(WidgetTester tester) => [
    for (final e in find.byType(InkWell).evaluate())
      if (e.widget.key case ValueKey(value: final String k)
          when k.startsWith('hosts.row.'))
        k.substring('hosts.row.'.length),
  ];

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.tap(key(k));
    // Past the time in which a second one makes a double click.
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey k, {
    LogicalKeyboardKey? holding,
  }) async {
    if (holding != null) await tester.sendKeyDownEvent(holding);
    await tester.sendKeyEvent(k);
    if (holding != null) await tester.sendKeyUpEvent(holding);
    // What it does after a frame, and what comes of that.
    await tester.pump();
    await tester.pump();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(key('hosts.search'), text);
    await tester.pump();
  }

  /// Enter in the search, as the system tells the field.
  Future<void> submit(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
  }

  group('the filters', () {
    testWidgets('each keeps its hosts, and two of them those of both', (
      tester,
    ) async {
      await show(tester);
      expect(rows(tester), ['web', 'db', 'lab']);
      await tap(tester, 'hosts.filter.tag.api');
      expect(rows(tester), ['web', 'lab']);
      await tap(tester, 'hosts.filter.system.deb');
      expect(rows(tester), ['web']);
      await tap(tester, 'hosts.filter.all');
      expect(rows(tester), ['web', 'db', 'lab']);
      await tap(tester, 'hosts.filter.env.live');
      expect(rows(tester), ['web']);
      await tap(tester, 'hosts.filter.env.live');
      await tap(tester, 'hosts.filter.favorites');
      expect(rows(tester), ['db']);
      await tap(tester, 'hosts.filter.tag.api');
      expect(rows(tester), isEmpty);
      await tap(tester, 'hosts.clear');
      expect(rows(tester), ['web', 'db', 'lab']);
      await endPhone(tester);
    });

    for (final (theme, corner) in [
      (OwThemes.grafito, 999.0),
      (OwThemes.bunker, 0.0),
    ]) {
      testWidgets('have the corners of the theme, in ${theme.id}', (
        tester,
      ) async {
        await startPhone(
          tester,
          ref,
          size: const Size(1170, 780),
          home: const Scaffold(body: HostsPage()),
          theme: theme,
        );
        final pill = tester.widget<Material>(
          find
              .descendant(
                of: key('hosts.filter.all'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(
          pill.shape,
          isA<RoundedRectangleBorder>().having(
            (s) => s.borderRadius,
            'corners',
            BorderRadius.circular(corner),
          ),
        );
        await endPhone(tester);
      });
    }

    testWidgets('open a folded group, which folds again without them', (
      tester,
    ) async {
      await show(tester);
      await tap(tester, 'hosts.group.prod');
      expect(rows(tester), ['lab']);
      await tap(tester, 'hosts.filter.tag.pg');
      expect(rows(tester), ['db']);
      await tap(tester, 'hosts.filter.all');
      expect(rows(tester), ['lab']);
      await type(tester, 'web');
      expect(rows(tester), ['web']);
      await endPhone(tester);
    });

    testWidgets('a search has the system among its words', (tester) async {
      await show(tester);
      await type(tester, 'debian web');
      expect(rows(tester), ['web']);
      await type(tester, 'debian db');
      expect(rows(tester), isEmpty);
      await endPhone(tester);
    });

    testWidgets('a hundred and fifty tags leave the hosts their room', (
      tester,
    ) async {
      core.hostList = [
        for (var i = 0; i < 150; i++) _host('host$i', tags: ['tag$i']),
      ];
      await show(tester);
      int pills() => find
          .byWidgetPredicate(
            (w) => switch (w.key) {
              ValueKey(value: final String k) => k.startsWith(
                'hosts.filter.tag.',
              ),
              _ => false,
            },
          )
          .evaluate()
          .length;
      expect(pills(), 12);
      expect(
        tester.getSize(find.byType(ListView)).height,
        greaterThan(780 / 2),
      );
      expect(find.text(es.hostsMoreTags(138)), findsOneWidget);

      // The rest, in a list to search.
      expect(key('hosts.filter.tag.tag149'), findsNothing);
      await tester.tap(key('hosts.filter.tags.more'));
      await tester.pumpAndSettle();
      await tester.enterText(key('picker.query'), 'tag149');
      await tester.pump();
      await tester.tap(key('picker.row.tag149'));
      await tester.pump();
      await tester.tap(key('picker.done'));
      await tester.pumpAndSettle();
      expect(rows(tester), ['host149']);
      // What is on is in sight, to take it off.
      expect(key('hosts.filter.tag.tag149'), findsOneWidget);
      expect(pills(), 13);
      expect(find.text(es.hostsMoreTags(137)), findsOneWidget);
      await endPhone(tester);
    });

    testWidgets('one that no host has any more hides none', (tester) async {
      await show(tester);
      await tap(tester, 'hosts.filter.tag.pg');
      await tap(tester, 'hosts.filter.favorites');
      expect(rows(tester), ['db']);
      core.hostList = [
        for (final h in core.hostList)
          if (h.id != 'db') h,
      ];
      core.tellChange();
      await tester.pump(const Duration(milliseconds: 40));
      expect(rows(tester), ['web', 'lab']);
      await endPhone(tester);
    });
  });

  group('what no host has', () {
    Finder column(String name) => find.text(name.toUpperCase());

    testWidgets('has no column, and a card does not say it', (tester) async {
      core.hostList = [_host('web'), _host('db')];
      await show(tester, size: const Size(1400, 900));
      expect(column(es.hostsColAddress), findsOneWidget);
      expect(column(es.hostsColSystem), findsNothing);
      expect(column(es.hostsColEnvironment), findsNothing);
      expect(find.text('—'), findsNothing);
      await tester.tap(key('hosts.view.cards'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(key('hosts.card.web'), findsOneWidget);
      expect(find.text('—'), findsNothing);
      expect(find.text(es.envNoneNote), findsNothing);
      // The choice outlives the page.
      await tester.tap(key('hosts.view.list'));
      await tester.pump(const Duration(milliseconds: 100));
      await endPhone(tester);
    });

    testWidgets('comes back with the first that has it, and stays while '
        'another is searched', (tester) async {
      core.hostList = [_host('web', system: _debian), _host('db')];
      await show(tester, size: const Size(1400, 900));
      expect(column(es.hostsColSystem), findsOneWidget);
      expect(column(es.hostsColEnvironment), findsNothing);
      await type(tester, 'db');
      expect(rows(tester), ['db']);
      expect(column(es.hostsColSystem), findsOneWidget);
      await endPhone(tester);
    });
  });

  group('two quick clicks', () {
    Future<void> twice(WidgetTester tester, String k) async {
      for (var i = 0; i < 2; i++) {
        await tester.tap(key(k));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump();
      }
    }

    testWidgets('on a row connect, once', (tester) async {
      await show(tester);
      await twice(tester, 'hosts.row.web');
      expect(core.done, ['connect web']);
      await endPhone(tester);
    });

    testWidgets('on a row connect, also with the second one held', (
      tester,
    ) async {
      await show(tester);
      await tester.tap(key('hosts.row.web'));
      await tester.pump(const Duration(milliseconds: 250));
      final press = await tester.startGesture(
        tester.getCenter(key('hosts.row.web')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 150));
      await press.up();
      await tester.pump();
      expect(core.done, ['connect web']);
      await endPhone(tester);
    });

    testWidgets('of Space on a row are no double click', (tester) async {
      await show(tester);
      await tester.tap(key('hosts.row.web'));
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(core.done, isEmpty);
      await endPhone(tester);
    });

    testWidgets('on two rows do not', (tester) async {
      await show(tester);
      await tester.tap(key('hosts.row.web'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(key('hosts.row.db'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(core.done, isEmpty);
      await endPhone(tester);
    });

    testWidgets('on the buttons of a row are theirs', (tester) async {
      await show(tester);
      await twice(tester, 'hosts.star.web');
      expect(core.done, ['star web', 'unstar web']);
      core.done.clear();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(key('hosts.row.web')));
      await tester.pump();
      await twice(tester, 'hosts.sftp.web');
      expect(core.done, ['files web', 'files web']);
      core.done.clear();
      await twice(tester, 'hosts.edit.web');
      expect(core.done, ['edit web', 'edit web']);
      await endPhone(tester);
    });
  });

  group('the keyboard', () {
    testWidgets('stays on the row that is clicked, which opens nothing', (
      tester,
    ) async {
      await show(tester);
      await tap(tester, 'hosts.row.web');
      expect(core.done, isEmpty);
      await press(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.keyE);
      await press(
        tester,
        LogicalKeyboardKey.enter,
        holding: LogicalKeyboardKey.altLeft,
      );
      await press(tester, LogicalKeyboardKey.enter);
      expect(core.done, ['star web', 'edit web', 'files web', 'connect web']);
      await endPhone(tester);
    });

    testWidgets('a click takes it at once', (tester) async {
      await show(tester);
      await tester.tap(key('hosts.row.web'));
      await tester.pump();
      await press(tester, LogicalKeyboardKey.keyE);
      expect(core.done, ['edit web']);
      await endPhone(tester);
    });

    testWidgets('E and F held down are one', (tester) async {
      await show(tester);
      await tap(tester, 'hosts.row.web');
      for (final k in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.keyE]) {
        await tester.sendKeyDownEvent(k);
        await tester.pump();
        await tester.sendKeyRepeatEvent(k);
        await tester.pump();
        await tester.sendKeyRepeatEvent(k);
        await tester.sendKeyUpEvent(k);
        await tester.pump();
      }
      expect(core.done, ['star web', 'edit web']);
      await endPhone(tester);
    });

    /// The host whose row has the focus, on it or on one of its buttons.
    String? focused() {
      String? found;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        if (e.widget.key case ValueKey(value: final String k)
            when k.startsWith('hosts.row.')) {
          found = k.substring('hosts.row.'.length);
        }
        return found == null;
      });
      return found;
    }

    testWidgets('goes to no other host when its row goes', (tester) async {
      core
        ..groupList = []
        ..hostList = [
          for (final id in ['web', 'db', 'lab']) _host(id, favorite: 0),
        ];
      await show(tester);
      await tap(tester, 'hosts.filter.favorites');
      await tap(tester, 'hosts.row.web');
      await tap(tester, 'hosts.row.db');
      await press(tester, LogicalKeyboardKey.keyF);
      expect(rows(tester), ['web', 'lab']);
      await press(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.keyE);
      await press(tester, LogicalKeyboardKey.enter);
      expect(core.done, ['unstar db']);
      // An arrow goes on from where it was.
      expect(focused(), isNull);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'lab');
      await endPhone(tester);
    });

    testWidgets('nor when it is deleted from its menu, not even with no other '
        'left', (tester) async {
      core
        ..groupList = []
        ..hostList = [_host('web'), _host('db')];
      await show(tester);
      await tap(tester, 'hosts.row.web');
      await tap(tester, 'hosts.row.db');
      for (final (id, left) in [
        ('db', ['web']),
        ('web', <String>[]),
      ]) {
        await tap(tester, 'hosts.row.$id');
        await press(tester, LogicalKeyboardKey.contextMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.text(es.deleteEllipsis));
        await tester.pumpAndSettle();
        await tester.tap(key('host.delete.confirm'));
        await tester.pumpAndSettle();
        expect(rows(tester), left);
        await press(tester, LogicalKeyboardKey.keyF);
        await press(tester, LogicalKeyboardKey.keyE);
        await press(tester, LogicalKeyboardKey.enter);
        expect(core.done, isEmpty);
      }
      await endPhone(tester);
    });

    testWidgets('a tap connects on a tablet', (tester) async {
      Device.debugMobile = true;
      await show(tester, size: tablet);
      await tester.tap(key('hosts.row.web'));
      await tester.pump();
      expect(core.done, ['connect web']);
      await endPhone(tester);
    });

    testWidgets('a row clicked has its buttons once a key is pressed', (
      tester,
    ) async {
      await show(tester);
      await tap(tester, 'hosts.row.web');
      expect(key('hosts.connect.web'), findsNothing);
      KeyboardMode.active.value = true;
      await tester.pump();
      expect(key('hosts.connect.web'), findsOneWidget);
      // As high as the ones beside it.
      final button = find.descendant(
        of: key('hosts.connect.web'),
        matching: find.byType(Material),
      );
      expect(tester.getSize(button.first).height, 28);
      await endPhone(tester);
    });

    testWidgets('Enter on the star of a row stars it, and does not connect', (
      tester,
    ) async {
      await show(tester);
      Focus.of(
        tester.element(
          find.descendant(
            of: key('hosts.star.web'),
            matching: find.byType(Icon),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(core.done, ['star web']);
      await endPhone(tester);
    });

    testWidgets('Enter in the search connects to the first one found, or to '
        'the one called that', (tester) async {
      core.hostList = [
        _host('old-web', group: 'prod'),
        _host('web'),
        _host('db'),
      ];
      await show(tester);
      await type(tester, '');
      await submit(tester);
      await type(tester, 'zzz');
      await submit(tester);
      expect(core.done, isEmpty);
      await type(tester, 'we');
      expect(rows(tester), ['old-web', 'web']);
      await submit(tester);
      await type(tester, 'web');
      await submit(tester);
      expect(core.done, ['connect old-web', 'connect web']);
      await endPhone(tester);
    });

    testWidgets('the letters of a row are only letters in the search', (
      tester,
    ) async {
      await show(tester);
      await tap(tester, 'hosts.row.web');
      await type(tester, 'e');
      await press(tester, LogicalKeyboardKey.keyE);
      await press(tester, LogicalKeyboardKey.keyF);
      expect(core.done, isEmpty);
      await endPhone(tester);
    });

    for (final (view, one) in [('list', 'row'), ('cards', 'card')]) {
      testWidgets('Down in the search goes to the first of 2000, from the end '
          'of the $view', (tester) async {
        core
          ..groupList = []
          ..hostList = manyHosts(2000);
        await show(tester);
        await tester.tap(key('hosts.view.$view'));
        await tester.pump(const Duration(milliseconds: 100));
        final list = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        list.jumpTo(list.maxScrollExtent);
        await tester.pump();
        expect(key('hosts.$one.host0-1'), findsNothing);
        await tester.showKeyboard(key('hosts.search'));
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(key('hosts.$one.host0-1').hitTestable(), findsOneWidget);
        await press(tester, LogicalKeyboardKey.enter);
        expect(core.done, ['connect host0']);
        await tester.tap(key('hosts.view.list'));
        await tester.pump(const Duration(milliseconds: 100));
        await endPhone(tester);
      }, semanticsEnabled: false);
    }

    testWidgets('Down goes to the first group when they are all folded', (
      tester,
    ) async {
      core.hostList = [_host('web', group: 'prod')];
      await show(tester);
      await tap(tester, 'hosts.group.prod');
      expect(rows(tester), isEmpty);
      await tester.showKeyboard(key('hosts.search'));
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(rows(tester), ['web']);
      await endPhone(tester);
    });

    testWidgets('the menu key and Shift+F10 open the menu of a row and of a '
        'group, and it comes back there', (tester) async {
      await show(tester);
      await tap(tester, 'hosts.row.web');
      for (var i = 0; i < 2; i++) {
        await press(tester, LogicalKeyboardKey.contextMenu);
        await tester.pumpAndSettle();
        expect(find.text(es.duplicate), findsOneWidget);
        await press(tester, LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text(es.duplicate), findsNothing);
      }
      // Also while a search keeps the group open.
      await type(tester, 'web');
      Focus.of(tester.element(find.text('prod'))).requestFocus();
      await tester.pump();
      await press(
        tester,
        LogicalKeyboardKey.f10,
        holding: LogicalKeyboardKey.shiftLeft,
      );
      await tester.pumpAndSettle();
      expect(find.text(es.newSubgroup), findsOneWidget);
      expect(core.done, isEmpty);
      await endPhone(tester);
    });
  });
}
