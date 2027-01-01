// The notice that offers to find out the system of a host that does not tell
// it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/core/connection.dart' show systemsNotTold;

import 'phone.dart';

void main() {
  setUpAll(initPhone);

  testWidgets('the offer to find out a system goes away by itself', (
    tester,
  ) async {
    addTearDown(() => systemsNotTold.value = const []);
    final core = PhoneCore()..hostList = [phoneHost('h1', 'alpine')];
    await startPhone(tester, phoneContainer(core));
    final offer = find.byKey(const ValueKey('system.offer'));

    systemsNotTold.value = ['h1'];
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    expect(offer, findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(offer, findsNothing);
    await endPhone(tester);
  });
}
