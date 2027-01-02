// The pieces of the sidebar and of the «Hosts» page by themselves: a host's
// row, that of an address, a group's title and the open tabs.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/hosts/group_header.dart';
import 'package:vaelik/hosts/host_actions.dart';
import 'package:vaelik/hosts/host_row.dart';
import 'package:vaelik/hosts/open_tabs.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/tabs/tabs.dart';
import 'package:vaelik/ui/double_click.dart';

import 'lock_fakes.dart';
import 'phone.dart';

/// Does nothing: it says what it was asked.
class _Actions extends HostActions {
  _Actions(super.context, super.ref, this.done);

  final List<String> done;

  @override
  void connect(HostView h) => done.add('connect ${h.id}');

  @override
  void sftp(HostView h) => done.add('files ${h.id}');

  @override
  Future<void> toggleFavorite(HostView h) async => done.add('star ${h.id}');

  @override
  Future<void> editHost({String? id, String? groupId}) async =>
      done.add('edit $id');
}

void main() {
  setUpAll(initPhone);
  final es = lookupAppLocalizations(const Locale('es'));
  Finder key(String k) => find.byKey(ValueKey(k));

  late List<String> done;
  late DoubleClicks clicks;
  late ProviderContainer ref;
  setUp(() {
    Device.debugMobile = false;
    done = [];
    clicks = DoubleClicks();
    ref = phoneContainer(LockCore());
  });
  tearDown(() => clicks.dispose());

  /// What `rows` makes, one under another, as wide as the sidebar.
  Future<void> show(
    WidgetTester tester,
    List<Widget> Function(HostActions actions) rows,
  ) => startPhone(
    tester,
    ref,
    size: tablet,
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 260,
          child: Consumer(
            builder: (context, ref, _) =>
                ListView(children: rows(_Actions(context, ref, done))),
          ),
        ),
      ),
    ),
  );

  /// A click, with no time for it to be forgotten before the next.
  Future<void> click(WidgetTester tester, String k) async {
    await tester.tap(key(k));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('a click on another row in between is no double one', (
    tester,
  ) async {
    final picked = <String>[];
    await show(
      tester,
      (actions) => [
        for (final id in ['web', 'db'])
          HostRow(
            host: hostView(id),
            sessions: const [],
            at: null,
            selected: false,
            clicks: clicks,
            onSelect: () => picked.add(id),
            actions: actions,
          ),
      ],
    );
    for (final id in ['web', 'db', 'web']) {
      await click(tester, 'sidebar.host.$id-1');
    }
    expect(done, isEmpty);
    await click(tester, 'sidebar.host.web-1');
    expect(done, ['connect web']);
    expect(picked, ['web', 'db', 'web', 'web']);
    await endPhone(tester);
  });

  testWidgets('a screen reader has what can be done to a host: no files '
      'without SSH', (tester) async {
    late HostActions actions;
    await show(tester, (a) {
      actions = a;
      return const [];
    });
    final ssh = hostView('web');
    expect(hostSemantics(es, actions, ssh).keys.map((a) => a.label), [
      es.connect,
      es.openSftp,
      es.editEllipsis,
      es.addFavorite,
    ]);
    const telnet = HostView(
      id: 'sw',
      label: 'sw',
      address: '10.0.0.2',
      tags: [],
      user: '',
      port: 23,
      protocol: ProtocolKind.telnet,
      terminalScheme: '',
      startupSnippet: '',
      favorite: 0,
    );
    final all = hostSemantics(es, actions, telnet);
    expect(all.keys.map((a) => a.label), [
      es.connect,
      es.editEllipsis,
      es.removeFavorite,
    ]);
    for (final f in all.values) {
      f();
    }
    expect(done, ['connect sw', 'edit sw', 'star sw']);
    await endPhone(tester);
  });

  testWidgets('an address that was typed connects with a click, a recent one '
      'with two', (tester) async {
    await show(
      tester,
      (actions) => [
        for (final id in ['typed', 'recent'])
          AddressRow(
            id: id,
            title: id,
            subtitle: '',
            trailing: const SizedBox(),
            oneClick: id == 'typed',
            clicks: clicks,
            onConnect: () => done.add(id),
            onSave: () {},
            actions: actions,
          ),
      ],
    );
    await click(tester, 'typed');
    expect(done, ['typed']);
    await click(tester, 'recent');
    expect(done, ['typed']);
    await click(tester, 'recent');
    expect(done, ['typed', 'recent']);
    await endPhone(tester);
  });

  testWidgets('a group folds with the keyboard, and not while there are '
      'filters, when it still has its menu', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    Future<void> title({required bool filtering}) => show(
      tester,
      (_) => [
        GroupHeader(
          title: 'prod',
          env: null,
          count: 2,
          depth: 0,
          open: true,
          node: node,
          onToggle: filtering ? null : () => done.add('fold'),
          onEdit: () {},
          onMenu: (_) => done.add('menu'),
        ),
      ],
    );
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    await title(filtering: false);
    node.requestFocus();
    await tester.pump();
    // Right opens one that is folded.
    await press(LogicalKeyboardKey.arrowRight);
    expect(done, isEmpty);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(done, ['fold']);

    await title(filtering: true);
    expect(node.hasFocus, isTrue);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.contextMenu);
    expect(done, ['fold', 'menu']);
    await endPhone(tester);
  });

  testWidgets('the tabs of a host are one row, which goes through them', (
    tester,
  ) async {
    final tabs = ref.read(tabsProvider.notifier)
      ..openHost(hostView('web'))
      ..openHost(hostView('web'))
      ..openHost(hostView('db'));
    await show(
      tester,
      (_) => [OpenTabs(shown: true, onToggle: (shown) => done.add('$shown'))],
    );
    expect(key('sidebar.open.web-1'), findsOneWidget);
    expect(key('sidebar.open.db-1'), findsOneWidget);
    expect(find.text('× 2'), findsOneWidget);
    for (final active in [0, 1, 0]) {
      await tester.tap(key('sidebar.open.web-1'));
      await tester.pump();
      expect(ref.read(tabsProvider).active, active);
    }
    await tester.tap(key('sidebar.open'));
    expect(done, ['true']);
    // The sessions close, and with them what counts their time.
    while (ref.read(tabsProvider).tabs.isNotEmpty) {
      tabs.close(0);
    }
    await endPhone(tester);
  });
}
