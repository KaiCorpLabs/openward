// The hops of a host, in the order that they are gone through.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/vault.dart';

import 'host_address_test.dart' show EditedHost, openEditor, saveEditor;
import 'phone.dart';

const _bastion = JumpSpec(address: 'bastion', user: 'ops', port: 2222);
const _db = JumpSpec(hostId: 'db');
const _inner = JumpSpec(address: 'inner');

void main() {
  setUpAll(initPhone);

  final l = AppLocalizationsEs();
  final route = find.byKey(const ValueKey('settings.route'));
  final inherited = find.byKey(const ValueKey('setting.route'));
  final address = find.byKey(const ValueKey('jump.address'));

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  List<String?> hops(WidgetTester tester) => [
    for (final chip in tester.widgetList<InputChip>(find.byType(InputChip)))
      (chip.label as Text).data,
  ];

  Future<void> remove(WidgetTester tester, String hop) async {
    final chip = find.widgetWithText(InputChip, hop);
    final tip = MaterialLocalizations.of(tester.element(chip))
        .deleteButtonTooltip;
    await tap(tester, find.descendant(of: chip, matching: find.byTooltip(tip)));
  }

  testWidgets('saved hosts and addresses go in the order added', (
    tester,
  ) async {
    final core = EditedHost();
    await openEditor(tester, core);
    await tap(tester, inherited);
    await tap(tester, route);
    await tap(tester, find.text(l.routeJump).last);
    expect(find.text(l.noJumpsYet), findsOneWidget);

    await tester.enterText(address, 'ops@bastion:2222');
    await tap(
      tester,
      find.descendant(of: address, matching: find.byTooltip(l.add)),
    );
    expect(tester.widget<TextField>(address).controller!.text, isEmpty);
    await tap(tester, find.byKey(const ValueKey('jump.host')));
    await tap(tester, find.byKey(const ValueKey('picker.row.db-1')));
    await tester.enterText(address, 'inner');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(hops(tester), ['ops@bastion:2222', 'db-1', 'inner']);
    expect(find.text(l.noJumpsYet), findsNothing);
    await saveEditor(tester);
    expect(core.kept?.settings.route, RouteKind.jump);
    expect(core.kept?.settings.jumps, const [_bastion, _db, _inner]);
    await endPhone(tester);
  });

  testWidgets('one taken away leaves the others in order', (tester) async {
    final core = EditedHost(
      settings: const SettingsSpec(
        route: RouteKind.jump,
        jumps: [_bastion, _db, _inner],
      ),
    );
    await openEditor(tester, core);
    await remove(tester, 'db-1');
    expect(hops(tester), ['ops@bastion:2222', 'inner']);
    await saveEditor(tester);
    expect(core.kept?.settings.jumps, const [_bastion, _inner]);
    await endPhone(tester);
  });

  testWidgets('with none left it is not saved', (tester) async {
    final core = EditedHost(
      settings: const SettingsSpec(route: RouteKind.jump, jumps: [_inner]),
    );
    await openEditor(tester, core);
    await remove(tester, 'inner');
    expect(hops(tester), isEmpty);
    await saveEditor(tester);
    expect(core.kept, isNull);
    final missing = find.descendant(
      of: route,
      matching: find.text(l.missingJump),
    );
    expect(missing, findsOneWidget);
    // One more, and it is.
    await tap(tester, find.byKey(const ValueKey('jump.host')));
    await tap(tester, find.byKey(const ValueKey('picker.row.db-1')));
    expect(missing, findsNothing);
    await saveEditor(tester);
    expect(core.kept?.settings.jumps, const [_db]);
    await endPhone(tester);
  });

  testWidgets("the group's are where the host's own start", (tester) async {
    const chain = SettingsSpec(route: RouteKind.jump, jumps: [_bastion, _db]);
    final core = EditedHost(fromGroup: chain);
    await openEditor(tester, core);
    final read = find.descendant(
      of: inherited,
      matching: find.text(l.jumpVia('ops@bastion:2222 → db-1')),
    );
    expect(read, findsOneWidget);
    await tap(tester, inherited);
    expect(hops(tester), ['ops@bastion:2222', 'db-1']);
    await remove(tester, 'ops@bastion:2222');
    // The group keeps its own: it is what there is to go back to.
    await tap(tester, find.byKey(const ValueKey('setting.route.reset')));
    expect(read, findsOneWidget);
    await tap(tester, inherited);
    await remove(tester, 'ops@bastion:2222');
    await saveEditor(tester);
    expect(core.kept?.settings.jumps, const [_db]);
    await endPhone(tester);
  });

  testWidgets('a hop through a deleted host says so, and is kept', (
    tester,
  ) async {
    const gone = JumpSpec(hostId: 'gone');
    final core = EditedHost(
      settings: const SettingsSpec(
        route: RouteKind.jump,
        jumps: [gone, _inner],
      ),
    );
    await openEditor(tester, core);
    expect(hops(tester), [l.deletedHost, 'inner']);
    await saveEditor(tester);
    expect(core.kept?.settings.jumps, const [gone, _inner]);
    await endPhone(tester);
  });
}
