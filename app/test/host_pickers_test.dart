// The group of a host and the hosts to jump through, chosen out of many.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/hosts/editor/pickers.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'host_address_test.dart' show EditedHost, openEditor, saveEditor;
import 'lock_fakes.dart' show hostView;
import 'phone.dart';

const _groups = [
  GroupView(id: 'prod', name: 'Producción'),
  GroupView(id: 'eu', name: 'eu', parentId: 'prod'),
  GroupView(id: 'qa', name: 'Pruebas'),
];

const _switch = HostView(
  id: 'sw',
  label: 'sw-1',
  address: 'sw.example.com',
  tags: [],
  user: '',
  port: 23,
  protocol: ProtocolKind.telnet,
  terminalScheme: '',
  startupSnippet: '',
);

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  final group = find.byKey(const ValueKey('host.group'));
  final query = find.byKey(const ValueKey('picker.query'));
  final rows = find.byWidgetPredicate(
    (w) => switch (w.key) {
      ValueKey(:final String value) => value.startsWith('picker.row.'),
      _ => false,
    },
  );

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  test('groups go by their path, and not under themselves', () {
    final library = Library(hosts: const [], groups: _groups);
    expect(groupChoices(library), [
      ('prod', 'Producción'),
      ('eu', 'Producción / eu'),
      ('qa', 'Pruebas'),
    ]);
    expect(groupChoices(library, excluding: 'prod'), [('qa', 'Pruebas')]);
    expect(groupPath(library, 'eu'), 'Producción / eu');
    expect(groupPath(library, null), isNull);
    expect(groupPath(library, 'gone'), isNull);
  });

  testWidgets('a jump is found among a thousand hosts', (tester) async {
    final core = EditedHost(settings: const SettingsSpec(route: RouteKind.jump))
      ..hostList = [
        hostView('web', groupId: 'prod'),
        _switch,
        for (var i = 0; i < 1200; i++) hostView('h$i'),
      ];
    await openEditor(tester, core);
    await tester.tap(find.byKey(const ValueKey('jump.host')));
    await tester.pumpAndSettle();
    expect(rows, findsWidgets);
    expect(rows.evaluate().length, lessThan(40));
    // Neither itself nor what does not go by SSH.
    for (final name in ['web-1', 'sw-1']) {
      await tester.enterText(query, name);
      await tester.pumpAndSettle();
      expect(rows, findsNothing, reason: name);
      expect(find.text(l.noResults), findsOneWidget);
    }
    await tester.enterText(query, 'h777');
    await tester.pumpAndSettle();
    expect(rows, findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(query, findsNothing);
    expect(find.widgetWithText(InputChip, 'h777-1'), findsOneWidget);
    await saveEditor(tester);
    expect(core.kept?.settings.jumps, const [JumpSpec(hostId: 'h777')]);
    await endPhone(tester);
  });

  testWidgets('a group is chosen by its path, and can be none', (tester) async {
    final core = EditedHost()..groupList = _groups;
    await openEditor(tester, core);
    expect(
      tester.getSemantics(group),
      isSemantics(
        label: l.group,
        value: 'Producción',
        isButton: true,
        hasTapAction: true,
      ),
    );
    Finder chosen(String name) =>
        find.descendant(of: group, matching: find.text(name));

    await tester.tap(group);
    await tester.pumpAndSettle();
    await tester.enterText(query, 'eu');
    await tester.pumpAndSettle();
    expect(rows, findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(chosen('Producción / eu'), findsOneWidget);

    // Esc closes the list, and neither the editor nor the group change.
    await tester.tap(group);
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.escape);
    expect(query, findsNothing);
    expect(find.text(l.discardChangesTitle), findsNothing);
    expect(chosen('Producción / eu'), findsOneWidget);

    await tester.tap(group);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('picker.row.${l.noGroup}')));
    await tester.pumpAndSettle();
    expect(chosen(l.noGroup), findsOneWidget);
    await saveEditor(tester);
    expect(core.kept, isNotNull);
    expect(core.kept?.groupId, isNull);
    await endPhone(tester);
  });
}
