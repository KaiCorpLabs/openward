// The notices with «Deshacer» when the vault locks: one that can no longer
// undo goes, and the others stay.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/platform.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/home.dart';
import 'package:vaelik/hosts/host_actions.dart';
import 'package:vaelik/l10n/app_localizations.dart';
import 'package:vaelik/src/rust/api/security.dart';
import 'package:vaelik/src/rust/frb_generated.dart';
import 'package:vaelik/welcome/whats_new.dart' show newsVersion;

import 'lock_fakes.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: LockApi()));
  final es = lookupAppLocalizations(const Locale('es'));

  late LockCore core;
  setUp(() {
    Device.debugMobile = false;
    core = LockCore();
  });
  tearDown(() => Device.debugMobile = null);

  /// What is done to a host from the app's window.
  HostActions actions(WidgetTester tester) {
    final home = tester.element(find.byType(Home));
    return HostActions(home, home as WidgetRef);
  }

  Future<void> lockAndUnlock(WidgetTester tester) async {
    core.phase(VaultPhase.locked);
    await tester.pumpAndSettle();
    await unlock(tester);
  }

  testWidgets('a deletion is not offered back after a lock', (tester) async {
    final ref = await pumpApp(tester, core, seenNews: newsVersion);
    unawaited(actions(tester).delete('web', 'web-1', group: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('host.delete.confirm')));
    await tester.pumpAndSettle();
    expect(find.text(es.hostDeleted('web-1')), findsOneWidget);
    await lockAndUnlock(tester);
    expect(find.text(es.hostDeleted('web-1')), findsNothing);
    expect(find.text(es.undo), findsNothing);
    expect([for (final h in ref.read(libraryProvider).hosts) h.id], ['db']);
  });

  testWidgets('a move still is', (tester) async {
    final ref = await pumpApp(tester, core, seenNews: newsVersion);
    final web = ref.read(libraryProvider).host('web')!;
    unawaited(actions(tester).moveToGroup(web, null));
    await tester.pumpAndSettle();
    await lockAndUnlock(tester);
    expect(
      find.text(es.movedToGroup('web-1', es.hostsNoGroup)),
      findsOneWidget,
    );
    await tester.tap(find.text(es.undo));
    await tester.pumpAndSettle();
    expect(ref.read(libraryProvider).host('web')!.groupId, 'prod');
  });
}
